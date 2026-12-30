-module(kanpan_webpush_tests).

-include_lib("eunit/include/eunit.hrl").

b(Text) ->
    {ok, Bin} = kanpan_webpush:unb64(Text),
    Bin.

%% The example of RFC 8291, Appendix A, byte for byte.
rfc8291_test() ->
    Plain = b(~"V2hlbiBJIGdyb3cgdXAsIEkgd2FudCB0byBiZSBhIHdhdGVybWVsb24"),
    AsPublic = b(
        ~"BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8"
    ),
    AsPrivate = b(~"yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw"),
    UaPublic = b(
        ~"BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4"
    ),
    Salt = b(~"DGv6ra1nlYgDCS1FRnbzlw"),
    Auth = b(~"BTBZMqHH6r4Tts7J_aSIgg"),
    Header = b(
        ~"DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8"
    ),
    Cipher = b(~"8pfeW0KbunFT06SuDKoJH9Ql87S1QUrdirN6GcG7sFz1y1sqLgVi1VhjVkHsUoEsbI_0LpXMuGvnzQ"),
    ?assertEqual(
        <<Header/binary, Cipher/binary>>,
        kanpan_webpush:encrypt(Plain, UaPublic, Auth, {AsPublic, AsPrivate}, Salt)
    ).

%% What one server encrypts, the browser it was for opens.
round_trip_test() ->
    {UaPublic, UaPrivate} = kanpan_webpush:keys(),
    Auth = crypto:strong_rand_bytes(16),
    {AsPublic, _} = As = kanpan_webpush:keys(),
    Salt = crypto:strong_rand_bytes(16),
    <<Salt:16/binary, 4096:32, 65, AsPublic:65/binary, Sealed/binary>> =
        kanpan_webpush:encrypt(~"a card", UaPublic, Auth, As, Salt),
    Ecdh = crypto:compute_key(ecdh, AsPublic, UaPrivate, prime256v1),
    PrkKey = crypto:mac(hmac, sha256, Auth, Ecdh),
    Ikm = crypto:mac(
        hmac, sha256, PrkKey, <<"WebPush: info", 0, UaPublic/binary, AsPublic/binary, 1>>
    ),
    Prk = crypto:mac(hmac, sha256, Salt, Ikm),
    <<Cek:16/binary, _/binary>> = crypto:mac(
        hmac, sha256, Prk, <<"Content-Encoding: aes128gcm", 0, 1>>
    ),
    <<Nonce:12/binary, _/binary>> = crypto:mac(
        hmac, sha256, Prk, <<"Content-Encoding: nonce", 0, 1>>
    ),
    Size = byte_size(Sealed) - 16,
    <<Cipher:Size/binary, Tag:16/binary>> = Sealed,
    ?assertEqual(
        <<"a card", 2>>,
        crypto:crypto_one_time_aead(aes_128_gcm, Cek, Nonce, Cipher, <<>>, Tag, false)
    ).

%% The VAPID header carries a JWT for the push service's origin that the
%% server's public key verifies, and that key.
vapid_test() ->
    {Public, _} = Keys = kanpan_webpush:keys(),
    Endpoint = ~"https://fcm.googleapis.com/fcm/send/abc",
    <<"vapid t=", Rest/binary>> =
        kanpan_webpush:vapid(Endpoint, Keys, ~"https://github.com/Taure/kanpan", 1000),
    [Jwt, <<" k=", K/binary>>] = binary:split(Rest, ~","),
    ?assertEqual(Public, b(K)),
    [H, C, S] = binary:split(Jwt, ~".", [global]),
    ?assertEqual(#{~"typ" => ~"JWT", ~"alg" => ~"ES256"}, json:decode(b(H))),
    ?assertEqual(
        #{
            ~"aud" => ~"https://fcm.googleapis.com",
            ~"exp" => 44200,
            ~"sub" => ~"https://github.com/Taure/kanpan"
        },
        json:decode(b(C))
    ),
    <<R:256, Sv:256>> = b(S),
    Der = public_key:der_encode('ECDSA-Sig-Value', {'ECDSA-Sig-Value', R, Sv}),
    ?assert(
        crypto:verify(ecdsa, sha256, <<H/binary, ".", C/binary>>, Der, [Public, prime256v1])
    ).

origin_test_() ->
    [
        ?_assertEqual(
            ~"https://web.push.apple.com", kanpan_webpush:origin(~"https://web.push.apple.com/x")
        ),
        ?_assertEqual(~"https://h:8443", kanpan_webpush:origin(~"https://h:8443/x")),
        ?_assertEqual(
            ~"https://fcm.googleapis.com",
            kanpan_webpush:origin(~"https://FCM.googleapis.com:443/x")
        )
    ].

unb64_test_() ->
    [
        ?_assertEqual({ok, ~"hi"}, kanpan_webpush:unb64(~"aGk")),
        ?_assertEqual({ok, ~"hi"}, kanpan_webpush:unb64(~"aGk=")),
        ?_assertEqual(error, kanpan_webpush:unb64(~"!!"))
    ].
