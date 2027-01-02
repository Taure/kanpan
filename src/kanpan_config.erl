-module(kanpan_config).
-moduledoc """
Where kanpan keeps its files and what it may touch: its directory (0700),
the two tokens in it, and the directories a spawned session may run in.

There are two tokens. The operator's opens the deck and can pick, spawn and
retire. An agent's can ask, read its own cards and propose a spawn or a
retirement, which the operator then decides. An agent never picks a card.

A phone holds a device token of its own, with the operator's rights, which
it gets by pairing (`kanpan_remote`). Only hashes are kept, one file per
device under `devices/`; unlinking deletes it.

Agents run as the operator's user, so nothing on disk is out of their
reach: the operator token is kept only as a hash, and a sandbox that keeps
agents out of this directory and the shikisha socket is what makes the
split hold (docs/adr/0002).
""".

-export([
    dir/0,
    token/1,
    mint/0,
    check/2,
    device/1,
    devices/0,
    enrol/1,
    unlink/1,
    name/1,
    agent/1,
    agents/0,
    add_agent/2,
    remove_agent/1,
    agent_name/1,
    keep/2,
    roots/0,
    allowed/1,
    real/1,
    port/0,
    idle/0,
    children/0,
    orphan_grace/0,
    auto_retire/0,
    git/0,
    compact_at/0,
    cli_env/0
]).

-export_type([role/0, reach/0]).

-include_lib("kernel/include/file.hrl").

-type role() :: operator | agent.
-type reach() :: local | mesh.

-spec dir() -> binary().
dir() ->
    case application:get_env(kanpan, dir) of
        {ok, Dir} when Dir =/= [], Dir =/= <<>> -> path(Dir);
        _ -> path(filename:basedir(user_data, "kanpan"))
    end.

path(P) ->
    case unicode:characters_to_binary(P) of
        B when is_binary(B) -> B
    end.

-doc """
The agent token, made on first use: 32 random bytes, base64url, in a 0600
file that the `kanpan` command of an agent reads.
""".
-spec token(agent) -> binary().
token(agent) ->
    Path = filename:join(dir(), ~"agent.token"),
    case file:read_file(Path) of
        {ok, <<Token:43/binary, _/binary>>} -> Token;
        _ -> write(Path, fresh())
    end.

-doc """
A new operator token, replacing the old one. Only its SHA-256 is kept on
disk, so reading kanpan's directory does not give it; it reaches the
operator once, in the link `kanpan link` prints. A new link logs out the
browser that held the old one, so a link nobody asked for shows.
""".
-spec mint() -> binary().
mint() ->
    Token = fresh(),
    _ = write(
        filename:join(dir(), ~"operator.sha256"), binary:encode_hex(crypto:hash(sha256, Token))
    ),
    Token.

