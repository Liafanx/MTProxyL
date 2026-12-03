import { buildProxyLinks, buildWebLink, disabledOnlyUsers, extractSecret, loadWebLinkConfig, mergeUserStats, saveWebLinkConfig } from './usersPage.helpers';
import type { MtproxylUser } from '@/lib/api';


function assertDeepEqual(actual: unknown, expected: unknown) {
  const actualJson = JSON.stringify(actual);
  const expectedJson = JSON.stringify(expected);
  if (actualJson !== expectedJson) {
    throw new Error(`Expected ${expectedJson}, got ${actualJson}`);
  }
}

const tlsLinks = buildProxyLinks(
  {
    tls: [
      'tg://proxy?server=edge.example&port=443&secret=tls-default',
      'tg://proxy?server=edge.example&port=443&secret=tls-mask',
    ],
    tls_domains: [
      {
        domain: 'cdn.example',
        link: 'tg://proxy?server=edge.example&port=443&secret=tls-mask',
      },
    ],
  },
);

assertDeepEqual(
  tlsLinks.map((group) => ({
    label: group.label,
    links: group.links.map((link) => ({
      domain: link.domain,
      isDefault: link.isDefault,
      url: link.url,
    })),
  })),
  [
    {
      label: 'TLS',
      links: [
        {
          domain: 'edge.example',
          isDefault: true,
          url: 'tg://proxy?server=edge.example&port=443&secret=tls-default',
        },
        {
          domain: 'cdn.example',
          isDefault: false,
          url: 'tg://proxy?server=edge.example&port=443&secret=tls-mask',
        },
      ],
    },
  ],
);

assertDeepEqual(
  buildProxyLinks(
    {
      secure: ['tg://proxy?server=secure.example&port=443&secret=secure-secret'],
    },
  ).map((group) => [group.label, group.links.map((link) => [link.domain, link.isDefault])]),
  [['Secure', [['secure.example', true]]]],
);

assertDeepEqual(
  buildProxyLinks(
    {
      classic: ['tg://proxy?server=classic.example&port=443&secret=classic-secret'],
    },
  ).map((group) => [group.label, group.links.map((link) => [link.domain, link.isDefault])]),
  [['Classic', [['classic.example', true]]]],
);

assertDeepEqual(
  buildProxyLinks(
    {
      tls: ['tg://proxy?server=edge.example&port=443&secret=tls-default'],
      secure: ['tg://proxy?server=secure.example&port=443&secret=secure-secret'],
    },
  ).map((group) => ({
    label: group.label,
    links: group.links.map((link) => link.domain),
  })),
  [
    { label: 'TLS', links: ['edge.example'] },
    { label: 'Secure', links: ['secure.example'] },
  ],
);

const mtproxylUsers: MtproxylUser[] = [
  {
    label: 'alice', secret: 'x', created: 0, enabled: true,
    max_conns: 0, max_ips: 0, quota_bytes: 0, expires: '0', notes: '',
    total_in: 100, total_out: 200, total_bytes: 300,
    ip_history: [{ ip: '1.2.3.4', first_seen: 10, last_seen: 20 }],
  },
];

assertDeepEqual(
  mergeUserStats([{ username: 'alice' }, { username: 'bob' }], mtproxylUsers),
  [
    { username: 'alice', total_bytes: 300, ip_history: [{ ip: '1.2.3.4', first_seen: 10, last_seen: 20 }], enabled: true },
    { username: 'bob', total_bytes: undefined, ip_history: [], enabled: true },
  ],
);

// Список ещё не загрузился — сливаемся с пустым, а не падаем.
// usePolling до первого ответа отдаёт null, а не undefined: принимаем оба,
// иначе страница пользователей не собирается (tsc: TS2345).
assertDeepEqual(
  mergeUserStats([{ username: 'alice' }], undefined),
  [{ username: 'alice', total_bytes: undefined, ip_history: [], enabled: true }],
);

assertDeepEqual(
  mergeUserStats([{ username: 'alice' }], null),
  [{ username: 'alice', total_bytes: undefined, ip_history: [], enabled: true }],
);

// Выключенный: флаг из MTProxyL, а если движок его уже не отдаёт — строка
// берётся из списка MTProxyL, чтобы было чем включить обратно.
const withOff: MtproxylUser[] = [...mtproxylUsers, { ...mtproxylUsers[0], label: 'carol', enabled: false }, { ...mtproxylUsers[0], label: 'dave', enabled: false }];
assertDeepEqual(mergeUserStats([{ username: 'dave' }], withOff).map((u) => u.enabled), [false]);
assertDeepEqual(disabledOnlyUsers([{ username: 'alice' }, { username: 'dave' }], withOff).map((u) => u.label), ['carol']);
assertDeepEqual(disabledOnlyUsers([{ username: 'alice' }], null), []);

// ── WEB-ссылки ──────────────────────────────────────────────────────────────
// Движок их не отдаёт, поэтому собираем из секрета: у ee-ссылки он лежит между
// префиксом и доменом в hex, у dd — сразу за префиксом.
const SECRET = '0123456789abcdef0123456789abcdef';
const web = { enabled: true, domain: 'web.example.com', secret_mode: 'dd' };

