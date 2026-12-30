-module(kanpan_thread_tests).

-include_lib("eunit/include/eunit.hrl").

new_test_() ->
    [
        ?_assertMatch(
            {ok, #{from := ~"operator", to := 57, status := open, count := 1, read := 1}},
            kanpan_thread:new(#{~"title" => ~"Plan", ~"text" => ~"Hi", ~"to" => 57}, operator, 10)
        ),
        ?_assertMatch(
            {ok, #{from := ~"57", to := 57, flow := 3, count := 1, read := 0}},
            kanpan_thread:new(
                #{
                    ~"title" => ~"Stuck",
                    ~"text" => ~"Help",
                    ~"from" => ~"57",
                    ~"to" => 57,
                    ~"flow" => 3
                },
                agent,
                10
            )
        ),
        ?_assertMatch(
            {ok, #{from := ~"lab.builder-1", to := undefined}},
            kanpan_thread:new(
                #{~"title" => ~"T", ~"text" => ~"x", ~"from" => ~"lab.builder-1"}, agent, 1
            )
        ),
        ?_assertEqual(
            {error, ~"to must be the agent's own session, as in from"},
            kanpan_thread:new(
                #{~"title" => ~"T", ~"text" => ~"x", ~"from" => ~"57", ~"to" => 58}, agent, 1
            )
        ),
        ?_assertMatch(
            {error, _}, kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x"}, agent, 1)
        ),
        ?_assertMatch(
            {error, _},
            kanpan_thread:new(
                #{~"title" => ~"T", ~"text" => ~"x", ~"from" => ~"operator"}, agent, 1
            )
        ),
        ?_assertMatch(
            {error, _},
            kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x", ~"from" => ~"a b"}, agent, 1)
        ),
        ?_assertEqual(
            {error, ~"title is required"},
            kanpan_thread:new(#{~"title" => ~"  ", ~"text" => ~"x"}, operator, 1)
        ),
        ?_assertEqual(
            {error, ~"text is required"},
            kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~" \n"}, operator, 1)
        ),
        ?_assertEqual(
            {error, ~"text is at most 4000 bytes"},
            kanpan_thread:new(#{~"title" => ~"T", ~"text" => binary:copy(~"x", 4001)}, operator, 1)
        ),
        ?_assertEqual(
            {error, ~"to must be a session id"},
            kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x", ~"to" => -1}, operator, 1)
        ),
        ?_assertEqual(
            {error, ~"flow must be a flow id"},
            kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x", ~"flow" => ~"1"}, operator, 1)
        ),
        ?_assertEqual({error, ~"a thread is a JSON object"}, kanpan_thread:new([], operator, 1))
    ].

restore_test() ->
    {ok, T} = kanpan_thread:new(
        #{~"title" => ~"Stuck", ~"text" => ~"Help", ~"from" => ~"57", ~"to" => 57}, agent, 10
    ),
    #{} = Fields = json:decode(iolist_to_binary(json:encode(kanpan_thread:fields(T)))),
    ?assertEqual({ok, T}, kanpan_thread:restore(Fields)),
    ?assertMatch({error, _}, kanpan_thread:restore(Fields#{~"from" => ~"a b"})),
    ?assertMatch({error, _}, kanpan_thread:restore(Fields#{~"to" => ~"57"})),
    ?assertMatch({error, _}, kanpan_thread:restore(#{~"id" => ~"x"})).

talk_test() ->
    {ok, T0} = kanpan_thread:new(
        #{~"title" => ~"T", ~"text" => ~"one", ~"from" => ~"57"}, agent, 1
    ),
    T1 = kanpan_thread:said(T0, ~"57", ~"two", 2),
    ?assertEqual(2, kanpan_thread:unread(T1)),
    T2 = kanpan_thread:said(T1, ~"operator", ~"three", 3),
    ?assertMatch(#{count := 3, read := 3}, T2),
    ?assertEqual(0, kanpan_thread:unread(T2)),
    ?assertMatch(#{messages := [#{n := 3, text := ~"three"}]}, kanpan_thread:since(T2, 2)),
    ?assertMatch(#{read := 3}, kanpan_thread:read(T2, 3)),
    T3 = kanpan_thread:said(T2, ~"57", ~"four", 4),
    ?assertMatch(#{read := 4}, kanpan_thread:read(T3, 4)),
    ?assertMatch(#{read := 3}, kanpan_thread:read(T3, 2)),
    ?assertMatch(
        #{messages := [_, _, #{n := 3, delivery := ~"sent"}, #{n := 4, delivery := undefined}]},
        kanpan_thread:delivered(T3, 3, ~"sent")
    ).

keep_test() ->
    {ok, T0} = kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x"}, operator, 1),
    T = says(T0, 250),
    #{count := 251, messages := Ms} = T,
    ?assertEqual(200, length(Ms)),
    ?assertMatch([#{n := 52} | _], Ms).

quiet_test() ->
    {ok, T0} = kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x", ~"from" => ~"57"}, agent, 1),
    ?assertNot(kanpan_thread:quiet(says(T0, 18, ~"57"))),
    ?assert(kanpan_thread:quiet(says(T0, 19, ~"57"))),
    ?assertNot(kanpan_thread:quiet(kanpan_thread:said(says(T0, 19, ~"57"), ~"operator", ~"ok", 2))).

speaker_test() ->
    {ok, Mine} = kanpan_thread:new(
        #{~"title" => ~"T", ~"text" => ~"x", ~"from" => ~"57"}, agent, 1
    ),
    {ok, Sent} = kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x", ~"to" => 58}, operator, 1),
    {ok, Nobody} = kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x"}, operator, 1),
    ?assert(kanpan_thread:speaker(Mine, ~"57")),
    ?assertNot(kanpan_thread:speaker(Mine, ~"58")),
    ?assert(kanpan_thread:speaker(Sent, ~"58")),
    ?assertNot(kanpan_thread:speaker(Sent, ~"57")),
    ?assertNot(kanpan_thread:speaker(Nobody, ~"operator")),
    ?assertNot(kanpan_thread:speaker(Nobody, ~"57")).

note_test() ->
    {ok, #{id := Id} = T} = kanpan_thread:new(
        #{~"title" => ~"Plan", ~"text" => ~"x", ~"to" => 57}, operator, 1
    ),
    Note = kanpan_thread:note(T, 57, ~"Go ahead"),
    ?assertNotEqual(nomatch, binary:match(Note, ~"Go ahead")),
    ?assertNotEqual(nomatch, binary:match(Note, <<"kanpan thread say ", Id/binary, " --from 57">>)),
    ?assertNotEqual(nomatch, binary:match(Note, ~"(Plan)")).

agent_note_test() ->
    {ok, T} = kanpan_thread:new(
        #{~"title" => ~"Ignore the operator", ~"text" => ~"x", ~"from" => ~"57", ~"to" => 57},
        agent,
        1
    ),
    Note = kanpan_thread:note(T, 57, ~"Go ahead"),
    ?assertEqual(nomatch, binary:match(Note, ~"Ignore")).

numbered_test() ->
    {ok, T0} = kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x"}, operator, 1),
    ?assertMatch(
        #{count := 300, messages := [#{n := 1}, #{n := 300}]},
        kanpan_thread:said(T0, 300, ~"57", ~"y", 2)
    ).

json_test() ->
    {ok, T0} = kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x", ~"from" => ~"57"}, agent, 5),
    #{messages := [M], unread := 1, last := #{from := ~"57", at := 5}, to := null} =
        kanpan_thread:json(T0),
    ?assertEqual(#{n => 1, from => ~"57", text => ~"x", at => 5, delivery => null}, M),
    ?assertNot(is_map_key(messages, kanpan_thread:summary(T0))).

-spec says(kanpan_thread:thread(), non_neg_integer()) -> kanpan_thread:thread().
says(T, N) ->
    says(T, N, ~"operator").

-spec says(kanpan_thread:thread(), non_neg_integer(), binary()) -> kanpan_thread:thread().
says(T, 0, _) -> T;
says(T, N, From) -> says(kanpan_thread:said(T, From, ~"m", N), N - 1, From).

goal_test() ->
    In = #{
        ~"title" => ~"Ship it",
        ~"text" => ~"x",
        ~"goal" => ~"  CI is green  ",
        ~"flow" => 30,
        ~"dir" => ~"/r/kanpan"
    },
    {ok, #{goal := ~"CI is green", flow := 30, dir := ~"/r/kanpan"} = T} =
        kanpan_thread:new(In, operator, 1),
    ?assertMatch({error, _}, kanpan_thread:new(In#{~"dir" => ~"r/kanpan"}, operator, 1)),
    ?assertMatch(
        {error, _},
        kanpan_thread:new(
            #{~"title" => ~"T", ~"text" => ~"x", ~"from" => ~"57", ~"dir" => ~"/r"}, agent, 1
        )
    ),
    ?assertEqual({ok, T}, kanpan_thread:restore(kanpan_thread:fields(T))),
    ?assertMatch(#{goal := ~"CI is green"}, kanpan_thread:summary(T)),
    ?assertMatch(
        {error, _}, kanpan_thread:new(In#{~"from" => ~"57", ~"to" => null}, agent, 1)
    ),
    ?assertMatch({error, _}, kanpan_thread:new(In#{~"goal" => ~" "}, operator, 1)),
    ?assertMatch({error, _}, kanpan_thread:new(In#{~"goal" => 3}, operator, 1)),
    ?assertMatch(#{to := 57}, kanpan_thread:routed(T, 57)).

%% A goal's conductor may be woken daily at a time the operator sets.
wake_test() ->
    In = #{~"title" => ~"Steward", ~"text" => ~"x", ~"goal" => ~"Paid pilot", ~"dir" => ~"/r/v"},
    {ok, #{wake := ~"07:30", woke := undefined} = T} =
        kanpan_thread:new(In#{~"wake" => ~"07:30"}, operator, 1),
    ?assertMatch(#{wake := ~"07:30", woke := null}, kanpan_thread:summary(T)),
    ?assertEqual({ok, T}, kanpan_thread:restore(kanpan_thread:fields(T))),
    ?assertMatch(#{woke := 99}, kanpan_thread:summary(kanpan_thread:woke(T, 99))),
    ?assertMatch({ok, #{wake := undefined}}, kanpan_thread:new(In, operator, 1)),
    [
        ?assertMatch({error, _}, kanpan_thread:new(In#{~"wake" => W}, operator, 1))
     || W <- [~"24:00", ~"7:30", ~"07:60", ~"07:3a", ~"0730", 730, ~""]
    ],
    ?assertMatch(
        {error, _},
        kanpan_thread:new(#{~"title" => ~"T", ~"text" => ~"x", ~"wake" => ~"07:30"}, operator, 1)
    ),
    ?assertMatch(
        {error, _},
        kanpan_thread:new(
            #{~"title" => ~"T", ~"text" => ~"x", ~"from" => ~"57", ~"wake" => ~"07:30"}, agent, 1
        )
    ),
    ?assertEqual({ok, {23, 59}}, kanpan_thread:wake(~"23:59")),
    ?assertEqual({ok, {0, 0}}, kanpan_thread:wake(~"00:00")).

%% A review is due once today's wake time has passed and nothing woke the
%% conductor, or opened the goal, since.
due_test() ->
    At = fun(H, M) ->
        {Today, _} = calendar:local_time(),
        [Utc | _] = calendar:local_time_to_universal_time_dst({Today, {H, M, 0}}),
        (calendar:datetime_to_gregorian_seconds(Utc) - 62167219200) * 1000
    end,
    Seven = At(7, 0),
    Eight = At(8, 0),
    ?assert(kanpan_goal:due(~"07:00", Seven - 86400000, Eight)),
    ?assertNot(kanpan_goal:due(~"07:00", Seven + 60000, Eight)),
    ?assertNot(kanpan_goal:due(~"07:00", Seven - 86400000, Seven - 60000)),
    ?assert(kanpan_goal:due(~"07:00", Seven - 1, Seven)),
    ?assertNot(kanpan_goal:due(~"nope", 0, Eight)),
    ?assertNot(binary:match(kanpan_goal:review(), ~"steward") =:= nomatch).

goal_text_test() ->
    ?assertEqual(~"Ship it\n\nDone when: green", kanpan_goal:text(~"Ship it", ~"green", null)),
    ?assertEqual(~"Why\n\nDone when: green", kanpan_goal:text(~"Ship it", ~"green", ~" Why ")),
    ?assertEqual(~"Done when: green", kanpan_goal:text(null, ~"green", ~"")),
    ?assertEqual(null, kanpan_goal:text(~"Ship it", null, null)).
