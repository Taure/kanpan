-module(kanpan_shikisha).
-moduledoc """
The fleet's backend: the `shikisha` commands for scripts. kanpan never
reaches into the shikisha daemon any other way; its socket stays the only
way in, and every request kanpan makes is one of the commands a script may
run.

The program is run by its full path, without a shell, with its output
bounded and a time limit. Its path comes from the `shikisha` env of kanpan,
or is `~/.local/bin/shikisha`; `shikisha_socket` sets
`SHIKISHA_SOCKET` for it, so that kanpan can drive a daemon of its own.
""".

-export([sessions/0, flows/0, show/1, file/2]).
-export([new/1, send/2, title/2, close/1, allow/2, deny/3]).
-export([approve/1, reject/2, back/2, merge/1, hold/1, conduct/1]).
-export([program/0, parse_sessions/1, parse_flows/1, run/2]).

-export_type([session/0, flow/0]).

-type session() :: #{
    id := pos_integer(),
    state := binary(),
    mode := binary(),
    turns := non_neg_integer(),
    cost := float(),
    dir := binary(),
    request := binary() | undefined,
    asks := binary(),
    title := binary(),
    agent := binary(),
    model := binary(),
    flow := pos_integer() | undefined
}.

-type flow() :: #{
    id := pos_integer(),
    state := binary(),
    round := non_neg_integer(),
    reason := binary(),
    dir := binary(),
    author := binary(),
    reviewer := binary(),
    kind := binary(),
    branch := binary(),
    pr := binary(),
    turns := non_neg_integer(),
    cost := float(),
    order := binary(),
    session := pos_integer() | undefined,
    parent := pos_integer() | undefined,
    started := non_neg_integer() | undefined
}.

-define(MAX_OUT, 1048576).
-define(TIMEOUT, 15000).
%% A gate card reads up to four files while the fleet polls.
-define(FILE_TIMEOUT, 5000).

-spec sessions() -> {ok, [session()]} | {error, binary()}.
sessions() ->
    case run([~"ls"], ?TIMEOUT) of
        {ok, Out} -> {ok, parse_sessions(Out)};
        {error, _} = E -> E
    end.

-spec flows() -> {ok, [flow()]} | {error, binary()}.
flows() ->
    case run([~"flows"], ?TIMEOUT) of
        {ok, Out} -> {ok, parse_flows(Out)};
        {error, _} = E -> E
    end.

-doc "The permission request a session waits on, as `shikisha show` prints it.".
-spec show(pos_integer()) -> {ok, binary()} | {error, binary()}.
show(Id) ->
    run([~"show", integer_to_binary(Id)], ?TIMEOUT).

-doc "A file a flow has read or written, as `shikisha flow show` prints it.".
-spec file(pos_integer(), kanpan_gate:file()) -> {ok, binary()} | {error, binary()}.
file(Flow, File) ->
    run([~"flow", ~"show", integer_to_binary(Flow), kanpan_gate:name(File)], ?FILE_TIMEOUT).

