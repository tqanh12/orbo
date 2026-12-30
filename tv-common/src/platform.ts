// What differs between the TV systems: remote keys to register, leaving the app, visibility.
import { PLATFORM } from '@web/config';
import { pref } from '@web/store';
declare const tizen: any, webOS: any, __TEST__: string;
export const isTizen = typeof tizen !== 'undefined' && !!tizen?.application;
export const isWebOS = typeof webOS !== 'undefined' || !!(window as any).PalmSystem;
export const platform = PLATFORM;
export const platformName = isTizen || platform === 'tizen' ? 'Samsung TV' : 'LG TV';

/** Little memory (1.5 GB or less) or one or two processor cores: fewer effects, smaller pictures, no trailers until the user turns them on. */
export const weak = (() => {
  try { if (__TEST__ && localStorage.getItem('orbo.weak')) return true; } catch { /* no storage */ }
  let gb = (navigator as any).deviceMemory || 0; if (isTizen) try { gb = tizen.systeminfo.getTotalMemory() / 1073741824; } catch { /* not told */ }
  return (gb > 0 && gb <= 1.5) || (navigator.hardwareConcurrency || 4) <= 2;
})();
/** Trailers on Home: a choice for this TV, as on Android TV. */
export const trailersOn = () => { const v = localStorage.getItem('orbo.tvTrailers'); return v ? v === '1' : !weak && pref('tvTrailers', true); };
export const setTrailers = (on: boolean) => localStorage.setItem('orbo.tvTrailers', on ? '1' : '0');

export function initPlatform() {
  if (weak) document.body.classList.add('weak');
  if (!isTizen) return;
  for (const k of ['MediaPlayPause', 'MediaPlay', 'MediaPause', 'MediaStop', 'MediaFastForward', 'MediaRewind', 'MediaTrackNext', 'MediaTrackPrevious', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9'])
    try { tizen.tvinputdevice.registerKey(k); } catch { /* this remote has no such key */ }
}
export function exitApp() {
  if (isTizen) { try { tizen.application.getCurrentApplication().exit(); return; } catch { /* fall through */ } }
  window.close();   // LG: the way out after the app's own choice; platformBack would ask a second time
}
/** LG's rule for Back on the first page: the TV answers itself (its own question from webOS 6, Home before that and on 23 to 25). False = the app has to ask. */
export function systemBack() {
  const p = [typeof webOS === 'undefined' ? null : webOS, (window as any).PalmSystem, (window as any).webOSSystem].find((x) => typeof x?.platformBack === 'function');
  if (!p) return false; p.platformBack(); return true;
}
/** Keep the TV's screen saver away only while a film plays (or loads); paused, ended or closed: the TV's own screen saver (APP_SPEC 6.15). */
export function keepAwake(on: boolean) {
  try { (window as any).webapis?.appcommon?.setScreenSaver((window as any).webapis.appcommon.AppCommonScreenSaverState[on ? 'SCREEN_SAVER_OFF' : 'SCREEN_SAVER_ON']); } catch { /* not a Samsung TV */ }
}
