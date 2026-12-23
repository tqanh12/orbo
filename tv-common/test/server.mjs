// Everything the TV app talks to, on this computer: account, catalogs, artwork, sources, subtitles. No real service, no real title.
// node test/server.mjs [port] [film.mp4] [folder of a built app]
import http from 'node:http';
import { createReadStream, existsSync, readFileSync, statSync } from 'node:fs';
import { extname, join, resolve } from 'node:path';

const N = 40, TITLES = ['Paper Harbor', 'The Glass Orchard', 'Northbound Lights', 'Quiet Engines', 'Saltwater Clocks', 'Amber District', 'The Long Meadow', 'Cardboard Kings', 'Slow Comet', 'Winter Radio', 'Tiny Mountains', 'The Lantern Line', 'Velvet Static', 'Moss & Iron', 'A Map of Rain', 'Copper Sky', 'The Ninth Ferry', 'Half a Lighthouse', 'Borrowed Snow', 'Echo Garden'];
const idOf = (i, s) => 'tt99' + (s ? 1 : 0) + String(i).padStart(4, '0'), nameOf = (i, s) => TITLES[(i + (s ? 7 : 0)) % 20] + (i >= 20 ? ' II' : '');
const parse = (id) => { const m = /^tt99([01])(\d{4})/.exec(id); return m ? { s: m[1] === '1', i: +m[2] } : { s: false, i: 0 }; };
const hue = (i, s) => (i * 47 + (s ? 160 : 0)) % 360;
/** Drawn artwork: nothing from a studio (also fit for store screenshots). */
export function art(i, s, w, h, text) {
  const a = hue(i, s), x = w * (0.25 + ((i * 37) % 50) / 100), y = h * (0.25 + ((i * 23) % 30) / 100), r = Math.min(w, h) * 0.22, hills = [0.62, 0.74, 0.86].map((k, j) => `<path d="M0 ${h * k} Q ${w * (0.2 + j * 0.1)} ${h * (k - 0.16)} ${w * 0.5} ${h * (k - 0.02)} T ${w} ${h * (k - 0.05)} V ${h} H 0Z" fill="hsl(${a + j * 14} 45% ${26 - j * 8}%)"/>`).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}"><defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="hsl(${a} 60% 22%)"/><stop offset="1" stop-color="hsl(${(a + 50) % 360} 70% 52%)"/></linearGradient></defs><rect width="${w}" height="${h}" fill="url(#g)"/><circle cx="${x}" cy="${y}" r="${r}" fill="hsl(${(a + 70) % 360} 90% 78%)"/>${hills}${text ? `<text x="${w / 2}" y="${h * 0.9}" text-anchor="middle" font-family="Segoe UI,Arial,sans-serif" font-weight="800" font-size="${w * 0.1}" fill="#fff">${text.replace(/&/g, '&amp;')}</text>` : ''}</svg>`;
}
const metaOf = (o, i, s, full) => ({ id: idOf(i, s), type: s ? 'series' : 'movie', name: nameOf(i, s), poster: `${o}/art/p/${s ? 1 : 0}/${i}.svg`, background: `${o}/art/b/${s ? 1 : 0}/${i}.svg`, releaseInfo: String(2005 + (i % 20)), imdbRating: (6 + (i % 30) / 10).toFixed(1), genres: [['Adventure', 'Drama'], ['Comedy'], ['Mystery', 'Sci-Fi']][i % 3],
  description: 'A keeper of small secrets finds a door that was never on the map, and a town that has been waiting for someone to open it.', runtime: s ? '45 min' : '104 min', ...(full ? { cast: ['Ada Vale', 'Tom Reyes', 'Mina Okoro', 'Jon Holt'], videos: s ? [0, 1, 2].flatMap((se) => Array.from({ length: se ? 8 : 2 }, (_, e) => ({ id: `${idOf(i, s)}:${se}:${e + 1}`, season: se, episode: e + 1, title: `Chapter ${e + 1}`, overview: 'The harbour lights go out one by one while the last boat is still at sea.', thumbnail: `${o}/art/b/1/${i + e + se * 8}.svg`, released: '2020-01-01T00:00:00Z' }))) : undefined } : {}) });
