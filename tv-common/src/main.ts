import './polyfill';
import '@fontsource-variable/roboto';
import './style.css';
import { installTestHook } from './testhook';
import * as sb from '@web/supabase';
import { boot, state, flush } from '@web/store';
import { snapshot } from '@web/top10';
import { initKeys } from './focus';
import { initPlatform } from './platform';
import { intro, login, picker, loadAccount } from './gate';
import { Shell, shell } from './shell';
import { onSwitchProfile } from './settings';
import { playerVisibility } from './playerui';

declare const __TEST__: string;
if (__TEST__) installTestHook();
const stage = document.getElementById('stage')!;
const fit = () => { stage.style.transform = `scale(${innerWidth / 1920}, ${innerHeight / 1080})`; };
async function start() {
  addEventListener('resize', fit); fit(); initPlatform(); initKeys(stage); await boot();
  const played = intro(); if (sb.signedIn()) void snapshot().catch(() => {}); await played; await gate();
}
async function gate() {
  if (!sb.signedIn() || !(await loadAccount())) { await new Promise<void>((r) => login(r)); if (!(await loadAccount())) { location.reload(); return; } }
  choose();
}
function choose() { state.currentID = ''; sessionStorage.removeItem('orbo.cur'); picker(() => { new Shell(choose); }); }
onSwitchProfile(() => { shell?.leave(); choose(); });
document.addEventListener('visibilitychange', () => { playerVisibility(document.hidden); if (document.hidden) flush(); else void shell?.foreground(); });
void start();
