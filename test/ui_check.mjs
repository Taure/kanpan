// Headless UI check for the Stewards surface of the Talk tab.
// Runs the real app.js against a tiny DOM and a sample /api/state, then checks
// the DOM at phone width (360 px) and the CSS guards that keep it in bounds.
import { readFileSync } from "node:fs";
import vm from "node:vm";

const root = new URL("../", import.meta.url);
const indexHtml = readFileSync(new URL("priv/static/index.html", root), "utf8");
const appJs = readFileSync(new URL("priv/static/assets/app.js", root), "utf8");
const appCss = readFileSync(new URL("priv/static/assets/app.css", root), "utf8");
const VIEWPORT = 360;

const VOID = new Set(["meta", "link", "input", "br", "hr", "img", "source", "area", "base", "col", "embed", "param", "track", "wbr"]);

function decode(s) {
  return s.replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"').replace(/&#39;/g, "'");
}

function parseAttrs(text) {
  const attrs = {};
  const re = /([^\s=/>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
  for (const m of text.matchAll(re)) attrs[m[1]] = decode(m[2] ?? m[3] ?? m[4] ?? "");
  return attrs;
}

function splitSelectorList(sel) {
  const out = [];
  let buf = "", depth = 0, quote = null;
  for (const c of sel) {
    if (quote) { buf += c; if (c === quote) quote = null; continue; }
    if (c === '"' || c === "'") { quote = c; buf += c; continue; }
    if (c === "[") depth++;
    if (c === "]") depth--;
    if (c === "," && depth === 0) { out.push(buf.trim()); buf = ""; } else buf += c;
  }
  if (buf.trim()) out.push(buf.trim());
  return out;
}

function parseCompound(part) {
  const out = { tag: null, id: null, classes: [], attrs: [], pseudos: [] };
  let i = 0;
  const tag = /^([a-zA-Z][\w-]*|\*)/.exec(part);
  if (tag) { out.tag = tag[1].toLowerCase(); i = tag[0].length; }
  while (i < part.length) {
    const c = part[i];
    if (c === "#") {
      const m = /^#([\w-]+)/.exec(part.slice(i));
      if (!m) throw new Error("bad selector: " + part);
      out.id = m[1]; i += m[0].length;
    } else if (c === ".") {
      const m = /^\.([\w-]+)/.exec(part.slice(i));
      if (!m) throw new Error("bad selector: " + part);
      out.classes.push(m[1]); i += m[0].length;
    } else if (c === "[") {
      const end = part.indexOf("]", i);
      if (end < 0) throw new Error("bad selector: " + part);
      const body = part.slice(i + 1, end).trim();
      const eq = body.search(/=/);
      if (eq < 0) out.attrs.push({ name: body, value: null });
      else {
        const name = body.slice(0, eq).trim();
        let value = body.slice(eq + 1).trim();
        if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
          value = value.slice(1, -1);
        }
        out.attrs.push({ name, value });
      }
      i = end + 1;
    } else if (c === ":") {
      const m = /^::?([\w-]+)/.exec(part.slice(i));
      if (!m) throw new Error("bad selector: " + part);
      out.pseudos.push(m[1]); i += m[0].length;
    } else {
      throw new Error("bad selector: " + part + " at " + c);
    }
  }
  return out;
}

function parseComplex(sel) {
  const normalized = sel.trim().replace(/\s*>\s*/g, " > ");
  const raw = normalized.split(/\s+/).filter(Boolean);
  const parts = [];
  let comb = null;
  for (let i = 0; i < raw.length; i++) {
    if (raw[i] === ">") { comb = ">"; continue; }
    parts.push({ comb: parts.length ? comb || " " : null, compound: parseCompound(raw[i]) });
    comb = null;
  }
  return parts;
}

class Node {
  constructor() { this.childNodes = []; this.parentNode = null; this._listeners = new Map(); }
  appendChild(node) { node.parentNode = this; this.childNodes.push(node); return node; }
  append(...nodes) { for (const n of nodes.flat()) this.appendChild(n instanceof Node ? n : new TextNode(String(n))); }
  replaceChildren(...nodes) { this.childNodes.forEach((n) => (n.parentNode = null)); this.childNodes = []; this.append(...nodes); }
  get textContent() { return this.childNodes.map((n) => n.textContent).join(""); }
  set textContent(v) { this.replaceChildren(new TextNode(String(v))); }
  get isConnected() { let n = this; while (n.parentNode) n = n.parentNode; return n.tagName === "#DOCUMENT"; }
  addEventListener(type, fn) {
    if (!this._listeners.has(type)) this._listeners.set(type, []);
    this._listeners.get(type).push(fn);
  }
  dispatchEvent(ev) {
    const event = { target: this, currentTarget: this, bubbles: true, defaultPrevented: false, _stopped: false,
      preventDefault() { this.defaultPrevented = true; }, stopPropagation() { this._stopped = true; }, ...ev };
    let n = this;
    while (n) {
      event.currentTarget = n;
      for (const fn of n._listeners.get(event.type) || []) fn.call(n, event);
      if (event._stopped || !event.bubbles) break;
      n = n.parentNode;
    }
    return event;
  }
  click() { this.dispatchEvent({ type: "click" }); }
}

class TextNode extends Node {
  constructor(data) { super(); this.data = data; }
  get textContent() { return this.data; }
  set textContent(v) { this.data = String(v); }
}

class Element extends Node {
  constructor(tag) {
    super();
    this.tag = tag.toLowerCase();
    this.tagName = tag.toUpperCase();
    this._attrs = {};
    this.style = {};
    this.value = "";
    this.open = false;
  }
  setAttribute(name, value) {
    this._attrs[name] = String(value);
    if (name === "id") this.id = String(value);
    if (name === "class") this.className = String(value);
    if (name === "value" && (this.tag === "input" || this.tag === "option")) this.value = String(value);
  }
  getAttribute(name) { return Object.prototype.hasOwnProperty.call(this._attrs, name) ? this._attrs[name] : null; }
  hasAttribute(name) { return Object.prototype.hasOwnProperty.call(this._attrs, name); }
  get id() { return this._attrs.id || ""; }
  set id(v) { this._attrs.id = String(v); }
  get className() { return this._attrs.class || ""; }
  set className(v) { this._attrs.class = String(v); }
  get classList() {
    const self = this;
    const list = () => self.className.split(/\s+/).filter(Boolean);
    const save = (a) => { self.className = [...new Set(a)].join(" "); };
    return {
      add(...names) { save([...list(), ...names]); },
      remove(...names) { save(list().filter((x) => !names.includes(x))); },
      contains(name) { return list().includes(name); },
      toggle(name, force) {
        const on = force === undefined ? !list().includes(name) : !!force;
        if (on) save([...list(), name]); else save(list().filter((x) => x !== name));
        return on;
      },
    };
  }
  get dataset() {
    const self = this;
    return new Proxy({}, {
      get(_, key) {
        const name = "data-" + String(key).replace(/[A-Z]/g, (c) => "-" + c.toLowerCase());
        return self.getAttribute(name) ?? undefined;
      },
      set(_, key, value) {
        const name = "data-" + String(key).replace(/[A-Z]/g, (c) => "-" + c.toLowerCase());
        self.setAttribute(name, value); return true;
      },
    });
  }
  get innerHTML() { throw new Error("innerHTML is forbidden"); }
  set innerHTML(_) { throw new Error("innerHTML is forbidden"); }
  get offsetWidth() { return 0; }
  get isConnected() { let n = this; while (n.parentNode) n = n.parentNode; return n.tagName === "#DOCUMENT"; }
  get elements() {
    const map = {};
    for (const e of this.querySelectorAll("input[name], textarea[name], select[name], button[name]")) {
      const name = e.getAttribute("name");
      if (name && !(name in map)) map[name] = e;
    }
    return new Proxy(map, { get(t, p) { return p in t ? t[p] : undefined; } });
  }
  reset() {}
  focus() {}
  blur() {}
  scrollIntoView() {}
  showModal() { this.open = true; }
  close() { this.open = false; }
  append(...nodes) { super.append(...nodes); }
  after(node) {
    const p = this.parentNode;
    if (!p) return;
    const i = p.childNodes.indexOf(this);
    node.parentNode = p;
    p.childNodes.splice(i + 1, 0, node);
  }
  matches(sel) { return splitSelectorList(sel).some((s) => matchesComplex(this, parseComplex(s))); }
  closest(sel) {
    let n = this;
    while (n && n.tagName) {
      if (n.matches(sel)) return n;
      n = n.parentNode;
    }
    return null;
  }
  querySelectorAll(sel) {
    const matchers = splitSelectorList(sel).map(parseComplex);
    const out = [];
    const walk = (node) => {
      for (const kid of node.childNodes) {
        if (!(kid instanceof Element)) continue;
        if (matchers.some((m) => matchesComplex(kid, m))) out.push(kid);
        walk(kid);
      }
    };
    walk(this);
    return out;
  }
  querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
}

class InputElement extends Element {}
class TextAreaElement extends Element {}

function matchesCompound(el, c) {
  if (!el || !el.tagName || el.tagName === "#DOCUMENT") return false;
  if (c.tag && c.tag !== "*" && el.tag !== c.tag) return false;
  if (c.id && el.id !== c.id) return false;
  for (const cls of c.classes) if (!el.classList.contains(cls)) return false;
  for (const a of c.attrs) {
    if (!el.hasAttribute(a.name)) return false;
    if (a.value !== null && el.getAttribute(a.name) !== a.value) return false;
  }
  for (const p of c.pseudos || []) {
    if (p === "root") { if (el.tag !== "html") return false; }
    else return false;
  }
  return true;
}

function matchesComplex(el, parts) {
  if (!parts.length) return false;
  let i = parts.length - 1;
  if (!matchesCompound(el, parts[i].compound)) return false;
  let cur = el;
  i--;
  while (i >= 0) {
    const comb = parts[i + 1].comb;
    if (comb === ">") {
      cur = cur.parentNode;
      if (!matchesCompound(cur, parts[i].compound)) return false;
    } else {
      let p = cur.parentNode, found = null;
      while (p && p.tagName && p.tagName !== "#DOCUMENT") {
        if (matchesCompound(p, parts[i].compound)) { found = p; break; }
        p = p.parentNode;
      }
      if (!found) return false;
      cur = found;
    }
    i--;
  }
  return true;
}


// Minimal CSS cascade + media evaluation for the layout assertions. Shorthands
// are expanded before cascading, variables and calc() are resolved, and any
// layout value the shim cannot evaluate throws instead of guessing.
function splitTop(text, sep) {
  const out = [];
  let buf = "", quote = null, depth = 0;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quote) { buf += c; if (c === quote && text[i - 1] !== "\\") quote = null; continue; }
    if (c === '"' || c === "'") { quote = c; buf += c; continue; }
    if (c === "(" || c === "[") depth++;
    if (c === ")" || c === "]") depth--;
    if (c === sep && depth === 0) { out.push(buf.trim()); buf = ""; } else buf += c;
  }
  if (buf.trim()) out.push(buf.trim());
  return out;
}

