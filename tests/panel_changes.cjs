const assert = require('node:assert/strict');

module.exports = async function changes(page,width,base,output) {
  const events = [
    {source:'panel',action:'settings',status:'ok',at:'2026-12-21T11:24:00Z',seconds:2,total:2,
      fields:[{key:'PROXY_PORT',before:'443',after:'8443'},{key:'PROXY_DOMAIN',before:'',after:''}]},
    {source:'panel',action:'secret',status:'ok',at:'2026-12-21T11:23:00Z',seconds:1,total:1,
      fields:[{key:'Пользователь №1 · Лимит IP-адресов',before:'без лимита',after:'3'}]},
    {source:'panel',action:'secret',status:'ok',at:'2026-12-21T11:22:00Z',seconds:1,total:1,
      fields:[{key:'Пользователь №1 · Лимит TCP-соединений',before:'без лимита',after:'25'}]},
    {source:'timer',action:'panel',status:'rollback',at:'2026-12-21T11:20:00Z',seconds:1,total:1,
      fields:[{key:'Панель.base_path',before:'',after:''}]},
  ];
  let requests=0, confirm=0;
  let pending={id:'123456789012345678901234',kind:'port',deadline:Math.floor(Date.now()/1000)+120};
  await page.route('**/api/mtproxyl/changes',route=>{
    requests++;
    if (route.request().method()==='POST') {
      assert.deepEqual(route.request().postDataJSON(),{action:'confirm',id:pending.id});
      confirm++;
      pending=null;
      return route.fulfill({json:{ok:true,data:true}});
    }
    return route.fulfill({json:{ok:true,data:{pending,events}}});
  });
  await page.goto(`${base}/changes`);
  const button = page.getByRole('button',{name:'Подтвердить доступ',exact:true});
  await button.waitFor();
  await page.locator('main summary').first().click();
  await page.getByText('PROXY_PORT',{exact:true}).waitFor();
  const users = page.locator('main details').filter({hasText:'Пользователи'});
  assert.equal(await users.count(),2);
  for (const [index,pattern] of [/Лимит IP-адресов.*без лимита → 3/,/Лимит TCP-соединений.*без лимита → 25/].entries()) {
    await users.nth(index).locator('summary').click();
    assert.match(await users.nth(index).locator('li').innerText(),pattern);
  }
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
  await page.screenshot({path:`${output}/changes-${width}.png`,fullPage:true});
  await page.getByLabel('Ошибки и откаты').check();
  assert.equal(await page.locator('main summary').count(),1);
  assert.equal(requests,1);
  await button.click();
  await page.getByText('Новый адрес подтверждён.').waitFor();
  await button.waitFor({state:'detached'});
  assert.equal(confirm,1);
  console.log(`changes ${width} OK`);
};
