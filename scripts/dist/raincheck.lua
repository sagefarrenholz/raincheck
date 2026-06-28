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
end)(require)
__bundle_register("__root", function(require, _LOADED, __bundle_register, __bundle_modules)
local bucket = require("helpers.bucket");
local context = require("helpers.context");
local strategy = require("helpers.strategies.strategy");

-- Attempt to acquire tokens (cost) from each dimension
-- If any dimension is unable to acquire tokens, a waiting position is added to the respective lane (queue)
---@param keys string[] (bucket_key, leases_key, queue_keys...)
---@param args string[] (cost, priority)
local function acquire(keys, args)
    local ctx = context.create_context(keys, args);    -- create the context for the request
    local bucket_instance = bucket.get_or_create(ctx); -- get the bucket for the key

    -- 1. release / refill tokens from each dimension where applicable
    for dimension, state in pairs(bucket_instance.dimensions) do
        local strategy_handler = strategy.get_handler(dimension);
        local dimension_strategy_config = ctx.config.default_dimension_strategy_config[dimension];
        local new_state = strategy_handler.refill(ctx, dimension_strategy_config, state);
        strategy_handler.save_state(ctx, dimension, new_state);
        bucket_instance.dimensions[dimension] = new_state;
    end

    -- 2. Trim leases sets from each lane where applicable
end

-- Manually register an identity (e.g. an api-key, api account, etc) and its associated rate limit tier
---@param keys string[] (bucket_key)
---@param args string[] (strategy_config)
local function identify(keys, args)
    local bucket_key = keys[1];
    local strategy_config = cjson.decode(args[1]);
    redis.call("HSET", bucket_key, "strategy", cjson.encode(strategy_config));
end

redis.register_function("acquire", acquire);
redis.register_function("identify", identify);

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

return {
    Strategy = Strategy,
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
__bundle_register("helpers.context", function(require, _LOADED, __bundle_register, __bundle_modules)
---@param args string[]
---@return Context
local function create_context(keys, args)
    local bucket_key = keys[1];
    local leases_key = keys[2];

    ---@type string[]
    local queue_keys = {};
    for i = 3, #keys do
        queue_keys[#queue_keys + 1] = keys[i];
    end

    local now = args[1];    -- current timestamp in milliseconds since epoch
    local config = args[2]; -- raincheck config
    return {
        now = tonumber(now),
        config = cjson.decode(config),
        bucket_key = bucket_key,
        queue_keys = queue_keys,
        leases_key = leases_key,
        keys = keys,
        args = args,
    };
end

return {
    create_context = create_context,
}

end)
__bundle_register("helpers.bucket", function(require, _LOADED, __bundle_register, __bundle_modules)
local util = require("helpers.util");
local strategy = require("helpers.strategies.strategy");

---@alias Dimensions table<string, StrategyState>
---@alias Lanes table<string, Lane>

---@class Bucket
---@field priority_config PriorityConfig
---@field dimensions Dimensions
---@field lanes Lanes

---@param ctx Context
---@return Bucket
local function bucket_init(ctx)
    ---@type Dimensions
    local dimensions = {};
    for dimension, config in pairs(ctx.config.default_dimension_strategy_config) do
        local strategy_name = config.strategy;
        -- disable param type mismatch because we know the strategy name is a valid strategy
        ---@diagnostic disable-next-line: param-type-mismatch
        local strategy_handler = strategy.get_handler(strategy_name);
        dimensions[dimension] = strategy_handler.refill(ctx, config);
    end

    -- By default, queues are assigned priorities in the order they are defined
    ---@type PriorityConfig
    local priority_config = {};
    ---@type Lanes
    local lanes = {};
    for i, queue in ipairs(ctx.queue_keys) do
        priority_config[queue] = i;
        -- should this  load the zsets?
        lanes[queue] = {
            queue = {},
            leases = {},
        };
    end

    ---@type Bucket
    local bucket = {
        priority_config = priority_config,
        dimensions = dimensions,
        lanes = lanes,
    };
    return bucket;
end

---@param ctx Context
---@param raw_bucket table<string, string>
---@return Dimensions
local function bucket_get_dimensions(ctx, raw_bucket)
    local dimension_strategy_config = ctx.config.default_dimension_strategy_config;
    local dimensions = {};
    for dimension, config in pairs(dimension_strategy_config) do
        local strategy_name = config.strategy;
        -- disable param type mismatch because we know the strategy name is a valid strategy
        ---@diagnostic disable-next-line: param-type-mismatch
        local strategy_handler = strategy.get_handler(strategy_name);
        dimensions[dimension] = strategy_handler.from_table(ctx, dimension, raw_bucket);
    end
    return dimensions;
end

-- Get a bucket by key
---@param ctx Context
---@return Bucket
local function bucket_get(ctx)
    local bucket_key = ctx.bucket_key;
    local raw_bucket = util.hgetall_table(bucket_key);

    local dimensions = bucket_get_dimensions(ctx, raw_bucket);
    return {
        priority_config = cjson.decode(raw_bucket.priority),
        dimensions = dimensions,
    };
end

-- Upsert a bucket, does not save the dimensions or lanes (managed independently for performance)
---@param ctx Context
---@return Bucket
local function bucket_get_or_create(ctx)
    local bucket_exists = redis.call("EXISTS", ctx.bucket_key) > 0;
    if bucket_exists then
        return bucket_get(ctx);
    else
        return bucket_init(ctx);
    end
end

return {
    get_or_create = bucket_get_or_create,
}

end)
__bundle_register("helpers.util", function(require, _LOADED, __bundle_register, __bundle_modules)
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

return {
    hgetall_table = hgetall_table,
    hset_table = hset_table,
}

end)
return __bundle_require("__root")