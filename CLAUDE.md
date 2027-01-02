# kanpan

The operator's deck over a shikisha fleet. A Nova app on 127.0.0.1 with a
journaled deck of cards, a fleet view read from the `shikisha` commands for
scripts, and a `kanpan` escript for agents. Decisions are in `docs/adr/`.

## Layout

- `kanpan_card`: pure. A card from untrusted JSON, from the journal, as JSON;
  the act it does once decided (a closed set); the operator's choice; the
  answer text an agent receives.
- `kanpan_state`: pure. The deck as a projection of journal events: cards,
  their queue, closed cards, charters, threads.
- `kanpan_thread`: pure. A thread (ADR 0007) from untrusted JSON, from the
  journal, as JSON; who may speak in it; the text an operator's message is
  sent into a session with.
- `kanpan_goal`: a goal (ADR 0008): checks it, opens a conductor with
  `shikisha conduct` and the operator's thread to it.
- `kanpan_journal`: the append-only JSON-lines file. Opens, cuts a partial
  last line, keeps a `.bad` copy of a file with a bad line, appends and syncs.
- `kanpan_deck`: the one process that writes the journal. Grace and undo,
  waiters, and the acts it runs in processes of their own.
- `kanpan_act`: what a decided card does, run beside the deck. The options
  of each act are fixed here.
- `kanpan_fleet`: polls `shikisha ls` and `flows`, opens and withdraws cards
  for permission requests, gates and the reaper, spawns, retires and, by the
  closure contract, closes.
- `kanpan_reap`: pure. The closure contract (ADR 0014): whether an idle
  session may close, from its charter, children, requests and threads.
