// Old TV browsers (webOS 5 = Chromium 68, Tizen 5.5 = 69) miss a few built-ins that the shared web code uses. Syntax is lowered by the build.
const A: any = Array.prototype, S: any = String.prototype;
const def = (o: any, k: string, v: unknown) => { if (!o[k]) Object.defineProperty(o, k, { value: v, configurable: true, writable: true }); };
def(A, 'flat', function (this: any[], d = 1): any[] { return this.reduce((a: any[], x: any) => { if (Array.isArray(x) && d > 0) a.push(...(x as any).flat(d - 1)); else a.push(x); return a; }, []); });
def(A, 'flatMap', function (this: any[], fn: any, t?: any): any[] { return (this.map(fn, t) as any).flat(); });
def(A, 'at', function (this: any[], i: number) { return this[i < 0 ? this.length + i : i]; });
def(Object, 'fromEntries', (it: Iterable<[string, any]>) => { const o: any = {}; for (const [k, v] of it as any) o[k] = v; return o; });
def(S, 'matchAll', function* (this: string, rx: RegExp) { const r = new RegExp(rx.source, rx.flags.includes('g') ? rx.flags : rx.flags + 'g'); let m: RegExpExecArray | null; while ((m = r.exec(this))) { if (m[0] === '') r.lastIndex++; yield m; } });
def(S, 'replaceAll', function (this: string, a: string | RegExp, b: any) { return typeof a === 'string' ? this.split(a).join(b) : this.replace(a, b); });
def(S, 'trimStart', S.trimLeft); def(S, 'trimEnd', S.trimRight);
def(Promise, 'allSettled', (l: Promise<any>[]) => Promise.all(l.map((p) => Promise.resolve(p).then((value) => ({ status: 'fulfilled', value }), (reason) => ({ status: 'rejected', reason })))));
if (typeof globalThis === 'undefined') (window as any).globalThis = window;
export {};
