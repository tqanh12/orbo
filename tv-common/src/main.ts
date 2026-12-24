import './polyfill';
import '@fontsource-variable/roboto';
import './style.css';
import { installTestHook } from './testhook';
import * as sb from '@web/supabase';
import { boot, pull, state, flush } from '@web/store';
import { snapshot } from '@web/top10';
import { initKeys } from './focus';
import { initPlatform } from './platform';
import { intro, login, picker, loadAccount } from './gate';
import { Shell, shell } from './shell';
import { uiMode, chooser } from './layout';
import { onSwitchProfile } from './settings';
import { playerVisibility } from './playerui';

declare const __TEST__: string;
if (__TEST__) installTestHook();
const crash = (e: any) => { const x = e?.reason ?? e?.error ?? e; if (!x?.stack || x instanceof DOMException) return; try { localStorage.setItem('orbo.crash', (new Date().toLocaleString() + '\n' + x.message + '\n' + x.stack).slice(0, 1500)); } catch { /* full */ } };
addEventListener('error', crash); addEventListener('unhandledrejection', crash);
const stage = document.getElementById('stage')!;
/** The TV keyboard may make the page lower: the picture keeps its shape then. */
const fit = () => { if (document.activeElement instanceof HTMLInputElement) return; stage.style.transform = `scale(${innerWidth / 1920}, ${innerHeight / 1080})`; };
async function start() {
  addEventListener('resize', fit); addEventListener('focusout', () => setTimeout(fit, 400)); fit(); initPlatform(); initKeys(stage); await boot();
  const played = intro(); let early: Promise<unknown> | null = null; if (sb.signedIn()) { early = pull(); early.catch(() => {}); void snapshot().catch(() => {}); } await played; if (!uiMode()) await chooser(); await gate(early);
}
async function gate(early: Promise<unknown> | null) {
  if (!sb.signedIn() || !(await loadAccount(early))) { await new Promise<void>((r) => login(r)); if (!(await loadAccount())) { location.reload(); return; } }
  choose();
}
function choose() { state.currentID = ''; sessionStorage.removeItem('orbo.cur'); picker(() => { new Shell(choose); }); }
onSwitchProfile(() => { shell?.leave(); choose(); });
document.addEventListener('visibilitychange', () => { playerVisibility(document.hidden); if (document.hidden) flush(); else void shell?.foreground(); });
void start();
