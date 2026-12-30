# 5. The deck on a phone, over the mesh

Date: 2026-12-30

## Status

Accepted. Amended by ADR 0010: named agents made for the mesh count on
the remote listener.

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
  must be in 100.64.0.0/10 and on the mesh's own interface, named in the
  settings, so neither a typo nor a carrier's NAT address (also in that
  range) can put the deck on a LAN or the internet. The mesh decides which
  devices can reach the port at all.
- **A real certificate.** A browser only gives a page a service worker and
  push on a secure origin, so the listener needs a name with a certificate
  it trusts: a DNS name that resolves to the mesh address, with a
  certificate from an ACME DNS-01 challenge. Nothing needs to be reachable
  from the internet for that. TLS 1.3 only.
- **The phone is a PWA.** The deck is installed from the browser to the home
  screen, with its own icons and no browser chrome. No store, no native
  code, the same page as the desk.
- **A device token per phone, by pairing from the desk.** The operator,
  signed in on the deck at the desk (the loopback listener, with the
  operator token, not a device's), asks for a code for a named device: eight
  characters (40 bits), held in memory only, that lasts ten minutes and dies
  after one use or five wrong tries. The phone enters it on the remote page
  and gets a token of its own, kept as a hash in `devices/`. The token never
  travels through a chat or a clipboard, and the desk's link stays the
  desk's. There is no command for it: a code needs the operator's token, so
  an agent with the agent token cannot pair itself a device.
- **Devices are managed from the desk only.** A device token cannot pair
  another device or unlink one, so unlinking a lost phone ends its access.
- **Pairing shows.** Codes made, devices paired, wrong codes and unlinks are
  logged. The deck lists the paired devices with a hold to unlink, and
  `kanpan link` names the devices that stay paired after it.
- **The remote listener is the operator's only.** The agent token is
  refused there, `Host` must be the remote name and port, and a body needs
  that `https` origin. Pairing is the only request without a token, and only
  there. A request is judged by the address and port of the listener that
  took it: the remote one by its settings, loopback by its address, and any
  other listener is refused, so a listener kanpan no longer knows as remote
  never falls back to the loopback rules.
- **No crash details on the wire.** The deck runs with Nova's production
  error pages, without stacktraces or crash reasons.
- **Web Push, end to end.** When a card opens, the deck sends each
  subscribed browser a push, encrypted for that browser (RFC 8291) and
  signed with the deck's VAPID key (RFC 8292). The push service (Apple,
  Google, Mozilla, Microsoft) relays bytes it cannot read. Subscriptions are
  accepted only for those services, so a token holder cannot point the
  deck's requests at another host.
- **A push says how many, not what.** The payload is a count. No agent text
  reaches a lock screen, the OS notification history or a push service.
  Opening the notification opens the deck; nothing is decided from the
  notification itself. A device gets at most one push a minute, so an agent
  that opens card after card cannot make a phone buzz on end.

## Consequences

The phone reaches the deck only while the mesh is up on both ends; the
deck sees nothing of the mesh's own access rules, so those belong in the
mesh's policy (phone to this machine, this port only).

The certificate must be renewed. kanpan clears its certificate cache daily,
so a renewed file is used without a restart.

A device token has the operator's rights, so a lost phone is a lost
operator token until it is unlinked. A new `kanpan link` does not unlink
devices.

As ADR 0002 says, an agent that runs unsandboxed as the operator's user can
do whatever the user can, here write a device hash into `devices/` itself.
The device list on the deck is where that shows. The passkey of ADR 0002's phase 2
would make a stolen token alone useless; until then the phone's own lock is
the guard.

The DNS name and the mesh address are public in DNS. Neither gives access:
the address is reachable only from inside the mesh.
