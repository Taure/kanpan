-module(kanpan_brief_tests).

-include_lib("eunit/include/eunit.hrl").

first_look_test() ->
    {Seen, Events} = kanpan_brief:changes(undefined, [
        flow(1, ~"done", ~"merged", ~"https://x/1", <<>>)
    ]),
    ?assertEqual([], Events),
    ?assertMatch(#{1 := #{state := ~"done"}}, Seen).

started_test() ->
    {Seen, []} = kanpan_brief:changes(undefined, []),
    {_, Events} = kanpan_brief:changes(Seen, [flow(2, ~"authoring", <<>>, <<>>, <<>>)]),
    ?assertMatch(
        [#{~"type" := ~"flow.started", ~"flow" := 2, ~"kind" := ~"build", ~"dir" := ~"/r/kura"}],
        Events
    ).

new_and_done_test() ->
    {Seen, []} = kanpan_brief:changes(undefined, []),
    {_, Events} = kanpan_brief:changes(Seen, [
        flow(3, ~"done", ~"merged", ~"https://x/3", ~"by:docs")
    ]),
    ?assertEqual([~"flow.started", ~"flow.shipped", ~"flow.ended"], types(Events)),
    ?assertMatch(
        [
            _,
            #{~"pr" := ~"https://x/3", ~"order" := ~"docs"},
            #{~"reason" := ~"merged", ~"order" := ~"docs"}
        ],
        Events
    ).

steps_test() ->
    F = fun(State, Reason, Pr, Order) -> [flow(4, State, Reason, Pr, Order)] end,
    {S1, []} = kanpan_brief:changes(undefined, F(~"authoring", <<>>, <<>>, <<>>)),
    {S2, []} = kanpan_brief:changes(S1, F(~"reviewing", <<>>, <<>>, <<>>)),
    {S3, [Shipped]} = kanpan_brief:changes(S2, F(~"landing", <<>>, ~"https://x/4", <<>>)),
    ?assertMatch(#{~"type" := ~"flow.shipped", ~"order" := <<>>}, Shipped),
    {S4, [Timed]} = kanpan_brief:changes(
        S3, F(~"at_gate", ~"green", ~"https://x/4", ~"merge:libs@1700000000")
    ),
    ?assertMatch(#{~"type" := ~"flow.timed", ~"order" := ~"libs", ~"until" := 1700000000}, Timed),
    {S5, []} = kanpan_brief:changes(
        S4, F(~"at_gate", ~"green", ~"https://x/4", ~"merge:libs@1700000000")
    ),
    {S6, [Held]} = kanpan_brief:changes(S5, F(~"at_gate", ~"green", ~"https://x/4", ~"held")),
    ?assertMatch(#{~"type" := ~"flow.held"}, Held),
    {S7, [Ended]} = kanpan_brief:changes(S6, F(~"done", ~"merged", ~"https://x/4", ~"held")),
    ?assertMatch(#{~"type" := ~"flow.ended", ~"state" := ~"done", ~"order" := <<>>}, Ended),
    ?assertMatch({_, []}, kanpan_brief:changes(S7, F(~"done", ~"merged", ~"https://x/4", ~"held"))).

gone_test() ->
    {S, []} = kanpan_brief:changes(undefined, [flow(5, ~"authoring", <<>>, <<>>, <<>>)]),
    ?assertEqual({#{}, []}, kanpan_brief:changes(S, [])).

bad_until_test() ->
    {S, []} = kanpan_brief:changes(undefined, [flow(6, ~"at_gate", ~"green", ~"https://x/6", <<>>)]),
    {_, [Timed]} = kanpan_brief:changes(S, [
        flow(6, ~"at_gate", ~"green", ~"https://x/6", ~"merge:x@soon")
    ]),
    ?assertMatch(#{~"until" := 0, ~"order" := ~"x"}, Timed).

brief_test() ->
    Events = [
        #{~"type" => ~"card.opened", ~"at" => 50},
        #{~"type" => ~"flow.started", ~"flow" => 1, ~"at" => 90},
        #{~"type" => ~"flow.started", ~"flow" => 2, ~"at" => 100},
        #{
            ~"type" => ~"flow.shipped",
            ~"flow" => 2,
            ~"pr" => ~"https://x/2",
            ~"order" => <<>>,
            ~"at" => 110
        },
        #{~"type" => ~"flow.held", ~"flow" => 2, ~"at" => 115},
        ended(2, ~"done", ~"merged", ~"docs", 120),
        ended(3, ~"done", ~"merged", <<>>, 121),
        ended(4, ~"rejected", ~"operator", <<>>, 122),
        ended(5, ~"failed", ~"timeout", <<>>, 123),
        #{~"type" => ~"flow.started", ~"flow" => 6}
    ],
    #{since := 100, counts := Counts, items := Items} = kanpan_brief:brief(Events, 100),
    ?assertEqual(
        #{
            started => 1,
            shipped => 1,
            merged => 2,
            by_order => 1,
            held => 1,
            rejected => 1,
            failed => 1
        },
        Counts
    ),
    ?assertEqual([123, 122, 121, 120, 115, 110, 100], [At || #{at := At} <- Items]),
    ?assertMatch([#{what := ~"ended", ~"reason" := ~"timeout", ~"flow" := 5} | _], Items).

brief_cap_test() ->
    Events = [#{~"type" => ~"flow.started", ~"flow" => N, ~"at" => N} || N <- lists:seq(1, 250)],
    #{items := Items, counts := #{started := 250}} = kanpan_brief:brief(Events, 0),
    ?assertEqual(200, length(Items)),
    ?assertMatch([#{at := 250} | _], Items).

-spec flow(pos_integer(), binary(), binary(), binary(), binary()) -> kanpan_shikisha:flow().
flow(Id, State, Reason, Pr, Order) ->
    #{
        id => Id,
        state => State,
        round => 1,
        reason => Reason,
        dir => ~"/r/kura",
        author => ~"pi",
        reviewer => ~"vibe",
        kind => ~"build",
        branch => <<>>,
        pr => Pr,
        turns => 1,
        cost => 0.0,
        order => Order,
        session => undefined,
        parent => undefined,
        started => undefined
    }.

-spec ended(pos_integer(), binary(), binary(), binary(), integer()) -> kanpan_state:event().
ended(Flow, State, Reason, Order, At) ->
    #{
        ~"type" => ~"flow.ended",
        ~"flow" => Flow,
        ~"state" => State,
        ~"reason" => Reason,
        ~"order" => Order,
        ~"pr" => <<>>,
        ~"at" => At
    }.

-spec types([kanpan_state:event()]) -> [term()].
types(Events) ->
    [T || #{~"type" := T} <- Events].
