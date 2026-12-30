-module(kanpan_gate).
-moduledoc """
What a gate card shows of its flow (ADR 0013): which of the flow's files to
read, the text made of them, each cut to its share of the card, and the
names those files go by. Pure.
""".

-export([files/1, text/1, readable/1, name/1, named/1, pull/1, landed/1]).

-export_type([file/0]).

-type file() :: proposal | {plan | report | review | checks | merge, pos_integer()}.

-doc """
The files a flow at its gate is judged by, each with a label and the bytes it
may take of the card: a conductor's proposal; the reviewer's verdict and the
plan or report of the round; at a landing gate also the checks, and why the
merge failed.
""".
-spec files(map()) -> [{binary(), file(), pos_integer()}].
files(#{kind := ~"conduct"}) ->
    [{~"Proposal", proposal, 2600}];
files(#{kind := Kind, reason := Reason, round := R}) when is_integer(R), R > 0 ->
    Main =
        case Kind of
            ~"plan" -> {~"Plan", {plan, R}, 1500};
            _ -> {~"Report", {report, R}, 1500}
        end,
    [{~"Merge", {merge, R}, 300} || Reason =:= ~"merge_failed"] ++
        [{~"Checks", {checks, R}, 400} || landed(Reason)] ++
        [{~"Review", {review, R}, 800} || Kind =/= ~"task"] ++
        [Main];
files(_) ->
    [].

-doc "The files read, as the part of a card's body that shows them.".
-spec text([{binary(), file(), pos_integer(), binary()}]) -> iolist().
text(Read) ->
    [section(Label, File, Max, readable(Text)) || {Label, File, Max, Text} <- Read].

section(Label, {checks, _} = File, Max, Text) ->
    head(Label, File, cut(checks(Text), Max));
section(Label, {review, _} = File, Max, Text) ->
    head(Label, File, [verdict(Text), cut(Text, Max)]);
section(Label, File, Max, Text) ->
    head(Label, File, cut(Text, Max)).

head(Label, File, Body) ->
    [~"\n\n", Label, ~" (", name(File), ~"):\n", Body].

cut(Text, Max) ->
    Trimmed = trim(Text),
    case kanpan_card:clip(Trimmed, Max) of
        Trimmed ->
            Trimmed;
        Kept ->
            Left = byte_size(Trimmed) - byte_size(Kept),
            [Kept, ~"\n[", integer_to_binary(Left), ~" bytes not shown]"]
    end.

%% A count of the checks that passed, and every one that did not.
%% `shikisha flow show` prints the file's tabs as spaces: a line is the
%% state, the name, and the link to the run.
checks(Text) ->
    Lines = [check(L) || L <- binary:split(Text, ~"\n", [global]), L =/= <<>>],
    Passed = length([ok || {~"pass", _} <- Lines]),
    Other = [[~"\n", State, ~" ", Name] || {State, Name} <- Lines, State =/= ~"pass"],
    iolist_to_binary([integer_to_binary(Passed), ~" passed", Other]).

check(Line) ->
    case
        re:run(Line, ~"^(\\S+)\\s+(.*?)(?:\\s+https?://\\S+)?\\s*$", [
            dollar_endonly, {capture, all_but_first, binary}
        ])
    of
        {match, [State, Name]} when is_binary(State), is_binary(Name) -> {State, Name};
        _ -> {Line, <<>>}
    end.

verdict(Text) ->
    case
        re:run(Text, ~"^VERDICT:[ \t]*(\\S[^\n]*)", [multiline, {capture, all_but_first, binary}])
    of
        {match, [V]} -> [~"Verdict: ", trim(V), ~"\n"];
        _ -> []
    end.

trim(B) ->
    case string:trim(B) of
        T when is_binary(T) -> T;
        _ -> B
    end.

-doc "A flow file's text, or a note in its place when it is not UTF-8.".
-spec readable(binary()) -> binary().
readable(B) ->
    case unicode:characters_to_binary(B) of
        B -> B;
        _ -> ~"[this file is not UTF-8 text]"
    end.

-doc "The name a flow file has in its flow's directory.".
-spec name(file()) -> binary().
name(proposal) -> ~"proposal.md";
name({Kind, N}) -> iolist_to_binary([atom_to_binary(Kind), ~"-", integer_to_binary(N), ~".md"]).

-doc "The file a name stands for; only names `name/1` gives.".
-spec named(term()) -> {ok, file()} | error.
named(~"proposal.md") ->
    {ok, proposal};
named(B) when is_binary(B) ->
    case
        re:run(B, ~"^([a-z]+)-([1-9][0-9]{0,3})\\.md$", [
            dollar_endonly, {capture, all_but_first, binary}
        ])
    of
        {match, [Kind, N]} when is_binary(Kind), is_binary(N) ->
            case kind(Kind) of
                {ok, K} -> {ok, {K, binary_to_integer(N)}};
                error -> error
            end;
        _ ->
            error
    end;
named(_) ->
    error.

kind(~"plan") -> {ok, plan};
kind(~"report") -> {ok, report};
kind(~"review") -> {ok, review};
kind(~"checks") -> {ok, checks};
kind(~"merge") -> {ok, merge};
kind(_) -> error.

-doc "A pull request on GitHub, `https://github.com/OWNER/REPO/pull/N`, and nothing else.".
-spec pull(term()) -> {ok, binary()} | error.
pull(<<"https://github.com/", Rest/binary>> = Url) when byte_size(Url) =< 300 ->
    case
        re:run(Rest, ~"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]{0,9}$", [
            dollar_endonly, {capture, none}
        ])
    of
        match -> {ok, Url};
        nomatch -> error
    end;
pull(_) ->
    error.

-doc "A landing gate is passed with a merge, not an approve.".
-spec landed(binary()) -> boolean().
landed(~"green") -> true;
landed(~"no_checks") -> true;
landed(~"merge_failed") -> true;
landed(_) -> false.
