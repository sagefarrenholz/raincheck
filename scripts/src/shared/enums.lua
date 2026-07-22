---@enum Strategy
local Strategy = {
    FIXED_WINDOW = "fixed-window", -- assumes utc windows

}

---@enum CoordinateState
local CoordinateState = {
    PENDING = "PENDING", -- ticket is in the queue, waiting for capacity to be available
    GRANTED = "GRANTED", -- ticket has been granted, capacity has been consumed
    INVALID = "INVALID", -- tickets_key has been removed, may have expired or entered a invalid state
}

return {
    Strategy = Strategy,
    CoordinateState = CoordinateState,
}
