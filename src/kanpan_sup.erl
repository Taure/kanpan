-module(kanpan_sup).
-moduledoc """
The feed first, then the deck that bumps it, then the fleet that opens cards
on the deck, then the pushes to phones and the listener they reach the
deck on. Rest for one: a new deck gets a new fleet, whose record of what
it has asked is only right for the deck it asked.
""".
-behaviour(supervisor).

-export([start_link/0]).
-export([init/1]).

-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-spec init([]) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    Flags = #{strategy => rest_for_one, intensity => 5, period => 60},
    Children = [
        #{id => kanpan_feed, start => {kanpan_feed, start_link, []}},
        #{id => kanpan_deck, start => {kanpan_deck, start_link, []}},
        #{id => kanpan_fleet, start => {kanpan_fleet, start_link, []}},
        #{id => kanpan_headers_watch, start => {kanpan_headers_watch, start_link, []}},
        #{id => kanpan_push, start => {kanpan_push, start_link, []}},
        #{id => kanpan_remote, start => {kanpan_remote, start_link, []}},
        #{id => kanpan_voice, start => {kanpan_voice, start_link, []}}
    ],
    {ok, {Flags, Children}}.
