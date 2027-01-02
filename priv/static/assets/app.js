"use strict";
(() => {
  const HOLD_MS = 800;
  const state = { token: null, version: 0, data: null, tab: "deck", noteOpen: false, sayOpen: {}, open: {}, push: false };

  // Token: given once in the fragment (never sent to the server), kept in this browser.
  const hash = new URLSearchParams(location.hash.slice(1));
  if (hash.get("t")) {
    localStorage.setItem("kanpan.token", hash.get("t"));
    history.replaceState(null, "", location.pathname);
  }
  state.token = localStorage.getItem("kanpan.token");

  const $ = (id) => document.getElementById(id);

  function el(tag, attrs, ...kids) {
    const e = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v === null || v === undefined || v === false) continue;
      if (k === "class") e.className = v;
      else if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
      else e.setAttribute(k, v === true ? "" : v);
    }
    for (const kid of kids.flat()) {
      if (kid === null || kid === undefined || kid === false) continue;
      e.append(kid instanceof Node ? kid : document.createTextNode(String(kid)));
    }
    return e;
  }

  async function api(method, path, body) {
    const opts = { method, headers: { authorization: "Bearer " + state.token } };
    if (body !== undefined) {
      opts.headers["content-type"] = "application/json";
      opts.body = JSON.stringify(body);
    }
    const res = await fetch(path, opts);
    let json = {};
    try { json = await res.json(); } catch (_) { /* empty body */ }
    if (res.status === 401) logout();
    if (!res.ok) throw new Error(json.error || res.statusText);
    return json;
  }

  function toast(text) {
    const t = $("toast");
    t.textContent = text;
    t.classList.remove("hidden");
    clearTimeout(toast.timer);
    toast.timer = setTimeout(() => t.classList.add("hidden"), 3500);
  }

  function logout() {
    localStorage.removeItem("kanpan.token");
    state.token = null;
    showTab("nologin");
  }

  function showTab(name) {
    state.tab = name;
    document.querySelectorAll(".tab").forEach((t) => t.classList.toggle("on", t.id === "tab-" + name || (name === "nologin" && t.id === "nologin")));
    document.querySelectorAll(".tabs button").forEach((b) => b.classList.toggle("on", b.dataset.tab === name));
    if (name === "log") { loadStats(); loadDevices(); }
    if (name === "done") loadBrief();
    if (name === "talk" && talk.id) loadThread();
  }

  document.querySelectorAll(".tabs button").forEach((b) => b.addEventListener("click", () => showTab(b.dataset.tab)));

  // Live: wait for the version to move, then read the whole state again.
  async function loop() {
    for (;;) {
      if (!state.token) return;
      try {
        await refresh();
        $("link").className = "dot ok";
        const w = await api("GET", "/api/wait?since=" + state.version + "&ms=25000");
        if (w.version === state.version) continue;
      } catch (e) {
        $("link").className = "dot bad";
        await new Promise((r) => setTimeout(r, 3000));
      }
    }
  }

  async function refresh() {
    const s = await api("GET", "/api/state");
    state.version = s.version;
    state.data = s;
    render();
    notify(s.deck.cards);
  }

  // Notifications. Where the browser has Web Push the deck pushes to this device even with no tab
  // open (on an iPhone, once kanpan is on the home screen); a push carries only a count. Elsewhere
  // a new card while this tab is hidden shows a notification from the page.
  const seen = new Set();
  let primed = false;
  const canPush = window.isSecureContext && "serviceWorker" in navigator && "PushManager" in window;
  const worker = canPush ? navigator.serviceWorker.register("/sw.js") : null;

  function notifying() {
    return "Notification" in window && Notification.permission === "granted" && localStorage.getItem("kanpan.notify") === "on";
  }

  function notify(cards) {
    const fresh = cards.filter((c) => !seen.has(c.id));
    cards.forEach((c) => seen.add(c.id));
    if (!primed) { primed = true; return; }
    if (fresh.length && !document.hidden) buzz([18, 60, 18]);
    if (!document.hidden || !notifying() || state.push) return;
    fresh.forEach((c) => {
      // The title is an agent's words: keep it off the lock screen and out of the OS history.
      const body = c.risk === "high" ? "A card that needs a hold to confirm waits" : "A card waits";
      const n = new Notification("kanpan", { body, tag: c.id, requireInteraction: c.risk === "high" });
      n.onclick = () => { window.focus(); showTab("deck"); n.close(); };
    });
  }

  function bytes(b64) {
    const bin = atob(b64.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((b64.length + 3) % 4));
    return Uint8Array.from(bin, (c) => c.charCodeAt(0));
  }

  async function pushing() {
    const reg = await worker;
    return !!(await reg.pushManager.getSubscription());
  }

  async function pushOn() {
    if ((await Notification.requestPermission()) !== "granted") throw new Error("The browser blocks notifications for this page");
    const reg = await worker;
    const { key } = await api("GET", "/api/push/key");
    const sub = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: bytes(key) });
    await api("POST", "/api/push", sub.toJSON());
  }

  async function pushOff() {
    const reg = await worker;
    const sub = await reg.pushManager.getSubscription();
    if (!sub) return;
    await api("DELETE", "/api/push", { endpoint: sub.endpoint }).catch(() => {});
    await sub.unsubscribe();
  }

  async function bell() {
    const b = $("bell");
    if (!("Notification" in window) || !window.isSecureContext) return;
    b.classList.remove("hidden");
    state.push = canPush ? await pushing().catch(() => false) : false;
    const on = () => state.push || (!canPush && notifying());
    b.classList.toggle("on", on());
    b.addEventListener("click", async () => {
      try {
        if (canPush && state.push) {
          await pushOff();
          state.push = false;
        } else if (canPush) {
          await pushOn();
          state.push = true;
          toast("This device gets a push when a card opens");
        } else if (notifying()) {
          localStorage.setItem("kanpan.notify", "off");
        } else if ((await Notification.requestPermission()) === "granted") {
          localStorage.setItem("kanpan.notify", "on");
        } else {
          toast("The browser blocks notifications for this page");
        }
      } catch (err) {
        toast(err.message);
      }
      b.classList.toggle("on", on());
    });
  }
  if (state.token) bell();

  // Pairing, on the remote address: a code made on the deck, for this device's own token.
  async function pair(e) {
    e.preventDefault();
    const code = new FormData(e.target).get("code");
    try {
      const res = await fetch("/pair", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ code }) });
      let json = {};
      try { json = await res.json(); } catch (_) { /* empty body */ }
      if (!res.ok) throw new Error(json.error || res.statusText);
      localStorage.setItem("kanpan.token", json.token);
      location.reload();
    } catch (err) {
      $("pair-msg").textContent = err.message;
    }
  }

  function render() {
    const { deck, fleet } = state.data;
    const cards = deck.cards;
    count("n-cards", cards.length ? String(cards.length) : "");
    const active = fleet.sessions.filter((s) => s.state !== "idle").length;
    count("n-fleet", fleet.sessions.length ? active + "/" + fleet.sessions.length : "");
    renderPulse(fleet.sessions, cards);
    document.title = cards.length ? "(" + cards.length + ") kanpan" : "kanpan";
    renderDeck(cards);
    renderFleet(fleet, deck.threads || []);
    renderTalk(deck.threads || [], fleet.sessions);
    renderLog(deck.recent);
  }

  // A count that changed gives a small bump, so the eye finds it.
  function count(id, text) {
    const e = $(id);
    if (e.textContent === text) return;
    e.textContent = text;
    e.classList.remove("bump");
    if (text) { void e.offsetWidth; e.classList.add("bump"); }
  }

  function buzz(ms) {
    if (navigator.vibrate) navigator.vibrate(ms);
  }

  // The fleet strip: one dot per session. Working breathes, waiting on the
  // operator glows, idle is quiet. A dot opens its session on the Fleet tab.
  function renderPulse(sessions, cards) {
    const strip = $("pulse");
    const asking = new Set(cards.map((c) => c.from).filter(Boolean));
    const shown = sessions.slice().sort((a, b) => a.id - b.id).slice(0, 40);
    const dots = shown.map((s) => {
      const waits = asking.has(String(s.id)) || s.request || s.state === "waiting";
      const kind = waits ? "waits" : s.state === "dead" ? "dead" : s.state === "idle" ? "idle" : "working";
      const label = "#" + s.id + " " + (s.title || s.agent) + ": " + (waits ? "waits on you" : s.state);
      return el("button", { type: "button", class: kind, title: label, "aria-label": label,
        onclick: () => focusSession(s.id) });
    });
    if (sessions.length > shown.length) dots.push(el("span", { class: "more" }, "+" + (sessions.length - shown.length)));
    strip.replaceChildren(...dots);
  }

  function focusSession(id) {
    showTab("fleet");
    const box = $("s-" + id);
    if (!box) return;
    state.open[id] = true;
    box.classList.add("open");
    box.scrollIntoView({ behavior: "smooth", block: "center" });
    box.classList.remove("flash");
    void box.offsetWidth;
    box.classList.add("flash");
  }

  function live(ms) {
    return el("time", { "data-at": String(ms) }, ago(ms));
  }

  setInterval(() => document.querySelectorAll("time[data-at]").forEach((t) => {
    t.textContent = ago(Number(t.dataset.at));
  }), 15000);

  // Deck

  let shownTop = null;

  function renderDeck(cards) {
    const top = $("top");
    const queue = $("queue");
    top.replaceChildren();
    queue.replaceChildren();
    if (!cards.length) {
      top.append(el("div", { class: "empty" }, el("div", { class: "big" }, "✓"), el("p", {}, "Nothing waits for you.")));
      return;
    }
    const first = cards.find((c) => c.status === "pending") || cards[0];
    const view = card(first);
    if (shownTop !== null && shownTop !== first.id) view.classList.add("arrive");
    shownTop = first.id;
    top.append(view);
    const rest = cards.filter((c) => c.id !== first.id);
    if (rest.length) {
      queue.append(el("h2", {}, rest.length + " more"));
      rest.forEach((c) =>
        queue.append(
          el("div", { class: "queue-item", onclick: () => toast("Answer the top card first, or press Later.") },
            el("span", { class: "k" }, c.kind || "ask"), el("span", { class: "t" }, c.title))
        )
      );
    }
  }

  function card(c) {
    const meta = el("div", { class: "meta" },
      el("span", { class: "chip kind" }, c.kind || "ask"),
      c.from ? el("span", { class: "chip" }, "from " + c.from) : null,
      c.act && c.act.do === "reply" ? el("span", { class: "chip" }, "answer goes to #" + c.act.session) : null,
      c.risk === "high" ? el("span", { class: "chip risk" }, "hold to confirm") : null,
      live(c.created));
    const root = el("article", { class: "card" + (c.risk === "high" ? " high" : ""), "data-id": c.id },
      meta, el("h3", {}, c.title),
      c.body ? el("div", { class: "body" }, c.body) : null,
      contextView(c),
      (c.dissent || []).map((d) => el("div", { class: "dissent" }, el("strong", {}, d.who + ": "), d.says)));
    if (c.status === "pending") {
      root.append(pendingView(c));
    } else {
      root.append(optionsView(c), noteView(), minorView(c));
      swipe(root, c);
    }
    return root;
  }

  // What a gate card is about: its pull request, the files the flow wrote,
  // read in full, and the goal the flow works for.
  function contextView(c) {
    const flow = c.act && c.act.do === "gate" ? c.act.flow : null;
    const reads = flow ? (c.files || []).map((name) =>
      el("button", { type: "button", onclick: () => readFile(flow, name) }, "Read " + name)) : [];
    const pr = prLink(c.link);
    const goal = c.thread ? (state.data.deck.threads || []).find((t) => t.id === c.thread) : null;
    if (!pr && !reads.length && !c.thread) return null;
    return el("div", { class: "context" },
      pr ? el("span", { class: "pr" }, "Pull request ", pr) : null,
      reads,
      c.thread ? el("button", { type: "button", class: "goal", onclick: () => { showTab("talk"); showThread(c.thread); } },
        "Goal: " + (goal ? goal.title : "open its thread")) : null);
  }

  async function readFile(flow, name) {
    $("reader-title").textContent = "Flow " + flow + ", " + name;
    $("reader-text").textContent = "Reading…";
    $("reader").showModal();
    try {
      const f = await api("GET", "/api/flows/" + encodeURIComponent(flow) + "/files/" + encodeURIComponent(name));
      $("reader-text").textContent = f.text;
    } catch (err) { $("reader-text").textContent = err.message; }
  }

  $("reader-close").addEventListener("click", () => $("reader").close());

  function optionsView(c) {
    if (!c.options.length) {
      const input = el("input", { id: "free", placeholder: "Your answer", maxlength: "4000" });
      const send = el("button", { class: "primary", onclick: () => input.value.trim() && pick(c, input.value.trim()) }, "Send");
      input.addEventListener("keydown", (e) => { if (e.key === "Enter" && input.value.trim()) pick(c, input.value.trim()); });
      return el("div", { class: "free" }, input, send);
    }
    return el("div", { class: "options" }, c.options.map((o, i) => {
      const b = el("button", { class: "opt" + (c.recommend === i + 1 ? " rec" : ""), "data-n": String(i + 1) },
        el("span", { class: "fill" }), el("span", { class: "n" }, String(i + 1)), el("span", {}, o));
      if (c.risk === "high") hold(b, () => pick(c, o));
      else b.addEventListener("click", () => pick(c, o));
      return b;
    }));
  }

  function noteView() {
    const n = el("textarea", { id: "note", class: "note" + (state.noteOpen ? "" : " hidden"), rows: "2", maxlength: "1000", placeholder: "Note to the agent (optional)" });
    return n;
  }

  function minorView(c) {
    return el("div", { class: "minor" },
      el("button", { onclick: () => act(c, "later") }, "Later ", el("kbd", {}, "L")),
      el("button", { onclick: () => act(c, "dismiss") }, "Dismiss ", el("kbd", {}, "D")),
      el("button", { class: "note-toggle", onclick: () => { state.noteOpen = !state.noteOpen; $("note").classList.toggle("hidden"); } }, "Note ", el("kbd", {}, "N")));
  }

  function pendingView(c) {
    const total = Math.max(1, c.deliver_at - Date.now());
    const bar = el("div", {});
    const label = el("div", {}, "Sending ", el("strong", {}, c.choice), " …");
    const wrap = el("div", { class: "pending" }, label, el("div", { class: "count-bar" }, bar),
      el("button", { class: "primary undo", onclick: () => act(c, "undo") }, "Undo ", el("kbd", {}, "U")));
    const tick = () => {
      const left = c.deliver_at - Date.now();
      bar.style.width = Math.max(0, (left / total) * 100) + "%";
      if (left > 0 && wrap.isConnected) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
    return wrap;
  }

  function hold(button, done) {
    let timer = null;
    const start = (e) => {
      e.preventDefault();
      button.classList.add("holding");
      timer = setTimeout(() => { timer = null; button.classList.remove("holding"); buzz(25); done(); }, HOLD_MS);
    };
    const stop = () => {
      if (timer) { clearTimeout(timer); timer = null; }
      button.classList.remove("holding");
    };
    button.addEventListener("pointerdown", start);
    ["pointerup", "pointerleave", "pointercancel"].forEach((ev) => button.addEventListener(ev, stop));
    button.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") start(e); });
    button.addEventListener("keyup", stop);
  }

  function swipe(root, c) {
    let x0 = null;
    root.addEventListener("pointerdown", (e) => { if (e.pointerType === "touch") x0 = e.clientX; });
    root.addEventListener("pointermove", (e) => {
      if (x0 === null) return;
      const dx = Math.min(0, e.clientX - x0);
      root.style.transform = "translateX(" + dx + "px)";
      root.style.opacity = String(1 + dx / 400);
    });
    root.addEventListener("pointerup", (e) => {
      if (x0 === null) return;
      const dx = e.clientX - x0;
      x0 = null;
      root.style.transform = "";
      root.style.opacity = "";
      if (dx < -120) act(c, "later");
    });
  }

  async function pick(c, choice) {
    const note = $("note") ? $("note").value : "";
    const shown = document.querySelector('article.card[data-id="' + CSS.escape(c.id) + '"]');
    if (shown) shown.classList.add("leave");
    try {
      await api("POST", "/api/cards/" + encodeURIComponent(c.id) + "/pick", { choice, note });
      state.noteOpen = false;
      await refresh();
    } catch (e) {
      if (shown) shown.classList.remove("leave");
      toast(e.message);
    }
  }

  async function act(c, action) {
    const shown = action === "undo" ? null : document.querySelector('article.card[data-id="' + CSS.escape(c.id) + '"]');
    if (shown) shown.classList.add("leave");
    try {
      await api("POST", "/api/cards/" + encodeURIComponent(c.id) + "/" + encodeURIComponent(action), {});
      if (action === "undo") toast("Undone");
      await refresh();
    } catch (e) {
      if (shown) shown.classList.remove("leave");
      toast(e.message);
    }
  }

  document.addEventListener("keydown", (e) => {
    if (state.tab !== "deck" || !state.data || $("reader").open) return;
    if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) {
      if (e.key === "Escape") e.target.blur();
      return;
    }
    const cards = state.data.deck.cards;
    if (!cards.length) return;
    const c = cards.find((x) => x.status === "pending") || cards[0];
    if (c.status === "pending") {
      if (e.key === "u") act(c, "undo");
      return;
    }
    const n = parseInt(e.key, 10);
    if (n >= 1 && n <= c.options.length) {
      if (c.risk === "high") { toast("Hold the option to confirm"); return; }
      pick(c, c.options[n - 1]);
    } else if (e.key === "l") act(c, "later");
    else if (e.key === "d") act(c, "dismiss");
    else if (e.key === "n") { e.preventDefault(); state.noteOpen = true; $("note").classList.remove("hidden"); $("note").focus(); }
  });

  // Fleet

  // The fleet, project by project: each goal with its conductor and the
  // flows it started, the other flows, the sessions doing them, and what
  // finished in the last day. A session opens to the buttons that act on it.
  const ENDED = ["done", "failed", "rejected"];

  function renderFleet(fleet, threads) {
    const err = $("fleet-error");
    err.classList.toggle("hidden", !fleet.error);
    err.textContent = fleet.error ? "Cannot read the fleet: " + fleet.error : "";
    const box = $("fleet");
    const roots = fleet.roots || [];
    const live = (f) => !ENDED.includes(f.state);
    const recent = (f) => !live(f) && f.started && Date.now() - f.started < DAY;
    const flows = fleet.flows.filter((f) => live(f) || recent(f));
    const goals = threads.filter((t) => t.goal && t.dir && t.status === "open");
    const projects = new Map();
    const add = (dir) => {
      const p = project(dir);
      if (!projects.has(p)) projects.set(p, { dir: p, flows: [], goals: [], sessions: [] });
      return projects.get(p);
    };
    flows.forEach((f) => add(f.dir).flows.push(f));
    goals.forEach((t) => add(t.dir).goals.push(t));
    fleet.sessions.forEach((s) => {
      const f = s.flow && flows.find((x) => x.id === s.flow);
      add(f ? f.dir : s.dir).sessions.push(s);
    });
    const busy = (p) => p.goals.length + p.sessions.length + p.flows.filter(live).length;
    const waiting = (p) => p.sessions.filter((s) => s.request || s.state === "waiting").length;
    const list = [...projects.values()].filter((p) => p.dir)
      .sort((a, b) => waiting(b) - waiting(a) || (busy(b) > 0) - (busy(a) > 0) ||
        label(a.dir, roots).localeCompare(label(b.dir, roots)));
    if (!list.length) {
      box.replaceChildren(el("p", { class: "hint" }, "Nothing at work, and nothing finished in the last day."));
      return;
    }
    box.replaceChildren(...list.map((p) => projectBox(p, roots)));
  }

  // A flow's worktree, REPO-flow-YYYYMMDD-HHMMSS-N beside the repo, is the repo.
  function project(dir) {
    if (!dir) return dir;
    const m = /^(.*\/)([^/]+)-flow-\d{8}-\d{6}-\d+\/?$/.exec(dir);
    return m ? m[1] + m[2] : dir.replace(/\/+$/, "");
  }

  function base(dir) {
    return dir.split("/").filter(Boolean).pop() || dir;
  }

  function label(dir, roots) {
    return roots.some((r) => r.replace(/\/+$/, "") === dir) ? "Workspace" : base(dir);
  }

  function projectBox(p, roots) {
    const placed = new Set();
    const seen = new Set();
    const live = p.flows.filter((f) => !ENDED.includes(f.state));
    const done = p.flows.filter((f) => ENDED.includes(f.state));
    const conductors = new Set(p.goals.map((t) => t.flow));
    const known = new Set(p.flows.map((f) => f.id));
    const tops = live.filter((f) => !conductors.has(f.id) && (f.parent === null || !known.has(f.parent)));
    const flowTree = (f, kind) => flowNode(f, p.flows, p.sessions, placed, seen, kind);
    const items = [
      ...p.goals.map((t) => goalNode(t, p.flows, flowTree)),
      ...tops.map((f) => flowTree(f)),
    ];
    const loose = p.sessions.filter((s) => !placed.has(s.id));
    // A loose session nests under the session that opened it when that one is
    // loose too; a missing parent or a cycle stays flat rather than looping.
    const looseIds = new Set(loose.map((s) => s.id));
    const parentOf = (s) => {
      const c = s.charter;
      if (!c || !/^[0-9]+$/.test(c.parent)) return null;
      const parent = Number(c.parent);
      return parent !== s.id && looseIds.has(parent) ? parent : null;
    };
    const sessionTree = (s) => {
      placed.add(s.id);
      const kids = loose.filter((c) => parentOf(c) === s.id).sort((a, b) => a.id - b.id);
      const below = kids.map((c) => sessionTree(c));
      return el("li", {}, session(s), below.length ? el("ul", { class: "tree" }, below) : null);
    };
    items.push(...loose.filter((s) => parentOf(s) === null).map((s) => sessionTree(s)));
    items.push(...loose.filter((s) => !placed.has(s.id)).map((s) => el("li", {}, session(s))));
    const finished = done.filter((f) => !seen.has(f.id));
    const cost = live.reduce((n, f) => n + f.cost, 0) + loose.reduce((n, s) => n + s.cost, 0);
    const waiting = p.sessions.filter((s) => s.request || s.state === "waiting").length;
    const box = el("div", { class: "repo" + (live.length + p.sessions.length + p.goals.length ? "" : " quiet") },
      el("div", { class: "head" },
        el("span", { class: "title", title: p.dir }, label(p.dir, roots)),
        el("span", { class: "hint" }, [
          p.goals.length ? p.goals.length + (p.goals.length === 1 ? " goal" : " goals") : null,
          live.length ? live.length + (live.length === 1 ? " flow" : " flows") : null,
          p.sessions.length ? p.sessions.length + (p.sessions.length === 1 ? " session" : " sessions") : null,
          waiting ? waiting + " waiting on you" : null,
          cost ? "$" + cost.toFixed(2) : null,
        ].filter(Boolean).join(" · "))),
      items.length ? el("ul", { class: "tree" }, items) : null,
      finished.length ? el("div", { class: "finished" },
        el("div", { class: "hint" }, "Finished in the last day"),
        el("ul", { class: "tree" }, finished.sort((a, b) => b.id - a.id).map((f) => el("li", {}, flowLine(f))))) : null);
    return box;
  }

  function session(s, nested) {
    const c = s.charter;
    const waits = s.request || s.state === "waiting";
    const box = el("div", { class: "session" + (waits ? " waits" : ""), id: "s-" + s.id },
      el("div", { class: "head" },
        el("span", { class: "id" }, "#" + s.id),
        el("span", { class: "title" }, s.title || "(untitled)"),
        el("span", { class: "state " + s.state }, s.state)),
      el("div", { class: "sub" },
        [s.agent, s.model].filter(Boolean).join(" ") + " · " + s.turns + " turns · $" + s.cost.toFixed(2) +
        (s.idle ? " · idle " + dur(s.idle) : "") + (s.flow && !nested ? " · flow #" + s.flow : "")),
      c ? el("div", { class: "purpose" }, c.purpose, c.parent !== "operator" ? el("span", { class: "hint" }, " (opened by " + (/^[0-9]+$/.test(c.parent) ? "session " + c.parent : c.parent) + ")") : null)
        : el("div", { class: "purpose none" }, "No purpose recorded"));
    const say = el("input", { placeholder: "Message to #" + s.id, maxlength: "16000" });
    const sayRow = el("div", { class: "say" + (state.sayOpen[s.id] ? "" : " hidden") }, say,
      el("button", { class: "primary", onclick: () => send(s, say) }, "Send"));
    say.addEventListener("keydown", (e) => { if (e.key === "Enter") send(s, say); });
    const retire = el("button", { class: "danger" }, el("span", { class: "fill" }), el("span", {}, "Hold to retire"));
    hold(retire, () => retireNow(s));
    box.querySelector(".head").addEventListener("click", () => {
      state.open[s.id] = !state.open[s.id];
      box.classList.toggle("open", !!state.open[s.id]);
    });
    if (state.open[s.id]) box.classList.add("open");
    box.append(el("div", { class: "acts" },
      el("button", { onclick: () => { state.sayOpen[s.id] = !state.sayOpen[s.id]; sayRow.classList.toggle("hidden"); if (state.sayOpen[s.id]) say.focus(); } }, "Message"),
      el("button", { onclick: () => startTalk(s.id) }, "Talk"),
      el("button", { onclick: () => charter(s) }, c ? "Change purpose" : "Set purpose"),
      retire), sayRow);
    return box;
  }

  async function send(s, input) {
    const text = input.value.trim();
    if (!text) return;
    try {
      await api("POST", "/api/fleet/" + s.id + "/send", { text });
      input.value = "";
      toast("Sent to #" + s.id);
    } catch (e) { toast(e.message); }
  }

  async function retireNow(s) {
    try {
      await api("POST", "/api/fleet/" + s.id + "/retire", {});
      toast("Retired #" + s.id);
      await refresh();
    } catch (e) { toast(e.message); }
  }

  async function charter(s) {
    const purpose = prompt("What is #" + s.id + " for?", s.charter ? s.charter.purpose : "");
    if (!purpose) return;
    try {
      await api("POST", "/api/fleet/" + s.id + "/charter", { purpose });
      await refresh();
    } catch (e) { toast(e.message); }
  }

  $("spawn-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const f = new FormData(e.target);
    const body = Object.fromEntries([...f.entries()].filter(([, v]) => String(v).trim() !== ""));
    try {
      await api("POST", "/api/fleet/spawn", body);
      $("spawn-msg").textContent = "Spawning…";
      e.target.reset();
      setTimeout(() => ($("spawn-msg").textContent = ""), 4000);
    } catch (err) { $("spawn-msg").textContent = err.message; }
  });

  // Talk: the stewards surface. Goal threads show their charter, current work
  // and open proposals; other threads keep the plain ADR 0007 row. Whatever
  // waits on the operator comes first.

  const talk = { id: null, count: -1 };

  // An agent names itself; only the operator's own messages read as "you".
  function who(from) {
    if (from === "operator") return "you";
    return /^[0-9]+$/.test(from) ? "session " + from : "agent " + from;
  }

  function lastAt(t) { return t.last ? t.last.at : t.opened; }

  function targetSession(t, sessions) {
    if (!t.to) return null;
    return sessions.find((s) => s.id === t.to) || null;
  }

  // A thread waits on the operator when a card for it is on the deck, one of
  // its flows is at a gate, or the session it talks to is waiting.
  function talkNeeds(t, sessions) {
    const target = targetSession(t, sessions);
    const waiting = waits(t).length > 0 || work(t).some((f) => f.state === "at_gate") ||
      !!(target && (target.request || target.state === "waiting"));
    const unread = t.unread > 0;
    return { waiting, unread, score: waiting ? 2 : unread ? 1 : 0 };
  }

  function renderTalk(threads, sessions) {
    const unread = threads.filter((t) => t.status === "open").reduce((n, t) => n + t.unread, 0);
    $("n-talk").textContent = unread ? String(unread) : "";
    const open = threads.filter((t) => t.status === "open")
      .sort((a, b) => talkNeeds(b, sessions).score - talkNeeds(a, sessions).score ||
        lastAt(b) - lastAt(a));
    const shut = threads.filter((t) => t.status !== "open").sort((a, b) => lastAt(b) - lastAt(a)).slice(0, 10);
    const list = $("threads");
    list.replaceChildren();
    if (!open.length) list.append(el("p", { class: "hint" }, "No open threads. Agents start one with kanpan thread open."));
    open.forEach((t) => list.append(t.goal ? stewardCard(t, sessions) : threadRow(t)));
    if (shut.length) {
      list.append(el("h2", {}, "Closed"));
      shut.forEach((t) => list.append(threadRow(t)));
    }
    const select = $("thread-form").elements.to;
    const chosen = select.value;
    select.replaceChildren(el("option", { value: "" }, "nobody yet"),
      ...sessions.map((s) => el("option", { value: String(s.id) }, "#" + s.id + " " + (s.title || s.agent))));
    select.value = chosen;
    if (talk.id) {
      const t = threads.find((x) => x.id === talk.id);
      if (t && t.count !== talk.count && state.tab === "talk") loadThread();
      else if (t) renderWork(t);
    }
  }

  function threadRow(t) {
    return el("div", { class: "session thread" + (t.unread ? " unread" : ""), onclick: () => showThread(t.id) },
      el("div", { class: "head" },
        el("span", { class: "title" }, t.title),
        t.unread ? el("span", { class: "count" }, String(t.unread)) : null,
        el("span", { class: "state " + t.status }, t.status)),
      el("div", { class: "sub" }, t.goal ? progress(t) :
        "from " + who(t.from) + (t.to ? " · to session " + t.to : "") + (t.flow ? " · flow #" + t.flow : "") +
        " · " + t.count + (t.count === 1 ? " message" : " messages") + " · " + ago(lastAt(t))));
  }

  // A goal is a steward: one place for its charter, the work its conductor
  // runs and the proposals waiting for the operator.
  function stewardCard(t, sessions) {
    const card = el("article", {
      class: "steward" + (t.unread ? " unread" : "") +
        (talkNeeds(t, sessions).waiting ? " waiting" : ""),
      "data-thread": t.id,
    });
    card.addEventListener("click", (e) => {
      if (e.target.closest && e.target.closest("a, button")) return;
      showThread(t.id);
    });
    card.append(
      el("div", { class: "head" },
        el("div", { class: "title-row" },
          el("span", { class: "kind" }, "steward"),
          el("span", { class: "title" }, t.title),
          t.unread ? el("span", { class: "count" }, String(t.unread)) : null,
          el("span", { class: "state " + t.status }, t.status)),
        el("div", { class: "sub" },
          [t.dir, t.wake ? "reviews daily at " + t.wake : null, ago(lastAt(t))].filter(Boolean).join(" · "))),
      el("div", { class: "charter" },
        el("div", { class: "label" }, "Charter"),
        el("div", { class: "text" }, t.goal)),
      el("div", { class: "work" },
        el("div", { class: "label" }, "Current work"),
        flowList(t)),
      el("div", { class: "proposals" },
        el("div", { class: "label" }, "Open proposals"),
        proposalList(t)));
    return card;
  }

  // The conductor's flow and the flows its proposals started, as the fleet last read them.
  function work(t) {
    if (t.flow === null || t.flow === undefined) return [];
    const flows = (state.data && state.data.fleet.flows) || [];
    return flows.filter((f) => f.id === t.flow || f.parent === t.flow).sort((a, b) => a.id - b.id);
  }

  function stewardFlowLine(t, f) {
    return el("div", { class: "flow-line" + (ENDED.includes(f.state) ? " ended" : "") },
      el("div", { class: "flow-head" },
        el("span", { class: "id" }, "#" + f.id),
        el("span", { class: "kind" }, f.id === t.flow ? "conductor" : f.kind || "flow"),
        el("span", { class: "state " + f.state }, f.state)),
      el("div", { class: "flow-meta" },
        [f.reason, "$" + (f.cost || 0).toFixed(2), f.session ? "session #" + f.session : null]
          .filter(Boolean).join(" · ")),
      prLink(f.pr));
  }

  function flowList(t) {
    const mine = work(t);
    if (!mine.length) return el("p", { class: "hint" }, "Nothing started yet.");
    return el("div", { class: "flows" }, mine.map((f) => stewardFlowLine(t, f)));
  }

  // Cards the deck holds for this steward's flows.
  function waits(t) {
    return ((state.data && state.data.deck.cards) || []).filter((c) => c.thread === t.id);
  }

  function proposalRow(c) {
    const cards = (state.data && state.data.deck.cards) || [];
    const first = cards.find((x) => x.status === "pending") || cards[0];
    const ordered = first ? [first, ...cards.filter((x) => x.id !== first.id)] : [];
    const before = ordered.indexOf(c);
    const pos = c.status === "pending" ? "on top of the deck, in its veto window, undo to hold" :
      before === 0 ? "on top of the deck" :
      before > 0 ? before + (before === 1 ? " card" : " cards") + " before it on the deck" : "waiting on the deck";
    const rec = c.options && c.recommend ? c.options[c.recommend - 1] : null;
    const button = el("button", {
      type: "button",
      class: "proposal" + (c.risk === "high" ? " high" : ""),
      onclick: (e) => { e.stopPropagation(); showTab("deck"); },
    },
      el("span", { class: "p-title" }, c.title),
      el("span", { class: "p-meta" },
        [c.kind || "ask", pos, rec ? "recommended: " + rec : null].filter(Boolean).join(" · ")));
    return button;
  }

  function proposalList(t) {
    const mine = waits(t);
    if (!mine.length) return el("p", { class: "hint" }, "Nothing waits on you.");
    return el("div", { class: "proposal-list" }, mine.map((c) => proposalRow(c)));
  }

  function progress(t) {
    const mine = work(t);
    const started = mine.filter((f) => f.id !== t.flow);
    const count = (pred) => started.filter(pred).length;
    const cost = mine.reduce((n, f) => n + (f.cost || 0), 0);
    const parts = ["goal", started.length + (started.length === 1 ? " flow" : " flows")];
    const merged = count((f) => f.reason === "merged");
    const gated = count((f) => f.state === "at_gate");
    const waiting = waits(t).length;
    if (merged) parts.push(merged + " merged");
    if (gated) parts.push(gated + " at the gate");
    if (waiting) parts.push(waiting + " for you to decide");
    parts.push("$" + cost.toFixed(2), ago(lastAt(t)));
    return parts.join(" · ");
  }

  function showThread(id) {
    talk.id = id;
    talk.count = -1;
    $("talk-list").classList.add("hidden");
    $("talk-view").classList.remove("hidden");
    $("talk-messages").replaceChildren();
    loadThread();
  }

  $("talk-back").addEventListener("click", () => {
    talk.id = null;
    $("talk-view").classList.add("hidden");
    $("talk-list").classList.remove("hidden");
  });

  async function loadThread() {
    const id = talk.id;
    try {
      const t = await api("GET", "/api/threads/" + encodeURIComponent(id));
      if (talk.id !== id) return;
      talk.count = t.count;
      $("talk-title").textContent = t.title;
      $("talk-meta").replaceChildren(...[
        el("span", { class: "chip" }, "from " + who(t.from)),
        t.to ? el("span", { class: "chip" }, "to session " + t.to) : null,
        t.flow ? el("span", { class: "chip" }, "flow #" + t.flow) : null,
        t.dir ? el("span", { class: "chip path", title: t.dir }, t.dir) : null,
        t.wake ? el("span", { class: "chip" }, "reviews daily at " + t.wake) : null,
        el("span", { class: "chip" }, t.status)].filter(Boolean));
      renderWork(t);
      const box = $("talk-messages");
      const seenUpTo = talk.seen === id ? talk.upTo : Infinity;
      box.replaceChildren(...t.messages.map((m) =>
        el("div", { class: "msg " + (m.from === "operator" ? "mine" : "theirs") + (m.n > seenUpTo ? " new" : "") },
          el("div", { class: "by" }, who(m.from) + " · ", live(m.at),
            m.from === "operator" && t.to ? " · " + (m.delivery || "sending") : ""),
          el("div", { class: "text" }, m.text))));
      talk.seen = id;
      talk.upTo = t.messages.length ? t.messages[t.messages.length - 1].n : 0;
      box.scrollTop = box.scrollHeight;
      if (matchMedia("(max-width: 720px)").matches) window.scrollTo({ top: document.body.scrollHeight });
      const open = t.status === "open";
      $("talk-form").classList.toggle("hidden", !open);
      if (t.read < t.count) await api("POST", "/api/threads/" + encodeURIComponent(id) + "/read", { n: t.count });
    } catch (err) { toast(err.message); }
  }

  $("talk-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const input = e.target.elements.text;
    const text = input.value.trim();
    if (!text || !talk.id) return;
    try {
      await api("POST", "/api/threads/" + encodeURIComponent(talk.id) + "/say", { text });
      input.value = "";
      await loadThread();
    } catch (err) { toast(err.message); }
  });

  $("talk-close").addEventListener("click", async () => {
    if (!talk.id || !confirm("Close this thread?")) return;
    try {
      await api("POST", "/api/threads/" + encodeURIComponent(talk.id) + "/close", {});
      await loadThread();
    } catch (err) { toast(err.message); }
  });

  // A goal's conductor and the flows its proposals started, with the cards
  // waiting on the operator, in the same shape as its steward card.
  function renderWork(t) {
    const panel = $("talk-goal");
    panel.classList.toggle("hidden", !t.goal);
    if (!t.goal) return;
    $("talk-done").textContent = t.goal;
    $("talk-waits").replaceChildren(proposalList(t));
    $("talk-work").replaceChildren(flowList(t));
  }

  $("goal-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const f = e.target.elements;
    const body = { title: f.title.value.trim(), goal: f.goal.value.trim(), dir: f.dir.value.trim() };
    if (f.text.value.trim()) body.text = f.text.value.trim();
    if (f.wake.value) body.wake = f.wake.value;
    $("goal-msg").textContent = "Starting the conductor…";
    try {
      const t = await api("POST", "/api/goals", body);
      e.target.reset();
      $("goal-msg").textContent = "";
      $("new-goal").open = false;
      showThread(t.id);
    } catch (err) { $("goal-msg").textContent = err.message; }
  });

  function startTalk(session) {
    showTab("talk");
    $("talk-back").click();
    const form = $("thread-form");
    $("new-thread").open = true;
    form.elements.to.value = String(session);
    form.elements.title.focus();
  }

  $("thread-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const f = e.target.elements;
    const body = { title: f.title.value.trim(), text: f.text.value.trim() };
    if (f.to.value) body.to = Number(f.to.value);
    try {
      const t = await api("POST", "/api/threads", body);
      e.target.reset();
      $("new-thread").open = false;
      showThread(t.id);
    } catch (err) { $("thread-msg").textContent = err.message; }
  });

  // Log

  function goalNode(t, flows, flowTree) {
    const conductor = flows.find((f) => f.id === t.flow);
    return el("li", {},
      el("div", { class: "node goal", onclick: () => { showTab("talk"); showThread(t.id); } },
        el("span", { class: "kind" }, "goal"),
        el("span", { class: "title" }, t.title),
        t.unread ? el("span", { class: "count" }, String(t.unread)) : null),
      conductor ? el("ul", { class: "tree" }, flowTree(conductor, "conductor"))
        : el("div", { class: "hint" }, "The conductor's flow is not in the fleet yet."));
  }

  function flowLine(f, kind) {
    return el("div", { class: "node" + (ENDED.includes(f.state) ? " ended" : "") },
      el("span", { class: "id" }, "#" + f.id),
      el("span", { class: "kind" }, kind || f.kind),
      el("span", { class: "state " + f.state }, f.state),
      el("span", { class: "hint" }, [f.reason, f.cost ? "$" + f.cost.toFixed(2) : null].filter(Boolean).join(" · ")),
      prLink(f.pr));
  }

  function flowNode(f, flows, sessions, placed, seen, kind) {
    seen.add(f.id);
    const kids = flows.filter((c) => c.parent === f.id && c.id !== f.id).sort((a, b) => a.id - b.id);
    const mine = sessions.filter((s) => s.flow === f.id);
    mine.forEach((s) => placed.add(s.id));
    const items = [
      ...mine.map((s) => el("li", {}, session(s, true))),
      ...kids.map((c) => flowNode(c, flows, sessions, placed, seen)),
    ];
    return el("li", {}, flowLine(f, kind), items.length ? el("ul", { class: "tree" }, items) : null);
  }

  function renderLog(recent) {
    const list = $("recent");
    list.replaceChildren();
    if (!recent.length) list.append(el("p", { class: "hint" }, "Nothing decided yet."));
    recent.forEach((c) =>
      list.append(el("div", { class: "recent" },
        el("div", { class: "t" }, c.title),
        el("div", { class: "s" }, c.status + (c.choice ? ": " + c.choice : "") + (c.delivery ? " · " + c.delivery : "") + " · " + ago(c.created)))));
  }

  // Read when the Log tab opens, never on the live loop: it reads the whole journal.
  // Devices: phones paired over the mesh, each with the operator's rights until unlinked.
  async function loadDevices() {
    const list = $("device-list");
    const desk = location.protocol !== "https:";
    try {
      const { devices, url } = await api("GET", "/api/devices");
      $("n-devices").textContent = devices.length ? String(devices.length) : "";
      list.replaceChildren(...devices.map((d) => {
        const unlink = el("button", { class: "danger" }, el("span", { class: "fill" }), el("span", {}, "Hold to unlink"));
        hold(unlink, async () => {
          try { await api("DELETE", "/api/devices/" + encodeURIComponent(d), {}); toast(d + " unlinked"); }
          catch (e) { toast(e.message); }
          loadDevices();
        });
        return el("div", { class: "session" }, el("div", { class: "head" }, el("span", { class: "title" }, d)), desk ? el("div", { class: "acts" }, unlink) : null);
      }));
      $("device-form").classList.toggle("hidden", !url || !desk);
      if (!desk) $("device-msg").textContent = "Pair and unlink devices from the deck at your desk.";
      else if (!url) $("device-msg").textContent = "Set remote.json to pair a phone (see the README).";
    } catch (e) {
      list.replaceChildren(el("div", { class: "warn" }, e.message));
    }
  }

  $("device-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const msg = $("device-msg");
    try {
      const { url, code } = await api("POST", "/api/devices", { name: new FormData(e.target).get("name") });
      msg.textContent = "On the phone, open " + url + " and enter " + code + " within ten minutes.";
    } catch (err) {
      msg.textContent = err.message;
    }
  });

  // What got done. The last look is when this tab was last opened in this
  // browser; it stays put until the page is loaded again.
  const DAY = 86400000;
  const brief = { span: "look", look: null };
  document.querySelectorAll(".spans button").forEach((b) => b.addEventListener("click", () => {
    brief.span = b.dataset.since;
    document.querySelectorAll(".spans button").forEach((x) => x.classList.toggle("on", x === b));
    loadBrief();
  }));

  function briefSince() {
    if (brief.look === null) {
      const stored = Number(localStorage.getItem("kanpan.looked"));
      brief.look = stored > 0 ? stored : Date.now() - DAY;
      localStorage.setItem("kanpan.looked", String(Date.now()));
    }
    if (brief.span === "day") return Date.now() - DAY;
    if (brief.span === "week") return Date.now() - 7 * DAY;
    return brief.look;
  }

  const WHAT = {
    started: "started",
    shipped: "opened a pull request",
    timed: "will merge unless held",
    held: "held for you",
  };

  function ended(i) {
    if (i.reason === "merged") return i.order ? "merged by order" : "merged";
    if (i.state === "rejected") return "rejected" + (i.reason ? ": " + i.reason : "");
    return "failed" + (i.reason ? ": " + i.reason : "");
  }

  function prLink(pr) {
    if (typeof pr !== "string" || !pr.startsWith("https://github.com/")) return null;
    const a = el("a", { target: "_blank", rel: "noopener noreferrer" }, pr.replace("https://github.com/", ""));
    a.href = pr;
    return a;
  }

  async function loadBrief() {
    const since = briefSince();
    const counts = $("done-counts");
    const items = $("done-items");
    $("done-since").textContent = "Since " + ago(since);
    try {
      const b = await api("GET", "/api/brief?since=" + Math.floor(since));
      const c = b.counts;
      const tally = [
        [c.merged, "merged", c.by_order ? c.by_order + " by order" : null],
        [c.shipped, "PRs opened"],
        [c.started, "started"],
        [c.held, "held"],
        [c.rejected, "rejected"],
        [c.failed, "failed"],
      ];
      counts.replaceChildren(...tally.map(([n, label, note]) =>
        el("div", { class: "tally" + (n ? "" : " zero") },
          el("span", { class: "n" }, n), el("span", {}, label), note ? el("span", { class: "hint" }, note) : null)));
      if (!b.items.length) { items.replaceChildren(el("p", { class: "hint" }, "Nothing moved.")); return; }
      items.replaceChildren(...b.items.map((i) => {
        const text = i.what === "ended" ? ended(i) : WHAT[i.what] || i.what;
        const repo = typeof i.dir === "string" ? i.dir.split("/").filter(Boolean).pop() : "";
        return el("div", { class: "done-item " + (i.what === "ended" ? (i.reason === "merged" ? "good" : "bad") : "") },
          el("div", { class: "meta" },
            el("span", { class: "chip" }, "flow " + i.flow),
            repo ? el("span", { class: "chip" }, repo) : null,
            i.kind ? el("span", { class: "chip kind" }, i.kind) : null,
            i.order ? el("span", { class: "chip" }, "order " + i.order) : null,
            el("span", {}, ago(i.at))),
          el("div", {}, text),
          prLink(i.pr));
      }));
    } catch (err) {
      counts.replaceChildren();
      items.replaceChildren(el("p", { class: "hint" }, err.message));
    }
  }

  async function loadStats() {
    const box = $("stats");
    try {
      const { kinds } = await api("GET", "/api/stats");
      box.replaceChildren();
      if (!kinds.length) return;
      const head = ["kind", "opened", "decided", "median", "recommended", "under 2 s", "undone", "dismissed", "withdrawn"];
      const pct = (n, of) => (of ? Math.round((100 * n) / of) + "%" : "");
      const rows = kinds.map((k) => [
        k.kind, k.opened, k.decided,
        k.median_ms === null ? "" : dur(Math.round(k.median_ms / 1000)),
        pct(k.recommended, k.decided), pct(k.quick, k.timed),
        k.undone, k.dismissed, k.withdrawn,
      ]);
      box.append(el("table", { class: "stats" },
        el("thead", {}, el("tr", {}, ...head.map((h) => el("th", {}, h)))),
        el("tbody", {}, ...rows.map((r) => el("tr", {}, ...r.map((v) => el("td", {}, v)))))));
    } catch (err) { box.replaceChildren(el("p", { class: "hint" }, err.message)); }
  }

  function ago(ms) {
    return dur(Math.max(0, Math.round((Date.now() - ms) / 1000))) + " ago";
  }

  function dur(s) {
    if (s < 90) return s + " s";
    if (s < 5400) return Math.round(s / 60) + " min";
    if (s < 172800) return Math.round(s / 3600) + " h";
    return Math.round(s / 86400) + " days";
  }

  // Voice (ADR 0011): record here, turned into text on the deck's own machine, into the box.
  // Nothing is sent until the operator presses Send.

  const RATE = 16000;
  const MAX_SECONDS = 115;
  const voice = { rec: null };

  async function voiceSetup() {
    if (!navigator.mediaDevices || !window.MediaRecorder) return;
    try {
      if (!(await api("GET", "/api/voice")).on) return;
    } catch (_) { return; }
    ["#talk-form textarea", "#thread-form textarea", "#goal-form textarea"].forEach((q) =>
      document.querySelectorAll(q).forEach(mic));
  }

  function mic(box) {
    const b = el("button", { type: "button", class: "mic" }, "Speak");
    b.addEventListener("click", () => (voice.rec ? voice.rec.stop() : listen(box, b)));
    box.after(b);
  }

  async function listen(box, b) {
    let stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia({ audio: true });
    } catch (_) {
      toast("The microphone is not allowed");
      return;
    }
    const rec = new MediaRecorder(stream);
    const parts = [];
    const t0 = Date.now();
    voice.rec = rec;
    b.classList.add("on");
    const tick = setInterval(() => {
      const s = Math.round((Date.now() - t0) / 1000);
      b.textContent = "Stop " + s + " s";
      if (s >= MAX_SECONDS) rec.stop();
    }, 250);
    rec.ondataavailable = (e) => parts.push(e.data);
    rec.onstop = async () => {
      clearInterval(tick);
      stream.getTracks().forEach((t) => t.stop());
      voice.rec = null;
      b.classList.remove("on");
      b.textContent = "Writing…";
      b.disabled = true;
      try {
        const samples = await pcm(new Blob(parts, { type: rec.mimeType }));
        const r = await api("POST", "/api/voice", { audio: b64(wav(samples)) });
        if (r.text) box.value = box.value ? box.value.trimEnd() + " " + r.text : r.text;
        box.focus();
      } catch (e) {
        toast(e.message || "Speech to text failed");
      } finally {
        b.textContent = "Speak";
        b.disabled = false;
      }
    };
    rec.start();
  }

  async function pcm(blob) {
    const ctx = new AudioContext();
    const decoded = await ctx.decodeAudioData(await blob.arrayBuffer());
    ctx.close();
    const off = new OfflineAudioContext(1, Math.max(1, Math.ceil(decoded.duration * RATE)), RATE);
    const src = off.createBufferSource();
    src.buffer = decoded;
    src.connect(off.destination);
    src.start();
    return (await off.startRendering()).getChannelData(0);
  }

  function wav(samples) {
    const v = new DataView(new ArrayBuffer(44 + samples.length * 2));
    const text = (at, s) => { for (let i = 0; i < s.length; i++) v.setUint8(at + i, s.charCodeAt(i)); };
    text(0, "RIFF");
    v.setUint32(4, 36 + samples.length * 2, true);
    text(8, "WAVE");
    text(12, "fmt ");
    v.setUint32(16, 16, true);
    v.setUint16(20, 1, true);
    v.setUint16(22, 1, true);
    v.setUint32(24, RATE, true);
    v.setUint32(28, RATE * 2, true);
    v.setUint16(32, 2, true);
    v.setUint16(34, 16, true);
    text(36, "data");
    v.setUint32(40, samples.length * 2, true);
    for (let i = 0; i < samples.length; i++) v.setInt16(44 + i * 2, Math.max(-1, Math.min(1, samples[i])) * 0x7fff, true);
    return new Uint8Array(v.buffer);
  }

  function b64(bytes) {
    let s = "";
    for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    return btoa(s);
  }

  if (state.token) { loop(); voiceSetup(); }
  else {
    showTab("nologin");
    if (location.protocol === "https:") {
      $("pair-form").classList.remove("hidden");
      $("pair-form").addEventListener("submit", pair);
    }
  }
})();
