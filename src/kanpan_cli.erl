-module(kanpan_cli).
-moduledoc """
`kanpan`, the command an agent runs to reach the operator: ask and wait for
the answer, talk in a thread, propose a spawn, say it is done. It speaks HTTP to the running
deck at `KANPAN_URL` (default `http://127.0.0.1:4070`) with the agent token
from kanpan's directory (`KANPAN_DIR`, default the user data dir).

`kanpan link` makes a new operator token and prints the operator's link,
with the token in the URL fragment, which a browser never sends to the
server. The old link stops working.

`kanpan devices` lists the phones paired from the deck, `kanpan unlink NAME`
forgets one. A new link leaves them paired, and says so.

Exit status: 0 on an answer or success, 2 when the card was dismissed or
withdrawn, 3 when a wait ran out, 1 on any error.
""".

-export([main/1, parse/1, call/3]).

-ifdef(TEST).
-export([message/1, safe/1, bearer/1]).
-endif.

-define(USAGE,
    "usage: kanpan ask [--from ID] [--option TEXT]... [--recommend N] [--body TEXT] [--risk high]\n"
    "                  [--reply-to SESSION] [--wait SECONDS] TITLE\n"
    "       kanpan card ID [--wait SECONDS]\n"
    "       kanpan thread open --title TITLE [--from ID] [--to SESSION] [--flow N] [--wait SECONDS] TEXT\n"
    "       kanpan thread say ID [--from ID] TEXT\n"
    "       kanpan thread read ID [--after N] [--wait SECONDS]\n"
    "       kanpan thread close ID [--from ID]\n"
    "       kanpan spawn --from ID --purpose TEXT --dir DIR [--agent AGENT] [--model MODEL] [--title TEXT] TASK\n"
    "       kanpan done --session N [--from ID] [--reason TEXT]\n"
    "       kanpan charter --session N PURPOSE\n"
    "       kanpan mcp                            an MCP server on stdio: ask and talk as tools\n"
    "       kanpan fleet\n"
    "       kanpan link\n"
    "       kanpan devices\n"
    "       kanpan unlink NAME\n"
    "       kanpan agent add NAME [--mesh]        a token of its own for an agent; printed once\n"
    "       kanpan agent remove NAME\n"
    "       kanpan agents\n"
).

-spec main([string()]) -> no_return().
main(Args) ->
    {ok, _} = application:ensure_all_started([inets, ssl]),
    Words = [unicode:characters_to_binary(A) || A <- Args],
    case parse([W || W <- Words, is_binary(W)]) of
        {ok, Command} ->
            halt(run(Command));
        usage ->
            io:put_chars(standard_error, ?USAGE),
            halt(1)
    end.

-doc "The command the words ask for, or `usage`.".
-spec parse([binary()]) -> {ok, tuple() | fleet | link | devices | mcp | agents} | usage.
parse([~"mcp"]) ->
    {ok, mcp};
