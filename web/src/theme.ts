/** App colour presets (APP_SPEC 1.4 "App colour"), same values as iOS Theme / Android Theme. White is the default.
 *  Stored per device (localStorage 'orbo.accent'); applied as CSS variables so every rule using var(--accent) etc. follows. */
export type Preset = 'white' | 'purple' | 'red' | 'green' | 'yellow' | 'blue';
type P = { bg: number; deep: number; surface: number; accent: number; light: number; text: number; glow: number; orbMid: number; rim: number; second: number; dark: boolean; ambient: number };
export const PRESETS: Record<Preset, P> = {
  white: { bg: 0x000000, deep: 0x0e0e10, surface: 0x1c1c20, accent: 0xf2f2f2, light: 0xd9d9d9, text: 0xf5f5f5, glow: 0xffffff, orbMid: 0x1a1a1a, rim: 0xffffff, second: 0x9a9a9a, dark: true, ambient: 0x2a2a2e },
  purple: { bg: 0x02030d, deep: 0x0b0f35, surface: 0x10165a, accent: 0x4658f0, light: 0x8fa6ff, text: 0xdfe6ff, glow: 0x6a7bff, orbMid: 0x10165a, rim: 0xcfe0ff, second: 0x8a4dff, dark: false, ambient: 0x0b0f35 },
  red: { bg: 0x000000, deep: 0x140607, surface: 0x2a1012, accent: 0xe5484d, light: 0xff9a9a, text: 0xffe8e8, glow: 0xff5a5f, orbMid: 0x3a0b0e, rim: 0xffd6d6, second: 0xff7a45, dark: false, ambient: 0x2e0c0f },
  green: { bg: 0x000000, deep: 0x06140b, surface: 0x10291a, accent: 0x2fbf71, light: 0x8fe3b5, text: 0xe4ffef, glow: 0x3ddc84, orbMid: 0x0b3a1f, rim: 0xd6ffe8, second: 0x22c3a6, dark: true, ambient: 0x0c2e19 },
  yellow: { bg: 0x000000, deep: 0x141106, surface: 0x2a2410, accent: 0xf2c94c, light: 0xffe08a, text: 0xfff8e1, glow: 0xffd54f, orbMid: 0x3a300b, rim: 0xfff4cc, second: 0xff9f1c, dark: true, ambient: 0x2e270c },
  blue: { bg: 0x000000, deep: 0x06101c, surface: 0x0f2236, accent: 0x2f80ed, light: 0x8cc3ff, text: 0xe3f1ff, glow: 0x4da3ff, orbMid: 0x0b2547, rim: 0xd6ecff, second: 0x00c2ff, dark: false, ambient: 0x0c2140 },
};
export const PRESET_KEYS = Object.keys(PRESETS) as Preset[];
export const presetName = (k: Preset) => 'color' + k[0].toUpperCase() + k.slice(1);
const hex = (n: number) => '#' + n.toString(16).padStart(6, '0');
const rgb = (n: number) => `${(n >> 16) & 255},${(n >> 8) & 255},${n & 255}`;

export function currentPreset(): Preset {
  const v = localStorage.getItem('orbo.accent') as Preset | null;
  return v && v in PRESETS ? v : 'white';
}
export function applyAccent(k: Preset = currentPreset()) {
  const p = PRESETS[k], st = document.documentElement.style;
  const set: [string, string][] = [['--bg', hex(p.bg)], ['--deep', hex(p.deep)], ['--surface', hex(p.surface)], ['--accent', hex(p.accent)], ['--light', hex(p.light)], ['--text', hex(p.text)],
    ['--orbmid', hex(p.orbMid)], ['--ambient', hex(p.ambient)], ['--on-accent', p.dark ? '#000' : '#fff'],
    ['--bg-rgb', rgb(p.bg)], ['--deep-rgb', rgb(p.deep)], ['--surface-rgb', rgb(p.surface)], ['--accent-rgb', rgb(p.accent)], ['--light-rgb', rgb(p.light)], ['--text-rgb', rgb(p.text)],
    ['--glow-rgb', rgb(p.glow)], ['--rim-rgb', rgb(p.rim)], ['--second-rgb', rgb(p.second)]];
  for (const [n, v] of set) st.setProperty(n, v);
  document.querySelector('meta[name="theme-color"]')?.setAttribute('content', hex(p.bg));
}
export function setAccent(k: Preset) { localStorage.setItem('orbo.accent', k); applyAccent(k); }
