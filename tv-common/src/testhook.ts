// Test builds only (ORBO_TEST=http://host:port): every outside address goes to test/server.mjs. Release builds do not contain this file.
declare const __TEST__: string;
export function installTestHook() {
  const own = /^https:\/\/(127\.0\.0\.1|10\.0\.2\.2):/, to = (u: string): string => (own.test(u) ? 'http:' + u.slice(6) : /^https:\/\//.test(u) ? `${__TEST__}/x/${u.slice(8)}` : u), f = window.fetch.bind(window);
  window.fetch = (i: any, o?: any) => f(typeof i === 'string' ? to(i) : i, o);
  const d = Object.getOwnPropertyDescriptor(HTMLImageElement.prototype, 'src')!; Object.defineProperty(HTMLImageElement.prototype, 'src', { ...d, set(v: string) { d.set!.call(this, to(String(v))); } });
}
