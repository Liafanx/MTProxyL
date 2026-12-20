// Проверка повторного входа на страницу обновлений и долгих запросов.
const assert = require('node:assert/strict');

module.exports = async function checkUpdates(page, state, width, base, navigate) {
  const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
  const ok = (route,data) => route.fulfill({ json: { ok: true, data } });
  let active=0, peak=0, running=false, reads=0, writes=0, checks=0, telemt=0;
  const release = {
    version:'mtproxyl-panel-v1.2.3',name:'Очередная версия',published_at:'2026-01-02T00:00:00Z',
    html_url:'https://example.org/',asset_url:'https://example.org/panel',asset_size:100,
    prerelease:false,is_downgrade:false,changelog:'Тест',
  };
  await page.route('**/api/**', async route=>{
    const path = new URL(route.request().url()).pathname.split('/api/')[1];
    if(path==='mtproxyl/status')return ok(route,{enabled:true,mode:'manager',engine_kind:'telemt'});
    if(path==='update/releases') telemt++;
    if(path==='panel/update/check') checks++;
    if(path==='panel/update/releases') return ok(route,{current_version:'1.2.2',releases:[release]});
    if(path==='panel/update/apply'){
      writes++;
      await wait(140);
      running=true;
      return ok(route,{phase:'downloading'});
    }
    if(path==='panel/update/status'){
      reads++;
      if(!running)return ok(route,{phase:'idle'});
      peak=Math.max(peak,++active);
      await wait(1450);
      active--;
      return ok(route,{phase:running?'downloading':'done',message:'Тест статуса'});
    }
    return route.fallback();
  });
  await page.goto(base+'/update');
  const apply = page.getByText('Очередная версия',{exact:true}).locator('../..').getByRole('button',{name:'Обновить',exact:true});
  await apply.waitFor();
  await page.waitForLoadState('networkidle');
  const initialChecks=checks;
  const initialReads=reads;
  await apply.evaluate(el=>{el.click();el.click();});
  await wait(3400);
  await navigate(page,'Пользователи');
  await page.locator('input[placeholder="Поиск пользователей…"]').waitFor();
  const afterLeave = reads;
  await wait(1700);
  assert.deepEqual({writes,peak,initialChecks,telemt,started:afterLeave>initialReads,after:reads-afterLeave},
    {writes:1,peak:1,initialChecks:1,telemt:0,started:true,after:0});
  await navigate(page,'Обновление');
  await apply.waitFor();
  await page.getByText('Тест статуса',{exact:true}).waitFor({timeout:8000});
  assert.equal(await apply.isDisabled(),true);
  running=false;
  await page.waitForFunction(()=>Array.from(document.querySelectorAll('button')).some(el=>
    el.textContent.trim()==='Обновить'&&!el.disabled && el.parentElement.textContent.includes('Очередная версия')
  ),{timeout:8000});
  assert.equal(writes,1);
  console.log('panel update requests '+width+': ok');
};
