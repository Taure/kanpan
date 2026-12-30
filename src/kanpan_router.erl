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
                {"/sw.js", "static/sw.js", #{mimetype => ~"text/javascript"}},
                {"/assets/[...]", "static/assets"}
            ]
        },
        #{
            prefix => "",
            security => fun kanpan_auth:pairing/1,
            plugins => [{pre_request, kanpan_headers, #{}}],
            routes => [
                {"/pair", fun kanpan_api:pair/1, #{methods => [post]}}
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
                {"/brief", fun kanpan_api:brief/1, #{methods => [get]}},
                {"/push/key", fun kanpan_api:push_key/1, #{methods => [get]}},
                {"/push", fun kanpan_api:push/1, #{methods => [post, delete]}},
                {"/push/test", fun kanpan_api:push_test/1, #{methods => [post]}},
                {"/devices", fun kanpan_api:devices/1, #{methods => [get, post]}},
                {"/devices/:name", fun kanpan_api:unlink/1, #{methods => [delete]}},
                {"/goals", fun kanpan_api:goal/1, #{methods => [post]}},
                {"/voice", fun kanpan_api:voice/1, #{methods => [get, post]}},
                {"/fleet", fun kanpan_api:fleet/1, #{methods => [get]}},
                {"/fleet/spawn", fun kanpan_api:new/1, #{methods => [post]}},
                {"/fleet/:id/retire", fun kanpan_api:retire/1, #{methods => [post]}},
                {"/fleet/:id/send", fun kanpan_api:send/1, #{methods => [post]}},
                {"/fleet/:id/charter", fun kanpan_api:charter/1, #{methods => [post]}},
                {"/flows/:id/files/:name", fun kanpan_api:flow_file/1, #{methods => [get]}}
            ]
        },
        #{
            prefix => "/api",
            security => fun kanpan_auth:talk/1,
            plugins => [{pre_request, kanpan_headers, #{}}],
            routes => [
                {"/cards", fun kanpan_api:ask/1, #{methods => [post]}},
                {"/cards/:id", fun kanpan_api:card/1, #{methods => [get]}},
                {"/cards/:id/:action", fun kanpan_api:act/1, #{methods => [post]}},
                {"/threads", fun kanpan_api:open_thread/1, #{methods => [post]}},
                {"/threads/:id", fun kanpan_api:thread/1, #{methods => [get]}},
                {"/threads/:id/:action", fun kanpan_api:thread_act/1, #{methods => [post]}}
            ]
        }
    ].
