const assert = require('node:assert/strict');

module.exports = async function certs(page, width, base, output) {
  let operation = { phase: 'idle' };
  const calls = [];
  let status = {
    certs: [
      {
        id: 'selfmask',
        role: 'selfmask',
        title: 'Selfmask',
        domain: 'example.org',
        domains: ['example.org', 'www.example.org'],
        mode: 'letsencrypt',
        cert_path: '/etc/letsencrypt/live/example.org/fullchain.pem',
        exists: true,
        key_matches: true,
        san_ok: true,
        issuer: "Let's Encrypt (R11)",
        not_before: '2026-11-01T00:00:00Z',
        not_after: '2027-01-30T00:00:00Z',
        days_left: 39,
        fingerprint: 'AA:BB:CC:DD:EE:FF:00:11:22:33',
        live_port: 443,
        live_check: 'match',
        source_synced: null,
        status: 'ok',
        problems: [],
      },
      {
        id: 'mtdd_own_tls',
        role: 'mtdd_own_tls',
        title: 'mtdd · Свой TLS',
        domain: 'example.org',
        domains: ['example.org'],
        mode: 'mtdd_copy',
        cert_path: '/opt/mtproxyl/mtdd/own-tls/current/fullchain.pem',
        exists: true,
        key_matches: true,
        san_ok: true,
        issuer: "Let's Encrypt (R11)",
        not_before: '2026-10-01T00:00:00Z',
        not_after: '2026-12-30T00:00:00Z',
        days_left: 8,
        fingerprint: '11:22:33:44:55:66:77:88:99:AA',
        live_port: 443,
        live_check: 'mismatch',
        source_synced: false,
        status: 'urgent',
        problems: [
          'Истекает менее чем через 14 дней (осталось 8 дн.)',
          'Копия отстаёт от исходного сертификата — нажмите «Применить сертификаты»',
        ],
      },
    ],
    renewal: {
      certbot_installed: true,
      renewal_configs: 1,
      scheduler: 'systemd',
      scheduler_active: true,
      next_run: '2026-12-23 03:15',
      deploy_hook_path: '/etc/letsencrypt/renewal-hooks/deploy/mtproxyl-selfmask.sh',
      deploy_hook_exists: true,
      deploy_hook_current: false,
      port80_status: 'managed',
      port80_holder: 'nginx',
      letsencrypt_needed: true,
    },
    summary: {
      total: 2,
      ok: 1,
      warn: 0,
      urgent: 1,
      error: 0,
      min_days_left: 8,
      needs_attention: true,
    },
  };

  const reply = (route, data, code = 200) => route.fulfill({ status: code, json: { ok: true, data } });

  await page.route('**/api/mtproxyl/status', (route) =>
    reply(route, { enabled: true, mode: 'manager', engine_kind: 'mtdd', operation }),
  );
  await page.route('**/api/mtproxyl/operation', (route) => reply(route, operation));
  await page.route('**/api/mtproxyl/certs**', (route) => {
    const url = new URL(route.request().url());
    if (route.request().method() === 'GET' && url.pathname.endsWith('/certs')) {
      return reply(route, { supported: true, status });
    }
    if (url.pathname.endsWith('/certs/apply')) {
      calls.push('apply');
      status.certs[1].status = 'ok';
      status.certs[1].days_left = 39;
      status.certs[1].live_check = 'match';
      status.certs[1].source_synced = true;
      status.certs[1].problems = [];
      status.summary = { total: 2, ok: 2, warn: 0, urgent: 0, error: 0, min_days_left: 39, needs_attention: false };
      operation = { phase: 'done', name: 'certs:apply', output: 'Сертификаты применены во все активные службы' };
      return reply(route, { phase: 'running', name: 'certs:apply' }, 202);
    }
    if (url.pathname.endsWith('/certs/renew')) {
      const body = route.request().postDataJSON() || {};
      calls.push(body.force ? 'renew:force' : 'renew');
      operation = { phase: 'done', name: body.force ? 'certs:renew-force' : 'certs:renew', output: 'Продление завершено' };
      return reply(route, { phase: 'running', name: operation.name }, 202);
    }
    if (url.pathname.endsWith('/certs/repair-renew')) {
      calls.push('repair-renew');
      status.renewal.deploy_hook_current = true;
      operation = { phase: 'done', name: 'certs:repair-renew', output: 'Автопродление и deploy-hook обновлены' };
      return reply(route, { phase: 'running', name: 'certs:repair-renew' }, 202);
    }
    if (url.pathname.endsWith('/certs/check')) {
      calls.push('check');
      operation = { phase: 'done', name: 'certs:check', output: 'Пробное продление прошло успешно' };
      return reply(route, { phase: 'running', name: 'certs:check' }, 202);
    }
    return route.continue();
  });

  await page.goto(`${base}/certs`);
  await page.getByRole('heading', { name: 'Сертификаты' }).waitFor();
  await page.getByText('mtdd · Свой TLS', { exact: true }).waitFor();
  await page.getByText('устарел — нажмите «Починить хук и таймер»').waitFor();

  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, `overflow at ${width}`);
  await page.screenshot({ path: `${output}/certs-${width}.png`, fullPage: true });

  await page.getByRole('button', { name: 'Применить сертификаты' }).click();
  await page.getByText('Сертификаты применены во все активные службы').waitFor();
  assert.ok(calls.includes('apply'));

  await page.getByRole('button', { name: 'Перевыпустить (--force)' }).click();
  await page.getByRole('button', { name: 'Да, перевыпустить' }).click();
  await page.getByText('Продление завершено').waitFor();
  assert.ok(calls.includes('renew:force'));

  await page.getByRole('button', { name: 'Починить хук и таймер' }).click();
  await page.getByText('Автопродление и deploy-hook обновлены').waitFor();
  await page.getByText('актуален', { exact: true }).waitFor();
  assert.ok(calls.includes('repair-renew'));

  console.log(`certs ${width} OK`);
};
