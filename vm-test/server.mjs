// Made-up account + add-on server for the emulator runs (temporary, not for main). node server.mjs [port]
// The test builds send https://HOST/PATH of Cinesense, MDBList, Cinemeta... to /x/HOST/PATH here.
import http from 'node:http';
import { deflateSync, crc32 } from 'node:zlib';
import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
const PORT = +(process.argv[2] || 5399), CINE = 'cinesense.cinesense.workers.dev', FILMS = 6, SERIES = 6, L = 'ABCDEF';
const jwt = () => ['{"alg":"none"}', JSON.stringify({ exp: 4000000000, email: 'cane@test.local', session_id: 's1' }), 'x'].map((x) => Buffer.from(x).toString('base64url')).join('.');
const png = (() => { const m = new Map(); return (h) => { if (m.has(h)) return m.get(h); const w = 60, ht = 90, raw = Buffer.alloc((w * 3 + 1) * ht); for (let y = 0; y < ht; y++) for (let x = 0; x < w; x++) { const i = y * (w * 3 + 1) + 1 + x * 3; raw[i] = (h * 53) % 200 + 30; raw[i + 1] = (h * 97) % 200 + y / 2; raw[i + 2] = (h * 151) % 200 + 20; }
  const ch = (t, d) => { const b = Buffer.concat([Buffer.from(t), d]), o = Buffer.alloc(8 + d.length + 4); o.writeUInt32BE(d.length, 0); b.copy(o, 4); o.writeUInt32BE(crc32(b), 8 + d.length); return o; };
  const hd = Buffer.alloc(13); hd.writeUInt32BE(w, 0); hd.writeUInt32BE(ht, 4); hd[8] = 8; hd[9] = 2;
  const out = Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), ch('IHDR', hd), ch('IDAT', deflateSync(raw)), ch('IEND', Buffer.alloc(0))]); m.set(h, out); return out; }; })();
// like the real add-on: all film rows first, then all series rows
const cats = [...Array.from({ length: FILMS }, (_, i) => ({ type: 'movie', id: 'f' + L[i], name: 'Films ' + L[i] })), ...Array.from({ length: SERIES }, (_, i) => ({ type: 'series', id: 's' + L[i], name: 'Shows ' + L[i] }))];
// ten personal rows stand first, like in the real add-on; only Cane has watched something, so all but the weekly one (G) are empty for every other profile
const mine = Array.from('ABCDEFGHIJ', (l, i) => ({ type: i === 4 || i === 9 ? 'series' : 'movie', id: 'p' + l, name: 'Mine ' + l }));
const manifest = (tok) => ({ id: 'community.cinesense.' + tok.slice(0, 8), name: 'Cinesense', version: '1.0.0', description: 'test', resources: ['catalog', 'meta'], types: ['movie', 'series'], catalogs: [...mine, ...cats].map((c) => ({ ...c, extra: [{ name: 'skip' }] })) });
const item = (o, series, row, i) => { const id = `tt${series ? 2 : 1}${String(row).padStart(3, '0')}${String(i).padStart(3, '0')}`; return { id, type: series ? 'series' : 'movie', name: `Title ${series ? 'S' : 'F'}${row}-${i}`, poster: `${o}/img/${row * 20 + i}.png`, background: `${o}/img/${row * 20 + i}.png`, releaseInfo: '2020', imdbRating: '7.1', description: 'A made-up title.' }; };
const addon = (tok) => { const m = manifest(tok); return { id: m.id, name: m.name, base: '', builtin: true, provides: ['catalog', 'meta'], catalogs: m.catalogs.map((c) => ({ type: c.type, id: c.id, name: c.name, searchable: false, searchOnly: false, requiresExtra: false })) }; };
let n = 1, db; const log = [];
const fresh = () => ({ codes: {}, profiles: [{ id: '11111111-1111-4111-8111-111111111111', name: 'Cane', language: 'en', primarySub: 'en', preferredSubs: ['en'], cinesenseToken: 'tokcane', appKey: 'k', createdAt: 1000, avatar: 13, kid: false, kidMaxAge: 12, onlyReleased: false,
  addons: [{ ...addon('tokcane'), base: `http://127.0.0.1:${PORT}/x/${CINE}/tokcane` }], pending: [], favorites: [], ratings: {}, watchlist: [], history: [], prefs: {} }] });
