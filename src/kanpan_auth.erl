-module(kanpan_auth).
-moduledoc """
The guard in front of every API route, as Nova security callbacks.

A request names its token as `Authorization: Bearer <token>`; no cookie is
read, so a page from another site cannot act with the operator's rights. The
`Host` must be one kanpan answers to, which stops DNS rebinding, and a
request with a body must be `application/json` and, if it carries an
`Origin`, come from that same host.
""".

-export([operator/1, anyone/1, hosts/1]).

-spec operator(cowboy_req:req()) -> {true, map()} | {false, integer(), map(), binary()}.
operator(Req) ->
    guard(Req, [operator]).

-spec anyone(cowboy_req:req()) -> {true, map()} | {false, integer(), map(), binary()}.
anyone(Req) ->
    guard(Req, [operator, agent]).

guard(Req, Roles) ->
    Host = cowboy_req:header(~"host", Req, ~""),
    {_, Port} = cowboy_req:sock(Req),
    case lists:member(Host, hosts(Port)) of
        false ->
            refuse(421, ~"unknown host");
        true ->
            case body_ok(Req, Host) of
                false ->
                    refuse(415, ~"a request with a body must be application/json from this origin");
                true ->
                    case kanpan_config:check(bearer(Req), Roles) of
                        {ok, Role} -> {true, #{role => Role}};
                        error -> refuse(401, ~"a valid token is required")
                    end
            end
    end.

bearer(Req) ->
    case cowboy_req:header(~"authorization", Req, ~"") of
        <<"Bearer ", Token/binary>> -> Token;
        _ -> ~""
    end.

body_ok(#{method := Method} = Req, Host) when
    Method =:= ~"POST"; Method =:= ~"PUT"; Method =:= ~"DELETE"
->
    json(cowboy_req:header(~"content-type", Req, ~"")) andalso
        origin(cowboy_req:header(~"origin", Req, undefined), Host);
body_ok(_, _) ->
    true.

json(<<"application/json", _/binary>>) -> true;
json(_) -> false.

origin(undefined, _) ->
    true;
origin(Origin, Host) ->
    Origin =:= <<"http://", Host/binary>> orelse Origin =:= <<"https://", Host/binary>>.

-doc "The `Host` headers kanpan answers to: loopback on the port the request came in on, and the `hosts` env.".
-spec hosts(inet:port_number()) -> [binary()].
hosts(Number) ->
    Port = integer_to_binary(Number),
    Extra =
        case application:get_env(kanpan, hosts) of
            {ok, L} when is_list(L) -> [unicode_bin(H) || H <- L];
            _ -> []
        end,
    [<<"127.0.0.1:", Port/binary>>, <<"localhost:", Port/binary>> | Extra].

unicode_bin(H) ->
    case unicode:characters_to_binary(H) of
        B when is_binary(B) -> B
    end.

refuse(Status, Message) ->
    {false, Status, #{~"content-type" => ~"application/json"},
        iolist_to_binary(json:encode(#{error => Message}))}.
