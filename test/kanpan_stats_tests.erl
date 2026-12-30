-module(kanpan_stats_tests).
-include_lib("eunit/include/eunit.hrl").

opened(Id, Kind, Created) ->
    #{
        ~"type" => ~"card.opened",
        ~"card" => #{
            ~"id" => Id,
            ~"kind" => Kind,
            ~"created" => Created,
            ~"options" => [~"Approve", ~"Reject"],
            ~"recommend" => 1
        }
    }.

picked(Id, Choice, At) ->
    #{~"type" => ~"card.picked", ~"id" => Id, ~"choice" => Choice, ~"at" => At}.

closed(Type, Id) ->
    #{~"type" => Type, ~"id" => Id}.

kinds_test() ->
    Events = [
        opened(~"a", ~"gate", 0),
        picked(~"a", ~"Approve", 1000),
        closed(~"card.decided", ~"a"),
        opened(~"b", ~"gate", 0),
        picked(~"b", ~"Approve", 500),
        closed(~"card.unpicked", ~"b"),
        picked(~"b", ~"Reject", 9000),
        closed(~"card.decided", ~"b"),
        opened(~"c", ~"gate", 0),
        closed(~"card.withdrawn", ~"c"),
        opened(~"d", ~"permission", 0),
        closed(~"card.dismissed", ~"d"),
        opened(~"e", ~"permission", 0)
    ],
    ?assertEqual(
        [
            #{
                ~"kind" => ~"gate",
                ~"opened" => 3,
                ~"decided" => 2,
                ~"dismissed" => 0,
                ~"withdrawn" => 1,
                ~"undone" => 1,
                ~"timed" => 2,
                ~"median_ms" => 1000,
                ~"recommended" => 1,
                ~"quick" => 1
            },
            #{
                ~"kind" => ~"permission",
                ~"opened" => 2,
                ~"decided" => 0,
                ~"dismissed" => 1,
                ~"withdrawn" => 0,
                ~"undone" => 0,
                ~"timed" => 0,
                ~"median_ms" => null,
                ~"recommended" => 0,
                ~"quick" => 0
            }
        ],
        kanpan_stats:kinds(Events)
    ).

untimed_test() ->
    Events = [
        opened(~"a", ~"gate", 0),
        #{~"type" => ~"card.picked", ~"id" => ~"a", ~"choice" => ~"Approve"},
        closed(~"card.decided", ~"a")
    ],
    ?assertMatch(
        [#{~"decided" := 1, ~"timed" := 0, ~"recommended" := 1, ~"median_ms" := null}],
        kanpan_stats:kinds(Events)
    ).

untrusted_test() ->
    Events = [
        #{~"type" => ~"card.opened", ~"card" => #{~"id" => ~"a", ~"recommend" => 7}},
        #{~"type" => ~"card.opened", ~"card" => #{~"id" => 3}},
        #{~"type" => ~"card.picked", ~"id" => ~"nope", ~"choice" => ~"x"},
        #{~"type" => ~"card.picked", ~"id" => ~"a", ~"choice" => null, ~"at" => ~"soon"},
        closed(~"card.decided", ~"a"),
        #{~"type" => ~"other"}
    ],
    ?assertMatch(
        [#{~"kind" := ~"question", ~"opened" := 1, ~"decided" := 1, ~"recommended" := 0}],
        kanpan_stats:kinds(Events)
    ).

none_test() ->
    ?assertEqual([], kanpan_stats:kinds([])).
