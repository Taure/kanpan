# 3. A journal and a projection

Date: 2026-12-29

## Status

Accepted.

## Context

A card that is lost loses a decision; a pick that runs twice may run an act
twice. The deck must come back after a crash as it was, including picks in
their grace period.

tsuzuki (a durable gen_statem) was considered. It stores snapshots in
Postgres through kura; kanpan runs on a laptop and should need nothing but
a directory.

## Decision

Every change is an event appended to a JSON-lines file and synced before the
state changes. The state is a pure fold of the events (`kanpan_state`). On
start the journal is replayed; grace timers are armed again from
`deliver_at`, and decided cards whose act never reported are run again.

A partial last line is cut. A bad line in the middle keeps a copy of the
file as `.bad` and the good prefix. Sequence numbers must be consecutive.

## Consequences

- Delivery is at least once. An act that crashed between doing and
  reporting runs again; for a spawn that means a second session.
- The journal grows without bound and is refused above 256 MB. Compaction
  into a snapshot is the next step before long-lived use.
- The cluster side, where Postgres is already there, may move to tsuzuki.
