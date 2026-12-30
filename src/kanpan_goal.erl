-module(kanpan_goal).
-moduledoc """
A goal (ADR 0008): a thread of the operator's that says what done means,
and a conductor kanpan opens for it with `shikisha conduct` in a directory
under the roots. The thread goes to the conductor's session once the fleet
reads it, so the operator's messages are its instructions, and the flows
its proposals start name it as their parent.
""".

-include_lib("kernel/include/logger.hrl").

-define(EPOCH, 62167219200).

-export([start/1, text/3, wake/0, due/3, review/0]).

-doc """
Opens a goal from `In`, the operator's JSON: `title`, `goal` (what done
means), `dir`, and an optional `text`. Everything is checked before the
conductor is opened.
""".
-spec start(dynamic()) -> {ok, kanpan_thread:thread()} | {error, binary()}.
start(#{} = In) ->
    maybe
        {ok, Dir} ?= dir(maps:get(~"dir", In, null)),
        Opened = In#{
            ~"dir" => Dir,
            ~"text" => text(
                maps:get(~"title", In, null),
                maps:get(~"goal", In, null),
                maps:get(~"text", In, null)
            ),
            ~"to" => null,
            ~"from" => null
        },
        {ok, _} ?= kanpan_thread:new(Opened#{~"flow" => null}, operator, 0),
        {ok, Flow} ?= kanpan_shikisha:conduct(Dir),
        case kanpan_deck:thread_open(Opened#{~"flow" => Flow}, operator) of
            {ok, Thread} ->
                {ok, Thread};
            {error, Why} ->
                ?LOG_WARNING(#{msg => ~"a goal's conductor has no thread", flow => Flow}),
                {error,
                    iolist_to_binary([
                        ~"the conductor, flow ",
                        integer_to_binary(Flow),
                        ~", started but its thread could not be opened: ",
                        Why
                    ])}
        end
    else
        {error, Reason} -> {error, Reason}
    end;
start(_) ->
    {error, ~"a goal is a JSON object"}.

-doc """
Wakes the conductors whose review is due (ADR 0012). Run on the fleet's
poll; a wake missed while this machine slept is made once when it is back.
""".
-spec wake() -> ok.
wake() ->
    Now = erlang:system_time(millisecond),
    _ = [
        kanpan_deck:review(Id, review())
     || {Id, W, Since} <- kanpan_deck:wakes(), due(W, Since, Now)
    ],
    ok.

-doc """
Whether a goal with wake `W` (`HH:MM`, local time), last woken or opened at
`Since`, is due at `Now`: today's wake time has passed, and nothing has
happened since it.
""".
-spec due(binary(), integer(), integer()) -> boolean().
due(W, Since, Now) ->
    case kanpan_thread:wake(W) of
        {ok, {H, M}} ->
            {Today, _} = calendar:system_time_to_local_time(Now, millisecond),
            case calendar:local_time_to_universal_time_dst({Today, {H, M, 0}}) of
                [Utc | _] ->
                    At = (calendar:datetime_to_gregorian_seconds(Utc) - ?EPOCH) * 1000,
                    Now >= At andalso Since < At;
                [] ->
                    false
            end;
        error ->
            false
    end.

-doc "What a conductor is woken with: fixed by kanpan, no agent's words in it.".
-spec review() -> binary().
review() ->
    ~"""
    Your scheduled review, at the time the operator set for this goal.

    As this goal's steward: read the charter (docs/steward.md, if the
    repository has one), the atlas page for the repository, the open issues
    and pull requests, CI, and how the flows you started have gone since your
    last review. Then either propose the next piece of work, or say in this
    thread that nothing is needed now, and why.

    On Mondays, also write the weekly review in this thread: what shipped,
    what you learned, what you propose next, and what you need from the
    operator. Keep it short; it is read on a phone.
    """.

-doc "The first message of a goal: the operator's text, or the title, then what done means.".
-spec text(dynamic(), dynamic(), dynamic()) -> dynamic().
text(Title, Goal, Text) when is_binary(Goal) ->
    Lead =
        case Text of
            T when is_binary(T) -> string:trim(T);
            _ -> Title
        end,
    Done = [~"Done when: ", Goal],
    case Lead of
        L when is_binary(L), L =/= <<>> -> iolist_to_binary([L, ~"\n\n", Done]);
        _ -> iolist_to_binary(Done)
    end;
text(_, _, _) ->
    null.

dir(Dir) when is_binary(Dir) ->
    case kanpan_config:allowed(Dir) of
        {ok, Real} -> {ok, Real};
        error -> {error, ~"dir is not under a root kanpan may spawn in"}
    end;
dir(_) ->
    {error, ~"dir is required"}.
