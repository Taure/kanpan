# 13. A gate card shows what it decides

Date: 2026-12-30

## Status

Accepted.

## Context

A flow at its gate became a card that said only its kind, its reason, its
branch and its cost. The conductor's card asked the operator to "read it in
the console". To judge a proposal, a plan or a pull request the operator had
to leave the deck, find the flow's directory and read its files, which on
the phone was not possible at all. Decisions came in without what they were
about, while the work behind them sat in a thread or a file elsewhere.

`shikisha flow show ID NAME`, a command for scripts, prints a file a flow
has read or written: `proposal.md`, `plan-N.md`, `report-N.md`,
`review-N.md`, `checks-N.md`, `merge-N.md`.

## Decision

- A gate card's body carries the flow's own files for the round at the
  gate, read with `shikisha flow show` through `kanpan_shikisha`: a
  conductor's proposal; the reviewer's verdict and review, then the plan or
  the report; at a landing gate also the checks, counted, and the reason a
  merge failed. Each has a share of the card and says how many bytes it
  leaves out. Which files, and their shares, are fixed in `kanpan_gate`.
- The card names those files in `files`, and the operator reads one whole
  with `GET /api/flows/:id/files/:name`. The name must be one
  `kanpan_gate:name/1` makes; the flow id is an integer. Agents may not.
- The card names its pull request in `link`, a GitHub pull request URL and
  nothing else, and the screen makes it a link.
- A card from a flow a goal's conductor started, or from the conductor
  itself, names the goal's thread in `thread`. The goal's thread lists the
  cards waiting from its flows, and its row counts them.
- `link`, `thread` and `files` are kanpan's, like `act` and `key`: an
  agent's card loses them.

## Consequences

- A decision arrives with what it decides on, on the deck and on the phone.
- A flow file is agent text. It reaches the screen only as text, never as
  markup, and never reaches the log.
- A gate card costs up to four more `shikisha` calls, once, when it opens.
