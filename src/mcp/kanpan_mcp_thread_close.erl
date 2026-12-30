-module(kanpan_mcp_thread_close).
-behaviour(madoguchi_tool).

-export([name/0, description/0, input_schema/0, call/1]).

name() -> ~"thread_close".

description() ->
    ~"Close a thread you opened, when it is talked through. Give your session id as from.".

input_schema() ->
    #{
        type => object,
        properties => #{
            id => #{type => string},
            from => #{
                type => [integer, string],
                description => ~"your session id, or @NAME if you have a token of your own"
            }
        },
        required => [~"id", ~"from"]
    }.

-spec call(map()) -> {ok, binary()} | {error, binary()}.
call(Args) ->
    maybe
        {ok, Id} ?= kanpan_mcp:id(Args),
        {ok, From} ?= kanpan_mcp:from(Args),
        {ok, _} ?=
            kanpan_mcp:call(post, <<"/api/threads/", Id/binary, "/close">>, #{~"from" => From}),
        {ok, ~"closed"}
    else
        {error, Reason} -> {error, Reason}
    end.
