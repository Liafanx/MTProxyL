// Проверка обеих схем навигации с клавиатуры и читаемости полей формы.
const assert = require('node:assert/strict');

module.exports = async function checkLayout(page, state, width, base) {
  const problems=[];
  const check=(ok,message)=>{ if(!ok)problems.push(message); };
  const withoutCut = root => root.evaluateAll(links => links.flatMap(a=>Array.from(a.querySelectorAll('span'))
    .filter(s=>s.clientWidth>0 && s.scrollWidth>s.clientWidth+1 && getComputedStyle(s).textOverflow==='ellipsis')
    .map(s=>s.textContent)));
  let fixture='manager';
  await page.route('**/api/**',route=>{
    const path=new URL(route.request().url()).pathname.split('/api/')[1];
    if(path==='mtproxyl/status')return route.fulfill({json:{ok:true,data:{
      enabled:true,mode:fixture,engine_kind:fixture==='manager'?'telemt':'mtdd',
    }}});
    if(path==='mtproxyl/settings')return route.fulfill({json:{ok:true,data:[
      {key:'PROXY_PORT',validator:'range:1:65535',description:'Порт прокси',value:'443'},
      {key:'PROXY_BIND_IP',validator:'custom:_validate_proxy_bind_ip',description:'Адрес интерфейса для подключения клиентов к прокси и панели управления на русском языке',value:''},
    ]}});
    return route.fallback();
  });
  for (const layout of ['modern','classic']) {
    await page.addInitScript(layout=>localStorage.setItem('mtproxyl-panel-nav',layout),layout);
    await page.goto(base+'/proxy-settings');
    await page.getByText('PROXY_PORT',{exact:true}).waitFor();
    check(await page.locator('main h1:visible').count()===1, 'main heading '+layout);
    const input=page.getByRole('spinbutton',{name:'Порт прокси',exact:true});
    check(await input.count()===1,'unlabelled port '+layout);
    if(await input.count()){
      await page.keyboard.press('Tab');
      await input.focus();
      check(await input.evaluate(el=>Number.parseInt(getComputedStyle(el).outlineWidth)>0 || getComputedStyle(el).boxShadow!=='none'),'no focus ring');
    }
    const mobile=width<(layout==='modern'?1180:1024);
    const opener=page.getByRole('button',{name:layout==='modern'?'Ещё разделы':'Открыть меню',exact:true}).filter({visible:true});
    if(mobile){
      if(layout==='classic'){
        check(!await page.locator('aside a:visible').count(),'hidden menu still reachable');
      }
      await opener.focus();
      await page.keyboard.press('Enter');
      await page.getByText('Telegram через VLESS',{exact:true}).filter({visible:true}).first().waitFor();
      check(await page.evaluate(()=>!!document.activeElement?.closest('[role=dialog],aside')),'no menu focus '+layout);
    }
    const cut=await withoutCut(page.locator('aside nav a:visible, [role=dialog] a:visible'));
    check(!cut.length,layout+' cut '+cut.join(', '));
    const search=page.getByRole('searchbox',{name:'Поиск разделов'}).filter({visible:true});
    check(await search.count()===1,'search '+layout);
    if(await search.count()){
      await search.fill('VLESS');
      await page.getByText('Telegram через VLESS',{exact:true}).filter({visible:true}).first().waitFor();
      await page.keyboard.press('Escape');
      check(await search.count() && await search.inputValue()==='', 'first Escape clears search');
    }
    if(mobile){
      await page.keyboard.press('Escape');
      check(await opener.evaluate(el=>document.activeElement===el),'menu return focus '+layout);
    }
    check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'page overflow '+layout);
  }
  fixture='reanimator';
  await page.goto(base+'/users');
  await page.getByText('short',{exact:true}).filter({visible:true}).first().waitFor();
  if(width<1024) await page.getByRole('button',{name:'Открыть меню',exact:true}).click();
  check(await page.getByRole('link',{name:'Экспертные параметры'}).count()===1,'classic mtdd expert missing');
  assert.deepEqual(problems,[],'layout '+width+': '+problems.join(', '));
  console.log('panel accessibility '+width+': ok');
};
