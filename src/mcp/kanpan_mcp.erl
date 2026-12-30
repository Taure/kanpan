-module(kanpan_mcp).
-moduledoc """
`kanpan mcp`: an MCP server (madoguchi, stdio) through which an agent asks
the operator and talks in threads without a shell. Each tool is one call to
the deck's HTTP API with the agent token, as the `kanpan` commands are, so
it can do nothing they cannot.
""".

-include_lib("kernel/include/logger.hrl").

-export([serve/0, server/0, call/3, id/1, from/1, text/2, wait/1, answer/1, heard/1]).

-define(TOOLS, [
    kanpan_mcp_ask,
    kanpan_mcp_card,
    kanpan_mcp_thread_open,
    kanpan_mcp_thread_say,
    kanpan_mcp_thread_read,
    kanpan_mcp_thread_close
]).
-define(MAX_WAIT, 50).
-define(CHUNK, 65536).
-define(MAX_LINE, 1048576).

-doc """
Reads MCP requests, one a line, on file descriptor 0 until it closes, and
writes each answer as a line on 1. Nothing but MCP reaches stdout: the
logger writes to stderr. The escript runs with `-noinput`, so a port reads
the descriptor, and a line longer than 1 MB is dropped.
""".
-spec serve() -> ok.
serve() ->
    ok = logger:remove_handler(default),
    ok = logger:add_handler(default, logger_std_h, #{config => #{type => standard_error}}),
    Port = open_port({fd, 0, 1}, [binary, {line, ?CHUNK}, eof]),
    read(Port, server(), {[], 0}).

read(Port, Server, {Parts, Size} = Acc) ->
    receive
        {Port, {data, {noeol, Part}}} ->
            read(Port, Server, held(Acc, Part));
        {Port, {data, {eol, Part}}} ->
            case held(Acc, Part) of
                {Held, N} when N =< ?MAX_LINE -> answer(Port, Server, Held);
                _ -> ?LOG_WARNING(#{msg => ~"mcp line too long, dropped", bytes => Size})
            end,
            read(Port, Server, {[], 0});
        {Port, eof} ->
            _ = Parts,
            ok
    end.

%% A line too long is no longer kept, only counted, so that it is dropped
%% whole at its end.
held({Parts, Size}, Part) when Size + byte_size(Part) =< ?MAX_LINE ->
    {[Parts, Part], Size + byte_size(Part)};
held({_, Size}, Part) ->
    {[], Size + byte_size(Part)}.

answer(Port, Server, Line) ->
    case string:trim(iolist_to_binary(Line)) of
        <<>> ->
            ok;
        Trimmed when is_binary(Trimmed) ->
            try madoguchi:dispatch(Trimmed, Server) of
                {reply, Reply} -> true = port_command(Port, [json:encode(Reply), $\n]);
                noreply -> ok
            catch
                Class:Reason ->
                    ?LOG_WARNING(#{msg => ~"mcp request crashed", class => Class, reason => Reason})
            end
    end.

-spec server() -> madoguchi:server().
server() ->
    #{name => ~"kanpan", version => version(), tools => ?TOOLS}.

version() ->
    _ = application:load(kanpan),
    case application:get_key(kanpan, vsn) of
        {ok, Vsn} when is_list(Vsn) ->
            list_to_binary([C || C <- Vsn, is_integer(C), C < 128]);
        _ ->
            ~"0"
    end.

-doc "One request to the deck, as `kanpan_cli` makes it.".
-spec call(get | post, binary(), map() | none) -> {ok, map()} | {error, binary()}.
call(Method, Path, Body) ->
    kanpan_cli:call(Method, Path, Body).

-doc "The id of a card or thread: letters, digits and dashes only, so that it stays one path segment.".
-spec id(map()) -> {ok, binary()} | {error, binary()}.
id(#{~"id" := Id}) when is_binary(Id), byte_size(Id) > 0, byte_size(Id) =< 64 ->
    case re:run(Id, ~"^[A-Za-z0-9-]+\\z") of
        {match, _} -> {ok, Id};
        nomatch -> {error, ~"id is not a kanpan id"}
    end;
id(_) ->
    {error, ~"id is required"}.

-doc "Who the agent is: its session id, or another name the operator knows it by.".
-spec from(map()) -> {ok, binary()} | {error, binary()}.
from(#{~"from" := F}) when is_integer(F), F > 0 -> {ok, integer_to_binary(F)};
from(#{~"from" := F}) when is_binary(F), F =/= <<>> -> {ok, F};
from(_) -> {error, ~"from is required: your session id, or @NAME"}.

-doc "A text argument that is not empty.".
-spec text(binary(), map()) -> {ok, binary()} | {error, binary()}.
text(Name, Args) ->
    case maps:get(Name, Args, null) of
        T when is_binary(T), T =/= <<>> -> {ok, T};
        _ -> {error, <<Name/binary, " must be text">>}
    end.

-doc "How long to wait, in seconds: 0 to 50.".
-spec wait(map()) -> non_neg_integer().
wait(#{~"wait" := W}) when is_integer(W), W > 0 -> min(W, ?MAX_WAIT);
wait(_) -> 0.

-doc """
What a card says of its answer, as JSON, so that an option's own text
cannot pass for a note of the operator's: `status` is `decided`,
`pending` (picked, not final yet), `open` (no answer yet), `dismissed` or
`withdrawn`.
""".
-spec answer(map()) -> binary().
answer(#{~"id" := Id, ~"status" := Status} = Card) when is_binary(Id), is_binary(Status) ->
    Choice =
        case Status of
            ~"decided" -> maps:get(~"choice", Card, null);
            ~"pending" -> maps:get(~"choice", Card, null);
            _ -> null
        end,
    Note =
        case {Status, maps:get(~"note", Card, null)} of
            {~"decided", N} when is_binary(N), N =/= <<>> -> N;
            _ -> null
        end,
    iolist_to_binary(json:encode(#{card => Id, status => Status, choice => Choice, note => Note})).

-doc """
A thread's messages, one JSON object a line, so that a message's own line
breaks cannot pass for another message, then whether it is closed.
""".
-spec heard(map()) -> binary().
heard(#{~"id" := Id, ~"messages" := Ms} = Thread) when is_binary(Id), is_list(Ms) ->
    Lines = [
        [json:encode(#{n => N, from => F, text => T}), $\n]
     || #{~"n" := N, ~"from" := F, ~"text" := T} <- Ms, is_integer(N)
    ],
    End =
        case Thread of
            #{~"status" := ~"closed"} ->
                ~"The thread is closed.";
            #{~"count" := C} when is_integer(C) ->
                [~"thread ", Id, ~", ", integer_to_binary(C), ~" messages so far"];
            _ ->
                [~"thread ", Id]
        end,
    iolist_to_binary([Lines, End]).
