# 9. Named agent tokens

Date: 2026-12-30

## Status

Accepted. Amended by ADR 0010: a token made with `--mesh` also counts on
the remote listener.

## Context

Every agent shares one agent token and says who it is with `from`. That is
enough for sessions kanpan opens, since kanpan checks a session id against
the fleet. It is not enough for an agent that is not a kanpan session, such
as a lab of agents on another machine or a long-lived reviewer: anything
holding the shared token can write `from: "lab"`, and the operator cannot
tell which agent asked.

The agents that most want to talk to the operator outside a session are the
ones the operator wants to know for sure.

## Decision

- **A token of its own.** `kanpan agent add NAME` makes a token for an
  agent and prints it once. Only its SHA-256 is kept, in `agents/NAME.sha256`
  in kanpan's directory, as for devices. `kanpan agent add` again replaces
  it; `kanpan agent remove NAME` ends it; `kanpan agents` lists the names.
- **The token names the agent.** A request with a named token speaks as
  `@NAME`: kanpan sets `from` to it, and refuses a body that gives another
  `from` with 403. Only a named token can write a `from` that starts with
  `@`, so the deck's `@lab` is the lab and no look-alike.
- **No session, no reach into one.** A named agent may not set `reply_to`
  on a card or `to` on a thread: it has no kanpan session, and those send
  the operator's words into one. It reads answers with `kanpan card --wait`
  and `kanpan thread read --wait`.
- **Asks and talks, nothing else.** The cards and threads routes are their
  own route group, guarded by `kanpan_auth:talk/1`; every other route's
  guard refuses a named token. The route Nova matched decides, not the
  path as written, so `..` in a path reaches nothing more. Not the state,
  the fleet, spawns, goals or devices; picks and the other card actions stay
  the operator's.
- **A name is the agent's.** An agent with the shared token may not write a
  `from` that starts with `@`, nor one that is a registered name in any
  case (403).
- **Names.** 1 to 48 of `a-z`, `0-9`, `.`, `_` and `-`, starting with a
  letter, so a name never reads as a session id, a flag or a path, and never
  `operator`.
- **Local first.** The remote listener still takes no agent token, named or
  not (ADR 0005). An agent on another machine reaches the deck only through
  something running on this one, until a later decision says otherwise.
- **How an agent gives it.** The `kanpan` command and `kanpan mcp` use
  `KANPAN_TOKEN` when it holds a 43-character token, and the shared token
  in kanpan's directory otherwise.

## Consequences

The operator can trust the name on a card or message from a named agent as
far as the token is kept: a leaked token speaks as that agent until it is
replaced or removed.

As ADR 0002 says, an agent that runs unsandboxed as the operator's user can
read the shared token and write a hash into `agents/` itself. Named tokens
do not change that; they make identity hold for agents that are kept away
from kanpan's directory, which is where they matter.

A named agent cannot use `reply_to` or `to`, so it cannot be woken by the
operator's answer; it waits. That is the price of not tying it to a session.