function splitCssValue(text) {
  const out = [];
  let buf = "", quote = null, depth = 0;
  for (const c of String(text).trim()) {
    if (quote) { buf += c; if (c === quote) quote = null; continue; }
    if (c === '"' || c === "'") { quote = c; buf += c; continue; }
    if (c === "(") depth++;
    if (c === ")") depth--;
    if (/\s/.test(c) && depth === 0) {
      if (buf) { out.push(buf); buf = ""; }
    } else buf += c;
  }
  if (buf) out.push(buf);
  return out;
}

function boxLonghands(prefix, value) {
  const p = splitCssValue(value);
  if (p.length < 1 || p.length > 4) throw new Error("bad " + prefix + " shorthand: " + value);
  const [top, right, bottom, left] = p.length === 1 ? [p[0], p[0], p[0], p[0]] :
    p.length === 2 ? [p[0], p[1], p[0], p[1]] :
    p.length === 3 ? [p[0], p[1], p[2], p[1]] : p;
  return [[prefix + "-top", top], [prefix + "-right", right], [prefix + "-bottom", bottom], [prefix + "-left", left]];
}

function expandDeclaration(name, value) {
  if (name === "padding" || name === "margin") return boxLonghands(name, value);
  if (name === "border") {
    let width = "0px";
    for (const token of splitCssValue(value)) {
      if (/^-?\d+(?:\.\d+)?px$/.test(token) || token === "0") { width = token === "0" ? "0px" : token; break; }
      if (token === "thin") { width = "1px"; break; }
      if (token === "medium") { width = "3px"; break; }
      if (token === "thick") { width = "5px"; break; }
    }
    return ["top", "right", "bottom", "left"].map((side) => ["border-" + side + "-width", width]);
  }
  return [[name, value]];
}

