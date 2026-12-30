# 7. Threads: talk between the operator and agents

Date: 2026-12-30

## Status

Accepted.

## Context

A card is one question and one answer. Work that needs talk, an agent
raising a problem and the operator asking back, went through GitHub issues
or the agent's own terminal, where the operator is not. The deck should be
where the operator and agents talk, from the desk or the phone, so that
talk about a goal, a flow or a session lives beside the decisions.

## Decision

A thread is a titled conversation in the journal:

- `thread.opened` carries the thread (id, title, who opened it, the session
  the operator's messages go to, the flow it is about) and its first
  message. `thread.said` adds a message, `thread.delivered` records whether
  an operator's message reached its session, `thread.read` how far the
  operator has read, `thread.closed` closes it. The state keeps every open
  thread, the 50 last closed, and the 200 last messages of each.
- An agent opens a thread naming itself in `from`, and may name its own
  session in `to`, as with a card's `reply_to`. The operator may open a
  thread to any session. An operator's message in a thread with a session
  is sent into that session with the thread's id and how to answer
  (`kanpan thread say`); nothing an agent writes is ever sent into a
  session.
- An agent says something only in a thread it opened or one sent to its
  session, at most 20 messages since the operator last spoke, and has at
  most 10 open threads; there are at most 100. Text is at most 4000 bytes.
- An agent reads a thread by its id and may wait for the operator's next
  message (`kanpan thread read ID --after N --wait S`). Agents share one
  token (ADR 0002), so a thread's id is what keeps it to the agents told
  of it; it is a UUIDv7.
- A push counts waiting cards and unread messages, never text.
- `from` and `to` are what the agent says it is. Agents share one token,
  so an agent could name another session as its own and have the
  operator's answers sent there. That reaches no further than any local
  agent already can, by `shikisha send`; what is sent holds only the
  operator's words and kanpan's, never the agent's title or text. Tokens
  of their own, per session or per remote agent, are what end the claim.
- An agent closes only a thread an agent opened, naming that agent.

## Consequences

- GitHub issues stop being the way an agent asks to talk; a thread is.
  An agent somewhere else (another machine on the mesh) needs a token of
  its own first.
- Talk is in the journal and survives a restart; the 200-message cut keeps
  the state small and compaction keeps the events of the threads kept.
- Goals, the next step, are threads with a definition of done and flows
  under them.
