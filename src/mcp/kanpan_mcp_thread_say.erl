-module(kanpan_mcp_thread_say).
-behaviour(madoguchi_tool).

-export([name/0, description/0, input_schema/0, call/1]).

name() -> ~"thread_say".

description() ->
    ~"Say something in a thread you opened or one sent to your session. Give your session id as from.".

input_schema() ->
    #{
        type => object,
        properties => #{
            id => #{type => string},
            from => #{
                type => [integer, string],
                description => ~"your session id, or @NAME if you have a token of your own"
            },
            text => #{type => string, description => ~"at most 4000 bytes"}
        },
        required => [~"id", ~"from", ~"text"]
    }.

-spec call(map()) -> {ok, binary()} | {error, binary()}.
call(Args) ->
    maybe
        {ok, Id} ?= kanpan_mcp:id(Args),
        {ok, From} ?= kanpan_mcp:from(Args),
        {ok, Text} ?= kanpan_mcp:text(~"text", Args),
        {ok, _} ?=
            kanpan_mcp:call(post, <<"/api/threads/", Id/binary, "/say">>, #{
                ~"from" => From, ~"text" => Text
            }),
        {ok, ~"said"}
    else
        {error, Reason} -> {error, Reason}
    end.
