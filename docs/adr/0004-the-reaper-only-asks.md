# 4. The reaper only asks

Date: 2026-12-29

## Status

Accepted.

## Context

A fleet collects sessions that have done their work or never had a clear
one, and each holds memory and context. The operator asked for agents that
can open and close other agents. Closing the wrong session loses work that
is not committed.

## Decision

- Every session kanpan opens gets a charter: its purpose and who opened it
  (the operator or an agent). Its first prompt tells it who it is, why it
  runs, how to ask, and to run `kanpan done` when finished.
- An agent can propose a spawn and propose its own retirement. Both are
  cards; the operator decides.
- The reaper looks at sessions that are idle and not owned by a flow. One
  idle beyond its limit (the charter's, or four hours) gets a card: Retire,
  Keep a day, Keep a week. It recommends Retire when no purpose is recorded.
- Nothing is closed without a pick or the operator's own retire.

## Consequences

- No silent kills, at the price of cards. Keep moves the next question a day
  or a week out.
- kanpan does not know what happened before it started, so idle time counts
  from kanpan's start.
- Not yet: budgets, deadlines, a "can spawn" flag, depth limits and a stop
  switch for all agents. `docs/research/on-the-run.md` has a proposal.
