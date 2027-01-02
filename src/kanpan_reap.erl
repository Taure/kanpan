-module(kanpan_reap).
-moduledoc """
The closure contract (ADR 0014), pure. The reaper may close an idle session
without asking only when every clause here holds and the directory is clean
(`kanpan_git:clean/1`, which the caller runs only after this function says
yes, so git runs last). Anything else still gets a card.

Auto retirement being on (`kanpan_config:auto_retire/0`) is the caller's
gate, not a key here: this function is the rest of the contract.
""".

-export([closable/1]).

-doc """
Whether the contract holds for one candidate. `orphan` says the charter's
parent session is gone; `idle_ms` is how long the session has been idle and
`grace_ms` the orphan grace it must past; `charter` is `undefined` when none
was recorded; `children` counts live sessions whose charter names this one
as parent; `request` and `thread` say something waits on it (a permission
request, an open thread addressed to it). A key missing or of the wrong kind
fails closed.
""".
-spec closable(#{
    orphan => boolean(),
    idle_ms => integer(),
    grace_ms => non_neg_integer(),
    charter => map() | undefined,
    children => non_neg_integer(),
    request => boolean(),
    thread => boolean()
}) -> boolean().
closable(#{
    orphan := true,
    idle_ms := Idle,
    grace_ms := Grace,
    charter := #{purpose := Purpose},
    children := 0,
    request := false,
    thread := false
}) when Idle > Grace, is_binary(Purpose), byte_size(Purpose) > 0 ->
    true;
closable(_) ->
    false.
