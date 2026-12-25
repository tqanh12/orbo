// Settings of the desktop app that the website has no use for (it has no player): the same rows, texts and saved values as iOS ProfileSettings.swift. Loaded by desk-ui.ts. docs/APP_SPEC.md 19.4
import { LANGS, lang, t } from './i18n';
import { deleteProfile, edit, pref, setPref, state } from './store';
import { syncRows } from './rows';
import { confirmBox, makeSortable, sw } from './ui';
import { clearCache, esc, toast } from './util';
import { deskPages, invoke, listen, playerTools } from './desktop';
import { getPlayer, PLAYERS } from './views';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
const sec = (s: string) => `<h3 class="sec">${esc(s)}</h3>`, list = (...rows: (string | false)[]) => `<div class="list">${rows.filter(Boolean).join('')}</div>`, note = (s: string) => `<p class="note">${esc(s)}</p>`;
const label = (a: string, b = '') => `<span>${esc(a)}${b ? `<small>${esc(b)}</small>` : ''}</span>`;
/** A row reads its value when drawn and writes it when used; `bind` connects them all, so a row cannot be drawn without working. */
type Act = (el: HTMLElement) => void;
let acts: Act[] = [];
const act = (f: Act) => `data-act="${acts.push(f) - 1}"`;
const toggle = (a: string, b: string, get: () => boolean, set: (v: boolean) => void) => `<button class="item" ${act((el) => { el.onclick = () => { set(!get()); redraw(); }; })}>${label(a, b)}${sw(get())}</button>`;
const choice = (a: string, b: string, opts: [string, string][], cur: string, set: (v: string) => void) => `<div class="item">${label(a, b)}<select class="field" ${act((el) => { el.onchange = () => { set((el as HTMLSelectElement).value); redraw(); }; })}>${opts.map(([v, n]) => `<option value="${esc(v)}" ${v === cur ? 'selected' : ''}>${esc(n)}</option>`).join('')}</select></div>`;
const slider = (a: string, min: number, max: number, step: number, cur: number, show: (v: number) => string, set: (v: number) => void) => `<label class="item slide"><span>${esc(a)}</span><input type="range" min="${min}" max="${max}" step="${step}" value="${cur}" ${act((el) => { const i = el as HTMLInputElement, v = i.nextElementSibling!; i.oninput = () => { v.textContent = show(+i.value); set(+i.value); after?.(); }; })}><span class="v">${esc(show(cur))}</span></label>`;
const color = (a: string, cur: string, set: (hex: string) => void) => `<label class="item"><span>${esc(a)}</span><input type="color" value="#${esc(cur)}" ${act((el) => { const i = el as HTMLInputElement; i.oninput = () => { set(i.value.slice(1).toUpperCase()); after?.(); }; })}></label>`;
const link = (a: string, b: string, to: string) => `<a class="item" href="#/settings/${to}">${label(a, b)}<span class="v">›</span></a>`;
const ptog = (k: string, def: boolean, a: string, b = '') => toggle(a, b, () => pref(k, def), (v) => setPref(k, v));
let redraw = () => {}, after: (() => void) | null = null;

function page(el: HTMLElement, name: string, html: () => string, more?: (el: HTMLElement) => void) {
  const draw = () => { const y = scrollY; acts = []; after = null; el.innerHTML = `<div class="page"><div data-g="${name}">${html()}</div></div>`; const now = acts; el.querySelectorAll<HTMLElement>('[data-act]').forEach((x) => now[+x.dataset.act!](x)); more?.(el); scrollTo(0, y); };
  redraw = draw; draw();
}
const prof = () => state.current!, stream = () => (prof().stream ?? {}) as Record<string, any>, setStream = (x: object) => edit((p) => { p.stream = { ...(p.stream ?? {}), ...x }; });
const prio = (): string[] => { const p = prof(), l = p.preferredSubs?.length ? p.preferredSubs : [p.primarySub, p.secondarySub]; return [...new Set(l as string[])].filter((c) => c && c !== 'unknown'); };
const savePrio = (l: string[]) => { edit((p) => { p.preferredSubs = l; p.primarySub = l[0] ?? ''; p.secondarySub = l[1] ?? null; }); redraw(); };
const langName = (c: string) => LANGS.find((l) => l.code === c)?.name ?? c;

