-module(kanpan_push).
-moduledoc """
Web Push to the operator's browsers and phones: when a card opens, each
subscription gets "N cards wait", end-to-end encrypted for that browser
(`kanpan_webpush`), so the push service carries it without reading it. No
agent text is ever in a push: a lock screen shows only the count.

Cards that open within two seconds of each other make one push, and a
device gets at most one push a minute, so an agent opening card after card
cannot make a phone buzz on end. A push
service that answers 404 or 410 has dropped the subscription, so kanpan
drops it too, as it does those of a device that was unlinked.

Subscriptions go only to the push services of Chrome, Firefox, Safari and
Edge, so a token holder cannot point kanpan's requests anywhere else. At
most eight are kept, in `push.json` (0600); the VAPID key pair that signs
every push is in `vapid.json` (0600).
""".
-behaviour(gen_server).

-export([start_link/0, key/0, subscribe/2, unsubscribe/1, opened/2, test/0]).
-export([subscription/1, allowed/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, format_status/1]).

-include_lib("kernel/include/logger.hrl").

-define(MAX, 8).
-define(QUIET, 2000).
-define(GAP, 60000).
-define(SUBJECT, ~"https://github.com/Taure/kanpan").
-define(SERVICES, [
    ~"fcm.googleapis.com", ~"updates.push.services.mozilla.com", ~"web.push.apple.com"
]).

-type sub() :: #{
    device := binary() | none,
    endpoint := binary(),
    p256dh := binary(),
    auth := binary()
}.

-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "The public VAPID key a browser subscribes with, base64url.".
-spec key() -> binary().
key() ->
    case gen_server:call(?MODULE, key) of
        K when is_binary(K) -> K
    end.

