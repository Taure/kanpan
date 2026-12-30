-module(kanpan_remote_tests).

-include_lib("eunit/include/eunit.hrl").

conf(Over) ->
    maps:merge(
        #{
            ~"ip" => ~"100.82.239.217",
            ~"port" => 4443,
            ~"host" => ~"kanpan.example.com",
            ~"cert" => ~"/etc/kanpan/cert.pem",
            ~"key" => ~"/etc/kanpan/key.pem"
        },
        Over
    ).

config_test_() ->
    [
        ?_assertEqual(
            {ok, #{
                ip => {100, 82, 239, 217},
                port => 4443,
                host => ~"kanpan.example.com",
                cert => ~"/etc/kanpan/cert.pem",
                key => ~"/etc/kanpan/key.pem"
            }},
            kanpan_remote:config(conf(#{}))
        ),
        ?_assertMatch({ok, _}, kanpan_remote:config(conf(#{~"ip" => ~"100.64.0.1"}))),
        ?_assertMatch({ok, _}, kanpan_remote:config(conf(#{~"ip" => ~"100.127.255.254"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"ip" => ~"100.128.0.1"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"ip" => ~"100.63.0.1"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"ip" => ~"0.0.0.0"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"ip" => ~"192.168.1.2"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"ip" => ~"::"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"port" => 443}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"port" => 4070}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"port" => 70000}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"host" => ~"localhost"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"host" => ~"evil.com:1@x.y"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"host" => ~"-a.example.com"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"host" => ~"a..example.com"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"cert" => ~"cert.pem"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(conf(#{~"key" => ~"/etc/../key.pem"}))),
        ?_assertMatch({error, _}, kanpan_remote:config(maps:remove(~"key", conf(#{}))))
    ].

at_test() ->
    ?assertEqual(none, kanpan_remote:at(4443)),
    application:set_env(kanpan, remote, #{host => ~"kanpan.example.com", port => 4443}),
    ?assertEqual({ok, ~"kanpan.example.com"}, kanpan_remote:at(4443)),
    ?assertEqual(none, kanpan_remote:at(4070)),
    application:unset_env(kanpan, remote).
