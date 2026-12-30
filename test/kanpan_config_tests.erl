-module(kanpan_config_tests).
-include_lib("eunit/include/eunit.hrl").

allowed_test_() ->
    {setup,
        fun() ->
            Root = "/tmp/kanpan_root_" ++ integer_to_list(erlang:system_time(nanosecond)),
            ok = filelib:ensure_path(filename:join(Root, "repo")),
            ok = file:make_symlink("/etc", filename:join(Root, "link")),
            ok = file:make_symlink("/", filename:join(Root, "slash")),
            ok = file:make_symlink("repo", filename:join(Root, "inside")),
            application:set_env(kanpan, roots, [Root]),
            list_to_binary(Root)
        end,
        fun(_) -> application:unset_env(kanpan, roots) end, fun(Root) ->
            [
                ?_assertEqual({ok, Root}, kanpan_config:allowed(Root)),
                ?_assertEqual(
                    {ok, <<Root/binary, "/repo">>}, kanpan_config:allowed(<<Root/binary, "/repo">>)
                ),
                ?_assertEqual(
                    {ok, <<Root/binary, "/repo">>},
                    kanpan_config:allowed(<<Root/binary, "/inside/.">>)
                ),
                ?_assertEqual(error, kanpan_config:allowed(<<Root/binary, "/missing">>)),
                ?_assertEqual(error, kanpan_config:allowed(<<Root/binary, "/repo/../..">>)),
                ?_assertEqual(error, kanpan_config:allowed(<<Root/binary, "x">>)),
                ?_assertEqual(error, kanpan_config:allowed(~"/etc")),
                ?_assertEqual(error, kanpan_config:allowed(<<Root/binary, "/link">>)),
                ?_assertEqual(error, kanpan_config:allowed(<<Root/binary, "/link/..">>)),
                ?_assertEqual(error, kanpan_config:allowed(<<Root/binary, "/slash">>)),
                ?_assertEqual(error, kanpan_config:allowed(~"relative"))
            ]
        end}.

tokens_test() ->
    Dir = filename:join("/tmp", "kanpan_tok_" ++ integer_to_list(erlang:system_time(nanosecond))),
    application:set_env(kanpan, dir, Dir),
    Ag = kanpan_config:token(agent),
    ?assertEqual(43, byte_size(Ag)),
    ?assertEqual(Ag, kanpan_config:token(agent)),
    ?assertEqual(error, kanpan_config:check(Ag, [operator])),
    Op = kanpan_config:mint(),
    ?assertNotEqual(Op, Ag),
    {ok, Stored} = file:read_file(filename:join(Dir, "operator.sha256")),
    ?assertEqual(nomatch, binary:match(Stored, Op)),
    ?assertEqual({ok, operator}, kanpan_config:check(Op, [operator, agent])),
    ?assertEqual({ok, agent}, kanpan_config:check(Ag, [operator, agent])),
    Op2 = kanpan_config:mint(),
    ?assertEqual(error, kanpan_config:check(Op, [operator])),
    ?assertEqual({ok, operator}, kanpan_config:check(Op2, [operator])),
    ?assertEqual(error, kanpan_config:check(~"short", [operator])),
    application:unset_env(kanpan, dir).

devices_test() ->
    Dir = filename:join("/tmp", "kanpan_dev_" ++ integer_to_list(erlang:system_time(nanosecond))),
    application:set_env(kanpan, dir, Dir),
    Op = kanpan_config:mint(),
    ?assertEqual([], kanpan_config:devices()),
    ?assertEqual(error, kanpan_config:paired(~"ABCDEFGH", 0)),
    ?assertMatch({error, _}, kanpan_config:pair(~"-phone")),
    ?assertMatch({error, _}, kanpan_config:pair(~"Phone")),
    ?assertMatch({error, _}, kanpan_config:pair(~"../x")),
    {ok, Code} = kanpan_config:pair(~"phone"),
    ?assertEqual(8, byte_size(Code)),
    {ok, Pending} = file:read_file(filename:join(Dir, "pairing.json")),
    ?assertEqual(nomatch, binary:match(Pending, Code)),
    Now = erlang:system_time(second),
    ?assertEqual(error, kanpan_config:paired(Code, Now + 601)),
    ?assertEqual(error, kanpan_config:paired(Code, Now)),
    {ok, Code2} = kanpan_config:pair(~"phone"),
    ?assertEqual(error, kanpan_config:paired(~"WRONGONE", Now)),
    <<A:4/binary, B:4/binary>> = Code2,
    {ok, ~"phone", Token} = kanpan_config:paired(<<A/binary, " - ", B/binary>>, Now),
    ?assertEqual(error, kanpan_config:paired(Code2, Now)),
    ?assertEqual([~"phone"], kanpan_config:devices()),
    ?assertEqual({ok, ~"phone"}, kanpan_config:device(Token)),
    ?assertEqual(none, kanpan_config:device(Op)),
    ?assertEqual({ok, operator}, kanpan_config:check(Token, [operator, agent])),
    ?assertEqual(error, kanpan_config:check(Token, [agent])),
    ?assertEqual({ok, operator}, kanpan_config:check(Op, [operator])),
    {ok, Stored} = file:read_file(filename:join([Dir, "devices", "phone.sha256"])),
    ?assertEqual(nomatch, binary:match(Stored, Token)),
    {ok, Code3} = kanpan_config:pair(~"tablet"),
    [?assertEqual(error, kanpan_config:paired(~"WRONGONE", Now)) || _ <- lists:seq(1, 5)],
    ?assertEqual(error, kanpan_config:paired(Code3, Now)),
    ?assertMatch({error, _}, kanpan_config:unlink(~"tablet")),
    ?assertMatch({error, _}, kanpan_config:unlink(~"../operator")),
    ?assertEqual(ok, kanpan_config:unlink(~"phone")),
    ?assertEqual(error, kanpan_config:check(Token, [operator])),
    ?assertEqual({ok, operator}, kanpan_config:check(Op, [operator])),
    application:unset_env(kanpan, dir).

name_test_() ->
    [
        ?_assert(kanpan_config:name(~"phone-2")),
        ?_assertNot(kanpan_config:name(~"")),
        ?_assertNot(kanpan_config:name(~"-x")),
        ?_assertNot(kanpan_config:name(~"a.b")),
        ?_assertNot(kanpan_config:name(~"A")),
        ?_assertNot(kanpan_config:name(binary:copy(~"a", 33)))
    ].
