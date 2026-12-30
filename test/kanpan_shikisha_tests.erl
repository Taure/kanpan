-module(kanpan_shikisha_tests).
-include_lib("eunit/include/eunit.hrl").

sessions_test() ->
    Out = iolist_to_binary([
        ~"54\tidle\tsmart-approve\t13\t0.00\t/home/u/ai\t-\t-\told board\tvibe\tmistral-5-0-flash\t-\n",
        ~"57\twaiting\tauto\t158\t11.05\t/home/u/ai\tr7\tBash: rm -rf x\tcleanup old\tclaude\tclaude-opus-5-5\t12\n",
        ~"garbage line\n",
        ~"x\tidle\tauto\t1\t0.00\t/\t-\t-\tt\tclaude\t-\t-\n"
    ]),
    ?assertMatch(
        [
            #{
                id := 54,
                state := ~"idle",
                request := undefined,
                asks := <<>>,
                flow := undefined,
                model := ~"mistral-5-0-flash"
            },
            #{id := 57, request := ~"r7", asks := ~"Bash: rm -rf x", cost := 11.05, flow := 12}
        ],
        kanpan_shikisha:parse_sessions(Out)
    ).

flows_test() ->
    Out =
        ~"20\tat_gate\t1\tmerge_failed\t/d\topencode\tvibe\t/d/f\ttask\tflow/20\thttps://x/pull/1\t3\t0.50\t60\tsmall\tm\tm\t10\n",
    ?assertMatch(
        [
            #{
                id := 20,
                state := ~"at_gate",
                round := 1,
                reason := ~"merge_failed",
                kind := ~"task",
                pr := ~"https://x/pull/1",
                turns := 3,
                cost := 0.5
            }
        ],
        kanpan_shikisha:parse_flows(Out)
    ),
    ?assertMatch([#{order := <<>>}], kanpan_shikisha:parse_flows(Out)).

%% A newer shikisha says after the order which conductor started the flow,
%% and names the session of each role.
parent_test() ->
    Line =
        ~"22\tat_gate\t1\tready\t/d\topencode:57\tvibe:58\t/d/f\tbuild\tflow/22\t-\t3\t0.50\t60\tsmall\tm\tm\t10\t-\t21\n",
    ?assertMatch(
        [#{parent := 21, session := 57, order := <<>>}], kanpan_shikisha:parse_flows(Line)
    ),
    Old =
        ~"22\tat_gate\t1\tready\t/d\topencode\tvibe\t/d/f\tbuild\tflow/22\t-\t3\t0.50\t60\tsmall\tm\tm\t10\t-\n",
    ?assertMatch([#{parent := undefined, session := undefined}], kanpan_shikisha:parse_flows(Old)),
    Bad =
        ~"22\tat_gate\t1\tready\t/d\topencode:x\tvibe\t/d/f\tbuild\tflow/22\t-\t3\t0.50\t60\tsmall\tm\tm\t10\t-\t-3\n",
    ?assertMatch([#{parent := undefined, session := undefined}], kanpan_shikisha:parse_flows(Bad)).

%% When a flow started is read from the name of its directory.
started_test() ->
    Line = fun(FlowDir) ->
        <<"20\tdone\t1\tmerged\t/d\tpi\tvibe\t", FlowDir/binary,
            "\tbuild\tflow/20\t-\t3\t0.50\t60\tsmall\tm\tm\t10\t-\n">>
    end,
    [#{started := At}] = kanpan_shikisha:parse_flows(
        Line(~"/d/.shikisha/flows/20261230-171759-28")
    ),
    [Utc | _] = calendar:local_time_to_universal_time_dst({{2026, 12, 30}, {17, 17, 59}}),
    ?assertEqual((calendar:datetime_to_gregorian_seconds(Utc) - 62167219200) * 1000, At),
    ?assertMatch([#{started := undefined}], kanpan_shikisha:parse_flows(Line(~"/d/f"))),
    ?assertMatch(
        [#{started := undefined}], kanpan_shikisha:parse_flows(Line(~"/d/20261399-171759-28"))
    ).

%% A newer shikisha says last what a standing order does with the flow.
order_test() ->
    Line = fun(Order) ->
        <<"20\tat_gate\t1\tgreen\t/d\topencode\tvibe\t/d/f\tbuild\tflow/20\thttps://x/pull/1\t3\t0.50\t60\tsmall\tm\tm\t10\t",
            Order/binary, "\n">>
    end,
    ?assertMatch(
        [#{order := ~"merge:own@1798761600"}],
        kanpan_shikisha:parse_flows(Line(~"merge:own@1798761600"))
    ),
    ?assertMatch([#{order := ~"held"}], kanpan_shikisha:parse_flows(Line(~"held"))),
    ?assertMatch([#{order := <<>>}], kanpan_shikisha:parse_flows(Line(~"-"))).

run_test_() ->
    {setup,
        fun() ->
            Fake = filename:join(
                "/tmp", "kanpan_fake_" ++ integer_to_list(erlang:system_time(nanosecond))
            ),
            ok = file:write_file(
                Fake,
                ~"#!/bin/sh\nif [ \"$1\" = fail ]; then echo nope >&2; exit 3; fi\nprintf '%s|' \"$@\"\n"
            ),
            ok = file:change_mode(Fake, 8#700),
            application:set_env(kanpan, shikisha, Fake),
            Fake
        end,
        fun(Fake) ->
            file:delete(Fake),
            application:unset_env(kanpan, shikisha)
        end,
        [
            ?_assertEqual(
                {ok, ~"send|1|a b; $(x)|"}, kanpan_shikisha:run([~"send", ~"1", ~"a b; $(x)"], 5000)
            ),
            ?_assertEqual({error, ~"nope"}, kanpan_shikisha:run([~"fail"], 5000))
        ]}.

relative_program_test() ->
    application:set_env(kanpan, shikisha, "shikisha"),
    ?assertMatch({error, _}, kanpan_shikisha:program()),
    application:unset_env(kanpan, shikisha).
