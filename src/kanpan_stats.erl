-module(kanpan_stats).
-moduledoc """
What the operator's picks say, read from the journal. For each kind of card:
how many opened, how many the operator decided or dismissed and how many kanpan withdrew, how many
picks were undone, the median time from open to the last pick, how often that
pick was the recommended option, and how often it came in under two seconds.
A pick journaled before picks carried their time counts as decided but not
in the times (`timed`).
Fast picks of the recommendation are where a card may not be needed.
Pure: it reads events and keeps nothing.
""".

-export([kinds/1]).

-define(QUICK, 2000).

-doc "One summary for each kind of card in `Events`, by kind.".
-spec kinds([kanpan_state:event()]) -> [map()].
kinds(Events) ->
    Cards = cards(Events, #{}),
    Kinds = lists:usort([K || _ := #{kind := K} <- Cards]),
    [summary(K, [C || _ := #{kind := Kind} = C <- Cards, Kind =:= K]) || K <- Kinds].

cards([], Cards) ->
    Cards;
cards([E | Rest], Cards) ->
    cards(Rest, card(E, Cards)).

card(#{~"type" := ~"card.opened", ~"card" := #{~"id" := Id} = F}, Cards) when is_binary(Id) ->
    Cards#{
        Id => #{
            kind => kind(maps:get(~"kind", F, ~"")),
            created => number(maps:get(~"created", F, 0)),
            recommended => recommended(
                maps:get(~"recommend", F, null), maps:get(~"options", F, [])
            ),
            choice => none,
            at => none,
            undone => 0,
            status => open
        }
    };
card(#{~"type" := Type, ~"id" := Id} = E, Cards) when is_map_key(Id, Cards) ->
    #{Id := C} = Cards,
    Cards#{Id := moved(Type, E, C)};
card(_, Cards) ->
    Cards.

moved(~"card.picked", #{~"choice" := Choice} = E, C) ->
    C#{choice := Choice, at := at(maps:get(~"at", E, none))};
moved(~"card.unpicked", _, #{undone := N} = C) ->
    C#{undone := N + 1, choice := none, at := none};
moved(~"card.decided", _, C) ->
    C#{status := decided};
moved(~"card.dismissed", _, C) ->
    C#{status := dismissed};
moved(~"card.withdrawn", _, C) ->
    C#{status := withdrawn};
moved(_, _, C) ->
    C.

kind(K) when is_binary(K), K =/= ~"" -> K;
kind(_) -> ~"question".

at(N) when is_integer(N) -> N;
at(_) -> none.

number(N) when is_integer(N) -> N;
number(_) -> 0.

recommended(N, Options) when is_integer(N), N >= 1, is_list(Options), N =< length(Options) ->
    lists:nth(N, Options);
recommended(_, _) ->
    none.

summary(Kind, Cards) ->
    Decided = [C || #{status := decided} = C <- Cards],
    Times = lists:sort([At - Created || #{at := At, created := Created} <- Decided, is_integer(At)]),
    #{
        ~"kind" => Kind,
        ~"opened" => length(Cards),
        ~"decided" => length(Decided),
        ~"dismissed" => length([C || #{status := dismissed} = C <- Cards]),
        ~"withdrawn" => length([C || #{status := withdrawn} = C <- Cards]),
        ~"undone" => lists:sum([N || #{undone := N} <- Cards]),
        ~"timed" => length(Times),
        ~"median_ms" => median(Times),
        ~"recommended" => length([C || #{choice := P, recommended := P} = C <- Decided, P =/= none]),
        ~"quick" => length([T || T <- Times, T < ?QUICK])
    }.

median([]) -> null;
median(Times) -> lists:nth((length(Times) + 1) div 2, Times).
