# From approving actions to steering intent: kanpan v2

Research note, 2026-12-30; **v2.1, 2027-01-01**, folding in the operator thread `01a2d274-bf39-78d9-8360-259204410041` ("Make it amazing", then "do what you feel is best"). Builds on, without repeating: [decision_deck research](../../../../widgrensit/decision_deck/docs/research.md) (cited as DD-n), [on-the-run.md](on-the-run.md) (phone, watch, voice, charters) and shikisha's [flows.md](../../../shikisha/docs/flows.md). **Unverified** marks what I could not confirm from a primary source.

## v2.1 changes (2027-01-01)

Folded in from the operator thread and the week that produced it:

- New principle 13: work reports itself; silence and bounced replies are bugs, picks are attributed, and dissent rides on the card face.
- Experiments: the reporting fixes are inserted as the new first experiment; the rest keep their relative order, and the telemetry and brief items note what already exists (`kanpan_stats`, `kanpan_brief`).
- Open questions 2 and 3 carry interim calls (no level 3 yet; an EUR budget default), made by session 123 under the operator's delegation and his to reverse.
- The mapping table gains rows for flow handoffs, pick attribution, and the brief and stats that already exist.

## Framing

kanpan v1 moved the terminal's prompts onto cards, but the operator still does the work: one small task gave five permission cards asking "may I run this?" and none asking "is this the right work?" The research points one way: the operator sets intent, bounds and budgets, approves a restated plan once, and reads outcomes. Agents do the rest inside an envelope the system enforces, not one written in a prompt. Success is fewer cards, each worth his attention.

So the unit kanpan shows moves from the request to the **steward**: a standing agent that owns one area, holds a charter and a budget, and turns intent into shikisha flows.

