-module(kanpan_voice_tests).
-include_lib("eunit/include/eunit.hrl").

wav_test_() ->
    [
        ?_assertEqual(ok, kanpan_voice:wav(wav(1, 16000, 16, 32000))),
        ?_assertEqual(ok, kanpan_voice:wav(list_chunk(wav(1, 16000, 16, 320)))),
        ?_assertMatch({error, _}, kanpan_voice:wav(wav(2, 16000, 16, 320))),
        ?_assertMatch({error, _}, kanpan_voice:wav(wav(1, 44100, 16, 320))),
        ?_assertMatch({error, _}, kanpan_voice:wav(wav(1, 16000, 8, 320))),
        ?_assertMatch({error, _}, kanpan_voice:wav(wav(1, 16000, 16, 120 * 32000 + 2))),
        ?_assertEqual(ok, kanpan_voice:wav(wav(1, 16000, 16, 120 * 32000))),
        ?_assertMatch({error, _}, kanpan_voice:wav(~"RIFF")),
        ?_assertMatch({error, _}, kanpan_voice:wav(~"not audio at all")),
        ?_assertMatch({error, _}, kanpan_voice:wav(<<"RIFF", 0:32, "WAVE">>)),
        ?_assertMatch(
            {error, _}, kanpan_voice:wav(<<"RIFF", 0:32, "WAVEdata", 4:32/little, 0:32>>)
        ),
        ?_assertMatch(
            {error, _}, kanpan_voice:wav(<<"RIFF", 0:32, "WAVEjunk", 99:32/little, 0:32>>)
        ),
        ?_assertMatch({error, _}, kanpan_voice:wav(42)),
        ?_assertMatch({error, _}, kanpan_voice:wav(short(wav(1, 16000, 16, 320)))),
        ?_assertMatch({error, _}, kanpan_voice:wav(twice(wav(1, 16000, 16, 320))))
    ].

wav(Channels, Rate, Bits, Data) ->
    <<"RIFF", (36 + Data):32/little, "WAVE", (fmt(Channels, Rate, Bits))/binary, "data",
        Data:32/little, 0:(Data * 8)>>.

fmt(Channels, Rate, Bits) ->
    <<"fmt ", 16:32/little, 1:16/little, Channels:16/little, Rate:32/little, (Rate * 2):32/little,
        2:16/little, Bits:16/little>>.

short(Wav) ->
    binary:part(Wav, 0, byte_size(Wav) - 2).

%% A second fmt chunk after a wrong first one does not make the file right.
twice(<<Head:12/binary, Rest/binary>>) ->
    <<Head/binary, (fmt(8, 48000, 16))/binary, Rest/binary>>.

list_chunk(<<Head:12/binary, Rest/binary>>) ->
    <<Head/binary, "LIST", 3:32/little, "abc", 0, Rest/binary>>.
