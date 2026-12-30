# 5. The deck on a phone, over the mesh

Date: 2026-12-30

## Status

Accepted.

## Context

The deck listens on 127.0.0.1. Cards wait while the operator is away from
the desk, and the agents wait with them. The operator wants the deck on a
phone, and to be told when a card opens, without putting the deck on the
internet and without a store app.

Chat apps were considered. Signal has no bot API; a bridge needs signal-cli
and a second phone number, and an answer typed in a chat is a weaker check
than a pick on the deck. ntfy and similar services see every message.

## Decision

- **The mesh is the network.** A second listener, TLS only, binds the
  address a mesh such as NetBird or Tailscale gives the machine. The address
  must be in 100.64.0.0/10, so a typo cannot put the deck on a LAN or the
  internet. The mesh decides which devices can reach the port at all.
- **A real certificate.** A browser only gives a page a service worker and
  push on a secure origin, so the listener needs a name with a certificate
  it trusts: a DNS name that resolves to the mesh address, with a
  certificate from an ACME DNS-01 challenge. Nothing needs to be reachable
  from the internet for that. TLS 1.3 only.
- **The phone is a PWA.** The deck is installed from the browser to the home
  screen, with its own icons and no browser chrome. No store, no native
  code, the same page as the desk.
- **A device token per phone, by pairing.** `kanpan pair NAME` leaves a
  code of eight characters (40 bits), kept as a hash, that lasts ten minutes
  and dies after one use or five wrong tries. The phone enters it on the
  remote page and gets a token of its own, kept as a hash in `devices/`.
  `kanpan unlink NAME` ends it. The token never travels through a chat or a
  clipboard, and the desk's link stays the desk's.
- **The remote listener is the operator's only.** The agent token is
  refused there, `Host` must be the remote name and port, and a body needs
  that `https` origin. Pairing is the only request without a token, and only
  there.
- **Web Push, end to end.** When a card opens, the deck sends each
  subscribed browser a push, encrypted for that browser (RFC 8291) and
  signed with the deck's VAPID key (RFC 8292). The push service (Apple,
  Google, Mozilla, Microsoft) relays bytes it cannot read. Subscriptions are
  accepted only for those services, so a token holder cannot point the
  deck's requests at another host.
- **A push says how many, not what.** The payload is a count. No agent text
  reaches a lock screen, the OS notification history or a push service.
  Opening the notification opens the deck; nothing is decided from the
  notification itself.

## Consequences

The phone reaches the deck only while the mesh is up on both ends; the
deck sees nothing of the mesh's own access rules, so those belong in the
mesh's policy (phone to this machine, this port only).

The certificate must be renewed. kanpan clears its certificate cache daily,
so a renewed file is used without a restart.

A device token has the operator's rights, so a lost phone is a lost
operator token until `kanpan unlink`. The passkey of ADR 0002's phase 2
would make a stolen token alone useless; until then the phone's own lock is
the guard.

The DNS name and the mesh address are public in DNS. Neither gives access:
the address is reachable only from inside the mesh.
