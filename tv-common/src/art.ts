// Where the subject of a picture is, and its tint: for the big banner of Orbo Cinema (Android: TvFocalCanvas, TvGlow).
export interface Art { im: HTMLImageElement; x: number; y: number; tint: string }
const load = (src: string, cors: boolean) => new Promise<HTMLImageElement>((ok, no) => { const i = new Image(); if (cors) i.crossOrigin = 'anonymous'; i.onload = () => ok(i); i.onerror = no; i.src = src; });
/** Loads the picture; pictures of a host that does not let us read them keep the centre and no tint. */
export async function art(src: string): Promise<Art | null> {
  const im = await load(src, true).catch(() => load(src, false)).catch(() => null); if (!im) return null; const out: Art = { im, x: 0.5, y: 0.4, tint: '#000' };
  try {
    const W = 64, H = Math.max(8, Math.round((64 * im.naturalHeight) / im.naturalWidth)), c = document.createElement('canvas'); c.width = W; c.height = H; const g = c.getContext('2d')!; g.drawImage(im, 0, 0, W, H); const d = g.getImageData(0, 0, W, H).data, L = new Float32Array(W * H), sum = [0, 0, 0];
    for (let i = 0; i < W * H; i++) { L[i] = d[i * 4] * 0.299 + d[i * 4 + 1] * 0.587 + d[i * 4 + 2] * 0.114; for (let k = 0; k < 3; k++) sum[k] += d[i * 4 + k]; }
    const avg = sum.map((v) => v / (W * H)), dim = 115 / Math.max(...avg, 115); out.tint = `rgb(${avg.map((v) => Math.round(v * dim)).join()})`;   // never brighter than 45 %
    let sx = 0, sy = 0, sw = 0;   // strong contrast and skin tones, centre-weighted (web: salient in views.ts)
    for (let y = 1; y < H - 1; y++) for (let x = 1; x < W - 1; x++) {
      const i = y * W + x, r = d[i * 4], gg = d[i * 4 + 1], b = d[i * 4 + 2], e = Math.abs(L[i + 1] - L[i - 1]) + Math.abs(L[i + W] - L[i - W]), skin = r > 95 && gg > 40 && b > 20 && r > gg && r > b && r - Math.min(gg, b) > 15 && Math.abs(r - gg) > 10 ? 1 : 0, dx = x / W - 0.5, dy = y / H - 0.45, w = (e * e + skin * 3600) * (1 - 1.2 * (dx * dx + dy * dy));
      if (w > 0) { sx += w * (x / W); sy += w * (y / H); sw += w; }
    }
    if (sw > 0) { out.x = Math.min(0.8, Math.max(0.2, sx / sw)); out.y = Math.min(0.7, Math.max(0.2, sy / sw)); }
  } catch { /* not readable */ }
  return out;
}
/** Puts the subject at tx across the box, zooming in at most 1.15 times the filling size, never showing an edge. Up and down the picture keeps its top:
 *  there is no face finder here, the strongest part of a picture is mostly a body, and following it cut off the heads (Cane 24/12). */
export function place(a: Art, w: number, h: number, tx = 0.68) {
  const iw = a.im.naturalWidth || 16, ih = a.im.naturalHeight || 9, fill = Math.max(w / iw, h / ih), s = Math.min(fill * 1.15, Math.max(fill, (tx * w) / (Math.max(a.x, 0.05) * iw), ((1 - tx) * w) / (Math.max(1 - a.x, 0.05) * iw))), sw = iw * s, sh = ih * s;
  Object.assign(a.im.style, { width: Math.ceil(sw) + 'px', height: Math.ceil(sh) + 'px', left: Math.round(Math.min(0, Math.max(w - sw, tx * w - a.x * sw))) + 'px', top: '0px' });
}
/** A tiny copy, drawn large: a blur that costs a TV nothing. */
export function blurred(im: HTMLImageElement): HTMLCanvasElement { const c = document.createElement('canvas'); c.width = 16; c.height = 9; c.getContext('2d')!.drawImage(im, 0, 0, 16, 9); return c; }
