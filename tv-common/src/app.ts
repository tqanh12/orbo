import { h, tr, clear } from './dom';
import { pushLayer, popLayer, focus, type Layer } from './focus';
import { button } from './widgets';
import { t } from '@web/i18n';
import { exitApp, systemBack } from './platform';
import { flush } from '@web/store';
let open = false;
/** Back at the very bottom (Home menu, profile picker, sign-in): ask first, "Cancel" selected. LG TVs ask themselves. */
export function confirmExit() {
  if (open) return; flush(); if (systemBack()) return; open = true; const close = () => { open = false; popLayer(layer); };
  const no = button(t('cancel'), null, close), yes = button(tr('Thoát', 'Exit'), null, () => { flush(); close(); exitApp(); });
  const el = h('div.layer.scrim', h('div.center', h('div.dialog', h('h2', tr('Thoát ứng dụng?', 'Exit the app?')), h('div.btns', no, yes)))), layer: Layer = { el, back: close };
  (el.querySelector('.btns') as HTMLElement).style.marginTop = '44px'; document.getElementById('stage')!.appendChild(el); pushLayer(layer); focus(no);
}
export { clear };
