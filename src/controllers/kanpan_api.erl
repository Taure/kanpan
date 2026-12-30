-module(kanpan_api).
-moduledoc """
The HTTP API. Every route is behind `kanpan_auth`; what a route lets an
agent do is decided here from the role of its token. An agent can ask, read
a card and wait for it, open a thread and talk in its own (ADR 0007), read
the fleet, record a charter, and propose a spawn or a retirement. Picking a card, acting on the fleet directly and the
screen's own reads are the operator's, as are the push subscriptions.

`POST /pair` takes no token: it trades a pairing code for a device token,
on the remote listener only.
""".

-export([
    state/1,
    wait/1,
    stats/1,
    brief/1,
    ask/1,
    card/1,
    act/1,
    open_thread/1,
    goal/1,
    voice/1,
    thread/1,
    thread_act/1,
    fleet/1,
    new/1,
    retire/1,
    send/1,
    flow_file/1,
    charter/1,
    push_key/1,
    push/1,
    push_test/1,
    pair/1,
    devices/1,
    unlink/1
]).

-include_lib("kernel/include/logger.hrl").

-define(MAX_BODY, 65536).
%% Two minutes of 16 kHz mono 16-bit PCM, as base64, with room for the JSON.
-define(MAX_VOICE, 5242880).

-spec state(cowboy_req:req()) -> tuple().
state(Req) ->
    operator(Req, fun() ->
        {json, 200, #{}, #{
            version => kanpan_feed:now(),
            deck => kanpan_deck:snapshot(),
            fleet => kanpan_fleet:snapshot()
        }}
    end).

