-module(kanpan_router).
-behaviour(nova_router).

-export([routes/1]).

routes(_Environment) ->
    [
        #{
            prefix => "",
            security => false,
            plugins => [{pre_request, kanpan_headers, #{}}],
            routes => [
                {"/", "static/index.html"},
                {"/favicon.ico", "static/favicon.ico"},
                {"/manifest.json", "static/manifest.json", #{
                    mimetype => ~"application/manifest+json"
                }},
                {"/assets/[...]", "static/assets"}
            ]
        },
        #{
            prefix => "/api",
            security => fun kanpan_auth:anyone/1,
            plugins => [{pre_request, kanpan_headers, #{}}],
            routes => [
                {"/state", fun kanpan_api:state/1, #{methods => [get]}},
                {"/wait", fun kanpan_api:wait/1, #{methods => [get]}},
                {"/stats", fun kanpan_api:stats/1, #{methods => [get]}},
                {"/cards", fun kanpan_api:ask/1, #{methods => [post]}},
                {"/cards/:id", fun kanpan_api:card/1, #{methods => [get]}},
                {"/cards/:id/:action", fun kanpan_api:act/1, #{methods => [post]}},
                {"/fleet", fun kanpan_api:fleet/1, #{methods => [get]}},
                {"/fleet/spawn", fun kanpan_api:new/1, #{methods => [post]}},
                {"/fleet/:id/retire", fun kanpan_api:retire/1, #{methods => [post]}},
                {"/fleet/:id/send", fun kanpan_api:send/1, #{methods => [post]}},
                {"/fleet/:id/charter", fun kanpan_api:charter/1, #{methods => [post]}}
            ]
        }
    ].
