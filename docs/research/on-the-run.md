# Working on the run: phone, watch, voice, and fleet lifecycle

Research note, 2026-12-29. Scope: how the operator reaches kanpan and the shikisha fleet away from the desk, and how agents that spawn and retire other agents should be governed. Claims marked **unverified** could not be confirmed from a primary source.

## Recommendation

### Phase 2: phone

| # | Build | Why | Effort |
|---|-------|-----|--------|
| 1 | **NetBird on the phone, kanpan reachable only over the mesh.** Keep kanpan on 127.0.0.1 and put a small TLS listener (or a second Nova listener) on the host's NetBird address. A NetBird access policy allows only the `operator-phone` group to reach that one port. | No public ingress, no third party in the data path, reuses a mesh you may already run. Fits "local only" without changing shikisha. | Hours |
| 2 | **A real TLS certificate for an internal name.** DNS-01 via deSEC for a name that resolves to the 100.x mesh address. Prefer a wildcard so per-service hostnames do not show up in Certificate Transparency logs. | Service workers, Web Push and WebAuthn all need a secure context; a private CA would have to be installed on every phone. | Hours |
| 3 | **Passkey login, short sessions, step-up for destructive choices.** Platform passkey with user verification; HttpOnly, Secure, SameSite=Strict cookie; re-prompt WebAuthn on kill, spawn above default budget, or permission escalation. | Network membership alone should not authorise a kill. Passkeys work in iOS and Android browsers and installed PWAs; mTLS on iOS home-screen apps is unreliable. | 1 to 2 days |
| 4 | **PWA shell.** Manifest, service worker, offline cache of open cards, one card per screen, swipe and hold-to-confirm already designed for the deck. | Needed for iOS Web Push anyway; gives an app-like icon without an app store. | 1 to 2 days |
| 5 | **ntfy, self-hosted inside the mesh, as the actionable notification channel.** kanpan POSTs a card summary with up to three `http` action buttons carrying one-time, card-bound capability URLs. | The only option found that gives answer-from-notification on **both** iOS and Android with a self-hosted server. On iOS the message body stays on your server; only a poll ID and topic hash go via ntfy.sh, Firebase and APNs. | 1 day |
| 6 | **Web Push (VAPID, RFC 8291) from kanpan.** Small Erlang module on OTP `crypto`; payload is end-to-end encrypted; tap opens the card. | No extra app, coalescing via `tag`, two actions on Chrome Android, works on desktop. On iOS it is tap-to-open only (no action buttons). | 2 to 3 days |

Build 1 to 4 first and you already have a working phone deck over the mesh. Add 5 for answer-from-lock-screen. Add 6 if you want to drop the ntfy app or need desktop notifications.

### Phase 3: watch and voice

| # | Build | Why | Effort |
|---|-------|-----|--------|
| 1 | **Watch through the phone channel, no watch app.** Write cards so title and two answers fit a watch face. Wear OS bridges phone notifications; Apple Watch mirrors Web Push but without actions. | Zero code; most of the value is in card copy discipline. | Card copy only |
| 2 | **Push-to-talk in the PWA, transcribed by whisper.cpp on a mesh node.** `MediaRecorder` in the browser, upload to kanpan, kanpan forwards to `whisper-server` on a cluster node. Show the transcript and require a tap before it reaches an agent. | Audio never leaves your hardware. Browser speech recognition on Android Chrome and probably Safari sends audio to Google or Apple. | 2 to 3 days |
| 3 | **Constrained voice answers.** Map speech to the card's own options ("two", "approve", "later"); free text only for messages, never for kill or spawn. | Mis-recognition then cannot trigger a destructive action. | 1 day |
| 4 | **EU fallback for STT: Berget's Whisper endpoint (Stockholm).** OpenAI-compatible `/v1/audio/transcriptions`, also offers KBLab's Swedish Whisper. | Already a supplier; data stays in Sweden per Berget. Use only when the home node is down. | Hours |
| 5 | **Read-out with on-device TTS.** Start with the browser's `speechSynthesis` (OS voices); move to Piper as a separate service if quality or offline control matters. | Lets the operator hear card summaries through earbuds while walking. | Hours to 1 day |

Do not build: Cloudflare Tunnel (TLS ends at Cloudflare), a Signal bot (unofficial client, a phone number, no buttons), a native watch app, or mTLS as the primary auth.

### Fleet lifecycle (for kanpan's reaper)