db = fresh();
http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x'), o = `http://${req.headers.host}`; let b = ''; req.on('data', (c) => (b += c)); req.on('end', () => {
    let body = {}; try { body = JSON.parse(b || '{}'); } catch { /* not JSON */ }
    const send = (code, type, d) => { res.writeHead(code, { 'Content-Type': type }); res.end(d); }, json = (d, code = 200) => send(code, 'application/json', JSON.stringify(d));
    log.push(`${req.method} ${req.url}`); const p = decodeURIComponent(u.pathname);
    if (p === '/test/state') return json({ profiles: db.profiles, log: log.slice(-300) });
    if (p === '/test/reset') { db = fresh(); log.length = 0; return json({ ok: 1 }); }
    if (p === '/test/profiles' && req.method === 'POST') { db.profiles = body; return json({ ok: 1 }); }
    if (p.startsWith('/up/api/')) { const f = readFileSync('vm-test/new.apk'), sha = createHash('sha256').update(f).digest('hex'); return json({ name: 'Orbo for Android 1.0.9', body: 'Official Android release 1.0.9 (build 900). Subtitles start on time again.', assets: [{ name: 'Orbo.apk', size: f.length, digest: 'sha256:' + (db.bad ? 'a'.repeat(64) : sha), browser_download_url: `http://127.0.0.1:${PORT}/up/files/Orbo.apk` }] }); }
    if (p === '/up/files/Orbo.apk') { const f = readFileSync('vm-test/new.apk'); res.writeHead(200, { 'Content-Length': f.length }); let i = 0; const go = () => { if (i >= f.length) return res.end(); res.write(f.subarray(i, i += Math.ceil(f.length / 40))); setTimeout(go, 150); }; return go(); }
    if (p === '/test/bad') { db.bad = u.search === '?1'; return json({ ok: 1 }); }
    if (p.startsWith('/img/')) return send(200, 'image/png', png(parseInt(p.slice(5)) || 0));
    if (p === '/auth/v1/token' || p === '/auth/v1/verify') return json({ access_token: jwt(), refresh_token: 'r', expires_in: 3600000, user: { email: 'cane@test.local' } });
    if (p === '/rest/v1/profiles') {
      if (req.method === 'GET') return json(db.profiles.map((data) => ({ data })));
      if (req.method === 'DELETE') { const id = (u.searchParams.get('id') || '').replace('eq.', ''); db.profiles = db.profiles.filter((x) => x.id.toLowerCase() !== id); return json([]); }
      for (const r of Array.isArray(body) ? body : [body]) { const i = db.profiles.findIndex((x) => x.id.toLowerCase() === String(r.id).toLowerCase()); if (i >= 0) db.profiles[i] = r.data; else db.profiles.push(r.data); }
      return json([], 201);
    }
    if (/^\/(auth|rest)\//.test(p)) return json([]);
    const m = /^\/x\/([^/]+)(\/.*)$/.exec(p); if (!m) return json({}, 404); const [, host, path] = m;
    if (host === 'api.mdblist.com') return path === '/user' ? json({ username: 'tester' }) : json({ ratings: [{ source: 'imdb', value: 7.1, score: 71 }, { source: 'tomatoes', value: 88, score: 88 }] });
    if (host === CINE) {
      if (path === '/api/app/profiles') return json({ token: 'tok' + ++n, appKey: 'k' });
      if (path === '/api/tv/start') return json({ code: 'TESTCODE', secret: 's', url: 'https://test.local/tv' });
      if (/^\/api\/tv\/.*\/poll$/.test(path)) return json({ status: 'done', payload: { token_hash: 'hash-ok' } });
      if (path === '/api/app/top10') { const l = (s) => Array.from({ length: 10 }, (_, i) => { const x = item(o, s, 90, i); return { tmdb: i + 1, imdb: x.id, type: x.type, title: x.name, poster: x.poster, backdrop: x.background, date: '2020-01-01', age: 6, adult: false }; }); return json({ generatedAt: Date.now(), movie: l(false), tv: l(true) }); }
      if (/\/manifest\.json$/.test(path)) return json(manifest(path.split('/')[1]));
      const pm = /^\/([^/]+)\/catalog\/(movie|series)\/p([A-J])(\/skip=.*)?\.json$/.exec(path); if (pm) return json({ metas: pm[4] || (pm[1] !== 'tokcane' && pm[3] !== 'G') ? [] : Array.from({ length: 12 }, (_, i) => item(o, pm[2] === 'series', 20 + 'ABCDEFGHIJ'.indexOf(pm[3]), i)) });
      const c = /\/catalog\/(movie|series)\/([fs])([A-F])(\/skip=.*)?\.json$/.exec(path); if (c) return json({ metas: c[4] ? [] : Array.from({ length: 12 }, (_, i) => item(o, c[1] === 'series', L.indexOf(c[3]) + 1, i)) });
      const t = /\/meta\/(movie|series)\/tt[12](\d{3})(\d{3})\.json$/.exec(path); if (t) return json({ meta: item(o, t[1] === 'series', +t[2], +t[3]) });
      if (/\/metas$/.test(path)) return json({ metas: [] });
      return json({ ok: true });
    }
    return json({}, 404);
  });
}).listen(PORT, '0.0.0.0', () => { console.log('server ready ' + PORT); });
