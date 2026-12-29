-module(kanpan_headers).
-moduledoc """
Headers every response carries: no framing, no sniffing, no referrer, no
caching, and a content policy that allows only kanpan's own files.
""".
-behaviour(nova_plugin).

-export([pre_request/4, plugin_info/0, headers/0]).

-define(CSP, <<
    "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; "
    "img-src 'self'; manifest-src 'self'; base-uri 'none'; form-action 'none'; "
    "frame-ancestors 'none'"
>>).

-spec pre_request(cowboy_req:req(), dynamic(), map(), dynamic()) ->
    {ok, cowboy_req:req(), dynamic()}.
pre_request(Req, _Env, _Options, State) ->
    {ok, cowboy_req:set_resp_headers(headers(), Req), State}.

-doc "The headers, by name.".
-spec headers() -> #{binary() => binary()}.
headers() ->
    #{
        ~"content-security-policy" => ?CSP,
        ~"x-frame-options" => ~"DENY",
        ~"x-content-type-options" => ~"nosniff",
        ~"referrer-policy" => ~"no-referrer",
        ~"cache-control" => ~"no-store",
        ~"cross-origin-opener-policy" => ~"same-origin",
        ~"cross-origin-resource-policy" => ~"same-origin"
    }.

-spec plugin_info() -> map().
plugin_info() ->
    #{
        title => ~"kanpan headers",
        version => ~"0.1.0",
        url => ~"https://github.com/Taure/kanpan",
        authors => [~"Daniel Widgren"],
        description => ~"Security headers on every response."
    }.
