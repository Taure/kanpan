-module(kanpan_card).
-moduledoc """
Decision cards. Pure: building a card from untrusted JSON, restoring one from
the journal, resolving the operator's choice and shaping cards for the API.

Every text is valid UTF-8 and clipped on a character boundary. Nothing taken
from JSON becomes an atom.
""".

-export([new/2, new/3, restore/1, fields/1, json/1, choice/2, note/1, answer/1, clip/2]).
-export([act/1, act_json/1, key/1]).

-export_type([card/0, status/0, act/0]).

-type status() :: open | pending | decided | dismissed | withdrawn.

-doc """
What kanpan does with the pick once its grace period is over. `none`: the
asker reads the card. `reply`: the answer is sent to a shikisha session.
`allow`: a session's permission request is allowed or denied. `gate`: a flow
at its gate is approved, rejected or sent back. `spawn`: a new session is
opened from `spec`. `retire`: a session is closed or kept.
""".
-type act() ::
    none
    | #{do := reply, session := pos_integer()}
    | #{do := allow, session := pos_integer(), request := binary()}
    | #{do := gate, flow := pos_integer(), round => non_neg_integer(), turns => non_neg_integer()}
    | #{do := spawn, spec := spec()}
    | #{do := retire, session := pos_integer()}.

-type spec() :: #{
    agent := binary(),
    model := binary() | undefined,
    dir := binary(),
    text := binary(),
    purpose := binary(),
    title := binary(),
    parent := binary()
}.

-type card() :: #{
    id := binary(),
    title := binary(),
    body := binary(),
    options := [binary()],
    recommend := pos_integer() | undefined,
    dissent := [#{who := binary(), says := binary()}],
    from := binary() | undefined,
    risk := normal | high,
    kind := binary(),
    created := integer(),
    status := status(),
    choice := binary() | undefined,
    note := binary(),
    deliver_at := integer() | undefined,
    delivery := binary() | undefined,
    key := binary() | undefined,
    link := binary() | undefined,
    thread := binary() | undefined,
    files := [binary()],
    act := act()
}.

-define(MAX_TITLE, 300).
-define(MAX_TEXT, 4000).
-define(MAX_NOTE, 1000).
-define(MAX_OPTIONS, 6).
-define(MAX_DISSENT, 8).
-define(MAX_ID, 64).

-doc "A new open card from an agent's JSON, with a fresh id and nothing to do but answer.".
-spec new(dynamic(), integer()) -> {ok, card()} | {error, binary()}.
new(In, Now) when is_map(In) ->
    build(maps:remove(~"act", In), id(), Now);
new(_, _) ->
    {error, ~"a card is a JSON object"}.

