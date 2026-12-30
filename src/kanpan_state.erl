-module(kanpan_state).
-moduledoc """
The deck as a projection of its events. Pure: `apply/2` takes one event from
the journal and returns the next state, so the same events always give the
same deck, whether they arrive live or are replayed after a restart.

An event that names an unknown card, or a move a card cannot make, changes
nothing. Closed cards beyond the newest `?KEEP` are dropped from the state;
the journal still has them.
""".

-export([new/0, apply/2, card/2, open/1, recent/1, pending/1, undelivered/1, interrupted/1]).
-export([keyed/2, charter/2, charters/1, essential/2, thread/2, threads/1, unread/1]).

-export_type([state/0, event/0, charter/0]).

-type event() :: #{binary() => dynamic()}.

-type state() :: #{
    cards := #{binary() => kanpan_card:card()},
    queue := [binary()],
    closed := [binary()],
    charters := #{pos_integer() => charter()},
    threads := #{binary() => kanpan_thread:thread()},
    shut := [binary()]
}.

-doc """
Why a session runs: its purpose, who opened it (`operator` or an agent's
id), how long it may sit idle before the reaper asks about it, and until
when the operator said to keep it.
""".
-type charter() :: #{
    purpose := binary(),
    parent := binary(),
    idle := pos_integer(),
    until := integer()
}.

-define(IDLE_MAX, 2592000).

-define(KEEP, 200).
-define(KEEP_THREADS, 50).
-define(KEEP_MESSAGES, 200).
%% Two weeks of what flows did, kept through compaction for the brief.
-define(BRIEF_MS, 1209600000).

-define(RUNNING, ~"running").

-spec new() -> state().
new() ->
    #{cards => #{}, queue => [], closed => [], charters => #{}, threads => #{}, shut => []}.

