-module(kanpan_act).
-moduledoc """
What a decided card does, run in a process of its own so that a slow
`shikisha` never holds up the deck. `run/2` reports back to the deck with
`{acted, Id, Delivery, Events}`: one line on what happened, and the events
to journal with it. A spawn journals the charter itself, before the new
session gets its first prompt, so it never runs without one.

The options of each kind of act are fixed here, and a choice that is none of
them does nothing.
""".

-export([run/2, options/1, preamble/3, say/5, say_all/4]).

-include_lib("kernel/include/logger.hrl").

-define(DAY, 86400000).

-doc "The options a card of each act offers, in order.".
-spec options(allow | gate | landing | veto | spawn | retire) -> [binary()].
options(allow) -> [~"Allow", ~"Deny"];
options(gate) -> [~"Approve", ~"Reject", ~"Send back"];
options(landing) -> [~"Merge", ~"Reject", ~"Send back"];
options(veto) -> [~"Let it merge", ~"Hold"];
options(spawn) -> [~"Spawn", ~"Refuse"];
options(retire) -> [~"Retire", ~"Keep a day", ~"Keep a week"].

-doc """
Send the operator's message `N` of thread `Id` into `Session`, and tell the
deck how it went with `{thread_sent, Id, N, Delivery}`.
""".
-spec say(pid(), binary(), pos_integer(), pos_integer(), binary()) -> ok.
say(Deck, Id, N, Session, Text) ->
    Delivery =
        try kanpan_shikisha:send(Session, Text) of
            ok -> ~"sent";
            {error, R} -> <<"failed: ", R/binary>>
        catch
            Class:Reason ->
                ?LOG_WARNING(#{msg => ~"thread send crashed", class => Class, reason => Reason}),
                ~"failed: the send crashed"
        end,
    Deck ! {thread_sent, Id, N, Delivery},
    ok.

-doc "Sends each of `Notes`, in order, as `say/5` does.".
-spec say_all(pid(), binary(), pos_integer(), [{pos_integer(), binary()}]) -> ok.
say_all(Deck, Id, Session, Notes) ->
    _ = [say(Deck, Id, N, Session, Note) || {N, Note} <- Notes],
    ok.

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
act(#{act := #{do := gate, flow := F} = Gate} = Card) ->
    case at_gate(F, maps:get(round, Gate, any), maps:get(turns, Gate, any)) of
        true -> gate(Card);
        false -> {error, ~"the flow is no longer at the gate this card showed"};
        {error, _} = E -> E
    end;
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

gate(#{act := #{flow := F}, choice := ~"Approve"}) ->
    done(kanpan_shikisha:approve(F), ~"approved");
gate(#{act := #{flow := F}, choice := ~"Merge"}) ->
    done(kanpan_shikisha:merge(F), ~"merged");
gate(#{act := #{flow := F}, choice := ~"Hold"}) ->
    done(kanpan_shikisha:hold(F), ~"held: the flow waits for you");
gate(#{choice := ~"Let it merge"}) ->
    {ok, ~"left to the standing order", []};
gate(#{act := #{flow := F}, choice := ~"Reject", note := Note}) ->
    done(kanpan_shikisha:reject(F, Note), ~"rejected");
gate(#{act := #{flow := F}, choice := ~"Send back", note := Note}) ->
    Text =
        case Note of
            ~"" -> ~"Another round, please: address the review.";
            _ -> Note
        end,
    done(kanpan_shikisha:back(F, Text), ~"sent back");
gate(_) ->
    {error, ~"nothing to do for that choice"}.

at_gate(F, Round, Turns) ->
    case kanpan_shikisha:flows() of
        {ok, Flows} ->
            [
                Id
             || #{id := Id, state := ~"at_gate", round := R, turns := T} <- Flows,
                Id =:= F,
                Round =:= any orelse R =:= Round,
                Turns =:= any orelse T =:= Turns
            ] =/= [];
        {error, _} = E ->
            E
    end.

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
        error ->
            {error, ~"dir is not under a root kanpan may spawn in"};
        {ok, Real} when Real =/= Dir ->
            {error, ~"dir changed on disk since the operator saw it"};
        {ok, Real} ->
            case kanpan_shikisha:new(#{agent => Agent, model => Model, dir => Real}) of
                {ok, N} ->
                    Charter = #{
                        ~"type" => ~"agent.chartered",
                        ~"session" => N,
                        ~"purpose" => Purpose,
                        ~"parent" => Parent
                    },
                    case kanpan_deck:record(Charter) of
                        ok ->
                            started(N, Parent, Title, Purpose, Text);
                        {error, _} ->
                            _ = kanpan_shikisha:close(N),
                            {error, ~"could not record the charter; the session was closed"}
                    end;
                {error, _} = E ->
                    E
            end
    end.

-doc "The first prompt of a session kanpan opens: who it is, its purpose, how to reach the operator, then the task.".
-spec preamble(pos_integer(), binary(), binary()) -> binary().
started(N, Parent, Title, Purpose, Text) ->
    Id = integer_to_binary(N),
    _ = kanpan_shikisha:title(N, Title),
    Sent = kanpan_shikisha:send(N, preamble(N, Purpose, Text)),
    tell(Parent, <<"Spawned session ", Id/binary, ": ", Title/binary>>),
    case Sent of
        ok ->
            {ok, <<"spawned session ", Id/binary>>, []};
        {error, R} ->
            {ok, <<"spawned session ", Id/binary, ", its first prompt failed: ", R/binary>>, []}
    end.

preamble(N, Purpose, Text) ->
    Id = integer_to_binary(N),
    K = [kanpan_config:cli_env(), ~"kanpan"],
    iolist_to_binary([
        ~"You are shikisha session ",
        Id,
        ~", started through kanpan, the operator's deck, for this purpose:\n\n",
        Purpose,
        ~"\n\nWhen you need a decision from the operator, ask and wait for the answer:\n",
        [
            ~"  ",
            K,
            ~" ask --from ",
            Id,
            ~" --option \"First\" --option \"Second\" --wait 3600 \"The question\"\n"
        ],
        ~"To talk something through with the operator instead, open a thread; their answers come into this session:\n",
        [
            ~"  ",
            K,
            ~" thread open --from ",
            Id,
            ~" --to ",
            Id,
            ~" --title \"What it is about\" \"Your message\"\n"
        ],
        ~"Do not guess on anything that is hard to undo. When the purpose is met, or cannot be, say so and run:\n",
        [~"  ", K, ~" done --session ", Id, ~" --reason \"one line on the outcome\"\n"],
        ~"so that the operator can retire this session. To hand part of the work to a new agent, ",
        [~"propose it with `", K, ~" spawn --from ", Id, ~"`; the operator decides.\n\nTask:\n\n"],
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