const jwt = (email) => ['{"alg":"none"}', JSON.stringify({ exp: Math.floor(Date.now() / 1000) + 7 * 86400, email, session_id: 's1' }), 'x'].map((x) => Buffer.from(x).toString('base64url')).join('.');
export const freshDB = (o, opt = {}) => { const now = Date.now(); return { fails: 0, out: [], log: [], pair: 0, opt, profiles: [
  { id: 'P1', name: 'Alex', language: opt.lang ?? 'en', primarySub: 'en', secondarySub: 'vi', preferredSubs: ['en', 'vi'], cinesenseToken: 'tok1', appKey: 'k', addons: [{ id: 'test.addon', name: 'Test source', base: 'https://addon.test', catalogs: [], provides: ['stream', 'subtitles'] }], avatar: 13, kid: false, kidMaxAge: 12, onlyReleased: false, createdAt: 1, pending: [], favorites: [], ratings: {}, prefs: {},
    watchlist: [3, 4, 5, 6, 7, 8, 9, 10, 11].map((i) => ({ id: idOf(i, i % 2 === 1), type: i % 2 ? 'series' : 'movie', name: nameOf(i, i % 2 === 1), poster: `${o}/art/p/${i % 2}/${i}.svg` })),
    history: [{ videoID: idOf(2, false), imdb: idOf(2, false), type: 'movie', name: nameOf(2, false), poster: `${o}/art/p/0/2.svg`, watchedAt: now - 1000, position: 12, duration: 52, completed: false }, { videoID: idOf(1, true) + ':1:2', imdb: idOf(1, true), type: 'series', name: nameOf(1, true), poster: `${o}/art/p/1/1.svg`, watchedAt: now - 2000, position: 10, duration: 52, completed: false }] },
  { id: 'P2', name: 'Kids', language: opt.lang ?? 'en', primarySub: 'en', preferredSubs: ['en'], cinesenseToken: 'tok2', appKey: 'k', addons: [], avatar: 16, kid: true, kidMaxAge: 7, onlyReleased: false, createdAt: 2, pin: '1234', pending: [], favorites: [], ratings: {}, watchlist: [], history: [], prefs: {} }] }; };
const T = (n) => { const h = Math.floor(n / 3600), m = Math.floor(n / 60) % 60, s = Math.floor(n % 60); return [h, m, s].map((x) => String(x).padStart(2, '0')).join(':') + ',000'; };
const srt = (label, shift = 0) => Array.from({ length: 140 }, (_, i) => `${i + 1}\n${T(i * 4 + 1 + shift)} --> ${T(i * 4 + 4 + shift)}\n${label} ${i + 1}\n`).join('\n');
const MIME = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.webp': 'image/webp', '.jpg': 'image/jpeg', '.png': 'image/png', '.otf': 'font/otf', '.woff2': 'font/woff2', '.mp4': 'video/mp4' };

