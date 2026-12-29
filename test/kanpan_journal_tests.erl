-module(kanpan_journal_tests).
-include_lib("eunit/include/eunit.hrl").

path() ->
    Dir = filename:join([
        "/tmp", "kanpan_journal_tests", integer_to_list(erlang:unique_integer([positive]))
    ]),
    filename:join(Dir, "journal.jsonl").

append_replay_test() ->
    P = path(),
    {ok, J, []} = kanpan_journal:open(P),
    {ok, #{~"seq" := 1, ~"type" := ~"x"}, J1} = kanpan_journal:append(#{~"type" => ~"x"}, J),
    {ok, #{~"seq" := 2}, J2} = kanpan_journal:append(#{~"type" => ~"y", ~"n" => 1}, J1),
    ok = kanpan_journal:close(J2),
    {ok, J3, [#{~"type" := ~"x"}, #{~"type" := ~"y", ~"n" := 1}]} = kanpan_journal:open(P),
    {ok, #{~"seq" := 3}, J4} = kanpan_journal:append(#{~"type" => ~"z"}, J3),
    kanpan_journal:close(J4),
    {ok, #{mode := Mode}} = {ok, file_mode(P)},
    ?assertEqual(8#600, Mode band 8#777).

file_mode(P) ->
    {ok, Info} = file:read_file_info(P),
    #{mode => element(8, Info)}.

partial_line_cut_test() ->
    P = path(),
    {ok, J, []} = kanpan_journal:open(P),
    {ok, _, J1} = kanpan_journal:append(#{~"type" => ~"x"}, J),
    kanpan_journal:close(J1),
    {ok, Fd} = file:open(P, [append]),
    ok = file:write(Fd, ~"{\"seq\":2,\"at"),
    file:close(Fd),
    {ok, J2, [_]} = kanpan_journal:open(P),
    {ok, #{~"seq" := 2}, J3} = kanpan_journal:append(#{~"type" => ~"y"}, J2),
    kanpan_journal:close(J3),
    ?assertNot(filelib:is_file(P ++ ".bad")).

bad_line_kept_test() ->
    P = path(),
    {ok, J, []} = kanpan_journal:open(P),
    {ok, _, J1} = kanpan_journal:append(#{~"type" => ~"x"}, J),
    kanpan_journal:close(J1),
    {ok, Fd} = file:open(P, [append]),
    ok = file:write(Fd, ~"not json\n{\"seq\":3,\"at\":1,\"type\":\"z\"}\n"),
    file:close(Fd),
    {ok, J2, [_]} = kanpan_journal:open(P),
    kanpan_journal:close(J2),
    ?assert(filelib:is_file(P ++ ".bad")).

gap_stops_test() ->
    {Events, _} = kanpan_journal:read(
        ~"{\"seq\":1,\"at\":1,\"type\":\"a\"}\n{\"seq\":3,\"at\":1,\"type\":\"b\"}\n"
    ),
    ?assertEqual(1, length(Events)).
