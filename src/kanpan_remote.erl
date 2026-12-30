-module(kanpan_remote).
-moduledoc """
The deck on a phone: a second listener, TLS only, on the address the mesh
(NetBird, Tailscale) gives this machine, for devices paired with
`kanpan pair` (docs/adr/0005).

It is set in `remote.json` in kanpan's directory:

    {"ip": "100.82.239.217", "port": 4443, "host": "kanpan.example.com",
     "cert": "/path/fullchain.pem", "key": "/path/key.pem"}

The address must be in 100.64.0.0/10, the range mesh networks hand out, so
the deck is never put on a LAN or the internet by a typo. The listener is
started once the address is up on this machine, checked again every thirty
seconds, so a mesh that comes up after kanpan does is found. Without the
file there is no listener and nothing changes.

On that listener only the operator's rights count, the only `Host` is
`host:port`, and a body needs the `Origin` `https://host:port`.

This process also takes the pairing codes, one at a time.
""".
-behaviour(gen_server).

-export([start_link/0, at/1, read/0, config/1, pair/1, url/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-include_lib("kernel/include/file.hrl").
-include_lib("kernel/include/logger.hrl").

-define(RETRY, 30000).
-define(PEM_DAY, 86400000).

-type conf() :: #{
    ip := inet:ip4_address(),
    port := inet:port_number(),
    host := binary(),
    cert := binary(),
    key := binary()
}.

-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "The `Host` the remote listener answers to, when `Port` is its port.".
-spec at(inet:port_number()) -> {ok, binary()} | none.
at(Port) ->
    case application:get_env(kanpan, remote) of
        {ok, #{port := Port, host := Host}} when is_binary(Host) -> {ok, Host};
        _ -> none
    end.

-doc "The URL a phone opens, from `remote.json`.".
-spec url() -> {ok, binary()} | {error, binary()}.
url() ->
    case read() of
        {ok, #{host := Host, port := Port}} ->
            {ok, <<"https://", Host/binary, ":", (integer_to_binary(Port))/binary>>};
        none ->
            {error, ~"no remote.json in kanpan's directory"};
        {error, _} = E ->
            E
    end.

-doc "Trade a pairing code for a device token.".
-spec pair(binary()) -> {ok, binary(), binary()} | error.
pair(Code) ->
    case gen_server:call(?MODULE, {pair, Code}) of
        {ok, Name, Token} when is_binary(Name), is_binary(Token) -> {ok, Name, Token};
        _ -> error
    end.

-doc "`remote.json`, checked, or `none` when there is no such file.".
-spec read() -> {ok, conf()} | none | {error, binary()}.
read() ->
    case file:read_file(filename:join(kanpan_config:dir(), ~"remote.json")) of
        {ok, Bin} ->
            case kanpan_json:decode(Bin) of
                {ok, #{} = J} -> config(J);
                _ -> {error, ~"remote.json is not a JSON object"}
            end;
        {error, enoent} ->
            none;
        {error, _} ->
            {error, ~"remote.json cannot be read"}
    end.

-doc "The settings in a decoded `remote.json`, checked.".
-spec config(#{binary() => json:decode_value()}) -> {ok, conf()} | {error, binary()}.
config(#{~"ip" := Ip, ~"port" := Port, ~"host" := Host, ~"cert" := Cert, ~"key" := Key}) when
    is_binary(Ip), is_integer(Port), is_binary(Host), is_binary(Cert), is_binary(Key)
->
    case inet:parse_ipv4strict_address(binary_to_list(Ip)) of
        {ok, {100, B, _, _} = Addr} when B >= 64, B =< 127 ->
            case Port >= 1024 andalso Port =< 65535 andalso Port =/= kanpan_config:port() of
                false ->
                    {error, ~"port must be 1024 to 65535 and not the local port"};
                true ->
                    case {hostname(Host), absolute(Cert), absolute(Key)} of
                        {true, true, true} ->
                            {ok, #{
                                ip => Addr, port => Port, host => Host, cert => Cert, key => Key
                            }};
                        {false, _, _} ->
                            {error, ~"host must be a DNS name"};
                        _ ->
                            {error, ~"cert and key must be absolute paths"}
                    end
            end;
        _ ->
            {error, ~"ip must be an IPv4 address in 100.64.0.0/10"}
    end;
config(_) ->
    {error, ~"remote.json needs ip, port, host, cert and key"}.

hostname(Host) ->
    Labels = binary:split(Host, ~".", [global]),
    byte_size(Host) =< 253 andalso length(Labels) >= 2 andalso labels(Labels).

-spec labels([binary()]) -> boolean().
labels([]) ->
    true;
labels([<<C, _/binary>> = L | Rest]) when C =/= $-, byte_size(L) =< 63 ->
    kanpan_config:name(L) andalso labels(Rest);
labels(_) ->
    false.

absolute(<<$/, _/binary>> = P) -> not lists:member(~"..", filename:split(P));
absolute(_) -> false.

-spec init([]) -> {ok, #{bound := boolean()}}.
init([]) ->
    self() ! bind,
    erlang:send_after(?PEM_DAY, self(), pem),
    {ok, #{bound => false}}.

-spec handle_call(term(), gen_server:from(), map()) -> {reply, term(), map()}.
handle_call({pair, Code}, _From, S) when is_binary(Code) ->
    {reply, kanpan_config:paired(Code, erlang:system_time(second)), S};
handle_call(_, _From, S) ->
    {reply, error, S}.

-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast(_, S) ->
    {noreply, S}.

-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info(bind, #{bound := false} = S) ->
    {noreply, S#{bound := bind()}};
handle_info(pem, S) ->
    _ = ssl:clear_pem_cache(),
    erlang:send_after(?PEM_DAY, self(), pem),
    {noreply, S};
handle_info(_, S) ->
    {noreply, S}.

bind() ->
    case read() of
        none ->
            later();
        {error, Reason} ->
            ?LOG_WARNING(#{msg => ~"remote not started", reason => Reason}),
            later();
        {ok, #{ip := Ip} = C} ->
            case local(Ip) andalso private(maps:get(key, C)) of
                true ->
                    listen(C);
                false ->
                    later()
            end
    end.

later() ->
    erlang:send_after(?RETRY, self(), bind),
    false.

local(Ip) ->
    case inet:getifaddrs() of
        {ok, Ifs} ->
            lists:any(
                fun({_, Opts}) -> is_list(Opts) andalso lists:member({addr, Ip}, Opts) end, Ifs
            );
        _ ->
            false
    end.

private(Key) ->
    case file:read_file_info(Key) of
        {ok, #file_info{mode = Mode}} when Mode band 8#077 =:= 0 ->
            true;
        {ok, _} ->
            ?LOG_WARNING(#{
                msg => ~"remote not started", reason => ~"the key file is readable by others"
            }),
            false;
        {error, _} ->
            ?LOG_WARNING(#{msg => ~"remote not started", reason => ~"the key file cannot be read"}),
            false
    end.

listen(#{ip := Ip, port := Port, host := Host, cert := Cert, key := Key}) ->
    Tls = #{
        certfile => binary_to_list(Cert),
        keyfile => binary_to_list(Key),
        versions => ['tlsv1.3']
    },
    Conf = #{ip => Ip, use_ssl => true, ssl_port => Port, ssl_options => Tls},
    case nova_sup:add_application(kanpan, Conf) of
        {ok, _, _, _} ->
            application:set_env(kanpan, remote, #{host => Host, port => Port}),
            ?LOG_NOTICE(#{msg => ~"remote listening", host => Host, port => Port}),
            true;
        {error, Reason} ->
            ?LOG_WARNING(#{msg => ~"remote not started", reason => Reason}),
            later()
    end.
