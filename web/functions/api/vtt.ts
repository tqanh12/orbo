// Subtitles for Google Cast (APP_SPEC 17.5). Cast receivers only show WebVTT fetched with CORS, while Stremio
// subtitle add-ons hand out SRT (sometimes gzipped, sometimes not UTF-8). The apps send
// GET /api/vtt?u=<subtitle url>&lang=<code>; runs on Cloudflare (not Cinesense/Vercel, Cane 18/12) and is cached a day.
const MAX = 3 * 1024 * 1024;

const privateHost = (h: string) => {
  const host = h.replace(/^\[|\]$/g, '').toLowerCase();
  if (host === 'localhost' || host.endsWith('.local') || host.endsWith('.internal')) return true;
  if (/^\d+\.\d+\.\d+\.\d+$/.test(host)) return /^(10\.|127\.|0\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)/.test(host);
  if (host.includes(':')) return host === '::1' || host.startsWith('fc') || host.startsWith('fd') || host.startsWith('fe80');
  return false;
};

const legacy: Record<string, string> = { vi: 'windows-1258', ru: 'windows-1251', uk: 'windows-1251', bg: 'windows-1251', pl: 'windows-1250', cs: 'windows-1250',
  hu: 'windows-1250', ro: 'windows-1250', hr: 'windows-1250', sk: 'windows-1250', ar: 'windows-1256', el: 'windows-1253', tr: 'windows-1254', he: 'windows-1255',
  th: 'windows-874', zh: 'gb18030', ja: 'shift_jis', ko: 'euc-kr' };
const iso3: Record<string, string> = { vie: 'vi', rus: 'ru', ukr: 'uk', bul: 'bg', pol: 'pl', cze: 'cs', ces: 'cs', hun: 'hu', rum: 'ro', ron: 'ro', hrv: 'hr', slo: 'sk', slk: 'sk',
  ara: 'ar', gre: 'el', ell: 'el', tur: 'tr', heb: 'he', tha: 'th', chi: 'zh', zho: 'zh', jpn: 'ja', kor: 'ko' };

async function gunzip(b: Uint8Array): Promise<Uint8Array> {
  const s = new Response(b).body!.pipeThrough(new DecompressionStream('gzip'));
  return new Uint8Array(await new Response(s).arrayBuffer());
}

function decode(buf: Uint8Array, lang: string): string {
  if (buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf) buf = buf.subarray(3);
  try { return new TextDecoder('utf-8', { fatal: true }).decode(buf); } catch { /* legacy code page below */ }
  if (buf[0] === 0xff && buf[1] === 0xfe) return new TextDecoder('utf-16le').decode(buf.subarray(2));
  const l = lang.toLowerCase();
  const enc = legacy[iso3[l.slice(0, 3)] ?? l.slice(0, 2)] ?? 'windows-1252';
  try { return new TextDecoder(enc).decode(buf); } catch { /* runtime without that table */ }
  return Array.from(buf, (c) => String.fromCharCode(c)).join('');   // latin-1
}

export function srtToVtt(text: string): string {
  const t = text.replace(/\r\n?/g, '\n').trim();
  if (/^WEBVTT/.test(t)) return t + '\n';
  const out = ['WEBVTT', ''];
  for (const block of t.split(/\n{2,}/)) {
    const lines = block.split('\n');
    const i = lines.findIndex((l) => l.includes('-->'));
    if (i < 0) continue;
    const time = lines[i].replace(/(\d{1,2}:\d{2}:\d{2})[,.](\d{1,3})/g, (_m, a: string, b: string) => `${a.padStart(8, '0')}.${b.padEnd(3, '0')}`)
      .replace(/^\s*(\S+\s+-->\s+\S+).*$/, '$1');
    const body = lines.slice(i + 1).map((l) => l.replace(/\{\\[^}]*\}/g, '')).filter((l) => l.trim() !== '');
    if (body.length) out.push(time, ...body, '');
  }
  if (out.length <= 2) throw new Error('not a subtitle file');
  return out.join('\n');
}

export const onRequestGet: PagesFunction = async ({ request, waitUntil }) => {
  const cors = { 'access-control-allow-origin': '*' };
  const url = new URL(request.url);
  let u: URL;
  try { u = new URL(url.searchParams.get('u') ?? ''); } catch { return new Response('bad url', { status: 400, headers: cors }); }
  if (!/^https?:$/.test(u.protocol) || privateHost(u.hostname)) return new Response('bad url', { status: 400, headers: cors });
  const cache = (caches as unknown as { default: Cache }).default;
  const key = new Request(url.toString(), { method: 'GET' });
  const hit = await cache.match(key);
  if (hit) return hit;
  try {
    const r = await fetch(u.toString(), { redirect: 'follow', headers: { 'user-agent': 'Orbo/1.0' } });
    if (!r.ok) return new Response('upstream ' + r.status, { status: 502, headers: cors });
    let buf = new Uint8Array(await r.arrayBuffer());
    if (buf.byteLength > MAX) return new Response('too large', { status: 413, headers: cors });
    if (buf[0] === 0x1f && buf[1] === 0x8b) buf = await gunzip(buf);
    const vtt = srtToVtt(decode(buf, url.searchParams.get('lang') ?? ''));
    const res = new Response(vtt, { headers: { ...cors, 'content-type': 'text/vtt; charset=utf-8', 'cache-control': 'public, max-age=86400' } });
    waitUntil(cache.put(key, res.clone()));
    return res;
  } catch {
    return new Response('cannot convert', { status: 422, headers: cors });
  }
};