function mediaMatches(cond) {
  return cond.split(/\s+and\s+/i).every((piece) => {
    let p = piece.trim();
    if (p.startsWith("(") && p.endsWith(")")) p = p.slice(1, -1).trim();
    let m = /^max-width:\s*(\d+)px$/.exec(p);
    if (m) return VIEWPORT <= Number(m[1]);
    m = /^min-width:\s*(\d+)px$/.exec(p);
    if (m) return VIEWPORT >= Number(m[1]);
    if (/^prefers-reduced-motion:\s*reduce$/.test(p)) return false;
    if (/^prefers-color-scheme:/.test(p)) return false;
    return false;
  });
}

function parseCssRules(text) {
  const css = text.replace(/\/\*[\s\S]*?\*\//g, "");
  const rules = [];
  let order = 0;
  const readBlock = (s, at) => {
    let depth = 0, quote = null;
    for (let i = at; i < s.length; i++) {
      const c = s[i];
      if (quote) { if (c === quote && s[i - 1] !== "\\") quote = null; continue; }
      if (c === '"' || c === "'") { quote = c; continue; }
      if (c === "{") depth++;
      else if (c === "}") { depth--; if (depth === 0) return { body: s.slice(at + 1, i), end: i + 1 }; }
    }
    return { body: s.slice(at + 1), end: s.length };
  };
  const parse = (s) => {
    let i = 0;
    while (i < s.length) {
      while (i < s.length && /\s/.test(s[i])) i++;
      if (i >= s.length) break;
      const start = i;
      let quote = null, paren = 0;
      while (i < s.length) {
        const c = s[i];
        if (quote) { if (c === quote && s[i - 1] !== "\\") quote = null; i++; continue; }
        if (c === '"' || c === "'") { quote = c; i++; continue; }
        if (c === "(") paren++;
        if (c === ")") paren--;
        if (c === "{" && paren === 0) break;
        if (c === ";" && paren === 0) { i++; break; }
        i++;
      }
      if (i >= s.length) break;
      if (s[i] === ";") { i++; continue; }
      if (s[i] !== "{") break;
      const prelude = s.slice(start, i).trim();
      const { body, end } = readBlock(s, i);
      i = end;
      const lower = prelude.toLowerCase();
      if (lower.startsWith("@media")) {
        if (mediaMatches(prelude.slice(6).trim())) parse(body);
      } else if (lower.startsWith("@")) {
        // keyframes and other at-rules are not needed for the layout check
      } else {
        const decls = {};
        for (const part of splitTop(body, ";")) {
          const colon = part.indexOf(":");
          if (colon < 0) continue;
          const name = part.slice(0, colon).trim().toLowerCase();
          let value = part.slice(colon + 1).trim();
          let important = false;
          if (/!important\s*$/i.test(value)) {
            important = true;
            value = value.replace(/!important\s*$/i, "").trim();
          }
          if (!name || !value) continue;
          for (const [longhand, val] of expandDeclaration(name, value)) {
            decls[longhand] = { value: val, important };
          }
        }
        for (const sel of splitSelectorList(prelude)) {
          try {
            rules.push({ parts: parseComplex(sel), decls, order: order++, isRoot: sel.trim() === ":root" });
          } catch (_) {
            // Selectors the shim cannot parse do not match any checked element.
          }
        }
      }
    }
  };
  parse(css);
  return rules;
}

function specificity(parts) {
  let a = 0, b = 0, c = 0;
  for (const p of parts) {
    const comp = p.compound;
    if (comp.id) a++;
    b += comp.classes.length + comp.attrs.length + (comp.pseudos || []).length;
    if (comp.tag && comp.tag !== "*") c++;
  }
  return a * 10000 + b * 100 + c;
}

const cssRules = parseCssRules(appCss);
const rootVars = {};
for (const rule of cssRules) {
  if (!rule.isRoot) continue;
  for (const [name, decl] of Object.entries(rule.decls)) {
    if (name.startsWith("--")) rootVars[name] = decl.value;
  }
}

function findFunction(s, name) {
  let from = 0;
  while (from < s.length) {
    const i = s.indexOf(name + "(", from);
    if (i < 0) return null;
    const before = i === 0 ? "" : s[i - 1];
    if (/[\w-]/.test(before)) { from = i + 1; continue; }
    const open = i + name.length;
    let depth = 0, quote = null;
    for (let j = open; j < s.length; j++) {
      const c = s[j];
      if (quote) { if (c === quote && s[j - 1] !== "\\") quote = null; continue; }
      if (c === '"' || c === "'") { quote = c; continue; }
      if (c === "(") depth++;
      else if (c === ")") {
        depth--;
        if (depth === 0) return { start: i, open, close: j };
      }
    }
    throw new Error("unclosed " + name + "(");
  }
  return null;
}

function replaceFunction(s, name, fn) {
  while (true) {
    const hit = findFunction(s, name);
    if (!hit) return s;
    const arg = s.slice(hit.open + 1, hit.close);
    s = s.slice(0, hit.start) + fn(arg) + s.slice(hit.close + 1);
  }
}

function evalCalc(expr, seen) {
  const expanded = resolveCssValue(expr, seen);
  const tokens = expanded.replace(/\s*([+\-*/])\s*/g, " $1 ").trim().split(/\s+/).filter(Boolean);
  if (!tokens.length) throw new Error("empty calc(" + expr + ")");
  let total = 0, sign = 1, terms = 0;
  for (const token of tokens) {
    if (token === "+") { sign = 1; continue; }
    if (token === "-") { sign = -1; continue; }
    if (token === "*" || token === "/") throw new Error("unsupported calc operator in " + expr);
    const m = /^(\d+(?:\.\d+)?)(px)?$/.exec(token.replace(/^-/, ""));
    if (!m) throw new Error("unresolved calc term: " + token + " in " + expr);
    if (m[2] !== "px" && Number(m[1]) !== 0) throw new Error("calc term is not a px length: " + token);
    const negative = token.startsWith("-") ? -1 : 1;
    total += sign * negative * Number(m[1]);
    sign = 1;
    terms++;
  }
  if (!terms) throw new Error("empty calc(" + expr + ")");
  return total + "px";
}

function resolveCssValue(raw, seen = new Set()) {
  let s = String(raw).trim();
  s = replaceFunction(s, "env", (arg) => {
    const name = arg.trim();
    if (/^safe-area-inset-(top|right|bottom|left)$/.test(name)) return "0px";
    throw new Error("unresolved env(" + name + ")");
  });
  s = replaceFunction(s, "var", (arg) => {
    const parts = splitTop(arg, ",");
    const name = parts[0].trim();
    if (!name.startsWith("--")) throw new Error("bad CSS variable " + name);
    if (seen.has(name)) throw new Error("cyclic CSS variable " + name);
    if (Object.prototype.hasOwnProperty.call(rootVars, name)) {
      const next = new Set(seen);
      next.add(name);
      return resolveCssValue(rootVars[name], next);
    }
    if (parts.length > 1) return resolveCssValue(parts.slice(1).join(","), seen);
    throw new Error("unresolved CSS variable " + name);
  });
  s = replaceFunction(s, "calc", (arg) => evalCalc(arg, seen));
  return s;
}

const INHERITED = new Set(["overflow-wrap", "word-break", "white-space", "font-size", "font-weight", "font-family", "line-height", "color", "text-align"]);

function getComputedStyle(el) {
  const cascaded = new Map();
  const add = (name, value, important, spec, ord) => {
    const prev = cascaded.get(name);
    const rank = (important ? 1e9 : 0) + spec * 1000 + ord;
    if (!prev || rank >= prev.rank) cascaded.set(name, { value, important, rank });
  };
  for (const rule of cssRules) {
    if (!matchesComplex(el, rule.parts)) continue;
    const spec = specificity(rule.parts);
    for (const [name, decl] of Object.entries(rule.decls)) {
      add(name, decl.value, decl.important, spec, rule.order);
    }
  }
  for (const [name, value] of Object.entries(el.style || {})) {
    if (value !== "") add(name, String(value), false, 10000, 1e6);
  }
  const out = {};
  if (el.parentNode && el.parentNode.tagName && el.parentNode.tagName !== "#DOCUMENT") {
    const parent = getComputedStyle(el.parentNode);
    for (const name of INHERITED) if (parent[name] !== undefined) out[name] = parent[name];
  }
  const defaults = {
    "box-sizing": "content-box", display: "block", position: "static", "flex-wrap": "nowrap",
    "min-width": "auto", "overflow-wrap": "normal", "word-break": "normal", "white-space": "normal",
    width: "auto", "max-width": "none",
    "padding-top": "0", "padding-right": "0", "padding-bottom": "0", "padding-left": "0",
    "border-top-width": "0", "border-right-width": "0", "border-bottom-width": "0", "border-left-width": "0",
  };
  for (const [name, value] of Object.entries(defaults)) if (!(name in out)) out[name] = value;
  for (const [name, entry] of cascaded) {
    try {
      out[name] = resolveCssValue(entry.value);
    } catch (err) {
      throw new Error("cannot resolve CSS " + name + "=" + entry.value + ": " + err.message);
    }
  }
  out.getPropertyValue = (name) => out[name.toLowerCase()] ?? "";
  return out;
}

function pxOf(value) {
  const s = String(value === undefined || value === null ? "" : value).trim();
  if (s === "0") return 0;
  const m = /^(-?\d+(?:\.\d+)?)px$/.exec(s);
  if (m) return Number(m[1]);
  throw new Error("unresolved CSS length: " + JSON.stringify(value));
}

function paddingOf(cs) {
  return {
    top: pxOf(cs["padding-top"]),
    right: pxOf(cs["padding-right"]),
    bottom: pxOf(cs["padding-bottom"]),
    left: pxOf(cs["padding-left"]),
  };
}

function borderOf(cs) {
  return { left: pxOf(cs["border-left-width"]), right: pxOf(cs["border-right-width"]) };
}

function parseHTML(html) {
  const docRoot = new Element("#document");
  docRoot.tagName = "#DOCUMENT";
  const stack = [docRoot];
  let i = 0;
  while (i < html.length) {
    if (html.startsWith("<!--", i)) {
      const end = html.indexOf("-->", i + 4);
      i = end < 0 ? html.length : end + 3;
      continue;
    }
    if (html[i] === "<") {
      if (html[i + 1] === "!") {
        const end = html.indexOf(">", i);
        i = end < 0 ? html.length : end + 1;
        continue;
      }
      if (html[i + 1] === "/") {
        const end = html.indexOf(">", i);
        const tag = html.slice(i + 2, end).trim().toLowerCase();
        for (let k = stack.length - 1; k > 0; k--) {
          if (stack[k].tag === tag) { stack.length = k; break; }
        }
        i = end + 1;
        continue;
      }
      let j = i + 1, quote = null;
      while (j < html.length) {
        const c = html[j];
        if (quote) { if (c === quote) quote = null; }
        else if (c === '"' || c === "'") quote = c;
        else if (c === ">") break;
        j++;
      }
      const body = html.slice(i + 1, j).trim();
      const selfClosing = body.endsWith("/");
      const tagName = /^(<)?([a-zA-Z0-9:-]+)/.exec(body)[2].toLowerCase();
      const attrs = parseAttrs(body.slice(tagName.length).replace(/\/$/, ""));
      let el;
      if (tagName === "input") el = new InputElement(tagName);
      else if (tagName === "textarea") el = new TextAreaElement(tagName);
      else el = new Element(tagName);
      for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, v);
      stack[stack.length - 1].appendChild(el);
      if (!VOID.has(tagName) && !selfClosing) stack.push(el);
      i = j + 1;
    } else {
      let j = html.indexOf("<", i);
      if (j < 0) j = html.length;
      const text = decode(html.slice(i, j));
      if (text) stack[stack.length - 1].appendChild(new TextNode(text));
      i = j;
    }
  }
  return docRoot;
}

