-module(kanpan_headers_watch).
-moduledoc """
Installs `kanpan_headers`'s `status` handler and puts it back when Nova's
handler registry restarts.

Nova restarts `nova_handlers` on its own without restarting kanpan, and the
registry's `init/1` reinstalls its defaults, so the wrapper is lost on that
restart. This process monitors the registry and installs the wrapper again
once it is back.
""".
-behaviour(gen_server).

-export([start_link/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

-define(RETRY, 50).

-type state() :: #{ref := reference()}.

-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-spec init([]) -> {ok, state()}.
init([]) ->
    ok = kanpan_headers:install(),
    {ok, monitor()}.

-spec handle_call(term(), gen_server:from(), state()) -> {reply, ok, state()}.
handle_call(_Request, _From, State) ->
    {reply, ok, State}.

-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(_Request, State) ->
    {noreply, State}.

-spec handle_info(term(), state()) -> {noreply, state()}.
handle_info({'DOWN', Ref, process, _Object, _Reason}, #{ref := Ref}) ->
    {noreply, reinstall()};
handle_info(_Info, State) ->
    {noreply, State}.

-spec terminate(term(), state()) -> ok.
terminate(_Reason, _State) ->
    ok.

-spec code_change(term(), state(), term()) -> {ok, state()}.
code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

monitor() ->
    #{ref => erlang:monitor(process, nova_handlers)}.

reinstall() ->
    try
        ok = kanpan_headers:install(),
        monitor()
    catch
        _:_ ->
            timer:sleep(?RETRY),
            reinstall()
    end.
