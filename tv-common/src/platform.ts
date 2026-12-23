// What differs between the TV systems: remote keys to register, leaving the app, visibility.
import { PLATFORM } from '@web/config';
declare const tizen: any, webOS: any;
export const isTizen = typeof tizen !== 'undefined' && !!tizen?.application;
export const isWebOS = typeof webOS !== 'undefined' || !!(window as any).PalmSystem;
export const platform = PLATFORM;
export const platformName = isTizen || platform === 'tizen' ? 'Samsung TV' : 'LG TV';

export function initPlatform() {
  if (!isTizen) return;
  for (const k of ['MediaPlayPause', 'MediaPlay', 'MediaPause', 'MediaStop', 'MediaFastForward', 'MediaRewind', 'MediaTrackNext', 'MediaTrackPrevious', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9'])
    try { tizen.tvinputdevice.registerKey(k); } catch { /* this remote has no such key */ }
}
export function exitApp() {
  if (isTizen) { try { tizen.application.getCurrentApplication().exit(); return; } catch { /* fall through */ } }
  if (typeof webOS !== 'undefined' && webOS?.platformBack) { webOS.platformBack(); return; }   // LG: hands over to the TV's own Home
  const ps = (window as any).PalmSystem; if (ps?.platformBack) { ps.platformBack(); return; }
  window.close();
}
/** Keep the TV's screen saver away while a film plays. */
export function keepAwake(on: boolean) {
  try { (window as any).webapis?.appcommon?.setScreenSaver((window as any).webapis.appcommon.AppCommonScreenSaverState[on ? 'SCREEN_SAVER_OFF' : 'SCREEN_SAVER_ON']); } catch { /* not a Samsung TV */ }
}
