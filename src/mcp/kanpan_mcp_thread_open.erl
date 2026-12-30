-module(kanpan_mcp_thread_open).
-behaviour(madoguchi_tool).

-export([name/0, description/0, input_schema/0, call/1]).

name() -> ~"thread_open".

description() ->
    iolist_to_binary([
        ~"Open a thread with the operator to talk something through. Give your session id as from, ",
        ~"and as to so that the operator's answers also come into your session."
    ]).

input_schema() ->
    #{
        type => object,
        properties => #{
            from => #{
                type => [integer, string],
                description => ~"your session id, or @NAME if you have a token of your own"
            },
            title => #{type => string},
            text => #{type => string, description => ~"the first message, at most 4000 bytes"},
            to => #{type => integer, description => ~"your own session id"},
            flow => #{type => integer, description => ~"the flow it is about"}
        },
        required => [~"from", ~"title", ~"text"]
    }.

-spec call(map()) -> {ok, binary()} | {error, binary()}.
call(Args) ->
    maybe
        {ok, From} ?= kanpan_mcp:from(Args),
        Body = maps:with([~"title", ~"text", ~"to", ~"flow"], Args),
        {ok, #{~"id" := Id}} ?=
            kanpan_mcp:call(post, ~"/api/threads", Body#{~"from" => From}),
        true ?= is_binary(Id) orelse {error, ~"unexpected answer"},
        {ok, iolist_to_binary([~"thread ", Id, ~" is open; read it for the operator's answer"])}
    else
        {ok, _} -> {error, ~"unexpected answer"};
        {error, Reason} -> {error, Reason}
    end.
