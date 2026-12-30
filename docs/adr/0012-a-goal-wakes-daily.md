# 12. A goal's conductor wakes daily

Date: 2026-12-30

## Status

Accepted.

## Context

A goal's conductor (ADR 0008) acts only when the operator writes to it. To
let a product move along without the operator starting every step, its
conductor should look at the product on its own each day: read the charter
and the state of the repository, propose the next piece of work, and say
what it needs. A shikisha conductor proposes and never starts work itself,
and its proposals still stop at a gate the operator or a standing order
passes, so waking it hands it no new power.

## Decision

- A goal may have a `wake`: a time of day, `HH:MM` on this machine's clock.
  Only the operator sets it, with `POST /api/goals`, and only on a goal.
  It is kept in the goal's `thread.opened`.
- On each poll the fleet asks the deck for open goals with a wake whose
  conductor has a session. A goal is due when today's wake time has passed
  and nothing has happened since: neither the last wake nor the goal's
  opening is later than it. A wake missed while the machine slept is made
  once when it is back; a goal opened after today's time waits for
  tomorrow.
- A wake is a message in the thread with the operator's name, since the
  operator set it, and a `wake` mark in its `thread.said`. Its text is
  fixed in `kanpan_goal:review/0`: it holds no agent's words. It goes to
  the conductor's session as the operator's messages do, at least once.
  The thread keeps when it last woke (`woke`).

## Consequences

- A goal with a wake is a standing steward of its directory: daily it
  reviews and proposes, and once a week it writes a review in the thread.
  What it proposes still reaches the operator as a gate.
- A wake counts as the operator speaking, so the conductor may say up to
  20 things a day in the thread without an answer.
- A conductor's session that ends ends the wakes too: a wake needs the
  goal's `to`, which is set once. A new goal starts a new conductor.
- The review text names `docs/steward.md` as the charter a repository may
  keep for its steward, and the atlas of the repositories under the roots.
