const assert = require('node:assert/strict');

module.exports = async function builder(page, width, base, output) {
  const calls = [];
  await page.route('**/api/mtproxyl/builder', async route => {
    assert.equal(route.request().method(), 'POST');
    const fields = route.request().postDataJSON();
    calls.push(fields);
    const preview = require('node:child_process').spawnSync('bash', [require('node:path').join(__dirname, 'builder.sh'), '--json'], {
      input: JSON.stringify(fields), encoding: 'utf8', timeout: 5000,
    });
    if (preview.status !== 0) return route.fulfill({ status: 400,
      json: { ok: false, error: { code: 'invalid_request', message: preview.stderr } } });
    await route.fulfill({ json: { ok: true, data: JSON.parse(preview.stdout) } });
  });
  await page.goto(base + '/builder');
  page.setDefaultTimeout(7500);
  const field = name => page.getByRole(/^(Домен|Порт)/.test(name) ? 'textbox' : 'combobox', { name, exact: true });
  const submit = page.getByRole('button', { name: 'Собрать команду' });
  await submit.waitFor();
  await field('Движок').selectOption('mtdd');
  await field('Тип прокси').selectOption('combined');
  await field('Домен FakeTLS (SNI)').fill('proxy.example.org');
  await field('Домен WEB').fill('web.example.org');
  await field('Selfmask на домене SNI').selectOption('selfsigned');
  await field('Прямой WEB/TLS на mtdd').selectOption('yes');
  await field('Свой TLS mtdd для Selfmask').selectOption('yes');
  assert.equal(calls.length, 0);
  await submit.click();
  const ready = page.getByText('Параметры проверены', { exact: true });
  await ready.waitFor();
  assert.equal(calls[0]['mtdd-own-tls'], 'yes');
  assert.equal(calls[0]['web-domain'], 'web.example.org');
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
  if (width < 800) await page.locator('main pre').evaluate(el => el.scrollIntoView({block: 'center'}));
  await page.screenshot({path: output + '/builder-' + width + '.png', fullPage:width >= 800});
  const [download] = await Promise.all([page.waitForEvent('download'), page.getByText('Скачать .sh').click()]);
  assert.equal(download.suggestedFilename(), 'mtproxyl-install.sh');
  const script = require('node:fs').readFileSync(await download.path(), 'utf8');
  assert.equal(script, '#!/bin/bash\n' + await page.locator('main pre').textContent() + '\n');
  assert.match(script, /--mtdd-own-tls yes/);
  await field('Порт MTProto').fill('0');
  assert.equal(await ready.count(), 0);
  assert.equal(await field('Прямой WEB/TLS на mtdd').count(), 0);
  await submit.click();
  await page.getByText(/Порт должен быть/).waitFor();
  await field('Порт MTProto').fill('8443');
  await field('Режим работы').selectOption('reanimator');
  await submit.click();
  await ready.waitFor();
  assert.equal(calls.length, 3);
  assert.equal(calls[2]['proxy-mode'], 'mtproto');
  for (const key of ['web-domain','web-decoy','mtdd-web-direct','mtdd-own-tls']) assert.ok(!(key in calls[2]));
  await page.getByRole('button',{name:'Сбросить'}).click();
  assert.equal(await field('Движок').inputValue(), 'binary');
  assert.equal(await ready.count(), 0);
  console.log('builder', width, 'OK');
};
