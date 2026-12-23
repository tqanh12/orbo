// Settings that make sense with a remote (APP_SPEC 16.5); everything else is edited on the phone and arrives with the account.
import * as sb from '@web/supabase';
import * as cine from '@web/cinesense';
import { state, edit, pref, setPref, pull, changeLanguage, flush } from '@web/store';
import { CINESENSE } from '@web/config';
import { loadAddon } from '@web/addons';
import { syncRows } from '@web/rows';
import { clearRowCache } from '@web/util';
import { links, isLinked, unlink, trackingKeys, importOnce, startSimkl, pollSimkl, linkMdblist, type Service } from '@web/tracking';
import { t, LANGS } from '@web/i18n';
import type { Meta } from '@web/addons';
import { h, clear, toast, spinner, tr } from './dom';
import { focus, focusable, focused, group, firstIn } from './focus';
import { line } from './widgets';
import { pairBox, qrCanvas } from './qr';
import { streamPrefs, setStreamPrefs, subPriority, progress, epNum } from './data';
import { editor, pickLanguage } from './gate';
import { openDetail } from './detail';
import { shell, type Page } from './shell';
declare const __BUILD__: string;
const onOff = (b: boolean) => (b ? tr('Bật', 'On') : tr('Tắt', 'Off'));
export class Settings implements Page {
  el = h('div.page.set'); private cats: HTMLElement[] = []; private body = h('div.body.scroll'); private sec = 0; private stopLink = () => {}; private sub: (() => void) | null = null; private gen = 0; private entered = false;
  private secs: [string, () => void][] = [[tr('Tài khoản', 'Account'), () => this.account()], [tr('Hồ sơ & ngôn ngữ', 'Profile & language'), () => this.profile()], [t('playback'), () => this.playback()], [tr('Phụ đề', 'Subtitles'), () => this.subtitles()], [t('tracking'), () => this.tracking()], [t('addons'), () => this.addons()], ['Debrid', () => this.debrid()], [t('about'), () => this.about()]];
  constructor() {
    const col = h('div.cat', h('h1', t('settings'))); this.secs.forEach(([n], i) => { const c = focusable(h('div.c', n), { ok: () => this.intoBody(), focus: () => { if (this.sec !== i) this.open(i); } }); this.cats.push(c); col.appendChild(c); });
    group(col, { enter: () => this.cats[this.sec] }); group(this.body, { enter: () => firstIn(this.body), move: (d) => (d === 'left' ? this.cats[this.sec] : undefined) }); this.el.appendChild(col); this.el.appendChild(this.body); this.open(0);
  }
  private intoBody() { const f = firstIn(this.body); if (f) focus(f); }
  private open(i: number) { this.sec = i; this.sub = null; this.cats.forEach((c, k) => c.classList.toggle('sel', k === i)); this.redraw(); }
  /** Draws the section again and keeps the focus on the same row. */
  private redraw(at?: number) { const rows = Array.from(this.body.querySelectorAll('.f')), i = at ?? rows.indexOf(focused() as any), sc = this.body.scrollTop; this.wipe(); (this.sub ?? this.secs[this.sec][1])(); if (i >= 0 && this.entered) { const l = this.body.querySelectorAll<HTMLElement>('.f'); this.body.scrollTop = at === undefined ? sc : 0; if (l.length) focus(l[Math.min(i, l.length - 1)]); else focus(this.cats[this.sec]); } }
  private wipe() { this.gen++; this.stopLink(); this.stopLink = () => {}; clear(this.body); }
  private go(sub: (() => void) | null, at = 0) { this.sub = sub; this.redraw(at); }
  private row(label: string, value: string | null, note: string | null, ok: () => void) { this.body.appendChild(line(label, value, note, ok)); }
  private tog(label: string, on: boolean, note: string | null, set: (v: boolean) => void) { this.row(label, onOff(on), note, () => { set(!on); this.redraw(); }); }
  private note(s: string) { this.body.appendChild(h('div.note', s)); }
  back() { if (this.sub) { const i = this.from; this.go(null, i); return true; } return false; } private from = 0;
  private into(sub: () => void) { this.from = Math.max(0, Array.from(this.body.querySelectorAll('.f')).indexOf(focused() as any)); this.go(sub); }
  enter(top: boolean) { this.entered = true; if (top) { this.cats[0] && focus(this.cats[0]); } else focus(this.cats[this.sec]); } destroy() { this.stopLink(); this.gen++; } resume() { this.redraw(); }

