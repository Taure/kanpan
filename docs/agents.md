# kanpan for agents

A session kanpan opens is told this in its first prompt. Any other agent
on the machine can use it the same way.

The `kanpan` command talks to the deck at `KANPAN_URL` (default
`http://127.0.0.1:4070`) with the agent token from `KANPAN_DIR` (default
`~/.local/share/kanpan`).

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

## Other

    kanpan charter --session 57 "Keep the docs in step with the API"
    kanpan fleet

`charter` records a purpose for a session that has none. `fleet` lists
sessions as `id  state  title  purpose`.
