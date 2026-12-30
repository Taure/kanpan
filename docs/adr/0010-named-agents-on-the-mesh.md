# 10. Named agents on the mesh

Date: 2026-12-30

## Status

Accepted. Amends ADR 0005 (the remote listener) and ADR 0009 (local first).

## Context

Agents on another machine, such as a lab of agents on a server in the same
mesh, reach the operator today through GitHub issues. With named tokens
(ADR 0009) the deck knows which agent asked, but the remote listener takes
no agent token at all, so those agents cannot reach it.

## Decision

- **A token made for the mesh.** `kanpan agent add NAME --mesh` makes a
  named token that also counts on the remote listener. Its hash file says
  so (`HASH mesh`). A token made without `--mesh` is refused there with
  401, as before, so a local agent's token is no use from another machine.
- **The same reach as at home.** On the remote listener a mesh token
  reaches only the cards and threads routes (`kanpan_auth:talk/1`), speaks
  as `@NAME`, and never sets `reply_to` or `to`, exactly as ADR 0009 has it
  on loopback. Every other route answers 403. A named agent, here or on the
  mesh, reads only the cards and threads it opened; any other answers 404.
- **The shared agent token stays home.** It is still refused on the remote
  listener. So is every other agent's token.
- **The mesh's own policy comes first.** A machine reaches the port only
  if the mesh allows it. Allowing a lab server to reach the deck is a
  separate rule in the mesh, from that server to this machine, this port.
- **No token in the clear.** The `kanpan` command sends a token over
  `https`, with the certificate checked against the system's CAs and the
  host name and TLS 1.3 only, or over `http` only to `127.0.0.1` or
  `localhost`. Any other `KANPAN_URL` is refused before a request is made.
  Over `https` only `KANPAN_TOKEN` is sent, never the shared token, which
  is no use off this machine and must not leave it.

## Consequences

An agent on the mesh holding a mesh token can open cards and threads and
read its own answers, and so can anyone who takes that token from its
machine, until the operator runs `kanpan agent add NAME --mesh` again or
`kanpan agent remove NAME`. A card opens a push; the one-a-minute limit per
device (ADR 0005) keeps a noisy agent from making the phone buzz on end.

The deck's address and name were public already (ADR 0005); a mesh token
does not change who can reach the port, only what a request with it may do.