parse([~"ask" | Rest]) ->
    case flags(Rest, #{options => []}) of
        {Opts, [Title | Tail]} -> {ok, {ask, Opts#{title => join([Title | Tail])}}};
        _ -> usage
    end;
parse([~"card", Id | Rest]) ->
    case {uuid(Id), flags(Rest, #{})} of
        {true, {Opts, []}} -> {ok, {card, Id, Opts}};
        _ -> usage
    end;
parse([~"thread", ~"open" | Rest]) ->
    case flags(Rest, #{}) of
        {#{title := _} = Opts, [_ | _] = Text} -> {ok, {thread_open, Opts#{text => join(Text)}}};
        _ -> usage
    end;
parse([~"thread", Action, Id | Rest]) when
    Action =:= ~"say"; Action =:= ~"read"; Action =:= ~"close"
->
    case {uuid(Id), flags(Rest, #{}), Action} of
        {true, {Opts, [_ | _] = Text}, ~"say"} -> {ok, {thread_say, Id, Opts#{text => join(Text)}}};
        {true, {Opts, []}, ~"read"} -> {ok, {thread_read, Id, Opts}};
        {true, {Opts, []}, ~"close"} -> {ok, {thread_close, Id, Opts}};
        _ -> usage
    end;
parse([~"spawn" | Rest]) ->
    case flags(Rest, #{}) of
        {#{from := _, purpose := _, dir := _} = Opts, [_ | _] = Task} ->
            {ok, {spawn, Opts#{text => join(Task)}}};
        _ ->
            usage
    end;
parse([~"done" | Rest]) ->
    case flags(Rest, #{}) of
        {#{session := _} = Opts, []} -> {ok, {done, Opts}};
        _ -> usage
    end;
parse([~"charter" | Rest]) ->
    case flags(Rest, #{}) of
        {#{session := _} = Opts, [_ | _] = Purpose} ->
            {ok, {charter, Opts#{purpose => join(Purpose)}}};
        _ ->
            usage
    end;
parse([~"fleet"]) ->
    {ok, fleet};
parse([~"link"]) ->
    {ok, link};
parse([~"devices"]) ->
    {ok, devices};
parse([~"unlink", Name]) ->
    {ok, {unlink, Name}};
parse([~"agents"]) ->
    {ok, agents};
parse([~"agent", ~"add", Name]) ->
    {ok, {agent_add, Name, local}};
parse([~"agent", ~"add", Name, ~"--mesh"]) ->
    {ok, {agent_add, Name, mesh}};
parse([~"agent", ~"remove", Name]) ->
    {ok, {agent_remove, Name}};
parse(_) ->
    usage.

flags([~"--option", V | Rest], #{options := Os} = Opts) ->
    flags(Rest, Opts#{options := Os ++ [V]});
flags([~"--from", V | Rest], Opts) ->
    flags(Rest, Opts#{from => V});
flags([~"--body", V | Rest], Opts) ->
    flags(Rest, Opts#{body => V});
flags([~"--risk", V | Rest], Opts) ->
    flags(Rest, Opts#{risk => V});
flags([~"--purpose", V | Rest], Opts) ->
    flags(Rest, Opts#{purpose => V});
flags([~"--dir", V | Rest], Opts) ->
    flags(Rest, Opts#{dir => V});
flags([~"--agent", V | Rest], Opts) ->
    flags(Rest, Opts#{agent => V});
flags([~"--model", V | Rest], Opts) ->
    flags(Rest, Opts#{model => V});
flags([~"--title", V | Rest], Opts) ->
    flags(Rest, Opts#{title => V});
flags([~"--reason", V | Rest], Opts) ->
    flags(Rest, Opts#{reason => V});
flags([Flag, V | Rest], Opts) when
    Flag =:= ~"--wait";
    Flag =:= ~"--session";
    Flag =:= ~"--recommend";
    Flag =:= ~"--reply-to";
    Flag =:= ~"--to";
    Flag =:= ~"--flow";
    Flag =:= ~"--after"
->
    case string:to_integer(V) of
        {N, <<>>} when is_integer(N), N >= 0 -> flags(Rest, Opts#{key(Flag) => N});
        _ -> error
    end;
flags([<<"--", _/binary>> | _], _) ->
    error;
flags(Rest, Opts) ->
    {Opts, Rest}.

key(~"--wait") -> wait;
key(~"--session") -> session;
key(~"--recommend") -> recommend;
key(~"--reply-to") -> reply_to;
key(~"--to") -> to;
key(~"--flow") -> flow;
key(~"--after") -> 'after'.

uuid(Id) ->
    Id =/= <<>> andalso
        lists:all(
            fun(C) ->
                (C >= $0 andalso C =< $9) orelse (C >= $a andalso C =< $f) orelse C =:= $-
            end,
            binary_to_list(Id)
        ).

join([W]) -> W;
join([W | Rest]) -> <<W/binary, " ", (join(Rest))/binary>>.

run({ask, Opts}) ->
    Body = maps:with([title, options, from, body, risk, recommend, reply_to], Opts),
    case call(post, ~"/api/cards", Body) of
        {ok, #{~"id" := Id} = Card} ->
            case maps:get(wait, Opts, 0) of
                0 ->
                    say([Id, $\n]),
                    0;
                S ->
                    await(Id, S, Card)
            end;
        {error, E} ->
            fail(E)
    end;
run({card, Id, Opts}) ->
    case call(get, <<"/api/cards/", Id/binary>>, none) of
        {ok, Card} ->
            case maps:get(wait, Opts, 0) of
                0 -> answer(Card);
                S -> await(Id, S, Card)
            end;
        {error, E} ->
            fail(E)
    end;
run({thread_open, Opts}) ->
    Body = maps:with([title, text, from, to, flow], Opts),
    case call(post, ~"/api/threads", Body) of
        {ok, #{~"id" := Id, ~"count" := N} = Thread} ->
            case maps:get(wait, Opts, 0) of
                0 ->
                    say([Id, $\n]),
                    0;
                S ->
                    say([~"thread ", Id, $\n]),
                    listen(Id, N, S, Thread)
            end;
        {ok, _} ->
            fail(~"unexpected answer");
        {error, E} ->
            fail(E)
    end;
run({thread_say, Id, Opts}) ->
    case call(post, <<"/api/threads/", Id/binary, "/say">>, maps:with([text, from], Opts)) of
        {ok, _} -> 0;
        {error, E} -> fail(E)
    end;
run({thread_read, Id, Opts}) ->
    After = maps:get('after', Opts, 0),
    Path = <<"/api/threads/", Id/binary, "?after=", (integer_to_binary(After))/binary>>,
    case call(get, Path, none) of
        {ok, Thread} ->
            case maps:get(wait, Opts, 0) of
                0 -> heard(Thread);
                S -> listen(Id, After, S, Thread)
            end;
        {error, E} ->
            fail(E)
    end;
run({thread_close, Id, Opts}) ->
    case call(post, <<"/api/threads/", Id/binary, "/close">>, maps:with([from], Opts)) of
        {ok, _} -> 0;
        {error, E} -> fail(E)
    end;
run({spawn, Opts}) ->
    Body = maps:with([from, purpose, dir, agent, model, title, text], Opts),
    case call(post, ~"/api/fleet/spawn", maps:merge(#{agent => ~"claude"}, Body)) of
        {ok, #{~"id" := Id}} ->
            say([
                ~"proposed: card ",
                Id,
                ~"; the operator decides. kanpan card ",
                Id,
                ~" --wait 3600\n"
            ]),
            0;
        {error, E} ->
            fail(E)
    end;
run({done, #{session := N} = Opts}) ->
    Body = #{
        from => maps:get(from, Opts, integer_to_binary(N)),
        reason => maps:get(reason, Opts, ~"done")
    },
    case call(post, <<"/api/fleet/", (integer_to_binary(N))/binary, "/retire">>, Body) of
        {ok, _} ->
            say(~"the operator has been asked to retire this session\n"),
            0;
        {error, E} ->
            fail(E)
    end;
run({charter, #{session := N, purpose := P}}) ->
    case
        call(post, <<"/api/fleet/", (integer_to_binary(N))/binary, "/charter">>, #{purpose => P})
    of
        {ok, _} -> 0;
        {error, E} -> fail(E)
    end;
run(mcp) ->
    _ = token(agent),
    ok = kanpan_mcp:serve(),
    0;
run(fleet) ->
    case call(get, ~"/api/fleet", none) of
        {ok, #{~"sessions" := Sessions}} ->
            [say(line(S)) || S <- Sessions],
            0;
        {ok, _} ->
            fail(~"unexpected answer");
        {error, E} ->
            fail(E)
    end;
run(link) ->
    _ = dir(),
    say([url(), ~"/#t=", kanpan_config:mint(), $\n]),
    case kanpan_config:devices() of
        [] ->
            ok;
        Ds ->
            io:put_chars(standard_error, [
                ~"still paired, until kanpan unlink NAME: ",
                [[D, $\s] || D <- Ds],
                $\n
            ])
    end,
    0;
run(devices) ->
    _ = dir(),
    [say([D, $\n]) || D <- kanpan_config:devices()],
    0;
run(agents) ->
    _ = dir(),
    [
        say([
            A,
            case R of
                mesh -> ~" (also over the mesh)\n";
                local -> ~"\n"
            end
        ])
     || {A, R} <- kanpan_config:agents()
    ],
    0;
run({agent_add, Name, Reach}) ->
    _ = dir(),
    case kanpan_config:add_agent(Name, Reach) of
        {ok, Token} ->
            say([Token, $\n]),
            io:put_chars(standard_error, [
                ~"the agent sets KANPAN_TOKEN to it and speaks as ",
                Name,
                ~"; it is not shown again\n"
            ]),
            0;
        {error, E} ->
            fail(E)
    end;
run({agent_remove, Name}) ->
    _ = dir(),
    case kanpan_config:remove_agent(Name) of
        ok -> 0;
        {error, E} -> fail(E)
    end;
run({unlink, Name}) ->
    _ = dir(),
    case kanpan_config:unlink(Name) of
        ok -> 0;
        {error, E} -> fail(E)
    end.

line(#{~"id" := Id, ~"state" := State, ~"title" := Title} = S) ->
    Purpose =
        case maps:get(~"charter", S, null) of
            #{~"purpose" := P} -> P;
            _ -> ~"(no purpose)"
        end,
    io_lib:format("~b\t~ts\t~ts\t~ts~n", [Id, State, Title, Purpose]).

await(Id, Seconds, Card) ->
    Deadline = erlang:monotonic_time(second) + Seconds,
    await(Id, Deadline, Card, open).

await(Id, Deadline, #{~"status" := Status} = Card, _) when
    Status =/= ~"open", Status =/= ~"pending"
->
    _ = Id,
    _ = Deadline,
    answer(Card);
await(Id, Deadline, Card, _) ->
    case Deadline - erlang:monotonic_time(second) of
        Left when is_integer(Left), Left > 0 ->
            Path =
                <<"/api/cards/", Id/binary, "?wait=", (integer_to_binary(min(Left, 50)))/binary>>,
            case call(get, Path, none) of
                {ok, Next} ->
                    await(Id, Deadline, Next, open);
                {error, _} ->
                    timer:sleep(3000),
                    await(Id, Deadline, Card, open)
            end;
        _ ->
            say(~"no answer yet\n"),
            3
    end.

%% Wait for the operator to say something in the thread after message
%% `After`, or close it.
listen(Id, After, Seconds, Thread) ->
    listen(Id, After, erlang:monotonic_time(second) + Seconds, Thread, wait).

listen(Id, After, Deadline, Thread, wait) ->
    case answered(Thread) of
        true ->
            heard(Thread);
        false ->
            case Deadline - erlang:monotonic_time(second) of
                Left when is_integer(Left), Left > 0 ->
                    Path = iolist_to_binary([
                        ~"/api/threads/",
                        Id,
                        ~"?after=",
                        integer_to_binary(After),
                        ~"&wait=",
                        integer_to_binary(min(Left, 50))
                    ]),
                    case call(get, Path, none) of
                        {ok, Next} ->
                            listen(Id, After, Deadline, Next, wait);
                        {error, _} ->
                            timer:sleep(3000),
                            listen(Id, After, Deadline, Thread, wait)
                    end;
                _ ->
                    _ = heard(Thread),
                    say(~"no answer yet\n"),
                    3
            end
    end.

answered(#{~"status" := ~"closed"}) ->
    true;
answered(#{~"messages" := Ms}) when is_list(Ms) ->
    [M || #{~"from" := ~"operator"} = M <- Ms] =/= [];
answered(_) ->
    false.

%% Print the messages; a closed thread exits 2.
heard(#{~"messages" := Ms} = Thread) when is_list(Ms) ->
    [say(message(M)) || #{} = M <- Ms],
    case Thread of
        #{~"status" := ~"closed"} ->
            say(~"The thread is closed\n"),
            2;
        _ ->
            0
    end;
heard(_) ->
    fail(~"unexpected answer").

%% One JSON object a line: a message's own line breaks cannot make a line
%% that reads as another message.
message(#{~"n" := N, ~"from" := F, ~"text" := T}) when is_integer(N) ->
    [json:encode(#{n => N, from => F, text => T}), $\n];
message(_) ->
    [].

answer(#{~"status" := ~"decided", ~"choice" := Choice} = Card) ->
    Note =
        case maps:get(~"note", Card, ~"") of
            N when is_binary(N), N =/= <<>> -> [~"Note: ", N, $\n];
            _ -> []
        end,
    say([~"Decision: ", Choice, $\n, Note]),
    0;
answer(#{~"status" := Status}) when Status =:= ~"dismissed"; Status =:= ~"withdrawn" ->
    say([~"The operator did not answer: ", Status, $\n]),
    2;
answer(#{~"status" := ~"pending", ~"choice" := Choice}) ->
    say([~"Picked, not final yet: ", Choice, $\n]),
    3;
answer(#{~"status" := _}) ->
    say(~"no answer yet\n"),
    3.

-doc "One request to the deck with the agent token, and its JSON answer or why there is none.".
-spec call(get | post, binary(), dynamic()) -> {ok, map()} | {error, binary()}.
call(Method, Path, Body) ->
    case safe(url()) of
        {ok, Base, Tls} ->
            request(Method, binary_to_list(iolist_to_binary([Base, Path])), Body, Tls);
        {error, E} ->
            {error, E}
    end.

-doc """
Whether a token may go to `Url`: over `https`, with the certificate checked
against the system's CAs and the name, or over `http` only to this machine.
""".
-spec safe(binary()) -> {ok, binary(), [ssl:tls_client_option()]} | {error, binary()}.
safe(<<"https://", _/binary>> = Url) ->
    {ok, Url, [
        {verify, verify_peer},
        {cacerts, public_key:cacerts_get()},
        {versions, ['tlsv1.3']},
        {customize_hostname_check, [{match_fun, public_key:pkix_verify_hostname_match_fun(https)}]}
    ]};
safe(<<"http://", Rest/binary>> = Url) ->
    [Authority | _] = binary:split(Rest, ~"/"),
    case re:run(Authority, ~"^(127\\.0\\.0\\.1|localhost)(:[0-9]{1,5})?\\z", [{capture, none}]) of
        match ->
            {ok, Url, []};
        nomatch ->
            {error,
                ~"KANPAN_URL must be https, or http to this machine: a token is never sent in the clear"}
    end;
safe(_) ->
    {error, ~"KANPAN_URL must start with https:// or http://"}.

request(Method, Url, Body, Tls) ->
    case bearer(Tls) of
        {ok, Token} -> send(Method, Url, Body, Tls, Token);
        {error, _} = E -> E
    end.

%% The shared token never leaves this machine: over https only a named
%% agent's own token is sent (ADR 0010).
bearer([]) ->
    {ok, token(agent)};
bearer(_) ->
    case os:getenv("KANPAN_TOKEN") of
        T when is_list(T), length(T) =:= 43 -> {ok, unicode:characters_to_binary(T)};
        _ -> {error, ~"over https only a named agent's KANPAN_TOKEN is sent"}
    end.

send(Method, Url, Body, Tls, Token) ->
    Headers = [{"authorization", "Bearer " ++ binary_to_list(Token)}],
    Req =
        case Body of
            none -> {Url, Headers};
            _ -> {Url, Headers, "application/json", iolist_to_binary(json:encode(Body))}
        end,
    case
        httpc:request(Method, Req, [{timeout, 60000}, {autoredirect, false}, {ssl, Tls}], [
            {body_format, binary}
        ])
    of
        {ok, {{_, Status, _}, _, Resp}} when is_binary(Resp), Status >= 200, Status < 300 ->
            case kanpan_json:decode(Resp) of
                {ok, #{} = M} -> {ok, M};
                _ -> {error, ~"the deck gave an answer that is not JSON"}
            end;
        {ok, {{_, _, _}, _, Resp}} when is_binary(Resp) ->
            case kanpan_json:decode(Resp) of
                {ok, #{~"error" := E}} when is_binary(E) -> {error, E};
                _ -> {error, ~"the deck refused"}
            end;
        _ ->
            {error, ~"cannot reach the deck; is kanpan running?"}
    end.

url() ->
    case os:getenv("KANPAN_URL") of
        U when is_list(U), U =/= [] -> unicode:characters_to_binary(string:trim(U, trailing, "/"));
        _ -> ~"http://127.0.0.1:4070"
    end.

%% An agent with a token of its own (ADR 0009) gives it in KANPAN_TOKEN;
%% any other uses the shared one in kanpan's directory.
token(agent) ->
    case os:getenv("KANPAN_TOKEN") of
        false ->
            _ = dir(),
            kanpan_config:token(agent);
        "" ->
            _ = dir(),
            kanpan_config:token(agent);
        T when length(T) =:= 43 ->
            unicode:characters_to_binary(T);
        _ ->
            io:put_chars(standard_error, ~"KANPAN_TOKEN is set but is not a kanpan token\n"),
            halt(1)
    end.

dir() ->
    case os:getenv("KANPAN_DIR") of
        D when is_list(D), D =/= [] -> application:set_env(kanpan, dir, D);
        _ -> ok
    end.

say(IoData) ->
    io:put_chars(IoData).

fail(E) ->
    io:put_chars(standard_error, [~"kanpan: ", E, $\n]),
    1.
