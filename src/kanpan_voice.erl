-module(kanpan_voice).
-moduledoc """
Speech to text on this machine (ADR 0011). The operator records on the deck;
the browser sends 16 kHz mono 16-bit PCM WAV, and whisper.cpp turns it into
text that goes back into the form, for the operator to read before sending.

The settings are in `voice.json` in kanpan's directory: `cli`, the full path
of `whisper-cli`, `model`, the full path of a ggml model, and optionally
`language` (`auto` or two letters). Without the file voice is off.

One recording at a time: a second one while whisper runs is refused. The
audio is written 0600 under kanpan's directory and deleted when whisper is
done, or when kanpan next starts. Neither the audio nor the text reaches the log.
""".
-behaviour(gen_server).

-export([start_link/0, text/1, on/0, wav/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-include_lib("kernel/include/file.hrl").
-include_lib("kernel/include/logger.hrl").

-define(RATE, 16000).
-define(MAX_SECONDS, 120).
-define(MAX_DATA, (?MAX_SECONDS * ?RATE * 2)).
-define(TIMEOUT, 50000).
-define(MAX_OUT, 65536).

-type settings() :: #{cli := binary(), model := binary(), language := binary()}.

-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "Whether voice is set up: `voice.json` is there and names files that exist.".
-spec on() -> boolean().
on() ->
    case settings() of
        {ok, _} -> true;
        _ -> false
    end.

-doc "The text spoken in `Wav`, or why there is none.".
-spec text(binary()) -> {ok, binary()} | {error, busy | binary()}.
text(Wav) ->
    case wav(Wav) of
        ok ->
            try gen_server:call(?MODULE, {text, Wav}, ?TIMEOUT + 5000) of
                {ok, T} when is_binary(T) -> {ok, T};
                {error, busy} -> {error, busy};
                {error, E} when is_binary(E) -> {error, E}
            catch
                exit:_ -> {error, ~"speech to text failed"}
            end;
        {error, _} = E ->
            E
    end.

-doc """
Whether `Bin` is a WAV file kanpan takes: PCM, one channel, 16 kHz, 16 bits,
at most two minutes.
""".
-spec wav(dynamic()) -> ok | {error, binary()}.
wav(<<"RIFF", _:32, "WAVE", Chunks/binary>>) ->
    chunks(Chunks, undefined);
wav(_) ->
    {error, ~"the recording must be a WAV file"}.

chunks(<<"fmt ", Size:32/little, Fmt:Size/binary, Rest/binary>>, undefined) ->
    chunks(pad(Size, Rest), fmt(Fmt));
chunks(<<"data", Size:32/little, Rest/binary>>, ok) when
    Size =< ?MAX_DATA, byte_size(Rest) >= Size
->
    ok;
chunks(<<"data", Size:32/little, _/binary>>, ok) when Size =< ?MAX_DATA ->
    {error, ~"the recording is cut short"};
chunks(<<"data", _:32/little, _/binary>>, ok) ->
    {error, ~"a recording is at most two minutes"};
chunks(<<"data", _/binary>>, _) ->
    {error, ~"the recording must be 16 kHz mono 16-bit PCM"};
chunks(<<_:4/binary, Size:32/little, Rest/binary>>, Fmt) when byte_size(Rest) >= Size ->
    <<_:Size/binary, After/binary>> = Rest,
    chunks(pad(Size, After), Fmt);
chunks(_, _) ->
    {error, ~"the WAV file has no audio"}.

fmt(<<1:16/little, 1:16/little, ?RATE:32/little, _:32, _:16, 16:16/little, _/binary>>) -> ok;
fmt(_) -> wrong.

pad(Size, <<_, Rest/binary>>) when Size rem 2 =:= 1 -> Rest;
pad(_, Rest) -> Rest.

%% Server

-spec init([]) -> {ok, #{busy := none | pid(), from := term()}}.
init([]) ->
    process_flag(trap_exit, true),
    Dir = dir(),
    case file:list_dir(Dir) of
        {ok, Names} -> [file:delete(filename:join(Dir, N)) || N <- Names];
        {error, _} -> []
    end,
    {ok, #{busy => none, from => none}}.

-spec handle_call(term(), gen_server:from(), map()) -> {reply, term(), map()} | {noreply, map()}.
handle_call({text, Wav}, From, #{busy := none} = S) when is_binary(Wav) ->
    case settings() of
        {ok, Settings} ->
            Pid = spawn_link(fun() ->
                process_flag(trap_exit, true),
                exit({done, run(Wav, Settings)})
            end),
            {noreply, S#{busy := Pid, from := From}};
        {error, _} = E ->
            {reply, E, S}
    end;
handle_call({text, _}, _From, S) ->
    {reply, {error, busy}, S};
handle_call(_, _From, S) ->
    {reply, {error, ~"unknown call"}, S}.

-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast(_, S) ->
    {noreply, S}.

-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info({'EXIT', Pid, Why}, #{busy := Pid, from := From} = S) ->
    Reply =
        case Why of
            {done, {ok, T}} when is_binary(T) -> {ok, T};
            {done, {error, E}} when is_binary(E) -> {error, E};
            _ -> {error, ~"speech to text failed"}
        end,
    gen_server:reply(From, Reply),
    {noreply, S#{busy := none, from := none}};
handle_info(_, S) ->
    {noreply, S}.

-spec terminate(term(), map()) -> ok.
terminate(_, #{busy := Pid}) when is_pid(Pid) ->
    exit(Pid, shutdown),
    receive
        {'EXIT', Pid, _} -> ok
    after 5000 -> ok
    end;
terminate(_, _) ->
    ok.

%% Running whisper

-spec run(binary(), settings()) -> {ok, binary()} | {error, binary()}.
run(Wav, #{cli := Cli, model := Model, language := Language}) ->
    Dir = dir(),
    ok = filelib:ensure_path(Dir),
    ok = file:change_mode(Dir, 8#700),
    File = filename:join(Dir, <<
        (integer_to_binary(erlang:unique_integer([positive])))/binary, ".wav"
    >>),
    try
        ok = file:write_file(File, Wav),
        ok = file:change_mode(File, 8#600),
        Port = open_port({spawn_executable, Cli}, [
            {args, [~"-m", Model, ~"-f", File, ~"-l", Language, ~"-nt", ~"-np", ~"-t", ~"8"]},
            {cd, Dir},
            binary,
            exit_status,
            use_stdio,
            hide
        ]),
        collect(Port, [], 0, erlang:monotonic_time(millisecond) + ?TIMEOUT)
    after
        _ = file:delete(File)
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
            kill(Port),
            {error, ~"speech to text wrote too much"};
        {Port, {exit_status, 0}} ->
            {ok, tidy(iolist_to_binary(Acc))};
        {Port, {exit_status, Code}} ->
            ?LOG_WARNING(#{msg => ~"whisper failed", status => Code}),
            {error, ~"speech to text failed"};
        {'EXIT', Pid, _} when is_pid(Pid) ->
            kill(Port),
            {error, ~"speech to text was stopped"}
    after Left ->
        kill(Port),
        {error, ~"speech to text took too long"}
    end.

kill(Port) ->
    case erlang:port_info(Port, os_pid) of
        {os_pid, Pid} when is_integer(Pid) ->
            _ = open_port({spawn_executable, "/bin/kill"}, [
                {args, ["-KILL", integer_to_list(Pid)]}, hide
            ]),
            ok;
        _ ->
            ok
    end,
    try
        port_close(Port)
    catch
        error:badarg -> ok
    end.

dir() ->
    filename:join(kanpan_config:dir(), ~"voice").

tidy(Out) ->
    Words = [T || L <- binary:split(Out, ~"\n", [global]), T <- [trim(L)], T =/= <<>>],
    join(Words).

join([]) -> <<>>;
join([W]) -> W;
join([W | Ws]) -> <<W/binary, " ", (join(Ws))/binary>>.

-spec trim(binary()) -> binary().
trim(B) ->
    case string:trim(B) of
        T when is_binary(T) -> T;
        _ -> <<>>
    end.

%% Settings

-spec settings() -> {ok, settings()} | {error, binary()}.
settings() ->
    case file:read_file(filename:join(kanpan_config:dir(), ~"voice.json")) of
        {ok, Bin} ->
            try json:decode(Bin) of
                #{~"cli" := Cli, ~"model" := Model} = J ->
                    checked(Cli, Model, maps:get(~"language", J, ~"auto"));
                _ ->
                    {error, ~"voice.json needs cli and model"}
            catch
                _:_ -> {error, ~"voice.json is not JSON"}
            end;
        {error, _} ->
            {error, ~"voice is not set up: there is no voice.json"}
    end.

checked(Cli, Model, Language) when is_binary(Cli), is_binary(Model), is_binary(Language) ->
    case {program(Cli), regular(Model), language(Language)} of
        {true, true, true} ->
            {ok, #{cli => Cli, model => Model, language => Language}};
        {false, _, _} ->
            {error, ~"voice.json: cli must be the full path of a program"};
        {_, false, _} ->
            {error, ~"voice.json: model must be the full path of a file"};
        {_, _, false} ->
            {error, ~"voice.json: language is auto or two letters"}
    end;
checked(_, _, _) ->
    {error, ~"voice.json: cli, model and language are text"}.

program(<<"/", _/binary>> = P) ->
    case file:read_file_info(P) of
        {ok, #file_info{type = regular, mode = Mode}} when is_integer(Mode) ->
            Mode band 8#111 =/= 0;
        _ ->
            false
    end;
program(_) ->
    false.

regular(<<"/", _/binary>> = P) ->
    case file:read_file_info(P) of
        {ok, #file_info{type = regular}} -> true;
        _ -> false
    end;
regular(_) ->
    false.

language(~"auto") -> true;
language(<<A, B>>) when A >= $a, A =< $z, B >= $a, B =< $z -> true;
language(_) -> false.
