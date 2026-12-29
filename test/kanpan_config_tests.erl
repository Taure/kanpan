-module(kanpan_config_tests).
-include_lib("eunit/include/eunit.hrl").

allowed_test_() ->
    {setup,
        fun() ->
            Root = filename:join(
                "/tmp", "kanpan_root_" ++ integer_to_list(erlang:unique_integer([positive]))
            ),
            ok = filelib:ensure_path(filename:join(Root, "repo")),
            application:set_env(kanpan, roots, [Root]),
            list_to_binary(Root)
        end,
        fun(_) -> application:unset_env(kanpan, roots) end, fun(Root) ->
            [
                ?_assert(kanpan_config:allowed(Root)),
                ?_assert(kanpan_config:allowed(<<Root/binary, "/repo">>)),
                ?_assertNot(kanpan_config:allowed(<<Root/binary, "/missing">>)),
                ?_assertNot(kanpan_config:allowed(<<Root/binary, "/repo/../..">>)),
                ?_assertNot(kanpan_config:allowed(<<Root/binary, "x">>)),
                ?_assertNot(kanpan_config:allowed(~"/etc"))
            ]
        end}.

tokens_test() ->
    Dir = filename:join(
        "/tmp", "kanpan_tok_" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    application:set_env(kanpan, dir, Dir),
    Op = kanpan_config:token(operator),
    Ag = kanpan_config:token(agent),
    ?assertEqual(43, byte_size(Op)),
    ?assertNotEqual(Op, Ag),
    ?assertEqual(Op, kanpan_config:token(operator)),
    ?assertEqual({ok, operator}, kanpan_config:check(Op, [operator, agent])),
    ?assertEqual({ok, agent}, kanpan_config:check(Ag, [operator, agent])),
    ?assertEqual(error, kanpan_config:check(Ag, [operator])),
    ?assertEqual(error, kanpan_config:check(~"short", [operator])),
    application:unset_env(kanpan, dir).
