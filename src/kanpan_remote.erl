-module(kanpan_remote).
-moduledoc """
The deck on a phone: a second listener, TLS only, on the address the mesh
(NetBird, Tailscale) gives this machine, for devices paired from the deck
(docs/adr/0005).

It is set in `remote.json` in kanpan's directory:

    {"interface": "wt0", "ip": "100.82.239.217", "port": 4443,
     "host": "kanpan.example.com",
     "cert": "/path/fullchain.pem", "key": "/path/key.pem"}

The address must be in 100.64.0.0/10, the range mesh networks hand out, and
it must be on the named interface, so a typo or a carrier's NAT address
cannot put the deck on a LAN or the internet. The listener is started once
the address is up, checked again every thirty seconds, so a mesh that comes
up after kanpan does is found. Without the file nothing changes.

On that listener only the operator's rights count, the only `Host` is
`host:port`, and a body needs the `Origin` `https://host:port`.

This process also keeps the one pairing code there may be, in memory only:
the operator makes it on the deck, it lasts ten minutes, and it dies after
one use or five wrong tries.
""".
-behaviour(gen_server).

-export([start_link/0, at/2, read/0, config/1, code/1, pair/1, url/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, format_status/1]).

-include_lib("kernel/include/file.hrl").
-include_lib("kernel/include/logger.hrl").

-define(RETRY, 30000).
-define(PEM_DAY, 86400000).
-define(CODE_SECONDS, 600).
-define(TRIES, 5).
-define(ALPHABET, ~"ABCDEFGHJKLMNPQRSTUVWXYZ23456789").

-type conf() :: #{
    interface := string(),
    ip := inet:ip4_address(),
    port := inet:port_number(),
    host := binary(),
    cert := binary(),
    key := binary()
}.

-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "The `Host` the remote listener answers to, when it is bound to `Ip` and `Port`.".
-spec at(inet:ip_address(), inet:port_number()) -> {ok, binary()} | none.
at(Ip, Port) ->
    case application:get_env(kanpan, remote) of
        {ok, #{ip := Ip, port := Port, host := Host}} when is_binary(Host) -> {ok, Host};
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

-doc "A new pairing code for the device `Name`, replacing any code not used.".
-spec code(binary()) -> {ok, binary()} | {error, binary()}.
code(Name) ->
    case gen_server:call(?MODULE, {code, Name}) of
        {ok, C} when is_binary(C) -> {ok, C};
        {error, R} when is_binary(R) -> {error, R}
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
config(#{
    ~"interface" := If,
    ~"ip" := Ip,
    ~"port" := Port,
    ~"host" := Host,
    ~"cert" := Cert,
    ~"key" := Key
}) when
    is_binary(If),
    is_binary(Ip),
    is_integer(Port),
    is_binary(Host),
    is_binary(Cert),
    is_binary(Key)
->
    case inet:parse_ipv4strict_address(binary_to_list(Ip)) of
        {ok, {100, B, _, _} = Addr} when B >= 64, B =< 127 ->
            case Port >= 1024 andalso Port =< 65535 andalso Port =/= kanpan_config:port() of
                false ->
                    {error, ~"port must be 1024 to 65535 and not the local port"};
                true ->
                    case {interface(If), hostname(Host), absolute(Cert), absolute(Key)} of
                        {true, true, true, true} ->
                            {ok, #{
                                interface => binary_to_list(If),
                                ip => Addr,
                                port => Port,
                                host => Host,
                                cert => Cert,
                                key => Key
                            }};
                        {false, _, _, _} ->
                            {error, ~"interface must be a network interface name"};
                        {_, false, _, _} ->
                            {error, ~"host must be a DNS name"};
                        _ ->
                            {error, ~"cert and key must be absolute paths"}
                    end
            end;
        _ ->
            {error, ~"ip must be an IPv4 address in 100.64.0.0/10"}
    end;
config(_) ->
    {error, ~"remote.json needs interface, ip, port, host, cert and key"}.

interface(If) ->
    byte_size(If) >= 1 andalso byte_size(If) =< 15 andalso
        lists:all(
            fun(C) ->
                (C >= $a andalso C =< $z) orelse (C >= $0 andalso C =< $9) orelse C =:= $- orelse
                    C =:= $_ orelse C =:= $.
            end,
            binary_to_list(If)
        ).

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

