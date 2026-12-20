// Сценарии с задержкой API. Команды сервера заменены тестовыми ответами.
const assert = require('node:assert/strict');

module.exports = async function checkActions(page, state, width, base, navigate) {
  const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
  const ok = (route,data) => route.fulfill({ json: { ok: true, data } });
  const calls = [], writes = [], logs = [], problems = [];
  const check = (v, msg) => { if (!v) problems.push(msg); };
  let enabled = false;
  await page.route('**/api/**', async route => {
    const req = route.request();
    const path = new URL(req.url()).pathname.split('/api/')[1];
    calls.push(path);
    if (path === 'mtproxyl/status') return ok(route, {enabled,mode:enabled?'manager':'',engine_kind:'telemt'});
    if (path === 'users/defaults') return ok(route, {});
    if (path === 'logs/status') return ok(route, {available:true,source:'systemd',target:'fixture'});
    if (path.includes('/users') && req.method() !== 'GET') {
      writes.push({ path, data: req.postDataJSON() });
      await wait(120);
      return ok(route,{});
    }
    return route.fallback();
  });
  await page.routeWebSocket(/\/api\/ws\/logs$/, ws => {
    const log = {ws, started:0, closed:false};
    logs.push(log);
    ws.onClose(()=>{log.closed=true;});
    ws.onMessage(m => {
      if (JSON.parse(String(m)).action === 'start') {
        log.started++;
        ws.send(JSON.stringify({type:'status',streaming:true}));
        ws.send(JSON.stringify({type:'history',lines:['Начало журнала']}));
      }
    });
  });
  const visit = async path => {
    calls.length=0;
    await page.goto(base+path);
    await page.waitForLoadState('networkidle');
  };
  await visit('/users');
  check(!calls.some(path=>['mtproxyl/web','mtproxyl/users'].includes(path)), 'standalone reads users from CLI');
  check(!calls.includes('users/defaults'), 'unused defaults');
  if (width>=1024) {
    await page.locator('button[title="Изменить"]:visible').first().click();
    await page.locator('#max_ips').fill('');
    await page.locator('form').evaluate(form=>{form.requestSubmit();form.requestSubmit();});
    await wait(500);
    check(writes.length===1, 'user PATCH count '+writes.length);
    check(JSON.stringify(writes[0]?.data)===JSON.stringify({max_unique_ips:null}), 'PATCH did not clear just one limit');
    writes.length=0;
  }
  enabled=true;
  await visit('/users');
  await page.getByRole('button',{name:/^Создать/}).first().click();
  await page.locator('#username').fill('qa-user');
  await page.locator('form').evaluate(form=>{form.requestSubmit();form.requestSubmit();});
  await wait(700);
  check(writes.length===1 && writes[0].path==='mtproxyl/users', 'duplicate create or needless reset '+writes.map(w=>w.path));
  check(calls.filter(p=>p==='mtproxyl/users').length>=3,'stored statistics not refreshed');
  await visit('/logs');
  await page.getByRole('button',{name:'Старт',exact:true}).evaluate(el=>{el.click();el.click();});
  await page.getByText('Начало журнала',{exact:true}).first().waitFor();
  await wait(300);
  check(logs.length===1 && logs[0].started===1,'duplicate log subscription');
  await page.getByRole('button',{name:'Пауза',exact:true}).click();
  logs.at(-1).ws.send(JSON.stringify({type:'history',lines:Array(10500).fill('Строка')}));
  await page.getByText(/Продолжить \([1-9]/).waitFor();
  check(await page.getByText('Продолжить (10000)',{exact:true}).count()===1,'unbounded buffer');
  await page.getByRole('button',{name:'Остановить',exact:true}).click();
  await navigate(page,'Пользователи');
  await wait(350);
  check(logs.every(log=>log.closed),'socket leaked on navigation');
  assert.deepEqual(problems,[],'actions '+width+': '+problems.join(', '));
  console.log('panel actions '+width+': ok');
};