function playback(el: HTMLElement) {
  page(el, 'playback', () => {
    const own = getPlayer() === 'orbo', s = stream(), mode = s.mode ?? 'highest', ask = localStorage.getItem('orbo.askSub') !== '0', sources = state.addons.filter((a) => a.provides.includes('stream')), allowed: string[] = s.allowedAddons ?? [];
    return sec(tr('Trình phát', 'Player')) + list(choice(tr('Trình phát', 'Player'), own ? '' : tr('App khác: không tự lưu chỗ đang xem, không dùng phụ đề và âm thanh của Orbo.', 'Another app: the place you stopped is not saved by itself, and Orbo\'s subtitles and sound settings are not used.'), PLAYERS, getPlayer(), (v) => localStorage.setItem('orbo.player', v)),
        own && ptog('autoNext', false, t('autoNext')), own && ptog('autoSkipIntro', false, t('autoSkipIntro')), own && ptog('downmixStereo', false, tr('Trộn âm thanh về stereo', 'Mix audio down to stereo')),
        own && choice(t('audioLang'), t('audioLangDesc'), [['original', t('audioOriginal')], ...LANGS.map((l): [string, string] => [l.code, l.name])], pref('audioLang', 'original'), (v) => setPref('audioLang', v)))
      + sec(t('streamSelection')) + list(
        toggle(t('reuseLast'), t('reuseLastDesc'), () => stream().reuseLast === true, (v) => setStream({ reuseLast: v })),
        choice(t('autoSelect'), tr('Bấm Phát là chạy luôn. Muốn tự chọn: bấm nút danh sách cạnh nút Phát.', 'Play starts at once. To pick yourself, use the list button beside Play.'), [['manual', t('modeManual')], ['first', t('modeFirst')], ['highest', t('modeHighest')], ['regex', t('modeRegex')]], mode, (v) => setStream({ mode: v })),
        mode === 'regex' && `<label class="item"><span>${esc(t('regexPattern'))}</span><input class="rx" value="${esc(s.regex ?? '')}" placeholder="1080p.*(web|bluray)" spellcheck="false" ${act((x) => { const i = x as HTMLInputElement; i.onchange = () => { try { new RegExp(i.value, 'i'); setStream({ regex: i.value }); } catch { toast(tr('Mẫu regex không hợp lệ', 'Not a valid pattern')); } }; })}></label>`,
        mode !== 'manual' && choice(t('scopeOpt'), '', [['all', t('scopeAll')], ['movies', t('scopeMovies')], ['series', t('scopeSeries')]], s.scope ?? 'all', (v) => setStream({ scope: v })),
        mode !== 'manual' && slider(t('selTimeout'), 1, 15, 1, s.timeout ?? 3, (v) => v + 's', (v) => setStream({ timeout: v })),
        own && toggle(t('fallbackOpt'), '', () => stream().fallback !== false, (v) => setStream({ fallback: v })),
        ptog('hideSubStreams', true, tr('Ẩn file phụ đề khỏi danh sách nguồn', 'Hide subtitle files from the source list'), tr('Một số addon trả cả file .srt như một nguồn. Vẫn dùng chúng làm phụ đề.', 'Some addons return .srt files as sources. They are still used as subtitles.')),
        toggle(tr('Chỉ hiện link debrid', 'Only debrid links'), tr('Chỉ giữ link qua dịch vụ debrid (TorBox, Real-Debrid…).', 'Keeps only links that go through a debrid service (TorBox, Real-Debrid…).'), () => stream().onlyDebrid === true, (v) => setStream({ onlyDebrid: v })),
        link('Debrid', tr('Key TorBox, Real-Debrid, AllDebrid, Premiumize', 'TorBox, Real-Debrid, AllDebrid and Premiumize keys'), 'debrid'))
      + (sources.length > 1 ? sec(t('allowedAddons')) + list(...sources.map((a) => toggle(a.name, '', () => { const l: string[] = stream().allowedAddons ?? []; return !l.length || l.includes(a.id); }, (on) => {
        const ids = sources.map((x) => x.id), cur = allowed.length ? allowed.filter((x) => ids.includes(x)) : ids, next = on ? [...cur, a.id] : cur.filter((x) => x !== a.id); if (!next.length) { toast(tr('Cần ít nhất một addon', 'At least one addon is needed')); return; } setStream({ allowedAddons: next.length === ids.length ? [] : next }); }))) : '')
      + sec(t('subPriority')) + `<div class="list" id="dprio">${prio().map((c, i) => `<div class="item" data-i="${i}"><span class="ahandle" aria-hidden="true">≡</span><span class="lbl">${i + 1}  ${esc(langName(c))}</span><button class="v" title="${esc(t('delete'))}" ${act((x) => { x.onclick = () => savePrio(prio().filter((y) => y !== c)); })}>✕</button></div>`).join('')}${choice(t('addLanguage'), '', [['', ''], ...LANGS.filter((l) => !prio().includes(l.code)).map((l): [string, string] => [l.code, l.name])], '', (v) => { if (v) savePrio([...prio(), v]); })}</div>`
      + sec(t('subtitles')) + list(
        own && toggle(t('autoSubs'), t('autoSubsDesc'), () => prof().autoSubs !== false, (v) => edit((x) => { x.autoSubs = v; })),
        own && toggle(t('preferLoose'), t('preferLooseDesc'), () => prof().preferLooseSubs !== false, (v) => edit((x) => { x.preferLooseSubs = v; })),
        toggle(t('onlyPreferredSubs'), tr('Danh sách chỉ hiện ngôn ngữ ưu tiên.', 'Only list your preferred languages.'), () => prof().onlyPreferredSubs === true, (v) => edit((x) => { x.onlyPreferredSubs = v; })),
        own && ptog('sub_autoSync', true, tr('Tự đồng bộ', 'Auto sync'), tr('Khớp thời gian phụ đề rời với phụ đề trong file.', "Match addon subtitle timing to the file's own track.")),
        own && pref('sub_autoSync', true) && slider(tr('Dung sai đồng bộ', 'Sync tolerance'), 100, 1000, 100, +pref('sub_syncTol', 300), (v) => v + ' ms', (v) => setPref('sub_syncTol', v)),
        own && ptog('sub_stripSDH', false, tr('Ẩn mô tả âm thanh (SDH)', 'Hide sound descriptions (SDH)'), tr('Bỏ [tiếng động], (thở dài) và nhãn người nói.', 'Removes [noises], (sighs) and speaker labels.')),
        own && ptog('sub_forced', false, tr('Phụ đề forced', 'Forced subtitles'), tr('Khi tiếng trùng ngôn ngữ phụ đề: chỉ dùng track forced, không có thì tắt.', 'When audio matches the subtitle language: forced track only, else off.')),
        own && ptog('bilingual', false, t('bilingual')),
        own && link(tr('Giao diện phụ đề', 'Subtitle appearance'), tr('Phông chữ, cỡ, màu, nền, vị trí', 'Font, size, colours, background, position'), 'subtitles'),
        !own && toggle(tr('Chọn phụ đề trước khi mở app khác', 'Pick subtitles before the other app opens'), '', () => ask, (v) => localStorage.setItem('orbo.askSub', v ? '1' : '0')));
  }, (root) => { const l = root.querySelector<HTMLElement>('#dprio'); if (l) makeSortable(l, '.item[data-i]', (o) => { const c = prio(); savePrio(o.map((i) => c[i])); }); });
}