const rootNode = parseHTML(indexHtml);
const htmlEl = rootNode.childNodes.find((n) => n.tagName === "HTML");
htmlEl.parentNode = rootNode;
const document = {
  title: "",
  hidden: false,
  documentElement: htmlEl,
  body: htmlEl.querySelector("body"),
  createElement(tag) {
    if (tag === "input") return new InputElement(tag);
    if (tag === "textarea") return new TextAreaElement(tag);
    return new Element(tag);
  },
  createTextNode: (text) => new TextNode(String(text)),
  getElementById: (id) => htmlEl.querySelector("#" + id),
  querySelector: (sel) => htmlEl.querySelector(sel),
  querySelectorAll: (sel) => htmlEl.querySelectorAll(sel),
  addEventListener() {},
};

const NOW = 1798705000000;
const flowDir = "/home/danwid/ai/taure/demo";
const LONG_DIR = "/home/danwid/ai/taure/" + "unbrokenpathsegment".repeat(8) + "-flow-20261231-080957-46";
const LONG_TOKEN = "x".repeat(110);
const LONG_GOAL = "Make flows need fewer operator touches without raising reversals, even when a path is " + LONG_TOKEN;
const session = (id, extra = {}) => ({
  id, state: "idle", title: "Session " + id, agent: "pi", model: "deepseek", dir: flowDir,
  turns: 3, cost: 0.25, idle: 120, flow: null, request: null,
  charter: { purpose: "Do the work", parent: "operator" }, ...extra,
});
const flow = (id, extra = {}) => ({
  id, kind: "build", state: "authoring", reason: "", dir: flowDir, branch: "flow/" + id,
  cost: 0.5, turns: 2, round: 1, session: id, parent: null, pr: null, order: "",
  started: NOW - 600000, ...extra,
});

