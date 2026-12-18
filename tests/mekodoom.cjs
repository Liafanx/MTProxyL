// node tests/mekodoom.cjs https://example.org/
const assert = require('node:assert/strict');
let playwright;
try { playwright = require('playwright-core'); }
catch { playwright = require('/usr/lib/node_modules/playwright-core'); }

async function run(browser, url, touch) {
  const page = await browser.newPage({
    viewport: touch ? {width:390,height:844} : {width:1366,height:768},
    hasTouch:touch, isMobile:touch,
  });
  const errors = [];
  const parts = new Set();
  page.on('pageerror', err => errors.push(err.message));
  page.on('request', request => {
    const path = new URL(request.url());
    if (path.origin !== url.origin) errors.push('external request: '+path.origin);
    if (/\/part\d\d$/.test(path.pathname)) parts.add(path.pathname);
  });
  await page.goto(url.href);
  await page.locator('#play').waitFor();
  await page.click('#help');
  await page.click('#guide button');
  assert.equal(parts.size,0);
  assert.equal(await page.evaluate(() => !!window.Module),false);
  assert.equal(await page.locator('input[name=level]:checked').inputValue(), '1');
  if (touch) {
    await page.tap('input[name=level][value="2"]');
    await page.setViewportSize({width:844,height:390});
    await page.tap('#play');
  } else await page.click('#play');
  await page.waitForFunction(() => !document.getElementById('screen').hidden && window.Module?._JS_GetHealth?.() > 0, null, {timeout:60000});
  assert.equal(parts.size,16);
  const map = await page.evaluate(() => {
    const args = Module.arguments;
    const i = args.indexOf('-warp');
    const name = 'E'+args[i+1]+'M'+args[i+2];
    const wad = FS.readFile('/freedoom1.wad');
    const view = new DataView(wad.buffer,wad.byteOffset,wad.byteLength);
    const count = view.getUint32(4,true);
    for (let n=0,p=view.getUint32(8,true); n<count; n++,p+=16) {
      if (String.fromCharCode(...wad.slice(p+8,p+12)) === name) return name;
    }
  });
  assert.equal(map,touch ? 'E1M2' : 'E1M1');
  assert.equal(await page.evaluate(() => new DataView(FS.readFile('/meko.wad').buffer).getUint32(4,true)),42);
  if (touch) {
    assert.equal(await page.evaluate(() => document.pointerLockElement === null),true);
    await page.tap('[data-key=ControlLeft]');
    await page.tap('#pause');
    await page.tap('#break button:first-child');
  } else {
    await page.keyboard.press('p');
    await page.locator('#break[open]').waitFor();
    await page.keyboard.press('Escape');
  }
  await page.locator('#break').waitFor({state:'hidden'});
  assert.deepEqual(errors,[]);
  console.log('MEKODOOM', touch ? 'touch' : 'desktop', 'OK');
  await page.close();
}

(async () => {
  const url = new URL(process.argv[2]);
  const browser = await playwright.chromium.launch({
    executablePath:process.env.CHROMIUM || '/usr/bin/chromium',
    args:['--no-sandbox','--disable-dev-shm-usage'],
  });
  try {
    await run(browser,url,false);
    await run(browser,url,true);
  } finally { await browser.close(); }
})().catch(err => { console.error(err); process.exitCode = 1; });
