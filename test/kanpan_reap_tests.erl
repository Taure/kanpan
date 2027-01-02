-module(kanpan_reap_tests).
-include_lib("eunit/include/eunit.hrl").

base() ->
    #{
        orphan => true,
        idle_ms => 1000,
        grace_ms => 900,
        charter => #{purpose => ~"Help 57", parent => ~"57", idle => 14400, until => 0},
        children => 0,
        request => false,
        thread => false
    }.

closable_test() ->
    ?assert(kanpan_reap:closable(base())),
    ?assertNot(kanpan_reap:closable((base())#{orphan := false})),
    ?assertNot(kanpan_reap:closable((base())#{idle_ms := 900})),
    ?assertNot(kanpan_reap:closable((base())#{charter := undefined})),
    ?assertNot(kanpan_reap:closable((base())#{charter := #{purpose => ~""}})),
    ?assertNot(kanpan_reap:closable((base())#{children := 1})),
    ?assertNot(kanpan_reap:closable((base())#{request := true})),
    ?assertNot(kanpan_reap:closable((base())#{thread := true})),
    ?assertNot(kanpan_reap:closable(#{})).