const thread = (id, extra = {}) => ({
  id, title: "A thread", from: "operator", to: null, flow: null, goal: null, dir: null,
  wake: null, woke: null, status: "open", opened: NOW - 3600000, count: 2, read: 1,
  unread: 1, last: { from: "57", at: NOW - 120000 }, ...extra,
});

const sample = {
  version: 7,
  deck: {
    seq: 1,
    cards: [{
      id: "c-pending-22", from: "52", kind: "merge",
      title: "Flow 22 (docs) is done",
      body: "Kind: docs\nWhy: merged", options: ["Merge", "Hold"],
      recommend: 1, dissent: [], risk: "medium", status: "pending", choice: 1, note: "",
      deliver_at: NOW + 5000, delivery: null, key: "merge:22", link: null,
      thread: "t-steward", files: [], act: { type: "merge", flow: 22 },
      created: NOW - 20000,
    }, {
      id: "c-gate-21", from: "51", kind: "gate",
      title: "Flow 21 (build) is at its gate",
      body: "Kind: build\nWhy: checks passed", options: ["Approve", "Reject", "Send back"],
      recommend: 1, dissent: [], risk: "high", status: "open", choice: null, note: "",
      deliver_at: null, delivery: null, key: "gate:21", link: "https://github.com/Taure/demo/pull/7",
      thread: "t-steward", files: [], act: { type: "gate", flow: 21 },
      created: NOW - 30000,
    }],
    recent: [],
    charters: [],
    threads: [
      thread("t-steward", {
        title: "Make flows need fewer touches",
        to: 50, flow: 20, goal: LONG_GOAL,
        dir: LONG_DIR, wake: "09:00", unread: 1, read: 3, count: 4,
        last: { from: "50", at: NOW - 60000 },
      }),
      thread("t-idle", {
        title: "Keep the docs tidy",
        to: 60, flow: 30, goal: "Every module has a working moduledoc.",
        dir: "/home/danwid/ai/taure/docs", unread: 0, read: 2, count: 2,
        last: { from: "operator", at: NOW - 900000 },
      }),
      thread("t-plain", {
        title: "Stuck on the schema", from: "57", to: 57, unread: 2, read: 1, count: 3,
        last: { from: "57", at: NOW - 1000 },
      }),
      thread("t-closed", {
        title: "Old question", from: "57", to: 57, status: "closed", unread: 0, read: 1, count: 1,
        last: { from: "operator", at: NOW - 7200000 },
      }),
      thread("t-closed-goal", {
        title: "Finished goal", to: 70, flow: 90, goal: "Leave the old area tidy.",
        dir: "/home/danwid/ai/taure/old", status: "closed", unread: 0, read: 1, count: 1,
        last: { from: "operator", at: NOW - 3600000 },
      }),
    ],
  },
  fleet: {
    error: null,
    at: NOW,
    roots: ["/home/danwid/ai/taure"],
    sessions: [
      session(50, { title: "Steward conductor", state: "working", flow: 20, turns: 5, cost: 1.5 }),
      session(51, { title: "Flow 21 author", flow: 21, state: "waiting", request: "allow run tests?" }),
      session(52, { title: "Flow 22 author", flow: 22 }),
      session(60, { title: "Docs conductor", state: "idle", flow: 30 }),
      session(57, { title: "Schema author", state: "idle", flow: null }),
      session(58, { title: "Schema helper", state: "idle", flow: null,
        charter: { purpose: "Help 57 with the schema", parent: "57" } }),
      session(59, { title: "Orphaned helper", state: "idle", flow: null,
        charter: { purpose: "Help a session that is gone", parent: "999" } }),
    ],
    flows: [
      flow(20, { kind: "conduct", state: "working", parent: null, session: 50, cost: 0.4 }),
      flow(21, { kind: "build", state: "at_gate", parent: 20, session: 51, cost: 1.25, reason: "checks passed", pr: "https://github.com/Taure/demo/pull/7" }),
      flow(22, { kind: "docs", state: "done", parent: 20, session: 52, cost: 0.5, reason: "merged" }),
      flow(30, { kind: "conduct", state: "authoring", parent: null, session: 60, cost: 0.2 }),
      flow(31, { kind: "task", state: "authoring", parent: 30, session: 61, cost: 0.1 }),
      flow(40, { kind: "conduct", state: "at_gate", parent: null, session: 67, cost: 0.3, reason: "plan ready", dir: "/home/danwid/ai/taure/external" }),
      flow(90, { kind: "conduct", state: "done", parent: null, session: 70, cost: 0.1, reason: "merged" }),
    ],
  },
};

