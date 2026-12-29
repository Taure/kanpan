-module(kanpan_act).
-moduledoc """
What a decided card does, run in a process of its own so that a slow
`shikisha` never holds up the deck. `run/2` reports back to the deck with
`{acted, Id, Delivery, Events}`: one line on what happened, and the events
to journal with it, such as the charter of a session it opened.

The options of each kind of act are fixed here, and a choice that is none of
them does nothing.
""".

-export([run/2, options/1, preamble/2]).

-include_lib("kernel/include/logger.hrl").

-define(DAY, 86400000).

-doc "The options a card of each act offers, in order.".
-spec options(allow | gate | spawn | retire) -> [binary()].
options(allow) -> [~"Allow", ~"Deny"];
options(gate) -> [~"Approve", ~"Reject", ~"Send back"];
options(spawn) -> [~"Spawn", ~"Refuse"];
options(retire) -> [~"Retire", ~"Keep a day", ~"Keep a week"].

-spec run(pid(), kanpan_card:card()) -> ok.
run(Deck, #{id := Id} = Card) ->
    {Delivery, Events} =
        try act(Card) of
            {ok, Text, Es} -> {Text, Es};
            {error, Reason} -> {<<"failed: ", Reason/binary>>, []}
        catch
            Class:Reason:Stack ->
                ?LOG_ERROR(#{
                    msg => ~"act crashed",
                    card => Id,
                    class => Class,
                    reason => Reason,
                    stack => Stack
                }),
                {~"failed: the act crashed", []}
        end,
    Deck ! {acted, Id, kanpan_card:clip(Delivery, 300), Events},
    ok.

act(#{act := #{do := reply, session := S}} = Card) ->
    case kanpan_shikisha:send(S, kanpan_card:answer(Card)) of
        ok -> {ok, <<"sent to session ", (integer_to_binary(S))/binary>>, []};
        {error, _} = E -> E
    end;
act(#{act := #{do := allow, session := S, request := R}, choice := ~"Allow"}) ->
    done(kanpan_shikisha:allow(S, R), ~"allowed");
act(#{act := #{do := allow, session := S, request := R}, choice := ~"Deny", note := Note}) ->
    done(kanpan_shikisha:deny(S, R, Note), ~"denied");
act(#{act := #{do := gate, flow := F}, choice := ~"Approve"}) ->
    done(kanpan_shikisha:approve(F), ~"approved");
act(#{act := #{do := gate, flow := F}, choice := ~"Reject", note := Note}) ->
    done(kanpan_shikisha:reject(F, Note), ~"rejected");
act(#{act := #{do := gate, flow := F}, choice := ~"Send back", note := Note}) ->
    Text =
        case Note of
            ~"" -> ~"Another round, please: address the review.";
            _ -> Note
        end,
    done(kanpan_shikisha:back(F, Text), ~"sent back");
act(#{act := #{do := spawn, spec := Spec}, choice := ~"Spawn"}) ->
    start(Spec);
act(#{act := #{do := spawn, spec := #{parent := Parent}}, choice := ~"Refuse", note := Note}) ->
    tell(Parent, <<"The operator refused the spawn. ", Note/binary>>),
    {ok, ~"refused", []};
act(#{act := #{do := retire, session := S}, choice := ~"Retire"}) ->
    case kanpan_shikisha:close(S) of
        ok -> {ok, ~"retired", [#{~"type" => ~"agent.retired", ~"session" => S}]};
        {error, _} = E -> E
    end;
act(#{act := #{do := retire, session := S}, choice := ~"Keep a day"}) ->
    {ok, ~"kept a day", [kept(S, ?DAY)]};
act(#{act := #{do := retire, session := S}, choice := ~"Keep a week"}) ->
    {ok, ~"kept a week", [kept(S, 7 * ?DAY)]};
act(_) ->
    {error, ~"nothing to do for that choice"}.

done(ok, Text) -> {ok, Text, []};
done({error, _} = E, _) -> E.

kept(S, For) ->
    #{~"type" => ~"agent.kept", ~"session" => S, ~"until" => erlang:system_time(millisecond) + For}.

start(#{
    agent := Agent,
    model := Model,
    dir := Dir,
    purpose := Purpose,
    parent := Parent,
    title := Title,
    text := Text
}) ->
    case kanpan_config:allowed(Dir) of
        false ->
            {error, ~"dir is not under a root kanpan may spawn in"};
        true ->
            case
                kanpan_shikisha:new(#{
                    agent => Agent, model => Model, dir => Dir, text => preamble(Purpose, Text)
                })
            of
                {ok, N} ->
                    _ = kanpan_shikisha:title(N, Title),
                    tell(
                        Parent,
                        <<"Spawned session ", (integer_to_binary(N))/binary, ": ", Title/binary>>
                    ),
                    Charter = #{
                        ~"type" => ~"agent.chartered",
                        ~"session" => N,
                        ~"purpose" => Purpose,
                        ~"parent" => Parent
                    },
                    {ok, <<"spawned session ", (integer_to_binary(N))/binary>>, [Charter]};
                {error, _} = E ->
                    E
            end
    end.

-doc "The first prompt of a session kanpan opens: its purpose, how to reach the operator, then the task.".
-spec preamble(binary(), binary()) -> binary().
preamble(Purpose, Text) ->
    iolist_to_binary([
        ~"You were started through kanpan, the operator's deck, for this purpose:\n\n",
        Purpose,
        ~"\n\nWhen you need a decision from the operator, ask with `kanpan ask` and wait for the answer; ",
        ~"do not guess on anything that is hard to undo. When the purpose is met, or it cannot be, ",
        ~"say so and run `kanpan done` so that the operator can retire this session.\n\nTask:\n\n",
        Text
    ]).

tell(~"operator", _) ->
    ok;
tell(Parent, Text) ->
    case string:to_integer(Parent) of
        {N, <<>>} when is_integer(N), N > 0 ->
            _ = kanpan_shikisha:send(N, Text),
            ok;
        _ ->
            ok
    end.
