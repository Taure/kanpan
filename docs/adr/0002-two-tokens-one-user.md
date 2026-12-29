# 2. Two tokens, one user

Date: 2026-12-29

## Status

Accepted, with a known limit.

## Context

Two kinds of caller use the API. The operator picks cards, approves gates,
spawns and retires. Agents ask questions and propose. An agent that could
pick its own card could approve its own permission request.

Agents run as the operator's OS user, in sessions shikisha starts.

## Decision

- Two bearer tokens. The agent token is a 0600 file the `kanpan` command
  reads. The operator token is kept on disk only as its SHA-256; it reaches
  the operator once, in the URL fragment of the link `kanpan link` prints,
  and lives in the browser's storage. A fragment is never sent to a server.
- Every API route checks the role. An agent cannot pick, cannot act on the
  fleet, cannot give a card an act or a key, can only have an answer
  delivered to its own session, and can set a charter only where none is.
- `kanpan link` makes a new operator token. The browser that held the old
  one is logged out, so a link the operator did not ask for shows.
- Cookies are never read; a page from another site cannot act with the
  operator's rights. The Host header must be one kanpan serves, and a
  request with a body must be JSON from the same origin.

## Consequences

The split holds against an agent that follows the API. It does not hold
against an agent that does whatever its user can: such an agent can run
`kanpan link`, run `shikisha` itself, or edit the journal. What makes the
split real is keeping agents out of kanpan's directory and the shikisha
socket: a sandbox for agent sessions, or kanpan and shikisha under a user of
their own. Until then, the permission prompts of the agent CLIs (which show
up as cards) are the guard.

All agents share one token, so an agent can name another session in `from`.
kanpan accepts a spawn proposal only from a live session id, which keeps the
spawn limits from being skipped, but one agent can still speak as another.
A token per session, handed over when kanpan opens it, fixes that.

Phase 2 replaces the operator token with a passkey (WebAuthn) and a short
session, with a fresh passkey check for kills, spawns and gates. An agent
cannot use the operator's authenticator.
