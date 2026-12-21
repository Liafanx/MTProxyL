// Список составлен независимо от функций навигации и охватывает прямые ссылки.
const assert = require('node:assert/strict');

const common = ['/', '/users', '/users/short', '/logs', '/panel-settings', '/update'];
const telemt = ['/runtime', '/security', '/upstreams', '/config'];
const mtdd = ['/mtdd-ips', '/mtdd-suspects', '/mtdd-events'];
const bridge = ['/mode', '/builder', '/changes', '/doctor', '/availability', '/selfmask', '/web', '/traffic', '/shaping', '/nft',
  '/geoblock', '/ipblock', '/maintenance', '/control-api', '/tgbot', '/addons'];
const manager = ['/proxy-settings', '/vless', '/backups', '/routes'];
const tunnel = ['/warp', '/donor', '/awg'];
const paths = [...common, ...telemt, ...mtdd, ...bridge, ...manager, ...tunnel, '/expert', '/superexpert'];
const barrier = /Интеграция с MTProxyL отключена|Раздел доступен только в режиме Manager|У mtdd этого раздела нет|Раздел только для движка mtdd/;

module.exports = async function matrix(page, state, width, base) {
  const issues = [];
  let engine, mode, enabled;
  const calls = [];
  const pageErrors = [];
  page.on('console', message => {
    if (message.type() === 'error' && /TypeError|ReferenceError|Minified React/.test(message.text())) {
      pageErrors.push(message.text().split('\n')[0]);
    }
  });
  await page.route('**/api/**', route => {
    const path = new URL(route.request().url()).pathname.split('/api/')[1];
    calls.push(path);
    if (path === 'mtproxyl/status') return route.fulfill({ json: { ok: true, data: {
      enabled, mode, engine_kind: engine, operation: {phase: 'idle'},
    } } });
    return route.fallback();
  });
  const panels = [
    ['telemt', 'manager'], ['mtdd', 'manager'], ['telemt', 'reanimator'], ['mtdd', 'reanimator'], ['telemt', ''],
  ];
  for ([engine, mode] of panels) {
    enabled = Boolean(mode);
    const allowed = new Set([
      ...common,
      ...(engine === 'telemt' ? telemt : mtdd),
      ...(enabled ? bridge : []),
      ...(mode === 'manager' ? [...manager, '/expert'] : []),
      ...(mode === 'manager' && engine === 'telemt' ? ['/superexpert'] : []),
      ...(enabled && engine === 'mtdd' ? ['/expert'] : []),
      ...(enabled && (mode === 'manager' || engine === 'telemt') ? tunnel : []),
    ]);
    await page.goto(base + '/users');
    await page.getByText('short', {exact:true}).filter({visible:true}).first().waitFor();
    for (const path of paths) {
      const tag = [width, engine, mode || 'standalone', path].join(':');
      calls.length = 0;
      pageErrors.length = 0;
      await page.evaluate(href => {
        history.pushState(null, '', href);
        dispatchEvent(new PopStateEvent('popstate'));
      }, base + path);
      await page.evaluate(async () => {
        for (let i=0; i<3; i++) await new Promise(requestAnimationFrame);
      });
      await page.waitForFunction(() => {
        const main = document.querySelector('main');
        return main && !/Открываем раздел…|Определяем режим и движок…/.test(main.innerText);
      }, null, {timeout: 5000});
      await page.evaluate(async () => {
        for (let i=0; i<3; i++) await new Promise(requestAnimationFrame);
      });
      const ui = await page.locator('main').evaluate(el => ({
        title: Array.from(el.querySelectorAll('h1'), h => h.innerText).filter(Boolean),
        text: el.innerText.slice(0, 250),
        overflow: Math.max(document.documentElement.scrollWidth - innerWidth, 0),
      }));
      const fail = message => issues.push(tag + ' ' + message);
      if (pageErrors.length) fail(pageErrors.join(', '));
      if (ui.text.includes('Не удалось открыть раздел')) fail('render error');
      if (barrier.test(ui.text) === allowed.has(path)) fail('wrong access: ' + ui.text.slice(0, 65));
      if (!allowed.has(path) && calls.length) fail('blocked page sent ' + calls.join(', '));
      if (ui.overflow > 1) fail('overflow: ' + ui.overflow);
      if (ui.title.length !== 1) fail('h1: ' + ui.title.length);
      if (process.env.PANEL_MATRIX_TRACE) console.log(tag, JSON.stringify(calls));
    }
    console.log('matrix', width, engine, mode || 'standalone', allowed.size, 'enabled of', paths.length);
  }
  assert.deepEqual(issues, [], issues.join('\n'));
};
