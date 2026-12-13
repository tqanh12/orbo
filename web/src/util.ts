export const $ = <T extends HTMLElement = HTMLElement>(s: string, r: ParentNode = document) => r.querySelector(s) as T | null;
export const esc = (s: unknown) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));
export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/** Small stale-while-valid JSON cache: memory + sessionStorage, concurrent identical requests share one fetch. */
const mem = new Map<string, { t: number; v: unknown }>();
const inflight = new Map<string, Promise<unknown>>();
export async function getJSON<T = any>(url: string, ttl = 15 * 60_000, init?: RequestInit): Promise<T | null> {
  const now = Date.now();
  const m = mem.get(url);
  if (m && now - m.t < ttl) return m.v as T;
  try {
    const s = sessionStorage.getItem('c:' + url);
    if (s) { const o = JSON.parse(s); if (now - o.t < ttl) { mem.set(url, o); return o.v as T; } }
  } catch { /* ignore */ }
  let p = inflight.get(url) as Promise<T | null> | undefined;
  if (!p) {
    p = (async () => {
      try {
        const ctl = new AbortController(); const to = setTimeout(() => ctl.abort(), 20000);
        const r = await fetch(url, { ...init, signal: ctl.signal }); clearTimeout(to);
        if (!r.ok) return m ? (m.v as T) : null;
        const v = await r.json();
        const o = { t: Date.now(), v }; mem.set(url, o);
        try { sessionStorage.setItem('c:' + url, JSON.stringify(o)); } catch { /* quota */ }
        return v as T;
      } catch { return m ? (m.v as T) : null; }
      finally { inflight.delete(url); }
    })();
    inflight.set(url, p);
  }
  return p;
}
export function clearCache() { mem.clear(); inflight.clear(); for (const k of Object.keys(sessionStorage)) if (k.startsWith('c:')) sessionStorage.removeItem(k); }

let toastTimer: number | undefined;
export function toast(msg: string) {
  let el = $('#toast');
  if (!el) { el = document.createElement('div'); el.id = 'toast'; document.body.appendChild(el); }
  el.textContent = msg; el.classList.add('show');
  clearTimeout(toastTimer); toastTimer = window.setTimeout(() => el!.classList.remove('show'), 2000);
}
export function haptic() { try { navigator.vibrate?.(8); } catch { /* ignore */ } }