/** iOS SubtitleStyleView: same keys, so the look follows the profile to the phone and the TV. */
const LOOK: [string, unknown][] = [['sub_font', 'default'], ['sub_bold', false], ['sub_color', 'FFFFFF'], ['sub_textOp', 1], ['sub_bg', '000000'], ['sub_bgOp', 0], ['sub_outline', true], ['sub_shadow', true], ['subSize', 20], ['subPos', 0.05], ['sub2_pos', 'below'], ['sub2_color', 'FFD60A'], ['sub2_italic', true], ['sub2_bold', false], ['sub2_size', 18]];
function subtitleLook(el: HTMLElement) {
  const g = <V>(k: string) => pref(k, LOOK.find((x) => x[0] === k)![1]) as V, pct = (v: number) => Math.round(v * 100) + '%';
  const paint = () => {
    const box = el.querySelector<HTMLElement>('.sprev'); if (!box) return; const a = (hex: string, o: number) => `rgba(${[0, 2, 4].map((i) => parseInt(hex.slice(i, i + 2), 16)).join(',')},${o})`;
    const line = (x: string, two: boolean) => `<div><span style="font-size:${g<number>(two ? 'sub2_size' : 'subSize') * 1.1}px;color:${two ? '#' + g('sub2_color') : a(g('sub_color'), g('sub_textOp'))};font-weight:${g(two ? 'sub2_bold' : 'sub_bold') ? 800 : 600};font-style:${two && g('sub2_italic') ? 'italic' : 'normal'};font-family:${({ serif: 'serif', mono: 'monospace', rounded: 'ui-rounded,"Segoe UI Variable Display",sans-serif' } as Record<string, string>)[g<string>('sub_font')] ?? 'inherit'};background:${a(g('sub_bg'), g('sub_bgOp'))};text-shadow:${[g('sub_outline') && '0 0 2px #000,0 0 2px #000,0 0 3px #000', g('sub_shadow') && '1px 2px 4px rgba(0,0,0,.9)'].filter(Boolean).join(',') || 'none'}">${esc(x)}</span></div>`;
    const two = pref('bilingual', false) ? line('And the address is 221B Baker Street.', true) : '', top = g('sub2_pos') === 'top';
    box.innerHTML = `${top && two ? `<div style="top:8%;bottom:auto">${two}</div>` : ''}<div style="bottom:${6 + g<number>('subPos') * 60}%">${line('The name is Sherlock Holmes.', false)}${top ? '' : two}</div>`;
  };
  const tog = (k: string, a: string) => ptog(k, g<boolean>(k), a), col = (k: string, a: string) => color(a, g(k), (v) => setPref(k, v)), sl = (k: string, a: string, min: number, max: number, step: number, show: (v: number) => string) => slider(a, min, max, step, g(k), show, (v) => setPref(k, v));
  page(el, 'subtitles', () => `<div class="sprev"></div>` + note(tr('Áp dụng cho phụ đề chữ. Phụ đề dạng hình (PGS) giữ nguyên kiểu gốc.', 'Applies to text subtitles. Picture subtitles (PGS) keep their original look.'))
    + sec(tr('Phụ đề chính', 'Main subtitle')) + list(choice(tr('Phông chữ', 'Font'), '', [['default', tr('Mặc định', 'Default')], ['rounded', 'Rounded'], ['serif', 'Serif'], ['mono', 'Mono']], g('sub_font'), (v) => setPref('sub_font', v)), sl('subSize', tr('Cỡ chữ', 'Size'), 12, 40, 1, String), tog('sub_bold', tr('In đậm', 'Bold')), col('sub_color', tr('Màu chữ', 'Text colour')), sl('sub_textOp', tr('Độ đậm màu chữ', 'Text opacity'), 0.2, 1, 0.05, pct),
      tog('sub_outline', tr('Viền chữ', 'Outline')), tog('sub_shadow', tr('Bóng đổ', 'Shadow')), col('sub_bg', tr('Màu nền', 'Background colour')), sl('sub_bgOp', tr('Độ đậm nền', 'Background opacity'), 0, 1, 0.05, pct), sl('subPos', tr('Vị trí dọc (từ đáy)', 'Vertical position (from bottom)'), 0, 1, 0.01, pct))
    + sec(tr('Phụ đề thứ hai (song ngữ)', 'Second subtitle (dual)')) + list(ptog('bilingual', false, tr('Hiện phụ đề song ngữ', 'Show dual subtitles')), ...(pref('bilingual', false) ? [choice(tr('Vị trí', 'Placement'), '', [['below', tr('Dưới phụ đề chính', 'Below main subtitle')], ['top', tr('Trên đầu video', 'Top of the video')]], g('sub2_pos'), (v) => setPref('sub2_pos', v)), col('sub2_color', tr('Màu chữ', 'Text colour')), tog('sub2_bold', tr('In đậm', 'Bold')), tog('sub2_italic', tr('In nghiêng', 'Italic')), sl('sub2_size', tr('Cỡ chữ', 'Size'), 10, 40, 1, String)] : []))
    + `<div class="list" style="margin-top:14px"><button class="item danger" ${act((x) => { x.onclick = () => { LOOK.forEach(([k, v]) => setPref(k, v)); toast(tr('Đã đặt lại kiểu phụ đề', 'Subtitle style reset')); redraw(); }; })}>${label(tr('Đặt lại về mặc định', 'Reset to defaults'))}</button></div>`, () => { after = paint; paint(); });
}