Every agent gets a **charter** record at spawn. Agents may not spawn by default. The reaper **proposes**; it pauses automatically only on hard limits (budget, deadline, kill switch). Killing anything with uncommitted work, an open PR, or that the operator spawned needs a human answer. Details in section 6.

---

## 1. Reaching a 127.0.0.1 app from a phone

### Options

| Option | Data path | Who terminates TLS | Self-host | Notes |
|---|---|---|---|---|
| NetBird client on phone | Phone to host over WireGuard, peer to peer or via your relay | You | Yes (management, signal, relay; server licence AGPL-3 and client BSD-3, **unverified**) | Official iOS and Android apps accept a self-hosted management URL ([iOS](https://docs.netbird.io/get-started/install/ios), [Android](https://docs.netbird.io/get-started/install/android)). |
| Tailscale client + Headscale | Same model | You | Headscale is BSD-3 and self-hosted; clients are Tailscale's | Simpler server than NetBird per [one comparison](https://www.bitdoze.com/netbird-vs-headscale-vs-tailscale/), but a second mesh to run. |
| Plain WireGuard app | Same | You | Yes | No ACL management or device groups; fine for one phone. |
| Pangolin (self-hosted tunnelled reverse proxy) | Public VPS hub, WireGuard to host | Your VPS | Yes, AGPL-3 ([overview](https://www.bitdoze.com/pangolin-cloudflare-tunnels-alternative/)) | Puts a public login page on the internet. Useful only if the phone cannot run a VPN. |
| Cloudflare Tunnel | Cloudflare edge | Cloudflare | No | Cloudflare sees plaintext. Rules out on sovereignty and security. |

**Recommendation:** NetBird on the phone. Keep kanpan bound to 127.0.0.1; add a listener on the NetBird interface address with its own TLS, and a NetBird policy that lets only the phone's group reach that port. shikisha stays on its unix socket and never sees the network.

Things to know:
- Notification actions (section 3) send HTTP from the phone. They only work while the mesh is up, so turn on NetBird's always-on or on-demand mode on the phone (exact iOS on-demand behaviour **unverified**).
- iOS policy changes pushed via MDM reach the tunnel only after the app reopens ([NetBird iOS MDM](https://docs.netbird.io/manage/peers/mdm-deployment/ios-mdm-policy)).

### TLS and names

Service workers, Push and WebAuthn need a secure context: HTTPS, or `localhost`. A WebAuthn RP ID must be a domain name, not an IP ([web.dev RP ID](https://web.dev/articles/webauthn-rp-id)). So the phone needs `https://<name>` with a certificate the phone trusts:
- Public CA via DNS-01 (deSEC) for a name whose A record is the 100.x mesh address. The record is public but useless off-mesh. Certificate Transparency logs every issued name, so a wildcard such as `*.m.<domain>` avoids publishing service names.
- Private CA: works, but the root must be installed and trusted on every phone. More friction, no real gain.

### Authentication

| Method | Fit | Notes |
|---|---|---|
| Passkey (WebAuthn, platform authenticator, user verification) | **Best** | Phishing resistant, works in installed PWAs. Synced passkeys go to iCloud Keychain or Google Password Manager, end-to-end encrypted by the vendor. Server libraries on Hex are Elixir: [`wax_`](https://hex.pm/packages/wax_) (0.7.2, Dec 2026; says it has not had an independent security review). No maintained pure-Erlang WebAuthn library found. A minimal ES256-only verifier on OTP `crypto` plus a CBOR decoder ([`erl_cbor`](https://hex.pm/packages/erl_cbor), Erlang, last release 2022) is feasible. |
| Device-bound session token after passkey | Good | Long-lived refresh bound to the device, short access cookie. The WireGuard key already proves the device at the network layer. |
| mTLS client certificate | Poor on iOS | Safari can use identities from a configuration profile, but home-screen web apps have long-standing reports of failing or re-prompting ([Home Assistant thread](https://community.home-assistant.io/t/client-certificate-authentication/533359), [Apple forum](https://discussions.apple.com/thread/7219891)). Current behaviour on iOS 26 **unverified**. Android Chrome supports client certs from the system KeyChain (**unverified** for installed PWAs). Not worth it on top of WireGuard. |

Step-up: require a fresh WebAuthn assertion for kill, spawn above the default budget, granting permissions, and anything not undoable.

## 2. PWA and Web Push in 2026

**Install and push.** iOS and iPadOS 16.4+ support Web Push only for web apps added to the Home Screen, with permission asked after a user gesture ([WebKit](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/)). From iOS 26 every site added to the Home Screen opens as a web app by default (per Apple docs summary, **unverified** in primary text). iOS 18.4 added Declarative Web Push, which shows a notification from a JSON payload without a service worker ([WebKit](https://webkit.org/blog/16535/meet-declarative-web-push/)). Android Chrome supports install and push without restrictions.

**Notification actions.** MDN's compatibility data lists `showNotification` `actions` as unsupported in Safari and Safari iOS, supported in Chrome (Android included) and Firefox 152+ ([MDN BCD](https://github.com/mdn/browser-compat-data/blob/main/api/ServiceWorkerRegistration.json)). Chrome documents a limit of two actions ([Chrome blog](https://developer.chrome.com/blog/notification-actions)); read `Notification.maxActions` at runtime. On iOS a web push is tap-to-open only. Delivery bugs still occur on iOS ([WebKit bug 319865](https://bugs.webkit.org/show_bug.cgi?id=319865)).

**Where the data goes.** The browser picks the push service, not you: APNs for Safari and iOS, FCM for Chrome, Mozilla autopush for Firefox (which itself bridges to FCM and APNs on mobile, per [Mozilla push docs](https://firefox-source-docs.mozilla.org/dom/push/index.html)). kanpan needs outbound HTTPS to those hosts.

**What leaks.** RFC 8291 encrypts the payload between your server and the browser; the push service cannot read or alter it ([RFC 8291](https://www.rfc-editor.org/rfc/rfc8291)). The push service still sees the endpoint (a per-device ID), timing, size (pad to a fixed size), your server's IP, and the VAPID JWT `sub` claim, which is a contact URL or email ([RFC 8292](https://www.rfc-editor.org/rfc/rfc8292)). Use a generic `sub`. Keep payloads minimal: card ID, short title, no code or repo names.

**Erlang libraries** (checked on hex.pm 2026-12-29):

| Package | Language | Latest | Notes |
|---|---|---|---|
| [`erl_web_push`](https://hex.pm/packages/erl_web_push) | Erlang | 0.1.0, 2020-12-31 | RFC 8188/8291/8292 helpers; [repo](https://github.com/truqu/erl_web_push) untouched since 2021. |
| [`web_push`](https://hex.pm/packages/web_push) | Elixir | 0.1.0, 2026-07 | VAPID and aes128gcm. |
| [`web_push_elixir`](https://hex.pm/packages/web_push_elixir) | Elixir | 0.8.0, 2026-05 | |
| [`ex_nudge`](https://hex.pm/packages/ex_nudge) | Elixir | 1.0.2, 2025-07 | |
| [`webpush`](https://hex.pm/packages/webpush) | Gleam | 2.0.0, 2026-08 | OTP-only dependencies. |

Recommendation: write a small in-repo `kanpan_push` module. OTP 29 `crypto` covers everything: P-256 ECDH (`crypto:generate_key(ecdh, prime256v1)`), HKDF via `crypto:mac(hmac, sha256, ...)`, AES-128-GCM (`crypto:crypto_one_time_aead/6`), ES256 signing (`crypto:sign/5`, then DER to raw r||s with `public_key`). Test against the RFC 8291 Appendix A vector. About 200 lines and no Elixir in the build.

## 3. Self-hosted notification alternatives

| Channel | iOS | Android | Action buttons | Where data goes | Self-host effort |
|---|---|---|---|---|---|
| **ntfy** ([docs](https://docs.ntfy.sh/publish/), Apache-2.0) | App; instant delivery needs `upstream-base-url: https://ntfy.sh` | App; no Google for self-hosted servers | **Up to 3.** `view` and `http` on Android, iOS and web; `broadcast` Android only; `copy` Android and web | iOS: your server sends ntfy.sh only the message ID and SHA-256 of the topic URL; ntfy.sh to Firebase to APNs; the phone then fetches the body from your server ([config docs](https://docs.ntfy.sh/config/#ios-instant-notifications)). Android: direct to your server. | One Go binary; set `auth-default-access: deny-all` |
| Gotify ([msg extras](https://gotify.net/docs/msgextras)) | Only third-party iGotify; extras support unknown | Official app, WebSocket | `client::action` documented for Android only | Your server | Low, but no real iOS story |
| UnifiedPush | No (Android only) | Distributor apps (ntfy, Sunup, Conversations) | Depends on the receiving app | Your server | Web Push compatible (RFC 8030/8291) but not VAPID ([F-Droid, Jan 2026](https://f-droid.org/2026/01/08/unifiedpush-5-years.html)). Firefox forks such as IronFox can use it for web apps. |
| Matrix bot (Element) | Yes | Yes | No native buttons; reactions or MSC3381 polls as a workaround ([discussion](https://engineered.at/articles/menu-driven-matrix-bot-interaction)) | Your homeserver; mobile push via a Sygnal gateway to APNs/FCM. With the `event_id_only` push format no content leaves (from the Matrix spec, not re-checked here) | Medium to high (homeserver plus bot) |
| Signal bot ([signal-cli](https://github.com/AsamK/signal-cli), GPL-3.0) | Yes | Yes | None. Signal polls exist since Nov 2025 ([blog](https://signal.org/blog/polls/)) but signal-cli support is **unverified** | Signal servers (E2E encrypted) | Needs a dedicated phone number; unofficial client |
| XMPP (Conversations, Monal) | Push via app servers | Yes | XEP-0004 forms poorly supported in clients (**unverified**) | Your server, plus push app servers | Medium |

**Answering from the notification works with ntfy (iOS and Android, 3 buttons) and Web Push on Chrome/Firefox Android (2 buttons).** Nothing else found does it cleanly with a self-hosted backend.

Security of action URLs: the ntfy server stores the message, so the URL must be a **capability that is single use, bound to card ID and choice, and expires in minutes**, HMAC-signed by kanpan and reachable only over the mesh. Allow only reversible answers from the lock screen (answer, defer, open). Destructive choices show "Open" and need step-up inside the app. Whether ntfy's iOS actions require device unlock is **unverified**; assume they do not.

ntfy on iOS: known issues include the app view not refreshing and "New message" placeholders when the phone cannot reach your server ([known issues](https://docs.ntfy.sh/known-issues/)). A report of silent notifications on iOS 26.2+ is **unverified**.

## 4. Watch

| Watch | From Web Push | From ntfy | Notes |
|---|---|---|---|
| Apple Watch | Mirrored like any app notification ([WebKit](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/)). No action buttons because iOS web push has none. | ntfy actions on the watch **unverified** | Glance plus haptic only. Answer on the phone. |
| Wear OS | Chrome notifications are native Android notifications and bridge to the watch by default ([Android docs](https://developer.android.com/training/wearables/notifications)); actions showing on the watch is **unverified** | Same bridging; **unverified** for ntfy actions specifically | Actions added via `NotificationCompat.addAction` normally appear on the watch unless the app defines wearable-only actions. |

No watch app. Test on the actual devices once 2.5 and 2.6 exist. Voice reply from the watch (Wear OS `RemoteInput`) needs a native app and is out of scope.

## 5. Voice

### Speech to text

| Option | Where audio goes | Latency | Effort |
|---|---|---|---|
| Web Speech API, Chrome desktop | On-device with `processLocally: true` since Chrome 139 ([Chromium thread](https://groups.google.com/a/chromium.org/g/chrome-ai-dev-preview-discuss/c/Rlyc2uAsFCY)), about 60 MB per language | Low | Very low |
| Web Speech API, Chrome Android | Google servers. On-device Web Speech is not supported on Android per a Blink discussion ([thread](https://groups.google.com/a/chromium.org/g/blink-dev/c/VNOok2dbmHM)) | Low | Very low |
| Web Speech API, Safari | Apple servers per a developer report on macOS 26 ([Apple forum](https://developer.apple.com/forums/thread/690575), [addpipe](https://blog.addpipe.com/apple-speechanalyzer-api/)); on-device on iOS **unverified** | Low | Very low |
| **whisper.cpp** `whisper-server` on a mesh node ([repo](https://github.com/ggml-org/whisper.cpp), MIT) | Your hardware | Short commands with a small or turbo model: roughly 1 to 3 s on a modern CPU, sub-second on a GPU (estimate, **measure**). Large-v3 on 8 vCPU ran about 0.8x real time in one test. | Low: HTTP from kanpan |
| faster-whisper ([repo](https://github.com/SYSTRAN/faster-whisper), MIT) | Your hardware | Faster on GPU; Python service | Low to medium |
| Voxtral Realtime open weights (Apache-2.0, [Mistral](https://mistral.ai/news/voxtral-transcribe-2)) | Your hardware | Built for streaming; needs a GPU (**unverified** sizing) | Medium |
| Berget Whisper API, Stockholm ([blog](https://berget.ai/en/blog/norwegian-and-multilingual-speech-to-text)) | Berget, Swedish jurisdiction per Berget | Network plus inference | Very low, OpenAI-compatible |
| Mistral Voxtral API via `api.eu.mistral.ai` ([regional inference](https://docs.mistral.ai/inference/regional-inference)) | EU inference; account data and logs may sit outside the region | Low | Very low, but needs a Mistral API key, which the current policy rules out |

Recommendation: push-to-talk in the PWA with `MediaRecorder`, upload over the mesh to kanpan, kanpan calls whisper.cpp on a cluster node. Always show the transcript for a tap before it is sent. Berget is the EU fallback; KBLab's Swedish model is there if you dictate in Swedish.

### Text to speech

- Browser `speechSynthesis` uses OS voices, usually on-device (**unverified** per platform). Zero effort.
- Piper: now maintained at [OHF-Voice/piper1-gpl](https://github.com/OHF-Voice/piper1-gpl) under **GPL-3.0** (the original rhasspy/piper is archived). Run it as a separate service over HTTP so kanpan's licence is not affected (check with your licence policy). Swedish voices available (**unverified** quality).

## 6. Agents that spawn and retire agents

### How existing systems do it

| System | Spawn | Purpose | Limits | Stop / retire | Human gate |
|---|---|---|---|---|---|
| OpenAI Agents SDK ([guardrails](https://developers.openai.com/api/docs/guides/agents/guardrails-approvals)) | Handoffs transfer control to another agent | Agent instructions | `max_turns` raises `MaxTurnsExceeded`; no built-in spend cap | Run ends when no tool calls or handoffs | `needs_approval` on tools pauses with resumable state |
| LangGraph ([interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts)) | Graph nodes, subgraphs | Graph state | Recursion limit | Graph end | `interrupt()` plus a durable checkpointer; resume by thread ID |
| CrewAI ([agents](https://docs.crewai.com/en/concepts/agents)) | Hierarchical process auto-creates a manager that delegates | `role`, `goal`, `backstory` | `max_iter` (default 20), `max_rpm`, `max_execution_time` | Task completion | `human_input` on tasks |
| AutoGen AgentChat ([conditions](https://microsoft.github.io/autogen/stable/reference/python/autogen_agentchat.conditions.html)) | Teams of agents | System message | `MaxMessageTermination`, `TokenUsageTermination`, `TimeoutTermination`, combinable with OR and AND | `ExternalTermination.set()` for a UI stop button | Handoff to user |
| Claude Code agent teams ([docs](https://code.claude.com/docs/en/agent-teams)) | Lead spawns named teammates; no nested teams; only the lead manages the team | Spawn prompt; reusable roles via subagent definitions | None built in; token cost scales per teammate | Lead sends a shutdown request; the teammate may approve or reject. `TeammateIdle` hook runs when a teammate goes idle | Permission prompts bubble to the lead; agent messages cannot answer a permission prompt |
| Claude Code subagents | Docs say subagents cannot spawn subagents; v2.1.172 reportedly allows 5 levels ([issue](https://github.com/anthropics/claude-code/issues/67240), **unverified**) | Agent definition | Tool allowlist | Return to caller | Inherits caller's permissions |
| Temporal ([HITL cookbook](https://docs.temporal.io/ai/cookbook/human-in-the-loop-python)) | Child workflows | Workflow input | Durable timers, activity timeouts | Workflow completes, times out or is cancelled | Wait on a Signal with a timeout, no compute while waiting |
| Erlang/OTP | `DynamicSupervisor`-style `simple_one_for_one` children | Child spec | Restart intensity and period | `shutdown` timeout, then `brutal_kill`; `temporary` children are never restarted | Not a concept; you add it |

Patterns that recur, and lessons from runaway-cost write-ups ([example](https://dev.to/waxell/the-47000-agent-loop-why-token-budget-alerts-arent-budget-enforcement-389i)):
- Hard caps enforced **outside** the agent, checked every step, failing closed. Alerts are not enforcement.
- The kill switch lives in the supervisor and in persistent state, not in agent memory.
- Spawn depth and fan-out limits; a coordinator with no depth limit is the classic runaway.
- Approval as a durable, resumable pause, not a blocking call.
- Idle detection is barely covered by any framework; Claude Code's `TeammateIdle` hook is the closest.

### Minimal policy for kanpan and shikisha

**Charter record** (created at spawn, immutable except status and counters):

| Field | Meaning |
|---|---|
| `id`, `parent` | UUIDv7; parent is `operator` or an agent id |
| `owner` | The accountable human (always the operator for now) |
| `purpose` | One sentence: what and why |
| `done_when` | Observable exit: PR merged, card answered, report written |
| `scope` | Repo or worktree, harness, permission profile, tool allowlist |
| `budget` | Token or EUR cap, max turns, wall-clock cap |
| `deadline` | Hard expiry timestamp |
| `idle_timeout` | Default 30 min for workers, 4 h for leads |
| `can_spawn`, `max_children`, `max_depth` | Default false, 0, 1. Fleet-wide cap on live agents |
| `last_progress_at` | Last meaningful event: commit, PR update, card, outbound message. Not token output |
| `status` | `running`, `blocked_on_human`, `paused`, `retiring`, `retired` |

No charter, no spawn: shikisha refuses to start a session without one.

**When the reaper proposes retirement** (a card with Retire, Keep 24 h, Re-purpose, and Kill now behind hold-to-confirm):
- Idle past `idle_timeout` and not `blocked_on_human`.
- `done_when` met and no new work within a grace period (for example 15 min).
- Orphaned: parent retired or gone.
- No progress: N turns or M minutes with no diff, commit or message, or the same error repeated K times.
- Duplicate purpose with another live agent.
- 80 % of budget used (warning card, not a retire proposal).

**Automatic, no human:**
- Pause at 100 % budget, at `deadline`, or on the global or per-agent kill switch. Pause means stop feeding prompts and keep the worktree; it is reversible.
- Retire short-lived helpers that an agent spawned within its own budget once they return.
- Refuse spawns that break `can_spawn`, `max_children`, `max_depth` or the fleet cap.
- Retirement itself: ask the agent for a handoff checkpoint, wait a grace window during which Undo cancels, then stop the session (OTP shutdown timeout, then brutal kill). Agents run as `temporary` children so a retired agent is never restarted by the supervisor.

**Needs a human answer:**
- Spawning a long-lived agent, any agent with `can_spawn`, a budget above the default, or wider permissions.
- Killing an agent with uncommitted changes, an open PR, or that the operator spawned.
- Extending budget or deadline.
- Any agent-originated request to kill another agent. Agent messages are never approval.

Global "stop all" is a single hard switch in shikisha, persisted, checked before every prompt is sent, and reachable from the phone as one hold-to-confirm control.

## 7. Card UX for small screens

| Surface | Buttons | Text that survives |
|---|---|---|
| Android native notification | 3 | Title about 40 chars, 1 to 2 lines collapsed |
| Chrome web push (Android, desktop) | 2 ([Chrome](https://developer.chrome.com/blog/notification-actions)) | Same |
| Firefox web push | Supported from 152; count **unverified** | Same |
| iOS web push | 0, tap to open ([MDN BCD](https://github.com/mdn/browser-compat-data/blob/main/api/ServiceWorkerRegistration.json)) | Title plus about 2 lines on the lock screen |
| ntfy (Android, iOS, web) | 3 ([docs](https://docs.ntfy.sh/publish/#action-buttons)) | Body up to 4096 bytes, but only the first lines show |
| Apple Watch | 0 from web push | Title about 20 chars |
| Wear OS | Bridged actions (**unverified** for web push and ntfy) | Title about 20 chars |

Rules for cards:
1. Every card must reduce to at most two answers plus "Open". Cards with more options show the top two and an Open action.
2. The first button is the safe, reversible default. Destructive answers never appear as notification buttons.
3. A card has a timeout default that is safe (defer or no-op), stated on the card.
4. Title says who and what in 20 characters ("builder-2: merge?"), the body says the one fact needed to decide.
5. No code, secrets, repo names or customer data in push payloads or ntfy bodies; the card in the app holds the detail.
6. Coalesce: one notification per agent, updated in place (Web Push `tag`; ntfy updates work on Android and web only).
7. Quiet hours and a digest: low-priority cards batch into one notification; only `blocked_on_human` and budget pauses interrupt.
8. Every answer from a notification gets an Undo window in the app, matching the deck.
