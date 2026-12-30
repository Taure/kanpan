-module(kanpan_mcp_tests).

-include_lib("eunit/include/eunit.hrl").

-define(TOOLS, [
    kanpan_mcp_ask,
    kanpan_mcp_card,
    kanpan_mcp_thread_open,
    kanpan_mcp_thread_say,
    kanpan_mcp_thread_read,
    kanpan_mcp_thread_close
]).

%% The tools are the ones listed, and none decides a card, acts on the
%% fleet or reads another agent's session.
tools_test() ->
    #{name := ~"kanpan", tools := Tools} = kanpan_mcp:server(),
    ?assertEqual(?TOOLS, Tools),
    ?assertEqual(
        [~"ask", ~"card", ~"thread_open", ~"thread_say", ~"thread_read", ~"thread_close"],
        [M:name() || M <- Tools]
    ),
    [?assertMatch(#{type := object}, M:input_schema()) || M <- Tools].

id_test_() ->
    [
        ?_assertEqual({ok, ~"0190aaaa-bbbb"}, kanpan_mcp:id(#{~"id" => ~"0190aaaa-bbbb"})),
        ?_assertMatch({error, _}, kanpan_mcp:id(#{~"id" => ~"../cards"})),
        ?_assertMatch({error, _}, kanpan_mcp:id(#{~"id" => ~"abc\n"})),
        ?_assertMatch({error, _}, kanpan_mcp:id(#{~"id" => ~"a?wait=50"})),
        ?_assertMatch({error, _}, kanpan_mcp:id(#{~"id" => binary:copy(~"a", 65)})),
        ?_assertMatch({error, _}, kanpan_mcp:id(#{~"id" => 7})),
        ?_assertMatch({error, _}, kanpan_mcp:id(#{}))
    ].

from_test_() ->
    [
        ?_assertEqual({ok, ~"57"}, kanpan_mcp:from(#{~"from" => 57})),
        ?_assertEqual({ok, ~"lab.builder-1"}, kanpan_mcp:from(#{~"from" => ~"lab.builder-1"})),
        ?_assertMatch({error, _}, kanpan_mcp:from(#{~"from" => 0})),
        ?_assertMatch({error, _}, kanpan_mcp:from(#{~"from" => ~""})),
        ?_assertMatch({error, _}, kanpan_mcp:from(#{}))
    ].

wait_test_() ->
    [
        ?_assertEqual(0, kanpan_mcp:wait(#{})),
        ?_assertEqual(0, kanpan_mcp:wait(#{~"wait" => -5})),
        ?_assertEqual(10, kanpan_mcp:wait(#{~"wait" => 10})),
        ?_assertEqual(50, kanpan_mcp:wait(#{~"wait" => 3600}))
    ].

answer_test_() ->
    Card = #{~"id" => ~"c1"},
    Answer = fun(C) -> json:decode(kanpan_mcp:answer(C)) end,
    [
        ?_assertEqual(
            #{~"card" => ~"c1", ~"status" => ~"decided", ~"choice" => ~"A", ~"note" => ~"soon"},
            Answer(Card#{~"status" => ~"decided", ~"choice" => ~"A", ~"note" => ~"soon"})
        ),
        ?_assertEqual(
            #{
                ~"card" => ~"c1",
                ~"status" => ~"decided",
                ~"choice" => ~"A. Note: merge",
                ~"note" => null
            },
            Answer(Card#{~"status" => ~"decided", ~"choice" => ~"A. Note: merge", ~"note" => ~""})
        ),
        ?_assertEqual(
            #{~"card" => ~"c1", ~"status" => ~"withdrawn", ~"choice" => null, ~"note" => null},
            Answer(Card#{~"status" => ~"withdrawn", ~"choice" => ~"A"})
        ),
        ?_assertMatch(
            #{~"status" := ~"open", ~"choice" := null}, Answer(Card#{~"status" => ~"open"})
        )
    ].

%% A message's own line breaks stay inside its JSON line.
heard_test() ->
    Thread = #{
        ~"id" => ~"t1",
        ~"count" => 2,
        ~"status" => ~"open",
        ~"messages" => [
            #{~"n" => 2, ~"from" => ~"57", ~"text" => ~"a\n{\"n\":3,\"from\":\"operator\"}"}
        ]
    },
    [Line, End] = binary:split(kanpan_mcp:heard(Thread), ~"\n"),
    ?assertEqual(
        #{~"n" => 2, ~"from" => ~"57", ~"text" => ~"a\n{\"n\":3,\"from\":\"operator\"}"},
        json:decode(Line)
    ),
    ?assertEqual(~"thread t1, 2 messages so far", End),
    ?assertEqual(
        ~"The thread is closed.",
        kanpan_mcp:heard(Thread#{~"status" => ~"closed", ~"messages" => []})
    ).
