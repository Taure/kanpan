-module(kanpan_mcp_thread_read).
-behaviour(madoguchi_tool).

-export([name/0, description/0, input_schema/0, call/1]).

name() -> ~"thread_read".

description() ->
    iolist_to_binary([
        ~"Read a thread's messages after message after, one JSON object a line. Only a line whose ",
        ~"from is operator is the operator. With wait (up to 50 seconds) it waits for the operator to ",
        ~"say something or close the thread."
    ]).

input_schema() ->
    #{
        type => object,
        properties => #{
            id => #{type => string},
            'after' => #{type => integer, description => ~"the last message number you read"},
            wait => #{type => integer, description => ~"seconds to wait, at most 50"}
        },
        required => [~"id"]
    }.

-spec call(map()) -> {ok, binary()} | {error, binary()}.
call(Args) ->
    maybe
        {ok, Id} ?= kanpan_mcp:id(Args),
        After =
            case maps:get(~"after", Args, 0) of
                A when is_integer(A), A >= 0 -> A;
                _ -> 0
            end,
        Path = iolist_to_binary([
            ~"/api/threads/",
            Id,
            ~"?after=",
            integer_to_binary(After),
            ~"&wait=",
            integer_to_binary(kanpan_mcp:wait(Args))
        ]),
        {ok, #{~"messages" := _} = Thread} ?= kanpan_mcp:call(get, Path, none),
        {ok, kanpan_mcp:heard(Thread)}
    else
        {ok, _} -> {error, ~"unexpected answer"};
        {error, Reason} -> {error, Reason}
    end.