interface Tuned { on: boolean; best: { conns: number; chunkMb: number; mbps: number; base: number } | null }
let tuned: Tuned | null = null, testing = '', verdict = '';
/** iOS "Playback speed": best number of connections for the user's own debrid link (APP_SPEC 6.14). */
const tune = () => { const b = tuned?.best, worth = !!b && b.conns > 1 && b.mbps / Math.max(b.base, 0.01) >= 1.25;
  return sec(tr('Tốc độ phát', 'Playback speed')) + list(`<button class="item" ${testing ? 'disabled' : ''} ${act((x) => { x.onclick = async () => {
      testing = tr('Đang thử…', 'Testing…'); verdict = ''; redraw(); const off = listen<string>('tune', (s) => { testing = s; const e = document.querySelector('.tst'); if (e) e.textContent = s; });
      await invoke<Tuned>('tune_run').then((t) => { tuned = t; }, (e) => { verdict = e === 'none' ? tr('Hãy phát một nguồn debrid trước, rồi quay lại đây.', 'Play a debrid source first, then come back.') : tr('Không thử được: link không cho tải từng phần hoặc file dưới 512 MB.', 'Could not test: the link does not support ranged downloads or the file is under 512 MB.'); }); void off.then((f) => (f as () => void)()); testing = ''; redraw(); }; })}>${label(tr('Chạy thử tốc độ', 'Run speed test'))}<span class="v tst">${esc(testing)}</span></button>`, worth && toggle(tr('Dùng khi phát debrid', 'Use when playing debrid'), '', () => tuned!.on, (v) => { tuned!.on = v; void invoke('tune_on', { on: v }); }))
    + note(verdict || (b ? (worth ? tr(`Nhanh nhất: ${b.conns} kết nối × ${b.chunkMb} MB · ${b.mbps.toFixed(1)} MB/s (gấp ${(b.mbps / b.base).toFixed(1)} lần một kết nối)`, `Fastest: ${b.conns} connections × ${b.chunkMb} MB · ${b.mbps.toFixed(1)} MB/s (${(b.mbps / b.base).toFixed(1)}× one connection)`) : tr('Trên mạng này không nhanh hơn rõ rệt, nên Orbo vẫn dùng một kết nối.', 'Not clearly faster on this network, so Orbo keeps using one connection.')) : tr('Đo tốc độ link debrid của bạn với 1 đến 8 kết nối (khoảng 25 giây) và dùng cách nhanh nhất trên máy này.', 'Measures your debrid link with 1 to 8 connections (about 25 seconds) and uses the fastest on this computer.'))); };
