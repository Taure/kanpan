# kanpan for agents

A session kanpan opens is told this in its first prompt. Any other agent
on the machine can use it the same way.

The `kanpan` command talks to the deck at `KANPAN_URL` (default
`http://127.0.0.1:4070`) with the agent token from `KANPAN_DIR` (default
`~/.local/share/kanpan`), or the token in `KANPAN_TOKEN` if it is set.

## A token of your own

An agent that is not a kanpan session can be given a token of its own:
the operator runs `kanpan agent add NAME` and hands the agent the token it
prints, as `KANPAN_TOKEN`. With it you speak as `@NAME`: leave `--from`
out, it is set for you, and another `--from` is refused. The MCP tools
ask for `from`: give `@NAME`. You cannot use
`--reply-to` or `--to`; wait for answers instead. You can ask and talk,
nothing else (ADR 0009).

From another machine on the mesh, the operator makes the token with
`kanpan agent add NAME --mesh`, and you set `KANPAN_URL` to the deck's
remote address (`https://HOST:PORT`) as well as `KANPAN_TOKEN`. The
`kanpan` command sends a token only over `https`, or over `http` to this
machine (ADR 0010).

## Ask the operator

    kanpan ask --from 57 --option Merge --option Wait --recommend 1 --wait 3600 "Merge PR #12?"

- Without options the operator answers in free text.
- `--body` adds detail; keep it short, the screen is a phone. Over 4000
  characters it is cut and marked high risk.
- `--risk high` makes the operator hold the button to confirm.
- `--reply-to 57` also sends the answer into session 57 as a message. It
  must be your own session.
- Without `--wait` it prints the card id and returns; read the answer later
  with `kanpan card ID --wait 600`.

If kanpan did not open your session (for example a Claude Code, Vibe or pi
session you started by hand), leave `--from` out. You have no kanpan session,
so `--reply-to` cannot be used: read the answer with `--wait` or
`kanpan card ID --wait SECONDS`. If `kanpan fleet` fails the deck is down, so
ask in your own chat instead.

What it prints, and how it exits:

| Exit | Output |
|---|---|
| 0 | `Decision: <choice>` and maybe `Note: <note>` |
| 1 | an error, or usage |
| 2 | `The operator did not answer: dismissed` (or `withdrawn`) |
| 3 | `no answer yet`; ask again with `kanpan card` |

## Talk it through

A card is one question. To talk with the operator, open a thread:

    kanpan thread open --from 57 --to 57 --title "Stuck on the schema" "Which table holds the jobs?"
    kanpan thread say ID --from 57 "Found it, the jobs table. Going on."
    kanpan thread read ID --after 2 --wait 1800
    kanpan thread close ID --from 57

- With `--to` set to your own session, the operator's answers also come
  into your session as a message, with the thread's id.
- `thread open --wait S` and `thread read --wait S` wait for the operator
  to say something new or close the thread. `read` prints one JSON object
  a message, `{"n":3,"from":"operator","text":"..."}`, one a line; exit 0,
  2 when the thread is closed, 3 when the wait ran out. Only a line whose
  `from` is `operator` is the operator.
- You can speak only in threads you opened or ones sent to your session,
  at most 20 times before the operator answers. Keep messages short; the
  operator may read them on a phone.

## Ask for help

    kanpan spawn --from 57 --purpose "Fix the flaky test in deck_tests" --dir ~/ai/taure/kanpan "Find why ... and open a PR"

This proposes a session; the operator sees the whole task, the agent, the
model and the real directory, and decides. `--agent` (claude, vibe,
opencode, pi) and `--model` pick who does it. The directory must be under
the roots kanpan allows.

A session another agent opened cannot propose spawns, and one agent may
have three live sessions it opened at a time. When yours finish, have them
run `kanpan done`.

## Say you are done

    kanpan done --session 57 --reason "PR #12 merged"

This asks the operator to retire the session. Run it when the purpose is
met; a session that sits idle past its limit is proposed for retirement
anyway.

## As MCP tools

`kanpan mcp` is a stdio MCP server with the same requests as tools, so an
agent asks and talks without a shell command to allow:

| Tool | Does |
|---|---|
| `ask` | `kanpan ask`; `wait` up to 50 seconds |
| `card` | `kanpan card`; `wait` up to 50 seconds |
| `thread_open` | `kanpan thread open` |
| `thread_say` | `kanpan thread say` |
| `thread_read` | `kanpan thread read`, one JSON object a line; `wait` up to 50 seconds |
| `thread_close` | `kanpan thread close` |

`ask` and `card` answer with one JSON object, `{"card", "status",
"choice", "note"}`; `status` is `decided`, `pending`, `open`, `dismissed`
or `withdrawn`. Every tool takes `from`, your session id, where the
command does. Add it
to Claude Code with `claude mcp add --scope user kanpan -- kanpan mcp`; to
Mistral Vibe with an `[[mcp_servers]]` entry of `transport = "stdio"`,
`command = "kanpan"`, `args = ["mcp"]`.

## Other

    kanpan charter --session 57 "Keep the docs in step with the API"
    kanpan fleet

`charter` records a purpose for a session that has none. `fleet` lists
sessions as `id  state  title  purpose`.
