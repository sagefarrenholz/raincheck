---@meta

---@alias Cost number -- In the future users may be able to specify cost for each dimension

---@class Lane
---@field queue string[] -- fifo queue of lease ids, first is earlier
---@field leases string[] -- each lease (expiration time of queue member)

---@class Ticket
---@field tid string -- ticket id
---@field cost Cost -- cost of the ticket
---@field priority string -- priority of the ticket

---@alias PriorityConfig table<string, number>

---@alias Priorities string[] -- List of priorities from lowest to highest

---@class RaincheckConfig
---@field default_dimension_strategy_config table<string, StrategyConfig>

---@class Context
---@field bucket_id string -- Overall id for the bucket, used to namespace all keys
---@field dimensions_key string -- hset key for dimensions
---@field queue_keys string[] -- zseet keys for the working queues
---@field leases_key string -- zset key for the working leases
---@field signal_key string -- key for the working signal
---@field tickets_key string -- hset key for the working tickets
---@field priorities_key string -- zset key for the working priorities
---@field now_ms number -- current timestamp in milliseconds since epoch
---@field config RaincheckConfig -- global raincheck config (default tiers, strategy definitions, etc)
---@field keys string[] -- keys for the current request
---@field args string[] -- args for the current request
