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

    return coordinate.coordinate(ctx, tid, cost, priority);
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