-spec wait(cowboy_req:req()) -> tuple().
wait(Req) ->
    operator(Req, fun() ->
        Since = int(qs(~"since", Req), 0),
        Ms = int(qs(~"ms", Req), 25000),
        {json, 200, #{}, #{version => kanpan_feed:wait(Since, Ms)}}
    end).

-spec stats(cowboy_req:req()) -> tuple().
stats(Req) ->
    operator(Req, fun() ->
        case kanpan_deck:stats() of
            {ok, Kinds} -> {json, 200, #{}, #{kinds => Kinds}};
            {error, _} -> fail(500, ~"the journal could not be read")
        end
    end).

-spec brief(cowboy_req:req()) -> tuple().
brief(Req) ->
    operator(Req, fun() ->
        case kanpan_deck:brief(int(qs(~"since", Req), 0)) of
            {ok, Brief} -> {json, 200, #{}, Brief};
            {error, _} -> fail(500, ~"the journal could not be read")
        end
    end).

-spec ask(cowboy_req:req()) -> tuple().
ask(Req) ->
    with_body(Req, fun(In) ->
        spoken(Req, In, fun(Body) -> card_reply(kanpan_deck:ask(Body), 201) end)
    end).

-spec card(cowboy_req:req()) -> tuple().
card(#{bindings := #{~"id" := Id}} = Req) when is_binary(Id) ->
    case own(Req, kanpan_deck:card(Id), ~"no such card") of
        {error, _} = E ->
            card_reply(E, 200);
        Now ->
            case int(qs(~"wait", Req), 0) of
                0 -> card_reply(Now, 200);
                S when is_integer(S) -> card_reply(kanpan_deck:await(Id, min(S, 55) * 1000), 200)
            end
    end.

-spec act(cowboy_req:req()) -> tuple().
act(#{bindings := #{~"id" := Id, ~"action" := Action}} = Req) when is_binary(Id) ->
    operator(Req, fun() ->
        with_body(Req, fun(Body) ->
            Result =
                case Action of
                    ~"pick" ->
                        kanpan_deck:pick(
                            Id, maps:get(~"choice", Body, null), maps:get(~"note", Body, null)
                        );
                    ~"undo" ->
                        kanpan_deck:undo(Id);
                    ~"later" ->
                        kanpan_deck:later(Id);
                    ~"dismiss" ->
                        kanpan_deck:dismiss(Id);
                    _ ->
                        {error, ~"unknown action"}
                end,
            card_reply(Result, 200)
        end)
    end).

-spec open_thread(cowboy_req:req()) -> tuple().
open_thread(Req) ->
    with_body(Req, fun
        (#{~"goal" := _}) ->
            fail(400, ~"a goal is opened with /api/goals");
        (#{~"dir" := _}) ->
            fail(400, ~"a goal is opened with /api/goals");
        (In) ->
            spoken(Req, In, fun(Body) ->
                thread_reply(kanpan_deck:thread_open(Body, role(Req)), 201)
            end)
    end).

-spec goal(cowboy_req:req()) -> tuple().
goal(Req) ->
    operator(Req, fun() ->
        with_body(Req, fun(Body) -> thread_reply(kanpan_goal:start(Body), 201) end)
    end).

-doc "Speech to text on this machine (ADR 0011): whether it is set up, and a recording as text.".
-spec voice(cowboy_req:req()) -> tuple().
voice(#{method := ~"GET"} = Req) ->
    operator(Req, fun() -> {json, 200, #{}, #{on => kanpan_voice:on()}} end);
voice(Req) ->
    operator(Req, fun() ->
        with_body(Req, ?MAX_VOICE, 60000, fun
            (#{~"audio" := B64}) when is_binary(B64) ->
                try base64:decode(B64) of
                    Wav ->
                        case kanpan_voice:text(Wav) of
                            {ok, Text} -> {json, 200, #{}, #{text => Text}};
                            {error, busy} -> fail(503, ~"busy with another recording; try again");
                            {error, E} -> fail(400, E)
                        end
                catch
                    _:_ -> fail(400, ~"audio must be base64")
                end;
            (_) ->
                fail(400, ~"audio is required")
        end)
    end).

-spec thread(cowboy_req:req()) -> tuple().
thread(#{bindings := #{~"id" := Id}} = Req) when is_binary(Id) ->
    After = int(qs(~"after", Req), 0),
    case own(Req, kanpan_deck:thread(Id, After), ~"no such thread") of
        {error, _} = E ->
            thread_reply(E, 200);
        Now ->
            case int(qs(~"wait", Req), 0) of
                0 -> thread_reply(Now, 200);
                S -> thread_reply(kanpan_deck:thread_await(Id, After, min(S, 55) * 1000), 200)
            end
    end.

%% A named agent reads only the cards and threads it opened (ADR 0010); any
%% other reads as missing.
own(#{auth_data := #{name := Name}}, {ok, #{from := From}} = Found, Missing) when
    is_binary(Name)
->
    case <<"@", Name/binary>> of
        From -> Found;
        _ -> {error, Missing}
    end;
own(#{auth_data := #{name := Name}}, {ok, _}, Missing) when is_binary(Name) ->
    {error, Missing};
own(_, Result, _) ->
    Result.

-spec thread_act(cowboy_req:req()) -> tuple().
thread_act(#{bindings := #{~"id" := Id, ~"action" := Action}} = Req) when is_binary(Id) ->
    with_body(Req, fun(Body) ->
        case {Action, role(Req)} of
            {~"say", Who} ->
                spoken(Req, Body, fun(B) ->
                    thread_reply(kanpan_deck:thread_say(Id, B, Who), 200)
                end);
            {~"close", Who} ->
                spoken(Req, Body, fun(B) ->
                    thread_reply(kanpan_deck:thread_close(Id, B, Who), 200)
                end);
            {~"read", operator} ->
                thread_reply(kanpan_deck:thread_read(Id, int(maps:get(~"n", Body, null), 0)), 200);
            {~"read", agent} ->
                fail(403, ~"this is the operator's");
            _ ->
                fail(404, ~"unknown action")
        end
    end).

-spec fleet(cowboy_req:req()) -> tuple().
fleet(_Req) ->
    {json, 200, #{}, (kanpan_fleet:snapshot())#{roots => kanpan_config:roots()}}.

-spec new(cowboy_req:req()) -> tuple().
new(Req) ->
    with_body(Req, fun(In) ->
        spoken(Req, In, fun(Body) -> start(Req, Body) end)
    end).

start(Req, Body) ->
    case role(Req) of
        operator ->
            case kanpan_fleet:spawn_now(Body) of
                {ok, CardId} -> {json, 202, #{}, #{card => CardId}};
                {error, Reason} -> fail(400, Reason)
            end;
        agent ->
            case from(Body) of
                {ok, From} -> card_reply(kanpan_fleet:propose_spawn(Body, From), 201);
                error -> fail(400, ~"an agent names itself in from")
            end
    end.

-spec retire(cowboy_req:req()) -> tuple().
retire(#{bindings := #{~"id" := Sid}} = Req) ->
    session(Sid, fun(N) ->
        with_body(Req, fun(In) ->
            spoken(Req, In, fun(Body) -> retire(Req, N, Body) end)
        end)
    end).

retire(Req, N, Body) ->
    case role(Req) of
        operator ->
            done(kanpan_fleet:retire_now(N));
        agent ->
            case {from(Body), maps:get(~"reason", Body, ~"done")} of
                {{ok, From}, Reason} when is_binary(Reason) ->
                    card_reply(kanpan_fleet:propose_retire(N, From, Reason), 201);
                _ ->
                    fail(400, ~"an agent names itself in from, and reason is text")
            end
    end.

-spec send(cowboy_req:req()) -> tuple().
send(#{bindings := #{~"id" := Sid}} = Req) ->
    operator(Req, fun() ->
        session(Sid, fun(N) ->
            with_body(Req, fun
                (#{~"text" := Text}) when is_binary(Text) -> done(kanpan_fleet:send(N, Text));
                (_) -> fail(400, ~"text is required")
            end)
        end)
    end).

-spec flow_file(cowboy_req:req()) -> tuple().
flow_file(#{bindings := #{~"id" := Fid, ~"name" := Name}} = Req) ->
    operator(Req, fun() ->
        session(Fid, fun(N) ->
            case kanpan_gate:named(Name) of
                {ok, File} ->
                    case kanpan_shikisha:file(N, File) of
                        {ok, Text} ->
                            {json, 200, #{}, #{name => Name, text => kanpan_gate:readable(Text)}};
                        {error, _} ->
                            fail(404, ~"the flow has no such file")
                    end;
                error ->
                    fail(404, ~"no such file")
            end
        end)
    end).

-spec charter(cowboy_req:req()) -> tuple().
charter(#{bindings := #{~"id" := Sid}} = Req) ->
    session(Sid, fun(N) ->
        with_body(Req, fun(In) ->
            spoken(Req, In, fun(Body) -> done(kanpan_fleet:charter(N, Body, role(Req))) end)
        end)
    end).

-spec push_key(cowboy_req:req()) -> tuple().
push_key(Req) ->
    operator(Req, fun() -> {json, 200, #{}, #{key => kanpan_push:key()}} end).

-spec push(cowboy_req:req()) -> tuple().
push(#{method := ~"DELETE"} = Req) ->
    operator(Req, fun() ->
        with_body(Req, fun
            (#{~"endpoint" := E}) when is_binary(E) -> done(kanpan_push:unsubscribe(E));
            (_) -> fail(400, ~"an endpoint is needed")
        end)
    end);
push(Req) ->
    operator(Req, fun() ->
        with_body(Req, fun(Body) -> done(kanpan_push:subscribe(device(Req), Body)) end)
    end).

-spec push_test(cowboy_req:req()) -> tuple().
push_test(Req) ->
    operator(Req, fun() -> done(kanpan_push:test()) end).

-spec pair(cowboy_req:req()) -> tuple().
pair(Req) ->
    with_body(Req, fun
        (#{~"code" := Code}) when is_binary(Code), byte_size(Code) =< 32 ->
            case kanpan_remote:pair(Code) of
                {ok, Name, Token} -> {json, 200, #{}, #{device => Name, token => Token}};
                error -> fail(403, ~"that code is wrong, used or old")
            end;
        (_) ->
            fail(400, ~"a code is needed")
    end).

-spec devices(cowboy_req:req()) -> tuple().
devices(#{method := ~"POST"} = Req) ->
    desk(Req, fun() ->
        with_body(Req, fun
            (#{~"name" := Name}) when is_binary(Name) ->
                case {kanpan_remote:url(), kanpan_remote:code(Name)} of
                    {{ok, Url}, {ok, <<A:4/binary, B:4/binary>>}} ->
                        {json, 201, #{}, #{url => Url, code => <<A/binary, "-", B/binary>>}};
                    {{error, E}, _} ->
                        fail(400, E);
                    {_, {error, E}} ->
                        fail(400, E)
                end;
            (_) ->
                fail(400, ~"a name is needed")
        end)
    end);
devices(Req) ->
    operator(Req, fun() ->
        Url =
            case kanpan_remote:url() of
                {ok, U} -> U;
                {error, _} -> null
            end,
        {json, 200, #{}, #{devices => kanpan_config:devices(), url => Url}}
    end).

-spec unlink(cowboy_req:req()) -> tuple().
unlink(#{bindings := #{~"name" := Name}} = Req) when is_binary(Name) ->
    desk(Req, fun() ->
        case kanpan_config:unlink(Name) of
            ok ->
                ?LOG_NOTICE(#{msg => ~"device unlinked", device => Name}),
                done(ok);
            {error, _} ->
                fail(404, ~"no such device")
        end
    end).

%% Devices are paired and unlinked only from the desk: the operator's own
%% token on the loopback listener. A device token cannot make another
%% device, so unlinking a lost phone ends its access.
desk(#{auth_data := #{role := operator, device := none, remote := false}}, Then) ->
    Then();
desk(_, _) ->
    fail(403, ~"devices are managed from the desk").

device(#{auth_data := #{device := D}}) when is_binary(D) -> D;
device(_) -> none.

operator(Req, Then) ->
    case role(Req) of
        operator -> Then();
        agent -> fail(403, ~"this is the operator's")
    end.

spoken(Req, Body, Then) ->
    case speaks(Req, Body) of
        {ok, B} -> Then(B);
        {error, Why} -> fail(403, Why)
    end.

%% Who an agent speaks as (ADR 0009): a named agent's token names it, as
%% `@NAME`, which no other agent may write; it has no session here to be
%% answered in.
speaks(#{auth_data := #{role := agent, name := Name}}, Body) when is_binary(Name) ->
    At = <<"@", Name/binary>>,
    case Body of
        #{~"from" := F} when F =/= null, F =/= Name, F =/= At ->
            {error, iolist_to_binary([~"this token speaks as ", At])};
        #{~"reply_to" := R} when R =/= null ->
            {error, ~"a named agent has no session here"};
        #{~"to" := T} when T =/= null ->
            {error, ~"a named agent has no session here"};
        _ ->
            {ok, Body#{~"from" => At}}
    end;
speaks(#{auth_data := #{role := agent}}, #{~"from" := <<"@", _/binary>>}) ->
    {error, ~"only a named agent's token speaks as @NAME"};
speaks(#{auth_data := #{role := agent}}, #{~"from" := F} = Body) when is_binary(F) ->
    case lists:keymember(string:lowercase(F), 1, kanpan_config:agents()) of
        true -> {error, ~"that name belongs to an agent with a token of its own"};
        false -> {ok, Body}
    end;
speaks(_, Body) ->
    {ok, Body}.

role(#{auth_data := #{role := Role}}) -> Role;
role(_) -> agent.

with_body(Req, Then) ->
    with_body(Req, ?MAX_BODY, 5000, Then).

with_body(Req, Max, Wait, Then) ->
    case cowboy_req:has_body(Req) of
        false ->
            Then(#{});
        true ->
            case body(Req, Max, erlang:monotonic_time(millisecond) + Wait, []) of
                {ok, Bin} ->
                    case kanpan_json:decode(Bin) of
                        {ok, #{} = Body} -> Then(Body);
                        _ -> fail(400, ~"the body must be a JSON object")
                    end;
                large ->
                    fail(413, ~"the body is too large");
                slow ->
                    fail(408, ~"the body took too long to arrive")
            end
    end.

-spec body(cowboy_req:req(), non_neg_integer(), integer(), iodata()) ->
    {ok, binary()} | large | slow.
body(Req, Max, Deadline, Acc) ->
    case Deadline - erlang:monotonic_time(millisecond) of
        Left when Left > 0 ->
            {Done, Data, Req1} = cowboy_req:read_body(Req, #{
                length => Max, period => min(Left, 5000)
            }),
            All = [Acc, Data],
            case {iolist_size(All) =< Max, Done} of
                {false, _} -> large;
                {true, ok} -> {ok, iolist_to_binary(All)};
                {true, more} -> body(Req1, Max, Deadline, All)
            end;
        _ ->
            slow
    end.

session(Sid, Then) ->
    case int(Sid, 0) of
        N when N > 0 -> Then(N);
        _ -> fail(404, ~"no such session")
    end.

from(#{~"from" := F}) when is_binary(F), F =/= <<>> ->
    case kanpan_card:key(F) of
        {ok, B} when is_binary(B), byte_size(B) =< 64 -> {ok, B};
        _ -> error
    end;
from(_) ->
    error.

thread_reply({ok, Thread}, Status) -> {json, Status, #{}, kanpan_thread:json(Thread)};
thread_reply({error, ~"no such thread"}, _) -> fail(404, ~"no such thread");
thread_reply({error, Reason}, _) -> fail(400, Reason).

card_reply({ok, Card}, Status) -> {json, Status, #{}, kanpan_card:json(Card)};
card_reply({error, ~"no such card"}, _) -> fail(404, ~"no such card");
card_reply({error, Reason}, _) -> fail(400, Reason).

done(ok) -> {json, 200, #{}, #{ok => true}};
done({error, Reason}) -> fail(400, Reason).

fail(Status, Reason) ->
    {json, Status, #{}, #{error => Reason}}.

qs(Name, Req) ->
    case lists:keyfind(Name, 1, cowboy_req:parse_qs(Req)) of
        {_, V} when is_binary(V) -> V;
        _ -> ~""
    end.

-spec int(dynamic(), non_neg_integer()) -> non_neg_integer().
int(B, Default) when is_binary(B) ->
    case string:to_integer(B) of
        {N, <<>>} when is_integer(N), N >= 0 -> N;
        _ -> Default
    end;
int(N, _) when is_integer(N), N >= 0 ->
    N;
int(_, Default) ->
    Default.
