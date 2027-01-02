-module(kanpan_fleet).
-moduledoc """
The fleet as kanpan sees it: the sessions and flows of shikisha, read with
`shikisha ls` and `shikisha flows` every few seconds.

What waits for the operator becomes a card: a session's permission request,
a flow at its gate, and a session the reaper thinks has outlived its
purpose or lost its parent. A card whose cause has gone (answered in the console, the session
closed) is withdrawn. The reaper only ever asks, unless the closure
contract of ADR 0014 proves a session safe to close: an orphaned, purposed,
childless session nothing waits on, in a clean directory, with auto
retirement on (`kanpan_config:auto_retire/0`). A close that fails falls
back to the card.

A session is idle from the last time kanpan saw its turns change or saw it
anything but idle. kanpan does not know what happened before it started, so
after a restart every session counts as active from then.

An agent may propose spawns, within limits: it names its own live session in
`from`, a session another agent opened may not, and one agent may have only
`kanpan_config:children()` live sessions it opened.
""".
-behaviour(gen_server).

-export([
    start_link/0,
    snapshot/0,
    spawn_now/1,
    propose_spawn/2,
    send/2,
    retire_now/1,
    propose_retire/3,
    charter/3
]).
-export([tick/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-include_lib("kernel/include/logger.hrl").

-define(POLL, 5000).
-define(FLOWS_EVERY, 3).

-type data() :: #{
    sessions := [kanpan_shikisha:session()],
    flows := [kanpan_shikisha:flow()],
    told := #{pos_integer() => kanpan_brief:view()} | undefined,
    seen := #{pos_integer() => {non_neg_integer(), integer()}},
    asked := #{binary() => true},
    error := binary() | undefined,
    at := integer(),
    ticks := non_neg_integer(),
    poll := pos_integer()
}.

-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "Sessions with their charters and idle time, flows, and the last error reading them.".
-spec snapshot() -> map().
snapshot() ->
    case gen_server:call(?MODULE, snapshot) of
        #{} = S -> S
    end.

-doc "Read the fleet now instead of at the next poll.".
-spec tick() -> ok.
tick() ->
    ?MODULE ! tick,
    ok.

-doc "The operator opens a session from a spawn spec, at once.".
-spec spawn_now(dynamic()) -> {ok, binary()} | {error, binary()}.
spawn_now(Json) ->
    case spec(Json, ~"operator") of
        {ok, #{do := spawn, spec := #{title := Title}} = Act} ->
            case
                kanpan_deck:open(
                    #{
                        ~"title" => <<"Spawn: ", Title/binary>>,
                        ~"options" => kanpan_act:options(spawn),
                        ~"kind" => ~"spawn"
                    },
                    Act
                )
            of
                {ok, #{id := Id}} ->
                    case kanpan_deck:pick(Id, ~"Spawn", ~"") of
                        {ok, _} -> {ok, Id};
                        {error, _} = E -> E
                    end;
                {error, _} = E ->
                    E
            end;
        {ok, _} ->
            {error, ~"not a spawn"};
        {error, _} = E ->
            E
    end.

-doc "An agent asks to open a session. The operator decides on the card.".
-spec propose_spawn(dynamic(), binary()) -> {ok, kanpan_card:card()} | {error, binary()}.
propose_spawn(Json, From) ->
    case may_spawn(From) of
        ok ->
            {ok, N} = session_of(From),
            propose(Json, integer_to_binary(N));
        {error, _} = E ->
            E
    end.

propose(Json, From) ->
    case spec(Json, From) of
        {ok, #{do := spawn, spec := #{title := Title} = Spec} = Act} ->
            Body = spawn_body(Spec),
            case byte_size(Body) =< 4000 of
                true ->
                    kanpan_deck:open(
                        #{
                            ~"title" =>
                                <<"Agent ", From/binary, " wants to spawn: ", Title/binary>>,
                            ~"body" => Body,
                            ~"options" => kanpan_act:options(spawn),
                            ~"kind" => ~"spawn",
                            ~"from" => From,
                            ~"risk" => ~"high"
                        },
                        Act
                    );
                false ->
                    {error,
                        ~"the proposal is too long to show the operator whole; shorten the task"}
            end;
        {ok, _} ->
            {error, ~"not a spawn"};
        {error, _} = E ->
            E
    end.

may_spawn(From) ->
    Sessions = maps:get(sessions, snapshot()),
    case session_of(From) of
        {ok, N} ->
            case [S || #{id := M} = S <- Sessions, M =:= N] of
                [#{charter := Own}] -> limits(N, Own, Sessions);
                _ -> {error, ~"from must be your own live session id"}
            end;
        error ->
            {error, ~"from must be your own live session id"}
    end.

limits(N, Own, Sessions) ->
    Opened = [
        M
     || #{id := M, charter := #{parent := P}} <- Sessions,
        M =/= N,
        session_of(P) =:= {ok, N}
    ],
    case Own of
        #{parent := P} ->
            case opened_by_agent(P, N) of
                true ->
                    {error,
                        ~"a session another agent opened may not spawn; ask your parent or the operator"};
                false ->
                    children(Opened)
            end;
        _ ->
            children(Opened)
    end.

children(Opened) ->
    case length(Opened) >= kanpan_config:children() of
        true -> {error, ~"you have opened as many live sessions as you may; retire one first"};
        false -> ok
    end.

opened_by_agent(Parent, Self) ->
    case session_of(Parent) of
        {ok, Self} -> false;
        {ok, _} -> true;
        error -> false
    end.

-doc """
The session a `from`, or the parent a spawn recorded, names. A charter an
agent wrote itself names its writer as `agent 57`, which opened nothing.
""".
-spec session_of(dynamic()) -> {ok, pos_integer()} | error.
session_of(Id) when is_binary(Id) ->
    case string:to_integer(Id) of
        {N, <<>>} when is_integer(N), N > 0 -> {ok, N};
        _ -> error
    end;
session_of(_) ->
    error.

spawn_body(#{purpose := Purpose, agent := Agent, model := Model, dir := Dir, text := Text}) ->
    M =
        case Model of
            undefined -> ~"its default model";
            _ -> Model
        end,
    iolist_to_binary([
        ~"Purpose: ",
        Purpose,
        ~"\n\nAgent: ",
        Agent,
        ~" on ",
        M,
        ~"\nIn: ",
        Dir,
        ~"\n\nTask:\n",
        Text
    ]).

spec(Json, Parent) ->
    case kanpan_card:act(#{~"do" => ~"spawn", ~"spec" => with_parent(Json, Parent)}) of
        {ok, #{do := spawn, spec := #{dir := Dir} = Spec}} ->
            case kanpan_config:allowed(Dir) of
                {ok, Real} when byte_size(Real) =< 512 ->
                    {ok, #{do => spawn, spec => Spec#{dir := Real}}};
                {ok, _} ->
                    {error, ~"dir is too long to show the operator"};
                error ->
                    {error, ~"dir is not a directory under a root kanpan may spawn in"}
            end;
        Other ->
            Other
    end.

with_parent(#{} = Json, Parent) -> Json#{~"parent" => Parent};
with_parent(Json, _) -> Json.

-spec send(pos_integer(), binary()) -> ok | {error, binary()}.
send(Session, Text) ->
    case Text of
        ~"" -> {error, ~"text is required"};
        _ -> kanpan_shikisha:send(Session, kanpan_card:clip(Text, 16000))
    end.

-doc "The operator closes a session at once.".
-spec retire_now(pos_integer()) -> ok | {error, binary()}.
retire_now(Session) ->
    case kanpan_shikisha:close(Session) of
        ok ->
            _ = kanpan_deck:record(#{~"type" => ~"agent.retired", ~"session" => Session}),
            tick();
        {error, _} = E ->
            E
    end.

-doc "An agent proposes that a session be retired, itself or one it opened.".
-spec propose_retire(pos_integer(), binary(), binary()) ->
    {ok, kanpan_card:card()} | {error, binary()}.
propose_retire(Session, From, Reason) ->
    case lists:member(Session, [N || #{id := N} <- maps:get(sessions, snapshot())]) of
        true ->
            Body = iolist_to_binary([~"Agent ", From, ~" says: ", kanpan_card:clip(Reason, 2000)]),
            retire_card(Session, <<"done:", (integer_to_binary(Session))/binary>>, Body, From);
        false ->
            {error, ~"no such session in this fleet"}
    end.

-doc """
Record what a session is for. The reaper asks about it after its idle limit.
The operator can set it at any time; an agent only for a session that has
none yet, and its charter says an agent wrote it.
""".
-spec charter(pos_integer(), dynamic(), kanpan_config:role()) -> ok | {error, binary()}.
charter(Session, #{~"purpose" := P} = Json, Role) when is_binary(P), P =/= <<>> ->
    case Role =:= operator orelse not is_map_key(Session, kanpan_deck:charters()) of
        true ->
            Event0 = #{
                ~"type" => ~"agent.chartered",
                ~"session" => Session,
                ~"purpose" => kanpan_card:clip(P, 1000),
                ~"parent" => parent(Role, Json)
            },
            Event =
                case Json of
                    #{~"idle" := I} when is_integer(I), I >= 60 -> Event0#{~"idle" => I};
                    _ -> Event0
                end,
            case kanpan_deck:record(Event) of
                ok -> ok;
                {error, _} -> {error, ~"could not record the charter"}
            end;
        false ->
            {error, ~"this session has a charter; only the operator changes it"}
    end;
charter(_, _, _) ->
    {error, ~"purpose is required"}.

parent(operator, _) ->
    ~"operator";
parent(agent, #{~"from" := F}) when is_binary(F) ->
    case kanpan_card:key(F) of
        {ok, B} when is_binary(B), byte_size(B) =< 60 -> <<"agent ", B/binary>>;
        _ -> ~"an agent"
    end;
parent(agent, _) ->
    ~"an agent".

-spec init([]) -> {ok, data()}.
init([]) ->
    self() ! tick,
    {ok, #{
        sessions => [],
        flows => [],
        told => undefined,
        seen => #{},
        asked => #{},
        error => undefined,
        at => 0,
        ticks => 0,
        poll => poll()
    }}.

poll() ->
    case application:get_env(kanpan, poll) of
        {ok, P} when is_integer(P), P >= 500 -> P;
        _ -> ?POLL
    end.

-spec handle_call(term(), gen_server:from(), data()) -> {reply, term(), data()}.
handle_call(snapshot, _From, D) ->
    {reply, view(D), D};
handle_call(_, _From, D) ->
    {reply, {error, unknown}, D}.

-spec handle_cast(term(), data()) -> {noreply, data()}.
handle_cast(_, D) ->
    {noreply, D}.

-spec handle_info(term(), data()) -> {noreply, data()}.
handle_info(tick, #{poll := Poll} = D) ->
    flush_ticks(),
    D1 = read(D),
    erlang:send_after(Poll, self(), tick),
    {noreply, D1};
handle_info(_, D) ->
    {noreply, D}.

flush_ticks() ->
    receive
        tick -> flush_ticks()
    after 0 -> ok
    end.

read(#{ticks := Ticks, flows := OldFlows} = D) ->
    Before = kanpan_deck:charters(),
    Flows =
        case Ticks rem ?FLOWS_EVERY of
            0 -> kanpan_shikisha:flows();
            _ -> {ok, OldFlows}
        end,
    case {kanpan_shikisha:sessions(), Flows} of
        {{ok, Sessions}, {ok, Fs}} ->
            D1 = D#{ticks := Ticks + 1, at := ms(), error := undefined},
            Changed =
                Sessions =/= maps:get(sessions, D) orelse Fs =/= OldFlows orelse
                    maps:get(error, D) =/= undefined,
            D2 = told(Fs, sync(Sessions, Fs, Before, D1#{sessions := Sessions, flows := Fs})),
            route(Fs),
            kanpan_goal:wake(),
            Changed andalso kanpan_feed:bump(),
            D2;
        {{error, Reason}, _} ->
            failed(Reason, D#{ticks := Ticks + 1});
        {_, {error, Reason}} ->
            failed(Reason, D#{ticks := Ticks + 1})
    end.

%% A goal goes to the session of its own conductor: a flow of kind
%% `conduct` with the goal's flow id, in the goal's directory.
route(Flows) ->
    Sessions =
        #{
            {F, Dir} => S
         || #{id := F, kind := ~"conduct", dir := Dir, session := S} <- Flows, is_integer(S)
        },
    _ = [
        kanpan_deck:thread_route(Id, S)
     || {Id, F, Dir} <- kanpan_deck:goals(), #{{F, Dir} := S} <- [Sessions]
    ],
    ok.

%% What moved among the flows goes into the journal, for the brief. When an
%% event cannot be written, the next look compares from the last told one.
told(Flows, D) ->
    {Now, Events} = kanpan_brief:changes(maps:get(told, D, undefined), Flows),
    case recorded(Events) of
        true -> D#{told => Now};
        false -> D
    end.

-spec recorded([kanpan_state:event()]) -> boolean().
recorded([]) ->
    true;
recorded([E | Rest]) ->
    kanpan_deck:record(E) =:= ok andalso recorded(Rest).

failed(Reason, #{error := Old} = D) ->
    Old =/= Reason andalso ?LOG_WARNING(#{msg => ~"cannot read the fleet", reason => Reason}),
    Old =/= Reason andalso kanpan_feed:bump(),
    D#{error := Reason}.

%% A charter is retired only if it was there before `ls` ran: a session
%% spawned while `ls` ran is missing from it and is not gone.
sync(Sessions, Flows, Before, #{asked := Asked} = D) ->
    Now = ms(),
    Seen = seen(Sessions, maps:get(seen, D), Now),
    Charters = kanpan_deck:charters(),
    Wanted =
        permissions(Sessions) ++ gates(Flows, kanpan_deck:aims()) ++
            reap(Sessions, Seen, Charters, Now),
    Keys = #{K => true || {K, _} <- Wanted},
    [kanpan_deck:withdraw(K, ~"it no longer waits") || K := _ <- Asked, not is_map_key(K, Keys)],
    New = [{K, Open} || {K, Open} <- Wanted, not is_map_key(K, Asked)],
    [open(K, Open) || {K, Open} <- New],
    Live = #{N => true || #{id := N} <- Sessions},
    [
        kanpan_deck:record(#{~"type" => ~"agent.retired", ~"session" => N})
     || N := _ <- Before, not is_map_key(N, Live)
    ],
    D#{seen := Seen, asked := Keys}.

open(Key, Open) ->
    case Open() of
        {Fields, Act} ->
            case kanpan_deck:open(Fields#{~"key" => Key}, Act) of
                {ok, _} ->
                    ok;
                {error, Reason} ->
                    ?LOG_WARNING(#{
                        msg => ~"could not open a fleet card", key => Key, reason => Reason
                    })
            end;
        skip ->
            ok
    end.

seen(Sessions, Seen, Now) ->
    #{N => since(S, maps:get(N, Seen, undefined), Now) || #{id := N} = S <- Sessions}.

since(#{turns := T, state := ~"idle"}, {T, Since}, _Now) -> {T, Since};
since(#{turns := T}, _, Now) -> {T, Now}.

permissions(Sessions) ->
    [
        {<<"perm:", (integer_to_binary(N))/binary, ":", R/binary>>, permission_card(S)}
     || #{id := N, request := R} = S <- Sessions, is_binary(R)
    ].

permission_card(#{id := N, request := R, asks := Asks, title := Title}) ->
    fun() ->
        Detail =
            case kanpan_shikisha:show(N) of
                {ok, Text} -> Text;
                {error, _} -> Asks
            end,
        case kanpan_card:act(#{~"do" => ~"allow", ~"session" => N, ~"request" => R}) of
            {ok, Act} ->
                {
                    #{
                        ~"title" => iolist_to_binary([
                            ~"Session ", integer_to_binary(N), ~" asks: ", short(Asks)
                        ]),
                        ~"body" => iolist_to_binary([Title, ~"\n\n", Detail]),
                        ~"options" => kanpan_act:options(allow),
                        ~"kind" => ~"permission",
                        ~"from" => integer_to_binary(N)
                    },
                    Act
                };
            {error, _} ->
                skip
        end
    end.

%% The turns are in the key: a conductor proposes again at the same round,
%% and its turns hold still while it waits at the gate. A merge a standing
%% order has timed is a card of its own, so that a hold brings the gate's
%% card back.
gates(Flows, Goals) ->
    [
        {
            iolist_to_binary([
                ~"gate:",
                integer_to_binary(F),
                ~":",
                integer_to_binary(R),
                ~":",
                integer_to_binary(T),
                case timed(Flow) of
                    {ok, _, _} -> ~":veto";
                    none -> <<>>
                end
            ]),
            gate_card(Flow, goal(Flow, Goals))
        }
     || #{id := F, round := R, turns := T, state := ~"at_gate"} = Flow <- Flows
    ].

%% The order and the time of a merge a standing order has timed.
timed(#{order := <<"merge:", Timed/binary>>}) ->
    case binary:split(Timed, ~"@") of
        [Name, At] when Name =/= <<>> ->
            case string:to_integer(At) of
                {Unix, <<>>} when is_integer(Unix), Unix > 0 -> {ok, Name, Unix};
                _ -> none
            end;
        _ ->
            none
    end;
timed(_) ->
    none.

%% The thread of the goal a flow works for: the goal's own conductor, or a
%% flow its proposal started.
goal(#{id := F} = Flow, Goals) ->
    case Goals of
        #{F := Thread} -> Thread;
        #{} -> maps:get(maps:get(parent, Flow, undefined), Goals, undefined)
    end.

gate_card(
    #{
        id := F,
        round := Round,
        turns := Turns,
        kind := Kind,
        reason := Reason,
        dir := Dir,
        branch := Branch,
        pr := Pr,
        cost := Cost
    } = Flow,
    Thread
) ->
    Order = maps:get(order, Flow, <<>>),
    {Title, Options, Risk, Says} =
        case timed(Flow) of
            {ok, Name, At} ->
                {
                    [
                        ~"Flow ",
                        integer_to_binary(F),
                        ~" merges at ",
                        clock(At),
                        ~" under the order ",
                        Name
                    ],
                    veto,
                    ~"normal",
                    ~"The standing order merges the pull request when the veto window ends. Hold stops it: the flow then waits for you. Let it merge only closes this card."
                };
            none ->
                Option =
                    case kanpan_gate:landed(Reason) of
                        true -> landing;
                        false -> gate
                    end,
                {
                    [~"Flow ", integer_to_binary(F), ~" (", Kind, ~") is at its gate"],
                    Option,
                    ~"high",
                    approves(Option, Kind)
                }
        end,
    fun() ->
        Read = [
            {Label, File, Max, Text}
         || {Label, File, Max} <- kanpan_gate:files(Flow),
            {ok, Text} <- [kanpan_shikisha:file(F, File)]
        ],
        Body = iolist_to_binary([
            ~"Kind: ",
            Kind,
            ~"\nWhy: ",
            Reason,
            ~"\nIn: ",
            Dir,
            ~"\nBranch: ",
            Branch,
            ~"\nPull request: ",
            Pr,
            ~"\nCost so far: ",
            float_to_binary(Cost, [{decimals, 2}]),
            ordered(Order),
            kanpan_gate:text(Read),
            ~"\n\n",
            Says
        ]),
        Fields = #{
            ~"title" => iolist_to_binary(Title),
            ~"body" => Body,
            ~"options" => kanpan_act:options(Options),
            ~"kind" => ~"gate",
            ~"risk" => Risk,
            ~"files" => [kanpan_gate:name(File) || {_, File, _, _} <- Read]
        },
        {
            maps:merge(Fields, context(Pr, Thread)),
            #{do => gate, flow => F, round => Round, turns => Turns}
        }
    end.

%% The pull request to read and the goal's thread, when there are.
context(Pr, Thread) ->
    Link =
        case kanpan_gate:pull(Pr) of
            {ok, Url} -> #{~"link" => Url};
            error -> #{}
        end,
    case Thread of
        undefined -> Link;
        _ -> Link#{~"thread" => Thread}
    end.

%% What a standing order did with the flow, as shikisha says it.
ordered(<<>>) -> <<>>;
ordered(~"held") -> ~"\nStanding order: held, it waits for you";
ordered(<<"by:", Name/binary>>) -> [~"\nStanding order: shipped under ", Name];
ordered(<<"merge:", _/binary>>) -> <<>>;
ordered(_) -> <<>>.

%% The local time of the day of a moment in seconds, `HH:MM`.
clock(Unix) ->
    {_, {H, M, _}} = calendar:system_time_to_local_time(Unix, second),
    iolist_to_binary(io_lib:format("~2..0B:~2..0B", [H, M])).

approves(landing, _Kind) ->
    ~"Merge squash-merges the pull request. Send back gives the author another round with your note. Reject ends the flow and leaves the pull request open.";
approves(gate, Kind) ->
    approves(Kind).

approves(~"conduct") ->
    ~"The conductor proposes the flow above. Approve starts it, Send back answers the conductor with your note, Reject drops it.";
approves(~"plan") ->
    ~"Approve accepts the plan. Send back gives the author another round with your note.";
approves(_) ->
    ~"Approve pushes the branch and opens the pull request. Send back gives the author another round with your note.".

reap(Sessions, Seen, Charters, Now) ->
    Default = kanpan_config:idle() * 1000,
    Grace = kanpan_config:orphan_grace() * 1000,
    Live = #{N => true || #{id := N} <- Sessions},
    Auto = kanpan_config:auto_retire(),
    lists:filtermap(
        fun(Candidate) -> reap_one(Candidate, Sessions, Charters, Now, Grace, Auto) end,
        [
            {S, N, Since, Charter, Orphan}
         || #{id := N, state := ~"idle", flow := undefined} = S <- Sessions,
            {_, Since} <- [maps:get(N, Seen)],
            Charter <- [maps:get(N, Charters, undefined)],
            Orphan <- [orphan(N, Charter, Live)],
            Now - Since > limit(Charter, Default) orelse
                (Orphan =/= false andalso Now - Since > Grace),
            not kept(Charter, Now)
        ]
    ).

%% A candidate either proves the closure contract (ADR 0014) and is closed,
%% the same act as the operator's Retire, or gets its card. A close that
%% fails falls back to the card.
reap_one({S, N, Since, Charter, Orphan} = Candidate, Sessions, Charters, Now, Grace, Auto) ->
    Key = iolist_to_binary([~"retire:", integer_to_binary(N), ~":", integer_to_binary(Since)]),
    Card = {Key, reap_card(S, Charter, Now - Since, Orphan)},
    case Auto andalso closable(Candidate, Sessions, Charters, Now, Grace) of
        true ->
            case auto_close(N, Orphan, maps:get(dir, S)) of
                ok ->
                    false;
                {error, _} ->
                    {true, Card}
            end;
        false ->
            {true, Card}
    end.

%% The contract but its last clause, the clean directory, which
%% `auto_close` checks: the session is an orphan past its grace, purposed,
%% childless, and nothing waits on it. Auto retirement being on is the
%% caller's gate, so git and the deck are only asked when it is.
closable({S, N, Since, Charter, Orphan}, Sessions, Charters, Now, Grace) ->
    kanpan_reap:closable(#{
        orphan => Orphan =/= false,
        idle_ms => Now - Since,
        grace_ms => Grace,
        charter => Charter,
        children => children_of(N, Sessions, Charters),
        request => is_binary(maps:get(request, S)),
        thread => kanpan_deck:addressed(N)
    }).

%% Live sessions this one opened: their charter names it as parent.
children_of(N, Sessions, Charters) ->
    length([
        M
     || #{id := M} <- Sessions,
        M =/= N,
        #{parent := P} <- [maps:get(M, Charters, undefined)],
        session_of(P) =:= {ok, N}
    ]).

%% The last clause of the contract: the directory is clean. Fail closed.
auto_close(N, Orphan, Dir) ->
    case kanpan_git:clean(Dir) of
        true ->
            do_close(N, Orphan);
        false ->
            {error, ~"the directory is not clean"}
    end.

do_close(N, Orphan) ->
    case kanpan_shikisha:close(N) of
        ok ->
            _ = kanpan_deck:record(#{
                ~"type" => ~"agent.retired",
                ~"session" => N,
                ~"by" => ~"reaper"
            }),
            ?LOG_INFO(#{msg => ~"the reaper closed a session", session => N, orphan => Orphan}),
            ok;
        {error, Reason} = E ->
            ?LOG_WARNING(#{
                msg => ~"the reaper could not close a session", session => N, reason => Reason
            }),
            E
    end.

orphan(N, #{parent := P}, Live) ->
    case session_of(P) of
        {ok, N} -> false;
        {ok, M} when not is_map_key(M, Live) -> M;
        _ -> false
    end;
orphan(_, undefined, _) ->
    false.

limit(undefined, Default) -> Default;
limit(#{idle := I}, _) -> I * 1000.

kept(#{until := U}, Now) -> U > Now;
kept(undefined, _) -> false.

reap_card(#{id := N} = S, Charter, IdleMs, Orphan) ->
    fun() ->
        Why =
            case Charter of
                undefined ->
                    ~"No purpose recorded: it was opened outside kanpan or before charters.";
                #{purpose := P, parent := Parent} ->
                    iolist_to_binary([~"Purpose: ", P, ~"\nOpened by: ", who(Parent)])
            end,
        Lost =
            case Orphan of
                false -> ~"";
                M -> [~"\nIts parent, session ", integer_to_binary(M), ~", is gone."]
            end,
        Body = iolist_to_binary([
            Why,
            Lost,
            ~"\n\nIdle for ",
            duration(IdleMs),
            ~" (as far as kanpan has seen).",
            ~"\n",
            describe(S)
        ]),
        {Fields, Act} = retire_fields(N, Body, undefined),
        Rec =
            case {Charter, Orphan} of
                {undefined, _} -> 1;
                {_, false} -> null;
                _ -> 1
            end,
        {
            Fields#{
                ~"title" => iolist_to_binary([
                    ~"Retire session ", integer_to_binary(N), ~"? ", short(maps:get(title, S))
                ]),
                ~"recommend" => Rec
            },
            Act
        }
    end.

retire_card(Session, Key, Body, From) ->
    {Fields, Act} = retire_fields(Session, Body, From),
    kanpan_deck:open(Fields#{~"key" => Key}, Act).

retire_fields(N, Body, From) ->
    Fields0 = #{
        ~"title" => iolist_to_binary([~"Retire session ", integer_to_binary(N), ~"?"]),
        ~"body" => Body,
        ~"options" => kanpan_act:options(retire),
        ~"kind" => ~"retire",
        ~"risk" => ~"high"
    },
    Fields =
        case From of
            undefined -> Fields0;
            _ -> Fields0#{~"from" => From}
        end,
    {Fields, #{do => retire, session => N}}.

describe(#{agent := Agent, model := Model, dir := Dir, turns := T, cost := C}) ->
    iolist_to_binary([
        Agent,
        ~" ",
        Model,
        ~" in ",
        Dir,
        ~", ",
        integer_to_binary(T),
        ~" turns, $",
        float_to_binary(C, [{decimals, 2}])
    ]).

short(T) ->
    kanpan_card:clip(T, 80).

who(Parent) ->
    case session_of(Parent) of
        {ok, N} -> [~"session ", integer_to_binary(N)];
        error -> Parent
    end.

duration(Ms) when Ms < 60000 ->
    ~"under a minute";
duration(Ms) ->
    Min = Ms div 60000,
    case Min of
        M when M < 120 -> <<(integer_to_binary(M))/binary, " min">>;
        M when M < 2880 -> <<(integer_to_binary(M div 60))/binary, " h">>;
        M -> <<(integer_to_binary(M div 1440))/binary, " days">>
    end.

view(#{sessions := Sessions, flows := Flows, seen := Seen, error := Error, at := At}) ->
    Charters = kanpan_deck:charters(),
    Now = ms(),
    #{
        sessions => [
            S#{
                charter => charter_json(maps:get(N, Charters, undefined)),
                idle => idle_of(S, maps:get(N, Seen, undefined), Now),
                request => null_if(maps:get(request, S)),
                flow => null_if(maps:get(flow, S))
            }
         || #{id := N} = S <- Sessions
        ],
        flows => [
            F#{
                session => null_if(maps:get(session, F)),
                parent => null_if(maps:get(parent, F)),
                started => null_if(maps:get(started, F, undefined))
            }
         || F <- Flows
        ],
        error => null_if(Error),
        at => At
    }.

charter_json(undefined) -> null;
charter_json(C) -> C.

idle_of(#{state := ~"idle"}, {_, Since}, Now) -> (Now - Since) div 1000;
idle_of(_, _, _) -> 0.

null_if(undefined) -> null;
null_if(V) -> V.

ms() ->
    erlang:system_time(millisecond).
