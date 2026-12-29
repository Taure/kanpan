-module(kanpan_feed).
-moduledoc """
A counter that goes up whenever something a screen shows has changed: a card
or the fleet. A screen waits for a number above the one it has, then reads
the whole state again. Nothing is queued, so a slow screen never holds
anything up and never misses a change: it sees the latest.
""".
-behaviour(gen_server).

-export([start_link/0, bump/0, now/0, wait/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-define(MAX_WAIT, 55000).

-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "Tell the waiting screens that something changed.".
-spec bump() -> ok.
bump() ->
    gen_server:cast(?MODULE, bump).

-spec now() -> non_neg_integer().
now() ->
    count(gen_server:call(?MODULE, now)).

-doc "The version once it is above `Since`, or the same one after `Ms` (at most 55 s).".
-spec wait(non_neg_integer(), non_neg_integer()) -> non_neg_integer().
wait(Since, Ms) ->
    Limit = min(Ms, ?MAX_WAIT),
    count(gen_server:call(?MODULE, {wait, Since, Limit}, Limit + 5000)).

count(N) when is_integer(N), N >= 0 -> N.

-type state() :: #{version := non_neg_integer(), waiters := [{gen_server:from(), reference()}]}.

-spec init([]) -> {ok, state()}.
init([]) ->
    {ok, #{version => 0, waiters => []}}.

-spec handle_call(term(), gen_server:from(), state()) ->
    {reply, term(), state()} | {noreply, state()}.
handle_call(now, _From, #{version := V} = S) ->
    {reply, V, S};
handle_call({wait, Since, _Limit}, _From, #{version := V} = S) when V > Since ->
    {reply, V, S};
handle_call({wait, _Since, Limit}, From, #{waiters := Ws} = S) when is_integer(Limit), Limit >= 0 ->
    Ref = erlang:start_timer(Limit, self(), wait),
    {noreply, S#{waiters := [{From, Ref} | Ws]}};
handle_call(_, _From, S) ->
    {reply, {error, unknown}, S}.

-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(bump, #{version := V, waiters := Ws} = S) ->
    Next = V + 1,
    [reply(From, Ref, Next) || {From, Ref} <- Ws],
    {noreply, S#{version := Next, waiters := []}};
handle_cast(_, S) ->
    {noreply, S}.

-spec handle_info(term(), state()) -> {noreply, state()}.
handle_info({timeout, Ref, wait}, #{version := V, waiters := Ws} = S) ->
    {Due, Rest} = lists:partition(fun({_, R}) -> R =:= Ref end, Ws),
    [gen_server:reply(From, V) || {From, _} <- Due],
    {noreply, S#{waiters := Rest}};
handle_info(_, S) ->
    {noreply, S}.

reply(From, Ref, V) ->
    _ = erlang:cancel_timer(Ref),
    gen_server:reply(From, V).
