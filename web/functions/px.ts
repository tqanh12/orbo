// Same-origin JSON relay for addon endpoints that do not send CORS headers (browsers block those, the iOS app is not affected).
export const onRequestGet: PagesFunction = async ({ request }) => {
  const url = new URL(request.url);
  if (request.headers.get('sec-fetch-site') !== 'same-origin') return new Response('forbidden', { status: 403 });
  let u: URL;
  try { u = new URL(url.searchParams.get('u') ?? ''); } catch { return new Response('bad url', { status: 400 }); }
  if (!/^https?:$/.test(u.protocol) || !/\.json$/i.test(u.pathname)) return new Response('json only', { status: 400 });
  const r = await fetch(u.toString(), { headers: { accept: 'application/json', 'user-agent': 'Mozilla/5.0' }, redirect: 'follow' }).catch(() => null);
  if (!r) return new Response('fetch failed', { status: 502 });
  const buf = await r.arrayBuffer();
  if (buf.byteLength > 2_000_000) return new Response('too large', { status: 422 });
  return new Response(buf, { status: r.status, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' } });
};
