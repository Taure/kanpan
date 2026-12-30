-module(kanpan_auth).
-moduledoc """
The guard in front of every API route, as Nova security callbacks.

A request names its token as `Authorization: Bearer <token>`; no cookie is
read, so a page from another site cannot act with the operator's rights. The
`Host` must be one kanpan answers to, which stops DNS rebinding, and a
request with a body must be `application/json` and, if it carries an
`Origin`, come from that same host.

On the remote listener (`kanpan_remote`) only the operator's rights count,
and a named agent's made for the mesh (ADR 0010); `Host` must be the remote
host and port, and an `Origin` must be its
`https` origin. Pairing there needs no token, only those checks.
""".

-export([operator/1, anyone/1, talk/1, pairing/1, hosts/1]).

-spec operator(cowboy_req:req()) -> {true, map()} | {false, integer(), map(), binary()}.
operator(Req) ->
    guard(Req, [operator], unnamed).

-spec anyone(cowboy_req:req()) -> {true, map()} | {false, integer(), map(), binary()}.
anyone(Req) ->
    guard(Req, [operator, agent], unnamed).

-doc "The cards and threads routes: the operator, any agent, and a named agent (ADR 0009).".
-spec talk(cowboy_req:req()) -> {true, map()} | {false, integer(), map(), binary()}.
talk(Req) ->
    guard(Req, [operator, agent], named).

-doc "Only on the remote listener, with no token: the pairing request.".
-spec pairing(cowboy_req:req()) -> {true, map()} | {false, integer(), map(), binary()}.
pairing(Req) ->
    case place(Req) of
        {ok, true} -> {true, #{role => none}};
        {ok, false} -> refuse(404, ~"not here");
        Refused -> Refused
    end.

guard(Req, Roles, Named) ->
    case place(Req) of
        {ok, Remote} ->
            Allowed =
                case Remote of
                    true -> [R || R <- Roles, R =:= operator];
                    false -> Roles
                end,
            Token = bearer(Req),
            case kanpan_config:check(Token, Allowed) of
                {ok, operator} ->
                    {true, #{role => operator, device => device(Token), remote => Remote}};
                {ok, agent} ->
                    {true, #{role => agent, device => none, name => none, remote => Remote}};
                error ->
                    named(Token, lists:member(agent, Roles), Named, Remote)
            end;
        Refused ->
            Refused
    end.

%% A named agent (ADR 0009) asks and talks: only the routes `talk/1` guards,
%% as Nova matched them, so no spelling of a path reaches another. On the
%% remote listener only one made for the mesh counts (ADR 0010).
named(Token, true, Named, Remote) ->
    case kanpan_config:agent(Token) of
        {ok, _, local} when Remote ->
            refuse(401, ~"a valid token is required");
        {ok, Name, _} when Named =:= named ->
            {true, #{role => agent, device => none, name => Name, remote => Remote}};
        {ok, _, _} ->
            refuse(403, ~"a named agent asks and talks; nothing else");
        none ->
            refuse(401, ~"a valid token is required")
    end;
named(_, false, _, _) ->
    refuse(401, ~"a valid token is required").

device(Token) ->
    case kanpan_config:device(Token) of
        {ok, Name} -> Name;
        none -> none
    end.

%% Which listener took the request decides the rules: the remote one by its
%% address and port, loopback by its address. Any other is refused, so a
%% listener kanpan no longer knows as remote never gets the loopback rules.
place(Req) ->
    Host = authority(Req),
    {Local, Port} = cowboy_req:sock(Req),
    Rules =
        case {kanpan_remote:at(Local, Port), loopback(Local)} of
            {{ok, R}, _} ->
                Here = <<R/binary, ":", (integer_to_binary(Port))/binary>>,
                {[Here], [<<"https://", Here/binary>>], true};
            {none, true} ->
                {hosts(Port), [<<"http://", Host/binary>>, <<"https://", Host/binary>>], false};
            {none, false} ->
                unknown
        end,
    case Rules of
        unknown ->
            refuse(421, ~"unknown listener");
        {Hosts, Origins, Remote} ->
            case lists:member(Host, Hosts) of
                false ->
                    refuse(421, ~"unknown host");
                true ->
                    case body_ok(Req, Origins) of
                        false ->
                            refuse(
                                415,
                                ~"a request with a body must be application/json from this origin"
                            );
                        true ->
                            {ok, Remote}
                    end
            end
    end.

loopback({127, _, _, _}) -> true;
loopback({0, 0, 0, 0, 0, 0, 0, 1}) -> true;
loopback(_) -> false.

%% The host and port the request names: the Host header in HTTP/1.1, the
%% :authority pseudo-header in HTTP/2, as Cowboy parsed them.
authority(#{host := H, port := P}) when is_binary(H), is_integer(P) ->
    <<H/binary, ":", (integer_to_binary(P))/binary>>;
authority(_) ->
    ~"".

bearer(Req) ->
    case cowboy_req:header(~"authorization", Req, ~"") of
        <<"Bearer ", Token/binary>> -> Token;
        _ -> ~""
    end.

body_ok(#{method := Method} = Req, Origins) when
    Method =:= ~"POST"; Method =:= ~"PUT"; Method =:= ~"DELETE"
->
    json(cowboy_req:header(~"content-type", Req, ~"")) andalso
        origin(cowboy_req:header(~"origin", Req, undefined), Origins);
body_ok(_, _) ->
    true.

json(<<"application/json", _/binary>>) -> true;
json(_) -> false.

origin(undefined, _) ->
    true;
origin(Origin, Origins) ->
    lists:member(Origin, Origins).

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
