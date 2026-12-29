# 1. A surface server beside shikisha

Date: 2026-12-29

## Status

Accepted.

## Context

The operator wants to answer agents and steer the fleet from places other
than a terminal: a browser now, a phone and a watch later. shikisha, which
runs the agents, has one way in by design: a unix socket guarded by file
permissions, with no TCP listener and no Erlang distribution.

An HTTP listener inside the shikisha daemon would break that rule and put
the screen's attack surface into the process that holds every agent.

## Decision

kanpan is a separate Erlang application, a Nova app, that listens on
127.0.0.1 and talks to shikisha only through the `shikisha` commands for
scripts (`ls`, `flows`, `show`, `new`, `send`, `title`, `close`, `allow`,
`deny`, `flow approve|reject|back`). It runs the program by its full path,
without a shell, with bounded output and a time limit.

kanpan polls `ls` every five seconds and `flows` every fifteen.

## Consequences

- shikisha keeps its rule; kanpan can be restarted, replaced or left out.
- Every request kanpan makes is one a script could make, so shikisha's own
  checks apply unchanged.
- Polling starts a BEAM for every read. That is cheap enough for one
  operator; a `shikisha watch` that streams events would remove it.
- A daemon with no sessions stops when a script command disconnects, so
  kanpan cannot keep an empty daemon up. kanpan shows the daemon as gone and
  a spawn fails until one runs.
