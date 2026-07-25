-- Bundled by luabundle {"version":"1.7.0"}
local __bundle_require, __bundle_loaded, __bundle_register, __bundle_modules = (function(superRequire)
	local loadingPlaceholder = {[{}] = true}

	local register
	local modules = {}

	local require
	local loaded = {}

	register = function(name, body)
		if not modules[name] then
			modules[name] = body
		end
	end

	require = function(name)
		local loadedModule = loaded[name]

		if loadedModule then
			if loadedModule == loadingPlaceholder then
				return nil
			end
		else
			if not modules[name] then
				if not superRequire then
					local identifier = type(name) == 'string' and '\"' .. name .. '\"' or tostring(name)
					error('Tried to require ' .. identifier .. ', but no such module has been registered')
				else
					return superRequire(name)
				end
			end

			loaded[name] = loadingPlaceholder
			loadedModule = modules[name](require, loaded, register, modules)
			loaded[name] = loadedModule
		end

		return loadedModule
	end

	return require, loaded, register, modules
end)(nil)
__bundle_register("__root", function(require, _LOADED, __bundle_register, __bundle_modules)
local context = require("helpers.context");
local coordinate = require("helpers.coordinator")
local bucket = require("helpers.bucket")

-- Attempt to acquire tokens (cost) from each dimension
-- If any dimension is unable to acquire tokens, a waiting position is added to the respective lane (queue)
---@param keys string[] (bucket_key)
---@param args string[] (now, raincheck_config, tid, cost?, priority?)
local function acquire(keys, args)
    local ctx = context.init(keys, args); -- create the context for the request

    -- The id the user is giving for this fresh ticket
    ---@type string
    local tid = args[3];

    -- Optional cost of the request, if not provided, defaults to 1 (TODO this needs to be multidimensional, right now mapping value to each dimension)
    ---@type string | nil
    local cost = args[4];

    -- Optional priority of the request, if not provided, defaults to the lowest priority
    ---@type string | nil
    local priority = args[5];

    return coordinate.coordinate(ctx, tid, priority, cost);
end

-- Runs the same initial logic as acquire, but rather than enqueuing at the back
-- it targets one specific ticket given by the
---@param keys string[] (bucket_key)
---@param args string[] (now, raincheck_config, tid)
local function resume(keys, args)
    local ctx = context.init(keys, args); -- create the context for the request

    --- If a tid is passed, the invoker is attempting to acquire a specific ticket
    ---@type string;
    local tid = args[3];

    return coordinate.coordinate(ctx, tid);
end

-- Establish a bucket atomically: register its identity (e.g. an api-key, api account, etc)
-- with its strategy config, and set its priorities and their levels
---@param keys string[] (bucket_key)
---@param args string[] (strategy_config, priorities) -- priorities is a json array of {name, level}
local function configure(keys, args)
    local bucket_key = keys[1];
    local priorities_key = bucket_key .. ":priorities";
    local strategy_config = args[1];
    local priorities = cjson.decode(args[2]);

    redis.call("HSET", bucket_key, "strategy_config", strategy_config);

    -- Replace the priority set wholesale so configure is idempotent and authoritative
    redis.call("DEL", priorities_key);
    for _, priority in ipairs(priorities) do
        redis.call("ZADD", priorities_key, priority.level, priority.name);
    end
end

-- For analytics / debugging
-- Fetch the bucket state for given key
---@param keys string[] (bucket_key)
local function fetch(keys, args)
    local ctx = context.init(keys, args); -- create the context for the request
    local dimensions = bucket.get_dimensions(ctx);
    local priorities_high_to_low = bucket.get_priorities_rev(ctx);
    local leases = bucket.get_leases(ctx);
    local tickets = bucket.get_tickets(ctx);
    local strategy_config = bucket.bucket_get_strategy_config(ctx);

    -- Every key derived from the bucket key, echoed back for completeness
    local derived_keys = {
        bucket = ctx.bucket_key,
        leases = ctx.leases_key,
        tickets = ctx.tickets_key,
        priorities = ctx.priorities_key,
        queues = {},
        queue_counters = {},
        signals = {},
    }

    local queues = {}
    for _, next_priority in ipairs(priorities_high_to_low) do
        local queue_key = bucket.build_queue_key(ctx.bucket_key, next_priority);
        local queue_counter_key = bucket.build_queue_counter_key(ctx.bucket_key, next_priority);
        derived_keys.queues[next_priority] = queue_key;
        derived_keys.queue_counters[next_priority] = queue_counter_key;
        -- sorted oldest (lowest score) to newest (highest score)
        local queue = redis.call("ZRANGE", queue_key, 0, -1);
        local queue_counter = tonumber(redis.call("GET", queue_counter_key)) or 0;
        queues[next_priority] = {
            queue = queue,
            queue_counter = queue_counter
        }
    end

    for tid in pairs(tickets) do
        derived_keys.signals[tid] = bucket.build_ticket_signal_key(ctx.bucket_key, tid);
    end

    return cjson.encode({
        dimensions = dimensions,
        priorities_high_to_low = priorities_high_to_low,
        leases = leases,
        tickets = tickets,
        strategy_config = strategy_config,
        queues = queues,
        keys = derived_keys
    })
end

redis.register_function("acquire", acquire);
redis.register_function("resume", resume);
redis.register_function("configure", configure);
redis.register_function("fetch", fetch);

end)
__bundle_register("helpers.bucket", function(require, _LOADED, __bundle_register, __bundle_modules)
local util = require("helpers.util");
local strategy = require("helpers.strategies.strategy");

---@alias Dimensions table<string, StrategyState>
---@alias Lanes table<string, string[]> --- Maps from priority to queue, where queue is each ticket from earliest to latest
---@alias Leases table<string, number> -- Maps from tid to expiration timestamp in milliseconds since epoch
---@alias Tickets table<string, Ticket> -- Maps from tid to ticket data

-- Builds a queue key / lane key
---@param bucket_key string
---@param queue_name string
---@return string
local function bucket_build_queue_key(bucket_key, queue_name)
    return bucket_key .. ":queue:" .. queue_name;
end

-- Builds a queue key / lane key
---@param bucket_key string
---@param queue_name string
---@return string
local function bucket_build_queue_counter_key(bucket_key, queue_name)
    return bucket_key .. ":queue:" .. queue_name .. ":counter";
end

-- Builds a bucket lease key
---@param bucket_key string
---@return string
local function bucket_build_ticket_signal_key(bucket_key, tid)
    return bucket_key .. ":signal:" .. tid
end

---@param ctx Context
---@return Dimensions
local function bucket_get_dimensions(ctx)
    local dimension_strategy_config = ctx.config.default_dimension_strategy_config;
    local dimensions = {};
    local bucket = util.hgetall_table(ctx.bucket_key);
    for dimension, config in pairs(dimension_strategy_config) do
        local strategy_name = config.strategy;
        -- disable param type mismatch because we know the strategy name is a valid strategy
        ---@diagnostic disable-next-line: param-type-mismatch
        local strategy_handler = strategy.get_handler(strategy_name);
        dimensions[dimension] = strategy_handler.from_table(ctx, dimension, bucket);
    end
    return dimensions;
end

---@param ctx Context
---@return Leases
local function bucket_get_leases(ctx)
    ---@type Leases
    local leases = {};
    local leases_key = ctx.leases_key;

    local leases_raw = redis.call("ZRANGE", leases_key, 0, -1, "WITHSCORES");
    for i = 1, #leases_raw, 2 do
        ---@type string
        local tid = leases_raw[i];
        local expiration = tonumber(leases_raw[i + 1]);
        leases[tid] = expiration;
    end

    return leases
end

---@param ctx Context
---@return Leases
local function bucket_get_expired_leases(ctx)
    local now = ctx.now_ms
    ---@type Leases
    local leases = {};
    local leases_key = ctx.leases_key;

    local leases_raw = redis.call("ZRANGE", "BYSCORE", leases_key, "-inf", now, "WITHSCORES");
    for i = 1, #leases_raw, 2 do
        ---@type string
        local tid = leases_raw[i];
        local expiration = tonumber(leases_raw[i + 1]);
        leases[tid] = expiration;
    end

    return leases
end

---@param ctx Context
---@return number
local function bucket_remove_expired_leases(ctx)
    local now = ctx.now_ms;
    local leases_key = ctx.leases_key;
    return redis.call("ZREMRANGEBYSCORE", leases_key, "-inf", now);
end

---@param ctx Context
---@return Tickets
local function bucket_get_tickets(ctx)
    local tickets_key = ctx.tickets_key;
    local result = redis.call("HGETALL", tickets_key);

    ----@type Tickets
    local result_table = {};
    for i = 1, #result, 2 do
        result_table[result[i]] = cjson.decode(result[i + 1]);
    end

    return result_table;
end

---@param ctx Context
---@return Priorities -- Returns the list of priorities from lowest to highest
local function bucket_get_priorities(ctx)
    local priorities_key = ctx.priorities_key;
    local result = redis.call("ZRANGE", priorities_key, 0, -1);

    ---@type Priorities
    local priorities = {};
    for _, priority in ipairs(result) do
        priorities[#priorities + 1] = priority;
    end

    return priorities;
end

---@param ctx Context
---@return Priorities -- Returns the list of priorities from highest to lowest
local function bucket_get_priorities_rev(ctx)
    local priorities_key = ctx.priorities_key;
    local result = redis.call("ZRANGE", priorities_key, 0, -1, "REV");

    ---@type Priorities
    local priorities = {};
    for _, priority in ipairs(result) do
        priorities[#priorities + 1] = priority;
    end

    return priorities;
end

---@param ctx Context
---@return string -- Returns the list of priorities from lowest to highest
local function bucket_get_lowest_priority(ctx)
    local priorities_key = ctx.priorities_key;
    return redis.call("ZRANGE", priorities_key, 0, 0)[1];
end

---@param ctx Context
---@return StrategyConfig? -- Returns the list of priorities from lowest to highest
local function bucket_get_strategy_config(ctx)
    local strategy_config_raw = redis.call("HGET", ctx.bucket_key, "strategy_config");
    if not strategy_config_raw then
        return nil; -- or fall back to ctx.config
    end
    return cjson.decode(strategy_config_raw);
end

return {
    get_leases = bucket_get_leases,
    get_expired_leases = bucket_get_expired_leases,
    get_dimensions = bucket_get_dimensions,
    get_priorities = bucket_get_priorities,
    get_lowest_priority = bucket_get_lowest_priority,
    build_queue_key = bucket_build_queue_key,
    build_queue_counter_key = bucket_build_queue_counter_key,
    build_ticket_signal_key = bucket_build_ticket_signal_key,
    get_tickets = bucket_get_tickets,
    remove_expired_leases = bucket_remove_expired_leases,
    get_priorities_rev = bucket_get_priorities_rev,
    bucket_get_strategy_config = bucket_get_strategy_config,
}

end)
__bundle_register("helpers.strategies.strategy", function(require, _LOADED, __bundle_register, __bundle_modules)
local FixedWindowStrategyHandler = require("helpers.strategies.fixed_window");
local Strategy = require("shared.enums").Strategy;

---@alias StrategyState FixedWindowState
---@alias StrategyConfig FixedWindowConfig

---@alias RefillFn fun(ctx: Context, config: StrategyConfig, state?: StrategyState): StrategyState
---@alias CheckFn fun(ctx: Context, config: StrategyConfig, state: StrategyState, cost: number): boolean -- cost may need to be generalized in the future
---@alias ConsumeFn fun(ctx: Context, config: StrategyConfig, state: StrategyState, cost: number): StrategyState -- Consume tokens from the strategy
---@alias FromTableFn fun(ctx: Context, dimension: string, table: table<string, string>): StrategyState -- Create a strategy state from a table of key-value pairs (string, string)
---@alias SaveStateFn fun(ctx: Context, dimension: string, state: StrategyState) -- Save a strategy state to the strategy

---@class StrategyHandler
---@field refill RefillFn -- Refill the strategy state
---@field check CheckFn -- Check if we can consume tokens from the strategy
---@field consume ConsumeFn -- Consume tokens from the strategy
---@field from_table FromTableFn -- Create a strategy state from a table of key-value pairs (string, string)
---@field save_state SaveStateFn -- Save a strategy state to the strategy

-- Selects the appropriate strategy handler based on the strategy passed
---@param strategy Strategy
---@return StrategyHandler
local function strategy_get_handler(strategy)
    if strategy == Strategy.FIXED_WINDOW then
        return FixedWindowStrategyHandler;
    end
    error("Unknown strategy: " .. strategy);
end

return {
    Strategy = Strategy,
    get_handler = strategy_get_handler,
}

end)
__bundle_register("shared.enums", function(require, _LOADED, __bundle_register, __bundle_modules)
---@enum Strategy
local Strategy = {
    FIXED_WINDOW = "fixed-window", -- assumes utc windows

}

---@enum CoordinateState
local CoordinateState = {
    PENDING = "PENDING", -- ticket is in the queue, waiting for capacity to be available
    GRANTED = "GRANTED", -- ticket has been granted, capacity has been consumed
    INVALID = "INVALID", -- tickets_key has been removed, may have expired or entered a invalid state
}

return {
    Strategy = Strategy,
    CoordinateState = CoordinateState,
}

end)
__bundle_register("helpers.strategies.fixed_window", function(require, _LOADED, __bundle_register, __bundle_modules)
local Strategy = require("shared.enums").Strategy;

---@class FixedWindowConfig
---@field strategy Strategy.FIXED_WINDOW
---@field window_ms number
---@field limit number
---@field originMs? number -- origin timestamp in milliseconds since epoch

---@class FixedWindowState
---@field strategy Strategy.FIXED_WINDOW
---@field count number
---@field window_id number -- the current window we are in

-- Creates a new state for the fixed window strategy
---@param window_id number
---@return FixedWindowState
local function fixed_window_init(window_id)
    return {
        strategy = Strategy.FIXED_WINDOW,
        count = 0,
        window_id = window_id,
    };
end

---@type RefillFn
local function fixed_window_refill(ctx, config, state)
    local now_ms = ctx.now_ms;
    local window_id = math.floor(now_ms / config.window_ms);
    if state == nil or window_id ~= state.window_id then
        state = fixed_window_init(window_id);
    end
    return state;
end

---@type CheckFn
local function fixed_window_check(_, config, state, cost)
    return state.count + cost <= config.limit;
end

---@type ConsumeFn
local function fixed_window_consume(_, _, state, cost)
    state.count = state.count + cost;
    return state;
end

---@type FromTableFn
local function fixed_window_from_table(_, dimension, table)
    local count_key = dimension .. ":count";
    local window_id_key = dimension .. ":window_id";

    return {
        strategy = Strategy.FIXED_WINDOW,
        count = tonumber(table[count_key]),
        window_id = tonumber(table[window_id_key]),
    };
end

---@type SaveStateFn
local function fixed_window_save_state(ctx, dimension, state)
    local count_key = dimension .. ":count";
    local window_id_key = dimension .. ":window_id";
    redis.call("HSET", ctx.bucket_key, count_key, state.count, window_id_key, state.window_id);
end

---@type StrategyHandler
return {
    refill = fixed_window_refill,
    check = fixed_window_check,
    consume = fixed_window_consume,
    from_table = fixed_window_from_table,
    save_state = fixed_window_save_state,
}

end)
__bundle_register("helpers.util", function(require, _LOADED, __bundle_register, __bundle_modules)
local DEFAULT_LEASE_DURATION_MS = require("shared.constants").DEFAULT_LEASE_DURATION_MS;

-- Rolls up a hset into a table
---@param key string
---@return table<string, string>
local function hgetall_table(key)
    local result = redis.call("HGETALL", key);
    local result_table = {};
    for i = 1, #result, 2 do
        result_table[result[i]] = result[i + 1];
    end
    return result_table;
end

-- Flattens a table into a hset
---@param key string
---@param table table<string, string>
---@return number
local function hset_table(key, table)
    local args = {};
    for k, v in pairs(table) do
        args[#args + 1] = k;
        args[#args + 1] = v;
    end
    return redis.call("HSET", key, unpack(args));
end

---@param now number
---@param lease_duration_ms number?
local function calc_expiration_time(now, lease_duration_ms)
    return now + (lease_duration_ms or DEFAULT_LEASE_DURATION_MS);
end

return {
    hgetall_table = hgetall_table,
    hset_table = hset_table,
    calc_expiration_time = calc_expiration_time,
}

end)
__bundle_register("shared.constants", function(require, _LOADED, __bundle_register, __bundle_modules)
local DEFAULT_LEASE_DURATION_MS = 60 * 3 * 1000; -- 3 minute lease duration (ms)

return {
    DEFAULT_LEASE_DURATION_MS = DEFAULT_LEASE_DURATION_MS,
}

end)
__bundle_register("helpers.coordinator", function(require, _LOADED, __bundle_register, __bundle_modules)
local strategy = require("helpers.strategies.strategy");
local bucket = require("helpers.bucket");
local CoordinateState = require("shared.enums").CoordinateState;
local util = require("helpers.util");

---@class CoordinateReturn
---@field state CoordinateState -- PENDING, GRANTED, EXPIRED
---@field tid string? -- the ticket id
---@field message string? -- optional message, for example if the ticket is expired, this can be used to indicate why

---@param ctx Context
---@param tid string
---@param cost string? -- Request / ticket cost, if not provided defaults to 1
---@param priority string? -- If a fresh ticket is created it's inserted into the queue with this priority,
---@returns CoordinateReturn
local function coordinate(ctx, tid, cost, priority)
    local now = ctx.now_ms;
    local dimensions = bucket.get_dimensions(ctx);

    -- Stage 1. refill bucket dimensions where applicable
    for dimension, state in pairs(dimensions) do
        local strategy_handler = strategy.get_handler(dimension);
        local dimension_strategy_config = bucket.bucket_get_strategy_config(ctx);
        local new_state = strategy_handler.refill(ctx, dimension_strategy_config, state);
        strategy_handler.save_state(ctx, dimension, new_state);
        dimensions[dimension] = new_state;
    end

    -- Stage 2. Trim leases, removing expired tickets (exluding the passed ticket) from queues, bucket hset, and signals
    -- get the expired tickets
    local tickets = bucket.get_tickets(ctx);
    local expired_tickets = bucket.get_expired_leases(ctx);
    for expired_tid in pairs(expired_tickets) do
        if expired_tid ~= tid then
            local expired_tid_signal_key = bucket.build_ticket_signal_key(ctx.bucket_key, expired_tid);
            local ticket_data = tickets[expired_tid];
            local ticket_priority = ticket_data.priority;
            local queue_key = bucket.build_queue_key(ctx.bucket_key, ticket_priority);

            redis.call("ZREM", ctx.leases_key, expired_tid);  -- remove the lease for ticket
            redis.call("ZREM", queue_key, expired_tid);       -- remove the ticket from the queue
            redis.call("DEL", expired_tid_signal_key);        -- remove the signal for the ticket
            redis.call("HDEL", ctx.tickets_key, expired_tid); -- finally, remove the ticket from the ticket list
        end
    end

    -- Stage 3. Check ticket state, if not present, create a new ticket and enqueue it, if present, check if expired
    local expiration_time = expired_tickets[tid];
    if expiration_time ~= nil then
        -- Ticket has expired, return EXPIRED state and the ticket id
        ---@type CoordinateReturn
        return {
            state = CoordinateState.INVALID,
            tid = tid,
            message = "Ticket " .. tid .. " expired (" .. tonumber(expiration_time) .. ")",
        };
    end

    local ticket = tickets[tid];
    if ticket == nil then
        local determined_priority = priority or bucket.get_lowest_priority(ctx);
        ticket = {
            tid = tid,
            cost = tonumber(cost) or 1,
            priority = determined_priority,
        }
        redis.call("HSET", ctx.tickets_key, tid, cjson.encode(ticket));


        -- Increment the counter for the queue, and use that as the score for the ticket in the queue (to maintain FIFO order)
        -- then push the ticket into the queue for the determined_priority priority
        local queue_key = bucket.build_queue_key(ctx.bucket_key, determined_priority);
        local queue_key_counter_key = bucket.build_queue_counter_key(ctx.bucket_key, determined_priority);

        local score = redis.call("INCR", queue_key_counter_key);

        redis.call("ZADD", queue_key, score, tid);

        -- Update tickets
        tickets = bucket.get_tickets(ctx);
    end

    local new_expiration_time = util.calc_expiration_time(now);

    -- Refresh the ticket's lease, if it exists, or create a new lease for it
    redis.call("ZADD", ctx.leases_key, new_expiration_time, tid);

    -- Stage 4. Drain queues, incrementing capacity for each dimension
    -- Go through each queue in order of priority, and attempt to grant tickets from the queue
    -- For ticket assess if it can be granted by cost and if so, grant it and remove it from the queue, otherwise leave it in the queue
    -- If a ticket is too costly, we will stall?? not sure if this is the best strategy

    -- priorities from highest to lowest
    local priorities = bucket.get_priorities_rev(ctx);
    local passed_ticket_granted = false
    for _, next_priority in ipairs(priorities) do
        -- Check each dimension to ensure we can consume it
        local can_grant_ticket = true

        local queue_key = bucket.build_queue_key(ctx.bucket_key, next_priority);

        -- inspect head (oldest ticket)
        ---@type string
        local next_tid = redis.call("ZRANGE", queue_key, 0, 0)[1];

        -- If queue empty (next_tid == nil) we go to next queue
        while next_tid ~= nil and can_grant_ticket == true do
            local next_ticket = tickets[next_tid]

            for dimension, state in pairs(dimensions) do
                local strategy_handler = strategy.get_handler(dimension);
                local dimension_strategy_config = ctx.config.default_dimension_strategy_config[dimension];
                if not strategy_handler.check(ctx, dimension_strategy_config, state, next_ticket.cost) then
                    can_grant_ticket = false
                    break
                end
            end

            -- Grant the ticket, popping it from the queue, clearing it's lease, setting signal, removing it from the list
            if can_grant_ticket then
                redis.call("ZREM", ctx.leases_key, next_tid);  -- remove the lease for ticket
                redis.call("ZREM", queue_key, next_tid);       -- remove the ticket from the queue
                redis.call("HDEL", ctx.tickets_key, next_tid); -- finally, remove the ticket from the ticket list

                -- Signal the ticket was granted
                local signal_key = bucket.build_ticket_signal_key(ctx.bucket_key, next_tid);
                redis.call("SET", signal_key, next_tid)

                if tid == next_tid then
                    passed_ticket_granted = true
                end

                -- Get the next ticket in line

                next_tid = redis.call("ZRANGE", queue_key, 0, 0)[1];
            else
                break
            end
        end
    end

    if passed_ticket_granted then
        ---@type CoordinateReturn
        return {
            state = CoordinateState.GRANTED,
            tid = tid,
            message = "Ticket " .. tid .. " granted with priority" .. ticket.priority .. " cost (" .. ticket.cost .. ")",
        };
    else
        ---@type CoordinateReturn
        return {
            state = CoordinateState.PENDING,
            tid = tid,
            message = "Ticket " .. tid .. " granted with priority" .. ticket.priority .. " cost (" .. ticket.cost .. ")",
        };
    end
end

return {
    coordinate = coordinate
}

end)
__bundle_register("helpers.context", function(require, _LOADED, __bundle_register, __bundle_modules)
-- Every bucket key is derived from the bucket key (keys[1]), so callers pass a
-- single key and all derived keys share the bucket's hash slot in cluster mode
---@param args string[]
---@return Context
local function context_init(keys, args)
    local bucket_key = keys[1];

    local now = args[1];    -- current timestamp in milliseconds since epoch
    local config = args[2]; -- raincheck config

    return {
        now_ms = tonumber(now),
        config = cjson.decode(config),
        bucket_key = bucket_key,
        leases_key = bucket_key .. ":leases",
        tickets_key = bucket_key .. ":tickets",
        priorities_key = bucket_key .. ":priorities",
        keys = keys,
        args = args,
    };
end

return {
    init = context_init,
}

end)
return __bundle_require("__root")