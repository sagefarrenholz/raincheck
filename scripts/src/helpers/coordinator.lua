local strategy = require("helpers.strategies.strategy");
local bucket = require("helpers.bucket");
local CoordinateState = require("shared.enums").CoordinateState;
local util = require("helpers.util");

---@class CoordinateReturn
---@field state CoordinateState -- PENDING, GRANTED, EXPIRED
---@field tid string? -- the ticket id
---@field message string? -- optional message, for example if the ticket is expired, this can be used to indicate why

---@param ctx Context
---@param tid string
---@param cost string? -- Request / ticket cost, if not provided defaults to 1
---@param priority string? -- If a fresh ticket is created it's inserted into the queue with this priority,
---@returns CoordinateReturn
local function coordinate(ctx, tid, cost, priority)
    local now = ctx.now_ms;
    local dimensions = bucket.get_dimensions(ctx);

    -- Stage 1. refill bucket dimensions where applicable
    for dimension, state in pairs(dimensions) do
        local strategy_handler = strategy.get_handler(dimension);
        local dimension_strategy_config = ctx.config.default_dimension_strategy_config[dimension];
        local new_state = strategy_handler.refill(ctx, dimension_strategy_config, state);
        strategy_handler.save_state(ctx, dimension, new_state);
        dimensions[dimension] = new_state;
    end

    -- Stage 2. Trim leases, removing expired tickets (exluding the passed ticket) from queues, bucket hset, and signals
    -- get the expired tickets
    local tickets = bucket.get_tickets(ctx);
    local expired_tickets = bucket.get_expired_leases(ctx);
    for expired_tid in pairs(expired_tickets) do
        if expired_tid ~= tid then
            local expired_tid_signal_key = bucket.build_ticket_signal_key(ctx.bucket_id, expired_tid);
            local ticket_data = tickets[expired_tid];
            local ticket_priority = ticket_data.priority;
            local queue_key = bucket.build_queue_key(ctx.bucket_id, ticket_priority);

            redis.call("ZREM", ctx.leases_key, expired_tid);  -- remove the lease for ticket
            redis.call("ZREM", queue_key, expired_tid);       -- remove the ticket from the queue
            redis.call("DEL", expired_tid_signal_key);        -- remove the signal for the ticket
            redis.call("HDEL", ctx.tickets_key, expired_tid); -- finally, remove the ticket from the ticket list
        end
    end

    -- Stage 3. Check ticket state, if not present, create a new ticket and enqueue it, if present, check if expired
    local expiration_time = expired_tickets[tid];
    if expiration_time ~= nil then
        -- Ticket has expired, return EXPIRED state and the ticket id
        ---@type CoordinateReturn
        return {
            state = CoordinateState.INVALID,
            tid = tid,
            message = "Ticket " .. tid .. " expired (" .. tonumber(expiration_time) .. ")",
        };
    end

    local ticket = tickets[tid];
    if ticket == nil then
        local determined_priority = priority or bucket.get_lowest_priority(ctx);
        ticket = {
            tid = tid,
            cost = tonumber(cost) or 1,
            priority = determined_priority,
        }
        redis.call("HSET", ctx.tickets_key, tid, cjson.encode(ticket));


        -- Increment the counter for the queue, and use that as the score for the ticket in the queue (to maintain FIFO order)
        -- then push the ticket into the queue for the determined_priority priority
        local queue_key = bucket.build_queue_key(ctx.bucket_id, determined_priority);
        local queue_key_counter_key = bucket.build_queue_counter_key(ctx.bucket_id, determined_priority);

        local score = redis.call("INCR", queue_key_counter_key);

        redis.call("ZADD", queue_key, score, tid);
    end

    local new_expiration_time = util.calc_expiration_time(now);

    -- Refresh the ticket's lease, if it exists, or create a new lease for it
    redis.call("ZADD", ctx.leases_key, new_expiration_time, tid);

    -- Stage 4. Drain queues, incrementing capacity for each dimension

    -- Go through each dimension checking

    -- Stage 5. Signal all drained tickets

    -- Finally, return the ticket state (PENDING, GRANTED, EXPIRED)
end

return {
    coordinate = coordinate
}