/** With `services`: debrid keys and a Trakt login that came from the phone, torrent-only sources, something paused on Trakt. */
const HASH = 'a'.repeat(40), LINKED = { debridKeys: { torbox: 'test-tb' }, trackerSecrets: { trakt: { token: 'test-old', refresh: 'test-r', user: 'tester' } } };
function services(host, path, q, body, o, db, auth) {
  const J = (d, code = 200) => ({ code, json: d });
  if (host === 'api.torbox.app') {
    if (auth !== 'Bearer test-tb' && auth !== 'Bearer test-new') return J({}, 401); if (/user\/me/.test(path)) return J({ data: { email: 'tb@test.local' } }); if (/checkcached/.test(path)) return J({ data: [{ hash: HASH }] }); if (/createtorrent/.test(path)) return J({ data: { torrent_id: 7 } });
    if (/mylist/.test(path)) return J({ data: { files: [{ id: 1, name: 'x/sample.txt', size: 9 }, { id: 2, name: 'x/Film.S01E01.mkv', size: 50 }, { id: 3, name: 'x/Film.S01E02.mkv', size: 60 }] } }); if (/requestdl/.test(path)) return J({ data: `${o}/film.mp4?file=${q.get('file_id')}` });
  }
  if (host === 'api.trakt.tv') {
    if (path === '/oauth/token') return J({ access_token: 'test-fresh', refresh_token: 'test-r2' }); if (auth !== 'Bearer test-fresh') return J({}, 401); if (/last_activities/.test(path)) return J({ movies: { paused_at: 'a', watched_at: 'b' }, episodes: {} });
    if (/sync\/playback/.test(path)) return J([{ type: 'movie', progress: 40, paused_at: new Date().toISOString(), movie: { title: 'x', runtime: 100, ids: { imdb: idOf(9, false) } } }]); return J([]);
  }
  if (host === 'api.wetrakr.com') { if (path === '/oauth/device/code') return J({ device_code: 'd', user_code: 'WTR-42', verification_url: 'https://wetrakr.test/activate', interval: 1 }); if (path === '/oauth/device/token') return ++db.pair > 1 ? J({ access_token: 'test-w', refresh_token: 'test-wr' }) : J({}, 400); if (path === '/account/settings') return J({ user: { username: 'wtr-user' } }); return J([]); }
  return null;
}
/** Services outside this computer, answered here. The test build sends https://HOST/PATH to /x/HOST/PATH. */
function outside(host, path, q, body, o, db) {
  const J = (d, code = 200) => ({ code, json: d });
  if (host === 'v3-cinemeta.strem.io' || host === 'cinemeta.test') {
    if (/manifest/.test(path)) return J({ id: 'x', name: 'Cinemeta', catalogs: [], resources: ['meta'] }); let m = /^\/catalog\/(movie|series)\/([^/]+?)(?:\/(.+))?\.json/.exec(path);
    if (m) { const s = m[1] === 'series', sq = decodeURIComponent(/search=([^&]*)/.exec(m[3] ?? '')?.[1] ?? '').toLowerCase(), g = decodeURIComponent(/genre=([^&]*)/.exec(m[3] ?? '')?.[1] ?? ''); let l = Array.from({ length: N }, (_, i) => metaOf(o, i, s)); if (sq) l = l.filter((x) => x.name.toLowerCase().includes(sq)); if (g) l = l.filter((_, i) => i % 2 === 0); return J({ metas: l }); }
    m = /^\/meta\/(movie|series)\/([^/]+)\.json/.exec(path); if (m) { const p = parse(decodeURIComponent(m[2])); return J({ meta: metaOf(o, p.i, m[1] === 'series', true) }); }
  }
  if (host === 'cinesense-eta.vercel.app') {
    if (path === '/api/app/top10') { const it = (i, s) => ({ tmdb: i + 1, imdb: idOf(i, s), type: s ? 'series' : 'movie', title: nameOf(i, s), poster: `/p${s ? 1 : 0}_${i}.svg`, backdrop: `/b${s ? 1 : 0}_${i}.svg`, date: '2020-01-01', age: 6, adult: false }), l = (s, k) => Array.from({ length: 10 }, (_, i) => it(i + k, s)); return J({ v: 2, lang: 'en', generatedAt: 1, movie: l(false, 12), tv: l(true, 20), kids: { movieG: l(false, 25), moviePG: l(false, 25), moviePG13: l(false, 25), tv: l(true, 25) } }); }
    if (/tracking-keys/.test(path)) return J({ traktClientId: 'test-c', simklClientId: 'test-s' }); if (/\/metas$/.test(path)) return J({ metas: (body.items ?? []).map((x) => { const p = parse(x.id); return { id: x.id, type: x.type, name: nameOf(p.i, p.s), poster: `${o}/art/p/${p.s ? 1 : 0}/${p.i}.svg`, runtime: '100 min' }; }) }); if (path === '/api/tv/start') { db.pair = 0; return J({ code: 'TEST2468', secret: 's', url: 'https://orbo-tv.pages.dev/tv.html?c=TEST2468' }); } if (/\/poll$/.test(path)) return J(db.opt.pair && ++db.pair > 1 ? { status: 'done', payload: { token_hash: 'hash-ok', service: 'pm', key: 'test-pm' } } : { status: 'wait' }); return J({ ok: true });
  }
  if (host === 'addon.test') {
    if (/^\/stream\//.test(path)) { const v = decodeURIComponent(path.split('/')[3].replace('.json', '')); if (db.opt.services) return J({ streams: [{ name: 'Torrent 2160p', title: 'Not cached 2160p', infoHash: 'b'.repeat(40) }, { name: 'Torrent 1080p', title: 'Season pack 1080p', infoHash: HASH.toUpperCase() }] }); return J({ streams: [...(db.opt.badFirst ? [{ name: 'Test 2160p', title: `${v}.2160p.HEVC.mkv`, url: `${o}/broken.mp4` }] : []), { name: 'Test 1080p', title: `${v}.1080p.WEB.x264.mp4\n1.2 GB`, url: `${o}/film.mp4?v=${encodeURIComponent(v)}&q=1080`, subtitles: [{ id: 'own', url: `${o}/sub/own.srt`, lang: 'en' }] }, { name: 'Test 720p', title: `${v}.720p.WEB.x264.mp4`, url: `${o}/film.mp4?v=${encodeURIComponent(v)}&q=720` }] }); }
    if (/^\/subtitles\//.test(path)) return J({ subtitles: [{ id: '1', lang: 'eng', url: `${o}/sub/en.srt` }, { id: '2', lang: 'vie', url: `${o}/sub/vi.srt` }, { id: '3', lang: 'ger', url: `${o}/sub/de.srt` }] });
  }
  if (host === 'image.tmdb.org') { const m = /\/([pb])([01])_(\d+)\.svg/.exec(path); if (m) return { type: 'image/svg+xml', text: m[1] === 'p' ? art(+m[3], m[2] === '1', 342, 513, nameOf(+m[3], m[2] === '1')) : art(+m[3], m[2] === '1', 1920, 1080) }; }
  if (host === 'api.themoviedb.org') { let r = /\/(movie|tv)\/(\d+)\/(recommendations|similar)/.exec(path); if (r) return J({ results: Array.from({ length: 12 }, (_, i) => ({ id: (r[1] === 'tv' ? 50000 : 10000) + i + 15, media_type: r[1], title: nameOf(i + 15, r[1] === 'tv'), name: nameOf(i + 15, r[1] === 'tv'), poster_path: `/p${r[1] === 'tv' ? 1 : 0}_${i + 15}.svg`, vote_count: 900, release_date: '2020-01-01', first_air_date: '2020-01-01' })) }); r = /^\/3\/(movie|tv)\/(\d+)$/.exec(path); if (r) { const i = +r[2] % 10000, s = r[1] === 'tv'; return J({ id: +r[2], title: nameOf(i, s), name: nameOf(i, s), poster_path: `/p${s ? 1 : 0}_${i}.svg`, backdrop_path: `/b${s ? 1 : 0}_${i}.svg`, images: { posters: [], backdrops: [{ file_path: `/b${s ? 1 : 0}_${i}.svg`, iso_639_1: null, vote_average: 5 }], logos: [] }, external_ids: { imdb_id: idOf(i, s) }, genres: [] }); } r = /\/(movie|tv)\/(\d+)\/external_ids/.exec(path); if (r) return J({ imdb_id: idOf(+r[2] % 10000, r[1] === 'tv') }); const m = /\/find\/tt99([01])(\d{4})/.exec(path); if (m) return J(m[1] === '1' ? { tv_results: [{ id: 50000 + +m[2], original_language: 'en' }], movie_results: [] } : { movie_results: [{ id: 10000 + +m[2], original_language: 'en' }], tv_results: [] }); return J({ results: [], posters: [], logos: [], backdrops: [] }); }
  if (host === 'api.introdb.app') return J({ intro: { start_sec: 20, end_sec: 35 } });
  if (host === 'api.tiffara.com') return J({ parentsGuide: [{ category: 'VIOLENCE', severityBreakdowns: [{ severityLevel: 'none', voteCount: 2 }, { severityLevel: 'mild', voteCount: 40 }] }, { category: 'PROFANITY', severityBreakdowns: [{ severityLevel: 'moderate', voteCount: 12 }] }] });
  if (host === 'api.graphql.imdb.com' && db.opt.trailers) return { trailer: true, code: 200, json: null };
  return J({}, 404);
}
export function serve({ port = 5399, film, app, opt = {}, quiet = true } = {}) {
  const db = { cur: null };
  const srv = http.createServer((req, res) => {
    const u = new URL(req.url, 'http://x'), o = `http://${req.headers.host}`; db.cur ??= freshDB(o, opt); const d = db.cur; let b = ''; req.on('data', (c) => (b += c)); req.on('end', () => {
      const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*', 'Access-Control-Allow-Methods': '*', 'Access-Control-Expose-Headers': '*' }, send = (code, type, body, extra = {}) => { res.writeHead(code, { 'Content-Type': type, ...cors, ...extra }); res.end(body); }, json = (x, code = 200) => send(code, 'application/json', JSON.stringify(x)); if (req.method === 'OPTIONS') return send(204, 'text/plain', ''); if (!quiet) console.log(req.method, req.url); d.log.push(req.method + ' ' + u.pathname); let body = {}; try { body = JSON.parse(b || '{}'); } catch { /* text */ }
      if (u.pathname === '/app/online') { d.opt.offline = false; return json({ ok: 1 }); } if (d.opt.offline && !u.pathname.startsWith('/app')) { req.socket.destroy(); return; }
      if (u.pathname === '/auth/v1/token') { if (u.searchParams.get('grant_type') === 'password' && body.password !== 'test-only-1234') return json({ error_code: 'invalid_credentials', msg: 'Invalid login credentials' }, 400); return json({ access_token: jwt('tv@test.local'), refresh_token: 'r', user: { email: 'tv@test.local' } }); }
      if (u.pathname === '/auth/v1/verify') return body.token_hash === 'hash-ok' ? json({ access_token: jwt('tv@test.local'), refresh_token: 'r', user: { email: 'tv@test.local' } }) : json({ msg: 'bad' }, 400);
      if (u.pathname === '/rest/v1/profiles') { if (req.method === 'GET') return json(d.profiles.map((data) => ({ data }))); for (const r of body) { const i = d.profiles.findIndex((p) => p.id.toLowerCase() === r.id); if (i >= 0) d.profiles[i] = r.data; else d.profiles.push(r.data); } return json([], 201); }
      if (/^\/(auth|rest)\//.test(u.pathname)) return json([]);
      let m = /^\/art\/([pb])\/([01])\/(\d+)\.svg/.exec(u.pathname); if (m) return send(200, 'image/svg+xml', m[1] === 'p' ? art(+m[3], m[2] === '1', 342, 513, nameOf(+m[3] % N, m[2] === '1')) : art(+m[3], m[2] === '1', 1920, 1080));
      m = /^\/sub\/(\w+)\.srt/.exec(u.pathname); if (m) return send(200, 'text/plain; charset=utf-8', srt({ en: 'English line', vi: 'Dòng tiếng Việt', de: 'Deutsche Zeile', own: 'Release line' }[m[1]] ?? m[1]));
      if (u.pathname === '/broken.mp4') return send(404, 'text/plain', 'gone');
      if (u.pathname === '/film.mp4' && film) { const size = statSync(film).size, r = /bytes=(\d+)-(\d*)/.exec(req.headers.range ?? ''), a = r ? +r[1] : 0, z = r && r[2] ? Math.min(+r[2], size - 1) : size - 1; res.writeHead(r ? 206 : 200, { ...cors, 'Content-Type': 'video/mp4', 'Accept-Ranges': 'bytes', 'Content-Length': z - a + 1, ...(r ? { 'Content-Range': `bytes ${a}-${z}/${size}` } : {}) }); if (req.method === 'HEAD') return res.end(); const s = createReadStream(film, { start: a, end: z }); s.pipe(res); res.on('close', () => s.destroy()); return; }
      if (u.pathname === '/test/state') return json({ profiles: d.profiles, log: d.log.slice(-400), out: d.out.slice(-200) }); if (u.pathname === '/test/reset') { db.cur = freshDB(o, { ...opt, ...Object.fromEntries(u.searchParams) }); return json({ ok: 1 }); } if (u.pathname === '/test/opt') { Object.assign(d.opt, Object.fromEntries([...u.searchParams].map(([k, v]) => [k, v === '1']))); if (d.opt.services) Object.assign(d.profiles[0], LINKED); return json(d.opt); }
      m = /^\/x\/([^/]+)(\/.*)$/.exec(u.pathname); if (m) { d.out.push([req.method, m[1] + m[2], b]); const r = (d.opt.services && services(m[1], m[2], u.searchParams, body, o, d, req.headers.authorization)) || outside(m[1], m[2], u.searchParams, body, o, d); if (r.trailer) return json({ data: { title: { latestTrailer: { playbackURLs: [{ videoMimeType: 'MP4', displayName: { value: '720p' }, url: `${o}/film.mp4?t=1` }] } } } }); return r.text ? send(200, r.type, r.text) : json(r.json, r.code); }
      if (app && (u.pathname === '/app' || u.pathname.startsWith('/app/'))) { const f = resolve(join(app, u.pathname.slice(4).replace(/^\/$/, '/index.html') || '/index.html')); if (f.startsWith(resolve(app)) && existsSync(f) && statSync(f).isFile()) return send(200, MIME[extname(f)] ?? 'application/octet-stream', readFileSync(f)); }
      send(404, 'text/plain', 'none');
    });
  });
  return new Promise((r) => srv.listen(port, '127.0.0.1', () => r({ db, close: () => { srv.closeAllConnections?.(); srv.close(); } })));
}
if (process.argv[1] && resolve(process.argv[1]) === resolve(import.meta.filename)) { const [, , port, film, app] = process.argv; await serve({ port: +(port || 5399), film, app, quiet: false }); console.log('test server ready'); }