  private account() {
    this.row('Email', sb.email(), null, () => {}); this.row(t('switchProfile'), state.current?.name ?? null, null, () => switchProfile());
    this.row(tr('Đồng bộ lại từ tài khoản', 'Sync from account now'), null, null, async () => { flush(); try { await pull(); toast('✓ ' + t('synced')); } catch { toast(t('errNetwork')); } });
    this.row(t('signOut'), null, null, async () => { flush(); await sb.signOut(); location.reload(); }); this.note(tr('Hồ sơ, danh sách, lịch sử và add-on được đồng bộ với điện thoại qua tài khoản Orbo.', 'Profiles, lists, history and add-ons sync with your phone through the Orbo account.'));
  }
  private profile() {
    const p = state.current!; this.row(tr('Sửa hồ sơ', 'Edit profile'), p.name, tr('Tên, ảnh đại diện, ngôn ngữ, mã PIN, trẻ em, xoá', 'Name, avatar, language, PIN, kids, delete'), () => editor(p, () => shell?.drawMenu(), false)); this.row(t('language'), LANGS.find((l) => l.code === p.language)?.name ?? p.language, null, () => pickLanguage(p.language, (c) => void changeLanguage(c, () => shell?.rebuild(true))));
    this.row(t('hiddenTitles'), String((p.hidden ?? []).length), null, () => this.into(() => { if (!p.hidden?.length) this.note(t('noHidden')); for (const x of [...(p.hidden ?? [])]) this.row(x.name, t('unhide'), null, () => { edit((q) => { q.hidden = (q.hidden ?? []).filter((y: any) => y.id !== x.id); }); this.redraw(); }); }));
    this.row(tr('Lịch sử xem', 'Watch history'), String((p.history ?? []).length), null, () => this.into(() => { if (!p.history?.length) this.note(t('empty')); for (const x of (p.history ?? []).slice(0, 200)) { const n = epNum(x.videoID); this.row(x.name + (n ? ` · S${n[0]} E${n[1]}` : ''), x.completed ? '✓' : Math.round(progress(x) * 100) + '%', null, () => openDetail({ id: x.imdb, type: x.type, name: x.name, poster: x.poster ?? undefined } as Meta)); } }));
    this.tog(t('onlyReleased'), p.onlyReleased === true, null, (v) => { edit((q) => { q.onlyReleased = v; }); if (p.cinesenseToken) void cine.saveFlags(p.cinesenseToken, v); }); this.note(tr('Hàng trang chủ và nguồn tìm kiếm: chỉnh trên điện thoại.', 'Home rows and search sources: edit them on your phone.'));
  }
  private playback() {
    const s = streamPrefs(); this.tog(tr('Tự chọn nguồn chất lượng cao nhất', 'Pick the best quality source'), s.mode !== 'manual', tr('Tắt: bấm Phát sẽ mở danh sách nguồn để chọn', 'Off: Play opens the source list'), (v) => setStreamPrefs({ mode: v ? 'highest' : 'manual' })); this.tog(tr('Chỉ link debrid', 'Only debrid links'), s.onlyDebrid, null, (v) => setStreamPrefs({ onlyDebrid: v })); this.tog(t('reuseLast'), s.reuseLast, t('reuseLastDesc'), (v) => setStreamPrefs({ reuseLast: v }));
    this.tog(tr('Phát trailer khi chọn poster', 'Play trailers on focus'), pref('tvTrailers', true), null, (v) => setPref('tvTrailers', v)); this.tog(t('autoNext'), pref('autoNext', false), null, (v) => setPref('autoNext', v)); this.tog(t('autoSkipIntro'), pref('autoSkipIntro', false), null, (v) => setPref('autoSkipIntro', v)); const a = pref('audioLang', 'original');
    this.row(t('audioLang'), a === 'original' ? t('audioOriginal') : LANGS.find((l) => l.code === a)?.name ?? a, t('audioLangDesc'), () => this.into(() => { for (const [c, n] of [['original', t('audioOriginal')], ...LANGS.map((l) => [l.code, l.name])]) this.row(n, c === a ? '✓' : null, null, () => { setPref('audioLang', c); this.go(null, this.from); }); }));
    this.note(tr('Trong lúc xem: OK = dừng/tiếp, ◀ ▶ = lùi/tới 10 giây (giữ = tua nhanh), ▲ ▼ = hiện nút.', 'While playing: OK = pause/play, ◀ ▶ = 10 s back/forward (hold = fast seek), ▲ ▼ = controls.'));
  }
  private subtitles() {
    const p = state.current!, list = subPriority(), name = (c: string) => (c === 'unknown' ? t('unknown') : LANGS.find((l) => l.code === c)?.name ?? c), save = (l: string[]) => { edit((x) => { x.preferredSubs = l; x.primarySub = l[0] ?? ''; x.secondarySub = l[1] ?? null; }); this.go(null, this.from); }; this.note(t('subPriority')); if (!list.length) this.note(tr('Chưa chọn ngôn ngữ nào: trình phát hiện mọi ngôn ngữ.', 'No language picked: the player lists every language.'));
    list.forEach((c, i) => this.row(`${i + 1}.  ${name(c)}`, tr('OK: sắp xếp / xoá', 'OK: reorder / remove'), null, () => this.into(() => { this.body.appendChild(h('h2', name(c))); const mv = (to: number) => { const l = list.filter((x) => x !== c); l.splice(to, 0, c); save(l); }; if (i > 0) { this.row(tr('Đưa lên đầu', 'Move to the top'), null, null, () => mv(0)); this.row(tr('Lên một bậc', 'Move up one'), null, null, () => mv(i - 1)); } if (i < list.length - 1) this.row(tr('Xuống một bậc', 'Move down one'), null, null, () => mv(i + 1)); this.row(tr('Xoá khỏi danh sách', 'Remove from the list'), null, null, () => save(list.filter((x) => x !== c))); })));
    this.row('+  ' + t('addLanguage'), null, null, () => this.into(() => { for (const [c, n] of [...LANGS.map((l) => [l.code, l.name]), ['unknown', t('unknown')]]) if (!list.includes(c)) this.row(n, null, null, () => save([...list, c])); }));
    this.tog(t('onlyPreferredSubs'), !!p.onlyPreferredSubs, t('onlyPreferredSubsDesc'), (v) => edit((x) => { x.onlyPreferredSubs = v; })); this.tog(t('autoSubs'), p.autoSubs !== false, t('autoSubsDesc'), (v) => edit((x) => { x.autoSubs = v; })); this.tog(t('preferLoose'), p.preferLooseSubs !== false, tr('Tự chọn phụ đề do addon của luồng cung cấp.', "Use subtitles supplied by the stream's addon."), (v) => edit((x) => { x.preferLooseSubs = v; }));
    this.tog(t('bilingual'), pref('bilingual', false), tr('Trong bảng phụ đề: chọn phụ đề 1 rồi phụ đề 2.', 'In the subtitle panel: pick subtitle 1, then subtitle 2.'), (v) => setPref('bilingual', v)); const z = +pref('subSize', 20) || 20; this.row(t('subSize'), String(z), tr('OK để đổi: 16 → 20 → 24 → 28 → 32', 'OK cycles 16 → 20 → 24 → 28 → 32'), () => { setPref('subSize', z >= 32 ? 16 : z + 4); this.redraw(); });
    this.tog(tr('Tự đồng bộ', 'Auto sync'), pref('sub_autoSync', true), tr('Khớp thời gian phụ đề rời với phụ đề trong file.', "Match addon subtitle timing to the file's own track."), (v) => setPref('sub_autoSync', v)); this.tog(tr('Ẩn mô tả âm thanh (SDH)', 'Hide sound descriptions (SDH)'), pref('sub_stripSDH', false), tr('Bỏ [tiếng động], (thở dài) và nhãn người nói.', 'Removes [noises], (sighs) and speaker labels.'), (v) => setPref('sub_stripSDH', v)); this.tog(tr('Phụ đề forced', 'Forced subtitles'), pref('sub_forced', false), tr('Khi tiếng trùng ngôn ngữ phụ đề: chỉ dùng track forced, không có thì tắt.', 'When audio matches the subtitle language: forced track only, else off.'), (v) => setPref('sub_forced', v));
  }
  private link(title: string, note: string, content: HTMLElement, stop: () => void) { this.body.appendChild(h('div', h('h2', title), h('div.note', note), content)); this.stopLink = stop; focus(this.cats[this.sec]); }
  private tracking() {
    const names: [Service, string][] = [['trakt', 'Trakt'], ['simkl', 'Simkl'], ['mdblist', 'MDBList']], id = state.current!.id, put = (s: Service, v: object) => localStorage.setItem('orbo.trk.' + id, JSON.stringify({ ...links(), [s]: v })), ok = async (s: Service, n: string) => { toast(tr('Đã kết nối, đang nhập lịch sử…', 'Linked, importing history…')); await importOnce(s).catch(() => 0); toast(n + ' ✓'); if (this.sub) this.go(null, this.from); };
    for (const [s, n] of names) { const on = isLinked(s); this.row(n, on ? links()[s]?.user ?? '✓' : t('connect'), on ? tr('OK để ngắt kết nối', 'OK to disconnect') : null, () => { if (on) { unlink(s); this.redraw(); return; } this.into(() => { const g = this.gen;
      if (s === 'simkl') { const box = h('div', spinner()); let off = false; this.link(n, tr('Quét mã, nhập mã bên cạnh. TV tự nhận khi xong.', 'Scan, then enter the code shown. The TV continues by itself.'), box, () => { off = true; }); void startSimkl().then((p) => { if (g !== this.gen) return; clear(box).appendChild(h('div.pinrow', qrCanvas(p.url, 480), h('div', h('div.dim', p.url.replace('https://', '')), h('div.code', p.code)))); void pollSimkl(p.code, () => off).then((r) => { if (r && !off) void ok(s, n); }); }).catch((e) => { clear(box).appendChild(h('div.err', String(e?.message ?? e))); }); return; }
      if (s === 'trakt') void trackingKeys().then((k) => { if (g !== this.gen) return; if (!k?.traktClientId) { this.note('Trakt: ' + t('errGeneric')); return; } const q = pairBox('trakt', { service: k.traktClientId, profile: state.current!.name }, async (r) => { put('trakt', { access: r.access, refresh: r.refresh ?? undefined, user: r.user ?? undefined }); await ok(s, n); }); this.link(n, tr('Quét mã, đăng nhập Trakt trên điện thoại. TV tự nhận kết nối.', 'Scan, sign in to Trakt on your phone. The TV picks it up by itself.'), q.el, q.stop); });
      else { const q = pairBox('mdblist', { profile: state.current!.name }, async (r) => { await linkMdblist(r.key); await ok(s, n); }); this.link(n, tr('Quét mã, dán API key MDBList trên điện thoại.', 'Scan and paste your MDBList API key on the phone.'), q.el, q.stop); } }); }); }
    this.note(tr('Kết nối bằng mã QR: quét bằng điện thoại, đăng nhập dịch vụ ở đó.', 'Connect with a QR code: scan with your phone and sign in there.'));
  }
  private addons() {
    const p = state.current!; this.row('+  ' + tr('Thêm add-on (QR)', 'Add add-on (QR)'), null, null, () => this.into(() => { const q = pairBox('addon', { profile: p.name }, async (r) => { let a; try { a = await loadAddon(r.url); } catch { throw new Error(tr('Không đọc được add-on này', "Couldn't load this add-on")); } edit((x) => { x.addons = [...x.addons.filter((y) => y.base !== a.base), a]; }); syncRows(state.current); toast(a.name + ' ✓'); this.go(null, 0); }); this.link(tr('Thêm add-on', 'Add an add-on'), tr('Quét mã, dán link manifest trên điện thoại.', 'Scan and paste the manifest link on your phone.'), q.el, q.stop); }));
    for (const a of p.addons) this.row(a.name, onOff(!a.disabled), a.base.startsWith(CINESENSE) ? tr('Add-on cá nhân của hồ sơ', "This profile's personal add-on") : a.base.replace(/^https?:\/\//, '').split('/')[0], () => { edit((x) => { x.addons = x.addons.map((y) => (y.base === a.base ? { ...y, disabled: !y.disabled } : y)); }); syncRows(state.current); this.redraw(); }); this.note(tr('Xoá và sắp xếp add-on: làm trên điện thoại.', 'Remove and reorder add-ons on your phone.'));
  }
  private debrid() { this.note(tr('Trên TV này, link debrid đến từ add-on của bạn (add-on đã gắn key debrid). Key debrid riêng của Orbo dùng trên iPhone, iPad, Android và Android TV.', "On this TV, debrid links come from your add-ons (an add-on set up with your debrid key). Orbo's own debrid keys work on iPhone, iPad, Android and Android TV.")); this.tog(tr('Chỉ link debrid', 'Only debrid links'), streamPrefs().onlyDebrid, null, (v) => setStreamPrefs({ onlyDebrid: v })); }
  private about() { this.row('Orbo', `${__BUILD__}`, null, () => {}); this.row(t('clearCache'), null, null, async () => { await clearRowCache(true); toast('✓'); }); this.note(tr('Orbo không chứa nội dung nào. Phim và nguồn phát đến từ add-on bạn tự thêm.', 'Orbo contains no content. Titles and streams come from the add-ons you add.')); }
}
let switchProfile = () => {}; export const onSwitchProfile = (f: () => void) => { switchProfile = f; };
