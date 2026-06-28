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
