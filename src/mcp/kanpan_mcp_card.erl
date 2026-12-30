-module(kanpan_mcp_card).
-behaviour(madoguchi_tool).

-export([name/0, description/0, input_schema/0, call/1, read/2]).

name() -> ~"card".

description() ->
    ~"Read the operator's answer to a card you asked. With wait (up to 50 seconds) it waits for one.".

input_schema() ->
    #{
        type => object,
        properties => #{
            id => #{type => string},
            wait => #{type => integer, description => ~"seconds to wait, at most 50"}
        },
        required => [~"id"]
    }.

-spec call(map()) -> {ok, binary()} | {error, binary()}.
call(Args) ->
    case kanpan_mcp:id(Args) of
        {ok, Id} -> read(Id, kanpan_mcp:wait(Args));
        {error, Reason} -> {error, Reason}
    end.

-spec read(binary(), non_neg_integer()) -> {ok, binary()} | {error, binary()}.
read(Id, Wait) ->
    Path = iolist_to_binary([~"/api/cards/", Id, ~"?wait=", integer_to_binary(Wait)]),
    case kanpan_mcp:call(get, Path, none) of
        {ok, #{~"id" := _} = Card} -> {ok, kanpan_mcp:answer(Card)};
        {ok, _} -> {error, ~"unexpected answer"};
        {error, Reason} -> {error, Reason}
    end.
