-module(kanpan_mcp_ask).
-behaviour(madoguchi_tool).

-export([name/0, description/0, input_schema/0, call/1]).

name() -> ~"ask".

description() ->
    iolist_to_binary([
        ~"Ask the operator a question as a card on their deck, with options to pick. ",
        ~"Give your session id as from. With wait (up to 50 seconds) it waits for the answer; ",
        ~"otherwise read it later with the card tool."
    ]).

input_schema() ->
    #{
        type => object,
        properties => #{
            from => #{
                type => [integer, string],
                description => ~"your session id, or @NAME if you have a token of your own"
            },
            title => #{type => string, description => ~"the question"},
            options => #{type => array, items => #{type => string}},
            body => #{type => string, description => ~"what the operator needs to decide"},
            recommend => #{type => integer, description => ~"the option you recommend, from 1"},
            risk => #{type => string, enum => [~"high"]},
            reply_to => #{type => integer, description => ~"the session the answer goes to"},
            wait => #{type => integer, description => ~"seconds to wait, at most 50"}
        },
        required => [~"from", ~"title"]
    }.

-spec call(map()) -> {ok, binary()} | {error, binary()}.
call(Args) ->
    maybe
        {ok, From} ?= kanpan_mcp:from(Args),
        {ok, _} ?= kanpan_mcp:text(~"title", Args),
        Body = maps:with(
            [~"title", ~"options", ~"body", ~"recommend", ~"risk", ~"reply_to"], Args
        ),
        {ok, #{~"id" := Id} = Card} ?=
            kanpan_mcp:call(post, ~"/api/cards", Body#{~"from" => From}),
        true ?= is_binary(Id) orelse {error, ~"unexpected answer"},
        case kanpan_mcp:wait(Args) of
            0 -> {ok, kanpan_mcp:answer(Card)};
            W -> kanpan_mcp_card:read(Id, W)
        end
    else
        {ok, _} -> {error, ~"unexpected answer"};
        {error, Reason} -> {error, Reason}
    end.