-doc "A new open card that does `Act` once decided. Only kanpan itself gives an act.".
-spec new(dynamic(), act(), integer()) -> {ok, card()} | {error, binary()}.
new(In, Act, Now) when is_map(In) ->
    build(In#{~"act" => act_json(Act)}, id(), Now);
new(_, _, _) ->
    {error, ~"a card is a JSON object"}.

-doc "A card from the fields the journal kept, checked as strictly as a new one.".
-spec restore(dynamic()) -> {ok, card()} | {error, binary()}.
restore(#{~"id" := Id, ~"created" := Created} = In) when
    is_binary(Id), byte_size(Id) > 0, byte_size(Id) =< ?MAX_ID, is_integer(Created)
->
    case lists:all(fun id_char/1, binary_to_list(Id)) of
        true -> build(In, Id, Created);
        false -> {error, ~"a journal card id must be an id"}
    end;
restore(_) ->
    {error, ~"a journal card needs id and created"}.

build(In, Id, Created) ->
    maybe
        {ok, Title} ?= title(maps:get(~"title", In, null)),
        {ok, Options} ?= options(maps:get(~"options", In, [])),
        {ok, Recommend} ?= recommend(maps:get(~"recommend", In, null), length(Options)),
        {ok, Dissent} ?= dissent(maps:get(~"dissent", In, [])),
        {ok, Risk} ?= risk(maps:get(~"risk", In, ~"normal")),
        {ok, Body, Cut} ?= body(maps:get(~"body", In, ~"")),
        {ok, From} ?= from(maps:get(~"from", In, null)),
        {ok, Kind} ?= kind(maps:get(~"kind", In, ~"")),
        {ok, Key} ?= key(maps:get(~"key", In, null)),
        {ok, Link} ?= pull(maps:get(~"link", In, null)),
        {ok, Thread} ?= thread(maps:get(~"thread", In, null)),
        {ok, Files} ?= files(maps:get(~"files", In, [])),
        {ok, Act} ?= act(maps:get(~"act", In, null)),
        {ok, #{
            id => Id,
            title => Title,
            body => Body,
            options => Options,
            recommend => Recommend,
            dissent => Dissent,
            from => From,
            risk => riskier(Risk, Cut),
            kind => Kind,
            created => Created,
            status => open,
            choice => undefined,
            note => ~"",
            deliver_at => undefined,
            delivery => undefined,
            key => Key,
            link => Link,
            thread => Thread,
            files => Files,
            act => Act
        }}
    end.

-doc "What the journal keeps of a card when it opens: what `restore/1` reads back.".
-spec fields(card()) -> map().
fields(#{act := Act} = Card) ->
    Kept = nulls(
        maps:with(
            [
                id,
                title,
                body,
                options,
                recommend,
                dissent,
                from,
                risk,
                kind,
                created,
                key,
                link,
                thread,
                files
            ],
            Card
        )
    ),
    Kept#{act => act_json(Act)}.

-doc "A card as the API shows it.".
-spec json(card()) -> map().
json(#{act := Act} = Card) ->
    Shown = nulls(Card),
    Shown#{act := act_json(Act)}.

nulls(Map) ->
    maps:map(fun null/2, Map).

null(_, undefined) -> null;
null(_, V) -> V.

-doc "Resolve what the operator picked: an option's text, or its 1-based number.".
-spec choice(card(), dynamic()) -> {ok, binary()} | {error, binary()}.
choice(#{options := []}, Choice) when is_binary(Choice) ->
    case clip(trim(Choice), ?MAX_TEXT) of
        ~"" -> {error, ~"choice is required"};
        Text -> {ok, Text}
    end;
choice(#{options := Options}, N) when is_integer(N), N >= 1, N =< length(Options) ->
    case lists:nth(N, Options) of
        Option when is_binary(Option) -> {ok, Option}
    end;
choice(#{options := Options}, Choice) when is_binary(Choice) ->
    case lists:member(Choice, Options) of
        true -> {ok, Choice};
        false -> {error, ~"not one of the options"}
    end;
choice(_, _) ->
    {error, ~"choice is required"}.

-doc "The operator's note on a pick, clipped.".
-spec note(dynamic()) -> {ok, binary()} | {error, binary()}.
note(null) -> {ok, ~""};
note(Note) when is_binary(Note) -> {ok, clip(Note, ?MAX_NOTE)};
note(_) -> {error, ~"note must be a string"}.

-doc "The message the asking agent receives, a `Decision:` line and an optional note.".
-spec answer(card()) -> binary().
answer(#{title := Title, choice := Choice, note := Note}) when is_binary(Choice) ->
    Head = [~"Decision: ", oneline(Choice), ~"\n(on: ", oneline(Title), ~")"],
    case Note of
        ~"" -> iolist_to_binary(Head);
        _ -> iolist_to_binary([Head, ~"\nNote: ", Note])
    end.

-doc "At most `Max` bytes of `Bin`, cut on a character boundary.".
-spec clip(binary(), non_neg_integer()) -> binary().
clip(Bin, Max) when byte_size(Bin) =< Max ->
    Bin;
clip(Bin, Max) ->
    whole(binary:part(Bin, 0, Max)).

whole(<<>>) ->
    <<>>;
whole(Bin) ->
    case unicode:characters_to_binary(Bin) of
        Ok when is_binary(Ok) -> Ok;
        _ -> whole(binary:part(Bin, 0, byte_size(Bin) - 1))
    end.

title(T) when is_binary(T) ->
    case clip(trim(T), ?MAX_TITLE) of
        ~"" -> {error, ~"title is required"};
        Title -> {ok, Title}
    end;
title(_) ->
    {error, ~"title is required"}.

options(L) when is_list(L), length(L) =< ?MAX_OPTIONS ->
    Clipped = [clip(trim(O), ?MAX_TITLE) || O <- L, is_binary(O)],
    case length(Clipped) =:= length(L) andalso not lists:member(~"", Clipped) of
        true -> unique(Clipped);
        false -> {error, ~"options must be non-empty strings"}
    end;
options(_) ->
    {error, ~"options must be a list of at most 6 strings"}.

unique(Options) ->
    case length(lists:usort(Options)) =:= length(Options) of
        true -> {ok, Options};
        false -> {error, ~"options must differ"}
    end.

recommend(null, _) -> {ok, undefined};
recommend(N, Len) when is_integer(N), N >= 1, N =< Len -> {ok, N};
recommend(_, _) -> {error, ~"recommend must be the 1-based number of an option"}.

dissent(L) when is_list(L), length(L) =< ?MAX_DISSENT ->
    Entries = [
        #{who => clip(W, ?MAX_TITLE), says => clip(S, ?MAX_TEXT)}
     || #{~"who" := W, ~"says" := S} <- L, is_binary(W), is_binary(S)
    ],
    case length(Entries) =:= length(L) of
        true -> {ok, Entries};
        false -> {error, ~"each dissent needs who and says"}
    end;
dissent(_) ->
    {error, ~"dissent must be a list of at most 8 entries"}.

risk(~"normal") -> {ok, normal};
risk(~"high") -> {ok, high};
risk(_) -> {error, ~"risk must be normal or high"}.

body(B) when is_binary(B), byte_size(B) =< ?MAX_TEXT ->
    {ok, B, false};
body(B) when is_binary(B) ->
    Kept = clip(B, ?MAX_TEXT - 64),
    Marker = iolist_to_binary([
        ~"\n[", integer_to_binary(byte_size(B) - byte_size(Kept)), ~" bytes not shown]"
    ]),
    {ok, <<Kept/binary, Marker/binary>>, true};
body(_) ->
    {error, ~"body must be a string"}.

riskier(_, true) -> high;
riskier(Risk, false) -> Risk.

from(null) ->
    {ok, undefined};
from(~"") ->
    {ok, undefined};
from(<<"@", Name/binary>> = B) ->
    case kanpan_config:agent_name(Name) of
        true -> {ok, B};
        false -> {error, ~"from @NAME must name an agent"}
    end;
from(B) when is_binary(B), byte_size(B) =< ?MAX_ID ->
    case lists:all(fun id_char/1, binary_to_list(B)) of
        true -> {ok, B};
        false -> {error, ~"from must be an agent id: a-z, A-Z, 0-9, - _ ."}
    end;
from(_) ->
    {error, ~"from must be an agent id of at most 64 characters"}.

-doc "A card's key: who opened it for what, so that the same thing is not asked twice.".
-spec key(dynamic()) -> {ok, binary() | undefined} | {error, binary()}.
%% The pull request a gate card is about: GitHub only.
pull(null) ->
    {ok, undefined};
pull(L) ->
    case kanpan_gate:pull(L) of
        {ok, Url} -> {ok, Url};
        error -> {error, ~"link must be a pull request on GitHub"}
    end.

%% The goal's thread a gate card's flow works for.
thread(null) ->
    {ok, undefined};
thread(T) when is_binary(T), byte_size(T) > 0, byte_size(T) =< ?MAX_ID ->
    case re:run(T, ~"^[0-9a-f-]+$", [dollar_endonly, {capture, none}]) of
        match -> {ok, T};
        nomatch -> {error, ~"thread must be a thread id"}
    end;
thread(_) ->
    {error, ~"thread must be a thread id"}.

%% The flow files a gate card's operator may read in full.
files(L) when is_list(L), length(L) =< 4 ->
    Names = [N || N <- L, kanpan_gate:named(N) =/= error],
    case length(Names) =:= length(L) of
        true -> {ok, [N || N <- Names, is_binary(N)]};
        false -> {error, ~"files must be names of flow files"}
    end;
files(_) ->
    {error, ~"files must be names of flow files"}.

key(null) ->
    {ok, undefined};
key(K) when is_binary(K), byte_size(K) > 0, byte_size(K) =< 128 ->
    case lists:all(fun(C) -> id_char(C) orelse C =:= $: end, binary_to_list(K)) of
        true -> {ok, K};
        false -> {error, ~"key must be a-z, A-Z, 0-9, - _ . :"}
    end;
key(_) ->
    {error, ~"key must be a string of at most 128 characters"}.

-doc "An act read from JSON, trusting nothing: the kinds are a closed set.".
-spec act(dynamic()) -> {ok, act()} | {error, binary()}.
act(null) ->
    {ok, none};
act(~"none") ->
    {ok, none};
act(#{~"do" := ~"reply", ~"session" := S}) when is_integer(S), S > 0 ->
    {ok, #{do => reply, session => S}};
act(#{~"do" := ~"allow", ~"session" := S, ~"request" := R}) when
    is_integer(S), S > 0, is_binary(R), byte_size(R) > 0, byte_size(R) =< 128
->
    case lists:all(fun id_char/1, binary_to_list(R)) of
        true -> {ok, #{do => allow, session => S, request => R}};
        false -> {error, ~"request must be an id"}
    end;
act(#{~"do" := ~"gate", ~"flow" := F} = A) when is_integer(F), F > 0 ->
    maybe
        {ok, G} ?= count(~"round", round, A, #{do => gate, flow => F}),
        count(~"turns", turns, A, G)
    end;
act(#{~"do" := ~"retire", ~"session" := S}) when is_integer(S), S > 0 ->
    {ok, #{do => retire, session => S}};
act(#{~"do" := ~"spawn", ~"spec" := Spec}) ->
    case spec(Spec) of
        {ok, S} -> {ok, #{do => spawn, spec => S}};
        {error, _} = E -> E
    end;
act(_) ->
    {error, ~"act is not one kanpan knows"}.

count(Key, Name, In, Gate) ->
    case In of
        #{Key := N} when is_integer(N), N >= 0 -> {ok, Gate#{Name => N}};
        #{Key := _} -> {error, <<Key/binary, " must be a count">>};
        #{} -> {ok, Gate}
    end.

-doc "An act as JSON, as `act/1` reads it back.".
-spec act_json(act()) -> dynamic().
act_json(none) -> ~"none";
act_json(#{do := spawn, spec := Spec}) -> #{~"do" => ~"spawn", ~"spec" => named(nulls(Spec))};
act_json(#{do := Do} = Act) -> named(Act#{do := atom_to_binary(Do)}).

named(Map) ->
    #{atom_to_binary(K) => V || K := V <- Map}.

-define(AGENTS, [~"claude", ~"vibe", ~"opencode", ~"pi"]).

spec(#{~"agent" := Agent, ~"dir" := Dir, ~"text" := Text, ~"purpose" := Purpose} = In) when
    is_binary(Agent), is_binary(Dir), is_binary(Text), is_binary(Purpose)
->
    maybe
        true ?= lists:member(Agent, ?AGENTS) orelse
            {error, ~"agent must be claude, vibe, opencode or pi"},
        {ok, Model} ?= model(maps:get(~"model", In, null)),
        {ok, Path} ?= dir(Dir),
        {ok, Prompt} ?= required(Text, ?MAX_TEXT, ~"text"),
        {ok, Why} ?= required(Purpose, ?MAX_NOTE, ~"purpose"),
        {ok, Title} ?= title_of(maps:get(~"title", In, Why)),
        {ok, Parent} ?= parent(maps:get(~"parent", In, ~"operator")),
        {ok, #{
            agent => Agent,
            model => Model,
            dir => Path,
            text => Prompt,
            purpose => Why,
            title => Title,
            parent => Parent
        }}
    end;
spec(_) ->
    {error, ~"a spawn needs agent, dir, text and purpose"}.

model(null) ->
    {ok, undefined};
model(M) when is_binary(M), byte_size(M) > 0, byte_size(M) =< 100 ->
    Ok = fun(C) -> id_char(C) orelse C =:= $: orelse C =:= $/ end,
    case binary:first(M) =/= $- andalso lists:all(Ok, binary_to_list(M)) of
        true -> {ok, M};
        false -> {error, ~"model must be a model name"}
    end;
model(_) ->
    {error, ~"model must be a model name"}.

dir(<<$/, _/binary>> = D) when byte_size(D) =< 4096 ->
    case
        unicode:characters_to_binary(D) =:= D andalso binary:match(D, [<<0>>, ~"\n"]) =:= nomatch
    of
        true -> {ok, D};
        false -> {error, ~"dir must be an absolute path"}
    end;
dir(_) ->
    {error, ~"dir must be an absolute path"}.

required(B, Max, Name) ->
    case clip(trim(B), Max) of
        ~"" -> {error, <<Name/binary, " is required">>};
        T -> {ok, T}
    end.

title_of(T) when is_binary(T) ->
    case clip(oneline(trim(T)), 200) of
        <<$-, _/binary>> -> {error, ~"title must not start with -"};
        ~"" -> {error, ~"title is required"};
        Title -> {ok, Title}
    end;
title_of(_) ->
    {error, ~"title must be a string"}.

oneline(B) ->
    iolist_to_binary(string:replace(string:replace(B, ~"\n", ~" ", all), ~"\r", ~" ", all)).

parent(~"operator") ->
    {ok, ~"operator"};
parent(P) ->
    case from(P) of
        {ok, B} when is_binary(B) -> {ok, B};
        _ -> {error, ~"parent must be operator or an agent id"}
    end.

kind(~"") ->
    {ok, ~""};
kind(K) when is_binary(K), byte_size(K) =< 40 ->
    case lists:all(fun slug_char/1, binary_to_list(K)) of
        true -> {ok, K};
        false -> {error, ~"kind must be a short slug: a-z, 0-9, - _ ."}
    end;
kind(_) ->
    {error, ~"kind must be a short slug: a-z, 0-9, - _ ."}.

id_char(C) ->
    slug_char(C) orelse (C >= $A andalso C =< $Z).

slug_char(C) ->
    (C >= $a andalso C =< $z) orelse (C >= $0 andalso C =< $9) orelse C =:= $- orelse C =:= $_ orelse
        C =:= $..

trim(Bin) ->
    case string:trim(Bin) of
        Trimmed when is_binary(Trimmed) -> Trimmed
    end.

id() ->
    case jhn_uuid:gen(v7) of
        UUID when is_list(UUID) -> iolist_to_binary(UUID)
    end.
