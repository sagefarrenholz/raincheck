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
