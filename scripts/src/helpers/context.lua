---@param args string[]
---@return Context
local function context_init(keys, args)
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
    init = context_init,
}
