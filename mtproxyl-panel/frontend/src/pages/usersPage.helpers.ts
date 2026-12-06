import type { MtproxylUser, MtproxylUserIP } from '@/lib/api';

export interface UserStats {
  /** undefined — у MTProxyL нет записи об этом пользователе (superexpert). */
  total_bytes?: number;
  ip_history: MtproxylUserIP[];
  /** false — выключен в MTProxyL (`secret disable`); без записи считаем включённым. */
  enabled: boolean;
  /** Заметка из MTProxyL: кому выдан, оплата. */
  notes?: string;
}

/**
 * Докладывает к живым данным движка (сессионным, обнуляются при рестарте)
 * накопленный трафик и историю IP из MTProxyL — они на диске и живут дольше.
 * Оба режима отдают их одинаково через /api/mtproxyl/users, matching по label.
 */
export function mergeUserStats<T extends { username: string }>(
  liveUsers: T[],
  // null — usePolling ещё не получил первый ответ; undefined — вызов без
  // списка вовсе. Оба означают «данных MTProxyL пока нет», и оба должны
  // отдавать живых пользователей как есть, а не ронять страницу.
  mtproxylUsers: MtproxylUser[] | null | undefined
): (T & UserStats)[] {
  const byLabel = new Map((mtproxylUsers ?? []).map((u) => [u.label, u]));
  return liveUsers.map((u) => {
    const m = byLabel.get(u.username);
    return { ...u, total_bytes: m?.total_bytes, ip_history: m?.ip_history ?? [], enabled: m?.enabled !== false, notes: m?.notes || undefined };
  });
}

/**
 * Выключенных движок не знает, и в его /v1/users их нет — иначе их нечем
 * было бы включить обратно. Отдаёт таких из списка MTProxyL.
 */
export function disabledOnlyUsers(
  liveUsers: { username: string }[],
  mtproxylUsers: MtproxylUser[] | null | undefined
): MtproxylUser[] {
  const live = new Set(liveUsers.map((u) => u.username));
  return (mtproxylUsers ?? []).filter((u) => u.enabled === false && !live.has(u.label));
}

export interface TlsDomainLink {
  domain: string;
  link: string;
}

export interface UserLinks {
  web?: string[];
  classic?: string[];
  secure?: string[];
  tls?: string[];
  tls_domains?: TlsDomainLink[];
}

export interface ProxyLinkOption {
  url: string;
  domain: string;
  isDefault: boolean;
}

export interface ProxyLinkGroup {
  label: string;
  links: ProxyLinkOption[];
}

function getServer(raw: string): string {
  try {
    return new URL(raw).searchParams.get('server') ?? '';
  } catch {
    return raw.match(/[?&]server=([^&]*)/)?.[1] ?? '';
  }
}

export function buildProxyLinks(
  links: UserLinks | undefined,
  web?: WebLinkConfig,
): ProxyLinkGroup[] {
  if (!links) return [];

  const result: ProxyLinkGroup[] = [];
  // Ссылку отдаём ровно такой, какой её собрал движок. Раньше сюда дописывался
  // &comment=<пользователь>: в Telegram это подпись прокси, но метка —
  // внутреннее имя учётной записи, и попадать к клиенту ей незачем.
  const makeLink = (rawUrl: string, domain: string, isDefault: boolean): ProxyLinkOption => ({
      url: rawUrl,
      domain,
      isDefault,
  });
  const addGroup = (label: string, groupLinks: ProxyLinkOption[]) => {
    if (groupLinks.length > 0) result.push({ label, links: groupLinks });
  };

  if (web?.mtproto_enabled !== false && links.tls?.length) {
    const maskByLink = new Map((links.tls_domains ?? []).map((d) => [d.link, d.domain]));
    const tls = links.tls
      .map((url) => makeLink(url, maskByLink.get(url) ?? getServer(url), !maskByLink.has(url)))
      .sort((a, b) => Number(b.isDefault) - Number(a.isDefault));
    addGroup('TLS', tls);
  }
  if (web?.mtproto_enabled !== false) {
    addGroup('Secure', (links.secure ?? []).map((url) => makeLink(url, getServer(url), true)));
    addGroup('Classic', (links.classic ?? []).map((url) => makeLink(url, getServer(url), true)));
  }

  // mtdd отдаёт готовые WEB-ссылки с учётом личных режимов.
  // Для telemt собираем их из секрета и статуса WEB.
  if (links.web !== undefined) {
    addGroup('WEB', links.web.map((url) => makeLink(url, getServer(url), true)));
  } else {
    const webUrl = buildWebLink(links, web);
    if (webUrl) addGroup('WEB', [makeLink(webUrl, getServer(webUrl), true)]);
  }

  return result;
}

