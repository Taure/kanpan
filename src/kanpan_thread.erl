-module(kanpan_thread).
-moduledoc """
A thread: a titled conversation between the operator and agents (ADR 0007).
Pure: a thread from untrusted JSON, from the journal, as JSON; a message
added; who may speak in it; the text an operator's message is sent into a
session with.
""".

-export([new/3, restore/1, fields/1, said/4, said/5, delivered/3, read/2, closed/1, routed/2]).
-export([woke/2, wake/1]).
-export([text/1, speaker/2, quiet/1, unread/1, json/1, summary/1, since/2, note/3]).
-export_type([thread/0, message/0]).

-type message() :: #{
    n := pos_integer(),
    from := binary(),
    text := binary(),
    at := integer(),
    delivery := binary() | undefined
}.

-type thread() :: #{
    id := binary(),
    title := binary(),
    from := binary(),
    to := pos_integer() | undefined,
    flow := pos_integer() | undefined,
    goal := binary() | undefined,
    dir := binary() | undefined,
    wake := binary() | undefined,
    woke := integer() | undefined,
    status := open | closed,
    opened := integer(),
    count := non_neg_integer(),
    read := non_neg_integer(),
    messages := [message()]
}.

-define(OPERATOR, ~"operator").
-define(MAX_TITLE, 300).
-define(MAX_TEXT, 4000).
-define(MAX_GOAL, 2000).
-define(MAX_ID, 64).
-define(KEEP, 200).
-define(QUIET, 20).

-doc """
A new open thread from `In`, the JSON of a request, and its first message.
The operator's thread may go to any session; an agent names itself in
`from` and may send the operator's answers only to its own session.
""".
-spec new(dynamic(), operator | agent, integer()) -> {ok, thread()} | {error, binary()}.
new(In, Who, Now) when is_map(In) ->
    maybe
        {ok, Title} ?= title(maps:get(~"title", In, null)),
        {ok, Text} ?= text(maps:get(~"text", In, null)),
        {ok, From} ?= opener(Who, maps:get(~"from", In, null)),
        {ok, To} ?= to(Who, From, maps:get(~"to", In, null)),
        {ok, Flow} ?= flow(maps:get(~"flow", In, null)),
        {ok, Goal} ?= goal(Who, maps:get(~"goal", In, null)),
        {ok, Dir} ?= dir(Who, maps:get(~"dir", In, null)),
        {ok, Wake} ?= wake(Who, Goal, maps:get(~"wake", In, null)),
        Thread = #{
            id => id(),
            title => Title,
            from => From,
            to => To,
            flow => Flow,
            goal => Goal,
            dir => Dir,
            wake => Wake,
            woke => undefined,
            status => open,
            opened => Now,
            count => 0,
            read => 0,
            messages => []
        },
        {ok, said(Thread, From, Text, Now)}
    else
        {error, Reason} -> {error, Reason}
    end;
new(_, _, _) ->
    {error, ~"a thread is a JSON object"}.

-doc "A thread as `thread.opened` carries it, with its first message.".
-spec fields(thread()) -> map().
fields(#{
    id := Id,
    title := T,
    from := F,
    to := To,
    flow := Flow,
    goal := Goal,
    dir := Dir,
    wake := Wake,
    opened := At,
    messages := [First | _]
}) ->
    #{
        ~"id" => Id,
        ~"title" => T,
        ~"from" => F,
        ~"to" => null_if(To),
        ~"flow" => null_if(Flow),
        ~"goal" => null_if(Goal),
        ~"dir" => null_if(Dir),
        ~"wake" => null_if(Wake),
        ~"opened" => At,
        ~"text" => maps:get(text, First)
    }.

-doc "A thread from the `thread` of a `thread.opened` event, trusting nothing.".
-spec restore(dynamic()) -> {ok, thread()} | {error, binary()}.
restore(#{~"id" := Id, ~"opened" := At, ~"from" := F} = In) when
    is_binary(Id), byte_size(Id) =< ?MAX_ID, is_integer(At), is_binary(F)
->
    maybe
        {ok, Title} ?= title(maps:get(~"title", In, null)),
        {ok, Text} ?= text(maps:get(~"text", In, null)),
        {ok, From} ?= named(F),
        {ok, To} ?= session(maps:get(~"to", In, null)),
        {ok, Flow} ?= flow(maps:get(~"flow", In, null)),
        {ok, Goal} ?= goal(operator, maps:get(~"goal", In, null)),
        {ok, Dir} ?= dir(operator, maps:get(~"dir", In, null)),
        {ok, Wake} ?= wake(operator, Goal, maps:get(~"wake", In, null)),
        Thread = #{
            id => Id,
            title => Title,
            from => From,
            to => To,
            flow => Flow,
            goal => Goal,
            dir => Dir,
            wake => Wake,
            woke => undefined,
            status => open,
            opened => At,
            count => 0,
            read => 0,
            messages => []
        },
        {ok, said(Thread, From, Text, At)}
    else
        {error, Reason} -> {error, Reason}
    end;
restore(_) ->
    {error, ~"a journal thread needs id, opened and from"}.