-spec init([]) -> {ok, map()}.
init([]) ->
    self() ! bind,
    erlang:send_after(?PEM_DAY, self(), pem),
    {ok, #{bound => false, pending => none}}.

-spec handle_call(term(), gen_server:from(), map()) -> {reply, term(), map()}.
handle_call({code, Name}, _From, S) when is_binary(Name) ->
    case kanpan_config:name(Name) of
        true ->
            Code = <<<<(binary:at(?ALPHABET, B rem 32))>> || <<B>> <= crypto:strong_rand_bytes(8)>>,
            Pending = #{
                name => Name,
                hash => crypto:hash(sha256, Code),
                until => erlang:monotonic_time(second) + ?CODE_SECONDS,
                tries => ?TRIES
            },
            ?LOG_NOTICE(#{msg => ~"pairing code made", device => Name}),
            {reply, {ok, Code}, S#{pending := Pending}};
        false ->
            {reply, {error, ~"a device name is 1 to 32 of a-z, 0-9 and -"}, S}
    end;
handle_call({pair, Given}, _From, #{pending := P} = S) when is_binary(Given) ->
    {Reply, Next} = paired(normal(Given), P, erlang:monotonic_time(second)),
    {reply, Reply, S#{pending := Next}};
handle_call(_, _From, S) ->
    {reply, error, S}.

normal(Given) ->
    string:uppercase(binary:replace(Given, [~"-", ~" "], ~"", [global])).

paired(_, none, _) ->
    {error, none};
paired(_, #{until := Until, name := Name}, Now) when Now >= Until ->
    ?LOG_NOTICE(#{msg => ~"pairing code expired", device => Name}),
    {error, none};
paired(Code, #{name := Name, hash := Hash, tries := Tries} = P, _) ->
    case is_binary(Code) andalso crypto:hash_equals(Hash, crypto:hash(sha256, Code)) of
        true ->
            case kanpan_config:enrol(Name) of
                {ok, Token} ->
                    ?LOG_NOTICE(#{msg => ~"device paired", device => Name}),
                    {{ok, Name, Token}, none};
                {error, _} ->
                    {error, none}
            end;
        false when Tries > 1 ->
            ?LOG_WARNING(#{msg => ~"wrong pairing code", device => Name}),
            {error, P#{tries := Tries - 1}};
        false ->
            ?LOG_WARNING(#{msg => ~"pairing code burnt by wrong tries", device => Name}),
            {error, none}
    end.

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

-spec format_status(map()) -> map().
format_status(#{state := #{pending := P} = S} = Status) ->
    Status#{state := S#{pending := P =/= none}};
format_status(Status) ->
    Status.

bind() ->
    case read() of
        none ->
            later();
        {error, Reason} ->
            ?LOG_WARNING(#{msg => ~"remote not started", reason => Reason}),
            later();
        {ok, #{interface := If, ip := Ip} = C} ->
            case local(Ip, If) andalso private(maps:get(key, C)) of
                true -> listen(C);
                false -> later()
            end
    end.

later() ->
    erlang:send_after(?RETRY, self(), bind),
    false.

local(Ip, If) ->
    case inet:getifaddrs() of
        {ok, Ifs} ->
            case lists:keyfind(If, 1, Ifs) of
                {_, Opts} when is_list(Opts) -> lists:member({addr, Ip}, Opts);
                _ -> false
            end;
        _ ->
            false
    end.

private(Key) ->
    case file:read_file_info(Key) of
        {ok, #file_info{mode = Mode}} when is_integer(Mode), Mode band 8#077 =:= 0 ->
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

%% The env is set before the listener accepts, so no request on it is ever
%% judged by the loopback rules.
listen(#{ip := Ip, port := Port, host := Host, cert := Cert, key := Key}) ->
    application:set_env(kanpan, remote, #{ip => Ip, host => Host, port => Port}),
    Tls = #{
        certfile => binary_to_list(Cert),
        keyfile => binary_to_list(Key),
        versions => ['tlsv1.3']
    },
    Conf = #{ip => Ip, use_ssl => true, ssl_port => Port, ssl_options => Tls},
    case nova_sup:add_application(kanpan, Conf) of
        {ok, _, _, _} ->
            ?LOG_NOTICE(#{msg => ~"remote listening", host => Host, port => Port}),
            true;
        {error, {already_started, kanpan}} ->
            true;
        {error, Reason} ->
            application:unset_env(kanpan, remote),
            ?LOG_WARNING(#{msg => ~"remote not started", reason => Reason}),
            later()
    end.
