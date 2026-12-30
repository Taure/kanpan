-module(kanpan_headers).
-moduledoc """
Headers every response carries: no framing, no sniffing, no referrer, no
caching, and a content policy that allows only kanpan's own files.

Nova only runs route plugins for requests that match a route, so 404 and
405 answers never reach `pre_request/4`. `install/0` puts the headers on
Nova's `{status, Code}` handler as well, which is what Nova answers those
error responses with.
""".
-behaviour(nova_plugin).

-export([pre_request/4, plugin_info/0, headers/0, handle_status/3, install/0]).

-define(CSP, <<
    "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; "
    "img-src 'self'; manifest-src 'self'; worker-src 'self'; base-uri 'none'; form-action 'none'; "
    "frame-ancestors 'none'"
>>).

-spec pre_request(cowboy_req:req(), dynamic(), map(), dynamic()) ->
    {ok, cowboy_req:req(), dynamic()}.
pre_request(Req, _Env, _Options, State) ->
    {ok, cowboy_req:set_resp_headers(headers(), Req), State}.

-doc """
Replace Nova's `status` return handler with one that sets the headers first.
Call once at startup, after Nova is up.
""".
-spec install() -> ok.
install() ->
    ok = nova_handlers:unregister_handler(status),
    ok = nova_handlers:register_handler(status, {?MODULE, handle_status}).

-doc "The `{status, Code}` handler, with the headers set on the request.".
-spec handle_status(
    {status, integer()} | {status, integer(), map()} | {status, integer(), map(), binary() | map()},
    fun((cowboy_req:req()) -> term()),
    cowboy_req:req()
) -> {ok, cowboy_req:req()}.
handle_status(Return, Callback, Req) ->
    nova_basic_handler:handle_status(Return, Callback, cowboy_req:set_resp_headers(headers(), Req)).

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
        ~"cross-origin-resource-policy" => ~"same-origin",
        ~"permissions-policy" => ~"microphone=(self), camera=(), geolocation=(), payment=(), usb=()"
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
