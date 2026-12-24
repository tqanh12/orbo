// Settings that make sense with a remote (APP_SPEC 16.5); everything else is edited on the phone and arrives with the account.
import * as sb from '@web/supabase';
import * as cine from '@web/cinesense';
import { state, edit, pref, setPref, pull, changeLanguage, flush } from '@web/store';
import { CINESENSE } from '@web/config';
import { uiMode, uiName, setUi } from './layout';
import { loadAddon } from '@web/addons';
import { syncRows } from '@web/rows';
import { trackingKeys } from '@web/tracking';
import { TRACKERS, login, trackerLinked, setLogin, startDevice, importTracker, pullTrackers, type Svc } from '@web/trackers';
import { SERVICES, debridKey, setDebridKey, verifyKey } from './debrid';
import { t, LANGS } from '@web/i18n';
import type { Meta } from '@web/addons';
import { h, clear, toast, spinner, tr } from './dom';
import { focus, focusable, focused, group, firstIn } from './focus';
import { line, button } from './widgets';
import { pairBox, qrCanvas } from './qr';
import { streamPrefs, setStreamPrefs, subPriority, progress, epNum } from './data';
import { editor, pickLanguage } from './gate';
import { openDetail } from './detail';
import { shell, type Page } from './shell';
import { trailersOn, setTrailers } from './platform';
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
    this.row(tr('Đồng bộ lại từ tài khoản', 'Sync from account now'), null, null, async () => { flush(); try { await pull(); await pullTrackers(true); toast('✓ ' + t('synced')); } catch { toast(t('errNetwork')); } });
    this.row(t('signOut'), null, null, async () => { flush(); await sb.signOut(); location.reload(); }); this.note(tr('Hồ sơ, danh sách, lịch sử, add-on và key được đồng bộ với điện thoại qua tài khoản Orbo.', 'Profiles, lists, history, add-ons and keys sync with your phone through the Orbo account.'));
  }
  private profile() {
    const p = state.current!; this.row(tr('Sửa hồ sơ', 'Edit profile'), p.name + (p.kid ? '  ·  ' + t('kidProfile') : ''), tr('Tên, ảnh đại diện, ngôn ngữ, mã PIN, trẻ em, xoá', 'Name, avatar, language, PIN, kids, delete'), () => editor(p, () => shell?.drawMenu(), false)); this.row(t('language'), LANGS.find((l) => l.code === p.language)?.name ?? p.language, null, () => pickLanguage(p.language, (c) => void changeLanguage(c, () => shell?.rebuild(true))));
    this.row(tr('Giao diện ứng dụng', 'App layout'), uiName(), tr('OK để đổi: Orbo Spotlight ↔ Orbo Cinema', 'OK switches: Orbo Spotlight ↔ Orbo Cinema'), () => { setUi(uiMode() === 'full' ? 'cine' : 'full'); shell?.relayout(); });
    this.row(t('hiddenTitles'), String((p.hidden ?? []).length), null, () => this.into(() => { if (!p.hidden?.length) this.note(t('noHidden')); for (const x of [...(p.hidden ?? [])]) this.row(x.name, t('unhide'), null, () => { edit((q) => { q.hidden = (q.hidden ?? []).filter((y: any) => y.id !== x.id); }); this.redraw(); }); }));
    this.row(tr('Lịch sử xem', 'Watch history'), String((p.history ?? []).length), null, () => this.into(() => { if (!p.history?.length) this.note(t('empty')); for (const x of (p.history ?? []).slice(0, 200)) { const n = epNum(x.videoID); this.row(x.name + (n ? ` · S${n[0]} E${n[1]}` : ''), x.completed ? '✓' : Math.round(progress(x) * 100) + '%', null, () => openDetail({ id: x.imdb, type: x.type, name: x.name, poster: x.poster ?? undefined } as Meta)); } }));
    this.tog(t('onlyReleased'), p.onlyReleased === true, null, (v) => { edit((q) => { q.onlyReleased = v; }); if (p.cinesenseToken) void cine.saveFlags(p.cinesenseToken, v); }); this.note(tr('Hàng trang chủ và nguồn tìm kiếm: chỉnh trên điện thoại.', 'Home rows and search sources: edit them on your phone.'));
  }
  private playback() {
    const s = streamPrefs(); this.tog(tr('Tự chọn nguồn chất lượng cao nhất', 'Pick the best quality source'), s.mode !== 'manual', tr('Tắt: bấm Phát sẽ mở danh sách nguồn để chọn', 'Off: Play opens the source list'), (v) => setStreamPrefs({ mode: v ? 'highest' : 'manual' })); this.p2p();
    this.tog(tr('Chỉ link debrid', 'Only debrid links'), s.onlyDebrid, null, (v) => setStreamPrefs({ onlyDebrid: v })); this.tog(t('reuseLast'), s.reuseLast, null, (v) => setStreamPrefs({ reuseLast: v }));
    this.tog(tr('Phát trailer khi chọn poster', 'Play trailers on focus'), trailersOn(), tr('Tắt: poster đang chọn không mở rộng, không phát trailer (giao diện vẫn giữ nguyên)', "Off: the focused poster doesn't open wide and no trailer plays (the layout stays)"), setTrailers); this.tog(t('autoNext'), pref('autoNext', false), null, (v) => setPref('autoNext', v)); this.tog(t('autoSkipIntro'), pref('autoSkipIntro', false), null, (v) => setPref('autoSkipIntro', v));
    this.note(tr('Trong lúc xem: OK = dừng/tiếp, ◀ ▶ = lùi/tới 10 giây (giữ = tua nhanh), ▲ ▼ = hiện nút. Trên thanh tiến độ: ◀ ▶ = 10 giây, giữ = tua nhanh.', 'While playing: OK = pause/play, ◀ ▶ = 10 s back/forward (hold = fast seek), ▲ ▼ = controls. On the progress bar: ◀ ▶ = 10 s, hold = fast seek.'));
  }
  /** Locked: the TV apps have no torrent engine (APP_SPEC 18.3). The profile's own `allowP2P` is left as it is, the desktop app uses it. */
  private p2p() {
    const why = tr('App trên TV này chưa hỗ trợ P2P. Nguồn torrent cần key debrid (mục Debrid).', "This TV app doesn't support P2P. Torrent sources need a debrid key (see Debrid)."), r = line(t('p2p'), onOff(false), why, () => toast(why)); r.classList.add('locked'); r.setAttribute('aria-disabled', 'true'); this.body.appendChild(r);
  }
  private subtitles() {
    const p = state.current!, list = subPriority(), name = (c: string) => (c === 'unknown' ? t('unknown') : LANGS.find((l) => l.code === c)?.name ?? c), save = (l: string[]) => { edit((x) => { x.preferredSubs = l; x.primarySub = l[0] ?? ''; x.secondarySub = l[1] ?? null; }); this.go(null, this.from); }; this.note(tr('Ngôn ngữ phụ đề ưu tiên (trên cùng = cao nhất)', 'Preferred subtitle languages (top = highest)')); if (!list.length) this.note(tr('Chưa chọn ngôn ngữ nào: trình phát hiện mọi ngôn ngữ.', 'No language picked: the player lists every language.'));
    list.forEach((c, i) => this.row(`${i + 1}.  ${name(c)}`, tr('OK: sắp xếp / xoá', 'OK: reorder / remove'), null, () => this.into(() => { this.body.appendChild(h('h2', name(c))); const mv = (to: number) => { const l = list.filter((x) => x !== c); l.splice(to, 0, c); save(l); }; if (i > 0) { this.row(tr('Đưa lên đầu', 'Move to the top'), null, null, () => mv(0)); this.row(tr('Lên một bậc', 'Move up one'), null, null, () => mv(i - 1)); } if (i < list.length - 1) this.row(tr('Xuống một bậc', 'Move down one'), null, null, () => mv(i + 1)); this.row(tr('Xoá khỏi danh sách', 'Remove from the list'), null, null, () => save(list.filter((x) => x !== c))); })));
    this.row('+  ' + t('addLanguage'), null, null, () => this.into(() => { for (const [c, n] of [...LANGS.map((l) => [l.code, l.name]), ['unknown', t('unknown')]]) if (!list.includes(c)) this.row(n, null, null, () => save([...list, c])); }));
    this.tog(t('onlyPreferredSubs'), !!p.onlyPreferredSubs, t('onlyPreferredSubsDesc'), (v) => edit((x) => { x.onlyPreferredSubs = v; })); this.tog(t('autoSubs'), p.autoSubs !== false, t('autoSubsDesc'), (v) => edit((x) => { x.autoSubs = v; })); this.tog(t('preferLoose'), p.preferLooseSubs !== false, tr('Tự chọn phụ đề do addon của luồng cung cấp.', "Use subtitles supplied by the stream's addon."), (v) => edit((x) => { x.preferLooseSubs = v; }));
    this.tog(t('bilingual'), pref('bilingual', false), tr('Trong bảng phụ đề: chọn phụ đề 1 rồi phụ đề 2.', 'In the subtitle panel: pick subtitle 1, then subtitle 2.'), (v) => setPref('bilingual', v)); const z = +pref('subSize', 20) || 20; this.row(t('subSize'), String(z), tr('OK để đổi: 16 → 20 → 24 → 28 → 32', 'OK cycles 16 → 20 → 24 → 28 → 32'), () => { setPref('subSize', z >= 32 ? 16 : z + 4); this.redraw(); });
    this.tog(tr('Tự đồng bộ', 'Auto sync'), pref('sub_autoSync', true), tr('Khớp thời gian phụ đề rời với phụ đề trong file.', "Match addon subtitle timing to the file's own track."), (v) => setPref('sub_autoSync', v)); this.tog(tr('Ẩn mô tả âm thanh (SDH)', 'Hide sound descriptions (SDH)'), pref('sub_stripSDH', false), tr('Bỏ [tiếng động], (thở dài) và nhãn người nói.', 'Removes [noises], (sighs) and speaker labels.'), (v) => setPref('sub_stripSDH', v)); this.tog(tr('Phụ đề forced', 'Forced subtitles'), pref('sub_forced', false), tr('Khi tiếng trùng ngôn ngữ phụ đề: chỉ dùng track forced, không có thì tắt.', 'When audio matches the subtitle language: forced track only, else off.'), (v) => setPref('sub_forced', v)); this.note(tr('Ngôn ngữ ưu tiên và các lựa chọn trên thuộc hồ sơ này, đồng bộ với điện thoại. Kiểu chữ phụ đề: chỉnh trên điện thoại.', 'Preferred languages and these choices belong to this profile and sync with your phone. Subtitle font style: edit it on your phone.'));
  }
  private link(title: string, note: string, content: HTMLElement, stop: () => void) { this.body.appendChild(h('div', h('h2', title), note && h('div.note', note), content)); this.stopLink = stop; focus(this.cats[this.sec]); }
  private tracking() {
    const p = state.current!, ok = async (s: Svc, n: string, l: { access: string; refresh?: string; user?: string }) => { setLogin(p, s, l); toast(tr('Đã kết nối, đang nhập lịch sử…', 'Linked, importing history…')); await importTracker(p, s).catch(() => 0); toast(n + ' ✓'); void pullTrackers(true); if (this.sub) this.go(null, this.from); };
    for (const [s, n] of TRACKERS) { const on = trackerLinked(s), l = login(s), title = tr('Kết nối ', 'Connect ') + n;
      this.row(n, on ? l?.user || '✓' : tr('Kết nối', 'Connect'), on ? (l?.reauth ? tr('Cần đăng nhập lại', 'Sign in again') : tr('OK để ngắt kết nối', 'OK to disconnect')) : null, () => { if (on) { setLogin(p, s, null); this.redraw(); return; } this.into(() => { const g = this.gen;
        if (s === 'simkl' || s === 'wetrakr') { this.device(s, n, title, (x) => ok(s, n, x)); return; }
        if (s === 'trakt') void trackingKeys().then((k) => { if (g !== this.gen) return; if (!k?.traktClientId) { this.note('Trakt: ' + t('errGeneric')); return; } const q = pairBox('trakt', { service: k.traktClientId, profile: p.name }, (r) => ok(s, n, { access: r.access, refresh: r.refresh ?? undefined, user: r.user ?? undefined }), 520); this.link(title, tr('Quét mã, đăng nhập Trakt trên điện thoại. TV tự nhận kết nối.', 'Scan, sign in to Trakt on your phone. The TV picks it up by itself.'), q.el, q.stop); });
        else { const q = pairBox('mdblist', { profile: p.name }, async (r) => { const key = String(r.key ?? '').trim(), a = await fetch('https://api.mdblist.com/user?apikey=' + encodeURIComponent(key)), j: any = await a.json().catch(() => ({})); if (!a.ok || j.error) throw new Error('MDBList: ' + (j.error || 'HTTP ' + a.status)); await ok(s, n, { access: key, user: j.username ?? j.user_name }); }, 520); this.link(title, tr('Quét mã, dán API key MDBList trên điện thoại.', 'Scan and paste your MDBList API key on the phone.'), q.el, q.stop); } }); }); }
    this.note(tr('Kết nối bằng mã QR: quét bằng điện thoại, đăng nhập dịch vụ ở đó. Kết nối trên điện thoại cũng tự có trên TV (cùng hồ sơ).', 'Connect with a QR code: scan with your phone and sign in there. Services linked on the phone show up here too (same profile).'));
  }
  /** Simkl / WeTrakr: QR to the service's own page + the code to type there. */
  private device(s: 'simkl' | 'wetrakr', n: string, title: string, ok: (l: { access: string; refresh?: string; user?: string }) => Promise<void>) {
    const g = this.gen, box = h('div', spinner()); let off = false; this.link(title, '', box, () => { off = true; });
    const fail = (e: any) => { if (g !== this.gen) return; const b = button(tr('Thử lại', 'Try again'), null, () => this.redraw(0)); clear(box).appendChild(h('div.err', String(e?.message ?? e))); box.appendChild(b); focus(b); };
    void startDevice(s).then(async (p) => {
      if (g !== this.gen) return; clear(box).appendChild(h('div.pinrow', qrCanvas(p.url, 480), h('div', h('div.dim', tr('1. Quét mã hoặc mở', '1. Scan or open')), h('div', p.url.replace('https://', '')), h('div.dim', tr('2. Nhập mã', '2. Enter the code')), h('div.code', p.code), h('div.dim.small', tr(`TV tự nhận khi ${n} xác nhận.`, `The TV continues once ${n} confirms.`, `Der Fernseher macht weiter, sobald ${n} bestätigt.`)))));
      for (const end = Date.now() + 15 * 60_000; !off && Date.now() < end;) { await new Promise((r) => setTimeout(r, p.every * 1000)); if (off) return; const l = await p.poll(); if (l) { if (!off) await ok(l); return; } } if (!off) this.redraw(0);
    }).catch(fail);
  }
  private addons() {
    const p = state.current!; this.row('+  ' + tr('Thêm add-on (QR)', 'Add add-on (QR)'), null, null, () => this.into(() => { const q = pairBox('addon', { profile: p.name }, async (r) => { let a; try { a = await loadAddon(r.url); } catch { throw new Error(tr('Không đọc được add-on này', "Couldn't load this add-on")); } edit((x) => { x.addons = [...x.addons.filter((y) => y.base !== a.base), a]; }); syncRows(state.current); toast(a.name + ' ✓'); this.go(null, 0); }); this.link(tr('Thêm add-on', 'Add an add-on'), tr('Quét mã, dán link manifest trên điện thoại.', 'Scan and paste the manifest link on your phone.'), q.el, q.stop); }));
    for (const a of p.addons) this.row(a.name, onOff(!a.disabled), a.base.startsWith(CINESENSE) ? tr('Add-on cá nhân của hồ sơ', "This profile's personal add-on") : a.base.replace(/^https?:\/\//, '').slice(0, 60), () => { edit((x) => { x.addons = x.addons.map((y) => (y.base === a.base ? { ...y, disabled: !y.disabled } : y)); }); syncRows(state.current); this.redraw(); }); this.note(tr('Xoá và sắp xếp add-on: làm trên điện thoại.', 'Remove and reorder add-ons on your phone.'));
  }
  private debrid() {
    for (const [s, n] of SERVICES) { const on = !!debridKey(s); this.row(n, on ? '✓' : tr('Thêm key', 'Add key'), on ? tr('OK để xoá key', 'OK to remove the key') : null, () => { if (on) { setDebridKey(s, ''); this.redraw(); return; } this.into(() => {
      const q = pairBox('debrid', { service: s, profile: state.current!.name }, async (r) => { const sv = String(r.service ?? s), k = String(r.key ?? '').trim(), who = await verifyKey(sv, k); if (!who) throw new Error(tr('Key không hợp lệ, thử lại', 'Invalid key, try again')); setDebridKey(sv, k); toast('✓ ' + who); this.go(null, this.from); }, 520); this.link(n, tr('Quét mã, dán API key trên điện thoại.', 'Scan and paste the API key on your phone.'), q.el, q.stop); }); }); }
    this.note(tr('Key theo từng hồ sơ và đồng bộ với điện thoại.', 'Keys belong to the profile and sync with your phone.'));
  }
  private about() { this.row('Orbo', `${__BUILD__}`, null, () => {}); const c = localStorage.getItem('orbo.crash'); if (c) this.row(tr('Lỗi gần nhất (chụp màn hình gửi mình)', 'Last crash (send a screenshot)'), null, c.split('\n').slice(0, 7).join('\n').slice(0, 420), () => { localStorage.removeItem('orbo.crash'); this.redraw(); }); this.note(tr('Orbo không chứa nội dung nào. Phim và nguồn phát đến từ add-on bạn tự thêm.', 'Orbo contains no content. Titles and streams come from the add-ons you add.')); }
}
let switchProfile = () => {}; export const onSwitchProfile = (f: () => void) => { switchProfile = f; };