const posts = [];
const fullThread = (id) => {
  const base = sample.deck.threads.find((t) => t.id === id) || sample.deck.threads[0];
  return {
    ...base,
    messages: [
      { n: 1, from: base.from === "operator" ? "operator" : base.from, text: "What should this do?", at: NOW - 300000, delivery: null },
      { n: 2, from: String(base.to || 57), text: "Here is the plan.", at: NOW - 100000, delivery: null },
    ],
  };
};

const context = vm.createContext({
  console,
  document,
  window: {
    isSecureContext: false,
    location: { protocol: "http:" },
    scrollTo() {},
    focus() {},
  },
  location: { hash: "", pathname: "/", protocol: "http:", reload() {} },
  history: { replaceState() {} },
  localStorage: {
    _data: { "kanpan.token": "test-token" },
    getItem(k) { return Object.prototype.hasOwnProperty.call(this._data, k) ? this._data[k] : null; },
    setItem(k, v) { this._data[k] = String(v); },
    removeItem(k) { delete this._data[k]; },
  },
  navigator: {},
  Node,
  Element,
  HTMLInputElement: InputElement,
  HTMLTextAreaElement: TextAreaElement,
  URLSearchParams,
  CSS: { escape: (s) => String(s).replace(/[^a-zA-Z0-9_-]/g, (c) => "\\" + c) },
  atob: globalThis.atob,
  btoa: globalThis.btoa,
  matchMedia: (q) => ({ matches: /max-width/.test(q) && Number((/max-width:\s*(\d+)px/.exec(q) || [0, 0])[1]) >= VIEWPORT }),
  setInterval: () => 0,
  clearInterval: () => {},
  setTimeout: (fn) => { return 0; },
  clearTimeout: () => {},
  requestAnimationFrame: () => 0,
  confirm: () => true,
  prompt: () => null,
  FormData: class { constructor() {} get() { return ""; } entries() { return [][Symbol.iterator](); } },
  fetch: async (path, opts = {}) => {
    if (path === "/api/state") {
      return { status: 200, ok: true, statusText: "OK", json: async () => sample };
    }
    if (path.startsWith("/api/wait")) return new Promise(() => {});
    if (path.startsWith("/api/threads/") && opts.method !== "POST") {
      return { status: 200, ok: true, statusText: "OK", json: async () => fullThread(decodeURIComponent(path.split("/").pop())) };
    }
    if (opts.method === "POST") {
      posts.push({ path, body: opts.body ? JSON.parse(opts.body) : null });
      return { status: 200, ok: true, statusText: "OK", json: async () => ({ ok: true }) };
    }
    return { status: 200, ok: true, statusText: "OK", json: async () => ({}) };
  },
});
context.globalThis = context;
context.window.document = document;
context.window.navigator = context.navigator;
context.window.localStorage = context.localStorage;
context.window.location = context.location;
context.window.history = context.history;
context.window.fetch = context.fetch;

