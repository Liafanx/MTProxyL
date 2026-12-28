// Проверки асинхронных действий панели в tests/panel_visual.cjs --dist --lifecycle.
const assert = require('node:assert/strict');

module.exports = async function checkLifecycle(page, state, width, base, navigate) {
  const calls = [];
  const problems = [];
  const check = (v, msg) => { if (!v) problems.push(msg); };
  const wait = (ms) => new Promise(resolve => setTimeout(resolve, ms));
  const ok = (route, data) => route.fulfill({ json: { ok: true, data } });
  const denied = route => route.fulfill({ status: 401, json: {
    ok: false, error: { code: 'unauthorized', message: 'invalid or expired session' },
  } });
  let session = false, mode = 'manager', engine = 'telemt', enabled = true, expired = false;
  let delayStatus = 0, failSave = false, posts = 0, loginPosts = 0;
  let value = '';
  await page.route('**/api/**', async route => {
    const path = new URL(route.request().url()).pathname.split('/api/')[1];
    calls.push(path);
    if (path === 'auth/me') {
      await wait(140);
      return session ? ok(route, { username: 'admin' }) : denied(route);
    }
    if (path === 'auth/login') {
      loginPosts++;
      await wait(160);
      session = true;
      return ok(route, { username: 'admin' });
    }
    if (path === 'mtproxyl/status') {
      await wait(delayStatus);
      return ok(route, { enabled, mode: enabled ? mode : '', engine_kind: engine, operation: {phase:'idle'} });
    }
    if (path === 'mtproxyl/settings') {
      if (expired) { session = false; return denied(route); }
      if (route.request().method() === 'POST') {
        posts++;
        await wait(120);
        if (failSave) return route.fulfill({status: 502, json: {ok:false,error:{code:'mtproxyl_error',message:'Тестовый отказ CLI'}}});
        value = route.request().postDataJSON().value;
        return ok(route, {output:'OK'});
      }
      return ok(route, [{key:'PROXY_BIND_IP',validator:'custom:_validate_proxy_bind_ip',description:'Адрес интерфейса',value}]);
    }
    return route.fallback();
  });
  const visit = async path => {
    calls.length = 0;
    await page.goto(base + path);
    await page.waitForLoadState('networkidle');
  };
  await visit('/web');
  await page.locator('#password').waitFor();
  check(!calls.some(path => path.startsWith('mtproxyl/')) && !state.sockets.length, 'before login: privileged request or socket');
  await page.locator('input').first().fill('admin');
  await page.locator('#password').fill('synthetic');
  await page.locator('form').evaluate(form => { form.requestSubmit(); form.requestSubmit(); });
  await page.waitForURL(base+'/');
  await page.waitForFunction(()=>window.__testSockets.at(-1)?.readyState===WebSocket.OPEN);
  await wait(300);
  await page.waitForLoadState('networkidle');
  check(loginPosts===1,'duplicate login');
  check(calls.filter(p=>p==='availability/status').length===1,'dashboard availability reads '+calls.filter(p=>p==='availability/status').length);
  check(calls.filter(p=>p==='mtproxyl/status').length===1,'dashboard mode reads '+calls.filter(p=>p==='mtproxyl/status').length);
  await page.evaluate(() => {
    Object.defineProperty(document,'hidden',{value:true,configurable:true});
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await wait(120);
  check(await page.evaluate(()=>window.__testSockets.every(ws=>ws.readyState>=2)), 'hidden dashboard kept socket');
  await page.evaluate(() => {
    Object.defineProperty(document,'hidden',{value:false,configurable:true});
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await page.waitForFunction(()=>window.__testSockets.at(-1)?.readyState===WebSocket.OPEN);
  mode='reanimator';
  await visit('/backups');
  check(!calls.some(p=>p.startsWith('mtproxyl/backup')), 'backups loaded outside Manager');
  check(!await page.evaluate(()=>window.__testSockets.length),'unused socket on backups');
  enabled=false;
  await visit('/web');
  check(!calls.some(p=>p==='mtproxyl/web'||p==='mtproxyl/selfmask'),'standalone opened WEB by URL');
  enabled=true; engine='mtdd'; delayStatus=350;
  await visit('/runtime');
  check(!await page.getByText('Последняя ошибка',{exact:true}).count(),'mtdd opened telemt-only section');
  check(!await page.evaluate(()=>window.__testSockets.length),'WS opened before detecting engine');
  engine='telemt'; mode='manager'; delayStatus=0;
  await visit('/proxy-settings');
  const input = page.getByText('PROXY_BIND_IP',{exact:true}).locator('../..').getByRole('textbox');
  await input.fill('203.0.113.17');
  failSave=true;
  const save = page.getByRole('button',{name:/Сохранить/}).first();
  await save.evaluate(el=>{el.click();el.click();});
  const confirm = page.getByRole('dialog').getByRole('button', {name:'Применить',exact:true});
  await confirm.waitFor();
  check(posts===0, 'write before confirmation');
  await confirm.click();
  await page.getByText(/Тестовый отказ CLI/).waitFor();
  check(posts===1,'duplicate save');
  check(await input.inputValue()==='203.0.113.17','failed save lost draft');
  check(await page.getByText(/Тестовый отказ CLI/).count()===1,'refresh hid CLI error');
  failSave=false;
  await input.fill('203.0.113.18');
  await save.click();
  await confirm.click();
  await page.getByText(/Сохранено настроек/).waitFor();
  check(value==='203.0.113.18','save did not persist');
  expired=true;
  await visit('/proxy-settings');
  check(new URL(page.url()).pathname==='/login','401 on panel route did not return to login');
  assert.deepEqual(problems,[], 'lifecycle '+width+': '+problems.join(', '));
  console.log('panel lifecycle '+width+': ok');
};
