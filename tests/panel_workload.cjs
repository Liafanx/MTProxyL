// Проверяем именно запросы страницы. Отдельно проверяются запуск CLI и права sudo.
const assert = require('node:assert/strict');

module.exports = async function work(page, state, width, base) {
  const calls = [];
  let legacy = false;
  let tools = false;
  const issues = [];
  const check = (v, msg) => {if (!v) issues.push(msg);};
  const get = path => calls.filter(c => c===path).length;
  await page.route('**/api/**', route => {
    const url = new URL(route.request().url());
    const path = url.pathname.split('/api/')[1];
    calls.push(path);
    const ok = data => route.fulfill({ json:{ ok:true, data } });
    const details = {mode:tools?'reanimator':'manager',engine:'binary',port:7443,running:false,own_container:'exited'};
    if (path === 'mtproxyl/status') return ok({
      enabled:true,mode:details.mode,engine_kind:'telemt',tools_only:tools,
      mode_status:!legacy && url.searchParams.get('include')==='mode' ? details : undefined,
    });
    if (path === 'mtproxyl/mode') return ok(details);
    if (path === 'mtproxyl/selfmask') return ok({enabled:false,domain:'mask.example.org',site_dir:'/test',front:'nginx'});
    if (path === 'mtproxyl/settings') return ok([
      {key:'HTTPS_HSTS',value:'off',description:'HSTS',validator:'enum:on,off'},
    ]);
    return route.fallback();
  });
  const visit = async path => {
    calls.length=0;
    await page.goto(base+path);
    // Загрузка модуля и первый кадр с ответом API могут закончиться после networkidle.
    const main = page.locator('main');
    if (path === '/mode') await main.getByText('7443', {exact:true}).waitFor();
    if (path === '/' && !tools) await main.getByText(/Состояния расходятся/).first().waitFor();
    await page.waitForLoadState('networkidle');
  };
  await visit('/mode');
  const inlineIcon = await page.locator('link[rel="icon"]').evaluate(el => el.href.startsWith('data:image/svg+xml'));
  assert.ok(inlineIcon, 'default favicon fetched on every transition');
  check(get('mtproxyl/status')===1 && !get('mtproxyl/mode'),'mode requested twice');
  check((await page.locator('main').innerText()).includes('7443'),'mode details not shown');
  legacy=true;
  await visit('/mode');
  check(get('mtproxyl/mode')===1 && (await page.locator('main').innerText()).includes('7443'), 'older panel compatibility');
  legacy=false;
  await visit('/');
  check(!get('mtproxyl/mode'),'dashboard extra mode');
  check((await page.locator('main').innerText()).includes('Состояния расходятся'),'API/service disagreement not indicated');
  check((await page.getByRole('link',{name:/Проверить подключение к движку/}).count())===1,'conflicting healthy status in Problems');
  for(const path of ['/selfmask','/web']) {
    await visit(path);
    check(!get('mtproxyl/settings'),path+' invisible headers requested');
    if(path==='/selfmask') check(!get('mtproxyl/web'),'unneeded WEB for disabled Selfmask');
    const headers=page.getByRole('button',{name:/HTTPS-заголовки/});
    if (await headers.count()) {
      await headers.click();
      await page.getByText('HSTS',{exact:true}).filter({visible:true}).first().waitFor();
      check(get('mtproxyl/settings')===1, 'headers on demand');
    }
  }
  tools=true;
  for (const path of ['/users','/traffic','/config','/logs','/web','/runtime','/upstreams','/security']) {
    await visit(path);
    check((await page.locator('main').innerText()).includes('Только инструменты'), 'tools route '+path);
    check(!calls.some(c=>/^telemt\/|^mtproxyl\/(?!status)|^logs\//.test(c)), 'tools request '+path);
  }
  const sockets=state.sockets.length;
  await visit('/');
  check(!get('mtproxyl/notifications'), 'tools notifications poll');
  check(state.sockets.length===sockets && !calls.some(c=>/^telemt\/|^history/.test(c)), 'tools API or socket');
  check(await page.locator('main a[href$="/mode"]').count()>0, 'tools mode unavailable');
  await visit('/nft');
  check(get('mtproxyl/nft')===1,'tools page blocked');
  assert.deepEqual(issues, [], issues.join(', '));
  console.log('panel workload '+width+': ok');
};
