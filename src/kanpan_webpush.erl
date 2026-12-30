-module(kanpan_webpush).
-moduledoc """
Web Push as RFC 8291 and RFC 8292 have it: a payload encrypted for one
browser's subscription (`aes128gcm`, RFC 8188), which the push service
relays without being able to read, and the VAPID header that says which
server sent it. Pure: keys, salt and time come in as arguments.
""".

-export([encrypt/5, vapid/4, keys/0, origin/1, b64/1, unb64/1]).

-define(RS, 4096).
-define(DAY_HALF, 43200).

-doc """
`Plain` encrypted for the browser whose subscription has the public key
`UaPublic` and the secret `Auth`, by the one-off key pair `As` and `Salt`:
the 86-byte header and one record.
""".
-spec encrypt(binary(), binary(), binary(), {binary(), binary()}, binary()) -> binary().
encrypt(Plain, UaPublic, Auth, {AsPublic, AsPrivate}, <<_:16/binary>> = Salt) ->
    Ecdh = crypto:compute_key(ecdh, UaPublic, AsPrivate, prime256v1),
    PrkKey = crypto:mac(hmac, sha256, Auth, Ecdh),
    KeyInfo = <<"WebPush: info", 0, UaPublic/binary, AsPublic/binary>>,
    Ikm = crypto:mac(hmac, sha256, PrkKey, <<KeyInfo/binary, 1>>),
    Prk = crypto:mac(hmac, sha256, Salt, Ikm),
    <<Cek:16/binary, _/binary>> = crypto:mac(
        hmac, sha256, Prk, <<"Content-Encoding: aes128gcm", 0, 1>>
    ),
    <<Nonce:12/binary, _/binary>> = crypto:mac(
        hmac, sha256, Prk, <<"Content-Encoding: nonce", 0, 1>>
    ),
    {Cipher, Tag} = crypto:crypto_one_time_aead(
        aes_128_gcm, Cek, Nonce, <<Plain/binary, 2>>, <<>>, true
    ),
    <<Salt/binary, ?RS:32, (byte_size(AsPublic)):8, AsPublic/binary, Cipher/binary, Tag/binary>>.

-doc """
The `Authorization` header for a push to `Endpoint`: a JWT signed with the
server's key, for the push service's origin, valid twelve hours from `Now`
(seconds), naming `Subject` as whom to contact.
""".
-spec vapid(binary(), {binary(), binary()}, binary(), integer()) -> binary().
vapid(Endpoint, {Public, Private}, Subject, Now) ->
    Header = b64(json:encode(#{typ => ~"JWT", alg => ~"ES256"})),
    Claims = b64(json:encode(#{aud => origin(Endpoint), exp => Now + ?DAY_HALF, sub => Subject})),
    Input = <<Header/binary, ".", Claims/binary>>,
    Der = crypto:sign(ecdsa, sha256, Input, [Private, prime256v1]),
    Sig = raw(public_key:der_decode('ECDSA-Sig-Value', Der)),
    <<"vapid t=", Input/binary, ".", (b64(Sig))/binary, ", k=", (b64(Public))/binary>>.

raw({'ECDSA-Sig-Value', R, S}) when is_integer(R), is_integer(S) -> <<R:256, S:256>>.

-doc "A new P-256 key pair, public key first, as the raw bytes Web Push uses.".
-spec keys() -> {binary(), binary()}.
keys() ->
    {Public, Private} = crypto:generate_key(ecdh, prime256v1),
    {bin(Public), bin(Private)}.

bin(B) when is_binary(B) -> B.

-doc """
The origin of an `https` URL as a VAPID audience is written: scheme and
host in lower case, and a port only when it is not 443.
""".
-spec origin(binary()) -> binary().
origin(Url) ->
    case uri_string:parse(Url) of
        #{host := Host} = U when is_binary(Host) ->
            Lower = lower(Host),
            case maps:get(port, U, 443) of
                443 ->
                    <<"https://", Lower/binary>>;
                P when is_integer(P) ->
                    <<"https://", Lower/binary, ":", (integer_to_binary(P))/binary>>
            end
    end.

lower(B) ->
    case string:lowercase(B) of
        L when is_binary(L) -> L
    end.

-spec b64(iodata()) -> binary().
b64(Data) ->
    base64:encode(iolist_to_binary(Data), #{mode => urlsafe, padding => false}).

-spec unb64(binary()) -> {ok, binary()} | error.
unb64(Text) ->
    try base64:decode(Text, #{mode => urlsafe, padding => false}) of
        Bin -> {ok, Bin}
    catch
        error:_ -> error
    end.