-doc "Keep the subscription in `Body`, as `PushSubscription.toJSON()` gives it.".
-spec subscribe(binary() | none, #{binary() => json:decode_value()}) -> ok | {error, binary()}.
subscribe(Device, Body) ->
    case subscription(Body) of
        {ok, Sub} -> done(gen_server:call(?MODULE, {subscribe, Sub#{device := Device}}));
        {error, _} = E -> E
    end.

-spec unsubscribe(binary()) -> ok.
unsubscribe(Endpoint) ->
    ok = done(gen_server:call(?MODULE, {unsubscribe, Endpoint})).

done(ok) -> ok;
done({error, R}) when is_binary(R) -> {error, R}.

-doc "A card has opened or an agent has spoken; `Open` cards and `Unread` messages now wait.".
-spec opened(non_neg_integer(), non_neg_integer()) -> ok.
opened(Open, Unread) ->
    gen_server:cast(?MODULE, {opened, Open, Unread}).

-doc "Push now, to see that it arrives.".
-spec test() -> ok.
test() ->
    gen_server:cast(?MODULE, test).

-doc "A subscription from untrusted JSON, checked.".
-spec subscription(#{binary() => json:decode_value()}) -> {ok, sub()} | {error, binary()}.
subscription(#{~"endpoint" := E, ~"keys" := #{~"p256dh" := P, ~"auth" := A}}) when
    is_binary(E), is_binary(P), is_binary(A), byte_size(E) =< 1024
->
    case {allowed(E), kanpan_webpush:unb64(P), kanpan_webpush:unb64(A)} of
        {false, _, _} ->
            {error, ~"not a push service kanpan sends to"};
        {true, {ok, <<4, _:64/binary>> = Key}, {ok, <<_:16/binary>> = Auth}} ->
            {ok, #{device => none, endpoint => E, p256dh => Key, auth => Auth}};
        _ ->
            {error, ~"the subscription keys are not P-256 and 16 bytes"}
    end;
subscription(_) ->
    {error, ~"a subscription needs endpoint, keys.p256dh and keys.auth"}.

-doc "Whether `Endpoint` is an HTTPS URL of a known push service, on port 443.".
-spec allowed(binary()) -> boolean().
allowed(Endpoint) ->
    case uri_string:parse(Endpoint) of
        #{scheme := ~"https", host := Host} = U when is_binary(Host) ->
            not maps:is_key(userinfo, U) andalso maps:get(port, U, 443) =:= 443 andalso
                binary:match(Host, ~"%") =:= nomatch andalso service(string:lowercase(Host));
        _ ->
            false
    end.

service(Host) when is_binary(Host) ->
    lists:member(Host, ?SERVICES) orelse
        (byte_size(Host) > 19 andalso
            binary:part(Host, byte_size(Host), -19) =:= ~".notify.windows.com");
service(_) ->
    false.

-spec init([]) -> {ok, map()}.
init([]) ->
    {ok, _} = application:ensure_all_started([inets, ssl]),
    {ok, #{keys => vapid(), subs => load(), open => 0, unread => 0, timer => none, last => none}}.

-spec handle_call(term(), gen_server:from(), map()) -> {reply, term(), map()}.
handle_call(key, _From, #{keys := {Public, _}} = S) ->
    {reply, kanpan_webpush:b64(Public), S};
handle_call({subscribe, #{endpoint := E} = Sub}, _From, #{subs := Subs} = S) ->
    Rest = [X || #{endpoint := E2} = X <- Subs, E2 =/= E],
    case length(Rest) >= ?MAX of
        true ->
            {reply, {error, ~"eight devices get pushes already"}, S};
        false ->
            {reply, ok, saved(S#{subs := Rest ++ [Sub]})}
    end;
handle_call({unsubscribe, E}, _From, #{subs := Subs} = S) ->
    {reply, ok, saved(S#{subs := [X || #{endpoint := E2} = X <- Subs, E2 =/= E]})};
handle_call(_, _From, S) ->
    {reply, {error, ~"unknown"}, S}.

-spec handle_cast(term(), map()) -> {noreply, map()}.
%% Monotonic time may start far below zero, so the first push only waits
%% out the quiet time.
handle_cast({opened, Open, Unread}, #{timer := none, last := Last} = S) ->
    Wait =
        case Last of
            L when is_integer(L) -> left(L + ?GAP - erlang:monotonic_time(millisecond));
            none -> ?QUIET
        end,
    {noreply, S#{open := Open, unread => Unread, timer := erlang:send_after(Wait, self(), push)}};
handle_cast({opened, Open, Unread}, S) ->
    {noreply, S#{open := Open, unread => Unread}};
handle_cast(test, S) ->
    self() ! push,
    {noreply, S};
handle_cast(_, S) ->
    {noreply, S}.

-spec left(integer()) -> pos_integer().
left(Ms) when Ms > ?QUIET -> Ms;
left(_) -> ?QUIET.

-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info(push, #{subs := Subs0, keys := Keys, open := Open} = S) ->
    Unread = maps:get(unread, S, 0),
    Known = kanpan_config:devices(),
    Subs = [X || #{device := D} = X <- Subs0, D =:= none orelse lists:member(D, Known)],
    Body = iolist_to_binary(json:encode(#{open => Open, unread => Unread})),
    _ = [spawn_monitor(fun() -> exit(deliver(Sub, Body, Keys)) end) || Sub <- Subs],
    {noreply, saved(S#{subs := Subs, timer := none, last := erlang:monotonic_time(millisecond)})};
handle_info({'DOWN', _, process, _, {gone, E}}, #{subs := Subs} = S) ->
    {noreply, saved(S#{subs := [X || #{endpoint := E2} = X <- Subs, E2 =/= E]})};
handle_info({'DOWN', _, process, _, _}, S) ->
    {noreply, S};
handle_info(_, S) ->
    {noreply, S}.

-doc "The state and last message as a crash report or `sys:get_state` shows them: no keys, no endpoints.".
-spec format_status(map()) -> map().
format_status(#{state := #{subs := Subs} = S} = Status) when is_list(Subs) ->
    message(Status#{state := S#{keys := redacted, subs := length(Subs)}});
format_status(Status) ->
    message(Status).

message(#{message := {subscribe, _}} = Status) -> Status#{message := {subscribe, redacted}};
message(#{message := {unsubscribe, _}} = Status) -> Status#{message := {unsubscribe, redacted}};
message(Status) -> Status.

deliver(#{endpoint := E, p256dh := Ua, auth := Auth}, Body, Keys) ->
    Host = host(E),
    Sealed = kanpan_webpush:encrypt(
        Body, Ua, Auth, kanpan_webpush:keys(), crypto:strong_rand_bytes(16)
    ),
    Headers = [
        {"authorization", binary_to_list(kanpan_webpush:vapid(E, Keys, ?SUBJECT, now_s()))},
        {"content-encoding", "aes128gcm"},
        {"ttl", "3600"},
        {"urgency", "high"},
        {"topic", "cards"}
    ],
    Req = {binary_to_list(E), Headers, "application/octet-stream", Sealed},
    Opts = [{timeout, 15000}, {connect_timeout, 10000}, {autoredirect, false}, {ssl, tls(Host)}],
    case httpc:request(post, Req, Opts, [{body_format, binary}]) of
        {ok, {{_, Status, _}, _, _}} when Status >= 200, Status < 300 ->
            normal;
        {ok, {{_, Status, _}, _, _}} when Status =:= 404; Status =:= 410 ->
            ?LOG_INFO(#{msg => ~"push subscription gone", service => Host}),
            {gone, E};
        {ok, {{_, Status, _}, _, _}} ->
            ?LOG_WARNING(#{msg => ~"push refused", service => Host, status => Status}),
            normal;
        {error, Reason} ->
            ?LOG_WARNING(#{msg => ~"push failed", service => Host, reason => Reason}),
            normal
    end.

host(E) ->
    case uri_string:parse(E) of
        #{host := H} when is_binary(H) -> H;
        _ -> ~""
    end.

tls(Host) ->
    [
        {verify, verify_peer},
        {cacerts, public_key:cacerts_get()},
        {server_name_indication, binary_to_list(Host)},
        {customize_hostname_check, [{match_fun, public_key:pkix_verify_hostname_match_fun(https)}]},
        {versions, ['tlsv1.3', 'tlsv1.2']}
    ].

now_s() ->
    erlang:system_time(second).

vapid() ->
    Path = <<(kanpan_config:dir())/binary, "/vapid.json">>,
    case file:read_file(Path) of
        {ok, Bin} ->
            {ok, #{~"public" := P, ~"private" := K}} = kanpan_json:decode(Bin),
            {ok, Public} = kanpan_webpush:unb64(text(P)),
            {ok, Private} = kanpan_webpush:unb64(text(K)),
            {Public, Private};
        {error, enoent} ->
            {Public, Private} = kanpan_webpush:keys(),
            ok = kanpan_config:keep(
                Path,
                json:encode(#{
                    public => kanpan_webpush:b64(Public), private => kanpan_webpush:b64(Private)
                })
            ),
            {Public, Private}
    end.

text(B) when is_binary(B) -> B.

load() ->
    case file:read_file(path()) of
        {ok, Bin} ->
            case kanpan_json:decode(Bin) of
                {ok, L} when is_list(L) -> lists:filtermap(fun stored/1, L);
                _ -> []
            end;
        {error, _} ->
            []
    end.

stored(#{~"device" := D} = J) ->
    case subscription(J) of
        {ok, Sub} when is_binary(D) -> {true, Sub#{device := D}};
        {ok, Sub} -> {true, Sub};
        {error, _} -> false
    end;
stored(_) ->
    false.

saved(#{subs := Subs} = S) ->
    Json = [
        #{
            device =>
                case D of
                    none -> null;
                    _ -> D
                end,
            endpoint => E,
            keys => #{p256dh => kanpan_webpush:b64(P), auth => kanpan_webpush:b64(A)}
        }
     || #{device := D, endpoint := E, p256dh := P, auth := A} <- Subs
    ],
    ok = kanpan_config:keep(path(), json:encode(Json)),
    S.

path() ->
    <<(kanpan_config:dir())/binary, "/push.json">>.
