// front of tv-common/test/server.mjs for the emulator: PNG artwork + add-on catalogs, one of them empty
import http from 'node:http'; import { execFileSync } from 'node:child_process';
const cats = []; for (const n of [1,2,3,4,5,6]) for (const type of ['movie','series']) cats.push({ type, id: `c${n}`, name: `${type === 'movie' ? 'Films' : 'Shows'} list ${n}`, searchable: false, searchOnly: false, requiresExtra: false });
const png = new Map();
http.createServer((q, r) => { let b = []; q.on('data', (c) => b.push(c)); q.on('end', () => {
  const m = /^\/x\/addon\.test\/catalog\/(movie|series)\/c(\d)(?:\/skip.*)?\.json/.exec(q.url);
  if (m) { const n = +m[2]; const u = `http://127.0.0.1:5399/x/v3-cinemeta.strem.io/catalog/${m[1]}/top.json`; if (n === 1 || /skip/.test(q.url)) { r.writeHead(200, {'content-type':'application/json'}); return r.end('{"metas":[]}'); }
    return http.get(u, { headers: { host: q.headers.host } }, (x) => { let t = ''; x.on('data', (c) => t += c); x.on('end', () => { const j = JSON.parse(t); j.metas = j.metas.slice((n-2)*5).concat(j.metas.slice(0,(n-2)*5)).slice(0, 24); r.writeHead(200, {'content-type':'application/json'}); r.end(JSON.stringify(j)); }); }); }
  const x = http.request({ host: '127.0.0.1', port: 5399, path: q.url, method: q.method, headers: q.headers }, (a) => { let o = []; a.on('data', (c) => o.push(c)); a.on('end', () => { let body = Buffer.concat(o), h = { 'content-type': a.headers['content-type'] ?? 'text/plain' };
    if (h['content-type'].includes('svg')) { const k = body.toString(); if (!png.has(k)) png.set(k, execFileSync('rsvg-convert', ['-w', /width="1920"/.test(k) ? '960' : '342'], { input: body })); body = png.get(k); h['content-type'] = 'image/png'; }
    if (q.url.startsWith('/rest/v1/profiles') && q.method === 'GET') { const j = JSON.parse(body); for (const p of j) for (const d of p.data.addons ?? []) if (d.id === 'test.addon') { d.catalogs = cats; d.provides = ['catalog', 'stream', 'subtitles']; } body = Buffer.from(JSON.stringify(j)); }
    r.writeHead(a.statusCode, h); r.end(body); }); }); x.on('error', () => { r.writeHead(502); r.end(); }); x.end(Buffer.concat(b)); }); }).listen(5400, '127.0.0.1', () => console.log('proxy ready'));
