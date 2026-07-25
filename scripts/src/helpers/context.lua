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
