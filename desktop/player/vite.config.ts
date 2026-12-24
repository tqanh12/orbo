// The built-in player's page: the film screen of the TV apps (tv-common/src/playerui.ts) with libmpv as engine.
// It runs in a frame of the app page and uses that page's own modules (same account, same lists), so nothing is kept twice.
import { readFileSync } from 'node:fs';
import { basename, resolve } from 'node:path';
import type { Plugin } from 'vite';
const WEB = resolve(__dirname, '../../web'), TV = resolve(__dirname, '../../tv-common/src'), ID = '\0orbo-web:';

/** `@web/x` = the module the app page already runs (window.__orbo of web/src/desktop.ts). */
const appModules = (): Plugin => ({
  name: 'orbo-app-modules', enforce: 'pre',
  resolveId(id) { if (id.startsWith('@web/')) return ID + id.slice(5); if (id === './player') return this.resolve(resolve(__dirname, 'engine.ts').replaceAll('\\', '/')); /* same spelling as in main.ts, else it would run twice */ return null; },
  load(id) {
    if (!id.startsWith(ID)) return null; const n = id.slice(ID.length); if (!new RegExp(`__orbo \\?\\?= \\{[^}]*\\b${n}\\b`).test(readFileSync(resolve(WEB, 'src/desktop.ts'), 'utf8'))) this.error(`add ${n} to window.__orbo in web/src/desktop.ts`); const src = readFileSync(resolve(WEB, 'src', n + '.ts'), 'utf8'), names = [...src.matchAll(/^export (?:async )?(?:function\*?|const|let|class) (\w+)/gm)].map((m) => m[1]);
    return `const M = parent.__orbo[${JSON.stringify(n)}];\nexport const { ${names.join(', ')} } = M;`;
  },
});
/** Places where the TV code does something only right for a TV, and what a mouse needs in it. The build stops when that code changed, so nobody forgets this file. */
const PATCHES: Record<string, [string, string][]> = {
  // the user's own files and media servers (web/src/desk-sources.ts): the place is kept on this computer; nothing goes into the account's history or to other services
  'data.ts': [['position: number, duration: number, watched: number) {', "position: number, duration: number, watched: number) { if (vid.startsWith('ext:')) { (parent as any).__orboExt?.(vid, position, duration); return; }"], ["if (/^https?:/i.test(url) && state.current?.lastLinks", "if (!vid.startsWith('ext:') && /^https?:/i.test(url) && state.current?.lastLinks"],
    ['function playableHere(s: Stream): boolean {', 'function playableHere(s: Stream): boolean { if (s) return true;   // mpv opens every format\n']],
  // on a TV corner arrows mean "fill the screen"; here they are the window's full screen (top right), so filling gets a frame with arrows to its edges
  'icons.ts': [['<path d="M7 14H5v5h5v-2H7v-3zm-2-4h2V7h3V5H5v5zm12 7h-3v2h5v-5h-2v3zM14 5v2h3v3h2V5h-5z"/>', '<path fill-rule="evenodd" d="M2 4h20v16H2zm2 2v12h16V6z"/><path d="m12 7 3 3.500H9zm0 10 3-3.500H9z"/>'],
    ['<path d="M5 16h3v3h2v-5H5v2zm3-8H5v2h5V5H8v3zm6 11h2v-3h3v-2h-5v5zm2-11V5h-2v5h5V8h-3z"/>', '<path fill-rule="evenodd" d="M2 4h20v16H2zm2 2v12h16V6z"/><path d="m12 11 3-3.500H9zm0 2 3 3.500H9z"/>']],
  'playerui.ts': [["toast(t('noStreams'))", "toast(state.addons.some((a) => a.provides.includes('stream')) ? tr('Addon của bạn chưa có nguồn cho tập này.', 'Your addons have no source for this one yet.') : t('noStreams'))"], ["h('div.dim', t('noStreams'))", "h('div.dim', state.addons.some((a) => a.provides.includes('stream')) ? tr('Addon của bạn chưa có nguồn cho tập này.', 'Your addons have no source for this one yet.') : t('noStreams'))"],
    ["fillB.appendChild(icon(fill ? 'unfill' : 'fill'));", "fillB.appendChild(icon(fill ? 'unfill' : 'fill')); fillName();"], ["if (!eps.length) epB.remove();", "if (!eps.length) epB.remove(); const fillName = () => { fillB.title = fill ? tr('Hiện đủ hình', 'Show the whole picture') : tr('Phóng hình cho kín màn', 'Zoom the picture to fill'); }; fillName();"],
    ["?? (c ? c.toUpperCase() : '')", '?? ownName(c)'], ['const langName =', "const ownName = (c: string) => { try { const n = c && c !== 'und' ? new Intl.DisplayNames([c], { type: 'language', fallback: 'none' }).of(c) : ''; if (n) return n[0].toUpperCase() + n.slice(1); } catch { /* not a code */ } return c.toUpperCase(); };\nconst langName ="],   // a language outside Orbo's list by its own name: hun -> Magyar
    ['const seriesSub = () =>', "(window as any).orboNow = () => ({ m, vid, title: [m.name, st.textContent].filter(Boolean).join(' · '), sub: primary && !S.isEmbedded(primary) ? { url: primary.url, lang: primary.lang, name: primary.name } : null, file: `${stream?.filename ?? ''} ${stream?.name ?? ''}` }); /* for the TV (cast.ts) */ const seriesSub = () =>"],
    // ASS files keep their own look: mpv draws them, as on iOS
    ['if (!x || S.isEmbedded(x)) return [];', "if (!x || S.isEmbedded(x)) return []; if (x === p && /\\.(ass|ssa)($|[?#])/i.test(x.url + ' ' + x.id) && (await (player as any).addAss(x.url, x.id.slice(-40)))) { ass = x; return []; }"], ['if (p && !a.length && !S.isEmbedded(p) && !userPicked)', 'if (p && !a.length && !S.isEmbedded(p) && ass !== p && !userPicked)'], ['  async function choose(', '  let ass: SubItem | null = null;\n  async function choose('],
    ['player.setText(emb ? +emb.url.slice(9) : null); pCues = [];', 'player.setText(emb ? +emb.url.slice(9) : null); (player as any).setDelay(-offset); pCues = [];'], ['offset = Math.round(v * 10) / 10; const id = vid;', 'offset = Math.round(v * 10) / 10; (player as any).setDelay(-offset); const id = vid;'],
    // the error box names the file's server and source, as on iOS
    ["h('p', errors.slice(-3).join('\\n'))", "h('p', [(() => { try { const x = new URL(url); return `${x.host} · .${/\\.(\\w{2,5})$/.exec(x.pathname)?.[1] ?? '?'}`; } catch { return ''; } })(), stream ? `${stream.addon} · ${stream.name}` : '', ...errors.slice(-3)].filter(Boolean).join('\\n'))"],
    // debrid links may come over several connections (src-tauri/src/tune.rs)
    ['player.open(real, { start, headers: stream?.headers, paused });', 'player.open(real, { start, headers: stream?.headers, paused, debrid: true } as any);'], ['player.open(u, { start, headers: stream?.headers, paused });', 'player.open(u, { start, headers: stream?.headers, paused, debrid: !!stream && A.isDebrid(stream) } as any);'],
    // the second subtitle at the top of the picture, when set so
    ["subsEl.innerHTML = (p ? one(p, false) : '') + (s ? one(s, true) : '');", "const two = pref('sub2_pos', 'below') === 'top'; let tp = el.querySelector<HTMLElement>('.subt'); if (!tp) el.insertBefore(tp = h('div.subs.subt'), subsEl.nextSibling); tp.innerHTML = two && s ? one(s, true) : ''; subsEl.innerHTML = (p ? one(p, false) : '') + (s && !two ? one(s, true) : '');"],
    ['syncing = true; player.setText(e.id);', 'syncing = true; player.setText(e.id, true);'],   // listening only: never draw a picture subtitle for it
    ['net = await A.subtitles(state.addons, m.type, v, extra)', "net = v.startsWith('ext:') ? [] : await A.subtitles(state.addons, m.type, v, extra)"], ['void getJSON(`https://api.tiffara', "void ((u: string, ms: number) => m.id.startsWith('ext:') ? Promise.resolve(null) : getJSON(u, ms))(`https://api.tiffara"],
    // the subtitle look of iOS that the TV leaves out: text opacity, outline, shadow and background colour
    ["${bg ? `background:rgba(0,0,0,${bg});` : ''}", "${sec || +pref('sub_textOp', 1) >= 1 ? '' : `color:${c}${Math.round(+pref('sub_textOp', 1) * 255).toString(16).padStart(2, '0')};`}${bg ? `background:${hex('sub_bg', '000000')}${Math.round(bg * 255).toString(16).padStart(2, '0')};` : ''}text-shadow:${[pref('sub_outline', true) ? '0 0 4px #000,0 0 4px #000,0 0 6px #000' : '', pref('sub_shadow', true) ? '2px 2px 6px rgba(0,0,0,.9)' : ''].filter(Boolean).join(',') || 'none'};"],
    ['function drawTime() { if (!showCtl) return;', 'function drawTime() { if (!showCtl && !panel) return;'],   // the bar stays in sight under a popup
    ["h('div.ln', ln, kn2), pl)", "bar, pl)"], ["const rd = (ic: 'minus' | 'plus', d: number)", "const bar = h('div.ln', ln, kn2); bar.addEventListener('click', (e) => { const r = bar.getBoundingClientRect(); set(0.25 + 3.75 * (e.clientX - r.left) / r.width); }); const rd = (ic: 'minus' | 'plus', d: number)"]],   // the speed line can be clicked and dragged
};
const patches = (): Plugin => ({
  name: 'orbo-tv-patches', enforce: 'pre',
  transform(code, id) { const p = resolve(id).startsWith(TV) && PATCHES[basename(id)]; if (!p) return null; for (const [a, b] of p) { if (!code.includes(a)) this.error(`${basename(id)} changed at "${a.slice(0, 60)}": update PATCHES in desktop/player/vite.config.ts`); code = code.replace(a, b); } return code; },
});
export default { root: __dirname, base: './', publicDir: false as const, plugins: [appModules(), patches()], build: { target: 'chrome120', modulePreload: false as const, assetsInlineLimit: 0, chunkSizeWarningLimit: 2000 } };