-doc "Open a session without a prompt; the caller sends the first one once it knows the id.".
-spec new(#{agent := binary(), model := binary() | undefined, dir := binary()}) ->
    {ok, pos_integer()} | {error, binary()}.
new(#{agent := Agent, model := Model, dir := Dir}) ->
    Flags =
        case Model of
            undefined -> [~"--agent", Agent];
            _ -> [~"--agent", Agent, ~"--model", Model]
        end,
    case run([~"new" | Flags] ++ [Dir], ?TIMEOUT) of
        {ok, Out} -> number(Out);
        {error, _} = E -> E
    end.

-spec send(pos_integer(), binary()) -> ok | {error, binary()}.
send(Id, Text) ->
    done(run([~"send", integer_to_binary(Id), Text], ?TIMEOUT)).

-spec title(pos_integer(), binary()) -> ok | {error, binary()}.
title(Id, Text) ->
    done(run([~"title", integer_to_binary(Id), Text], ?TIMEOUT)).

-spec close(pos_integer()) -> ok | {error, binary()}.
close(Id) ->
    done(run([~"close", integer_to_binary(Id)], ?TIMEOUT)).

-spec allow(pos_integer(), binary()) -> ok | {error, binary()}.
allow(Id, Request) ->
    done(run([~"allow", integer_to_binary(Id), Request], ?TIMEOUT)).

-spec deny(pos_integer(), binary(), binary()) -> ok | {error, binary()}.
deny(Id, Request, ~"") ->
    done(run([~"deny", integer_to_binary(Id), Request], ?TIMEOUT));
deny(Id, Request, Reason) ->
    done(run([~"deny", integer_to_binary(Id), Request, Reason], ?TIMEOUT)).

-spec approve(pos_integer()) -> ok | {error, binary()}.
approve(Flow) ->
    done(run([~"flow", ~"approve", integer_to_binary(Flow)], ?TIMEOUT)).

-spec reject(pos_integer(), binary()) -> ok | {error, binary()}.
reject(Flow, ~"") ->
    done(run([~"flow", ~"reject", integer_to_binary(Flow)], ?TIMEOUT));
reject(Flow, Reason) ->
    done(run([~"flow", ~"reject", integer_to_binary(Flow), Reason], ?TIMEOUT)).

-doc "Squash-merges the pull request of a flow whose checks passed.".
-spec merge(pos_integer()) -> ok | {error, binary()}.
merge(Flow) ->
    done(run([~"flow", ~"merge", integer_to_binary(Flow)], ?TIMEOUT)).

-doc "Takes a flow out of every standing order: it waits for the operator.".
-spec hold(pos_integer()) -> ok | {error, binary()}.
hold(Flow) ->
    done(run([~"flow", ~"hold", integer_to_binary(Flow)], ?TIMEOUT)).

-doc """
Opens a conductor in `Dir`, a path the caller resolved and checked against
the roots, and gives the flow's id. It starts without a task: the goal
comes to its session as the first message of a thread.
""".
-spec conduct(binary()) -> {ok, pos_integer()} | {error, binary()}.
conduct(<<"/", _/binary>> = Dir) ->
    case run([~"conduct", Dir], ?TIMEOUT) of
        {ok, Out} -> number(Out);
        {error, _} = E -> E
    end.

-spec back(pos_integer(), binary()) -> ok | {error, binary()}.
back(Flow, Text) ->
    done(run([~"flow", ~"back", integer_to_binary(Flow), Text], ?TIMEOUT)).

-doc "The full path of the `shikisha` program, or why there is none.".
-spec program() -> {ok, file:filename()} | {error, binary()}.
program() ->
    case application:get_env(kanpan, shikisha) of
        {ok, Path} when is_list(Path) -> executable(Path);
        {ok, Path} when is_binary(Path) -> executable(binary_to_list(Path));
        _ -> executable(filename:join([os:getenv("HOME", "/"), ".local", "bin", "shikisha"]))
    end.

executable(Path) ->
    case filename:pathtype(Path) =:= absolute andalso filelib:is_regular(Path) of
        true -> {ok, Path};
        false -> {error, ~"shikisha must be the full path of a program"}
    end.

-doc "Run `shikisha` with `Args`; its output when it exits 0.".
-spec run([binary()], non_neg_integer()) -> {ok, binary()} | {error, binary()}.
run(Args, Timeout) ->
    case program() of
        {ok, Path} ->
            Port = open_port({spawn_executable, Path}, [
                {args, Args},
                {env, env()},
                {cd, "/"},
                binary,
                exit_status,
                use_stdio,
                stderr_to_stdout,
                hide
            ]),
            collect(Port, [], 0, erlang:monotonic_time(millisecond) + Timeout);
        {error, _} = E ->
            E
    end.

env() ->
    case application:get_env(kanpan, shikisha_socket) of
        {ok, Socket} when is_list(Socket), Socket =/= [] -> [{"SHIKISHA_SOCKET", Socket}];
        _ -> []
    end.

collect(Port, Acc, Size, Deadline) when is_integer(Deadline) ->
    Left =
        case Deadline - erlang:monotonic_time(millisecond) of
            L when L > 0 -> L;
            _ -> 0
        end,
    receive
        {Port, {data, Data}} when is_binary(Data), Size + byte_size(Data) =< ?MAX_OUT ->
            collect(Port, [Acc, Data], Size + byte_size(Data), Deadline);
        {Port, {data, _}} ->
            stop(Port),
            {error, ~"shikisha wrote too much"};
        {Port, {exit_status, 0}} ->
            {ok, iolist_to_binary(Acc)};
        {Port, {exit_status, _}} ->
            {error, message(iolist_to_binary(Acc))}
    after Left ->
        stop(Port),
        {error, ~"shikisha did not answer in time"}
    end.

stop(Port) ->
    try
        port_close(Port)
    catch
        error:badarg -> ok
    end.

message(Out) ->
    case kanpan_card:clip(string_trim(Out), 300) of
        ~"" -> ~"shikisha failed";
        M -> M
    end.

string_trim(B) ->
    case string:trim(B) of
        T when is_binary(T) -> T;
        _ -> B
    end.

done({ok, _}) -> ok;
done({error, _} = E) -> E.

number(Out) ->
    case string:to_integer(string_trim(Out)) of
        {N, <<>>} when is_integer(N), N > 0 -> {ok, N};
        _ -> {error, ~"shikisha printed no session id"}
    end.

-doc "Sessions from the lines of `shikisha ls`. A line that does not read is left out.".
-spec parse_sessions(binary()) -> [session()].
parse_sessions(Out) ->
    [S || Line <- lines(Out), {ok, S} <- [session(binary:split(Line, ~"\t", [global]))]].

session([Id, State, Mode, Turns, Cost, Dir, Request, Asks, Title, Agent, Model, Flow | _]) ->
    case {int(Id), int(Turns), money(Cost)} of
        {{ok, N}, {ok, T}, {ok, C}} when N > 0 ->
            {ok, #{
                id => N,
                state => State,
                mode => dash(Mode),
                turns => T,
                cost => C,
                dir => Dir,
                request => request(Request),
                asks => dash(Asks),
                title => Title,
                agent => Agent,
                model => dash(Model),
                flow => owner(Flow)
            }};
        _ ->
            error
    end;
session(_) ->
    error.

-doc "Flows from the lines of `shikisha flows`.".
-spec parse_flows(binary()) -> [flow()].
parse_flows(Out) ->
    [F || Line <- lines(Out), {ok, F} <- [flow(binary:split(Line, ~"\t", [global]))]].

flow([
    Id, State, Round, Reason, Dir, Author, Reviewer, FlowDir, Kind, Branch, Pr, Turns, Cost | Rest
]) ->
    case {int(Id), int(Round), int(Turns), money(Cost)} of
        {{ok, N}, {ok, R}, {ok, T}, {ok, C}} when N > 0 ->
            {ok, #{
                id => N,
                state => State,
                round => R,
                reason => dash(Reason),
                dir => Dir,
                author => Author,
                reviewer => dash(Reviewer),
                kind => Kind,
                branch => dash(Branch),
                pr => dash(Pr),
                turns => T,
                cost => C,
                order => order(Rest),
                session => role_session(Author),
                parent => parent(Rest),
                started => started(FlowDir)
            }};
        _ ->
            error
    end;
