// Linux: the app's page is WebKit, which Playwright cannot attach to. This gives the tests the part of Playwright's page they use, over WebKitWebDriver (package webkit2gtk-driver).
// Needs a display with a window manager (test/linux.sh starts one). The film's page is a frame of the same origin: "frame" below means its window.
import { execFileSync, spawn } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
const wait = (ms) => new Promise((r) => setTimeout(r, ms)), KEYS = { Escape: '\uE00C', Enter: '\uE007', Tab: '\uE004', Backspace: '\uE003', ' ': ' ', Space: ' ', ArrowLeft: '\uE012', ArrowUp: '\uE013', ArrowRight: '\uE014', ArrowDown: '\uE015', Home: '\uE011', End: '\uE010', Delete: '\uE017', PageUp: '\uE00E', PageDown: '\uE00F', F11: '\uE03B', Shift: '\uE008', Control: '\uE009', Alt: '\uE00A', Meta: '\uE03D' };
/** Runs in the page: CSS plus :visible, :has-text("…") and ">>", as Playwright reads them. */
const FIND = `const vis = (e) => { const r = e.getBoundingClientRect(), s = getComputedStyle(e); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden'; }, norm = (x) => x.replace(/\\s+/g, ' ').trim().toLowerCase();
const cut = (s, on) => { const out = ['']; let d = 0, q = ''; for (let i = 0; i < s.length; i++) { const c = s[i]; if (q) { if (c === q) q = ''; } else if (c === '"' || c === "'") q = c; else if ('(['.includes(c)) d++; else if (')]'.includes(c)) d--; else if (!d && s.startsWith(on, i)) { out.push(''); i += on.length - 1; continue; } out[out.length - 1] += c; } return out.map((x) => x.trim()); };
const css = (root, s) => { const m = /:has-text\\("([^"]*)"\\)|:visible/.exec(s); if (!m) return [...root.querySelectorAll(root.nodeType === 9 ? s : ':scope ' + s)]; const l = css(root, s.slice(0, m.index) || '*').filter((e) => (m[1] === undefined ? vis(e) : norm(e.textContent).includes(norm(m[1])))), rest = s.slice(m.index + m[0].length); return !rest ? l : /^[\\s>+~]/.test(rest) ? l.flatMap((e) => css(e, rest)) : l.filter((e) => e.matches('*' + rest)); };
const one = (root, s) => { const set = new Set(cut(s, ',').flatMap((x) => cut(x, '>>').reduce((l, y) => (/^nth=/.test(y) ? l.slice(+y.slice(4), +y.slice(4) + 1) : l.flatMap((r) => css(r, y))), [root]))); return [...set].sort((a, b) => (a.compareDocumentPosition(b) & 4 ? -1 : 1)); };
const find = (steps, from = [document]) => steps.reduce((l, s) => ('has' in s ? l.filter((e) => find(s.has, [e]).length) : 'css' in s ? [...new Set(l.flatMap((r) => one(r, s.css)))] : 'text' in s ? l.filter((e) => norm(e.textContent).includes(norm(s.text))) : 're' in s ? l.filter((e) => new RegExp(s.re, s.flags).test(e.textContent)) : 'el' in s ? [window.__el[s.el]] : l.at(s.nth) ? [l.at(s.nth)] : []), from);`;
class Loc {
  constructor(f, steps) { this.f = f; this.steps = steps; } and(s) { return new Loc(this.f, [...this.steps, ...s]); }
  first() { return this.and([{ nth: 0 }]); } last() { return this.and([{ nth: -1 }]); } nth(n) { return this.and([{ nth: n }]); }
  filter(o) { const t = o.hasText; return (o.has ? this.and([{ has: o.has.steps }]) : this).and(t === undefined ? [] : [t instanceof RegExp ? { re: t.source, flags: t.flags } : { text: t }]); } locator(s, o = {}) { return this.and([{ css: s }]).filter(o); }
  run(body, arg) { return this.f.script(`${FIND} const l = find(${JSON.stringify(this.steps)}), e = l[0];`, body, arg); }
  async need(body, arg, ms = this.f.p.limit) { const end = Date.now() + ms; for (;;) { const r = await this.run(`if (!e) return null; return { v: (${body})(e, arg) };`, arg); if (r) return r.v; if (Date.now() > end) throw new Error('not found: ' + JSON.stringify(this.steps)); await wait(80); } }
  count() { return this.run('return l.length;'); } isVisible() { return this.run('return !!e && vis(e);'); }
  waitFor(o = {}) { return this.f.poll(() => this.run(o.state === 'attached' ? 'return !!e;' : o.state === 'hidden' ? 'return !e || !vis(e);' : 'return !!e && vis(e);'), o.timeout, JSON.stringify(this.steps)); }
  evaluate(fn, arg) { return this.need(String(fn), arg); } evaluateAll(fn, arg) { return this.run(`return (${fn})(l, arg);`, arg); }
  innerText() { return this.need('(e) => e.innerText'); } textContent() { return this.need('(e) => e.textContent'); } inputValue() { return this.need('(e) => e.value'); } getAttribute(n) { return this.need('(e, n) => e.getAttribute(n)', n); }
  boundingBox() { return this.need('(e) => { const r = e.getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height }; }'); }
  /** The middle of the element once it stands still and nothing lies over it. */
  async spot(o = {}) {
    let was = '', why = 'not found'; const end = Date.now() + (o.timeout ?? this.f.p.limit);
    while (Date.now() < end) {
      const r = await this.run(`if (!e) return { why: 'not found' }; if (!vis(e)) return { why: 'not visible' }; for (let q = e; q; q = q.parentElement) if (q.getAnimations().some((a) => a.playState === 'running' && a.effect?.getComputedTiming().iterations !== Infinity)) return { why: 'moving' }; let b = e.getBoundingClientRect(); if (b.top < 0 || b.bottom > innerHeight || b.left < 0 || b.right > innerWidth) { e.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' }); b = e.getBoundingClientRect(); }
        const x = b.x + b.width / 2, y = b.y + b.height / 2, h = document.elementFromPoint(x, y); return { x, y, why: h && (e.contains(h) || h.contains(e) && h.closest('label,a,button') === e.closest('label,a,button')) ? '' : 'covered by ' + (h?.outerHTML.slice(0, 120) ?? 'nothing') };`);
      why = r.why; const at = `${r.x},${r.y}`; if ((!why || o.force && r.x) && at === was) return r; was = at; await wait(60);
    }
    throw new Error(`${why}: ${JSON.stringify(this.steps)}`);
  }
  async hover(o) { const s = await this.spot(o); await this.f.p.mouse.move(s.x, s.y); } async click(o = {}) { const s = await this.spot(o); await this.f.p.mouse.click(s.x, s.y, o); }
  async fill(v) { await this.need(`(e, v) => { e.focus(); Object.getOwnPropertyDescriptor(e.constructor.prototype, 'value').set.call(e, v); e.dispatchEvent(new InputEvent('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); }`, String(v)); }
  async selectOption(v) { await this.need(`(e, v) => { e.value = v; e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); }`, String(v)); }
  async pressSequentially(t) { await this.need('(e) => e.focus()'); for (const c of t) await this.f.p.keyboard.press(c); }
}
class Frame {
  constructor(p, inner) { this.p = p ?? this; this.inner = inner; }
  url() { return this.inner ? 'player/index.html' : 'tauri://localhost/'; }
  /** The page's own rules forbid eval, so the code is part of the script; names like \`document\` are those of the frame. */
  async script(head, body, arg) {
    const r = await this.p.wd('POST', '/execute/async', { script: `const arg = arguments[0], done = arguments[arguments.length - 1], inner = ${this.inner}, frame = () => document.getElementById('orbo-player')?.contentWindow;
      (async () => { for (let i = 0; inner && !frame()?.document?.getElementById('stage'); i++) { if (i > 150) throw new Error('no player page'); await new Promise((r) => setTimeout(r, 100)); } const W = inner ? frame() : window; return (async (window, document, location, localStorage, getComputedStyle, innerWidth, innerHeight) => { ${head} ${body} })(W, W.document, W.location, W.localStorage, W.getComputedStyle.bind(W), W.innerWidth, W.innerHeight); })().then((v) => done({ v: v === undefined ? null : v }), (e) => done({ e: String(e?.stack || e) }));`, args: [arg ?? null] });
    if (r?.e) throw new Error('in the page: ' + r.e); return r?.v ?? null;
  }
  evaluate(fn, arg) { return this.script('', typeof fn === 'string' ? `return (${fn});` : `return (${fn})(arg);`, arg); }
  async poll(f, ms = this.p.limit, what = '') { const end = Date.now() + ms; for (;;) { const v = await f(); if (v) return v; if (Date.now() > end) throw new Error('timeout: ' + what); await wait(80); } }
  waitForFunction(fn, arg, o = {}) { return this.poll(() => this.evaluate(fn, arg), o.timeout, String(fn)); } waitForTimeout(ms) { return wait(ms); }
  locator(s, o = {}) { return new Loc(this, [{ css: s }]).filter(o); }
  async $(s) { const n = await this.locator(s).run('if (!e) return null; (window.__el ??= []).push(e); return { n: window.__el.length - 1 };'); return n ? new Loc(this, [{ el: n.n }]) : null; }
  async $$(s) { const n = await this.locator(s).run('window.__el ??= []; return l.map((e) => window.__el.push(e) - 1);'); return n.map((i) => new Loc(this, [{ el: i }])); }
  async waitForSelector(s, o = {}) { await this.locator(s).waitFor(o); return this.$(s); }
  click(s, o) { return this.locator(s).click(o); } hover(s) { return this.locator(s).hover(); } fill(s, v) { return this.locator(s).fill(v); } selectOption(s, v) { return this.locator(s).selectOption(v); } innerText(s) { return this.locator(s).innerText(); } textContent(s) { return this.locator(s).textContent(); }
}
class Page extends Frame {
  limit = 8000; at = { x: 5, y: 5 }; seen = 0; heard = [];
  constructor(base) { super(null, false); this.base = base; const p = this;
    const act = (l) => p.wd('POST', '/actions', { actions: [{ type: 'pointer', id: 'm', parameters: { pointerType: 'mouse' }, actions: l }] }), to = (x, y) => { p.at = { x: Math.round(x), y: Math.round(y) }; return { type: 'pointerMove', duration: 0, origin: 'viewport', ...p.at }; };
    this.mouse = { move: async (x, y, o = {}) => { const a = p.at, n = Math.min(10, o.steps ?? 1); await act(Array.from({ length: n }, (_, i) => to(a.x + (x - a.x) * (i + 1) / n, a.y + (y - a.y) * (i + 1) / n))); }, down: () => act([{ type: 'pointerDown', button: 0 }]), up: () => act([{ type: 'pointerUp', button: 0 }]),
      click: async (x, y, o = {}) => { const b = { left: 0, middle: 1, right: 2 }[o.button ?? 'left']; await act([to(x, y), { type: 'pointerDown', button: b }, { type: 'pointerUp', button: b }]); }, dblclick: async (x, y) => { await act([to(x, y), ...[1, 2].flatMap(() => [{ type: 'pointerDown', button: 0 }, { type: 'pointerUp', button: 0 }])]); },
      wheel: (dx, dy) => p.wd('POST', '/actions', { actions: [{ type: 'wheel', id: 'w', actions: [{ type: 'scroll', ...p.at, deltaX: dx, deltaY: dy, duration: 0, origin: 'viewport' }] }] }) };
    this.keyboard = { press: async (k) => { const l = k.length > 1 && k.includes('+') ? k.split('+') : [k], v = l.map((x) => KEYS[x] ?? x); await p.wd('POST', '/actions', { actions: [{ type: 'key', id: 'k', actions: [...v.map((value) => ({ type: 'keyDown', value })), ...v.reverse().map((value) => ({ type: 'keyUp', value }))] }] }); }, type: async (t) => { for (const c of t) await p.keyboard.press(c); } };
  }
  async wd(method, path, body) { const r = await fetch(this.base + path, { method, headers: { 'content-type': 'application/json' }, body: body && JSON.stringify(body) }), j = await r.json(); if (!r.ok) throw new Error(`${path}: ${j.value?.error} ${j.value?.message}`); return j.value; }
  frames() { return [this, new Frame(this, true)]; }
  setDefaultTimeout(ms) { this.limit = ms; } context() { return this; } async route() { /* artwork comes from the test server */ }
  on(what, f) { if (what === 'pageerror') { this.heard.push(f); void this.evaluate(() => { if (window.__errs) return; window.__errs = []; addEventListener('error', (e) => { if (e.error || e.message) window.__errs.push(String(e.error?.stack || e.message)); }); addEventListener('unhandledrejection', (e) => window.__errs.push(String(e.reason?.stack || e.reason))); }); } }
  /** Hands over what went wrong in the page since the last call. */
  async errors() { for (const e of await this.evaluate(() => (window.__errs ?? []).splice(0)).catch(() => [])) for (const f of this.heard) f({ message: e, stack: e }); }
  async screenshot(o) { const { writeFileSync } = await import('node:fs'); const b = Buffer.from(await this.wd('GET', '/screenshot'), 'base64'); if (o?.path) writeFileSync(o.path, b); return b; } async reload() { await this.wd('POST', '/refresh', {}); }
}
const win = () => execFileSync('xdotool', ['search', '--onlyvisible', '--name', '^Orbo$'], { encoding: 'utf8' }).trim().split('\n').at(-1);
/** A picture of the window as the screen shows it, film included (page screenshots leave the film out); returns its average brightness, 0-255. */
export function grab(path) {
  const t = execFileSync('xwininfo', ['-id', win()], { encoding: 'utf8' }), n = (k) => new RegExp(k + ':\\s+(-?\\d+)').exec(t)[1]; execFileSync('import', ['-window', 'root', '-crop', `${n('Width')}x${n('Height')}+${n('Absolute upper-left X')}+${n('Absolute upper-left Y')}`, '+repage', path]);
  return Math.round(+execFileSync('convert', [path, '-colorspace', 'gray', '-format', '%[fx:mean*255]', 'info:'], { encoding: 'utf8' }));
}
export const resize = (w, h) => execFileSync('xdotool', ['windowsize', win(), w, h]);
export const LINUX = process.platform === 'linux', DATA = () => `${process.env.HOME}/.local/share/app.orbo.desktop.test`;
/** ORBO_EXE = an installed Orbo or the AppImage of a test build. */
export const EXE = process.env.ORBO_EXE ?? new URL('../src-tauri/target/release/orbo-desktop', import.meta.url).pathname;
/** Starts the app; `env` keeps its data apart from an installed Orbo. */
export async function openApp(exe, env = {}, port = 4455) {
  const wd = spawn('WebKitWebDriver', [`--port=${port}`], { env: { ...process.env, TAURI_WEBVIEW_AUTOMATION: 'true', ...env }, stdio: ['ignore', 'inherit', 'inherit'] }), base = `http://127.0.0.1:${port}/session`; let s;
  for (let i = 0; !s; i++) { await wait(200); const r = await fetch(base, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ capabilities: { alwaysMatch: { 'webkitgtk:browserOptions': { binary: exe, args: [] } } } }) }).catch(() => null); if (r) { const j = await r.json(); if (!r.ok) { wd.kill(); throw new Error(JSON.stringify(j.value)); } s = j.value.sessionId; } else if (i > 50) throw new Error('no WebKitWebDriver'); }
  const p = new Page(`${base}/${s}`); await p.wd('POST', '/timeouts', { script: 30000 }); await p.poll(() => p.evaluate(() => location.protocol === 'tauri:' && !!document.body), 20_000, 'app page');
  return { p, kill: () => { try { execFileSync('pkill', ['-P', String(wd.pid)]); } catch { /* gone */ } }, close: async () => {   // until the app has really gone: a new one would hand over to it and quit
    let ids = []; try { ids = execFileSync('pgrep', ['-P', String(wd.pid)], { encoding: 'utf8' }).split(/\s+/).filter(Boolean); } catch { /* none */ }
    await p.errors().catch(() => {}); await fetch(p.base, { method: 'DELETE' }).catch(() => {}); for (let i = 0; i < 100 && ids.some((x) => existsSync('/proc/' + x) && !/^State:\s+Z/m.test(readFileSync(`/proc/${x}/status`, 'utf8'))); i++) await wait(100); wd.kill(); await wait(300); } };
}
