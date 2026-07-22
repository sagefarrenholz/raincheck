---@param args string[]
---@return Context
local function context_init(keys, args)
    local dimensions_key = keys[1];
    local leases_key = keys[2];
    local signal_key = keys[3];
    local tickets_key = keys[4];
    local priorities_key = keys[5];

    ---@type string[]
    local queue_keys = {};
    ---@type string[]
    local queue_counter_keys = {};
    for i = 6, #keys, 2 do
        queue_keys[#queue_keys + 1] = keys[i];
        queue_counter_keys[#queue_counter_keys + 1] = keys[i + 1];
    end

    local bucket_id = args[1]; -- Overall id for the bucket, used to namespace all keys
    local now = args[2];       -- current timestamp in milliseconds since epoch
    local config = args[1];    -- raincheck config

    return {
        bucket_id = bucket_id,
        now = tonumber(now),
        config = cjson.decode(config),
        dimensions_key = dimensions_key,
        queue_keys = queue_keys,
        queue_counter_keys = queue_counter_keys,
        leases_key = leases_key,
        signal_key = signal_key,
        tickets_key = tickets_key,
        priorities_key = priorities_key,
        keys = keys,
        args = args,
    };
end

return {
    init = context_init,
}