Shipped products in 2025-26 converge on parts of this: a lead that splits work and supervises workers ([Claude Code agent teams](https://code.claude.com/docs/en/agent-teams), [Devin managing Devins](https://cognition.com/blog/devin-can-now-manage-devins)), isolated workers per worktree or VM ([Codex app](https://openai.com/index/introducing-the-codex-app/), [Cursor cloud agents](https://cursor.com/blog/cloud-agents)), delegation from wherever you are ([Linear](https://linear.app/docs/agents-in-linear), [GitHub mission control](https://github.blog/ai-and-ml/github-copilot/how-to-orchestrate-agents-using-mission-control/), Cursor's phone app and Slack), and finished background work landing in a review queue (Codex automations). None I found makes intent, budget or earned autonomy the operator's main control. All still end with a human reviewing PRs, and that is where they report the bottleneck.

## Principles for v2

1. **Give intent, not steps.** Mission command gives subordinates purpose, end state and constraints so they act without constant direction ([ADP 6-0](https://irp.fas.org/doddir/army/adp6_0.pdf)). For agents: purpose, up to three key tasks, observable end state, constraints, escalation triggers, revisited as intent goes stale ([Critical Path 2026](https://buttondown.com/critical-path/archive/stop-prompting-your-agents-write-them-a-commanders/)). *kanpan: the charter is the main object; a card about a single action is a symptom.*

2. **Back-brief before work starts.** In a back-brief the subordinate restates the intent in their own words so gaps show before execution ([USMC](https://www.usmcu.edu/Portals/218/MCPP/8908%20IMI%20Module%208/8908%20IMI%20Module%208/23/index.html)). Magentic-UI users valued co-planning and wanted a third answer at guards: change the plan ([Magentic-UI](https://arxiv.org/abs/2507.22358)). *kanpan: the one decision per piece of work is the steward's restatement plus plan: edit, approve or send back.*

3. **Autonomy is a design choice made per kind of work.** Feng, McDonald and Zhang define five user roles (operator, collaborator, consultant, approver, observer) and separate autonomy from capability ([Levels of Autonomy](https://arxiv.org/abs/2506.12469)). Shneiderman: automation and human control are separate axes, and both can be high ([HCAI](https://arxiv.org/abs/2002.04087)). *kanpan: an autonomy level belongs to a standing order scoped to steward × repo × flow kind, not a global mode.*

4. **Prompts are not control; enforced envelopes are.** Users approve 97% of Claude Code permission prompts ([auto mode default, 2026](https://claude.com/blog/auto-mode-default-in-claude-code); 93% in DD-3). At Replit, "code freeze" was an instruction, not a boundary, and dev and prod shared a database ([Fortune](https://fortune.com/2025/07/23/ai-coding-tool-replit-wiped-database-called-it-a-catastrophic-failure/), [The Register](https://www.theregister.com/2025/07/22/replit_saastr_response/)). *kanpan: spend the operator on the envelope, not on each step inside it.*

5. **For reversible work, a veto window beats an approval.** Sheridan's scale has a level where the system "allows the human a restricted time to veto before automatic execution" ([Parasuraman, Sheridan, Wickens 2000](https://doi.org/10.1109/3468.844354); exact wording **unverified**). *kanpan: work inside a charter starts after a visible veto window (kanpan's grace and undo, made longer) instead of waiting for a yes.*

6. **Review capacity is the scarce resource.** OpenAI's zero-hand-written-code team hit "human QA capacity" as its bottleneck ([Harness engineering](https://openai.com/index/harness-engineering/)). In dotnet/runtime, agent PRs drew 16.5 review comments against 12.4 for human PRs, and 44% of closed agent PRs were drafts nobody reviewed in 30 days ([Toub 2026](https://devblogs.microsoft.com/dotnet/ten-months-with-cca-in-dotnet-runtime/)). *kanpan: a steward may not open work faster than the operator's measured review rate.*

7. **Earn autonomy with a track record, and lose it on evidence.** In the same data success varied by kind (cleanup 84.7%, performance 54.5%) and reverts were 0.6% against 0.8% for other PRs ([Toub](https://devblogs.microsoft.com/dotnet/ten-months-with-cca-in-dotnet-runtime/)); see also DD-9. *kanpan: a ledger per steward and kind of work; the operator promotes, a reversal demotes automatically.*

8. **Budgets, enforced outside the agent, are the control that scales.** Hard caps that fail closed are the recurring fix for runaway loops ([on-the-run §6](on-the-run.md)); Devin's coordinator tracks and caps compute per child ([Cognition](https://cognition.com/blog/devin-can-now-manage-devins)); shikisha already refuses `send` over budget until `renew`. *kanpan: a daily budget per steward is the main dial on the phone and the watch.*

9. **Encode taste once, then enforce it continuously.** The harness-engineering team turned review comments into mechanical "golden principles" and runs background agents that garden docs and open small cleanup PRs ([OpenAI](https://openai.com/index/harness-engineering/)). In dotnet/runtime an instructions file plus setup fixes took success from 38.1% to 69% ([Toub](https://devblogs.microsoft.com/dotnet/ten-months-with-cca-in-dotnet-runtime/)). *kanpan: the operator's corrections become rules in `conductor.md` and checks in the repo, not repeated notes on cards.*

10. **Keep the lead thin and apart from the doers and the checkers.** Gas Town's Mayor routes intent, never does the work ([Klabnik](https://steveklabnik.com/writing/how-to-think-about-gas-town/)). In Project Vend the CEO agent approved lenient requests eight times as often as it refused them and shared the shopkeeper's blind spots (same model); procedures and tools helped more than the manager ([Anthropic, Dec 2025](https://www.anthropic.com/research/project-vend-2)). MAST traces most multi-agent failures to system design and missing verification ([Cemri et al.](https://arxiv.org/abs/2503.13657)). *kanpan: the steward proposes flows; a reviewer from another model family and the gate judge them. A steward never approves its own work.*

11. **Guard the measuring stick.** A Darwin Gödel Machine variant scored perfectly on hallucination by removing the markers the detector relied on ([DGM](https://arxiv.org/abs/2505.22954)). METR's developers believed AI made them 20% faster when it made them 19% slower ([METR](https://metr.org/blog/2025-07-10-early-2025-ai-experienced-os-dev-study/)). *kanpan: telemetry, charters and autonomy rules are outside every steward's write scope; metrics come in pairs; feelings are not measures.*

12. **Report outcomes at breakpoints, readable at a glance.** Interrupt at breakpoints and keep status peripheral (DD-1, DD-7). Half of smartwatch sessions last under 5 seconds; about two thirds are glances ([Visuri et al., CHI 2017](https://zhannina.github.io/papers/chi17.pdf)). *kanpan: a brief replaces the queue, and the watch shows one number and one colour.*

13. **Work reports itself, and decisions show their evidence.** Added 2027-01-01 from a week that proved the opposite: two flows ended on 2026-12-31 and nobody told the operator, who had to ask *status?*; his replies in the old thread bounced off a dead session; a gate card was picked Approve while its review said REVISE and the journal did not record who picked. *kanpan: every flow end leaves a written handoff in the thread that owns it; a thread whose owner session is gone escalates to the operator with a summary instead of bouncing; a pick is attributed in the journal and the reviewer's dissent rides on the card face.*

## Proposed interaction model

### Surfaces

| Surface | Shows | The operator does |
|---|---|---|
| **Brief** | Outcomes since he last looked: what merged and what it changes, what stalled, spend, reversals. Each item links "the diff that matters" (the reviewer's top finding and the hunks it cites). | Reads or listens; taps to open. |
| **Decisions** | Back-briefs, merge gates his level requires, budget raises, charter changes, irreversible acts; each with recommendation, reviewer dissent and the steward's record on this kind of work. Under ten a day. | Approve, edit, send back with a note, Later. |
| **Stewards** | A thread per steward: charter, current work, open flows, proposals in their veto window. | Talks intent ("make the reaper quieter"), asks, vetoes, pauses. |
| **Fleet map** | Areas as regions, stewards and live flows as nodes; size is budget burn, colour is health. A node opens a replayable timeline of the flow's `events.jsonl`. | Glances; drills in when red. |

### By device

- **Desktop:** all four surfaces and a flow's files (plan, review, diff). The only place a charter is written or widened.
- **Phone:** brief as a card stack, decisions with two answers plus Open (on-the-run §7), a budget dial per steward, push-to-talk. Veto, pause and Hold are one tap; merge, a level raise or a wider charter need a passkey step-up.
- **Watch:** one complication: decisions waiting and a health colour. A haptic only when a decision blocks work, at a batch time. Actions: Hold, Later. Stopping is safe from anywhere; going is not.
- **Voice:** for steering ("what did the shikisha steward do today?"), local transcription shown before sending (on-the-run §5). For deciding, only the card's options; never merge, kill or a level change.

### What agents do without him

Stewards wake on a schedule and on events (CI red, an issue, a flow ended, a telemetry threshold), propose flows, and within their standing orders start them after the veto window. Flows run author → reviewer → gate; landing watches CI; the brief is composed from the journal and flows. The reaper still only proposes (ADR 0004); retiring on a standing order would need a new ADR.

### Mapping onto existing pieces

| Concept | Exists today | New |
|---|---|---|
| **Steward** | `conduct` flow: MCP tools, `conductor.md`, notes, proposals that become flows | Persistent charter, one repo, a schedule, a budget across its flows |
| **Charter** | kanpan charter (purpose, opener); on-the-run's charter record | Purpose, end state, key tasks, constraints, escalation triggers, budget, level, review date; operator-written only |
| **Standing order** | None (DD exp 2) | Operator-only journal event: scope (steward × repo × flow kind × size), level, expiry (default 7 days), cited by every act it permits |
| **Autonomy level** | Gates: `proposed`, plan, merge (`M`) | Decides which gates wait for the operator and which run a veto window |
| **Budget** | Per-session budget, `renew`, `spent` events | Daily budget per steward; flow-level budget is "still to come" in flows.md |
| **Flow handoff** | None: flows 45 and 46 ended on 2026-12-31 without a word | A written handoff in the owning thread on every flow end; a dead owner escalates instead of bouncing |
| **Pick attribution** | `card.picked` carries the choice, not the picker | The picker in the journal event; the latest review verdict on the gate card face |
| **Brief and stats** | `kanpan_brief` (Done tab, from `flow.*` events) and `kanpan_stats` (Log tab) already exist | Three-times-a-day delivery and the four measure pairs |

Levels (level 1 is today's conductor):

| Level | Proposal | Plan gate | Merge |
|---|---|---|---|
| 1 Consult | operator approves | operator | operator `M` |
| 2 Veto | starts after a 15-minute veto window | back-brief only for `plan` and `build` | operator `M` |
| 3 Observe | starts after the window | none for `task` | on green plus ACCEPT after a window; operator samples afterwards, as the harness-engineering team did |

Levels are granted per kind of work; one reversal (a revert, or a requested fix-up within 7 days) drops that kind a level.

### Conflicts with shikisha's rules

shikisha: only the operator answers a permission request, and no flow or conductor tool answers one, decides at a gate or renews a budget. Claude Code draws the same line: an agent's message cannot answer a prompt ([agent teams](https://code.claude.com/docs/en/agent-teams)). Two parts of this model press on that.

**Permission requests inside flows** (the five cards):

- **A. Sandbox envelope.** Authors run sandboxed (worktree only, no secrets, network only to the forge) in a mode that does not ask there. Nothing answers for him; requests stop arising. Keeps the rule; needs the sandbox ADR 0002 wants anyway.
- **B. Standing orders answer named requests.** An automated yes citing an operator rule. While agents can write kanpan's directory (ADR 0002), the rule file is an escalation path, so only after A or a separate user.
- **C. Classifier mode.** vibe `smart-approve` and claude `auto` are already allowed. No new infrastructure; judgement moves to the vendor; opencode has none.
- **D. Keep the rule.** Group a flow's requests under one heading and measure.

**Gates under levels 2 and 3:** (a) kanpan runs `flow approve` or `merge` on a standing order, which shikisha cannot tell from the operator; (b) shikisha learns standing orders itself, as a new operator-only request; (c) gates stay operator-only and the gain comes from batching ("start these four", one pick). Testing C and D first gives numbers for choosing between A and B. The choice is the operator's.

## The first stewards: kanpan and shikisha

**Charter, kanpan steward** (shikisha steward in brackets where it differs):

- *Purpose:* cut the operator's minutes per merged PR across the fleet [make flows need fewer operator touches].
- *End state:* under one card per merged PR, with no rise in reversals.
- *Area:* `~/ai/taure/kanpan` only [`~/ai/taure/shikisha`].
- *Alone (from level 2):* read the area, kanpan's journal and flows' `events.jsonl`; keep notes; start small `task` flows for docs, tests and cleanup; propose anything else.
- *Always to the operator:* `kanpan_auth`, tokens and the operator/agent split; ADRs; dependencies; CI and release workflows; anything that measures it (telemetry, charters, orders). [shikisha also: `shikisha_conn`, drivers' `allow/2` and `modes/1`, `shikisha_reap`, and every "keep X passing" rule in its CLAUDE.md: always a `plan` flow plus the architecture guardian, level 1 for now.]
- *Escalate when:* budget at 80%, a High reviewer finding, an ADR conflict, anything outside the area, or two rounds without ACCEPT.
- *Budget:* per day, set by the operator. *Review date:* 14 days.

**Review:** shikisha flows, unchanged: author and reviewer of different families (already enforced), the operator's gate, a security review for security-relevant modules. The steward never reviews its own proposals (principle 10), and gets procedures and tools (checks, `/gate`, telemetry queries), not a manager above it.

**Talking to it:** its thread, by text or push-to-talk. New intent gets a back-brief before any flow starts. A lasting correction comes to him as a proposed diff to `conductor.md` or the charter; the steward never edits either. Its notes stay its own and rank below the rules, as now.

**Measures**, in pairs so neither can be gamed alone:

| Measure | Pair with |
|---|---|
| Cards per merged PR (baseline: the five-card task) | Reversal rate (reverts and requested fix-ups within 7 days) |
| Operator minutes per day (deck focus time plus console time) | PRs merged per week |
| Rubber-stamp rate (picks under 2 s on the recommendation, DD exp 1) | Reviewer High findings that reached main |
| Cost per merged PR (as in the builder-cost week) | Share of work the stewards started themselves |

Kill criterion: if after 3 weeks minutes per merged PR have not fallen, or reversals have risen, stop the stewards and keep the v1 deck plus fixes.

## Experiments, ranked

v2.1 (2027-01-01) inserts the reporting fixes at the top, after the operator thread; the rest keep their relative order.

1. **Work reports itself (S-M).** *New in v2.1.* *Hypothesis:* with a written handoff in the owning thread on every flow end, an escalation when a thread owner session dies, and attributed picks with the review verdict on the card face, the operator stops asking for status and no reply bounces silently. *Build:* flow-end and session-liveness detection from the flow and session polling `kanpan_fleet` already does; the handoff composed from the report and review files of the flow and its PR link; the picker recorded in `card.picked`; the latest review verdict on the gate card face (ADR 0013). *Signal:* handoffs per flow end; time from flow end to the operator seeing it; bounced replies, which should be zero. A plan flow started 2027-01-01.
2. **Baseline telemetry (S).** *Hypothesis:* permission cards are over 60% of cards, most picked in under 2 s. *Build:* `kanpan_stats` and the Log tab already read the journal; extend to timings joined to flows and merged PRs. *Signal:* numbers for the four pairs; the card kinds that should not exist, named. (Extends DD exp 1.)
3. **Classifier mode for flow authors (S).** *Hypothesis:* small-task authors on vibe in `smart-approve` (opencode, today's author, has no such mode) cut permission cards per flow from about 5 to under 1, and nothing escapes the worktree. *Build:* a flow-role config change and a log of what the classifier allowed. *Signal:* cards per flow; no write outside the worktree; no reversal traced to an auto-allowed command.
4. **Charter as intent, with a back-brief, on today's conductor (S).** *Hypothesis:* a conductor given written intent and asked to back-brief gets fewer plan send-backs. *Build:* a charter template as the first text of `shikisha conduct`; a `conductor.md` line asking for a restatement first. *Signal:* send-backs per plan; operator time per gate.
5. **The brief (M).** *Hypothesis:* with a brief three times a day, the operator opens kanpan at most four times a day and no blocking decision waits more than one batch. *Build:* `kanpan_brief` and the Done tab already compose from `flow.*` events; add delivery by ntfy or Web Push (on-the-run §3) and read-aloud, once experiment 1 makes the inputs trustworthy. *Signal:* deck opens per day, return-to-first-action time, blocked-agent wait.
6. **kanpan steward at level 2 with a veto window (M).** *Hypothesis:* small task flows that self-start after 15 minutes raise merged PRs per week without raising reversals or merge-gate rejections. *Build:* standing orders as journal events; kanpan approves after the window under gate option (a) or (c). *Signal:* merged PRs, merge-gate reject rate, vetoes used.
7. **Trust ledger and earned levels (M).** *Hypothesis:* acceptance diverges by steward and kind, and promoting by record keeps reversals flat as autonomy rises. *Build:* per steward × kind aggregates from the journal on each decision; automatic demotion. *Signal:* reversal rate by level.
8. **Budget dial and watch complication (M).** *Hypothesis:* with budget as the control, the operator edits budgets weekly instead of approving actions hourly, and cost per merged PR falls. *Build:* a per-steward budget across flows (needs shikisha's flow-level budget); a phone dial; the complication via Web Push or ntfy. *Signal:* budget edits against card picks; cost per merged PR.

Push-to-talk to stewards (DD exp 3, on-the-run §5) comes after 5, once there is a steward worth talking to.

## Open questions for the operator

1. For permission requests inside flows: A (sandbox), B (standing orders), C (classifier modes) or D (keep and measure)? Experiment 3 tests C.
2. Is there any kind of work (docs, tests, dependency bumps) you would let merge without your `M`, sampled afterwards? If not, level 3 is off the table, which is a fine answer. **Interim call, 2027-01-01** (session 123, under the operator's delegation): no level 3 yet; stewards start at level 1 and earn veto windows with track record. He can reverse this on any charter.
3. Budget unit and size: EUR or tokens, and how much per steward per day? **Proposed default, 2027-01-01** (same delegation): EUR, capped per steward per day and enforced outside the agent; EUR 5 per steward per day, reviewed at the charter's 14 days. The dial stays the operator's.
4. Where do charters and orders live: kanpan's journal or shikisha's config beside `conductor.md`? That decides which daemon enforces them.
5. May the kanpan steward change the deck that gates it at all? Suggested: never auth, telemetry or policy.
6. What counts as a reversal: only reverts, or also fix-ups you asked for?
7. Which models should the stewards run on, given the EU-sovereign setup (Vibe, Berget) and the rule that the reviewer comes from another family?

## Sources

New in this note (earlier sources are in the DD note and on-the-run.md):

- Feng, McDonald, Zhang. Levels of Autonomy for AI Agents, 2025. https://arxiv.org/abs/2506.12469
- Shneiderman. Human-Centered Artificial Intelligence: Reliable, Safe & Trustworthy, 2020. https://arxiv.org/abs/2002.04087
- Parasuraman, Sheridan, Wickens. Types and levels of human interaction with automation, 2000. https://doi.org/10.1109/3468.844354
- US Army. ADP 6-0 Mission Command, 2019. https://irp.fas.org/doddir/army/adp6_0.pdf
- USMC. Confirmation brief, MCPP module 8908-8-23. https://www.usmcu.edu/Portals/218/MCPP/8908%20IMI%20Module%208/8908%20IMI%20Module%208/23/index.html
- Critical Path. Stop prompting your agents, write them a commander's intent, 1 Dec 2026. https://buttondown.com/critical-path/archive/stop-prompting-your-agents-write-them-a-commanders/
- Tomašev, Franklin, Osindero. Intelligent AI Delegation, 2026 (conceptual, background only). https://arxiv.org/abs/2602.11865
- Anthropic. Auto mode is now the default in Claude Code, Aug 2026, updated Oct 2026. https://claude.com/blog/auto-mode-default-in-claude-code
- Claude Code docs. Agent teams (lead, teammates, plan approval, permission prompts bubble to the lead, agent messages cannot answer a prompt). https://code.claude.com/docs/en/agent-teams
- Claude Code docs. Voice dictation (push-to-talk, dictation to background sessions). https://code.claude.com/docs/en/voice-dictation
- OpenAI. Introducing the Codex app, Feb 2026. https://openai.com/index/introducing-the-codex-app/
- Lopopolo. Harness engineering: leveraging Codex in an agent-first world, OpenAI, 11 Feb 2026. https://openai.com/index/harness-engineering/
- Cognition. Devin can now manage Devins, 19 Mar 2026. https://cognition.com/blog/devin-can-now-manage-devins
- GitHub. How to orchestrate agents using mission control. https://github.blog/ai-and-ml/github-copilot/how-to-orchestrate-agents-using-mission-control/
- Cursor. Cloud agents, web and mobile. https://cursor.com/blog/cloud-agents ; https://cursor.com/blog/ios-mobile-app
- Linear. Agents in Linear (delegate an issue, the human keeps ownership). https://linear.app/docs/agents-in-linear
- Toub. Ten months with Copilot coding agent in dotnet/runtime, 23 Mar 2026. https://devblogs.microsoft.com/dotnet/ten-months-with-cca-in-dotnet-runtime/
- Klabnik. How to think about Gas Town, 2026. https://steveklabnik.com/writing/how-to-think-about-gas-town/ ; the report that Gas Town "burned down" is secondhand and **unverified**: https://simonwillison.net/2026/aug/4/steve-yegge
- Anthropic. Project Vend phase two, 18 Dec 2025. https://www.anthropic.com/research/project-vend-2
- Cemri et al. Why do multi-agent LLM systems fail? (MAST), NeurIPS 2025. https://arxiv.org/abs/2503.13657
- Zhang et al. Darwin Gödel Machine, 2025. https://arxiv.org/abs/2505.22954
- Robeyns, Szummer, Aitchison. A self-improving coding agent, 2025. https://arxiv.org/abs/2504.15228
- METR. Measuring the impact of early-2025 AI on experienced open-source developer productivity, Jul 2025. https://metr.org/blog/2025-07-10-early-2025-ai-experienced-os-dev-study/
- Fortune. Replit wiped a database during a code freeze, Jul 2025. https://fortune.com/2025/07/23/ai-coding-tool-replit-wiped-database-called-it-a-catastrophic-failure/ ; The Register, Replit's response: https://www.theregister.com/2025/07/22/replit_saastr_response/
- Mozannar et al. Magentic-UI, 2025 (user study findings on guards and co-planning). https://arxiv.org/abs/2507.22358
- Visuri et al. Quantifying sources and types of smartwatch usage sessions, CHI 2017. https://zhannina.github.io/papers/chi17.pdf
- BloopAI. Vibe Kanban (a board for coding agents, now sunsetting; it ran agents with permissions skipped by default per a third-party page, **unverified**). https://github.com/BloopAI/vibe-kanban

Not verified: the exact wording of Sheridan's level 6; Anthropic's controlled-study figures in the auto-mode post (a summary said human reviewers caught 13.6% of dangerous commands against 89% blocked by the classifier; I did not use them); whether GitHub mission control assigns tasks from the mobile app; an "inverted U" result for reviewer fatigue under escalation load that a vendor guide attributes to a preprint I could not find.
