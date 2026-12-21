const assert = require('node:assert/strict');

module.exports = async function doctor(page, width, base, output) {
  let calls = 0;
  const data = {
    version: '1.8.33', checked_at: '2026-12-21T12:00:00Z',
    checks: [
      {group:'Система', status:'warn', title:'Диск MTProxyL', detail:'Свободно 5%', hint:'Проверьте размер журналов и старых копий.'},
      {group:'Прокси', status:'ok', title:'Движок', detail:'Работает'},
      {group:'Selfmask', status:'skip', title:'IPv6', detail:'Нет адреса или семейство недоступно'},
      {group:'WEB', status:'error', title:'Сертификат', detail:'Проверка пары не прошла', hint:'Проверьте наличие PEM, срок, имя домена и соответствие ключа.'},
    ],
  };
  await page.route('**/api/mtproxyl/doctor', async route => {
    calls++;
    if (calls === 2) return route.fulfill({status:502,json:{ok:false,error:'doctor_failed',message:'Проверьте версию MTProxyL'}});
    await route.fulfill({json:{ok:true,data}});
  });
  await page.goto(`${base}/doctor`);
  const button = name => page.getByRole('button',{name,exact:true});
  await button('Проверить сервер').waitFor();
  assert.equal(calls,0);
  await button('Проверить сервер').click();
  await button('Только проблемы').waitFor();
  assert.equal(calls,1);
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await page.screenshot({path:`${output}/doctor-${width}.png`,fullPage:true});
  await button('Только проблемы').click();
  assert.equal(await page.getByText('Работает',{exact:true}).count(),0);
  assert.equal(await page.getByText('Свободно 5%').count(),1);
  const [file] = await Promise.all([page.waitForEvent('download'),button('Скачать отчёт').click()]);
  assert.deepEqual(JSON.parse(require('node:fs').readFileSync(await file.path(),'utf8')),data);
  await button('Проверить снова').click();
  await page.getByRole('alert').waitFor();
  assert.equal(await button('Скачать отчёт').count(),0);
  assert.equal(calls,2);
  const name = 'mtproxyl-20261221-100000.tar.gz';
  let verified = 0;
  let restored = false;
  await page.route('**/api/mtproxyl/backups', route => route.fulfill({ json:{ ok:true, data:[{name,mtime:1791982800,size:2048}] } }));
  await page.route('**/api/mtproxyl/backups/restore', route => { restored = true; return route.abort(); });
  await page.route(`**/api/mtproxyl/backups/${name}/verify`, route => {
    verified++;
    return route.fulfill({json:{ok:true,data:{files:3,changes:['PROXY_PORT'],users:3,upstreams:1,external:true}}});
  });
  await page.goto(`${base}/backups`);
  await button('Проверить и восстановить').click();
  await page.getByText('Внешний сертификат и ключ потребуются отдельно.').waitFor();
  await page.locator('dialog summary, [role=dialog] summary').first().click();
  await page.getByText('PROXY_PORT',{exact:true}).waitFor();
  await button('Отмена').click();
  assert.equal(verified,1);
  assert.equal(restored,false);
  const protectedName = name+'.enc';
  const password = 'sample password';
  const digest = 'a'.repeat(64);
  await page.route('**/api/mtproxyl/backups', route => route.fulfill({ json:{ ok:true, data:[{name:protectedName,mtime:1791982800,size:2048}] } }));
  await page.route(`**/api/mtproxyl/backups/${protectedName}/verify`, route => {
    assert.equal(route.request().method(),'POST');
    if (route.request().postDataJSON().password!==password)
      return route.fulfill({status:502,json:{ok:false,error:{message:'Ошибка проверки'}}});
    return route.fulfill({json:{ok:true,data:{files:3,changes:['PROXY_PORT'],missing:[],users:3,upstreams:1,external:false,
      digest,parts:['users','upstreams'],members:['settings.conf','secrets.conf','upstreams.conf']}}});
  });
  await page.reload();
  await page.getByText(protectedName,{exact:true}).waitFor();
  await button('Проверить и восстановить').click();
  await page.getByLabel('Пароль архива').fill('incorrect');
  await button('Проверить архив').click();
  await page.getByRole('alert').waitFor();
  assert.equal(await button('Восстановить').count(),0);
  await page.getByLabel('Пароль архива').fill(password);
  await button('Проверить архив').click();
  const part = page.getByLabel('Что восстановить');
  await part.selectOption('users');
  assert.equal(await part.locator('option').count(),3);
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  await page.screenshot({path:`${output}/backup-${width}.png`,fullPage:true});
  const sent=page.waitForRequest(r=>r.url().endsWith('/backups/restore'));
  await button('Восстановить').click();
  assert.deepEqual((await sent).postDataJSON(),{name:protectedName,password,part:'users',digest});
  console.log(`Doctor ${width} OK`);
};
