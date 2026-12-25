// The automatic subtitle and the memory of picks (src/subs.ts), without a browser: node test/subs.mjs
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
const need = createRequire(import.meta.url), { build } = createRequire(need.resolve('vite'))('esbuild'), file = (p) => fileURLToPath(new URL(p, import.meta.url)), box = new Map();
globalThis.localStorage = { getItem: (k) => box.get(k) ?? null, setItem: (k, v) => void box.set(k, v), removeItem: (k) => void box.delete(k) }; globalThis.location ??= { hash: '', origin: '', href: '', search: '', pathname: '/' }; globalThis.window ??= globalThis;
const out = await build({ entryPoints: [file('../src/subs.ts')], bundle: true, format: 'esm', write: false, alias: { '@web': file('../../web/src') }, define: { 'import.meta.env': '{}' }, loader: { '.svg': 'text', '.css': 'empty' }, logLevel: 'error' });
const { autoPick, savedPick, savePick } = await import('data:text/javascript;base64,' + Buffer.from(out.outputFiles[0].contents).toString('base64'));
const sub = (id, lang, more = {}) => ({ id, url: more.emb ? 'embedded:' + id : id, lang, addon: 'x', name: id, stream: false, matched: false, ...more });
const en = sub('en', 'eng'), vi = sub('vi', 'vie'), viFit = sub('viFit', 'vie', { matched: true }), fr = sub('fr', 'fre', { matched: true }), enIn = sub('0', 'eng', { emb: true }), viIn = sub('1', 'vie', { emb: true }), own = sub('own', 'und', { stream: true }), ownVi = sub('ownVi', 'vie', { stream: true });
for (const [what, list, prio, loose, want] of [
  ['a fitting file of a third language is not taken', [fr, en, vi], ['vi', 'en'], true, vi], ['only a third language: nothing', [fr], ['vi', 'en'], true, null],
  ['built-in before add-ons', [vi, viFit, enIn, viIn], ['vi', 'en'], false, viIn], ['the language counts more than where it comes from', [enIn, vi], ['vi', 'en'], false, vi], ['add-ons: the fitting file first', [vi, viFit], ['vi'], false, viFit],
  ["the source's own file before built-in", [viIn, vi, ownVi], ['vi'], false, ownVi], ['prefer loose wins', [viIn, own], ['vi'], true, own], ['not when it is off', [viIn, own], ['vi'], false, viIn], ['"unknown" in the list', [own, en], ['vi', 'unknown', 'en'], false, own],
]) assert.equal(autoPick(list, prio, loose)?.id, want?.id, what);
const all = [enIn, viIn, en, vi]; assert.equal(savedPick('a', all), null); savePick('a', vi); savePick('b', null); assert.equal(savedPick('a', all), vi); assert.equal(savedPick('a', [en]), null, 'not in the list yet'); assert.equal(savedPick('b', all), 'off');
savePick('a', viIn); assert.equal(savedPick('a', all), viIn); const moved = [sub('1', 'fre', { emb: true }), sub('2', 'vie', { emb: true })]; assert.equal(savedPick('a', moved), moved[1], 'another source: the track of the same language'); assert.equal(savedPick('a', [moved[0]]), null);
for (let i = 0; i < 199; i++) savePick('n' + i, vi); assert.equal(savedPick('a', all), viIn); assert.equal(savedPick('b', all), null, 'the oldest goes'); box.set('orbo.subPicks', 'broken'); assert.equal(savedPick('a', all), null);
console.log('passed');
