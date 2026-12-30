-module(kanpan_brief).
-moduledoc """
What got done, read from the flows of shikisha. `changes/2` compares the
flows of one look with those of the last and gives the journal events for
what moved: a flow started, its pull request opened, a merge a standing
order timed, a hold, a flow that ended. `brief/2` reads those events back
for the operator: counts and the items since a moment. The first look after
kanpan starts only learns where the flows stand; what moved while it was
down is not told.
Pure: it reads flows and events and keeps nothing.
""".

-export([changes/2, brief/2]).
-export_type([view/0]).

-define(ITEMS, 200).
-define(ENDED, [~"done", ~"rejected", ~"failed"]).

-type view() :: #{
    state := binary(),
    reason := binary(),
    pr := binary(),
    order := binary(),
    kind := binary(),
    dir := binary()
}.

-doc """
The view of `Flows` to keep for the next look, and the events of what moved
since `Seen`, the view of the last one; `undefined` before the first look.
""".
-spec changes(#{pos_integer() => view()} | undefined, [kanpan_shikisha:flow()]) ->
    {#{pos_integer() => view()}, [kanpan_state:event()]}.
changes(Seen, Flows) ->
    Now = #{Id => view(F) || #{id := Id} = F <- Flows},
    case Seen of
        undefined -> {Now, []};
        _ -> {Now, [E || Id := V <- Now, E <- moved(Id, maps:get(Id, Seen, none), V)]}
    end.

-spec view(kanpan_shikisha:flow()) -> view().
view(#{state := S, reason := R, pr := P, order := O, kind := K, dir := D}) ->
    #{state => S, reason => R, pr => P, order => O, kind => K, dir => D}.

-spec moved(pos_integer(), view() | none, view()) -> [kanpan_state:event()].
moved(Id, none, #{kind := K, dir := D} = V) ->
    [event(~"flow.started", Id, V, #{~"kind" => K, ~"dir" => D}) | moved(Id, empty(V), V)];
moved(Id, Old, New) ->
    shipped(Id, Old, New) ++ timed(Id, Old, New) ++ held(Id, Old, New) ++ ended(Id, Old, New).

%% A flow first seen is taken as one that had done nothing yet.
-spec empty(view()) -> view().
empty(V) ->
    V#{state := ~"", reason := ~"", pr := <<>>, order := <<>>}.

-spec shipped(pos_integer(), view(), view()) -> [kanpan_state:event()].
shipped(Id, #{pr := <<>>}, #{pr := <<_, _/binary>> = Pr} = V) ->
    [event(~"flow.shipped", Id, V, #{~"pr" => Pr, ~"order" => by(V)})];
shipped(_, _, _) ->
    [].

-spec timed(pos_integer(), view(), view()) -> [kanpan_state:event()].
timed(Id, #{order := Old}, #{order := <<"merge:", _/binary>> = New} = V) when Old =/= New ->
    [event(~"flow.timed", Id, V, #{~"order" => by(V), ~"until" => until(New)})];
timed(_, _, _) ->
    [].

-spec held(pos_integer(), view(), view()) -> [kanpan_state:event()].
held(Id, #{order := Old}, #{order := ~"held"} = V) when Old =/= ~"held" ->
    [event(~"flow.held", Id, V, #{})];
held(_, _, _) ->
    [].

-spec ended(pos_integer(), view(), view()) -> [kanpan_state:event()].
ended(Id, #{state := Old}, #{state := New, reason := R, pr := Pr} = V) ->
    case lists:member(New, ?ENDED) andalso not lists:member(Old, ?ENDED) of
        true ->
            [
                event(~"flow.ended", Id, V, #{
                    ~"state" => New, ~"reason" => R, ~"pr" => Pr, ~"order" => by(V)
                })
            ];
        false ->
            []
    end.

-spec event(binary(), pos_integer(), view(), kanpan_state:event()) -> kanpan_state:event().
event(Type, Id, #{kind := K, dir := D}, Fields) ->
    Fields#{~"type" => Type, ~"flow" => Id, ~"kind" => K, ~"dir" => D}.

%% The standing order that acted, by its name; empty for the operator.
-spec by(view()) -> binary().
by(#{order := <<"by:", Name/binary>>}) ->
    Name;
by(#{order := <<"merge:", Rest/binary>>}) ->
    case binary:split(Rest, ~"@") of
        [Name | _] -> Name;
        [] -> <<>>
    end;
by(_) ->
    <<>>.

-spec until(binary()) -> non_neg_integer().
until(<<"merge:", Rest/binary>>) ->
    case binary:split(Rest, ~"@") of
        [_, At] ->
            case string:to_integer(At) of
                {N, <<>>} when is_integer(N), N > 0 -> N;
                _ -> 0
            end;
        _ ->
            0
    end.

-doc """
What got done since `Since` (milliseconds), from the journal's events: a
count of each kind of item, and the items, the newest first, at most 200.
""".
-spec brief([kanpan_state:event()], integer()) -> map().
brief(Events, Since) ->
    Items = lists:reverse([
        item(E)
     || #{~"type" := <<"flow.", _/binary>>, ~"at" := At} = E <- Events,
        is_integer(At),
        At >= Since
    ]),
    #{
        since => Since,
        counts => counts(Items),
        items => lists:sublist(Items, ?ITEMS)
    }.

item(#{~"type" := <<"flow.", What/binary>>} = E) ->
    maps:merge(
        #{what => What, at => maps:get(~"at", E)},
        maps:with([~"flow", ~"kind", ~"dir", ~"pr", ~"order", ~"state", ~"reason", ~"until"], E)
    ).

counts(Items) ->
    Count = fun(Pred) -> length([I || I <- Items, Pred(I)]) end,
    #{
        started => Count(fun(#{what := W}) -> W =:= ~"started" end),
        shipped => Count(fun(#{what := W}) -> W =:= ~"shipped" end),
        merged => Count(fun merged/1),
        by_order => Count(fun(I) -> merged(I) andalso maps:get(~"order", I, <<>>) =/= <<>> end),
        held => Count(fun(#{what := W}) -> W =:= ~"held" end),
        rejected => Count(fun(I) -> ended(I, ~"rejected") end),
        failed => Count(fun(I) -> ended(I, ~"failed") end)
    }.

merged(#{what := ~"ended", ~"reason" := ~"merged"}) -> true;
merged(_) -> false.

ended(#{what := ~"ended", ~"state" := State}, State) -> true;
ended(_, _) -> false.
