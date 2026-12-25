// The two TV layouts (APP_SPEC 16.10): Orbo Spotlight and Orbo Cinema. Chosen at the first start, changed in Settings, kept on this TV.
import { h, tr } from './dom';
import { pushLayer, popLayer, focus, focusable, group, type Layer } from './focus';
import { confirmExit } from './app';

/** 'cine' = Orbo Spotlight, 'full' = Orbo Cinema (the names Android TV stores); null = not chosen yet. */
export type Ui = 'cine' | 'full';
export const uiMode = (): Ui | null => { const v = localStorage.getItem('orbo.tvUi'); return v === 'cine' || v === 'full' ? v : null; };
export const uiName = (m = uiMode()) => (m === 'full' ? 'Orbo Cinema' : 'Orbo Spotlight');
export const setUi = (m: Ui) => localStorage.setItem('orbo.tvUi', m);

const COLORS = ['#4A5A7A', '#7A4A4A', '#4A7A5A', '#7A6A3A', '#5A4A7A'];
const posters = (n: number) => Array.from({ length: n }, (_, i) => { const e = h('i'); e.style.background = COLORS[i % 5]; return e; });
const lines = (...cls: string[]) => h('div.tx', ...cls.map((c) => h('u.' + c)));
/** The two layouts as picture cards; `now` = the one in use (Settings), null at the first start. */
export function uiCards(now: Ui | null, pick: (m: Ui) => void): HTMLElement {
  const card = (m: Ui, tag: string | null, text: string[], pic: HTMLElement) => focusable(h('div.uic' + (now === m ? '.cur' : ''), pic, h('div.un', h('span', uiName(m)), now === m ? h('em.on', tr('Đang dùng', 'In use')) : tag && h('em', tag)), ...text.map((x) => h('div.ul', x))), { ok: () => pick(m) });
  const a = card('cine', tr('Khuyên dùng', 'Recommended'), [tr('Logo và thông tin bên trái, ảnh và trailer ở góc trên bên phải', 'Logo and details on the left, picture and trailer top right'), tr('Hàng poster đứng yên ở nửa dưới màn hình', 'Poster rows stay put in the lower half'), tr('Trailer 21:9 hiện đủ, không bị cắt', '21:9 trailers show whole, never cropped')], h('div.sk.s1', h('div.pc'), lines('w1', 'w2', 'w3'), h('div.ps', ...posters(9))));
  const b = card('full', null, [tr('Ảnh lớn đầu trang, phim đang chọn nở thành thẻ ngang', 'Big banner on top, the focused title opens into a wide card'), tr('Trailer phát ngay trong thẻ đang chọn', 'Its trailer plays right inside the card'), tr('Như rạp chiếu tại nhà', 'Feels like a cinema at home')], h('div.sk.s2', h('div.pc', lines('w1', 'w2', 'bt')), h('div.ps', h('i.big'), ...posters(5))));
  return group(h('div.uis', a, b), { enter: () => (now === 'full' ? b : a), move: (d, cur) => (d === 'right' ? b : d === 'left' ? (cur === a && now ? false : a) : !(d === 'down' && now)) });
}
/** First start: pick the layout, before signing in. */
export function chooser(): Promise<void> {
  return new Promise((res) => {
    const cards = uiCards(null, (m) => { setUi(m); popLayer(layer); res(); }), el = h('div.layer.uich', h('div.brand', 'ORBO'), h('h1', tr('Chọn giao diện cho TV', 'Choose your TV layout')), h('p', tr('Đổi lại lúc nào cũng được trong Cài đặt', 'You can change it any time in Settings')), cards), layer: Layer = { el, back: confirmExit };
    document.getElementById('stage')!.appendChild(el); pushLayer(layer); focus(cards.firstChild as HTMLElement);
  });
}