- `kanpan_git`: whether a session's directory is clean, by running `git
  status --porcelain` by full path without a shell, bounded and timed.
- `kanpan_gate`: pure. What a gate card shows of its flow (ADR 0013): the
  flow files it reads, cut to their shares, the names they go by, and the
  pull request link.
- `kanpan_shikisha`: runs the `shikisha` program by full path without a
  shell, bounded and timed, and parses its lines.
- `kanpan_stats`: pure. What the operator's picks say per card kind, read
  from the journal: counts, median time to decide, how often the pick was
  the recommended one or came in under two seconds. Operator-only
  `GET /api/stats`, read when the Log tab opens, never on the live loop.
- `kanpan_brief`: pure. What moved between two reads of `shikisha flows`,
  as `flow.*` journal events, and the brief read back from them. Operator-only
  `GET /api/brief`, read when the Done tab opens.
- `kanpan_feed`: a counter screens long-poll on; they read the whole state
  again when it moves.
- `kanpan_config`: the directory, tokens, device tokens, named agent
  tokens, spawn roots, port, idle limit.
- `kanpan_auth`: Nova security callbacks: Host, content type, Origin,
  bearer token and role; stricter on the remote listener.
- `kanpan_remote`: the TLS listener on the mesh address from `remote.json`,
  and the one pairing code, in memory.
- `kanpan_push`: Web Push subscriptions and the push when a card opens.
- `kanpan_webpush`: pure. RFC 8291 encryption and the RFC 8292 VAPID header.
- `kanpan_voice`: speech to text on this machine (ADR 0011): checks the
  WAV, runs `whisper-cli` from `voice.json`, one recording at a time.
- `kanpan_api`: the HTTP API. What an agent may do is decided here by role.
- `kanpan_cli`: the `kanpan` escript.
- `kanpan_mcp`: `kanpan mcp`, an MCP server (madoguchi, stdio) whose tools
  are requests the commands make, one module per tool, `kanpan_mcp_*`.
- `priv/static`: the screen. Plain JS, no build step, nothing from a CDN.

## Rules

- kanpan reaches shikisha only through `kanpan_shikisha`, with commands of
  the closed set for scripts. Never its socket, never Erlang distribution.
- No value from an agent becomes an argument that could read as a flag: ids
  are integers, a model or title never starts with `-`, a directory starts
  with `/`, an agent is one of a fixed list. Keep `acts_test_` passing.
- An agent never picks a card, never acts on the fleet directly, never gives
  a card an act or a key, and gets an answer delivered only to its own
  session. Keep `agent_cannot_pick` passing.
- The operator sees what will run. A spawn card shows the whole task, the
  agent, the model and the real directory, or the proposal is refused. A cut
  body says how much is not shown and needs a hold to confirm.
- A spawn directory is resolved on disk with links followed before it is
  checked against the roots, and the resolved path is the one opened.
- The reaper proposes, and only closes by the contract in ADR 0014: with
  `auto_retire` on, an orphaned session past its grace, with a recorded
  purpose, no live children, no open request or thread, and a clean
  directory under an allowed root. Anything else waits for a pick or the
  operator's own retire. Agents never close sessions.
- Every state change is a journal event appended and synced first; the state
  is a pure fold of the events. A new event type goes into `kanpan_state`
  with a test, and an unknown one changes nothing.
- Text reaches the DOM only through `textContent`. No `innerHTML`.
- The operator token is never written to disk in the clear; only its
  SHA-256. `kanpan link` makes a new one. The same holds for device tokens;
  pairing codes are never written at all, and only the operator makes one.
- Nothing an agent writes in a thread is sent into a session; only the
  operator's messages are, to the thread's own `to`. Keep `talk` passing.
- Only the operator opens a goal, through `/api/goals`, and its `to` is set
  only by the fleet, once, from the session `shikisha flows` names for a
  `conduct` flow with the goal's flow id and directory. Keep `goal`
  passing.
- A gate card (ADR 0013) shows its flow's files read with
  `shikisha flow show`, by a name only `kanpan_gate:name/1` makes. Its
  `link` is a GitHub pull request and nothing else; `link`, `thread` and
  `files` are kanpan's, never an agent's. Only the operator reads a whole
  file. Keep `named_refuses_test_`, `pull_test`, `gate` and
  `agent_cannot_pick` passing.
- A goal's wake (ADR 0012) is set only by the operator, only on a goal,
  and wakes its conductor with the fixed text of `kanpan_goal:review/0`,
  as the operator's message to the goal's own `to`. Keep `wake_test` and
  `goal` passing.
- A tool of `kanpan mcp` is one request an agent's token may make, as a
  command makes it; an id goes into a path only through `kanpan_mcp:id/1`,
  and nothing but MCP reaches its stdout. Keep `tools_test` and `mcp`
  passing.
- Voice is the operator's only and stays on this machine: the recording is
  checked as 16 kHz mono PCM WAV before whisper runs, deleted after, and
  neither it nor its text reaches the journal or the log. The text goes
  into a box, never sent by itself. Keep `voice` passing.
- A push carries a count, never agent text. Push subscriptions go only to
  the browser push services in `kanpan_push`; keep `allowed_test_` passing.
- A named agent's token (ADR 0009) is kept only as a hash in `agents/`,
  sets the request's `from` to `@NAME`, which nothing else may write, never
  sets `reply_to` or `to`, and passes only `kanpan_auth:talk/1`, the guard
  of the cards and threads route group. A new route goes in the group whose
  guard fits it. Keep `named` passing.
- The remote listener binds only an address in 100.64.0.0/10 on the named
  interface, serves TLS only, and takes no agent token but a named one made
  with `--mesh` (ADR 0010), on the cards and threads routes only. The CLI
  sends a token only over https or to loopback; keep `safe_test_` passing. `kanpan_auth` judges
  a request by the listener's address: remote, loopback, or refused.

## Checks

    rebar3 fmt --check && rebar3 xref && rebar3 eunit && rebar3 ct
    rebar3 dialyzer
    elp eqwalize-all && elp lint
    node test/ui_check.mjs

CT starts kanpan on port 4079 with a fake `shikisha` script; it never
touches a real daemon.
