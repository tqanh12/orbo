// Short, stable subtitle links for external players (VLC): POST {u,name} fetches the subtitle server-side and parks it in the edge cache,
// GET /s/<id>/<name>.srt serves it with a plain file name and a proper content type.
const MAX = 2_000_000, TTL = 6 * 3600;

const safe = (s: string) => (s || 'sub').normalize('NFKD').replace(/[^\w.-]+/g, '_').replace(/^_+|_+$/g, '').slice(0, 40) || 'sub';

export const onRequest: PagesFunction = async ({ request }) => {
  const url = new URL(request.url);
  const cache = (caches as any).default as Cache;
  if (request.method === 'GET' || request.method === 'HEAD') {
    const hit = await cache.match(new Request(url.origin + url.pathname));
    return hit ?? new Response('expired', { status: 404 });
  }
  if (request.method !== 'POST') return new Response('method', { status: 405 });
  if (request.headers.get('origin') !== url.origin) return new Response('forbidden', { status: 403 }); // not an open proxy
  let body: { u?: string; name?: string; raw?: boolean };
  try { body = await request.json(); } catch { return new Response('bad json', { status: 400 }); }
  let src: URL;
  try { src = new URL(String(body.u)); } catch { return new Response('bad url', { status: 400 }); }
  if (!/^https?:$/.test(src.protocol)) return new Response('bad scheme', { status: 400 });
  const r = await fetch(src.toString(), { redirect: 'follow', headers: { 'user-agent': 'Mozilla/5.0' } }).catch(() => null);
  if (!r || !r.ok) return new Response('fetch failed', { status: 502 });
  const buf = await r.arrayBuffer();
  if (buf.byteLength === 0 || buf.byteLength > MAX) return new Response('empty or too large', { status: 422 });
  const head = new TextDecoder().decode(buf.slice(0, 16));
  const ext = /^﻿?WEBVTT/.test(head) ? 'vtt' : (src.pathname.match(/\.(srt|ass|ssa|vtt|sub)$/i)?.[1].toLowerCase() ?? 'srt');
  // (raw = keep the file as is, for players that render <b> fine) VLC draws <b> as a heavy bold (the app players do not): drop the bold tags, keep the text and <i>/<u>. Only when the file is valid UTF-8, so other encodings are never corrupted.
  let out: ArrayBuffer = buf;
  if (!body.raw && (ext === 'srt' || ext === 'vtt')) {
    try {
      const txt = new TextDecoder('utf-8', { fatal: true }).decode(buf);
      out = new TextEncoder().encode(txt.replace(/<\/?(?:b|strong)\s*>/gi, '').replace(/\{\\b[01]?\}/g, '')).buffer as ArrayBuffer;
    } catch { /* not UTF-8: leave as is */ }
  }
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(src.toString() + (body.raw ? '|raw' : '')));
  const id = [...new Uint8Array(digest)].slice(0, 6).map((b) => b.toString(16).padStart(2, '0')).join('');
  let name = safe(String(body.name ?? '').replace(/\.[a-z0-9]{2,4}$/i, ''));
  if (/^\d+$/.test(name)) name = 'sub_' + name; // an all-digit name (0.srt) is not recognised by VLC
  const path = `/s/${id}/${name}.${ext}`;
  const res = new Response(out, { headers: { 'content-type': ext === 'vtt' ? 'text/vtt; charset=utf-8' : 'application/x-subrip; charset=utf-8', 'cache-control': `public, max-age=${TTL}`, 'access-control-allow-origin': '*' } });
  await cache.put(new Request(url.origin + path), res);
  return Response.json({ url: url.origin + path });
};
