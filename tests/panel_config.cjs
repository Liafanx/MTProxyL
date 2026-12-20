const assert = require('node:assert/strict');

module.exports = async function config(page, width, base) {
  let phase = 'conflict';
  let reads = 0;
  let writes = [];
  const issues = [];
  const check = (v, msg) => {if (!v) issues.push(msg);};
  await page.route('**/api/**', async route => {
    const path = new URL(route.request().url()).pathname.split('/api/')[1];
    const ok = data => route.fulfill({ json:{ ok:true, data } });
    if (path === 'mtproxyl/status') return ok({enabled:false});
    if (path === 'telemt/config/raw') {
      reads++;
      return ok({content:'[server]\nport = '+(reads===1?443:7443)+'\nlisten_addr_ipv4 = ""\n', hash:'r'+reads, path:'/etc/test.toml',mode:'file'});
    }
    if (path === 'telemt/config/save') {
      writes.push(route.request().postDataJSON());
      await new Promise(resolve => setTimeout(resolve, 180));
      if (phase === 'conflict') return route.fulfill({status:409, json:{ok:false,error:{code:'revision_conflict',message:'Версия изменилась'}}});
      return ok({new_hash:'r3'});
    }
    return route.fallback();
  });
  const button = page.getByRole('button',{name:'Сохранить',exact:true});
  const port = page.locator('main input[placeholder="443"]').first();
  const doubleClick = () => button.evaluate(el => {el.click();el.click();});
  await page.goto(base + '/config');
  await port.fill('8443');
  await doubleClick();
  await page.waitForTimeout(420);
  check(writes.length === 1,'duplicate config save');
  check(writes[0]?.content.includes('listen_addr_ipv4 = ""'),'unrelated empty option removed');
  check(await port.inputValue()==='8443','lost draft on conflict');
  check(reads===1,'silent reload on conflict');
  check(await page.locator('main [role=alert]').count()>0, 'conflict not displayed');
  const reload = page.getByRole('button',{name:'Загрузить с сервера',exact:true});
  if (await reload.count()) {
    await reload.click();
    await page.getByRole('dialog').getByRole('button',{name:'Загрузить',exact:true}).click();
    await page.waitForFunction(()=>document.querySelector('main input[placeholder="443"]')?.value==='7443');
  }
  phase='save';
  writes=[];
  await port.fill('9443');
  await button.click();
  if (!await port.isDisabled()) await port.fill('4443');
  await page.waitForTimeout(350);
  check(writes.length===1 && writes[0].content.includes('9443') && writes[0].hash==='r2', 'new revision not used');
  check(await port.inputValue()!=='4443' || !await button.isDisabled(), 'live edit marked as saved');
  assert.deepEqual(issues, [], issues.join(', '));
  console.log('config '+width+': ok');
};