-spec apply(event(), state()) -> state().
apply(#{~"type" := ~"card.opened", ~"card" := Fields}, #{cards := Cards, queue := Queue} = S) ->
    case kanpan_card:restore(Fields) of
        {ok, #{id := Id} = Card} when not is_map_key(Id, Cards) ->
            S#{cards := Cards#{Id => Card}, queue := Queue ++ [Id]};
        _ ->
            S
    end;
apply(#{~"type" := ~"card.picked", ~"id" := Id} = E, S) ->
    move(Id, [open], S, fun(Card) -> picked(Card, E) end);
apply(#{~"type" := ~"card.unpicked", ~"id" := Id}, S) ->
    move(Id, [pending], S, fun(Card) ->
        Card#{status := open, choice := undefined, note := ~"", deliver_at := undefined}
    end);
apply(#{~"type" := ~"card.decided", ~"id" := Id}, S) ->
    close(Id, [pending], decided, S);
apply(#{~"type" := ~"card.dismissed", ~"id" := Id}, S) ->
    close(Id, [open], dismissed, S);
apply(#{~"type" := ~"card.later", ~"id" := Id}, #{cards := Cards, queue := Queue} = S) ->
    case Cards of
        #{Id := #{status := open}} -> S#{queue := (Queue -- [Id]) ++ [Id]};
        _ -> S
    end;
apply(#{~"type" := ~"card.delivered", ~"id" := Id, ~"delivery" := D}, S) when is_binary(D) ->
    move(Id, [decided], S, fun(Card) -> Card#{delivery := kanpan_card:clip(D, 300)} end);
apply(#{~"type" := ~"card.started", ~"id" := Id}, S) ->
    move(Id, [decided], S, fun
        (#{delivery := undefined} = Card) -> Card#{delivery := ?RUNNING};
        (Card) -> Card
    end);
apply(#{~"type" := ~"card.withdrawn", ~"id" := Id}, S) ->
    close(Id, [open, pending], withdrawn, S);
apply(
    #{~"type" := ~"agent.chartered", ~"session" := N, ~"purpose" := P} = E, #{charters := Cs} = S
) when
    is_integer(N), N > 0, is_binary(P)
->
    Charter = #{
        purpose => kanpan_card:clip(P, 1000),
        parent => parent(maps:get(~"parent", E, ~"operator")),
        idle => idle(maps:get(~"idle", E, null)),
        until => 0
    },
    S#{charters := Cs#{N => Charter}};
apply(#{~"type" := ~"agent.kept", ~"session" := N, ~"until" := U}, #{charters := Cs} = S) when
    is_integer(N), is_integer(U)
->
    Charter = maps:get(N, Cs, #{
        purpose => ~"", parent => ~"operator", idle => idle(null), until => 0
    }),
    S#{charters := Cs#{N => Charter#{until := U}}};
apply(#{~"type" := ~"agent.retired", ~"session" := N}, #{charters := Cs} = S) when is_integer(N) ->
    S#{charters := maps:remove(N, Cs)};
apply(#{~"type" := ~"thread.opened", ~"thread" := Fields}, #{threads := Ts} = S) ->
    case kanpan_thread:restore(Fields) of
        {ok, #{id := Id} = T} when not is_map_key(Id, Ts) -> S#{threads := Ts#{Id => T}};
        _ -> S
    end;
apply(#{~"type" := ~"thread.said", ~"thread" := Id, ~"from" := F, ~"text" := Text} = E, S) when
    is_binary(F), is_binary(Text)
->
    talk(Id, S, fun
        (#{status := open, count := C} = T) ->
            T1 =
                case E of
                    #{~"n" := N} when is_integer(N), N > C ->
                        kanpan_thread:said(T, N, F, Text, at(E));
                    _ ->
                        kanpan_thread:said(T, F, Text, at(E))
                end,
            case E of
                #{~"wake" := true} -> kanpan_thread:woke(T1, at(E));
                _ -> T1
            end;
        (T) ->
            T
    end);
apply(#{~"type" := ~"thread.delivered", ~"thread" := Id, ~"n" := N, ~"delivery" := D}, S) when
    is_integer(N), is_binary(D)
->
    talk(Id, S, fun(T) -> kanpan_thread:delivered(T, N, D) end);
apply(#{~"type" := ~"thread.routed", ~"thread" := Id, ~"to" := To}, S) when
    is_integer(To), To > 0
->
    talk(Id, S, fun
        (#{status := open} = T) -> kanpan_thread:routed(T, To);
        (T) -> T
    end);
apply(#{~"type" := ~"thread.read", ~"thread" := Id, ~"n" := N}, S) when is_integer(N) ->
    talk(Id, S, fun(T) -> kanpan_thread:read(T, N) end);
apply(#{~"type" := ~"thread.closed", ~"thread" := Id}, #{threads := Ts, shut := Shut} = S) ->
    case Ts of
        #{Id := #{status := open} = T} ->
            shut(S#{threads := Ts#{Id := kanpan_thread:closed(T)}, shut := [Id | Shut]});
        _ ->
            S
    end;
apply(#{~"type" := <<"flow.", _/binary>>}, S) ->
    S;
apply(_, S) ->
    S.

-doc """
The events of `Events` that still shape `State`, the state they replay to:
those of the cards it holds, and those of its charters since each session
was last retired. Replaying them gives `State` again.
""".
-spec essential([event()], state()) -> [event()].
essential(Events, #{cards := Cards, charters := Charters, threads := Threads}) ->
    Since = #{N => Seq || #{~"type" := ~"agent.retired", ~"session" := N, ~"seq" := Seq} <- Events},
    Last = lists:max([0 | [At || #{~"at" := At} <- Events, is_integer(At)]]),
    Marks =
        #{
            {Id, mark(E)} => Seq
         || #{~"thread" := Id, ~"seq" := Seq} = E <- Events, is_binary(Id), mark(E) =/= none
        },
    [
        E
     || E <- Events,
        shapes(E, Cards, Charters, Since) orelse talks(E, Threads, Marks) orelse recent(E, Last)
    ].

%% A kept thread keeps its opening, its closing, what was said and delivered
%% of the messages the state still holds, and the last read and the
%% operator's last message, which say how far the operator has read.
talks(#{~"type" := ~"thread.opened", ~"thread" := #{~"id" := Id}}, Threads, _) ->
    is_map_key(Id, Threads);
talks(#{~"type" := Type, ~"thread" := Id, ~"n" := N} = E, Threads, Marks) when
    (Type =:= ~"thread.said" orelse Type =:= ~"thread.delivered" orelse Type =:= ~"thread.read"),
    is_integer(N)
->
    case Threads of
        #{Id := #{count := C}} ->
            (Type =/= ~"thread.read" andalso N > C - ?KEEP_MESSAGES) orelse marked(E, Id, Marks);
        _ ->
            false
    end;
talks(#{~"type" := <<"thread.", _/binary>>, ~"thread" := Id}, Threads, _) ->
    is_map_key(Id, Threads);
talks(_, _, _) ->
    false.

marked(#{~"seq" := Seq} = E, Id, Marks) ->
    case mark(E) of
        none -> false;
        Mark -> maps:get({Id, Mark}, Marks, none) =:= Seq
    end;
marked(_, _, _) ->
    false.

mark(#{~"type" := ~"thread.read"}) -> read;
mark(#{~"type" := ~"thread.said", ~"from" := ~"operator"}) -> said;
mark(_) -> none.

%% What flows did in the two weeks before the journal's last event stays
%% for the brief, though it shapes nothing.
recent(#{~"type" := <<"flow.", _/binary>>, ~"at" := At}, Last) when is_integer(At) ->
    At >= Last - ?BRIEF_MS;
recent(_, _) ->
    false.

shapes(#{~"type" := <<"card.", _/binary>>, ~"card" := #{~"id" := Id}}, Cards, _, _) ->
    is_map_key(Id, Cards);
shapes(#{~"type" := <<"card.", _/binary>>, ~"id" := Id}, Cards, _, _) ->
    is_map_key(Id, Cards);
shapes(#{~"type" := <<"agent.", _/binary>>, ~"session" := N} = E, _, Charters, Since) ->
    is_map_key(N, Charters) andalso maps:get(~"seq", E, 0) > maps:get(N, Since, -1);
shapes(_, _, _, _) ->
    false.

parent(P) when is_binary(P), byte_size(P) > 0, byte_size(P) =< 80 ->
    case binary:match(P, [~"\n", ~"\r", ~"\t"]) of
        nomatch -> P;
        _ -> ~"unknown"
    end;
parent(_) ->
    ~"unknown".

idle(N) when is_integer(N), N >= 60, N =< ?IDLE_MAX -> N;
idle(_) -> 14400.

picked(Card, #{~"choice" := Choice, ~"note" := Note, ~"deliver_at" := At}) when
    is_binary(Choice), is_binary(Note), is_integer(At)
->
    Card#{
        status := pending,
        choice := kanpan_card:clip(Choice, 4000),
        note := kanpan_card:clip(Note, 1000),
        deliver_at := At
    };
picked(Card, _) ->
    Card.

move(Id, From, #{cards := Cards} = S, Change) ->
    case Cards of
        #{Id := #{status := Status} = Card} ->
            case lists:member(Status, From) of
                true -> S#{cards := Cards#{Id := Change(Card)}};
                false -> S
            end;
        _ ->
            S
    end.

close(Id, From, To, #{cards := Cards, queue := Queue, closed := Closed} = S) ->
    case Cards of
        #{Id := #{status := Status} = Card} ->
            case lists:member(Status, From) of
                true ->
                    trim(S#{
                        cards := Cards#{Id := Card#{status := To}},
                        queue := Queue -- [Id],
                        closed := [Id | Closed]
                    });
                false ->
                    S
            end;
        _ ->
            S
    end.

trim(#{closed := Closed, cards := Cards} = S) when length(Closed) > ?KEEP ->
    {Kept, Dropped} = lists:split(?KEEP, Closed),
    S#{closed := Kept, cards := maps:without(Dropped, Cards)};
trim(S) ->
    S.

talk(Id, #{threads := Ts} = S, Change) ->
    case Ts of
        #{Id := T} -> S#{threads := Ts#{Id := Change(T)}};
        _ -> S
    end.

shut(#{shut := Shut, threads := Ts} = S) when length(Shut) > ?KEEP_THREADS ->
    {Kept, Dropped} = lists:split(?KEEP_THREADS, Shut),
    S#{shut := Kept, threads := maps:without(Dropped, Ts)};
shut(S) ->
    S.

at(#{~"at" := At}) when is_integer(At) -> At;
at(_) -> 0.

-spec thread(binary(), state()) -> {ok, kanpan_thread:thread()} | {error, not_found}.
thread(Id, #{threads := Ts}) ->
    case Ts of
        #{Id := T} -> {ok, T};
        _ -> {error, not_found}
    end.

-doc "Every thread kept: the open ones and the last closed.".
-spec threads(state()) -> [kanpan_thread:thread()].
threads(#{threads := Ts}) ->
    maps:values(Ts).

-doc "How many messages from agents in open threads the operator has not read.".
-spec unread(state()) -> non_neg_integer().
unread(#{threads := Ts}) ->
    lists:sum([kanpan_thread:unread(T) || _ := #{status := open} = T <- Ts]).

-spec card(binary(), state()) -> {ok, kanpan_card:card()} | {error, not_found}.
card(Id, #{cards := Cards}) ->
    case Cards of
        #{Id := Card} -> {ok, Card};
        _ -> {error, not_found}
    end.

-doc "The cards that wait for the operator, open and pending, in the order to show them.".
-spec open(state()) -> [kanpan_card:card()].
open(#{cards := Cards, queue := Queue}) ->
    [maps:get(Id, Cards) || Id <- Queue].

-doc "Closed cards, newest first.".
-spec recent(state()) -> [kanpan_card:card()].
recent(#{cards := Cards, closed := Closed}) ->
    [maps:get(Id, Cards) || Id <- Closed].

-doc "Picked cards still in their grace period.".
-spec pending(state()) -> [kanpan_card:card()].
pending(#{cards := Cards}) ->
    [C || _ := #{status := pending} = C <- Cards].

-doc "Decided cards whose pick has not been delivered to the asker.".
-spec undelivered(state()) -> [kanpan_card:card()].
undelivered(#{cards := Cards}) ->
    [C || _ := #{status := decided, delivery := undefined} = C <- Cards].

-doc "Decided cards whose act started and never reported: kanpan stopped while it ran.".
-spec interrupted(state()) -> [kanpan_card:card()].
interrupted(#{cards := Cards}) ->
    [C || _ := #{status := decided, delivery := ?RUNNING} = C <- Cards].

-doc "The card still waiting that was opened with `Key`.".
-spec keyed(binary(), state()) -> {ok, kanpan_card:card()} | {error, not_found}.
keyed(Key, S) ->
    case [C || #{key := K} = C <- open(S), K =:= Key] of
        [Card | _] -> {ok, Card};
        [] -> {error, not_found}
    end.

-spec charter(pos_integer(), state()) -> {ok, charter()} | {error, not_found}.
charter(N, #{charters := Cs}) ->
    case Cs of
        #{N := C} -> {ok, C};
        _ -> {error, not_found}
    end.

-spec charters(state()) -> #{pos_integer() => charter()}.
charters(#{charters := Cs}) ->
    Cs.
