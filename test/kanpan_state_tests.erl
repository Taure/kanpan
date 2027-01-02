-module(kanpan_state_tests).
-include_lib("eunit/include/eunit.hrl").

opened(Id, Extra) ->
    #{
        ~"type" => ~"card.opened",
        ~"card" => maps:merge(
            #{~"id" => Id, ~"created" => 1, ~"title" => ~"T", ~"options" => [~"A", ~"B"]}, Extra
        )
    }.

run(Events) ->
    run(Events, kanpan_state:new()).

run([], S) -> S;
run([E | Rest], S) -> run(Rest, kanpan_state:apply(E, S)).

flow_test() ->
    S = run([
        opened(~"a", #{}),
        #{
            ~"type" => ~"card.picked",
            ~"id" => ~"a",
            ~"choice" => ~"A",
            ~"note" => ~"",
            ~"deliver_at" => 9
        }
    ]),
    ?assertMatch({ok, #{status := pending, choice := ~"A"}}, kanpan_state:card(~"a", S)),
    S1 = kanpan_state:apply(#{~"type" => ~"card.unpicked", ~"id" => ~"a"}, S),
    ?assertMatch({ok, #{status := open, choice := undefined}}, kanpan_state:card(~"a", S1)),
    S2 = run([
        opened(~"a", #{}),
        #{
            ~"type" => ~"card.picked",
            ~"id" => ~"a",
            ~"choice" => ~"A",
            ~"note" => ~"",
            ~"deliver_at" => 9
        },
        #{~"type" => ~"card.decided", ~"id" => ~"a"}
    ]),
    ?assertEqual([], kanpan_state:open(S2)),
    ?assertMatch([#{id := ~"a"}], kanpan_state:undelivered(S2)),
    S3 = kanpan_state:apply(
        #{~"type" => ~"card.delivered", ~"id" => ~"a", ~"delivery" => ~"ok"}, S2
    ),
    ?assertEqual([], kanpan_state:undelivered(S3)),
    S4 = kanpan_state:apply(#{~"type" => ~"card.started", ~"id" => ~"a"}, S2),
    ?assertEqual([], kanpan_state:undelivered(S4)),
    ?assertMatch([#{id := ~"a", delivery := ~"running"}], kanpan_state:interrupted(S4)),
    S5 = kanpan_state:apply(
        #{~"type" => ~"card.delivered", ~"id" => ~"a", ~"delivery" => ~"ok"}, S4
    ),
    ?assertEqual([], kanpan_state:interrupted(S5)),
    ?assertEqual(S3, kanpan_state:apply(#{~"type" => ~"card.started", ~"id" => ~"a"}, S3)).

invalid_moves_test() ->
    S = run([opened(~"a", #{})]),
    ?assertEqual(S, kanpan_state:apply(#{~"type" => ~"card.decided", ~"id" => ~"a"}, S)),
    ?assertEqual(S, kanpan_state:apply(#{~"type" => ~"card.dismissed", ~"id" => ~"nope"}, S)),
    ?assertEqual(S, kanpan_state:apply(opened(~"a", #{~"title" => ~"again"}), S)),
    ?assertEqual(S, kanpan_state:apply(#{~"type" => ~"what"}, S)).

later_test() ->
    S = run([opened(~"a", #{}), opened(~"b", #{}), #{~"type" => ~"card.later", ~"id" => ~"a"}]),
    ?assertMatch([#{id := ~"b"}, #{id := ~"a"}], kanpan_state:open(S)).

keyed_withdrawn_test() ->
    S = run([opened(~"a", #{~"key" => ~"perm:1:r"})]),
    ?assertMatch({ok, #{id := ~"a"}}, kanpan_state:keyed(~"perm:1:r", S)),
    S1 = kanpan_state:apply(#{~"type" => ~"card.withdrawn", ~"id" => ~"a"}, S),
    ?assertEqual({error, not_found}, kanpan_state:keyed(~"perm:1:r", S1)),
    ?assertMatch([#{status := withdrawn}], kanpan_state:recent(S1)).

charters_test() ->
    S = run([
        #{
            ~"type" => ~"agent.chartered",
            ~"session" => 4,
            ~"purpose" => ~"fix",
            ~"parent" => ~"57",
            ~"idle" => 600
        },
        #{~"type" => ~"agent.kept", ~"session" => 4, ~"until" => 99}
    ]),
    ?assertEqual(
        {ok, #{purpose => ~"fix", parent => ~"57", idle => 600, until => 99}},
        kanpan_state:charter(4, S)
    ),
    S1 = kanpan_state:apply(#{~"type" => ~"agent.retired", ~"session" => 4}, S),
    ?assertEqual(#{}, kanpan_state:charters(S1)),
    %% The reaper's retirement carries extra fields (ADR 0014); the fold
    %% matches only the type and the session.
    S1b = kanpan_state:apply(
        #{~"type" => ~"agent.retired", ~"session" => 4, ~"by" => ~"reaper"}, S
    ),
    ?assertEqual(#{}, kanpan_state:charters(S1b)),
    S2 = run([
        #{
            ~"type" => ~"agent.chartered",
            ~"session" => 5,
            ~"purpose" => ~"x",
            ~"parent" => ~"a\nb",
            ~"idle" => 1
        }
    ]),
    ?assertMatch({ok, #{parent := ~"unknown", idle := 14400}}, kanpan_state:charter(5, S2)),
    S3 = run([#{~"type" => ~"agent.chartered", ~"session" => 5, ~"purpose" => ~"x"}]),
    ?assertMatch({ok, #{parent := ~"operator"}}, kanpan_state:charter(5, S3)).

trim_test() ->
    Events = lists:append([
        [
            opened(integer_to_binary(N), #{}),
            #{~"type" => ~"card.dismissed", ~"id" => integer_to_binary(N)}
        ]
     || N <- lists:seq(1, 210)
    ]),
    S = run(Events),
    ?assertEqual(200, length(kanpan_state:recent(S))).

essential_test() ->
    Closed = dismissed(205),
    Rest = [
        opened(~"open", #{}),
        #{~"type" => ~"card.later", ~"id" => ~"open"},
        #{~"type" => ~"agent.chartered", ~"session" => 5, ~"purpose" => ~"old"},
        #{~"type" => ~"agent.retired", ~"session" => 5},
        #{~"type" => ~"agent.chartered", ~"session" => 5, ~"purpose" => ~"new"},
        #{~"type" => ~"agent.kept", ~"session" => 5, ~"until" => 7},
        #{~"type" => ~"agent.chartered", ~"session" => 6, ~"purpose" => ~"gone"},
        #{~"type" => ~"agent.retired", ~"session" => 6},
        #{~"type" => ~"unknown"}
    ],
    Events = numbered(Closed ++ Rest, 1),
    S = run(Events),
    Kept = kanpan_state:essential(Events, S),
    ?assertEqual(S, run(Kept)),
    ?assertEqual(length(Events) - 15, length(Kept)),
    ?assertMatch({ok, #{purpose := ~"new", until := 7}}, kanpan_state:charter(5, S)).

flows_change_nothing_test() ->
    S = kanpan_state:new(),
    [
        ?assertEqual(S, kanpan_state:apply(#{~"type" => T, ~"flow" => 1}, S))
     || T <- [~"flow.started", ~"flow.shipped", ~"flow.timed", ~"flow.held", ~"flow.ended"]
    ].

brief_kept_test() ->
    Day = 86400000,
    Last = 30 * Day,
    Events = [
        #{~"type" => ~"flow.ended", ~"flow" => 1, ~"at" => Last - 15 * Day, ~"seq" => 1},
        #{~"type" => ~"flow.ended", ~"flow" => 2, ~"at" => Last - 13 * Day, ~"seq" => 2},
        #{~"type" => ~"flow.started", ~"flow" => 3, ~"seq" => 3},
        #{~"type" => ~"card.dismissed", ~"id" => ~"x", ~"at" => Last, ~"seq" => 4}
    ],
    Kept = kanpan_state:essential(Events, run(Events)),
    ?assertEqual([2], [F || #{~"flow" := F} <- Kept]).

routed_test() ->
    Routed = #{~"type" => ~"thread.routed", ~"thread" => ~"t1", ~"to" => 58},
    S = run([opened_thread(~"t1", ~"operator", null), Routed]),
    ?assertMatch({ok, #{to := 58}}, kanpan_state:thread(~"t1", S)),
    Shut = run([
        opened_thread(~"t1", ~"operator", null),
        #{~"type" => ~"thread.closed", ~"thread" => ~"t1"},
        Routed
    ]),
    ?assertMatch({ok, #{to := undefined}}, kanpan_state:thread(~"t1", Shut)),
    ?assertEqual(S, run([opened_thread(~"t1", ~"operator", null), Routed#{~"to" => -1}, Routed])).

%% A wake is the operator's message with `wake`: it records when the
%% conductor was last woken.
woke_test() ->
    Opened = opened_thread(~"t1", ~"operator", 57),
    Wake = #{
        ~"type" => ~"thread.said",
        ~"thread" => ~"t1",
        ~"from" => ~"operator",
        ~"text" => ~"Review",
        ~"at" => 40,
        ~"wake" => true
    },
    {ok, T} = kanpan_state:thread(~"t1", run([Opened, Wake])),
    ?assertMatch(#{woke := 40, count := 2}, T),
    {ok, Plain} = kanpan_state:thread(~"t1", run([Opened, maps:remove(~"wake", Wake)])),
    ?assertMatch(#{woke := undefined}, Plain).

threads_test() ->
    Opened = opened_thread(~"t1", ~"57", 57),
    Events = [
        Opened,
        #{
            ~"type" => ~"thread.said",
            ~"thread" => ~"t1",
            ~"from" => ~"operator",
            ~"text" => ~"Go",
            ~"at" => 20
        },
        #{~"type" => ~"thread.delivered", ~"thread" => ~"t1", ~"n" => 2, ~"delivery" => ~"sent"},
        #{
            ~"type" => ~"thread.said",
            ~"thread" => ~"t1",
            ~"from" => ~"57",
            ~"text" => ~"Done",
            ~"at" => 30
        },
        #{~"type" => ~"thread.said", ~"thread" => ~"nope", ~"from" => ~"57", ~"text" => ~"x"},
        #{~"type" => ~"thread.read", ~"thread" => ~"t1", ~"n" => 1}
    ],
    S = run(Events),
    {ok, T} = kanpan_state:thread(~"t1", S),
    ?assertMatch(
        #{
            count := 3,
            read := 2,
            messages := [_, #{n := 2, delivery := ~"sent", at := 20}, #{n := 3}]
        },
        T
    ),
    ?assertEqual(1, kanpan_state:unread(S)),
    Read = kanpan_state:apply(#{~"type" => ~"thread.read", ~"thread" => ~"t1", ~"n" => 3}, S),
    ?assertEqual(0, kanpan_state:unread(Read)),
    Closed = kanpan_state:apply(#{~"type" => ~"thread.closed", ~"thread" => ~"t1"}, S),
    ?assertMatch({ok, #{status := closed}}, kanpan_state:thread(~"t1", Closed)),
    ?assertEqual(0, kanpan_state:unread(Closed)),
    Late = #{~"type" => ~"thread.said", ~"thread" => ~"t1", ~"from" => ~"57", ~"text" => ~"x"},
    ?assertEqual(Closed, kanpan_state:apply(Late, Closed)),
    ?assertEqual(S, kanpan_state:apply(Opened, S)).

threads_kept_test() ->
    Threads = [
        E
     || N <- lists:seq(1, 52),
        Id <- [integer_to_binary(N)],
        E <- [opened_thread(Id, ~"57", null), #{~"type" => ~"thread.closed", ~"thread" => Id}]
    ],
    Open = [
        opened_thread(~"open", ~"58", 58),
        #{~"type" => ~"thread.said", ~"thread" => ~"open", ~"from" => ~"operator", ~"text" => ~"Hi"}
    ],
    Events = numbered(Threads ++ Open, 1),
    S = run(Events),
    ?assertEqual({error, not_found}, kanpan_state:thread(~"1", S)),
    ?assertEqual({error, not_found}, kanpan_state:thread(~"2", S)),
    ?assertMatch({ok, #{status := closed}}, kanpan_state:thread(~"3", S)),
    ?assertEqual(51, length(kanpan_state:threads(S))),
    Kept = kanpan_state:essential(Events, S),
    ?assertEqual(S, run(Kept)),
    ?assertEqual(length(Events) - 4, length(Kept)).

long_thread_test() ->
    Said = [
        #{
            ~"type" => ~"thread.said",
            ~"thread" => ~"t",
            ~"n" => N,
            ~"from" => From,
            ~"text" => ~"x"
        }
     || N <- lists:seq(2, 260),
        From <- [
            case N of
                10 -> ~"operator";
                _ -> ~"57"
            end
        ]
    ],
    Reads = [#{~"type" => ~"thread.read", ~"thread" => ~"t", ~"n" => N} || N <- [5, 30]],
    Events = numbered([opened_thread(~"t", ~"57", 57)] ++ Reads ++ Said, 1),
    S = run(Events),
    {ok, #{count := 260, read := 10, messages := [#{n := 61} | _]}} = kanpan_state:thread(~"t", S),
    Kept = kanpan_state:essential(Events, S),
    ?assertEqual(S, run(Kept)),
    ?assertEqual(1 + 1 + 1 + 200, length(Kept)).

-spec opened_thread(binary(), binary(), integer() | null) -> kanpan_state:event().
opened_thread(Id, From, To) ->
    #{
        ~"type" => ~"thread.opened",
        ~"thread" => #{
            ~"id" => Id,
            ~"title" => ~"T",
            ~"from" => From,
            ~"to" => To,
            ~"opened" => 10,
            ~"text" => ~"Hello"
        }
    }.

-spec numbered([kanpan_state:event()], pos_integer()) -> [kanpan_state:event()].
numbered([], _) -> [];
numbered([E | Rest], N) -> [E#{~"seq" => N} | numbered(Rest, N + 1)].

-spec dismissed(non_neg_integer()) -> [kanpan_state:event()].
dismissed(0) ->
    [];
dismissed(N) ->
    Id = integer_to_binary(N),
    dismissed(N - 1) ++ [opened(Id, #{}), #{~"type" => ~"card.dismissed", ~"id" => Id}].
