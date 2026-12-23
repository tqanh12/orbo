// Test windows open outside the screen, without focus and taskbar button, so somebody can go on working on the computer. --screen = on the real screen.
import { readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
const root = resolve(import.meta.dirname, '..');
export const onScreen = process.argv.includes('--screen');
/** Settings of the test build. Its own name keeps its window place apart from the installed app's. */
export const testConfig = () => { const w = JSON.parse(readFileSync(join(root, 'src-tauri/tauri.conf.json'), 'utf8')).app.windows[0]; return JSON.stringify({ identifier: onScreen ? 'app.orbo.desktop.test' : 'app.orbo.desktop.quiet', build: { frontendDist: '../dist-test' }, app: { windows: [onScreen ? w : { ...w, center: false, x: -6000, y: 100, focus: false, skipTaskbar: true }] } }); };
/** A window nobody sees is otherwise put to sleep by the browser engine. */
export const browserArgs = '--disable-features=CalculateNativeWinOcclusion --disable-backgrounding-occluded-windows --disable-renderer-backgrounding --mute-audio';
