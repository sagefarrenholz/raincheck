local bucket = require("helpers.bucket");
local context = require("helpers.context");
local strategy = require("helpers.strategies.strategy");

-- Attempt to acquire tokens (cost) from each dimension
-- If any dimension is unable to acquire tokens, a waiting position is added to the respective lane (queue)
---@param keys string[] (bucket_key, leases_key, queue_keys...)
---@param args string[] (cost, priority)
local function acquire(keys, args)
    local ctx = context.init(keys, args);              -- create the context for the request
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