assertDeepEqual(
  extractSecret({ tls: [`tg://proxy?server=a.ru&port=443&secret=ee${SECRET}6578616d706c65`] }),
  SECRET,
);
assertDeepEqual(extractSecret({ secure: [`tg://proxy?server=a.ru&port=443&secret=dd${SECRET}`] }), SECRET);
assertDeepEqual(extractSecret({ classic: [`tg://proxy?server=a.ru&port=443&secret=${SECRET}`] }), SECRET);

assertDeepEqual(
  buildWebLink({ classic: [`tg://proxy?server=a.ru&port=443&secret=${SECRET}`] }, web),
  `tg://webproxy?server=web.example.com&secret=dd${SECRET}`,
);
// plain — секрет голым, без префикса.
assertDeepEqual(
  buildWebLink({ classic: [`tg://proxy?server=a.ru&port=443&secret=${SECRET}`] }, { ...web, secret_mode: 'plain' }),
  `tg://webproxy?server=web.example.com&secret=${SECRET}`,
);
// Под путём — формат telemt 3.5.8: host%2Fpath и base64url(0x70 [0xdd] + секрет).
assertDeepEqual(
  buildWebLink(
    { classic: ['tg://proxy?server=a.ru&port=443&secret=000102030405060708090a0b0c0d0e0f'] },
    { ...web, domain: 'proxy.example.com', secret_mode: 'plain', base_path: 'telegram/web' },
  ),
  'tg://webproxy?server=proxy.example.com%2Ftelegram%2Fweb&secret=cAABAgMEBQYHCAkKCwwNDg8',
);
assertDeepEqual(
  buildWebLink(
    { classic: ['tg://proxy?server=a.ru&port=443&secret=000102030405060708090a0b0c0d0e0f'] },
    { ...web, domain: 'proxy.example.com', secret_mode: 'dd', base_path: 'telegram/web' },
  ),
  'tg://webproxy?server=proxy.example.com%2Ftelegram%2Fweb&secret=cN0AAQIDBAUGBwgJCgsMDQ4P',
);
// Выключенный WEB и отсутствие статуса ссылку не дают.
assertDeepEqual(buildWebLink({ classic: [`tg://proxy?secret=${SECRET}`] }, { ...web, enabled: false }), undefined);
assertDeepEqual(buildWebLink({ classic: [`tg://proxy?secret=${SECRET}`] }, undefined), undefined);

// В группах ссылка появляется отдельной группой WEB.
const groups = buildProxyLinks({ classic: [`tg://proxy?server=a.ru&port=443&secret=${SECRET}`] }, web);
assertDeepEqual(groups.map((g) => g.label), ['Classic', 'WEB']);

const webOnlyGroups = buildProxyLinks(
  { classic: [`tg://proxy?server=a.ru&port=443&secret=${SECRET}`] },
  { ...web, mtproto_enabled: false },
);
assertDeepEqual(webOnlyGroups.map((g) => g.label), ['WEB']);

console.log('usersPage.helpers: WEB-ссылки — ок');

// Прошлый статус WEB переживает перезагрузку страницы; мусор в хранилище — нет.
const store = new Map<string, string>();
(globalThis as unknown as { localStorage: unknown }).localStorage = {
  getItem: (k: string) => store.get(k) ?? null,
  setItem: (k: string, v: string) => void store.set(k, v),
};
if (loadWebLinkConfig() !== null) throw new Error('пустое хранилище дало статус');
saveWebLinkConfig({ enabled: true, domain: 'web.example.com', secret_mode: 'dd', mtproto_enabled: false, base_path: '' });
assertDeepEqual(loadWebLinkConfig(), { enabled: true, domain: 'web.example.com', secret_mode: 'dd', mtproto_enabled: false, base_path: '' });
store.set('mtproxyl.webLinkConfig', '{broken');
if (loadWebLinkConfig() !== null) throw new Error('битый JSON принят');
store.set('mtproxyl.webLinkConfig', '{"enabled":"yes"}');
if (loadWebLinkConfig() !== null) throw new Error('чужой формат принят');
console.log('usersPage.helpers: память статуса WEB — ок');

// Нативный список mtdd учитывает разрешённые пользователю режимы и хосты.
const rawSecret = '1234567890abcdef1234567890abcdef';
const encodedSecret = btoa(String.fromCharCode(0x70, 0xdd) + rawSecret.match(/../g)!.map((v) => String.fromCharCode(parseInt(v,16))).join('')).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
const nativeWeb = `tg://webproxy?server=web.example.org&port=443&secret=${encodedSecret}`;
assertDeepEqual(extractSecret({web:[nativeWeb]}), rawSecret);
assertDeepEqual(buildProxyLinks({web:[nativeWeb]}).map((g) => [g.label, g.links.map((v) => v.url)]), [['WEB',[nativeWeb]]]);
assertDeepEqual(buildProxyLinks({tls:[],web:[]}).length, 0);
console.log('usersPage.helpers: нативные WEB-ссылки mtdd — ок');
