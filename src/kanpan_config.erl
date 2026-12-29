-module(kanpan_config).
-moduledoc """
Where kanpan keeps its files and what it may touch: its directory (0700),
the two tokens in it, and the directories a spawned session may run in.

There are two tokens. The operator's opens the deck and can pick, spawn and
retire. An agent's can ask, read its own cards and propose a spawn or a
retirement, which the operator then decides. An agent never picks a card.
""".

-export([dir/0, token/1, check/2, roots/0, allowed/1, port/0, idle/0, cli_env/0]).

-export_type([role/0]).

-type role() :: operator | agent.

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

-doc "The role's token, made on first use: 32 random bytes, base64url, in a 0600 file.".
-spec token(role()) -> binary().
token(Role) ->
    Path = filename:join(dir(), <<(atom_to_binary(Role))/binary, ".token">>),
    case file:read_file(Path) of
        {ok, <<Token:43/binary, _/binary>>} ->
            Token;
        _ ->
            ok = filelib:ensure_path(dir()),
            ok = file:change_mode(dir(), 8#700),
            Token = base64:encode(crypto:strong_rand_bytes(32), #{mode => urlsafe, padding => false}),
            ok = file:write_file(Path, Token),
            ok = file:change_mode(Path, 8#600),
            Token
    end.

-doc "The role a presented token has, compared in constant time.".
-spec check(binary(), [role()]) -> {ok, role()} | error.
check(Presented, Roles) when is_binary(Presented), byte_size(Presented) =:= 43 ->
    case [R || R <- Roles, crypto:hash_equals(token(R), Presented)] of
        [Role | _] -> {ok, Role};
        [] -> error
    end;
check(_, _) ->
    error.

-doc "The directories a spawned session may run in or under.".
-spec roots() -> [binary()].
roots() ->
    case application:get_env(kanpan, roots) of
        {ok, Roots} when is_list(Roots) -> [path(R) || R <- Roots];
        _ -> [iolist_to_binary(filename:join(home(), "ai"))]
    end.

-doc "Whether `Dir` is a directory at or under one of the roots, read lexically and then on disk.".
-spec allowed(binary()) -> boolean().
allowed(Dir) ->
    Norm = normal(Dir),
    Under = fun(Root) ->
        R = normal(Root),
        Norm =:= R orelse
            binary:longest_common_prefix([Norm, <<R/binary, "/">>]) =:= byte_size(R) + 1
    end,
    lists:any(Under, roots()) andalso filelib:is_dir(Norm).

normal(Path) ->
    Parts = filename:split(Path),
    iolist_to_binary(filename:join(resolve(Parts, []))).

resolve([], Acc) -> lists:reverse(Acc);
resolve([~"." | Rest], Acc) -> resolve(Rest, Acc);
resolve([~".." | Rest], [_Root]) -> resolve(Rest, [~"/"]);
resolve([~".." | Rest], [_ | Acc]) -> resolve(Rest, Acc);
resolve([P | Rest], Acc) -> resolve(Rest, [P | Acc]).

home() ->
    case os:getenv("HOME") of
        H when is_list(H), H =/= [] -> H;
        _ -> "/"
    end.

-spec port() -> inet:port_number().
port() ->
    case application:get_env(nova, cowboy_configuration) of
        {ok, #{port := P}} when is_integer(P), P > 0, P < 65536 -> P;
        _ -> 4070
    end.

-doc "Seconds a session without a charter may sit idle before the reaper asks about it.".
-spec idle() -> pos_integer().
idle() ->
    case application:get_env(kanpan, idle) of
        {ok, S} when is_integer(S), S >= 1 -> S;
        _ -> 14400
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
