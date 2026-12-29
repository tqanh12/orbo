// Minimal offline shell: network first for pages, cache-first for hashed assets. API calls are never intercepted.
const CACHE = 'orbo-shell-v3'; // v3: drops entries where a missing asset had been answered with the HTML page (white screen)
const IMG = 'orbo-img-v3'; // v3: opaque entries are never handed to a CORS request (logo.ts trimmed()/tone() read pixels, an opaque hit made them fail -> untrimmed small logo)
// poster / logo / backdrop images from any host: cache-first, trimmed to the newest ~500
self.addEventListener('install', (e) => { self.skipWaiting(); e.waitUntil(caches.open(CACHE).then((c) => c.addAll(['/']))); });
self.addEventListener('activate', (e) => { e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== CACHE && k !== IMG).map((k) => caches.delete(k)))).then(() => self.clients.claim())); });
self.addEventListener('fetch', (e) => {
  const u = new URL(e.request.url);
  if (e.request.method === 'GET' && e.request.destination === 'image' && u.origin !== location.origin) {
    e.respondWith(caches.open(IMG).then(async (c) => {
      const hit = await c.match(e.request); if (hit && !(hit.type === 'opaque' && e.request.mode === 'cors')) return hit;
      const r = await fetch(e.request);
      if (r.ok || r.type === 'opaque') { c.put(e.request, r.clone()); c.keys().then((ks) => { if (ks.length > 520) ks.slice(0, ks.length - 500).forEach((k) => c.delete(k)); }); }
      return r;
    }));
    return;
  }
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  if (u.pathname.startsWith('/assets/') || u.pathname.startsWith('/mascots/')) {
    const isHtml = (r) => (r.headers.get('content-type') || '').includes('text/html');   // an old asset URL after a deploy is answered with index.html (200): never keep that as a script/style
    e.respondWith(caches.open(CACHE).then(async (c) => { const hit = await c.match(e.request); if (hit && !isHtml(hit)) return hit; return fetch(e.request).then((r) => { if (r.ok && !isHtml(r)) c.put(e.request, r.clone()); return r; }); }));
  } else if (e.request.mode === 'navigate') {
    e.respondWith(fetch(e.request).catch(() => caches.match('/')));
  }
});
// a tapped notification opens its title in Orbo (web/src/notifier.ts)
self.addEventListener('notificationclick', (e) => {
  e.notification.close(); const to = '/' + (e.notification.data?.href ?? '');
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(async (l) => { const w = l[0]; if (!w) return self.clients.openWindow(to); await w.focus(); return w.navigate(to).catch(() => {}); }));
});
