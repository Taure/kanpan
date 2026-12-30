-module(kanpan_mcp).
-moduledoc """
`kanpan mcp`: an MCP server (madoguchi, stdio) through which an agent asks
the operator and talks in threads without a shell. Each tool is one call to
the deck's HTTP API with the agent token, as the `kanpan` commands are, so
it can do nothing they cannot.
""".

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

-doc "Reads MCP requests on stdin until it closes. Nothing but MCP may reach stdout, so the logger is off.".
-spec serve() -> ok.
serve() ->
    ok = logger:set_primary_config(level, none),
    ok = io:setopts(standard_io, [{encoding, unicode}]),
    madoguchi_stdio:start(server()).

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
    case re:run(Id, ~"^[A-Za-z0-9-]+$") of
        {match, _} -> {ok, Id};
        nomatch -> {error, ~"id is not a kanpan id"}
    end;
id(_) ->
    {error, ~"id is required"}.

-doc "Who the agent is: its session id, or another name the operator knows it by.".
-spec from(map()) -> {ok, binary()} | {error, binary()}.
from(#{~"from" := F}) when is_integer(F), F > 0 -> {ok, integer_to_binary(F)};
from(#{~"from" := F}) when is_binary(F), F =/= <<>> -> {ok, F};
from(_) -> {error, ~"from is required: your session id"}.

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

-doc "What a card says of its answer.".
-spec answer(map()) -> binary().
answer(#{~"id" := Id} = Card) when is_binary(Id) ->
    iolist_to_binary([~"card ", Id, ~": ", status(Card)]).

status(#{~"status" := ~"decided", ~"choice" := Choice} = Card) when is_binary(Choice) ->
    case maps:get(~"note", Card, <<>>) of
        N when is_binary(N), N =/= <<>> -> [~"decided: ", Choice, ~". Note: ", N];
        _ -> [~"decided: ", Choice]
    end;
status(#{~"status" := S}) when S =:= ~"dismissed"; S =:= ~"withdrawn" ->
    [~"the operator did not answer: ", S];
status(#{~"status" := ~"pending", ~"choice" := Choice}) when is_binary(Choice) ->
    [~"picked, not final yet: ", Choice, ~". Read the card again."];
status(_) ->
    ~"no answer yet. Read the card again with a wait.".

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
