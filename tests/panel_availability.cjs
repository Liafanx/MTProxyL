const assert = require('node:assert/strict');

module.exports = async function availabilityGuards(page, width, base) {
  const calls = [];
  const problems = [];
  let phase = 'disabled';
  const check = (ok, msg) => { if (!ok) problems.push(msg); };
  await page.route('**/api/**', async route => {
    const path = new URL(route.request().url()).pathname.split('/api/')[1];
    calls.push(path);
    const ok = data => route.fulfill({ json:{ ok:true, data } });
    const error = () => route.fulfill({status:503, json:{ok:false,error:{message:'Данные недоступны'}}});
    if (path === 'mtproxyl/status') return ok({enabled:phase !== 'disabled', mode:phase === 'disabled' ? '' : 'manager'});
    if (path === 'availability/details') {
      if (phase === 'error') return error();
      if (phase === 'unavailable') return ok({enabled:false, message:'Обновите MTProxyL'});
    }
    if (path === 'availability/target') return error();
    if (path === 'availability/check') { await new Promise(resolve => setTimeout(resolve,150)); return error(); }
    return route.fallback();
  });
  const visit = async () => {
    calls.length = 0;
    await page.goto(base + '/availability');
    await page.locator('main h1').first().waitFor();
    await page.waitForTimeout(140);
  };
  const costly = () => calls.filter(path => ['availability/target','availability/history','mtproxyl/settings'].includes(path));
  const run = page.getByRole('button', {name:'Проверить сейчас',exact:true});
  await visit();
  check(!calls.some(path => path.startsWith('availability/')), 'standalone reads');
  phase = 'unavailable';
  await visit();
  await page.getByText('Обновите MTProxyL', {exact:true}).waitFor();
  check(!costly().length,'unsupported bridge reads '+costly());
  phase = 'error';
  await visit();
  check(!await run.count() || await run.isDisabled(), 'can start with unknown status');
  check(!await page.getByRole('button',{name:/Что проверять/}).count(), 'editable settings on error');
  phase = 'available';
  await visit();
  check(!calls.includes('mtproxyl/settings') && !calls.includes('availability/target'), 'closed forms fetch');
  const target = page.getByRole('button',{name:/Что проверять/});
  await target.click();
  await page.getByText(/Данные недоступны/).filter({visible:true}).first().waitFor();
  const save = page.getByRole('button',{name:'Сохранить',exact:true});
  check(!await save.count() || await save.isDisabled(), 'target save without current values');
  await run.evaluate(el => {el.click();el.click();});
  await page.waitForTimeout(250);
  check(calls.filter(path => path==='availability/check').length === 1,'duplicate check');
  assert.deepEqual(problems, [], problems.join(', '));
  console.log('availability guards '+width+': ok');
};
