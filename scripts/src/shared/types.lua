---@meta

---@class Lane
---@field queue string[] -- fifo queue of lease ids, first is earlier
---@field leases string[] -- each lease (expiration time of queue member)

---@alias PriorityConfig table<string, number>

---@class RaincheckConfig
---@field default_dimension_strategy_config table<string, StrategyConfig>

---@class Context
---@field bucket_key string -- hset key for the working bucket
---@field queue_keys string[] -- zseet keys for the working queues
---@field leases_key string -- zset key for the working leases
---@field now_ms number -- current timestamp in milliseconds since epoch
---@field config RaincheckConfig -- global raincheck config (default tiers, strategy definitions, etc)
---@field keys string[] -- keys for the current request
---@field args string[] -- args for the current request
