# 14. A tree, and a closure contract

Date: 2027-01-02

## Status

Accepted. Supersedes the last rule of ADR 0004 ("the reaper only asks"):
the reaper may now close a session itself, but only when a mechanical
contract proves it safe. Everything else still gets a card.

## Context

The fleet is a tree, but kanpan showed it as a plane list. A conductor
opens flows, flows open sessions, sessions open sessions (their charters
name the parent). When a session sat idle, nothing said what it was for or
whose it was, so retiring one always meant asking the operator, even when
the answer was mechanically obvious: an orphaned helper, idle past its
grace, with a purpose recorded, no children, nothing waiting on it, and a
clean directory.

ADR 0004 chose "the reaper only asks" because closing the wrong session
loses uncommitted work. The research note `docs/research/on-the-run.md`
(section 6) already sketched the way out: state instead of idle, and
auto cases with a human answer only for what a machine cannot prove.

## Decision

- The tree is first class. Charters already carry `parent`; flows carry
  `parent`; the Fleet tab nests sessions under the session that opened
  them, the way it already nests flows under flows and sessions under
  flows. A session whose parent is gone shows as an orphan.
- The reaper may close a session without a card only when every clause of
  the closure contract holds (`kanpan_reap:closable/1`, pure; the
  directory clause is `kanpan_git:clean/1`, run last so git runs only
  when the rest holds):
  1. auto retirement is on (`kanpan,auto_retire`, default **false**);
  2. the session is an orphan: its charter's parent is a session that is
     gone, and it has been idle past `orphan_grace`;
  3. its charter records a purpose;
  4. no live session names it as parent (it has no children);
  5. nothing waits on it: no open permission request, no open thread
     addressed to it;
  6. its directory is under an allowed root and `git status --porcelain`
     is empty. Fail closed: dirty, not a repository, outside the roots,
     or a git that fails or hangs all mean the clause does not hold.
- Closing is the same act as the operator's Retire: `shikisha close` plus
  an `agent.retired` event, now with `by: "reaper"` so the journal says
  who decided. A close that fails falls back to the card, and any card
  already open is withdrawn once the session is gone.
- Agents never close sessions. An agent's proposal stays a card; only the
  deck closes, on proof or on the operator's pick. This deviates from the
  original chat pitch ("the conductor should know if we can close it"):
  kanpan's security model (ADR 0004, on-the-run) is that agent messages
  are never approval, and that stays.
- `kept`/`until` (Keep a day, Keep a week) stays an outer filter: a kept
  session is never a candidate, card or close.
- Sessions a flow owns are never reaped, as before; a flow closes its own
  session.

## Consequences

- `auto_retire` ships off. It is turned on per deployment once
  `kanpan_stats` shows the reaper's cards are mostly provably closable
  orphans, the way standing orders rolled out.
- A session the operator spawned directly (charter parent `operator`) is
  never auto-closed; on-the-run's "needs a human answer" list keeps that
  case human.
- Closing is not undoable inside kanpan: `shikisha close` closes the
  session for good, as `x` does in the console. The contract's clean
  directory clause is what makes that acceptable; uncommitted work is
  the case a machine cannot prove safe.
- Deferred, as follow-ups to the research note: `waiting_on` state
  instead of inferred idle, an undo grace on auto-closes, a handoff
  checkpoint before closing, a machine-checkable `done_when`, and
  per-kind rollout of auto retirement.
