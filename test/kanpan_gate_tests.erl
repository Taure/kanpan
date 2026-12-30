-module(kanpan_gate_tests).

-include_lib("eunit/include/eunit.hrl").

files_test() ->
    [{~"Proposal", proposal, _}] = kanpan_gate:files(#{kind => ~"conduct"}),
    [{~"Review", {review, 3}, _}, {~"Plan", {plan, 3}, _}] =
        kanpan_gate:files(#{kind => ~"plan", reason => ~"approved", round => 3}),
    [{~"Review", {review, 1}, _}, {~"Report", {report, 1}, _}] =
        kanpan_gate:files(#{kind => ~"build", reason => ~"ready", round => 1}),
    [{~"Checks", {checks, 2}, _}, {~"Report", {report, 2}, _}] =
        kanpan_gate:files(#{kind => ~"task", reason => ~"green", round => 2}),
    [{~"Merge", {merge, 1}, _}, {~"Checks", {checks, 1}, _}, {~"Review", _, _}, {~"Report", _, _}] =
        kanpan_gate:files(#{kind => ~"build", reason => ~"merge_failed", round => 1}),
    [] = kanpan_gate:files(#{kind => ~"build", reason => ~"ready", round => 0}).

%% Every flow's files fit a card with room for the rest of its body.
budget_test() ->
    Kinds = [~"conduct", ~"plan", ~"build", ~"task"],
    Reasons = [~"ready", ~"green", ~"merge_failed"],
    [
        ?assert(lists:sum([M || {_, _, M} <- kanpan_gate:files(F)]) =< 3000)
     || K <- Kinds, R <- Reasons, F <- [#{kind => K, reason => R, round => 1}]
    ].

text_test() ->
    Long = binary:copy(~"å", 1000),
    Text = iolist_to_binary(kanpan_gate:text([{~"Plan", {plan, 2}, 100, Long}])),
    <<"\n\nPlan (plan-2.md):\n", _/binary>> = Text,
    {_, _} = binary:match(Text, ~"[1900 bytes not shown]"),
    Short = iolist_to_binary(kanpan_gate:text([{~"Proposal", proposal, 100, ~"  TITLE: x\n"}])),
    ~"\n\nProposal (proposal.md):\nTITLE: x" = Short.

review_test() ->
    Review = ~"[LOW] a.erl:1 - nit\n\nHIGHEST 07ce: low\nVERDICT: ACCEPT\n",
    Text = iolist_to_binary(kanpan_gate:text([{~"Review", {review, 1}, 800, Review}])),
    <<"\n\nReview (review-1.md):\nVerdict: ACCEPT\n[LOW]", _/binary>> = Text,
    Plain = iolist_to_binary(kanpan_gate:text([{~"Review", {review, 1}, 800, ~"1. Medium: x"}])),
    nomatch = binary:match(Plain, ~"Verdict").

checks_test() ->
    Checks =
        ~"pass\tci / CI OK\thttps://x\nfail\tci / Lint\thttps://y\npass\tci / Docs\thttps://z\n",
    Text = iolist_to_binary(kanpan_gate:text([{~"Checks", {checks, 1}, 400, Checks}])),
    ~"\n\nChecks (checks-1.md):\n2 passed\nfail ci / Lint" = Text,
    Shown = ~"pass ci / CI OK https://x\nfail ci / Lint https://y\npending ci / Docs\n",
    ~"\n\nChecks (checks-1.md):\n1 passed\nfail ci / Lint\npending ci / Docs" =
        iolist_to_binary(kanpan_gate:text([{~"Checks", {checks, 1}, 400, Shown}])).

readable_test() ->
    ~"ok å" = kanpan_gate:readable(~"ok å"),
    ~"[this file is not UTF-8 text]" = kanpan_gate:readable(<<255, 0>>),
    Text = iolist_to_binary(kanpan_gate:text([{~"Report", {report, 1}, 100, <<200>>}])),
    {_, _} = binary:match(Text, ~"not UTF-8").

names_test() ->
    Files = [proposal, {plan, 3}, {report, 1}, {review, 12}, {checks, 1}, {merge, 9999}],
    [{ok, F} = kanpan_gate:named(kanpan_gate:name(F)) || F <- Files],
    ~"review-12.md" = kanpan_gate:name({review, 12}).

named_refuses_test_() ->
    [
        ?_assertEqual(error, kanpan_gate:named(N))
     || N <- [
            ~"plan.md",
            ~"pr.md",
            ~"events.jsonl",
            ~"plan-0.md",
            ~"plan-01.md",
            ~"plan-10000.md",
            ~"diff-1.md",
            ~"-rf",
            ~"../plan-1.md",
            ~"plan-1.md/..",
            ~"plan-1.md\n",
            ~"Plan-1.md",
            ~"",
            42,
            null
        ]
    ].

pull_test() ->
    {ok, _} = kanpan_gate:pull(~"https://github.com/widgrensit/x.y_z-1/pull/85"),
    [
        error = kanpan_gate:pull(U)
     || U <- [
            ~"https://x/pull/2",
            ~"http://github.com/o/r/pull/1",
            ~"https://github.com/o/r/pull/0",
            ~"https://github.com/o/r/issues/1",
            ~"https://github.com/o/r/pull/1/files",
            ~"https://github.com/o/r/pull/1?x=1",
            ~"https://github.com.evil.com/o/r/pull/1",
            ~"https://github.com/o/r/pull/1\n",
            ~"javascript:alert(1)",
            ~"-",
            null
        ]
    ].

landed_test() ->
    true = kanpan_gate:landed(~"green"),
    true = kanpan_gate:landed(~"merge_failed"),
    false = kanpan_gate:landed(~"ready").