-doc "`Thread` with the next message, from `From`, added, keeping the last 200.".
-spec said(thread(), binary(), binary(), integer()) -> thread().
said(#{count := C} = Thread, From, Text, At) ->
    said(Thread, C + 1, From, Text, At).

-doc """
`Thread` with message `N` added. A journal's events number their messages,
so that a compacted journal, which keeps only the last ones, numbers them
the same.
""".
-spec said(thread(), pos_integer(), binary(), binary(), integer()) -> thread().
said(#{messages := Ms, read := R} = Thread, N, From, Text, At) ->
    Message = #{n => N, from => From, text => Text, at => At, delivery => undefined},
    Read =
        case From of
            ?OPERATOR -> N;
            _ -> R
        end,
    Thread#{count := N, read := Read, messages := last(Ms ++ [Message])}.

-doc "Whether the operator's message `N` reached its session.".
-spec delivered(thread(), integer(), binary()) -> thread().
delivered(#{messages := Ms} = Thread, N, Delivery) ->
    Thread#{
        messages := [
            case M of
                #{n := N} -> M#{delivery := clip(Delivery, 300)};
                _ -> M
            end
         || M <- Ms
        ]
    }.

-doc "The thread's messages from the operator now go to session `To`.".
-spec routed(thread(), pos_integer()) -> thread().
routed(Thread, To) ->
    Thread#{to := To}.

-doc "The operator has read up to message `N`, which the deck keeps within the count.".
-spec read(thread(), integer()) -> thread().
read(#{read := R} = Thread, N) when N > R ->
    Thread#{read := N};
read(Thread, _) ->
    Thread.

-doc "The goal's conductor was woken for its daily review at `At`.".
-spec woke(thread(), integer()) -> thread().
woke(Thread, At) ->
    Thread#{woke := At}.

-spec closed(thread()) -> thread().
closed(Thread) ->
    Thread#{status := closed}.

-doc "A message's text: not empty, at most 4000 bytes.".
-spec text(dynamic()) -> {ok, binary()} | {error, binary()}.
text(T) when is_binary(T), byte_size(T) =< ?MAX_TEXT ->
    case string:trim(T) of
        ~"" -> {error, ~"text is required"};
        Trimmed when is_binary(Trimmed) -> {ok, Trimmed};
        _ -> {error, ~"text must be UTF-8"}
    end;
text(T) when is_binary(T) ->
    {error, ~"text is at most 4000 bytes"};
text(_) ->
    {error, ~"text is required"}.

-doc """
Whether the agent `From` may speak in `Thread`: one it opened, or one whose
answers go to its session.
""".
-spec speaker(thread(), binary()) -> boolean().
speaker(#{from := From}, From) ->
    From =/= ?OPERATOR;
speaker(#{to := To}, From) when is_integer(To) ->
    From =:= integer_to_binary(To);
speaker(_, _) ->
    false.

-doc "Whether agents have said 20 things since the operator last spoke.".
-spec quiet(thread()) -> boolean().
quiet(#{messages := Ms}) ->
    length(lists:takewhile(fun(#{from := F}) -> F =/= ?OPERATOR end, lists:reverse(Ms))) >= ?QUIET.

-doc "How many messages from agents the operator has not read.".
-spec unread(thread()) -> non_neg_integer().
unread(#{messages := Ms, read := R}) ->
    length([M || #{n := N, from := F} = M <- Ms, N > R, F =/= ?OPERATOR]).

-doc "The thread as JSON, with its messages.".
-spec json(thread()) -> map().
json(#{messages := Ms} = Thread) ->
    (summary(Thread))#{
        messages => [
            #{n => N, from => F, text => T, at => At, delivery => null_if(D)}
         || #{n := N, from := F, text := T, at := At, delivery := D} <- Ms
        ]
    }.

-doc "The thread as JSON, without its messages: what a list shows.".
-spec summary(thread()) -> map().
summary(
    #{
        id := Id,
        title := T,
        from := F,
        to := To,
        flow := Flow,
        goal := Goal,
        dir := Dir,
        wake := Wake,
        woke := Woke,
        status := Status,
        opened := At,
        count := C,
        read := R,
        messages := Ms
    } = Thread
) ->
    Last =
        case lists:reverse(Ms) of
            [#{from := LF, at := LAt} | _] -> #{from => LF, at => LAt};
            [] -> null
        end,
    #{
        id => Id,
        title => T,
        from => F,
        to => null_if(To),
        flow => null_if(Flow),
        goal => null_if(Goal),
        dir => null_if(Dir),
        wake => null_if(Wake),
        woke => null_if(Woke),
        status => Status,
        opened => At,
        count => C,
        read => R,
        unread => unread(Thread),
        last => Last
    }.

-doc "The thread with only the messages after `N`.".
-spec since(thread(), non_neg_integer()) -> thread().
since(#{messages := Ms} = Thread, N) ->
    Thread#{messages := [M || #{n := K} = M <- Ms, K > N]}.

-doc """
What the operator's message is sent into session `Session` as. It holds
only the operator's words and kanpan's: an agent's title is left out, so
nothing an agent wrote reaches a session.
""".
-spec note(thread(), pos_integer(), binary()) -> binary().
note(#{id := Id, title := T, from := From}, Session, Text) ->
    S = integer_to_binary(Session),
    Title =
        case From of
            ?OPERATOR -> [~" (", T, ~")"];
            _ -> []
        end,
    iolist_to_binary([
        ~"The operator writes in kanpan thread ",
        Id,
        Title,
        ~":\n\n",
        Text,
        ~"\n\nAnswer in the thread: kanpan thread say ",
        Id,
        ~" --from ",
        S,
        ~" \"...\""
    ]).

title(T) when is_binary(T) ->
    case string:trim(T) of
        Trimmed when is_binary(Trimmed), Trimmed =/= <<>> -> {ok, clip(Trimmed, ?MAX_TITLE)};
        _ -> {error, ~"title is required"}
    end;
title(_) ->
    {error, ~"title is required"}.

opener(operator, _) ->
    {ok, ?OPERATOR};
opener(agent, F) ->
    case named(F) of
        {ok, ?OPERATOR} -> {error, ~"from must be an agent id"};
        Other -> Other
    end.

named(<<"@", Name/binary>> = F) ->
    case kanpan_config:agent_name(Name) of
        true -> {ok, F};
        false -> {error, ~"from @NAME must name an agent"}
    end;
named(F) when is_binary(F), byte_size(F) > 0, byte_size(F) =< ?MAX_ID ->
    case lists:all(fun id_char/1, binary_to_list(F)) of
        true -> {ok, F};
        false -> {error, ~"from must be an agent id: a-z, A-Z, 0-9, - _ ."}
    end;
named(_) ->
    {error, ~"from must be an agent id of at most 64 characters"}.

to(operator, _, To) ->
    session(To);
to(agent, From, To) ->
    case session(To) of
        {ok, N} when is_integer(N) ->
            case integer_to_binary(N) =:= From of
                true -> {ok, N};
                false -> {error, ~"to must be the agent's own session, as in from"}
            end;
        Other ->
            Other
    end.

session(null) -> {ok, undefined};
session(N) when is_integer(N), N > 0 -> {ok, N};
session(_) -> {error, ~"to must be a session id"}.

%% What done means for a goal (ADR 0008). Only the operator sets one.
goal(_, null) ->
    {ok, undefined};
goal(operator, G) when is_binary(G) ->
    case string:trim(G) of
        Trimmed when is_binary(Trimmed), Trimmed =/= <<>> -> {ok, clip(Trimmed, ?MAX_GOAL)};
        _ -> {error, ~"a goal says what done means"}
    end;
goal(operator, _) ->
    {error, ~"a goal says what done means"};
goal(agent, _) ->
    {error, ~"only the operator sets a goal"}.

%% The time of day, HH:MM on this machine's clock, a goal's conductor is
%% woken for its review. Only the operator sets one, and only on a goal.
wake(_, _, null) ->
    {ok, undefined};
wake(operator, Goal, W) when is_binary(Goal) ->
    case wake(W) of
        {ok, _} -> {ok, W};
        error -> {error, ~"wake is a time of day, HH:MM"}
    end;
wake(operator, _, _) ->
    {error, ~"only a goal wakes"};
wake(agent, _, _) ->
    {error, ~"only the operator sets a wake"}.

-doc "The hour and minute of a wake, `HH:MM`.".
-spec wake(dynamic()) -> {ok, {0..23, 0..59}} | error.
wake(<<H1, H2, ":", M1, M2>>) when
    H1 >= $0, H1 =< $2, H2 >= $0, H2 =< $9, M1 >= $0, M1 =< $5, M2 >= $0, M2 =< $9
->
    case (H1 - $0) * 10 + (H2 - $0) of
        H when H =< 23 -> {ok, {H, (M1 - $0) * 10 + (M2 - $0)}};
        _ -> error
    end;
wake(_) ->
    error.

%% The directory of a goal's conductor, as kanpan resolved it.
dir(_, null) -> {ok, undefined};
dir(operator, <<"/", _/binary>> = D) when byte_size(D) =< 4096 -> {ok, D};
dir(_, _) -> {error, ~"dir is a goal's, set by kanpan"}.

flow(null) -> {ok, undefined};
flow(N) when is_integer(N), N > 0 -> {ok, N};
flow(_) -> {error, ~"flow must be a flow id"}.

last(Ms) when length(Ms) > ?KEEP -> lists:nthtail(length(Ms) - ?KEEP, Ms);
last(Ms) -> Ms.

clip(Bin, Max) ->
    kanpan_card:clip(Bin, Max).

null_if(undefined) -> null;
null_if(V) -> V.

id_char(C) ->
    (C >= $a andalso C =< $z) orelse (C >= $A andalso C =< $Z) orelse (C >= $0 andalso C =< $9) orelse
        C =:= $- orelse C =:= $_ orelse C =:= $..

id() ->
    case jhn_uuid:gen(v7) of
        UUID when is_list(UUID) -> iolist_to_binary(UUID)
    end.
