-module(kanpan_cli_tests).
-include_lib("eunit/include/eunit.hrl").

parse_test_() ->
    [
        ?_assertEqual(
            {ok,
                {ask, #{options => [~"A", ~"B"], from => ~"57", wait => 60, title => ~"Which one?"}}},
            kanpan_cli:parse([
                ~"ask",
                ~"--from",
                ~"57",
                ~"--option",
                ~"A",
                ~"--option",
                ~"B",
                ~"--wait",
                ~"60",
                ~"Which",
                ~"one?"
            ])
        ),
        ?_assertEqual(usage, kanpan_cli:parse([~"ask", ~"--wait", ~"soon", ~"T"])),
        ?_assertEqual(usage, kanpan_cli:parse([~"ask", ~"--bogus", ~"x", ~"T"])),
        ?_assertEqual(usage, kanpan_cli:parse([~"ask"])),
        ?_assertEqual(usage, kanpan_cli:parse([~"card", ~"../state"])),
        ?_assertMatch(
            {ok, {card, ~"01ab-cd", #{wait := 5}}},
            kanpan_cli:parse([~"card", ~"01ab-cd", ~"--wait", ~"5"])
        ),
        ?_assertEqual(usage, kanpan_cli:parse([~"spawn", ~"--from", ~"1", ~"task"])),
        ?_assertMatch(
            {ok, {spawn, #{from := ~"1", purpose := ~"p", dir := ~"/d", text := ~"do it"}}},
            kanpan_cli:parse([
                ~"spawn", ~"--from", ~"1", ~"--purpose", ~"p", ~"--dir", ~"/d", ~"do", ~"it"
            ])
        ),
        ?_assertEqual(
            {ok, {done, #{session => 4, reason => ~"ok"}}},
            kanpan_cli:parse([~"done", ~"--session", ~"4", ~"--reason", ~"ok"])
        ),
        ?_assertEqual(usage, kanpan_cli:parse([~"done"])),
        ?_assertEqual({ok, fleet}, kanpan_cli:parse([~"fleet"])),
        ?_assertEqual(usage, kanpan_cli:parse([]))
    ].
