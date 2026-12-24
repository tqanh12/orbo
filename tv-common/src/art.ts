// The big picture of Orbo Cinema: how it fills its box, and its tint (Android: TvFocalCanvas with noFace, TvGlow).
export interface Art { im: HTMLImageElement; tint: string }
const load = (src: string, cors: boolean) => new Promise<HTMLImageElement>((ok, no) => { const i = new Image(); if (cors) i.crossOrigin = 'anonymous'; i.onload = () => ok(i); i.onerror = no; i.src = src; });
/** Loads the picture; pictures of a host that does not let us read them get no tint. */
export async function art(src: string): Promise<Art | null> {
  const im = await load(src, true).catch(() => load(src, false)).catch(() => null); if (!im) return null; const out: Art = { im, tint: '#000' };
  try {
    const W = 64, H = Math.max(8, Math.round((64 * im.naturalHeight) / im.naturalWidth)), c = document.createElement('canvas'); c.width = W; c.height = H; const g = c.getContext('2d')!; g.drawImage(im, 0, 0, W, H); const d = g.getImageData(0, 0, W, H).data, sum = [0, 0, 0];
    for (let i = 0; i < W * H; i++) for (let k = 0; k < 3; k++) sum[k] += d[i * 4 + k];
    const avg = sum.map((v) => v / (W * H)), dim = 115 / Math.max(...avg, 115); out.tint = `rgb(${avg.map((v) => Math.round(v * dim)).join()})`;   // never brighter than 45 %
  } catch { /* not readable */ }
  return out;
}
/** Shows the picture as whole as the box allows: a backdrop is already composed, and there is no face finder here. No zoom, centred sideways;
 *  what must go (the box is wider than 16:9) goes a quarter off the top and the rest off the bottom, so heads near the top stay in (Cane 24/12). */
export function place(a: Art, w: number, h: number) {
  const iw = a.im.naturalWidth || 16, ih = a.im.naturalHeight || 9, s = Math.max(w / iw, h / ih), sw = iw * s, sh = ih * s;
  Object.assign(a.im.style, { width: Math.ceil(sw) + 'px', height: Math.ceil(sh) + 'px', left: Math.round((w - sw) / 2) + 'px', top: Math.round((h - sh) / 4) + 'px' });
}
/** A tiny copy, drawn large: a blur that costs a TV nothing. */
export function blurred(im: HTMLImageElement): HTMLCanvasElement { const c = document.createElement('canvas'); c.width = 16; c.height = 9; c.getContext('2d')!.drawImage(im, 0, 0, 16, 9); return c; }