function debrid(el: HTMLElement) {
  void Promise.all([playerTools(), invoke<Tuned>('tune_get').catch(() => null)]).then(([T, x]) => { tuned = x; page(el, 'debrid', () => note(tr('Mỗi người tự mua gói và dán key của mình ở đây. Khi addon trả nguồn torrent, Orbo đổi nó thành link phát được qua dịch vụ của bạn; nguồn kèm ⚡ là file đã có sẵn.', 'Everyone brings their own plan and pastes their own key here. When an addon returns a torrent source, Orbo turns it into a playable link through your service; a source marked ⚡ is already cached.'))
    + T.SERVICES.map(([id, name]) => sec(name) + list(`<div class="item"><input class="rx key" type="password" autocomplete="off" placeholder="API key" value="${esc(T.debridKey(id) ?? '')}"><button class="btn small" ${act((b) => { const i = b.previousElementSibling as HTMLInputElement, say = b.nextElementSibling!; const save = async () => {
      const k = i.value.trim(); if (!k) { T.setDebridKey(id, ''); say.textContent = tr('Đã xoá key', 'Key removed'); return; } say.textContent = '…'; const who = await T.verifyKey(id, k); if (who) T.setDebridKey(id, k); say.textContent = who ? '✓ ' + who : tr('Key không đúng hoặc không kết nối được', 'Invalid key or no connection'); };
      b.onclick = () => void save(); i.onkeydown = (e) => { if (e.key === 'Enter') void save(); }; })}>${esc(tr('Lưu và kiểm tra', 'Save and test'))}</button><small class="kst">${T.debridKey(id) ? '✓' : ''}</small></div>`)).join('') + tune()); });
}
let dir = '';
function storage(el: HTMLElement) {
  if (!dir) void invoke<string>('dl_folder', { pick: false }).then((d) => { dir = d; if (el.isConnected && el.querySelector('[data-g=advanced]')) redraw(); }).catch(() => {});
  const btn = (a: string, b: string, f: () => void, cls = '') => `<button class="item ${cls}" ${act((x) => { x.onclick = f; })}>${label(a, b)}</button>`;
  page(el, 'advanced', () => sec(tr('Tải xuống', 'Downloads')) + list(`<a class="item" href="#/downloads">${label(tr('Phim đã tải', 'Downloaded films'), dir)}<span class="v">›</span></a>`,
      btn(tr('Đổi thư mục lưu', 'Change the folder'), tr('Chỉ áp dụng cho phim tải sau này.', 'For new downloads only.'), () => { void invoke<string>('dl_folder', { pick: true }).then((d) => { dir = d; redraw(); }); }),
      ptog('askDownloadSubs', false, tr('Hỏi chọn phụ đề khi tải', 'Ask which subtitles to download'), tr('Tắt: tự tải phụ đề của hai ngôn ngữ ưu tiên đầu.', 'Off: subtitles of your first two languages are saved.')),
      ptog('smartDownloads', false, tr('Tải thông minh', 'Smart downloads'), tr('Với phim bộ đã có tập tải về: xem xong một tập thì xóa file tập đó và tải tập tiếp theo.', 'For a series with downloaded episodes: after you finish one, its file is deleted and the next episode is downloaded.')))
    + sec(tr('Bộ nhớ', 'Storage')) + list(btn(t('clearCache'), '', () => { clearCache(); toast(tr('Đã xoá bộ nhớ đệm', 'Cache cleared')); }),
      btn(t('resetHomeRows'), '', () => { edit((p) => { p.homeRows = []; delete p.prefs?.rowsCustom; }); syncRows(prof()); clearCache(); toast(t('done')); }))
    + sec(t('profile')) + list(btn(t('deleteProfile'), t('deleteProfileNote'), () => { void confirmBox(t('deleteProfile') + '?').then(async (yes) => { if (!yes) return; await deleteProfile(prof().id); location.hash = '#/'; location.reload(); }); }, 'danger')));
}
Object.assign(deskPages, { advanced: storage, playback, subtitles: subtitleLook, debrid });
