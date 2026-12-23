// QR hand-over from the phone (APP_SPEC 16.2): sign-in, tracker keys, add-on links. Server: Cinesense /api/tv/*.
import qrcode from 'qrcode-generator';
import { CINESENSE } from '@web/config';
import { platformName } from './platform';
import { h, clear, spinner, tr } from './dom';
export function qrCanvas(text: string, px: number): HTMLElement {
  const q = qrcode(0, 'M'); q.addData(text); q.make(); const n = q.getModuleCount(), s = Math.max(1, Math.floor(px / n)), c = document.createElement('canvas'); c.width = c.height = n * s;
  const g = c.getContext('2d')!; g.fillStyle = '#fff'; g.fillRect(0, 0, n * s, n * s); g.fillStyle = '#000'; for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) if (q.isDark(y, x)) g.fillRect(x * s, y * s, s, s);
  return h('div.qr', c);
}
const post = async (path: string, body: unknown) => { const r = await fetch(CINESENSE + path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }); return { code: r.status, j: await r.json().catch(() => ({})) as any }; };
/** A code that renews itself; `done` gets the phone's answer once. Returns a stop function. */
export function pairBox(kind: string, meta: Record<string, string>, done: (p: any) => Promise<void> | void, px = 520): { el: HTMLElement; stop: () => void } {
  const el = h('div.qrbox'), err = h('div.err'); let on = true, timer = 0; const wait = (ms: number) => new Promise<void>((r) => { timer = window.setTimeout(r, ms); });
  void (async () => {
    while (on) {
      clear(el).appendChild(h('div.center', spinner())); el.style.minHeight = px + 'px'; let s: { code: string; secret: string; url: string } | null = null;
      try { const r = await post('/api/tv/start', { kind, device: platformName, ...meta }); if (r.j?.code && r.j?.secret) s = { code: r.j.code, secret: r.j.secret, url: r.j.url }; } catch { /* below */ }
      if (!on) return; if (!s) { err.textContent = tr('Không kết nối được máy chủ, thử lại…', "Can't reach the server, retrying…"); clear(el).appendChild(err); await wait(5000); continue; }
      clear(el); err.textContent = ''; for (const x of [qrCanvas(s.url, px), h('div.dim.small', 'orbo-tv.pages.dev/tv.html'), h('div.code', s.code.length === 8 ? s.code.slice(0, 4) + '-' + s.code.slice(4) : s.code), err]) el.appendChild(x);
      const until = Date.now() + 14 * 60_000;
      while (on && Date.now() < until) {
        await wait(3000); if (!on) return; let r; try { r = await post(`/api/tv/${s.code}/poll`, { secret: s.secret }); } catch { continue; }
        if (r.code === 404) break; if (r.j?.status !== 'done') continue;
        try { await done(r.j.payload ?? {}); return; } catch (e: any) { err.textContent = String(e?.message ?? e); await wait(4000); break; }
      }
    }
  })();
  return { el, stop: () => { on = false; clearTimeout(timer); } };
}
