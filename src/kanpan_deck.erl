-module(kanpan_deck).
-moduledoc """
The deck: the one process that writes the journal and holds the state it
projects. Every change is an event, appended and synced before the state
moves, so a restart replays to the same deck.

A pick is not final at once. It waits `grace` milliseconds, in which the
operator can undo it; then the card is decided and its act runs in a process
of its own (`kanpan_act`), whose result is journaled as `card.delivered`.
After a restart the grace timers are armed again and decided cards whose act
never reported are run again: delivery is at least once.
""".
-behaviour(gen_server).

-export([start_link/0, start_link/1]).
-export([ask/1, open/2, pick/3, undo/1, later/1, dismiss/1, withdraw/2]).
-export([card/1, await/2, snapshot/0, record/1, charters/0, addressed/1, stats/0, brief/1]).
-export([thread_open/2, thread_say/3, thread_read/2, thread_close/3, thread/2, thread_await/3]).
-export([goals/0, aims/0, thread_route/2, wakes/0, review/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-include_lib("kernel/include/logger.hrl").

-define(GRACE, 5000).
-define(RECENT, 30).
-define(MAX_AWAIT, 55000).
-define(MAX_OPEN, 20).
-define(MAX_THREADS, 100).
-define(MAX_AGENT_THREADS, 10).

-type data() :: #{
    journal := kanpan_journal:journal(),
    path := file:filename_all(),
    state := kanpan_state:state(),
    timers := #{binary() => reference()},
    running := #{reference() => binary()},
    waiters := #{binary() => [gen_server:from()]},
    listeners := #{binary() => [{gen_server:from(), non_neg_integer()}]},
    grace := non_neg_integer()
}.

-spec start_link() -> gen_server:start_ret().
start_link() ->
    start_link(journal_path()).

-spec start_link(file:filename_all()) -> gen_server:start_ret().
start_link(Path) ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, Path, []).

-doc """
A card from an agent. It does nothing but wait for an answer, and sends that
answer to the session named in `reply_to`, which must be the asker's own
`from`: an agent cannot have the operator's answer delivered to another. An
agent gives no key, link, thread or files: those are kanpan's, for the cards
it opens itself.
""".
-spec ask(dynamic()) -> {ok, kanpan_card:card()} | {error, binary()}.
ask(In) when is_map(In) ->
    case reply_to(maps:get(~"reply_to", In, null), maps:get(~"from", In, null)) of
        {ok, Act} ->
            open(
                maps:without([~"reply_to", ~"act", ~"key", ~"link", ~"thread", ~"files"], In), Act
            );
        {error, _} = E ->
            E
    end;
ask(_) ->
    {error, ~"a card is a JSON object"}.

reply_to(null, _) ->
    {ok, none};