flow(_) ->
    error.

%% When the flow started, in Unix milliseconds, read from the name shikisha
%% gives its directory: `YYYYMMDD-HHMMSS-ID`, in local time.
-spec started(binary()) -> non_neg_integer() | undefined.
started(FlowDir) ->
    case filename:basename(FlowDir) of
        <<Y:4/binary, Mo:2/binary, D:2/binary, "-", H:2/binary, Mi:2/binary, S:2/binary, "-",
            _/binary>> ->
            try
                [Y1, Mo1, D1, H1, Mi1, S1] = [binary_to_integer(B) || B <- [Y, Mo, D, H, Mi, S]],
                Local = {{Y1, Mo1, D1}, {H1, Mi1, S1}},
                true = calendar:valid_date(element(1, Local)),
                [Utc | _] = calendar:local_time_to_universal_time_dst(Local),
                (calendar:datetime_to_gregorian_seconds(Utc) - 62167219200) * 1000
            catch
                _:_ -> undefined
            end;
        _ ->
            undefined
    end.

%% What a standing order does with the flow, the last field of a newer
%% shikisha: `held`, `by:NAME` or `merge:NAME@UNIX`; empty for none.
order([_Seconds, _Size, _Author, _Reviewer, _Tokens, Order | _]) -> dash(Order);
order(_) -> <<>>.

%% The conductor whose proposal started the flow, the field after the order.
parent([_Seconds, _Size, _Author, _Reviewer, _Tokens, _Order, Parent | _]) ->
    case int(Parent) of
        {ok, N} when N > 0 -> N;
        _ -> undefined
    end;
parent(_) ->
    undefined.

%% The session of a role, written `agent:session`.
role_session(Role) ->
    case binary:split(Role, ~":") of
        [_, Id] ->
            case int(Id) of
                {ok, N} when N > 0 -> N;
                _ -> undefined
            end;
        _ ->
            undefined
    end.

lines(Out) ->
    [L || L <- binary:split(Out, ~"\n", [global]), L =/= <<>>].

int(B) ->
    case string:to_integer(B) of
        {N, <<>>} when is_integer(N), N >= 0 -> {ok, N};
        _ -> error
    end.

money(B) ->
    try binary_to_float(B) of
        F when F >= 0 -> {ok, F};
        _ -> error
    catch
        error:badarg -> error
    end.

dash(~"-") -> <<>>;
dash(B) -> B.

request(~"-") -> undefined;
request(<<>>) -> undefined;
request(R) -> R.

owner(B) ->
    case int(B) of
        {ok, N} when N > 0 -> N;
        _ -> undefined
    end.
