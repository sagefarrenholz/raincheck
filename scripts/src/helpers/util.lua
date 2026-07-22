local DEFAULT_LEASE_DURATION_MS = require("scripts.src.shared.contants").DEFAULT_LEASE_DURATION_MS;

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
