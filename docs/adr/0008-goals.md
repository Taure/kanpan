# 8. Goals: a thread with a conductor under it

Date: 2026-12-30

## Status

Accepted.

## Context

The operator approves flows one gate at a time and talks to agents in
threads (ADR 0007), but nothing ties the flows to what they are for. A
shikisha conductor already turns talk into proposals, and its proposals
start flows, and a flow now names the conductor whose proposal started
it (`parent`, the last field of `shikisha flows`). The operator
should say what is wanted and what done means, then follow the talk and
the work in one place.

## Decision

A goal is a thread of the operator's with a `goal`: what done means.

- Only the operator opens one, with `POST /api/goals`: a title, what done
  means, a directory under the roots (resolved with links followed, as a
  spawn's is), and optional text. Everything is checked before kanpan runs
  `shikisha conduct DIR`, with no task: the conductor's first message is
  the thread's. The thread's `flow` is the conductor's flow.
- The thread goes to the session `shikisha flows` names for its own
  conductor: a flow of kind `conduct` with the goal's flow id and the
  goal's directory (`dir`, kept in the thread). The fleet records it as
  `thread.routed` once, for an open goal that goes nowhere yet, and what
  the operator wrote so far is sent there. It never moves after: shikisha
  may give a flow's id to another flow after a restart.
- An operator's message the deck stopped before it knew was delivered is
  sent again when it starts: at least once, as a card's answer is.
- `goal` and `dir` come only from `POST /api/goals`; `POST /api/threads`
  refuses them.
- The conductor answers in the thread as any agent does, naming its
  session. Nothing it writes reaches a session (ADR 0007).
- The goal's view lists the conductor's flow and every flow whose `parent`
  is it, with state, cost and pull request, from the fleet's last read.

## Consequences

- Talk about the work and the work itself sit together; the operator
  steers the conductor and decides at the gates as before.
- `to` of a goal comes from shikisha, never from a request, so an agent
  cannot route the operator's words to another session through a goal.
- A conductor answers through `kanpan thread say`, a shell command its
  agent may ask the operator to allow. An MCP server for kanpan, so that
  any agent asks and talks without a shell, is the next step.
- Done is the operator's call: kanpan does not judge it. Closing the
  thread ends the goal; the conductor's session is retired as any other.
