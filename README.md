# Raincheck

Raincheck is an easily extensible system for handling rate limiting across different services.
Backed by `redis`.

## Goals

1. Use redis as a central coordinator for rate limiting
2. Provide an extensible contract for setting up rate limiting against many apis
3. Offer a basic prioritization system for shaping your api load based
4. Near drop-in experience without having to stand up a proxy
