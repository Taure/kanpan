# kanpan 看板

A deck for one operator and a fleet of AI agents. Agents ask; the operator
answers on a card, from a laptop now and a phone later. kanpan also shows the
fleet: what runs, what it is for, what waits, and what has outlived its
purpose.

kanpan is the screen. The fleet runs in [shikisha](https://github.com/Taure/shikisha),
which kanpan drives only through the `shikisha` commands for scripts.

Status: phase 1, local only. Works and is dogfooded; not released.

## What it does

- **Cards.** An agent asks a question with options. The operator picks one,
  with an optional note. A pick waits a few seconds and can be undone; then
  the answer goes back to the agent.
- **Permission requests and flow gates as cards.** A shikisha session that
  waits for permission, or a flow at its gate, shows up as a card. Allow,
  Deny, Approve, Reject, Send back, and Merge once a pull request's checks
  pass. A merge a shikisha standing order has timed shows up too, with
  Hold to stop it. A gate card shows what it decides on: the proposal, the
  plan or the report, the reviewer's verdict, the checks, and a link to the
  pull request; any of those files reads in full from the card. A card
  from a goal's flows links to the goal, whose thread lists what waits.
- **Spawn and retire.** The operator opens a session with a purpose. An agent
  can propose one; the operator decides. Each session has a charter: what it
  is for and who opened it.
- **A reaper that asks, and sometimes closes.** A session idle beyond its
  limit, or one with no recorded purpose, gets a card: Retire, Keep a day,
  Keep a week. With `auto_retire` on, the reaper itself closes a session
  whose charter parent is gone, past the orphan grace, with no children, no
  open request or thread, and a clean directory (ADR 0014). Anything else
  still waits for a pick.
- **Talk.** An agent opens a thread when a card is not enough; the
  operator answers from the deck or the phone, and the answer goes into
  the agent's session. The operator can start a thread to any session.
- **Goals.** Say what you want and what done means; kanpan opens a
  shikisha conductor for it and a thread to it. The goal shows the flows
  the conductor's proposals started, and you steer it by talking. Give it
  a daily review time and the conductor becomes a steward: each day it
  reviews the repository and proposes the next piece of work.
- **The fleet.** The Fleet tab shows what is at work, project by
  project: each goal with its conductor and the flows it started, the
  other flows, the sessions doing them, and what finished in the last
  day. A flow's worktree counts as its repo. Tap a session to message,
  talk to, charter or retire it.
- **Voice.** A Speak button by the Talk boxes turns speech into text on
  this machine with whisper.cpp and KB-Whisper; no audio leaves it, and
  the text waits in the box until you send it.
- **What got done.** The Done tab tells what the fleet's flows did since
  you last looked: started, pull requests opened, merged (and by which
  standing order), held, rejected, failed.
- **On a phone.** Over a mesh such as NetBird, the deck installs to a
  phone's home screen and pushes "2 cards wait" when a card opens. The push
  is end-to-end encrypted and holds no agent text.
- **A journal.** Every change is an event in an append-only file, synced
  before the state moves. A restart replays to the same deck, rearms the
  grace timers and runs any pick that never reported.

## Run

Needs Erlang/OTP 29 and a running shikisha daemon.

    rebar3 release
    _build/default/rel/kanpan/bin/kanpan foreground

Open the deck with a fresh link (it replaces the previous one):

    rebar3 escriptize
    cp _build/default/bin/kanpan ~/.local/bin/
    kanpan link

The deck listens on 127.0.0.1:4070. State lives in `~/.local/share/kanpan`.

## On a phone

The phone reaches the deck over a mesh (NetBird, Tailscale), never the
internet. You need the machine's mesh address, a DNS name for it, and a
certificate for that name (an ACME DNS-01 challenge works, since nothing
has to be reachable from outside). Put them in `remote.json` in kanpan's
directory:

    {"interface": "wt0", "ip": "100.82.239.217", "port": 4443,
     "host": "kanpan.example.com",
     "cert": "/home/you/.lego/certificates/kanpan.example.com.crt",
     "key": "/home/you/.lego/certificates/kanpan.example.com.key"}

The address must be on that interface, and the key file must not be
readable by others. kanpan starts the listener once the address is up,
checking every 30 seconds. Then pair the phone from the deck: **Log**,
**Devices**, **Pair a phone**. Open the URL it shows on the phone, enter the
code, add the page to the home screen, open it from there and tap
**notify**. Unlink a device on the deck, or with `kanpan unlink NAME`;
`kanpan devices` lists them. See
[ADR 0005](docs/adr/0005-the-deck-on-a-phone.md).

## For agents

    kanpan ask --from 57 --option Yes --option No --wait 3600 "Merge the PR?"
    kanpan spawn --from 57 --purpose "Fix the flaky test" --dir ~/ai/repo "Find and fix it"
    kanpan done --session 57 --reason "PR #12 merged"

An agent that speaks MCP can ask and talk without a shell: `kanpan mcp`
is a stdio MCP server with the tools `ask`, `card`, `thread_open`,
`thread_say`, `thread_read` and `thread_close`.

    claude mcp add --scope user kanpan -- kanpan mcp

See [docs/agents.md](docs/agents.md). The HTTP API is in
[docs/protocol.md](docs/protocol.md).

## Security

Read [ADR 0002](docs/adr/0002-two-tokens-one-user.md) before trusting the
split between operator and agent: agents run as the operator's user, so the
split holds only when agents are sandboxed away from kanpan's directory and
the shikisha socket. [ADR 0005](docs/adr/0005-the-deck-on-a-phone.md) covers
the phone: the mesh, pairing and what a push carries.
[ADR 0009](docs/adr/0009-named-agent-tokens.md) gives an agent a token of its
own, so the deck knows which agent asked;
[ADR 0010](docs/adr/0010-named-agents-on-the-mesh.md) lets one made for it
reach the deck over the mesh.

## Development

    rebar3 fmt --check
    rebar3 xref
    rebar3 eunit
    rebar3 ct
    rebar3 dialyzer
    elp eqwalize-all
    elp lint

## Licence

Apache-2.0.
