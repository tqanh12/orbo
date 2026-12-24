// Test builds only (ORBO_SELFTEST): walks through the app and reports each step to the mock server as GET /selftest/<step>/<ok|fail>/<detail>.
(() => {
  const o = document.currentScript.dataset.o, wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const say = (step, ok, d) => fetch(`${o}/selftest/${step}/${ok ? 'ok' : 'fail'}/${encodeURIComponent(String(d ?? '').slice(0, 300))}`).catch(() => {});
  const until = async (f, ms = 20000) => { for (const end = Date.now() + ms; Date.now() < end; await wait(150)) { const v = await f(); if (v) return v; } throw new Error('timeout: ' + f); };
  const $ = (s) => document.querySelector(s), byText = (s, re) => [...document.querySelectorAll(s)].find((x) => re.test(x.textContent) && x.offsetWidth);
  const step = async (name, f) => { try { await say(name, true, await f()); } catch (e) { await say(name, false, e.message || e); throw e; } };
  addEventListener('error', (e) => void say('page-error', false, e.message)); addEventListener('unhandledrejection', (e) => void say('page-error', false, e.reason));
  const again = localStorage.getItem('selftest');
  (async () => {
    if (again) { await step('reload-signed-in', async () => { await until(() => $('.pf[data-id=P1]') || (location.hash === '#/home' && /Continue watching/.test(document.body.innerText))); return location.hash;   // the profile in use is remembered, so Home may open at once
      }); await say('done', true); return; }
    await step('secure', () => { if (!crypto.subtle) throw new Error('no crypto.subtle'); return location.origin + ' ' + navigator.userAgent; });
    await step('login', async () => { await until(() => $('form.card')); $('[name=email]').value = 'tv@test.local'; $('[name=password]').value = 'test-only-1234'; $('#go').click(); await until(() => $('.pf[data-id=P1]')); });
    await step('home', async () => { await wait(1000); $('.pf[data-id=P1]').click(); await until(() => location.hash === '#/home'); await wait(3000); });
    await step('layout', () => { const s = $('#side').getBoundingClientRect(), v = $('#view').getBoundingClientRect(); if (s.width < 60 || v.left < s.right - 1 || $('#tabs')?.offsetWidth) throw new Error(`side ${s.right} view ${v.left}`); return `side ${s.width}, ${innerWidth}x${innerHeight}`; });
    await step('players', async () => JSON.stringify(await window.__TAURI__.core.invoke('players')));
    await step('orbo-player', async () => {
      const d = () => $('#orbo-player')?.contentDocument, q = (s) => d()?.querySelector(s), secs = () => { const m = /^(?:(\d+):)?(\d+):(\d+)/.exec(q('.pl .tm')?.textContent || ''); return m ? +(m[1] || 0) * 3600 + +m[2] * 60 + +m[3] : -1; };
      const key = (k) => { for (const t of ['keydown', 'keyup']) d()?.dispatchEvent(new (d().defaultView.KeyboardEvent)(t, { key: k, code: k, keyCode: { ArrowUp: 38, Escape: 27 }[k], bubbles: true, cancelable: true })); };   // without keyup the next one counts as a held key
      localStorage.setItem('orbo.volume', '0'); location.hash = '#/title/movie/tt9900012'; (await until(() => byText('#dcard button', /Play/))).click();
      await until(() => q('.pl') && q('.pl .load')?.style.display === 'none', 40000); await until(() => q('.pl .subs')?.innerText.trim(), 20000); await wait(2500); await say('film', true, q('.pl .subs')?.innerText); await wait(2500);   // the runner takes a picture of the screen
      key('ArrowUp'); await wait(500); const a = secs(); await wait(3000); key('ArrowUp'); const b = secs(); if (!(b > a)) throw new Error(`the film does not run: ${a} ${b}`); await say('film-controls', true, a + ' -> ' + b); await wait(1500);
      for (let i = 0; i < 4 && $('html').classList.contains('playing'); i++) { key('Escape'); await wait(700); } if ($('html').classList.contains('playing')) throw new Error('Esc does not close the film'); return 'closed';
    });
    // every main page, for the pictures; the runner takes one of the screen at each report
    const page = async (n, h, ready, then) => { location.hash = h; await until(ready ?? (() => $('#view').innerText.trim()), 15000); await wait(2200); if (then) { await then(); await wait(1200); } await say('page-' + n, true, h); await wait(1500); };
    await step('pages', async () => {
      await page('home', '#/home'); await page('home-rows', '#/home', null, () => scrollTo(0, 700)); scrollTo(0, 0);
      await page('search', '#/search', () => $('#view input'), () => { const i = $('#view input'); i.value = 'a'; i.dispatchEvent(new Event('input', { bubbles: true })); return wait(1500); });
      await page('list', '#/library'); await page('film', '#/title/movie/tt9900012', () => $('#dview.on #play')); await page('series', '#/title/series/tt9910003', () => $('#dview.on .gep') || $('#dview.on #play'), () => { const e = $('#dview .gep'); e?.scrollIntoView({ block: 'center' }); });
      await page('downloads', '#/downloads'); await page('sources', '#/sources'); await page('addons', '#/addons'); await page('history', '#/profile/history');
      for (const x of ['account', 'profile', 'catalogs', 'content', 'debrid', 'playback', 'subtitles', 'appearance', 'notifications', 'tracking', 'advanced', 'about']) await page('set-' + x, '#/settings/' + x);
      return 'all';
    });
    await step('choose-vlc', async () => { location.hash = '#/settings/playback'; const s = await until(() => [...document.querySelectorAll('#view .item')].find((x) => /^Player/.test(x.textContent.trim()))?.querySelector('select')); if (s.value !== 'orbo') throw new Error('player is ' + s.value); s.value = 'vlc'; s.dispatchEvent(new Event('change', { bubbles: true })); await wait(800); });
    await step('play', async () => {
      location.hash = '#/title/movie/tt9900012'; (await until(() => byText('#dcard button', /Play/))).click();   // the source is picked by itself, as on the phone
      (await until(() => byText('.sheet [data-gh]', /English/))).click(); (await until(() => $('.sheet .gl:not([hidden]) [data-o]'))).click();
    });
    await wait(9000); await step('closed', async () => { await until(() => $('#ext-yes')); $('#ext-yes').click(); });
    localStorage.setItem('selftest', '1'); localStorage.setItem('orbo.desk.pkce', JSON.stringify({ verifier: 'v', at: Date.now() })); await say('want-link', true);   // the runner now opens orbo://auth?code=…
    await wait(20000); await say('link', false, 'orbo://auth did not arrive');
  })().catch(() => say('done', false));
})();
