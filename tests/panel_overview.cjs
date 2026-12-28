// Проверка сводки дашборда, совместимости со старой панелью и смены ширины окна.
const assert = require('node:assert/strict');

module.exports = async function overview(page, state, width, base) {
  let profile = 'fresh';
  let reads = 0;
  let histories = 0;
  const counts = { online: 137, active_unique_ips: 217, total_octets: 536870912000 };
  state.panelUpdate.update_available = false;
  await page.route('**/api/**', route => {
    const url = new URL(route.request().url());
    const send = data => route.fulfill({ json: { ok: true, data } });
    if (url.pathname.endsWith('/v1/users')) {
      reads++;
      return route.fallback();
    }
    if (!url.pathname.endsWith('/history')) return route.fallback();
    histories++;
    if (profile === 'off') return route.fulfill({ status: 503,
      json: { ok: false, error: { code: 'history_disabled', message: 'История отключена' } } });
    const samples = Array.from({ length: 60 }, (_, i) => ({ ts: 1700000000 + i * 10, v: i }));
    const series = url.searchParams.get('metric').split(',').map(metric => ({ metric, state: 'ready', points: samples }));
    return send({ range: '30m', series, users: profile === 'fresh' && url.searchParams.get('include') === 'users' ? counts : undefined });
  });

  await page.emulateMedia({ reducedMotion: 'reduce' });
  await page.goto(base + '/');
  const metrics = page.locator('.dashboard-metrics');
  await metrics.getByText('137', { exact: true }).waitFor();
  await metrics.getByText('217', { exact: true }).waitFor();
  await metrics.getByText('500 ГБ', { exact: true }).waitFor();
  assert.equal(reads, 0, 'dashboard downloaded all profiles despite a fresh sample');
  assert.equal(histories, 1);
  assert.equal(await page.locator('a[href$="/notifications"][title]').count(), 1);
  assert.equal(await page.locator('main header').evaluate(e => getComputedStyle(e).animationName), 'none');
  const graph = page.locator('div[role="button"][aria-label^="Нагрузка за 30 минут"]');
  const group = page.getByRole('group', {name:'Линии графика'});
  const solo = group.getByRole('button', {name:'Профили',exact:true});
  await solo.click();
  assert.equal(await solo.getAttribute('aria-pressed'),'true');
  await graph.focus();
  await graph.press('ArrowLeft');
  await page.waitForFunction(()=>document.querySelector('[aria-label^="Нагрузка за 30 минут."]')?.getAttribute('aria-label')?.includes('пользователи 58'));
  assert.equal(await graph.locator('svg path').count(),1);
  await group.getByRole('button',{name:'Все',exact:true}).click();
  assert.equal(await graph.locator('svg path').count(),4);
  assert.equal(histories, 1, 'selecting a line requested new data');
  await metrics.getByRole('link',{name:'Перейти к пользователям'}).click();
  await page.getByText('short',{exact:true}).first().waitFor();
  const table = page.locator('table[aria-label="Пользователи"]');
  const cards = page.locator('.user-cards');
  assert.equal(await table.count(), Number(width >= 1024));
  assert.equal(await cards.count(), Number(width < 1024));
  if (width >= 1440) {
    assert(await table.evaluate(el => el.scrollWidth <= el.parentElement.clientWidth + 1), 'horizontal scroll on desktop');
  }
  await page.setViewportSize({width:width>=1024?390:1440,height:940});
  await (width>=1024 ? cards : table).waitFor();
  assert.equal(await (width>=1024 ? table : cards).count(),0);
  assert.equal(reads,1,'resize fetched the list again');
  await page.setViewportSize({width,height:930});
  for (profile of ['legacy','off']) {
    reads = 0;
    await page.goto(base + '/');
    await metrics.locator('.metric').filter({hasText:'Онлайн сейчас'}).getByText('3',{exact:true}).waitFor();
    assert.equal(reads,1,profile+' fallback');
    if(profile==='off')assert.equal(await graph.count(),0);
  }
  assert.deepEqual(state.writes,[]);
  console.log('overview',width,'OK');
};
