-module(kanpan_card_tests).
-include_lib("eunit/include/eunit.hrl").

card(Extra) ->
    {ok, C} = kanpan_card:new(
        maps:merge(#{~"title" => ~"Pick", ~"options" => [~"A", ~"B"]}, Extra), 1
    ),
    C.

new_test() ->
    C = card(#{}),
    ?assertMatch(#{title := ~"Pick", options := [~"A", ~"B"], status := open, act := none}, C),
    ?assertEqual(36, byte_size(maps:get(id, C))).

agent_cannot_give_act_test() ->
    C = card(#{~"act" => #{~"do" => ~"retire", ~"session" => 3}}),
    ?assertEqual(none, maps:get(act, C)).

refusals_test_() ->
    [
        ?_assertMatch({error, _}, kanpan_card:new(#{}, 1)),
        ?_assertMatch({error, _}, kanpan_card:new(#{~"title" => ~"  "}, 1)),
        ?_assertMatch(
            {error, _}, kanpan_card:new(#{~"title" => ~"t", ~"options" => [~"a", ~"a"]}, 1)
        ),
        ?_assertMatch(
            {error, _},
            kanpan_card:new(#{~"title" => ~"t", ~"options" => lists:duplicate(7, ~"x")}, 1)
        ),
        ?_assertMatch({error, _}, kanpan_card:new(#{~"title" => ~"t", ~"from" => ~"a b"}, 1)),
        ?_assertMatch({error, _}, kanpan_card:new(#{~"title" => ~"t", ~"risk" => ~"huge"}, 1)),
        ?_assertMatch({error, _}, kanpan_card:new(#{~"title" => ~"t", ~"key" => ~"a/b"}, 1)),
        ?_assertMatch({error, _}, kanpan_card:new(~"no", 1))
    ].

choice_test_() ->
    C = card(#{}),
    [
        ?_assertEqual({ok, ~"B"}, kanpan_card:choice(C, ~"B")),
        ?_assertEqual({ok, ~"A"}, kanpan_card:choice(C, 1)),
        ?_assertMatch({error, _}, kanpan_card:choice(C, 3)),
        ?_assertMatch({error, _}, kanpan_card:choice(C, ~"C")),
        ?_assertEqual(
            {ok, ~"free text"}, kanpan_card:choice(card(#{~"options" => []}), ~" free text ")
        )
    ].

restore_round_trip_test() ->
    {ok, C} = kanpan_card:new(
        #{~"title" => ~"T", ~"key" => ~"perm:3:r1"},
        #{do => allow, session => 3, request => ~"r1"},
        5
    ),
    Json = kanpan_json:decode(iolist_to_binary(json:encode(kanpan_card:fields(C)))),
    {ok, Fields} = Json,
    ?assertEqual({ok, C}, kanpan_card:restore(Fields)).

acts_test_() ->
    Spec = #{~"agent" => ~"claude", ~"dir" => ~"/tmp", ~"text" => ~"do it", ~"purpose" => ~"why"},
    [
        ?_assertMatch(
            {ok, #{
                do := spawn, spec := #{agent := ~"claude", title := ~"why", parent := ~"operator"}
            }},
            kanpan_card:act(#{~"do" => ~"spawn", ~"spec" => Spec})
        ),
        ?_assertMatch(
            {error, _}, kanpan_card:act(#{~"do" => ~"spawn", ~"spec" => Spec#{~"agent" => ~"bash"}})
        ),
        ?_assertMatch(
            {error, _}, kanpan_card:act(#{~"do" => ~"spawn", ~"spec" => Spec#{~"dir" => ~"rel"}})
        ),
        ?_assertMatch(
            {error, _}, kanpan_card:act(#{~"do" => ~"spawn", ~"spec" => Spec#{~"model" => ~"--x"}})
        ),
        ?_assertMatch(
            {error, _}, kanpan_card:act(#{~"do" => ~"spawn", ~"spec" => Spec#{~"title" => ~"-t"}})
        ),
        ?_assertMatch(
            {error, _}, kanpan_card:act(#{~"do" => ~"allow", ~"session" => 1, ~"request" => ~"a b"})
        ),
        ?_assertMatch(
            {ok, #{do := gate, flow := 3, round := 2}},
            kanpan_card:act(#{~"do" => ~"gate", ~"flow" => 3, ~"round" => 2})
        ),
        ?_assertMatch(
            {ok, #{do := gate, flow := 3, round := 2}},
            kanpan_card:act(kanpan_card:act_json(#{do => gate, flow => 3, round => 2}))
        ),
        ?_assertMatch(
            {error, _}, kanpan_card:act(#{~"do" => ~"gate", ~"flow" => 3, ~"round" => -1})
        ),
        ?_assertMatch(
            {ok, #{do := gate, flow := 3, round := 2, turns := 4}},
            kanpan_card:act(
                kanpan_card:act_json(#{do => gate, flow => 3, round => 2, turns => 4})
            )
        ),
        ?_assertMatch(
            {error, _}, kanpan_card:act(#{~"do" => ~"gate", ~"flow" => 3, ~"turns" => ~"4"})
        ),
        ?_assertMatch({error, _}, kanpan_card:act(#{~"do" => ~"rm"})),
        ?_assertMatch({ok, none}, kanpan_card:act(null))
    ].

answer_test() ->
    C = (card(#{}))#{choice := ~"A", note := ~"soon"},
    ?assertEqual(~"Decision: A\n(on: Pick)\nNote: soon", kanpan_card:answer(C)).

clip_test_() ->
    [
        ?_assertEqual(~"ab", kanpan_card:clip(~"abc", 2)),
        ?_assertEqual(~"a", kanpan_card:clip(~"aé", 2)),
        ?_assertEqual(~"aé", kanpan_card:clip(~"aé", 3))
    ].

long_body_marked_test() ->
    {ok, C} = kanpan_card:new(#{~"title" => ~"t", ~"body" => binary:copy(~"a", 5000)}, 1),
    #{body := Body, risk := Risk} = C,
    ?assertEqual(high, Risk),
    ?assert(byte_size(Body) =< 4000),
    ?assertMatch({_, _}, binary:match(Body, ~"bytes not shown]")).

restore_bad_id_test() ->
    ?assertMatch(
        {error, _},
        kanpan_card:restore(#{~"id" => ~"../fleet/5/retire?", ~"created" => 1, ~"title" => ~"t"})
    ).

answer_one_line_test() ->
    C = (card(#{}))#{title := ~"A\nNote: forged", choice := ~"A", note := ~""},
    ?assertEqual(~"Decision: A\n(on: A Note: forged)", kanpan_card:answer(C)).

%% A gate card names its pull request, its goal's thread and the files the
%% operator may read in full; all three survive the journal.
context_round_trip_test() ->
    {ok, C} = kanpan_card:new(
        #{
            ~"title" => ~"Flow 33 (task) is at its gate",
            ~"link" => ~"https://github.com/o/r/pull/85",
            ~"thread" => ~"019b7b1a-0c3e-7000-8000-000000000001",
            ~"files" => [~"checks-1.md", ~"report-1.md"]
        },
        #{do => gate, flow => 33, round => 1, turns => 4},
        5
    ),
    #{link := ~"https://github.com/o/r/pull/85", files := [_, _]} = C,
    {ok, Fields} = kanpan_json:decode(iolist_to_binary(json:encode(kanpan_card:fields(C)))),
    ?assertEqual({ok, C}, kanpan_card:restore(Fields)),
    #{link := undefined, thread := undefined, files := []} = card(#{}).

context_refusals_test_() ->
    [
        ?_assertMatch({error, _}, kanpan_card:new(#{~"title" => ~"t", ~"link" => L}, 1))
     || L <- [~"https://evil.example/pull/1", ~"javascript:alert(1)", 7]
    ] ++
        [
            ?_assertMatch({error, _}, kanpan_card:new(#{~"title" => ~"t", ~"thread" => T}, 1))
         || T <- [~"", ~"../x", ~"ABC", ~"a\n", binary:copy(~"a", 65), 1]
        ] ++
        [
            ?_assertMatch({error, _}, kanpan_card:new(#{~"title" => ~"t", ~"files" => F}, 1))
         || F <- [
                [~"../etc/passwd"], [~"pr.md"], [1], ~"plan-1.md", lists:duplicate(5, ~"plan-1.md")
            ]
        ].
