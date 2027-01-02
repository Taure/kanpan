-module(kanpan_git).
-moduledoc """
The clean-directory clause of the closure contract (ADR 0014): a session may
be closed only in a directory under an allowed root whose
`git status --porcelain` is empty, so no uncommitted work is lost.

Impure and fail closed: a directory outside the roots, not a repository, a
dirty worktree, or a git that is missing, fails or hangs all answer false,
and the reaper asks instead. The program runs by its full path, without a
shell, with its output bounded and a time limit, as `kanpan_shikisha` runs
the shikisha program.
""".

-export([clean/1]).

-define(TIMEOUT, 10000).
-define(MAX_OUT, 65536).

-doc "Whether `Dir` is under an allowed root and its worktree is clean.".
-spec clean(binary()) -> boolean().
clean(Dir) when is_binary(Dir) ->
    case kanpan_config:allowed(Dir) of
        {ok, Real} -> clean_repo(Real);
        error -> false
    end;
clean(_) ->
    false.

clean_repo(Real) ->
    case kanpan_config:git() of
        {ok, Git} -> status(Git, Real);
        {error, _} -> false
    end.

status(Git, Real) ->
    try
        Port = open_port({spawn_executable, Git}, [
            {args, [~"-C", Real, ~"status", ~"--porcelain"]},
            {cd, "/"},
            binary,
            exit_status,
            use_stdio,
            stderr_to_stdout,
            hide
        ]),
        case collect(Port, [], 0, erlang:monotonic_time(millisecond) + ?TIMEOUT) of
            {ok, ~""} -> true;
            _ -> false
        end
    catch
        error:_ -> false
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
            {error, too_much};
        {Port, {exit_status, 0}} ->
            {ok, iolist_to_binary(Acc)};
        {Port, {exit_status, _}} ->
            {error, failed}
    after Left ->
        stop(Port),
        {error, timeout}
    end.

stop(Port) ->
    try
        port_close(Port)
    catch
        error:badarg -> ok
    end.