fresh() ->
    base64:encode(crypto:strong_rand_bytes(32), #{mode => urlsafe, padding => false}).

write(Path, Content) ->
    ok = filelib:ensure_path(dir()),
    ok = file:change_mode(dir(), 8#700),
    Tmp = <<Path/binary, ".tmp">>,
    ok = file:write_file(Tmp, Content),
    ok = file:change_mode(Tmp, 8#600),
    ok = file:rename(Tmp, Path),
    Content.

-doc "Write `Content` to `Path` in kanpan's directory, 0600, by a rename.".
-spec keep(binary(), iodata()) -> ok.
keep(Path, Content) ->
    _ = write(Path, Content),
    ok.

operator_hash() ->
    case file:read_file(filename:join(dir(), ~"operator.sha256")) of
        {ok, <<Hex:64/binary, _/binary>>} -> Hex;
        _ -> undefined
    end.

-doc "The role a presented token has, compared in constant time.".
-spec check(binary(), [role()]) -> {ok, role()} | error.
check(Presented, Roles) when is_binary(Presented), byte_size(Presented) =:= 43 ->
    case [R || R <- Roles, matches(R, Presented)] of
        [Role | _] -> {ok, Role};
        [] -> error
    end;
check(_, _) ->
    error.

matches(agent, Presented) ->
    crypto:hash_equals(token(agent), Presented);
matches(operator, Presented) ->
    Hash = hex(Presented),
    Same = fun(Hex) -> crypto:hash_equals(Hex, Hash) end,
    case operator_hash() of
        undefined -> false;
        Hex -> Same(Hex)
    end orelse lists:any(Same, [H || {_, H} <- device_hashes()]).

hex(Token) ->
    binary:encode_hex(crypto:hash(sha256, Token)).

-doc "The device a token belongs to, or `none` for any other token.".
-spec device(binary()) -> {ok, binary()} | none.
device(Presented) when is_binary(Presented), byte_size(Presented) =:= 43 ->
    Hash = hex(Presented),
    case [N || {N, H} <- device_hashes(), crypto:hash_equals(H, Hash)] of
        [Name | _] -> {ok, Name};
        [] -> none
    end;
device(_) ->
    none.

-doc "The paired devices, by name.".
-spec devices() -> [binary()].
devices() ->
    [N || {N, _} <- device_hashes()].

device_hashes() ->
    Dir = filename:join(dir(), ~"devices"),
    case file:list_dir(Dir) of
        {ok, Files} ->
            [
                {Name, Hex}
             || F <- Files,
                {ok, Name} <- [stem(path(F))],
                {ok, <<Hex:64/binary, _/binary>>} <- [file:read_file(filename:join(Dir, F))]
            ];
        {error, _} ->
            []
    end.

stem(File) ->
    case string:split(File, ~".sha256", trailing) of
        [Name, <<>>] when is_binary(Name) ->
            case name(Name) of
                true -> {ok, Name};
                false -> error
            end;
        _ ->
            error
    end.

-doc "Whether `Name` may name a device: 1 to 32 of `a-z`, `0-9` and `-`, not starting with `-`.".
-spec name(binary()) -> boolean().
name(<<C, _/binary>> = Name) when byte_size(Name) =< 32, C =/= $- ->
    lists:all(
        fun(X) -> (X >= $a andalso X =< $z) orelse (X >= $0 andalso X =< $9) orelse X =:= $- end,
        binary_to_list(Name)
    );
name(_) ->
    false.

-doc """
A new token for the device `Name`, whose hash replaces that device's old
one. `kanpan_remote` calls it once a pairing code checks out.
""".
-spec enrol(binary()) -> {ok, binary()} | {error, binary()}.
enrol(Name) ->
    case name(Name) of
        true ->
            Token = fresh(),
            Dir = filename:join(dir(), ~"devices"),
            ok = filelib:ensure_path(Dir),
            ok = file:change_mode(Dir, 8#700),
            _ = write(filename:join(Dir, <<Name/binary, ".sha256">>), hex(Token)),
            {ok, Token};
        false ->
            {error, ~"a device name is 1 to 32 of a-z, 0-9 and -"}
    end.

-doc "Forget the device `Name`: its token stops working.".
-spec unlink(binary()) -> ok | {error, binary()}.
unlink(Name) ->
    case
        name(Name) andalso
            file:delete(filename:join([dir(), ~"devices", <<Name/binary, ".sha256">>]))
    of
        ok -> ok;
        _ -> {error, ~"no such device"}
    end.

-doc """
The named agent a token belongs to (ADR 0009), and whether it may also
come over the mesh (ADR 0010), or `none` for any other token.
""".
-spec agent(binary()) -> {ok, binary(), reach()} | none.
agent(Presented) when is_binary(Presented), byte_size(Presented) =:= 43 ->
    Hash = hex(Presented),
    case [{N, R} || {N, H, R} <- agent_hashes(), crypto:hash_equals(H, Hash)] of
        [{Name, Reach} | _] -> {ok, Name, Reach};
        [] -> none
    end;
agent(_) ->
    none.

-doc "The named agents and where each may come from.".
-spec agents() -> [{binary(), reach()}].
agents() ->
    [{N, R} || {N, _, R} <- agent_hashes()].

agent_hashes() ->
    Dir = filename:join(dir(), ~"agents"),
    case file:list_dir(Dir) of
        {ok, Files} ->
            [
                {Name, Hex, Reach}
             || F <- Files,
                {ok, Name} <- [agent_stem(path(F))],
                {ok, Hex, Reach} <- [hash_file(filename:join(Dir, F))]
            ];
        {error, _} ->
            []
    end.

%% Only a regular file, and only its first 70 bytes: a planted link, FIFO or
%% huge file cannot stall a request. The hash, then ` mesh` for an agent that
%% may also come over the mesh.
hash_file(Path) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = regular}} ->
            case file:open(Path, [read, raw, binary]) of
                {ok, Fd} ->
                    Read = file:read(Fd, 70),
                    ok = file:close(Fd),
                    case Read of
                        {ok, <<Hex:64/binary>>} -> {ok, Hex, local};
                        {ok, <<Hex:64/binary, " mesh">>} -> {ok, Hex, mesh};
                        _ -> error
                    end;
                {error, _} ->
                    error
            end;
        _ ->
            error
    end.

agent_stem(File) ->
    case string:split(File, ~".sha256", trailing) of
        [Name, <<>>] when is_binary(Name) ->
            case agent_name(Name) of
                true -> {ok, Name};
                false -> error
            end;
        _ ->
            error
    end.

-doc """
Whether `Name` may name an agent: 1 to 48 of `a-z`, `0-9`, `.`, `_` and
`-`, starting with a letter, so that it never reads as a session id or a
flag, and not `operator`.
""".
-spec agent_name(binary()) -> boolean().
agent_name(~"operator") ->
    false;
agent_name(<<C, _/binary>> = Name) when byte_size(Name) =< 48, C >= $a, C =< $z ->
    lists:all(
        fun(X) ->
            (X >= $a andalso X =< $z) orelse (X >= $0 andalso X =< $9) orelse X =:= $. orelse
                X =:= $_ orelse X =:= $-
        end,
        binary_to_list(Name)
    );
agent_name(_) ->
    false.

-doc """
A new token for the agent `Name`, whose hash replaces that agent's old one.
Only the hash is kept; the token reaches the operator once, from
`kanpan agent add`. With `mesh` the token also works on the remote
listener (ADR 0010).
""".
-spec add_agent(binary(), reach()) -> {ok, binary()} | {error, binary()}.
add_agent(Name, Reach) ->
    case agent_name(Name) of
        true ->
            Token = fresh(),
            Dir = filename:join(dir(), ~"agents"),
            ok = filelib:ensure_path(Dir),
            ok = file:change_mode(dir(), 8#700),
            ok = file:change_mode(Dir, 8#700),
            Mark =
                case Reach of
                    local -> ~"";
                    mesh -> ~" mesh"
                end,
            _ = write(filename:join(Dir, <<Name/binary, ".sha256">>), [hex(Token), Mark]),
            {ok, Token};
        false ->
            {error, ~"an agent name is 1 to 48 of a-z, 0-9, . _ and -, starting with a letter"}
    end.

-doc "Forget the agent `Name`: its token stops working.".
-spec remove_agent(binary()) -> ok | {error, binary()}.
remove_agent(Name) ->
    case
        agent_name(Name) andalso
            file:delete(filename:join([dir(), ~"agents", <<Name/binary, ".sha256">>]))
    of
        ok -> ok;
        _ -> {error, ~"no such agent"}
    end.

-doc "The directories a spawned session may run in or under.".
-spec roots() -> [binary()].
roots() ->
    case application:get_env(kanpan, roots) of
        {ok, Roots} when is_list(Roots) -> [path(R) || R <- Roots];
        _ -> [iolist_to_binary(filename:join(home(), "ai"))]
    end.

-doc """
The real path of `Dir` when it is a directory at or under one of the roots.
Every symbolic link on the way is followed before `..` is applied, as the
kernel does, so a link cannot lead out of a root; the path returned is the
one to open the session in.
""".
-spec allowed(binary()) -> {ok, binary()} | error.
allowed(Dir) ->
    case real(Dir) of
        {ok, Real} ->
            Under = fun(Root) ->
                case real(Root) of
                    {ok, R} ->
                        Real =:= R orelse
                            binary:longest_common_prefix([Real, <<R/binary, "/">>]) =:=
                                byte_size(R) + 1;
                    error ->
                        false
                end
            end,
            case lists:any(Under, roots()) andalso filelib:is_dir(Real) of
                true -> {ok, Real};
                false -> error
            end;
        error ->
            error
    end.

-doc "The path with every link followed and every `.` and `..` applied, or `error` after 40 links.".
-spec real(binary()) -> {ok, binary()} | error.
real(<<$/, _/binary>> = Path) ->
    walk(parts(Path), [], 0);
real(_) ->
    error.

parts(Path) ->
    [P || P <- filename:split(Path), is_binary(P)].

-spec joined([binary()]) -> binary().
joined([]) -> <<>>;
joined([P | Rest]) -> <<(joined(Rest))/binary, "/", P/binary>>.

-spec walk([binary()], [binary()], non_neg_integer()) -> {ok, binary()} | error.
walk(_, _, 40) ->
    error;
walk([], [], _) ->
    {ok, ~"/"};
walk([], Acc, _) ->
    {ok, joined(Acc)};
walk([~"/" | Rest], _, N) ->
    walk(Rest, [], N);
walk([~"." | Rest], Acc, N) ->
    walk(Rest, Acc, N);
walk([~".." | Rest], [], N) ->
    walk(Rest, [], N);
walk([~".." | Rest], [_ | Acc], N) ->
    walk(Rest, Acc, N);
walk([Part | Rest], Acc, N) ->
    Here = joined([Part | Acc]),
    case file:read_link_all(Here) of
        {ok, Target} ->
            T = iolist_to_binary(Target),
            case T of
                <<$/, _/binary>> -> walk(parts(T) ++ Rest, [], N + 1);
                _ -> walk(parts(T) ++ Rest, Acc, N + 1)
            end;
        {error, _} ->
            walk(Rest, [Part | Acc], N)
    end.

home() ->
    case os:getenv("HOME") of
        H when is_list(H), H =/= [] -> H;
        _ -> "/"
    end.

-doc "The port agents reach the deck on. It must be the port of Nova's listener.".
-spec port() -> inet:port_number().
port() ->
    case application:get_env(kanpan, port) of
        {ok, P} when is_integer(P), P > 0, P < 65536 -> P;
        _ -> 4070
    end.

-doc "Seconds a session without a charter may sit idle before the reaper asks about it.".
-spec idle() -> pos_integer().
idle() ->
    case application:get_env(kanpan, idle) of
        {ok, S} when is_integer(S), S >= 1 -> S;
        _ -> 14400
    end.

-doc "How many live sessions one agent may have opened before it may propose no more.".
-spec children() -> non_neg_integer().
children() ->
    case application:get_env(kanpan, children) of
        {ok, N} when is_integer(N), N >= 0 -> N;
        _ -> 3
    end.

-doc "The journal size in bytes above which the deck compacts it when it starts.".
-spec compact_at() -> non_neg_integer().
compact_at() ->
    case application:get_env(kanpan, compact_at) of
        {ok, B} when is_integer(B), B >= 0 -> B;
        _ -> 16777216
    end.

-doc "Seconds a session whose parent is gone may sit idle before the reaper asks about it.".
-spec orphan_grace() -> non_neg_integer().
orphan_grace() ->
    case application:get_env(kanpan, orphan_grace) of
        {ok, S} when is_integer(S), S >= 0 -> S;
        _ -> 900
    end.

-doc "Whether the reaper may close a session that proves the closure contract (ADR 0014).".
-spec auto_retire() -> boolean().
auto_retire() ->
    case application:get_env(kanpan, auto_retire) of
        {ok, B} when is_boolean(B) -> B;
        _ -> false
    end.

-doc "The git program, by full path, or why there is none, for the clean-directory check.".
-spec git() -> {ok, file:filename()} | {error, binary()}.
git() ->
    case application:get_env(kanpan, git) of
        {ok, Path} when is_list(Path) -> executable(Path);
        {ok, Path} when is_binary(Path) -> executable(binary_to_list(Path));
        _ -> executable("/usr/bin/git")
    end.

executable(Path) ->
    case filename:pathtype(Path) =:= absolute andalso filelib:is_regular(Path) of
        true -> {ok, Path};
        false -> {error, ~"git must be the full path of a program"}
    end.

-doc """
What a `kanpan` command needs in front of it to reach this deck: nothing for
the default port and directory, `KANPAN_URL=… KANPAN_DIR=… ` otherwise.
""".
-spec cli_env() -> binary().
cli_env() ->
    Url =
        case port() of
            4070 -> [];
            P -> [~"KANPAN_URL=http://127.0.0.1:", integer_to_binary(P), ~" "]
        end,
    Dir =
        case dir() =:= path(filename:basedir(user_data, "kanpan")) of
            true -> [];
            false -> [~"KANPAN_DIR=", dir(), ~" "]
        end,
    iolist_to_binary([Url, Dir]).
