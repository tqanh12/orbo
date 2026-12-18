/**
 * Fluid motion helpers (Apple "Designing Fluid Interfaces" translated to the web, APP_SPEC 1.3.1).
 * - spring(): a real damped spring (damping ratio + response, like SwiftUI .spring(response:dampingFraction:)) baked into a
 *   CSS linear() easing, so WAAPI animations can start from the on-screen value and inherit the finger's velocity.
 * - project(): Apple's momentum projection (where a flick would come to rest).
 * - rubberband(): progressive resistance past an edge.
 */
export const reduceMotion = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
const linearOK = typeof CSS !== 'undefined' && CSS.supports?.('transition-timing-function', 'linear(0, 1)');

export interface Spring { easing: string; duration: number }
/** velocity is relative: px/s divided by the distance still to travel (so 1 = "covers the whole distance in 1 s"). */
export function spring(opts: { damping?: number; response?: number; velocity?: number } = {}): Spring {
  const z = opts.damping ?? 1, w = (2 * Math.PI) / (opts.response ?? 0.4), v0 = opts.velocity ?? 0;
  const at = (t: number) => {
    // displacement from the target (starts at -1), solved analytically
    if (z >= 1) return 1 + (-1 + (v0 - w) * t) * Math.exp(-w * t);
    const wd = w * Math.sqrt(1 - z * z);
    return 1 + Math.exp(-z * w * t) * (-Math.cos(wd * t) + ((v0 - z * w) / wd) * Math.sin(wd * t));
  };
  const dt = 1 / 120, pts: number[] = [];
  let t = 0;
  for (; t < 2; t += dt) { const x = at(t); pts.push(x); if (t > 0.05 && Math.abs(1 - x) < 0.001 && Math.abs(1 - at(t + 0.03)) < 0.001 && Math.abs(1 - at(t + 0.06)) < 0.001) break; }
  pts.push(1);
  const duration = Math.round(Math.max(t, 0.12) * 1000);
  if (!linearOK) return { easing: z < 1 ? 'cubic-bezier(.34,1.3,.64,1)' : 'cubic-bezier(.2,.9,.25,1)', duration };
  const step = Math.max(1, Math.floor(pts.length / 60));
  const keep = pts.filter((_, k) => k % step === 0 || k === pts.length - 1);
  return { easing: `linear(${keep.map((x) => +x.toFixed(4)).join(', ')})`, duration };
}

/** Resting offset of a flick (px), Apple's exponential-decay projection. v in px/s. */
export const project = (v: number, rate = 0.998) => ((v / 1000) * rate) / (1 - rate);
export function rubberband(over: number, dim: number, c = 0.55) { return (over * dim * c) / (dim + c * Math.abs(over)); }

/** Velocity (px/s) of a pointer from its last ~100 ms of samples. */
export class Tracker {
  private s: { t: number; x: number; y: number }[] = [];
  add(x: number, y: number) { const t = performance.now(); this.s.push({ t, x, y }); while (this.s.length > 2 && t - this.s[0].t > 100) this.s.shift(); }
  velocity() { const a = this.s[0], b = this.s[this.s.length - 1]; if (!a || !b || b.t - a.t < 8 || performance.now() - b.t > 60) return { x: 0, y: 0 }; /* finger held still before lifting = no flick */ const d = (b.t - a.t) / 1000; return { x: (b.x - a.x) / d, y: (b.y - a.y) / d }; }
}

/** The element's current on-screen translate (presentation value), so a new animation never jumps. */
export function liveTranslate(el: HTMLElement): { x: number; y: number } {
  const m = new DOMMatrixReadOnly(getComputedStyle(el).transform === 'none' ? undefined : getComputedStyle(el).transform);
  return { x: m.m41, y: m.m42 };
}