const settle = async (n = 10) => {
  for (let i = 0; i < n; i++) await new Promise((r) => setImmediate(r));
};

vm.runInContext(appJs, context, { filename: "priv/static/assets/app.js" });
await settle();

let failures = 0;
const check = (ok, msg) => {
  if (!ok) { failures++; console.error("FAIL: " + msg); }
  else console.log("ok: " + msg);
};

const threads = document.getElementById("threads");
const cards = threads.querySelectorAll(".steward, .thread");
check(cards.length === 5, "five thread/steward rows render (three open and two closed)");
const order = cards.slice(0, 3).map((e) => (e.querySelector(".title") || e).textContent.trim());
check(order[0] === "Make flows need fewer touches", "waiting steward floats to the top");
check(order[1] === "Stuck on the schema",
  "plain no-flow thread is not lifted by an unrelated root at_gate flow");
check(order[2] === "Keep the docs tidy", "idle steward comes after what needs the operator");

const steward = cards.find((e) => e.classList.contains("steward") && e.textContent.includes("Make flows need fewer touches"));
const idle = cards.find((e) => e.classList.contains("steward") && e.textContent.includes("Keep the docs tidy"));
const plain = cards.find((e) => e.classList.contains("thread") && e.textContent.includes("Stuck on the schema"));
const closedGoal = cards.find((e) => e.classList.contains("thread") && e.textContent.includes("Finished goal"));
check(!!steward && !!idle && !!plain, "goal threads are stewards and non-goal threads keep plain rows");
const closedSub = closedGoal && closedGoal.querySelector(".sub");
check(closedGoal && !closedGoal.classList.contains("steward") &&
  !closedGoal.textContent.includes("Open proposals") && closedSub &&
  /^goal · \d+ flows?/.test(closedSub.textContent),
  "a closed goal stays a plain row under Closed with its progress subtitle");
check(!threads.hasAttribute("aria-live"), "the list is not an aria-live region that re-announces every render");

check(steward && steward.querySelector(".charter .text").textContent.trim() === LONG_GOAL,
  "steward shows its charter (done when)");
check(steward.querySelector(".sub").textContent.includes(LONG_DIR) &&
  steward.textContent.includes(LONG_TOKEN), "steward renders long unbroken dir and charter text");
const workText = steward.querySelector(".flows").textContent;
check(workText.includes("#20") && workText.includes("conductor") && workText.includes("working"),
  "steward current work shows the conductor and its state");
check(workText.includes("#21") && workText.includes("build") && workText.includes("at_gate") &&
  workText.includes("checks passed"), "steward current work shows a flow and its state");
check(workText.includes("#22") && workText.includes("done") && workText.includes("merged"),
  "steward current work shows a finished flow");
const pr = steward.querySelector(".flow-line a");
check(pr && pr.href === "https://github.com/Taure/demo/pull/7", "steward flow keeps its pull request link");
const propText = steward.querySelector(".proposals").textContent;
check(propText.includes("Open proposals") && propText.includes("Flow 21 (build) is at its gate") &&
  propText.includes("1 card before it on the deck") && propText.includes("recommended: Approve"),
  "steward proposal position follows the pending-first deck order");
check(propText.includes("Flow 22 (docs) is done") &&
  propText.includes("on top of the deck, in its veto window") && propText.includes("recommended: Merge"),
  "a pending proposal is described as the top card in its veto window");
check(idle.querySelector(".proposals").textContent.includes("Nothing waits on you."),
  "steward without proposals says so");
check(!plain.querySelector(".charter") && !plain.textContent.includes("Current work") &&
  !plain.textContent.includes("Open proposals"), "a thread without a goal stays a plain thread");

// Opening a steward exposes the same charter, proposals and work beside the messages.
steward.dispatchEvent({ type: "click" });
await settle();
check(!document.getElementById("talk-view").classList.contains("hidden"), "clicking a steward opens its thread");
check(document.getElementById("talk-done").textContent === LONG_GOAL, "thread view keeps the charter");
check(document.getElementById("talk-waits").textContent.includes("Flow 21 (build) is at its gate"),
  "thread view shows open proposals");