/** Что нужно от статуса WEB, чтобы собрать ссылку пользователя. */
export interface WebLinkConfig {
  enabled: boolean;
  domain: string;
  secret_mode: string;
  mtproto_enabled?: boolean;
  base_path?: string;
}

// Статус WEB отвечает секунды: без памяти о прошлом ответе страница сначала
// рисовала обычные ссылки, а через несколько секунд меняла их на WEB.
const WEB_LINK_CONFIG_KEY = 'mtproxyl.webLinkConfig';

export function loadWebLinkConfig(): WebLinkConfig | null {
  try {
    const v = JSON.parse(localStorage.getItem(WEB_LINK_CONFIG_KEY) ?? 'null');
    return v && typeof v.enabled === 'boolean' && typeof v.domain === 'string' ? v : null;
  } catch {
    return null;
  }
}

export function saveWebLinkConfig(web: WebLinkConfig): void {
  const { enabled, domain, secret_mode, mtproto_enabled, base_path } = web;
  try {
    localStorage.setItem(WEB_LINK_CONFIG_KEY, JSON.stringify({ enabled, domain, secret_mode, mtproto_enabled, base_path }));
  } catch {
    // Без localStorage просто ждём живой статус.
  }
}

function base64Url(bytes: number[]): string {
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/**
 * tg://webproxy для пользователя. Порта в ней нет — клиент ходит
 * только на 443. В корне секрет идёт голым либо с префиксом dd: ee в WEB не
 * бывает. Под путём (telemt 3.5.8+) Telegram Desktop ждёт server=host%2Fpath
 * и base64url от 0x70, 0xdd для dd и байтов секрета — как печатает движок.
 */
export function buildWebLink(
  links: UserLinks | undefined,
  web: WebLinkConfig | undefined,
): string | undefined {
  if (!web?.enabled || !web.domain) return undefined;
  const raw = extractSecret(links);
  if (!raw) return undefined;
  if (web.base_path) {
    if (!/^[0-9a-f]{32}$/i.test(raw)) return undefined;
    const bytes = [0x70];
    if (web.secret_mode === 'dd') bytes.push(0xdd);
    for (let i = 0; i < raw.length; i += 2) bytes.push(parseInt(raw.slice(i, i + 2), 16));
    return `tg://webproxy?server=${web.domain}%2F${web.base_path.split('/').join('%2F')}&secret=${base64Url(bytes)}`;
  }
  const prefix = web.secret_mode === 'dd' ? 'dd' : '';
  return `tg://webproxy?server=${web.domain}&secret=${prefix}${raw}`;
}

/**
 * Достаёт секрет пользователя из его же ссылки tg://.
 *
 * Список пользователей секрет не отдаёт, но в ссылках он есть — в TLS-ссылках
 * с префиксом ee и именем домена в hex, в classic — как есть. Берём classic
 * или secure: там секрет лежит без обвеса.
 */
export function extractSecret(links: UserLinks | undefined): string | undefined {
  const raw = links?.classic?.[0] ?? links?.secure?.[0] ?? links?.tls?.[0] ?? links?.web?.[0];
  if (!raw) return undefined;
  const secret = (() => {
    try {
      return new URL(raw).searchParams.get('secret') ?? '';
    } catch {
      return raw.match(/[?&]secret=([^&]*)/)?.[1] ?? '';
    }
  })();
  // secure несёт тот же секрет с префиксом dd, ee-ссылка — с префиксом ee и
  // доменом в hex на хвосте. Для показа нужен только сам секрет.
  if (raw.startsWith('tg://webproxy') && !/^(?:dd)?[0-9a-fA-F]{32}$/.test(secret)) {
    try {
      const encoded = secret.replace(/-/g, '+').replace(/_/g, '/');
      const decoded = atob(encoded.padEnd(Math.ceil(encoded.length / 4) * 4, '='));
      const prefix = decoded.charCodeAt(1) === 0xdd ? 2 : 1;
      if (decoded.charCodeAt(0) === 0x70 && decoded.length - prefix === 16) {
        return Array.from(decoded.slice(prefix), (c) => c.charCodeAt(0).toString(16).padStart(2, '0')).join('');
      }
    } catch { return undefined; }
  }
  let bare = secret.replace(/^dd/, '');
  if (/^ee[0-9a-fA-F]{32}/.test(secret)) bare = secret.slice(2, 34);
  return /^[0-9a-fA-F]{32}$/.test(bare) ? bare : undefined;
}

export type UsersSortKey =
  | 'username'
  | 'current_connections'
  | 'active_unique_ips'
  | 'total_octets'
  | 'total_bytes'
  | 'expiration_rfc3339';
export type UsersSortDir = 'asc' | 'desc';
export type UsersStatusFilter = 'all' | 'online' | 'active' | 'disabled';
export type UsersDesktopView = 'table' | 'cards';

export interface UsersListPrefs {
  sortKey: UsersSortKey;
  sortDir: UsersSortDir;
  /** 0 — показывать всех пользователей без разбиения на страницы. */
  perPage: number;
  statusFilter: UsersStatusFilter;
  desktopView: UsersDesktopView;
}

export const USERS_BACK_URL_KEY = 'mtproxyl-users-back-url';
export const USERS_SCROLL_KEY = 'mtproxyl-users-scroll-v1';
const USERS_PREFS_KEY = 'mtproxyl-users-prefs-v1';

const VALID_SORT_KEYS: UsersSortKey[] = [
  'username',
  'current_connections',
  'active_unique_ips',
  'total_octets',
  'total_bytes',
  'expiration_rfc3339',
];
const VALID_PER_PAGE = [10, 25, 50, 100, 0];
const VALID_STATUS: UsersStatusFilter[] = ['all', 'online', 'active', 'disabled'];

export const DEFAULT_USERS_PREFS: UsersListPrefs = {
  sortKey: 'username',
  sortDir: 'asc',
  perPage: 25,
  statusFilter: 'all',
  desktopView: 'table',
};

export function loadUsersPrefs(): UsersListPrefs {
  try {
    const raw = localStorage.getItem(USERS_PREFS_KEY);
    if (!raw) return DEFAULT_USERS_PREFS;
    const p = JSON.parse(raw) as Partial<UsersListPrefs>;
    return {
      sortKey: VALID_SORT_KEYS.includes(p.sortKey as UsersSortKey)
        ? (p.sortKey as UsersSortKey)
        : DEFAULT_USERS_PREFS.sortKey,
      sortDir: p.sortDir === 'desc' ? 'desc' : 'asc',
      perPage: VALID_PER_PAGE.includes(Number(p.perPage))
        ? Number(p.perPage)
        : DEFAULT_USERS_PREFS.perPage,
      statusFilter: VALID_STATUS.includes(p.statusFilter as UsersStatusFilter)
        ? (p.statusFilter as UsersStatusFilter)
        : DEFAULT_USERS_PREFS.statusFilter,
      desktopView: p.desktopView === 'cards' ? 'cards' : 'table',
    };
  } catch {
    return DEFAULT_USERS_PREFS;
  }
}

export function saveUsersPrefs(prefs: UsersListPrefs): void {
  try {
    localStorage.setItem(USERS_PREFS_KEY, JSON.stringify(prefs));
  } catch {
    // Без localStorage продолжаем работу в рамках сессии.
  }
}
