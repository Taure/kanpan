-module(kanpan_json).
-moduledoc """
OTP `json` in the shape Nova's `json_lib` expects: `decode/1` returns
`{ok, Term}` or `{error, Reason}` instead of raising.
""".

-export([encode/1, decode/1]).

-spec encode(json:encode_value()) -> iodata().
encode(Term) ->
    json:encode(Term).

-spec decode(binary()) -> {ok, json:decode_value()} | {error, invalid_json}.
decode(Bin) when is_binary(Bin) ->
    try json:decode(Bin) of
        Term -> {ok, Term}
    catch
        error:_ -> {error, invalid_json}
    end.
