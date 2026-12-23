// Names, posters and runtimes for titles that came from Trakt / Simkl (they send none in the profile's language).
import { metas as ask } from '@web/cinesense';
import { lang } from '@web/i18n';
import type { Profile } from '@web/store';
export async function metas(p: Profile, items: [string, string][]): Promise<Map<string, any>> {
  if (!p.cinesenseToken || !p.appKey) return new Map(); const l = await ask(p.cinesenseToken, p.appKey, items.map(([id, type]) => ({ id, type })), lang()).catch(() => null); return new Map((l ?? []).map((m: any) => [m.id, m]));
}
