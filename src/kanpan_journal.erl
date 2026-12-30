-module(kanpan_journal).
-moduledoc """
The deck's journal: one JSON event a line, appended and synced before the
deck acts on it. It is the deck's state on disk and its local audit trail.

`open/1` reads the journal back trusting nothing: a regular file of at most
`?MAX_FILE` bytes, lines of at most `?MAX_LINE`, each a JSON object whose
`seq` is one more than the last and whose `at` and `type` are set. Reading
stops at the first line that is not; that line and everything after it is
cut off, and the whole file is first copied to `<path>.bad` unless the only
bad line was the last one, cut short by a crash. The directory is 0700 and
the file 0600.
""".

-export([open/1, append/2, close/1, read/1, rewrite/3, events/1]).

-export_type([journal/0]).

-opaque journal() :: #{fd := file:io_device(), seq := non_neg_integer()}.

-define(MAX_FILE, 268435456).
-define(MAX_LINE, 1048576).

-include_lib("kernel/include/file.hrl").
-include_lib("kernel/include/logger.hrl").

-spec open(file:filename_all()) ->
    {ok, journal(), [kanpan_state:event()]} | {error, term()}.
open(Path) ->
    case dir(filename:dirname(Path)) of
        ok -> load(Path);
        {error, _} = E -> E
    end.

load(Path) ->
    case contents(Path) of
        {ok, Bin} ->
            {Events, Good} = read(Bin),
            case keep(Path, Bin, Good) of
                ok -> start(Path, Events);
                {error, _} = E -> E
            end;
        {error, _} = E ->
            E
    end.

start(Path, Events) ->
    case file:open(Path, [append, raw, binary]) of
        {ok, Fd} ->
            case file:change_mode(Path, 8#600) of
                ok -> {ok, #{fd => Fd, seq => length(Events)}, Events};
                {error, _} = E -> E
            end;
        {error, _} = E ->
            E
    end.

-doc "Append one event, numbered and stamped, and sync it to disk.".
-spec append(map(), journal()) -> {ok, kanpan_state:event(), journal()} | {error, term()}.
append(Event, #{fd := Fd, seq := Seq} = J) ->
    Next = Seq + 1,
    Stamped = Event#{~"seq" => Next, ~"at" => erlang:system_time(millisecond)},
    Line = iolist_to_binary([json:encode(Stamped), $\n]),
    case file:write(Fd, Line) of
        ok ->
            case file:datasync(Fd) of
                ok -> {ok, decoded(Stamped), J#{seq := Next}};
                {error, _} = E -> E
            end;
        {error, _} = E ->
            E
    end.

-doc """
Replace the journal at `Path` with `Events`, numbered afresh. The old file
is first copied to `Archive`, which nothing reads again; the new one takes
its place in one rename, so a crash leaves one or the other whole.
""".
-spec rewrite(file:filename_all(), file:filename_all(), [kanpan_state:event()]) ->
    ok | {error, term()}.
rewrite(Path, Archive, Events) ->
    New = iolist_to_binary([Path, ~".new"]),
    case file:copy(Path, Archive) of
        {ok, _} ->
            maybe
                ok ?= file:change_mode(Archive, 8#600),
                ok ?= synced(New, lines(Events, 1)),
                file:rename(New, Path)
            end;
        {error, _} = E ->
            E
    end.

lines([], _) -> [];
lines([E | Rest], N) -> [json:encode(E#{~"seq" => N}), $\n | lines(Rest, N + 1)].

synced(File, Data) ->
    _ = file:delete(File),
    case file:open(File, [write, exclusive, raw, binary]) of
        {ok, Fd} ->
            Result =
                maybe
                    ok ?= file:change_mode(File, 8#600),
                    ok ?= file:write(Fd, Data),
                    file:datasync(Fd)
                end,
            _ = file:close(Fd),
            Result;
        {error, _} = E ->
            E
    end.

-spec close(journal()) -> ok.
close(#{fd := Fd}) ->
    _ = file:close(Fd),
    ok.

-doc "The events of the journal at `Path`, read with the same limits as `open/1`, without opening it for writing.".
-spec events(file:filename_all()) -> {ok, [kanpan_state:event()]} | {error, term()}.
events(Path) ->
    case contents(Path) of
        {ok, Bin} ->
            {Events, _} = read(Bin),
            {ok, Events};
        {error, _} = E ->
            E
    end.

-doc "The events in a journal's bytes, and how many leading bytes hold them.".
-spec read(binary()) -> {[kanpan_state:event()], non_neg_integer()}.
read(Bin) ->
    read(Bin, 1, 0, []).

read(<<>>, _, Pos, Acc) ->
    {lists:reverse(Acc), Pos};
read(Bin, Seq, Pos, Acc) ->
    case binary:match(Bin, ~"\n") of
        {Len, 1} when Len =< ?MAX_LINE ->
            <<Line:Len/binary, $\n, Rest/binary>> = Bin,
            case event(Line, Seq) of
                {ok, Event} -> read(Rest, Seq + 1, Pos + Len + 1, [Event | Acc]);
                error -> {lists:reverse(Acc), Pos}
            end;
        _ ->
            {lists:reverse(Acc), Pos}
    end.

event(Line, Seq) ->
    case kanpan_json:decode(Line) of
        {ok, #{~"seq" := Seq, ~"at" := At, ~"type" := Type} = E} when
            is_integer(At), is_binary(Type)
        ->
            {ok, E};
        _ ->
            error
    end.

decoded(Event) ->
    case kanpan_json:decode(iolist_to_binary(json:encode(Event))) of
        {ok, #{} = E} -> E
    end.

dir(Dir) ->
    case filelib:ensure_path(Dir) of
        ok -> file:change_mode(Dir, 8#700);
        Error -> Error
    end.

contents(Path) ->
    case file:read_link_info(Path) of
        {error, enoent} ->
            {ok, <<>>};
        {ok, #file_info{type = regular, size = Size}} when Size =< ?MAX_FILE ->
            file:read_file(Path);
        {ok, #file_info{type = regular}} ->
            {error, journal_too_large};
        {ok, _} ->
            {error, journal_not_a_file};
        Error ->
            Error
    end.

keep(_, Bin, Good) when Good =:= byte_size(Bin) ->
    ok;
keep(Path, Bin, Good) ->
    Rest = binary:part(Bin, Good, byte_size(Bin) - Good),
    case binary:match(Rest, ~"\n") of
        nomatch ->
            ?LOG_WARNING(#{msg => ~"journal ended in a partial line, cut", bytes => byte_size(Rest)});
        _ ->
            ?LOG_WARNING(#{msg => ~"journal has a bad line, kept a copy", at_byte => Good}),
            ok = file:write_file(bad(Path), Bin),
            ok = file:change_mode(bad(Path), 8#600)
    end,
    file:write_file(Path, binary:part(Bin, 0, Good)).

bad(Path) ->
    iolist_to_binary([Path, ~".bad"]).
