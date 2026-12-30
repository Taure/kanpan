-module(kanpan_config).
-moduledoc """
Where kanpan keeps its files and what it may touch: its directory (0700),
the two tokens in it, and the directories a spawned session may run in.

There are two tokens. The operator's opens the deck and can pick, spawn and
retire. An agent's can ask, read its own cards and propose a spawn or a
retirement, which the operator then decides. An agent never picks a card.

A phone holds a device token of its own, with the operator's rights. It
gets it by pairing: `kanpan pair NAME` leaves a one-use code that lasts ten
minutes and dies after five wrong tries, and the phone trades the code for
its token over the mesh. Only hashes are kept, one file per device under
`devices/`; `kanpan unlink NAME` deletes it.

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
    pair/1,
    paired/2,
    unlink/1,
    name/1,
    keep/2,
    roots/0,
    allowed/1,
    real/1,
    port/0,
    idle/0,
    children/0,
    orphan_grace/0,
    compact_at/0,
    cli_env/0
]).

-export_type([role/0]).

-type role() :: operator | agent.

-define(PAIR_SECONDS, 600).
-define(PAIR_TRIES, 5).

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
A new pairing code for the device `Name`, replacing any code not yet used:
eight letters and digits, kept only as a hash, with when it dies and how
many wrong tries are left.
""".
-spec pair(binary()) -> {ok, binary()} | {error, binary()}.
pair(Name) ->
    case name(Name) of
        false ->
            {error, ~"a device name is 1 to 32 of a-z, 0-9 and -"};
        true ->
            Code = code(),
            Pending = #{
                name => Name,
                hash => hex(Code),
                until => erlang:system_time(second) + ?PAIR_SECONDS,
                tries => ?PAIR_TRIES
            },
            _ = write(pairing(), json:encode(Pending)),
            {ok, Code}
    end.

-define(ALPHABET, ~"ABCDEFGHJKLMNPQRSTUVWXYZ23456789").

code() ->
    <<<<(binary:at(?ALPHABET, B rem 32))>> || <<B>> <= crypto:strong_rand_bytes(8)>>.

pairing() ->
    filename:join(dir(), ~"pairing.json").

-doc """
The device token for a pairing code given at `Now` (seconds): a new device
token for the name the code was made for, whose hash replaces that device's
old one. A wrong code costs a try; the fifth wrong try, a used code and an
old one leave no code at all. Call it from one process only.
""".
-spec paired(binary(), integer()) -> {ok, binary(), binary()} | error.
paired(Given, Now) when is_binary(Given) ->
    Code = string:uppercase(binary:replace(Given, [~"-", ~" "], ~"", [global])),
    case pending() of
        {ok, #{~"name" := Name, ~"hash" := Hash, ~"until" := Until, ~"tries" := Tries} = P} when
            is_binary(Name),
            is_binary(Hash),
            is_integer(Until),
            is_integer(Tries),
            Now < Until,
            Tries > 0
        ->
            case is_binary(Code) andalso crypto:hash_equals(Hash, hex(Code)) of
                true ->
                    ok = forget_pairing(),
                    Token = fresh(),
                    ok = filelib:ensure_path(filename:join(dir(), ~"devices")),
                    ok = file:change_mode(filename:join(dir(), ~"devices"), 8#700),
                    _ = write(
                        filename:join([dir(), ~"devices", <<Name/binary, ".sha256">>]), hex(Token)
                    ),
                    {ok, Name, Token};
                false when Tries > 1 ->
                    _ = write(pairing(), json:encode(P#{~"tries" := Tries - 1})),
                    error;
                false ->
                    ok = forget_pairing(),
                    error
            end;
        {ok, _} ->
            ok = forget_pairing(),
            error;
        none ->
            error
    end;
paired(_, _) ->
    error.

pending() ->
    case file:read_file(pairing()) of
        {ok, Bin} ->
            case kanpan_json:decode(Bin) of
                {ok, #{} = P} -> {ok, P};
                _ -> {ok, #{}}
            end;
        {error, _} ->
            none
    end.

forget_pairing() ->
    case file:delete(pairing()) of
        ok -> ok;
        {error, enoent} -> ok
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