check(document.getElementById("talk-work").textContent.includes("#21") &&
  document.getElementById("talk-work").textContent.includes("at_gate"), "thread view shows current work");
check(posts.some((p) => p.path === "/api/threads/t-steward/read" && p.body.n === 4),
  "opening a steward still marks the thread read (ADR 0007)");

// Layout at 360 px: resolve the real CSS cascade for the rendered steward and
// check the box model of the phone column and every part inside it.
const main = document.querySelector("main");
const mainCs = getComputedStyle(main);
const mainPad = paddingOf(mainCs);
check(mainPad.left === 10 && mainPad.right === 10,
  "the 400 px phone rule applies to main at 360 px");
const rootCs = getComputedStyle(document.documentElement);
const nav = pxOf(rootCs["--nav"]);
const tabsCs = getComputedStyle(document.querySelector(".tabs"));
check(nav === 58 && tabsCs.position === "fixed" && tabsCs.bottom === "0",
  "the phone tab bar is fixed over a 58 px nav clearance");
check(mainPad.bottom >= nav && mainPad.bottom === 10 + nav,
  "main bottom padding clears the fixed phone tab bar (" + mainPad.bottom + " px)");
const stewardCs = getComputedStyle(steward);
const stewardPad = paddingOf(stewardCs);
const stewardBorder = borderOf(stewardCs);
const inner = VIEWPORT - mainPad.left - mainPad.right - stewardPad.left - stewardPad.right -
  stewardBorder.left - stewardBorder.right;
check(stewardCs["box-sizing"] === "border-box" && inner > 0 && inner < VIEWPORT,
  "steward card fits inside the 360 px content column (" + inner + " px inner)");
check(stewardPad.left === 12 && stewardPad.right === 12,
  "the 400 px phone rule applies to the steward card at 360 px");
check(parseFloat(stewardCs["min-width"]) === 0 && stewardCs["overflow-wrap"] === "anywhere",
  "steward card can shrink and wrap its long dir and charter");
const titleRowCs = getComputedStyle(steward.querySelector(".title-row"));
check(titleRowCs.display === "flex" && titleRowCs["flex-wrap"] === "wrap" &&
  parseFloat(titleRowCs["min-width"]) === 0, "steward header row wraps inside the card");
const flowHeadCs = getComputedStyle(steward.querySelector(".flow-head"));
check(flowHeadCs.display === "flex" && flowHeadCs["flex-wrap"] === "wrap" &&
  parseFloat(flowHeadCs["min-width"]) === 0, "steward flow row wraps inside the card");
const charterCs = getComputedStyle(steward.querySelector(".charter .text"));
check(charterCs["overflow-wrap"] === "anywhere" && charterCs["white-space"] === "pre-wrap",
  "the long unbroken charter can wrap anywhere and keeps line breaks");
const longEls = [
  steward.querySelector(".title"), steward.querySelector(".sub"), steward.querySelector(".charter .text"),
  steward.querySelector(".flow-line"), steward.querySelector(".flow-meta"),
  steward.querySelector(".proposal .p-title"), steward.querySelector(".proposal .p-meta"),
];
check(longEls.every((e) => /^(anywhere|break-word)$/.test(getComputedStyle(e)["overflow-wrap"]) ||
  getComputedStyle(e)["word-break"] === "break-word"),
  "every steward text block that can hold a path or title wraps anywhere");
const proposalCs = getComputedStyle(steward.querySelector(".proposal"));
check(proposalCs.width === "100%" && proposalCs["box-sizing"] === "border-box" &&
  parseFloat(proposalCs["min-width"]) === 0, "proposal button fits the card at 100% border-box width");
const tooWide = [steward, ...steward.querySelectorAll("*")].filter((e) => {
  const c = getComputedStyle(e);
  const width = /^\d+(\.\d+)?px$/.test(c.width) ? pxOf(c.width) : null;
  const minWidth = /^\d+(\.\d+)?px$/.test(c["min-width"]) ? pxOf(c["min-width"]) : null;
  return (width !== null && width > inner) || (minWidth !== null && minWidth > inner) ||
    c["white-space"] === "nowrap";
});
check(tooWide.length === 0, "no steward element demands more than the 360 px column or nowrap");
check(mediaMatches("print") === false && mediaMatches("(orientation: landscape)") === false,
  "unknown media conditions do not match silently");
// The fleet tree nests a loose session under the session that opened it, and
// keeps a session flat when its parent is gone (ADR 0014).
const ancestors = (node) => {
  const out = [];
  for (let p = node && node.parentNode; p; p = p.parentNode) out.push(p);
  return out;
};
const s57 = document.getElementById("s-57");
const s58 = document.getElementById("s-58");
const s59 = document.getElementById("s-59");
check(!!s57 && !!s58 && ancestors(s58).includes(s57.parentNode) && !ancestors(s58).includes(s57),
  "a loose session nests inside the list item of the session that opened it");
check(!!s59 && s57 && !ancestors(s59).includes(s57.parentNode),
  "a session whose parent is gone stays flat in the tree");
check(!/innerHTML|outerHTML|insertAdjacentHTML/.test(appJs), "the screen never uses innerHTML");
check(indexHtml.includes("Content-Security-Policy") && !/<script(?![^>]*\bsrc=)[^>]*>/.test(indexHtml),
  "no inline scripts are introduced");

if (failures) {
  console.error(failures + " UI check(s) failed");
  process.exit(1);
}
console.log("ui_check: all checks passed (viewport " + VIEWPORT + " px)");
