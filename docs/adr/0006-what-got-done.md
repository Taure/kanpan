# 6. What got done

Date: 2026-12-30

## Status

Accepted.

## Context

Standing orders in shikisha now ship and merge small reviewed changes
without a pick. The operator no longer sees each one go by on a card, so
the deck needs to say what happened while they were away: what started,
what opened a pull request, what merged and under which order, what was
held, rejected or failed.

shikisha keeps no history of its flows that kanpan may read; `flows` lists
the flows as they stand.

## Decision

The fleet loop already reads `shikisha flows` on a timer. `kanpan_brief`
compares each read with the last and the fleet journals what moved as
`flow.*` events: `flow.started`, `flow.shipped` (a pull request appeared),
`flow.timed` (a standing order timed a merge), `flow.held` and
`flow.ended` (done, rejected or failed, with the reason and the order that
acted). The events carry no agent text: ids, states, reasons, the
directory, the pull request URL and the order's name.

`flow.*` events shape no state. Compaction keeps those within two weeks of
the journal's last event, so the brief survives it.

`GET /api/brief?since=MS` (operator only) folds them into counts and the
newest 200 items. The screen's Done tab asks for what happened since the
tab was last opened in that browser, or the last day or week.

## Consequences

- The brief is what kanpan saw, not shikisha's record. A flow that starts
  and ends between two reads shows only as started and ended in one read;
  what moved while kanpan was down is not told, since the first read after
  a start only learns where the flows stand.
- When an event cannot be journaled, the whole read is compared again at
  the next one: a write failure delays the brief and may tell an item twice,
  but loses none.
- A shikisha restart holds every resumed flow, so each shows as held.
- If shikisha grows a flow history of its own, the brief should read that
  instead and these events can go.
