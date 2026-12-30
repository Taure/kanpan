-module(kanpan_push_tests).

-include_lib("eunit/include/eunit.hrl").

allowed_test_() ->
    Yes = [
        ~"https://fcm.googleapis.com/fcm/send/abc",
        ~"https://updates.push.services.mozilla.com/wpush/v2/abc",
        ~"https://web.push.apple.com/QK1",
        ~"https://wns2-db5p.notify.windows.com/w/?token=abc",
        ~"https://FCM.googleapis.com/fcm/send/abc",
        ~"https://fcm.googleapis.com:443/fcm/send/abc"
    ],
    No = [
        ~"http://fcm.googleapis.com/fcm/send/abc",
        ~"https://fcm.googleapis.com:8443/fcm/send/abc",
        ~"https://fcm.googleapis.com.evil.example/x",
        ~"https://evil.example/fcm.googleapis.com",
        ~"https://user@fcm.googleapis.com/x",
        ~"https://notify.windows.com/x",
        ~"https://evilnotify.windows.com/x",
        ~"https://127.0.0.1/x",
        ~"https://a%2Eevil.notify.windows.com/x",
        ~"not a url"
    ],
    [?_assert(kanpan_push:allowed(U)) || U <- Yes] ++
        [?_assertNot(kanpan_push:allowed(U)) || U <- No].

subscription_test_() ->
    {Ua, _} = kanpan_webpush:keys(),
    Auth = crypto:strong_rand_bytes(16),
    E = ~"https://fcm.googleapis.com/fcm/send/abc",
    Sub = fun(P, A) -> #{~"endpoint" => E, ~"keys" => #{~"p256dh" => P, ~"auth" => A}} end,
    [
        ?_assertEqual(
            {ok, #{device => none, endpoint => E, p256dh => Ua, auth => Auth}},
            kanpan_push:subscription(Sub(kanpan_webpush:b64(Ua), kanpan_webpush:b64(Auth)))
        ),
        ?_assertMatch(
            {error, _},
            kanpan_push:subscription(Sub(kanpan_webpush:b64(<<4, 1, 2>>), kanpan_webpush:b64(Auth)))
        ),
        ?_assertMatch(
            {error, _},
            kanpan_push:subscription(Sub(kanpan_webpush:b64(Ua), kanpan_webpush:b64(<<1, 2>>)))
        ),
        ?_assertMatch({error, _}, kanpan_push:subscription(Sub(~"!!", ~"!!"))),
        ?_assertMatch({error, _}, kanpan_push:subscription(#{~"endpoint" => E})),
        ?_assertMatch(
            {error, _},
            kanpan_push:subscription(
                (Sub(kanpan_webpush:b64(Ua), kanpan_webpush:b64(Auth)))#{
                    ~"endpoint" => <<E/binary, (binary:copy(~"a", 1024))/binary>>
                }
            )
        )
    ].

first_push_test() ->
    S = #{open => 0, timer => none, last => none},
    {noreply, #{timer := T, open := 1, unread := 2}} = kanpan_push:handle_cast({opened, 1, 2}, S),
    Left = erlang:read_timer(T),
    _ = erlang:cancel_timer(T),
    ?assert(is_integer(Left) andalso Left =< 2000).

gap_test() ->
    Now = erlang:monotonic_time(millisecond),
    S = #{open => 0, timer => none, last => Now},
    {noreply, #{timer := T}} = kanpan_push:handle_cast({opened, 1, 0}, S),
    Left = erlang:read_timer(T),
    _ = erlang:cancel_timer(T),
    ?assert(is_integer(Left) andalso Left > 50000 andalso Left =< 60000).
