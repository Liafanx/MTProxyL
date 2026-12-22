const assert = require('node:assert/strict');

module.exports = async function notifications(page, width, base, output) {
  let state = {
    items: [
      {
        id: 'proxy:stopped',
        category: 'proxy',
        severity: 'error',
        title: 'Движок прокси остановлен',
        message: 'Служба прокси не запущена. Проверьте режим работы и журнал движка.',
        link: '/mode',
        fingerprint: 'stopped',
        read: false,
        dismissed: false,
      },
      {
        id: 'cert:selfmask',
        category: 'certs',
        severity: 'warn',
        title: 'Сертификат: Selfmask',
        message: 'Скоро истекает (осталось 22 дн.)',
        link: '/certs',
        fingerprint: 'warn|22',
        read: false,
        dismissed: false,
      },
      {
        id: 'update:mtproxyl',
        category: 'update',
        severity: 'info',
        title: 'Доступно обновление MTProxyL 1.8.34',
        message: 'Установлена версия 1.8.33, доступна 1.8.34.',
        link: '/update',
        fingerprint: '1.8.33->1.8.34',
        read: true,
        dismissed: false,
      },
    ],
  };

  function buildPayload() {
    let unread = 0;
    let active = 0;
    let dismissed = 0;
    let maxRank = 0;
    let maxSeverity = 'none';
    const rank = { error: 3, warn: 2, info: 1 };
    for (const it of state.items) {
      if (it.dismissed) {
        dismissed++;
      } else {
        active++;
        if (!it.read) {
          unread++;
          if ((rank[it.severity] || 0) > maxRank) {
            maxRank = rank[it.severity];
            maxSeverity = it.severity;
          }
        }
      }
    }
    return {
      items: state.items,
      unread,
      active,
      dismissed,
      max_severity: maxSeverity,
      checked_at: '2026-12-22T08:00:00Z',
    };
  }

  const reply = (route, data) => route.fulfill({ status: 200, json: { ok: true, data } });

  await page.route('**/api/mtproxyl/notifications**', (route) => {
    const url = new URL(route.request().url());
    if (route.request().method() === 'POST' && url.pathname.endsWith('/ack')) {
      const req = route.request().postDataJSON() || {};
      for (const it of state.items) {
        if (!req.all && it.id !== req.id) continue;
        if (req.action === 'read') it.read = true;
        else if (req.action === 'unread') it.read = false;
        else if (req.action === 'dismiss') {
          it.read = true;
          it.dismissed = true;
        } else if (req.action === 'restore') {
          it.dismissed = false;
        }
      }
      return reply(route, buildPayload());
    }
    return reply(route, buildPayload());
  });

  await page.goto(`${base}/notifications`);
  await page.getByRole('heading', { name: 'Уведомления' }).waitFor();
  await page.getByText('Движок прокси остановлен').waitFor();
  await page.getByText('Сертификат: Selfmask').waitFor();

  // Колокольчик показывает 2 непрочитанных.
  const bell = page.getByRole('link', { name: 'Уведомления (2)' });
  assert.ok((await bell.count()) >= 1, `expected bell with 2 unread at ${width}`);

  assert.equal(
    await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
    true,
    `overflow at ${width}`,
  );
  await page.screenshot({ path: `${output}/notifications-${width}.png`, fullPage: true });

  // Фильтр «Ошибки».
  await page.getByRole('button', { name: /^Ошибки \(1\)$/ }).click();
  await page.getByText('Движок прокси остановлен').waitFor();
  assert.equal(await page.getByText('Сертификат: Selfmask').count(), 0);
  await page.getByRole('button', { name: /^Все \(3\)$/ }).click();

  // Скрыть первое уведомление -> колокольчик обновляется до 1.
  await page.getByRole('button', { name: 'Скрыть', exact: true }).first().click();
  await page.getByRole('button', { name: 'Показать скрытые (1)' }).waitFor();
  assert.ok((await page.getByRole('link', { name: 'Уведомления (1)' }).count()) >= 1);

  // Прочитать все -> колокольчик без счётчика.
  await page.getByRole('button', { name: 'Прочитать все' }).click();
  await page.getByRole('button', { name: 'Прочитать все' }).waitFor({ state: 'detached' });
  assert.equal(await page.getByRole('link', { name: 'Уведомления (1)' }).count(), 0);

  console.log(`notifications ${width} OK`);
};
