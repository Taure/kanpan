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

- An act is journaled as started before it runs. After a restart, an act
  that started and never reported runs again, except a spawn: that is
  marked "may have spawned" for the operator to check, so a crash never
  opens a second session. Replies, permission answers and gate moves may
  arrive twice.
- When the deck starts with a journal over `compact_at` (16 MB), it copies
  the journal to `journal-<ms>.jsonl` as an archive and rewrites it with
  only the events that still shape the state (`kanpan_state:essential/2`),
  numbered afresh. It keeps the result only if replaying it gives exactly
  the state the whole journal gave. The archive keeps the audit trail;
  nothing reads it. A journal is still refused above 256 MB, so a deck that
  never restarts would need compaction while it runs.
- The cluster side, where Postgres is already there, may move to tsuzuki.
