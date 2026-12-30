# kanpan HTTP API, v0

Not stable. Everything is JSON over HTTP on 127.0.0.1:4070, under `/api`.

## Every request

- `Authorization: Bearer <token>`. The operator token comes from
  `kanpan link`; the agent token is the file `agent.token` in kanpan's
  directory. A missing or wrong token gets 401.
- `Host` must be one kanpan serves (`127.0.0.1:<port>`, `localhost:<port>`,
  plus any in the `hosts` setting), or 421.
- A request with a body must be `Content-Type: application/json` (else 415)
  and, if it carries `Origin`, from the same origin as `Host` (else 401).
  Bodies are JSON objects up to 64 KB (else 413).
- Errors are `{"error": "<text>"}`. A route that is the operator's answers
  an agent with 403.
- On the remote listener (`remote.json`, ADR 0005) the only `Host` is the
  remote `host:port`, an `Origin` must be `https://host:port`, and only the
  operator's and devices' tokens count.

## Cards

A card:

    {"id": "...", "from": "57", "kind": "question", "title": "Merge the PR?",
     "body": "...", "options": ["Yes", "No"], "recommend": 1, "dissent": [],
     "risk": "normal", "status": "open", "choice": null, "note": "",
     "deliver_at": null, "delivery": null, "key": null,
     "act": {"type": "reply", "session": 57}, "created": 1767052800000}

`status` is one of `open`, `pending` (picked, in its grace period),
`decided`, `dismissed`, `withdrawn` (kanpan closed it because what it asked
about went away). `later` keeps a card open and moves it to the back.

| Method | Path | Who | What |
|---|---|---|---|
| POST | `/cards` | both | Ask. Body: `title` (required, one line), `options` (up to 6; none means free text), `body`, `recommend` (1-based), `risk` (`normal` or `high`), `kind`, `from`, `reply_to` (must equal `from`). 201 with the card. |
| GET | `/cards/:id` | both | The card. `?wait=S` waits up to 55 s for it to leave `open`/`pending`. |
| POST | `/cards/:id/pick` | operator | Body: `choice` (an option's text, its number, or free text when there are no options), `note`. The card goes `pending` for the grace period, then `decided`, then its act runs. |
| POST | `/cards/:id/undo` | operator | Back to `open` while `pending`. |
| POST | `/cards/:id/later` | operator | To the back of the queue. |
| POST | `/cards/:id/dismiss` | operator | Closed without an answer. |

An agent cannot set `act` or `key`; the cards kanpan opens itself
(permission requests, gates, spawns, retirements) carry one, and picking
them does the act:

| act | options |
|---|---|
| `reply` | the card's own; the answer is sent to the session |
| `allow` | Allow, Deny |
| `gate` | Approve, Reject, Send back (the note is the reason); at a gate whose checks passed, reported none or whose merge failed: Merge, Reject, Send back; for a merge a standing order has timed: Let it merge, Hold |
| `spawn` | Spawn, Refuse |
| `retire` | Retire, Keep a day, Keep a week |

## Screen

| Method | Path | Who | What |
|---|---|---|---|
| GET | `/state` | operator | `{"version", "deck", "fleet"}`: the whole state. |
| GET | `/wait?since=V&ms=M` | operator | Returns `{"version"}` when it passes `V`, or after `M` ms (at most 55 s). Read `/state` again when it moves. |
| GET | `/brief?since=MS` | operator | What flows did since `MS` (Unix ms, default 0): `{"since", "counts", "items"}`. `counts` has `started`, `shipped`, `merged`, `by_order`, `held`, `rejected`, `failed`; `items` are the newest 200, each with `what` (`started`, `shipped`, `timed`, `held`, `ended`), `at`, `flow`, `kind`, `dir`, and as they apply `pr`, `order`, `state`, `reason`, `until`. |

## Push and pairing

| Method | Path | Who | What |
|---|---|---|---|
| GET | `/push/key` | operator | `{"key"}`: the VAPID public key to subscribe with, base64url. |
| POST | `/push` | operator | Body: `PushSubscription.toJSON()`. Only Apple, Google, Mozilla and Microsoft push services; at most eight. |
| DELETE | `/push` | operator | Body: `{"endpoint"}`. |
| POST | `/push/test` | operator | Push the current count now. |
| GET | `/devices` | operator | `{"devices", "url"}`: paired devices, and the remote URL or null. |
| POST | `/devices` | desk | Body: `{"name"}`. A pairing code for it: `{"url", "code"}`, 201. |
| DELETE | `/devices/:name` | desk | Unlink: the device's token stops working. |
| POST | `/pair` (not under `/api`) | no token, remote listener only | Body: `{"code"}`. Answers `{"device", "token"}`, or 403. |

A push payload is `{"open": N}`, encrypted for the subscription. "desk" is
the operator token on the loopback listener: a device token cannot pair or
unlink devices, so unlinking a lost phone ends its access.

## Fleet

| Method | Path | Who | What |
|---|---|---|---|
| GET | `/fleet` | both | `{"sessions", "flows", "error", "at"}`. A session has `id`, `state`, `title`, `agent`, `dir`, `charter` (`purpose`, `parent`, `idle`, `until`) and `idle` seconds. |
| POST | `/fleet/spawn` | operator | Body: `agent` (claude, vibe, opencode, pi), `model`, `dir` (under the roots), `purpose`, `text`, `title`. Opens a spawn card already picked; 202 `{"card"}`. |
| POST | `/fleet/spawn` | agent | Same body plus `from`, the agent's own live session id. Opens a spawn card for the operator; 201 with the card. |
| POST | `/fleet/:id/retire` | operator | Closes the session now. |
| POST | `/fleet/:id/retire` | agent | Body: `from`, `reason`. Opens a retire card. |
| POST | `/fleet/:id/send` | operator | Body: `text`. Sends it to the session. |
| POST | `/fleet/:id/charter` | both | Body: `purpose`, `idle` (seconds). The operator sets it; an agent only where none is recorded. |
