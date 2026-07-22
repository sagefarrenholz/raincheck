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
    redis.call("HSET", ctx.dimensions_key, count_key, state.count, window_id_key, state.window_id);
end

---@type StrategyHandler
return {
    refill = fixed_window_refill,
    check = fixed_window_check,
    consume = fixed_window_consume,
    from_table = fixed_window_from_table,
    save_state = fixed_window_save_state,
}
