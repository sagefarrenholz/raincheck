local bucket = require("helpers.bucket");
local context = require("helpers.context");
local strategy = require("helpers.strategies.strategy");
local coordinate = require("helpers.coordinator")

-- Attempt to acquire tokens (cost) from each dimension
-- If any dimension is unable to acquire tokens, a waiting position is added to the respective lane (queue)
---@param keys string[] (dimensions_key, leases_key, signal_key, tickets_key, priorities_key, queue_keys, queue_counter_keys...)
---@param args string[] (bucket_id,now, raincheck_config, tid, cost?, priority?)
local function acquire(keys, args)
    local ctx = context.init(keys, args);              -- create the context for the request
    local bucket_instance = bucket.get_or_create(ctx); -- get the bucket for the key

    -- The id the user is giving for this fresh ticket
    ---@type string
    local tid = args[3];

    -- Optional cost of the request, if not provided, defaults to 1 (TODO this needs to be multidimensional, right now mapping value to each dimension)
    ---@type string | nil
    local cost = args[4];

    -- Optional priority of the request, if not provided, defaults to the lowest priority
    ---@type string | nil
    local priority = args[5];

    return coordinate.coordinate(ctx, bucket_instance, tid, priority, cost);
end

-- Runs the same initial logic as acquire, but rather than enqueuing at the back
-- it targets one specific ticket given by the
---@param keys string[] (bucket_key, leases_key, signal_key, tickets_key, priorities_key, queue_keys, queue_counter_keys...)
---@param args string[] (now, raincheck_config, tid)
local function resume(keys, args)
    local ctx = context.init(keys, args);              -- create the context for the request
    local bucket_instance = bucket.get_or_create(ctx); -- get the bucket for the key

    --- If a tid is passed, the invoker is attempting to acquire a specific ticket
    ---@type string | nil;
    local tid = args[3];

    return coordinate.coordinate(ctx, bucket_instance, tid);
end

-- Manually register an identity (e.g. an api-key, api account, etc) and its associated rate limit tier
---@param keys string[] (bucket_key)
---@param args string[] (strategy_config)
local function identify(keys, args)
    local bucket_key = keys[1];
    local strategy_config = cjson.decode(args[1]);
    redis.call("HSET", bucket_key, "strategy", cjson.encode(strategy_config));
end

-- Fetch the bucket state for given key
---@param keys string[] (bucket_key)
---@return Bucket
local function fetch(keys)

end

redis.register_function("acquire", acquire);
redis.register_function("resume", resume);
redis.register_function("identify", identify);
redis.register_function("fetch", fetch);
