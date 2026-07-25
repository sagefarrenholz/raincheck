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
