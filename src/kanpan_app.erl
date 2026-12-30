-module(kanpan_app).

-behaviour(application).

-export([start/2, stop/1]).

start(_StartType, _StartArgs) ->
    _ = kanpan_config:token(agent),
    ok = kanpan_headers:install(),
    kanpan_sup:start_link().

stop(_State) ->
    ok.