reply_to(N, From) when is_integer(N), N > 0, is_binary(From) ->
    case From =:= integer_to_binary(N) of
        true -> {ok, #{do => reply, session => N}};
        false -> {error, ~"reply_to must be the asker's own session, as in from"}
    end;
reply_to(_, _) ->
    {error, ~"reply_to must be a session id, and from that same id"}.

-doc "Open a card that does `Act` once decided. A card with the key of one still waiting is that one.".
-spec open(dynamic(), kanpan_card:act()) -> {ok, kanpan_card:card()} | {error, binary()}.
open(In, Act) ->
    reply(gen_server:call(?MODULE, {open, In, Act})).

-spec pick(binary(), dynamic(), dynamic()) -> {ok, kanpan_card:card()} | {error, binary()}.
pick(Id, Choice, Note) ->
    reply(gen_server:call(?MODULE, {pick, Id, Choice, Note})).

-spec undo(binary()) -> {ok, kanpan_card:card()} | {error, binary()}.
undo(Id) ->
    reply(gen_server:call(?MODULE, {undo, Id})).

-spec later(binary()) -> {ok, kanpan_card:card()} | {error, binary()}.
later(Id) ->
    reply(gen_server:call(?MODULE, {later, Id})).

-spec dismiss(binary()) -> {ok, kanpan_card:card()} | {error, binary()}.
dismiss(Id) ->
    reply(gen_server:call(?MODULE, {dismiss, Id})).

-doc "Close the waiting card with `Key`: what it asked about has gone.".
-spec withdraw(binary(), binary()) -> ok.
withdraw(Key, Reason) ->
    gen_server:cast(?MODULE, {withdraw, Key, Reason}).

-spec card(binary()) -> {ok, kanpan_card:card()} | {error, binary()}.
card(Id) ->
    reply(gen_server:call(?MODULE, {card, Id})).

-doc "The card once it is closed, or as it stands after `Ms` (at most 55 s).".
-spec await(binary(), non_neg_integer()) -> {ok, kanpan_card:card()} | {error, binary()}.
await(Id, Ms) ->
    Limit = min(Ms, ?MAX_AWAIT),
    reply(gen_server:call(?MODULE, {await, Id, Limit}, Limit + 5000)).

-doc "What a screen shows: the waiting cards, the latest closed ones and the charters.".
-spec snapshot() -> map().
snapshot() ->
    case gen_server:call(?MODULE, snapshot) of
        #{} = S -> S
    end.

-doc """
What the operator's picks say, card kind by card kind (`kanpan_stats`). The
journal is read in the caller, so a long file never holds up the deck.
""".
-spec stats() -> {ok, [map()]} | {error, term()}.
stats() ->
    case kanpan_journal:events(call(path)) of
        {ok, Events} -> {ok, kanpan_stats:kinds(Events)};
        {error, _} = E -> E
    end.

-doc "What got done since `Since` (milliseconds), read from the journal.".
-spec brief(integer()) -> {ok, map()} | {error, term()}.
brief(Since) ->
    case kanpan_journal:events(call(path)) of
        {ok, Events} -> {ok, kanpan_brief:brief(Events, Since)};
        {error, _} = E -> E
    end.

-doc """
Open a thread (ADR 0007): an agent's, naming itself in `from`, or the
operator's, whose messages go to the session in `to`.
""".
-spec thread_open(dynamic(), operator | agent) ->
    {ok, kanpan_thread:thread()} | {error, binary()}.
thread_open(In, Who) ->
    told(gen_server:call(?MODULE, {thread_open, In, Who})).

-doc "Say something in a thread: the operator, or an agent that may speak in it.".
-spec thread_say(binary(), dynamic(), operator | agent) ->
    {ok, kanpan_thread:thread()} | {error, binary()}.
thread_say(Id, In, Who) ->
    told(gen_server:call(?MODULE, {thread_say, Id, In, Who})).

-doc "The operator has read the thread up to message `N`.".
-spec thread_read(binary(), non_neg_integer()) ->
    {ok, kanpan_thread:thread()} | {error, binary()}.
thread_read(Id, N) ->
    told(gen_server:call(?MODULE, {thread_read, Id, N})).

-doc "Close a thread: the operator, or the agent that opened it.".
-spec thread_close(binary(), dynamic(), operator | agent) ->
    {ok, kanpan_thread:thread()} | {error, binary()}.
thread_close(Id, In, Who) ->
    told(gen_server:call(?MODULE, {thread_close, Id, In, Who})).

-doc "The thread with the messages after `After`.".
-spec thread(binary(), non_neg_integer()) -> {ok, kanpan_thread:thread()} | {error, binary()}.
thread(Id, After) ->
    told(gen_server:call(?MODULE, {thread, Id, After})).

-doc """
The thread with the messages after `After`, once the operator has said
something past it or closed it, or as it stands after `Ms` (at most 55 s).
""".
-spec thread_await(binary(), non_neg_integer(), non_neg_integer()) ->
    {ok, kanpan_thread:thread()} | {error, binary()}.
thread_await(Id, After, Ms) ->
    Limit = min(Ms, ?MAX_AWAIT),
    told(gen_server:call(?MODULE, {thread_await, Id, After, Limit}, Limit + 5000)).

-doc "Every open goal's thread, by the flow of its conductor.".
-spec aims() -> #{pos_integer() => binary()}.
aims() ->
    call(aims).

-doc "The open goals (ADR 0008) that go to no session yet: each thread's id, its conductor's flow and directory.".
-spec goals() -> [{binary(), pos_integer(), binary()}].
goals() ->
    call(goals).

-doc "Goals with a wake whose conductor has a session: id, wake, when it last woke or opened.".
-spec wakes() -> [{binary(), binary(), integer()}].
wakes() ->
    call(wakes).

-doc """
Wakes goal `Id`'s conductor for its review: `Text` goes into the thread as
the operator's, since the operator set the wake, and to the conductor's
session as the operator's messages do.
""".
-spec review(binary(), binary()) -> ok | {error, term()}.
review(Id, Text) ->
    case gen_server:call(?MODULE, {review, Id, Text}) of
        ok -> ok;
        {error, Reason} -> {error, Reason}
    end.

-doc """
Sends goal `Id`'s messages to session `To`, the session the fleet read for
the goal's conductor, with what the operator wrote so far. Only once: a
goal that goes to a session never moves, since shikisha may give a flow's
id to another flow after a restart.
""".
-spec thread_route(binary(), pos_integer()) -> ok | {error, term()}.
thread_route(Id, To) ->
    case gen_server:call(?MODULE, {thread_route, Id, To}) of
        ok -> ok;
        {error, _} = E -> E
    end.

-doc "Journal an event that is not about a card, such as a charter.".
-spec record(map()) -> ok | {error, term()}.
record(Event) ->
    case gen_server:call(?MODULE, {record, Event}) of
        ok -> ok;
        {error, _} = E -> E
    end.

-spec charters() -> #{pos_integer() => kanpan_state:charter()}.
charters() ->
    call(charters).

-doc "Whether an open thread addresses the session (ADR 0014).".
-spec addressed(pos_integer()) -> boolean().
addressed(N) when is_integer(N), N > 0 ->
    call({addressed, N}).

-doc "What the deck answers: it is this module's own process, so its replies are what the specs say.".
-spec call(term()) -> dynamic().
call(Request) ->
    gen_server:call(?MODULE, Request).

told({ok, #{id := _, messages := _} = Thread}) -> {ok, Thread};
told({error, Reason}) when is_binary(Reason) -> {error, Reason}.

reply({ok, #{id := _} = Card}) -> {ok, Card};
reply({error, Reason}) when is_binary(Reason) -> {error, Reason}.

journal_path() ->
    filename:join(kanpan_config:dir(), "journal.jsonl").

-spec init(file:filename_all()) -> {ok, data()} | {stop, term()}.
init(Path) ->
    process_flag(trap_exit, true),
    case load(Path) of
        {ok, Journal, Events} ->
            State = replay(Events, kanpan_state:new()),
            Data0 = #{
                journal => Journal,
                path => Path,
                state => State,
                timers => #{},
                running => #{},
                waiters => #{},
                listeners => #{},
                grace => grace()
            },
            Data1 = rearm(Data0),
            resend(State),
            ?LOG_INFO(#{msg => ~"deck opened", events => length(Events)}),
            {ok, Data1};
        {error, Reason} ->
            {stop, Reason}
    end.

load(Path) ->
    case kanpan_journal:open(Path) of
        {ok, Journal, Events} ->
            case filelib:file_size(Path) > kanpan_config:compact_at() of
                true -> compact(Path, Journal, Events);
                false -> {ok, Journal, Events}
            end;
        {error, _} = E ->
            E
    end.

compact(Path, Journal, Events) ->
    State = replay(Events, kanpan_state:new()),
    Kept = kanpan_state:essential(Events, State),
    case replay(Kept, kanpan_state:new()) =:= State of
        true ->
            ok = kanpan_journal:close(Journal),
            Archive = filename:join(
                filename:dirname(Path),
                ["journal-", integer_to_list(ms()), ".jsonl"]
            ),
            case kanpan_journal:rewrite(Path, Archive, Kept) of
                ok ->
                    ?LOG_INFO(#{
                        msg => ~"journal compacted",
                        events => length(Events),
                        kept => length(Kept),
                        archive => Archive
                    });
                {error, Reason} ->
                    ?LOG_WARNING(#{msg => ~"journal not compacted", reason => Reason})
            end,
            kanpan_journal:open(Path);
        false ->
            ?LOG_WARNING(#{msg => ~"journal not compacted: the kept events give another state"}),
            {ok, Journal, Events}
    end.

rearm(#{state := S} = D0) ->
    Armed = arm_all(
        [{Id, At} || #{id := Id, deliver_at := At} <- kanpan_state:pending(S), is_integer(At)], D0
    ),
    Run = [Id || #{id := Id} <- kanpan_state:undelivered(S)],
    resume(kanpan_state:interrupted(S), run_all(Run, Armed)).

resume([], D) ->
    D;
resume([#{id := Id, act := #{do := spawn}, choice := ~"Spawn"} | Rest], D) ->
    Event = #{
        ~"type" => ~"card.delivered",
        ~"id" => Id,
        ~"delivery" =>
            ~"interrupted: it may have spawned a session; look at the fleet before spawning again"
    },
    case append(Event, D) of
        {ok, D1} -> resume(Rest, D1);
        {error, _} -> resume(Rest, D)
    end;
resume([#{id := Id} | Rest], D) ->
    resume(Rest, run(Id, D)).

arm_all([], D) -> D;
arm_all([{Id, At} | Rest], D) -> arm_all(Rest, arm(Id, At, D)).

run_all([], D) -> D;
run_all([Id | Rest], D) -> run_all(Rest, run(Id, D)).

grace() ->
    case application:get_env(kanpan, grace) of
        {ok, G} when is_integer(G), G >= 0, G =< 60000 -> G;
        _ -> ?GRACE
    end.

replay([], State) -> State;
replay([E | Rest], State) -> replay(Rest, kanpan_state:apply(E, State)).

-spec handle_call(term(), gen_server:from(), data()) ->
    {reply, term(), data()} | {noreply, data()}.
handle_call({open, In, Act}, _From, #{state := S} = D) ->
    case crowded(In, Act, S) of
        true -> {reply, {error, ~"too many cards from this agent wait already"}, D};
        false -> new_card(In, Act, D)
    end;
handle_call({pick, Id, Choice, Note}, _From, #{state := S, grace := Grace} = D) when
    is_binary(Id)
->
    case kanpan_state:card(Id, S) of
        {ok, #{status := open} = Card} ->
            case {kanpan_card:choice(Card, Choice), kanpan_card:note(Note)} of
                {{ok, C}, {ok, N}} ->
                    At = ms() + Grace,
                    Event = #{
                        ~"type" => ~"card.picked",
                        ~"id" => Id,
                        ~"choice" => C,
                        ~"note" => N,
                        ~"at" => ms(),
                        ~"deliver_at" => At
                    },
                    case append(Event, D) of
                        {ok, D1} -> {reply, current(Id, D1), arm(Id, At, D1)};
                        {error, _} = E -> {reply, E, D}
                    end;
                {{error, _} = E, _} ->
                    {reply, E, D};
                {_, {error, _} = E} ->
                    {reply, E, D}
            end;
        {ok, _} ->
            {reply, {error, ~"the card is not open"}, D};
        {error, not_found} ->
            {reply, {error, ~"no such card"}, D}
    end;
handle_call({undo, Id}, _From, #{state := S, timers := Ts} = D) when is_binary(Id) ->
    case kanpan_state:card(Id, S) of
        {ok, #{status := pending}} ->
            case append(#{~"type" => ~"card.unpicked", ~"id" => Id}, D) of
                {ok, D1} ->
                    cancel(maps:get(Id, Ts, undefined)),
                    D2 = D1#{timers := maps:remove(Id, Ts)},
                    {reply, current(Id, D2), D2};
                {error, _} = E ->
                    {reply, E, D}
            end;
        {ok, _} ->
            {reply, {error, ~"too late to undo"}, D};
        {error, not_found} ->
            {reply, {error, ~"no such card"}, D}
    end;
handle_call({later, Id}, _From, D) when is_binary(Id) ->
    simple(Id, open, ~"card.later", D);
handle_call({dismiss, Id}, _From, D) when is_binary(Id) ->
    {reply, Reply, D1} = simple(Id, open, ~"card.dismissed", D),
    {reply, Reply, wake(Id, D1)};
handle_call({card, Id}, _From, #{state := S} = D) when is_binary(Id) ->
    {reply, found(kanpan_state:card(Id, S)), D};
handle_call({await, Id, Limit}, From, #{state := S, waiters := Ws} = D) when
    is_binary(Id), is_integer(Limit), Limit >= 0
->
    case kanpan_state:card(Id, S) of
        {ok, #{status := Status}} when Status =:= open; Status =:= pending ->
            erlang:send_after(Limit, self(), {await_timeout, Id, From}),
            {noreply, D#{waiters := Ws#{Id => [From | maps:get(Id, Ws, [])]}}};
        {ok, Card} ->
            {reply, {ok, Card}, D};
        {error, not_found} ->
            {reply, {error, ~"no such card"}, D}
    end;
handle_call(path, _From, #{path := Path} = D) ->
    {reply, Path, D};
handle_call(snapshot, _From, #{state := S, journal := #{seq := Seq}} = D) ->
    Recent = take(?RECENT, kanpan_state:recent(S)),
    Charters = [C#{session => N} || N := C <- kanpan_state:charters(S)],
    {reply,
        #{
            seq => Seq,
            cards => [kanpan_card:json(C) || C <- kanpan_state:open(S)],
            recent => [kanpan_card:json(C) || C <- Recent],
            charters => Charters,
            threads => [kanpan_thread:summary(T) || T <- kanpan_state:threads(S)]
        },
        D};
handle_call({addressed, N}, _From, #{state := S} = D) when is_integer(N) ->
    Answer = lists:any(
        fun
            (T) when is_map(T) ->
                maps:get(status, T, undefined) =:= open andalso
                    maps:get(to, T, undefined) =:= N;
            (_) ->
                false
        end,
        kanpan_state:threads(S)
    ),
    {reply, Answer, D};
handle_call({record, #{~"type" := Type} = Event}, _From, D) when is_binary(Type) ->
    case binary:match(Type, [~"card.", ~"thread."]) of
        {0, _} ->
            {reply, {error, not_a_record}, D};
        _ ->
            case append(Event, D) of
                {ok, D1} -> {reply, ok, D1};
                {error, _} = E -> {reply, E, D}
            end
    end;
handle_call({thread_open, In, Who}, _From, #{state := S} = D) when
    Who =:= operator; Who =:= agent
->
    Open = [F || #{status := open, from := F} <- kanpan_state:threads(S), F =/= ~"operator"],
    case kanpan_thread:new(In, Who, ms()) of
        {ok, #{from := From} = Thread} ->
            Mine = length([F || F <- Open, F =:= From]),
            if
                Who =:= agent, length(Open) >= ?MAX_THREADS ->
                    {reply, {error, ~"too many threads are open"}, D};
                Who =:= agent, Mine >= ?MAX_AGENT_THREADS ->
                    {reply, {error, ~"this agent has too many open threads"}, D};
                true ->
                    opened_thread(Thread, Who, D)
            end;
        {error, _} = E ->
            {reply, E, D}
    end;
handle_call({thread_say, Id, In, Who}, _From, #{state := S} = D) when is_binary(Id), is_map(In) ->
    case kanpan_state:thread(Id, S) of
        {ok, #{status := open} = T} ->
            case {kanpan_thread:text(maps:get(~"text", In, null)), speaker(T, In, Who)} of
                {{ok, Text}, {ok, From}} ->
                    Event = #{
                        ~"type" => ~"thread.said",
                        ~"thread" => Id,
                        ~"n" => maps:get(count, T) + 1,
                        ~"from" => From,
                        ~"text" => Text
                    },
                    case append(Event, D) of
                        {ok, D1} ->
                            {ok, #{count := N}} = kanpan_state:thread(Id, state(D1)),
                            {reply, thread_now(Id, N - 1, D1), spoke(Id, N, Who, D1)};
                        {error, _} = E ->
                            {reply, E, D}
                    end;
                {{error, _} = E, _} ->
                    {reply, E, D};
                {_, {error, _} = E} ->
                    {reply, E, D}
            end;
        {ok, _} ->
            {reply, {error, ~"the thread is closed"}, D};
        {error, not_found} ->
            {reply, {error, ~"no such thread"}, D}
    end;
handle_call({thread_read, Id, N}, _From, #{state := S} = D) when is_binary(Id), is_integer(N) ->
    case kanpan_state:thread(Id, S) of
        {ok, #{read := R, count := C}} when N > R, R < C ->
            case append(#{~"type" => ~"thread.read", ~"thread" => Id, ~"n" => min(N, C)}, D) of
                {ok, D1} -> {reply, thread_now(Id, N, D1), D1};
                {error, _} = E -> {reply, E, D}
            end;
        {ok, _} ->
            {reply, thread_now(Id, N, D), D};
        {error, not_found} ->
            {reply, {error, ~"no such thread"}, D}
    end;
handle_call(aims, _From, #{state := S} = D) ->
    {reply,
        #{
            Flow => Id
         || #{id := Id, status := open, goal := G, flow := Flow} <- kanpan_state:threads(S),
            is_binary(G),
            is_integer(Flow)
        },
        D};
handle_call(goals, _From, #{state := S} = D) ->
    {reply,
        [
            {Id, Flow, Dir}
         || #{
                id := Id,
                status := open,
                from := ~"operator",
                goal := G,
                flow := Flow,
                dir := Dir,
                to := undefined
            } <-
                kanpan_state:threads(S),
            is_binary(G),
            is_integer(Flow),
            is_binary(Dir)
        ],
        D};
handle_call(wakes, _From, #{state := S} = D) ->
    {reply,
        [
            {Id, W, max(Opened, woke(Woke))}
         || #{
                id := Id,
                status := open,
                goal := G,
                wake := W,
                woke := Woke,
                opened := Opened,
                to := To
            } <- kanpan_state:threads(S),
            is_binary(G),
            is_binary(W),
            is_integer(To)
        ],
        D};
handle_call({review, Id, Text}, _From, #{state := S} = D) when is_binary(Id), is_binary(Text) ->
    case kanpan_state:thread(Id, S) of
        {ok, #{status := open, wake := W, to := To, count := C}} when
            is_binary(W), is_integer(To)
        ->
            Event = #{
                ~"type" => ~"thread.said",
                ~"thread" => Id,
                ~"n" => C + 1,
                ~"from" => ~"operator",
                ~"text" => Text,
                ~"wake" => true
            },
            case append(Event, D) of
                {ok, D1} -> {reply, ok, spoke(Id, C + 1, operator, D1)};
                {error, _} = E -> {reply, E, D}
            end;
        _ ->
            {reply, {error, ~"no goal to wake"}, D}
    end;
handle_call({thread_route, Id, To}, _From, #{state := S} = D) when
    is_binary(Id), is_integer(To), To > 0
->
    case kanpan_state:thread(Id, S) of
        {ok, #{status := open, from := ~"operator", goal := G, to := undefined}} when
            is_binary(G)
        ->
            case append(#{~"type" => ~"thread.routed", ~"thread" => Id, ~"to" => To}, D) of
                {ok, D1} ->
                    {ok, #{messages := Ms} = T} = kanpan_state:thread(Id, state(D1)),
                    _ = spawn(kanpan_act, say_all, [self(), Id, To, undelivered(T, To, Ms)]),
                    {reply, ok, D1};
                {error, _} = E ->
                    {reply, E, D}
            end;
        {ok, _} ->
            {reply, ok, D};
        {error, not_found} ->
            {reply, {error, ~"no such thread"}, D}
    end;
handle_call({thread_close, Id, In, Who}, _From, #{state := S} = D) when is_binary(Id) ->
    case kanpan_state:thread(Id, S) of
        {ok, #{status := open, from := Opener}} ->
            case Who =:= operator orelse (Opener =/= ~"operator" andalso opener(In, Opener)) of
                true ->
                    case append(#{~"type" => ~"thread.closed", ~"thread" => Id}, D) of
                        {ok, D1} -> {reply, thread_now(Id, 0, D1), heard(Id, D1)};
                        {error, _} = E -> {reply, E, D}
                    end;
                false ->
                    {reply,
                        {error, ~"only the operator or the agent that opened it closes a thread"},
                        D}
            end;
        {ok, _} ->
            {reply, {error, ~"the thread is closed"}, D};
        {error, not_found} ->
            {reply, {error, ~"no such thread"}, D}
    end;
handle_call({thread, Id, After}, _From, D) when is_binary(Id), is_integer(After) ->
    {reply, thread_now(Id, After, D), D};
handle_call({thread_await, Id, After, Limit}, From, #{state := S, listeners := Ls} = D) when
    is_binary(Id), is_integer(After), is_integer(Limit), Limit >= 0
->
    case kanpan_state:thread(Id, S) of
        {ok, T} ->
            case answered(T, After) of
                true ->
                    {reply, thread_now(Id, After, D), D};
                false ->
                    erlang:send_after(Limit, self(), {thread_timeout, Id, From}),
                    {noreply, D#{listeners := Ls#{Id => [{From, After} | maps:get(Id, Ls, [])]}}}
            end;
        {error, not_found} ->
            {reply, {error, ~"no such thread"}, D}
    end;
handle_call(charters, _From, #{state := S} = D) ->
    {reply, kanpan_state:charters(S), D};
handle_call(_, _From, D) ->
    {reply, {error, ~"unknown call"}, D}.

-spec handle_cast(term(), data()) -> {noreply, data()}.
handle_cast({withdraw, Key, Reason}, #{state := S, timers := Ts} = D) when is_binary(Key) ->
    case kanpan_state:keyed(Key, S) of
        {ok, #{id := Id}} ->
            Event = #{~"type" => ~"card.withdrawn", ~"id" => Id, ~"reason" => Reason},
            case append(Event, D) of
                {ok, D1} ->
                    cancel(maps:get(Id, Ts, undefined)),
                    {noreply, wake(Id, D1#{timers := maps:remove(Id, Ts)})};
                {error, _} ->
                    {noreply, D}
            end;
        {error, not_found} ->
            {noreply, D}
    end;
handle_cast(_, D) ->
    {noreply, D}.

-spec handle_info(term(), data()) -> {noreply, data()}.
handle_info({decide, Id}, #{state := S, timers := Ts} = D) when is_binary(Id) ->
    D0 = D#{timers := maps:remove(Id, Ts)},
    case kanpan_state:card(Id, S) of
        {ok, #{status := pending}} ->
            case append(#{~"type" => ~"card.decided", ~"id" => Id}, D0) of
                {ok, D1} -> {noreply, run(Id, wake(Id, D1))};
                {error, _} -> {noreply, D0}
            end;
        _ ->
            {noreply, D0}
    end;
handle_info({acted, Id, Delivery, Events}, #{running := Rs} = D) when
    is_binary(Id), is_binary(Delivery), is_list(Events)
->
    case [R || R := I <- Rs, I =:= Id] of
        [Ref | _] ->
            erlang:demonitor(Ref, [flush]),
            D1 = journal_all([E || #{} = E <- Events], D#{running := maps:remove(Ref, Rs)}),
            Event = #{~"type" => ~"card.delivered", ~"id" => Id, ~"delivery" => Delivery},
            case append(Event, D1) of
                {ok, D2} -> {noreply, D2};
                {error, _} -> {noreply, D1}
            end;
        [] ->
            {noreply, D}
    end;
handle_info({'DOWN', Ref, process, _, Reason}, #{running := Rs} = D) when is_reference(Ref) ->
    case Rs of
        #{Ref := Id} ->
            Rs1 = maps:remove(Ref, Rs),
            ?LOG_WARNING(#{msg => ~"act crashed", card => Id, reason => Reason}),
            Event = #{
                ~"type" => ~"card.delivered", ~"id" => Id, ~"delivery" => ~"failed: the act crashed"
            },
            case append(Event, D#{running := Rs1}) of
                {ok, D1} -> {noreply, D1};
                {error, _} -> {noreply, D#{running := Rs1}}
            end;
        _ ->
            {noreply, D}
    end;
handle_info({await_timeout, Id, From}, #{waiters := Ws, state := S} = D) when is_binary(Id) ->
    case maps:get(Id, Ws, []) of
        [] ->
            {noreply, D};
        Froms ->
            case lists:member(From, Froms) of
                true ->
                    gen_server:reply(From, found(kanpan_state:card(Id, S))),
                    {noreply, D#{waiters := waiting(Id, Froms -- [From], Ws)}};
                false ->
                    {noreply, D}
            end
    end;
handle_info({thread_sent, Id, N, Delivery}, D) when
    is_binary(Id), is_integer(N), is_binary(Delivery)
->
    Event = #{~"type" => ~"thread.delivered", ~"thread" => Id, ~"n" => N, ~"delivery" => Delivery},
    case append(Event, D) of
        {ok, D1} -> {noreply, D1};
        {error, _} -> {noreply, D}
    end;
handle_info({thread_timeout, Id, From}, #{listeners := Ls} = D) when is_binary(Id) ->
    case [L || {F, _} = L <- maps:get(Id, Ls, []), F =:= From] of
        [{Waiter, After} | _] ->
            gen_server:reply(Waiter, thread_now(Id, After, D)),
            Left = [L || {F, _} = L <- maps:get(Id, Ls, []), F =/= From],
            {noreply, D#{listeners := listening(Id, Left, Ls)}};
        [] ->
            {noreply, D}
    end;
handle_info(_, D) ->
    {noreply, D}.

-spec terminate(term(), data()) -> ok.
terminate(_Reason, #{journal := J}) ->
    kanpan_journal:close(J).

crowded(#{~"from" := From}, Act, S) when is_binary(From), Act =:= none ->
    length([C || #{from := F} = C <- kanpan_state:open(S), F =:= From]) >= ?MAX_OPEN;
crowded(#{~"from" := From}, #{do := reply}, S) when is_binary(From) ->
    length([C || #{from := F} = C <- kanpan_state:open(S), F =:= From]) >= ?MAX_OPEN;
crowded(_, _, _) ->
    false.

new_card(In, Act, #{state := S} = D) ->
    case kanpan_card:new(In, Act, ms()) of
        {ok, #{key := Key} = Card} when is_binary(Key) ->
            case kanpan_state:keyed(Key, S) of
                {ok, Same} -> {reply, {ok, Same}, D};
                {error, not_found} -> opened(Card, D)
            end;
        {ok, Card} ->
            opened(Card, D);
        {error, _} = E ->
            {reply, E, D}
    end.

opened(#{id := Id} = Card, D) ->
    case append(#{~"type" => ~"card.opened", ~"card" => kanpan_card:fields(Card)}, D) of
        {ok, #{state := S1} = D1} ->
            push(S1),
            {reply, current(Id, D1), D1};
        {error, _} = E ->
            {reply, E, D}
    end.

simple(Id, Status, Type, #{state := S} = D) ->
    case kanpan_state:card(Id, S) of
        {ok, #{status := Status}} ->
            case append(#{~"type" => Type, ~"id" => Id}, D) of
                {ok, D1} -> {reply, current(Id, D1), D1};
                {error, _} = E -> {reply, E, D}
            end;
        {ok, _} ->
            {reply, {error, ~"the card is not open"}, D};
        {error, not_found} ->
            {reply, {error, ~"no such card"}, D}
    end.

opened_thread(#{id := Id} = Thread, Who, D) ->
    Event = #{~"type" => ~"thread.opened", ~"thread" => kanpan_thread:fields(Thread)},
    case append(Event, D) of
        {ok, D1} -> {reply, thread_now(Id, 0, D1), spoke(Id, 1, Who, D1)};
        {error, _} = E -> {reply, E, D}
    end.

%% An operator's message the deck stopped before it knew was delivered is
%% sent again: at least once, as a card's answer is.
resend(S) ->
    _ = [
        spawn(kanpan_act, say_all, [self(), Id, To, undelivered(T, To, Ms)])
     || #{id := Id, status := open, to := To, messages := Ms} = T <- kanpan_state:threads(S),
        is_integer(To),
        undelivered(T, To, Ms) =/= []
    ],
    ok.

undelivered(T, To, Ms) ->
    [
        {N, kanpan_thread:note(T, To, Text)}
     || #{n := N, from := ~"operator", text := Text, delivery := undefined} <- Ms
    ].

push(S) ->
    kanpan_push:opened(length(kanpan_state:open(S)), kanpan_state:unread(S)).

state(#{state := S}) -> S.

%% Who speaks: the operator, or an agent named in `from` that may speak in
%% the thread and has not said too much since the operator last did.
speaker(_, _, operator) ->
    {ok, ~"operator"};
speaker(T, In, agent) ->
    From = maps:get(~"from", In, null),
    case is_binary(From) andalso kanpan_thread:speaker(T, From) of
        false ->
            {error, ~"an agent speaks only in a thread it opened or one sent to its session"};
        true ->
            case kanpan_thread:quiet(T) of
                true -> {error, ~"wait for the operator: 20 messages are unanswered"};
                false -> {ok, From}
            end
    end.

%% After message `N`: an agent's makes a push, the operator's goes to the
%% thread's session and wakes the agents waiting on the thread.
spoke(_Id, _N, agent, #{state := S} = D) ->
    push(S),
    D;
spoke(Id, N, operator, #{state := S} = D) ->
    case kanpan_state:thread(Id, S) of
        {ok, #{to := To, messages := Ms} = T} when is_integer(To) ->
            case [Text || #{n := K, text := Text} <- Ms, K =:= N] of
                [Text | _] ->
                    _ = spawn(kanpan_act, say, [self(), Id, N, To, kanpan_thread:note(T, To, Text)]),
                    ok;
                [] ->
                    ok
            end;
        _ ->
            ok
    end,
    heard(Id, D).

woke(undefined) -> 0;
woke(At) -> At.

opener(#{~"from" := F}, F) -> true;
opener(_, _) -> false.

answered(#{status := closed}, _) ->
    true;
answered(#{messages := Ms}, After) ->
    lists:any(fun(#{n := N, from := F}) -> N > After andalso F =:= ~"operator" end, Ms).

heard(Id, #{listeners := Ls} = D) ->
    case maps:take(Id, Ls) of
        {Waiting, Ls1} ->
            [gen_server:reply(F, thread_now(Id, After, D)) || {F, After} <- Waiting],
            D#{listeners := Ls1};
        error ->
            D
    end.

listening(Id, [], Ls) -> maps:remove(Id, Ls);
listening(Id, Left, Ls) -> Ls#{Id => Left}.

thread_now(Id, After, #{state := S}) ->
    case kanpan_state:thread(Id, S) of
        {ok, T} -> {ok, kanpan_thread:since(T, After)};
        {error, not_found} -> {error, ~"no such thread"}
    end.

append(Event, #{journal := J, state := S} = D) ->
    case kanpan_journal:append(Event, J) of
        {ok, Stamped, J1} ->
            kanpan_feed:bump(),
            {ok, D#{journal := J1, state := kanpan_state:apply(Stamped, S)}};
        {error, Reason} = E ->
            ?LOG_ERROR(#{msg => ~"journal append failed", reason => Reason}),
            E
    end.

journal_all([], D) ->
    D;
journal_all([E | Rest], D) ->
    case append(E, D) of
        {ok, D1} -> journal_all(Rest, D1);
        {error, _} -> journal_all(Rest, D)
    end.

current(Id, #{state := S}) ->
    found(kanpan_state:card(Id, S)).

found({ok, Card}) -> {ok, Card};
found({error, not_found}) -> {error, ~"no such card"}.

arm(Id, At, #{timers := Ts} = D) when is_integer(At) ->
    Wait =
        case At - ms() of
            W when W > 0 -> W;
            _ -> 0
        end,
    Ref = erlang:send_after(Wait, self(), {decide, Id}),
    D#{timers := Ts#{Id => Ref}}.

cancel(undefined) ->
    ok;
cancel(Ref) when is_reference(Ref) ->
    _ = erlang:cancel_timer(Ref),
    ok.

run(Id, #{state := S, running := Rs} = D) ->
    case kanpan_state:card(Id, S) of
        {ok, #{act := none}} ->
            Event = #{
                ~"type" => ~"card.delivered", ~"id" => Id, ~"delivery" => ~"read by the asker"
            },
            case append(Event, D) of
                {ok, D1} -> D1;
                {error, _} -> D
            end;
        {ok, Card} ->
            case append(#{~"type" => ~"card.started", ~"id" => Id}, D) of
                {ok, D1} ->
                    {_Pid, Ref} = spawn_monitor(kanpan_act, run, [self(), Card]),
                    D1#{running := Rs#{Ref => Id}};
                {error, _} ->
                    D
            end;
        {error, not_found} ->
            D
    end.

wake(Id, #{waiters := Ws, state := S} = D) ->
    case maps:take(Id, Ws) of
        {Froms, Ws1} ->
            Reply = found(kanpan_state:card(Id, S)),
            [gen_server:reply(F, Reply) || F <- Froms],
            D#{waiters := Ws1};
        error ->
            D
    end.

take(0, _) -> [];
take(_, []) -> [];
take(N, [H | T]) -> [H | take(N - 1, T)].

waiting(Id, [], Ws) -> maps:remove(Id, Ws);
waiting(Id, Froms, Ws) -> Ws#{Id => Froms}.

ms() ->
    erlang:system_time(millisecond).
