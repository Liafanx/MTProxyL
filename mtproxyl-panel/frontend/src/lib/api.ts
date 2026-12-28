import { forgetReads, sharedRead } from './sharedRead';

const BASE = (window as any).__BASE_PATH__ || '';
const TELEMT_BASE = `${BASE}/api/telemt`;
const AUTH_BASE = `${BASE}/api/auth`;

export class ApiError extends Error {
  constructor(public code: string, message: string) {
    super(message);
    this.name = 'ApiError';
  }
}

let sessionVersion = 0;
// Сразу после изменения списка или движка нужен прямой снимок, даже если история ещё не обновилась.
let readUsersLiveUntil = 0;
export const sessionExpiredEvent = 'mtproxyl:session-expired';

function request<T>(base: string, path: string, options?: RequestInit): Promise<T> {
  const method = options?.method ?? 'GET';
  const fetchJSON = (signal?: AbortSignal | null) => send<T>(base, path, { ...options, signal });
  if (method === 'GET' && !options?.headers && !path.includes('refresh=1')) {
    return sharedRead(base + path, fetchJSON, options?.signal);
  }
  if (method === 'GET') return fetchJSON(options?.signal);
  if (base === AUTH_BASE) sessionVersion++;
  forgetReads();
  return fetchJSON(options?.signal).finally(() => {
    if (base === TELEMT_BASE || base === MTPROXYL_BASE) readUsersLiveUntil = Date.now() + 10_000;
    forgetReads();
  });
}

async function send<T>(base: string, path: string, options: RequestInit): Promise<T> {
  const version = sessionVersion;
  const controller = new AbortController();
  const cancel = () => controller.abort();
  if (options.signal?.aborted) cancel();
  options.signal?.addEventListener('abort', cancel, { once: true });
  // Смена движка и установка могут занимать до десяти минут.
  const timeoutMs = 11 * 60_000;
  const timeout = window.setTimeout(cancel, timeoutMs);
  const label = `${options.method || 'GET'} ${path.split('?')[0]}`;
  try {
    const res = await fetch(base + path, {
      ...options,
      credentials: 'same-origin',
      signal: controller.signal,
      headers: { 'Content-Type': 'application/json', ...options.headers },
    });
    let json;
    try {
      json = await res.json();
    } catch (error) {
      if (controller.signal.aborted) throw error;
      throw new ApiError('invalid_response', `Сервер вернул некорректный ответ (HTTP ${res.status}, ${label})`);
    }
    if (version !== sessionVersion && path !== '/branding' && path !== '/theme') throw new DOMException('Сессия изменилась', 'AbortError');
    const authError = res.status === 401 && json?.error?.code === 'unauthorized';
    if (authError && base !== AUTH_BASE && (base !== TELEMT_BASE ||
        ['missing session cookie', 'invalid or expired session'].includes(json.error.message))) {
      sessionVersion++;
      forgetReads();
      window.dispatchEvent(new Event(sessionExpiredEvent));
      throw new ApiError('unauthorized', 'Сессия истекла. Войдите снова.');
    }
    if (!res.ok || !json?.ok) {
      const message = json?.error?.message || `Ошибка HTTP ${res.status}`;
      throw new ApiError(json?.error?.code || 'unknown', `${message} (${label})`);
    }
    return json.data;
  } catch (error) {
    if (!options.signal?.aborted && controller.signal.aborted) {
      throw new ApiError('timeout', `Сервер панели не ответил за ${Math.round(timeoutMs / 60_000)} минут (${label})`);
    }
    throw error;
  } finally {
    options.signal?.removeEventListener('abort', cancel);
    window.clearTimeout(timeout);
  }
}

export const telemt = {
  get: <T>(path: string, signal?: AbortSignal) => request<T>(TELEMT_BASE, path, { signal }),
  post: <T>(path: string, body: unknown) =>
    request<T>(TELEMT_BASE, path, { method: 'POST', body: JSON.stringify(body) }),
  patch: <T>(path: string, body: unknown) =>
    request<T>(TELEMT_BASE, path, { method: 'PATCH', body: JSON.stringify(body) }),
  delete: <T>(path: string) =>
    request<T>(TELEMT_BASE, path, { method: 'DELETE' }),
};

const PANEL_BASE = `${BASE}/api`;

export interface PanelThemeSettings {
  theme: string;
  colors: Record<string, string>;
  configured: boolean;
}

export const themeApi = {
  get: () => request<PanelThemeSettings>(PANEL_BASE, '/theme'),
  update: (theme: string, colors: Record<string, string>) =>
    request<PanelThemeSettings>(PANEL_BASE, '/panel/settings/theme', {
      method: 'PUT', body: JSON.stringify({ theme, colors }),
    }),
};

export const appearanceApi = {
  export: async () => {
    const res = await fetch(`${PANEL_BASE}/panel/settings/appearance`, { credentials: 'same-origin' });
    if (!res.ok) {
      let body: { error?: { code?: string; message?: string } } | null = null;
      try {
        body = await res.json();
      } catch {
        body = null;
      }
      if (res.status === 401 && body?.error?.code === 'unauthorized') {
        sessionVersion++;
        forgetReads();
        window.dispatchEvent(new Event(sessionExpiredEvent));
        throw new ApiError('unauthorized', 'Сессия истекла. Войдите снова.');
      }
      throw new Error(body?.error?.message || `Не удалось выгрузить оформление (HTTP ${res.status})`);
    }
    return res.blob();
  },
  import: (file: File) => request<{ branding: PanelBranding; theme: PanelThemeSettings }>(PANEL_BASE, '/panel/settings/appearance', {
    method: 'POST', body: file, headers: { 'Content-Type': 'application/zip' },
  }),
};

export interface PanelBranding {
  has_icon?: boolean;
  icon_revision?: string;
  panel_name: string;
  login_title: string;
  login_subtitle: string;
  has_background: boolean;
  background_revision?: string;
  panel_background_mode: PanelBackgroundMode;
  has_panel_background: boolean;
  panel_background_revision?: string;
}

export type PanelBackgroundMode = 'none' | 'login' | 'custom';

export const DEFAULT_PANEL_BRANDING: PanelBranding = {
  panel_name: 'MTProxyL-Panel',
  login_title: 'MTProxyL-Panel',
  login_subtitle: 'Управление MTProxy',
  has_background: false,
  panel_background_mode: 'none',
  has_panel_background: false,
};

export const brandingApi = {
  iconURL: (revision?: string) => `${PANEL_BASE}/branding/icon?v=${revision || ''}`,
  uploadIcon: (file: File) => request<PanelBranding>(PANEL_BASE, '/panel/settings/icon', {
    method: 'PUT', body: file, headers: { 'Content-Type': file.type || 'application/octet-stream' },
  }),
  deleteIcon: () => request<PanelBranding>(PANEL_BASE, '/panel/settings/icon', { method: 'DELETE' }),
  get: () => request<PanelBranding>(PANEL_BASE, '/branding'),
  update: (branding: Pick<PanelBranding, 'panel_name' | 'login_title' | 'login_subtitle' | 'panel_background_mode'>) =>
    request<PanelBranding>(PANEL_BASE, '/panel/settings', {
      method: 'PUT',
      body: JSON.stringify(branding),
    }),
  uploadBackground: (file: File) =>
    request<PanelBranding>(PANEL_BASE, '/panel/settings/background', {
      method: 'PUT',
      body: file,
      headers: { 'Content-Type': file.type || 'application/octet-stream' },
    }),
  deleteBackground: () =>
    request<PanelBranding>(PANEL_BASE, '/panel/settings/background', { method: 'DELETE' }),
  backgroundURL: (revision?: string) =>
    `${PANEL_BASE}/branding/background${revision ? `?v=${revision}` : ''}`,
  uploadPanelBackground: (file: File) =>
    request<PanelBranding>(PANEL_BASE, '/panel/settings/panel-background', {
      method: 'PUT',
      body: file,
      headers: { 'Content-Type': file.type || 'application/octet-stream' },
    }),
  deletePanelBackground: () =>
    request<PanelBranding>(PANEL_BASE, '/panel/settings/panel-background', { method: 'DELETE' }),
  panelBackgroundURL: (revision?: string) =>
    `${PANEL_BASE}/branding/panel-background${revision ? `?v=${revision}` : ''}`,
};

export function activePanelBackgroundURL(branding: PanelBranding): string {
  if (branding.panel_background_mode === 'login' && branding.has_background) {
    return brandingApi.backgroundURL(branding.background_revision);
  }
  if (branding.panel_background_mode === 'custom' && branding.has_panel_background) {
    return brandingApi.panelBackgroundURL(branding.panel_background_revision);
  }
  return '';
}


export const panelApi = {
  get: <T>(path: string, signal?: AbortSignal) => request<T>(PANEL_BASE, path, { signal }),
  post: <T>(path: string, body?: unknown) =>
    request<T>(PANEL_BASE, path, { method: 'POST', body: body ? JSON.stringify(body) : undefined }),
  put: <T>(path: string, body?: unknown) =>
    request<T>(PANEL_BASE, path, { method: 'PUT', body: body ? JSON.stringify(body) : undefined }),
};

export const authApi = {
  login: (username: string, password: string) =>
    request<{ username: string }>(AUTH_BASE, '/login', {
      method: 'POST',
      body: JSON.stringify({ username, password }),
    }),
  logout: () =>
    request<null>(AUTH_BASE, '/logout', { method: 'POST' }),
  me: () =>
    request<{ username: string }>(AUTH_BASE, '/me'),
};

// При разрыве сокета проверяем cookie. Сетевой сбой сам по себе не завершает сеанс.
export async function checkSession() {
  const version = sessionVersion;
  try { await authApi.me(); }
  catch (error) {
    if (version === sessionVersion && error instanceof ApiError && error.code === 'unauthorized') {
      sessionVersion++;
      forgetReads();
      window.dispatchEvent(new Event(sessionExpiredEvent));
    }
  }
}

// ── MTProxyL integration ────────────────────────────────────────────────────
// Host-level features backed by the MTProxyL CLI rather than telemt's API.

export type MtproxylMode = 'manager' | 'reanimator';

export interface MtproxylModeStatus {
  mode: MtproxylMode;
  proxy_mode?: 'mtproto' | 'web' | 'combined';
  /** Чем менеджер держит движок: docker (контейнер) или binary (служба). */
  engine?: string;
  detected_mode: string;
  detected_config: string;
  /** Конфиг движка текущего режима. */
  engine_config?: string;
  port: number;
  /** Состояние своего контейнера MTProxyL: running, exited, absent и т.п. */
  own_container?: string;
  /** Запущен ли движок текущего режима. */
  running?: boolean;
}

/** Что сделать со своим контейнером при уходе из режима менеджера. */
export type ContainerDisposition = 'remove' | 'stop' | 'keep';

export type ProxyAction = 'start' | 'stop' | 'restart';

export interface SelfmaskStatus {
  enabled: boolean;
  domain: string;
  site_source: string;
  site_dir: string;
  backend_port: number;
  cert_mode: string;
  auto_renew: boolean;
  nginx_conf: string;
  nginx_conf_exists: boolean;
  nginx_custom_enabled: boolean;
  nginx_custom_active: boolean;
  nginx_custom_file: string;
  nginx_custom_file_exists: boolean;
  cert_found: boolean;
  pq_nginx_active: boolean;
  /** Чем проверять домен на PQ: описание источника, пусто — нечем. */
  pq_source: string;
  pq_available: boolean;
  /** true — хватает системного OpenSSL, своя сборка не нужна. */
  pq_system: boolean;
  /** Есть ли снимок настроек до включения Selfmask — его вернёт отключение. */
  prev_saved?: boolean;
  /** Fake SNI, который стоял до Selfmask; пусто, если его не было. */
  prev_domain?: string;
  /** Держатель заглушки (MTProxyL 1.7.0+). */
  front?: 'nginx' | 'caddy' | 'haproxy';
  front_title?: string;
  front_source?: string;
}

export interface WebStatus {
  enabled: boolean;
  proxy_mode: string;
  mtproto_enabled?: boolean;
  frontend: string;
  haproxy_ready: boolean;
  haproxy_cert: string;
  hosts?: string[];
  hosts_supported?: boolean;
  decoy_resolve?: 'never' | 'startup';
  /** shared — один публичный порт на двоих, split — у WEB свой. */
  layout: string;
  public_port: number;
  proxy_port: number;
  domain: string;
  carrier: string;
  /** Перебор carrier до основного через запятую; пусто — без перебора. */
  carriers?: string;
  /** Движок умеет перебор (telemt 3.5.4+). */
  carriers_supported?: boolean;
  secret_mode: string;
  public_addr: string;
  listen_port: number;
  tls_port: number;
  mtproxy_port: number;
  decoy_mode: string;
  decoy_source: string;
  decoy_dir: string;
  debug: boolean;
  /** Отчёты bridge-страницы в /web-status (telemt 3.5.8+). */
  sideband?: boolean;
  /** Путь WEB, действующий в конфиге движка; пусто — корень. */
  base_path?: string;
  /** Сохранённый путь: на движке старше 3.5.8 он ещё не действует. */
  base_path_saved?: string;
  path_supported?: boolean;
  /** Что мешает включению, через точку с запятой. Пусто — можно включать. */
  problems: string;
  /** mtproxyl — WEB ведёт MTProxyL; target — его настроил хозяин цели. */
  owner?: 'mtproxyl' | 'target';
  reanimator?: boolean;
  engine_version?: string;
  front?: 'nginx' | 'caddy' | 'haproxy';
  front_title?: string;
  mtdd_direct_supported?: boolean;
  mtdd_direct_enabled?: boolean;
  mtdd_direct_active?: boolean;
}

export interface WebParam {
  key: string;
  validator: string;
  desc: string;
  value: string;
}

export interface GeoblockStatus {
  mode: 'blacklist' | 'whitelist';
  rules_active: boolean;
  ports_match: boolean;
  service_enabled: boolean;
  countries: string[];
}

export interface SelfmaskParam {
  key: string;
  validator: string;
  description: string;
  value: string;
}

export interface BackupCheck {
  parts?: string[];
  digest?: string;
  members?: string[];
  missing?: string[];
  files: number;
  changes: string[];
  users: number | null;
  upstreams: number | null;
  external: boolean;
}

export interface MtproxylBackup {
  name: string;
  size: number;
  mtime: number;
}

export type OperationPhase = 'idle' | 'running' | 'done' | 'failed';

export interface MtproxylOperation {
  phase: OperationPhase;
  name?: string;
  output?: string;
  error?: string;
  started_at?: string;
  ended_at?: string;
  /** Вывод команды на текущий момент — чтобы было видно, на каком она шаге. */
  progress?: string;
  /** Сколько операция уже идёт, по часам сервера. */
  elapsed_seconds?: number;
}

export interface MtproxylAvailability {
  mode_status?: MtproxylModeStatus;
  tools_only?: boolean;
  enabled: boolean;
  /** Пусто, если режим не удалось прочитать. */
  mode: MtproxylMode | '';
  /**
   * Заполнено, когда панель опрашивает не тот движок, которым владеет текущий
   * режим. Готовое сообщение на русском — его и показываем.
   */
  api_mismatch?: string;
  /** Движок: telemt или mtdd; пусто, если режим не прочитан (считаем telemt). */
  engine_kind?: string;
  api_expected_port?: number;
  api_enabled?: boolean;
  operation: MtproxylOperation;
}

export interface IpBlockStatus {
  enabled: boolean;
  action: string;
  rules_active: boolean;
  count: number;
  hits_total: number;
  entries: string[];
  comments?: Record<string, string>;
}

export interface IpBlockHit {
  entry: string;
  packets: number;
  bytes: number;
  first: string;
  last: string;
}

const MTPROXYL_BASE = `${BASE}/api/mtproxyl`;

/** Ответ `mtproxyl update --check`: что стоит и что опубликовано. */
export interface MtproxylUpdateInfo {
  current: string;
  latest: string;
  update_available: boolean;
  /** Ветка, из которой приходят обновления: main у релизной установки. */
  branch?: string;
  release_url?: string;
  /** Проверка не удалась (github недоступен) — версия при этом известна. */
  error?: string;
  checked_at?: string;
}

/** Ответ `mtproxyl engine versions`: чем движок носится и что доступно. */
export interface MtproxylEngineRelease {
  version?: string;
  tag: string;
  name: string;
  date: string;
}

export interface MtproxylEngineVersions {
  current_version?: string;
  docker_available?: boolean;
  /** docker или binary. */
  backend: string;
  current: string;
  binary: boolean;
  /** Версии на диске — к ним откатываются без сети. */
  local: string[];
  releases: MtproxylEngineRelease[];
  /** Цель реаниматора: меняется только её бинарник, конфиг цели не трогается. */
  target?: boolean;
  /** false — цель в Docker или без telemt.service; причина в reason. */
  supported?: boolean;
  reason?: string;
  bin_path?: string;
  config_path?: string;
  /** Имя службы бинарного движка и как оно выбрано (MTProxyL 1.7.1+). */
  service?: string;
  service_naming?: 'random' | 'standard';
}

/** Перезапуск движка при падении DC: настройки и что уже случилось. */
export interface MtproxylDCAutoRestart {
  enabled: boolean;
  threshold: number;
  cooldown_min: number;
  /** Текущая пауза: охлаждение, удвоенное за перезапуски без толку. */
  pause_min: number;
  restarts: number;
  /** Unix-время, 0 — перезапусков не было. */
  last_restart_at: number;
  last_restart_coverage: number | null;
  checked_at: number;
  result: string;
}

/** Ответ `mtproxyl dc status --json`; панели нужна только часть. */
export interface MtproxylDCStatus {
  available: boolean;
  coverage_pct?: number;
  auto_restart?: MtproxylDCAutoRestart;
}

export interface MtproxylEngineCleanup {
  candidates: { reference: string; id: string; size: string }[];
}

/** Ответ `mtproxyl stats --json`: что накоплено на диске. */
export interface MtproxylStats {
  mode: string;
  traffic: { users: number; orphans: number; in_bytes: number; out_bytes: number };
  ips: { records: number; orphans: number };
}

export type MtproxylStatsScope = 'all' | 'traffic' | 'ips' | 'orphans' | 'user';

/** Медиа-лимиты mtdd: скорость в кбит/с, 0 — без лимита. */
export interface MtddMediaDirection {
  user_kbps: number;
  total_kbps: number;
  burst_kib: number;
  dcs: number[];
}

export interface MtddMediaLimits {
  available: boolean;
  user_kbps: number;
  total_kbps: number;
  download?: MtddMediaDirection;
  upload?: MtddMediaDirection;
}

export interface MtddMediaDirectionInput {
  user_mbps: number;
  total_mbps: number;
  burst_kib: number;
  dcs: number[];
}

export interface MtddMediaLimitsInput {
  download?: MtddMediaDirectionInput;
  upload?: MtddMediaDirectionInput;
  clear?: boolean;
}

/** Уникальные IP mtdd: seen — прошли рукопожатие, active — передали ≥ min_bytes. */
export interface MtddIpPeriod { seen: number; active: number; started_at: number | null }
export interface MtddIpStats {
  available: boolean;
  online: { seen: number; active: number };
  hour: MtddIpPeriod;
  day: MtddIpPeriod;
  week: MtddIpPeriod;
  min_bytes: number | null;
  collection_started_at: number | null;
  relative_error: number | null;
  persistent: boolean;
  timezone: string;
}

/** Строка таблицы /v1/suspects mtdd. */
export interface MtddSuspect {
  ip: string;
  score: number;
  matches: number;
  hits: number;
  last_seen: string;
  signals?: Record<string, number>;
  platform?: string;
  user?: string | null;
  watched?: boolean;
  shadow_banned?: boolean;
  real_client?: boolean;
  syn?: { layout?: string };
}

/** `suspects status --json`: учёт, пороги, уже заблокированные и таблица. */
export interface MtddSuspectsStatus {
  available: boolean;
  error: string;
  enabled: boolean;
  fingerprint: boolean;
  ban_score: number;
  watch_score: number;
  proxy_protocol: boolean;
  blocked: number;
  ipblock_enabled: boolean;
  total: number;
  watched: number;
  shadow_banned: number;
  by_matches: Record<string, number>;
  suspects: MtddSuspect[];
  revoked?: MtddRevokedStats;
}

export interface MtddRevokedEntry {
  name: string;
  reason: 'deleted' | 'rotated' | 'disabled' | string;
  revision: number;
  attempts: number;
  last_attempt_at: string;
  revoked_at: string | null;
}

export interface MtddRevokedStats {
  available: boolean;
  attempts_total: Record<string, number>;
  total: number;
  secrets: MtddRevokedEntry[];
}

export type MtddSuspectsAction =
  | { action: 'on' | 'off' | 'unblock' }
  | { action: 'ban' | 'block'; score: number };

/** Маршрут поверх таблицы upstream: свой AWG или WARP. */
export interface UpstreamOverlay {
  kind: string;
  enabled: boolean;
  title: string;
  detail: string;
}

export interface VlessLink {
  id: string;
  name: string;
  source: 'manual' | 'sub' | string;
  host: string;
  port: number;
  security: string;
  transport: string;
  encryption: string;
  active: boolean;
}

export interface VlessStatus {
  dante_port?: number;
  enabled: boolean;
  service: string;
  core_version: string;
  socks_port: number;
  active: VlessLink | null;
  links: VlessLink[];
  links_count: number;
  subscription: boolean;
  watchdog: boolean;
  hwid: string;
  hwid_enabled: boolean;
  sub_ua: string;
  sub_notice: string;
  me_state: 'enabled' | 'disabled' | 'direct' | string;
}

export interface VlessConfig {
  full?: Record<string, unknown>;
  revision: string;
  enabled: boolean;
  config: Record<string, unknown>;
}

export interface VlessTest {
  exit_ip: string;
  telegram: string;
  dc: string;
  error?: string;
  debug?: string;
  ok: boolean;
}

/** VLESS (Xray-core): ссылки, подписка, проверка и обновление ядра. */
export const vlessApi = {
  config: () => request<VlessConfig>(MTPROXYL_BASE, '/vless/config'),
  checkConfig: (revision: string, config: VlessConfig['config']) =>
    request<{checked: boolean}>(MTPROXYL_BASE, '/vless/config/check', {
      method: 'POST', body: JSON.stringify({ revision, config }),
    }),
  writeConfig: (revision: string, config: VlessConfig['config']) =>
    request<VlessConfig>(MTPROXYL_BASE, '/vless/config', {
      method: 'PUT', body: JSON.stringify({ revision, config }),
    }),
  dante: (port: number) => request<{ output: string }>(MTPROXYL_BASE, '/vless/dante', {
    method: 'POST',
    body: JSON.stringify({ port }),
  }),
  status: async () => {
    const read = () => request<VlessStatus>(MTPROXYL_BASE, '/vless');
    try {
      return await read();
    } catch (error) {
      if (!(error instanceof TypeError)) throw error;
      await new Promise((resolve) => window.setTimeout(resolve, 1200));
      try {
        return await read();
      } catch (retryError) {
        if (!(retryError instanceof TypeError)) throw retryError;
        throw new Error('Нет связи с панелью при загрузке VLESS. Повторим запрос автоматически.');
      }
    }
  },
  on: (force = false, allowDisableME = false) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/vless/on', {
      method: 'POST',
      body: JSON.stringify({ force, allow_disable_me: allowDisableME }),
    }),
  off: () => request<MtproxylOperation>(MTPROXYL_BASE, '/vless/off', { method: 'POST' }),
  test: () => request<VlessTest>(MTPROXYL_BASE, '/vless/test'),
  addLink: (uri: string, name: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/vless/links', {
      method: 'POST',
      body: JSON.stringify({ uri, name }),
    }),
  useLink: (id: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/vless/links/${encodeURIComponent(id)}/use`, {
      method: 'POST',
    }),
  removeLink: (id: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/vless/links/${encodeURIComponent(id)}`, {
      method: 'DELETE',
    }),
  subSet: (url: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/vless/sub', {
      method: 'POST',
      body: JSON.stringify({ url }),
    }),
  hwid: (action: 'regen' | 'on' | 'off') =>
    request<{ output: string }>(MTPROXYL_BASE, '/vless/hwid', {
      method: 'POST',
      body: JSON.stringify({ action }),
    }),
  subUA: (ua: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/vless/sub/ua', {
      method: 'POST',
      body: JSON.stringify({ ua }),
    }),
  subRefresh: () =>
    request<{ output: string }>(MTPROXYL_BASE, '/vless/sub/refresh', { method: 'POST' }),
  subOff: () => request<{ output: string }>(MTPROXYL_BASE, '/vless/sub', { method: 'DELETE' }),
  update: () => request<{ output: string }>(MTPROXYL_BASE, '/vless/update', { method: 'POST' }),
  rollback: () => request<{ output: string }>(MTPROXYL_BASE, '/vless/rollback', { method: 'POST' }),
  recover: () => request<MtproxylOperation>(MTPROXYL_BASE, '/vless/recover', { method: 'POST' }),
};

/** mtdd: временная подмена рекламного тега и журнал изменений движка. */
export const mtddApi = {
  adTag: () => request<{ override: boolean; ad_tag: string | null }>(MTPROXYL_BASE, '/mtdd/ad-tag'),
  setAdTag: (adTag: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/mtdd/ad-tag', {
      method: 'POST',
      body: JSON.stringify({ ad_tag: adTag }),
    }),
  resetAdTag: () =>
    request<{ output: string }>(MTPROXYL_BASE, '/mtdd/ad-tag', { method: 'DELETE' }),
  events: (limit = 50, signal?: AbortSignal) =>
    request<MtddEventsDoc>(MTPROXYL_BASE, `/mtdd/events?limit=${limit}`, { signal }),
};

export interface MtddEvent {
  id: number;
  at: string;
  action: string;
  user?: string;
  source?: string;
  revision?: number;
  request_id?: number;
  applied?: boolean;
  fields?: string[];
}

export interface MtddEventsDoc {
  events: MtddEvent[];
  next_after?: number;
  oldest_id?: number;
  capacity?: number;
}

export interface DoctorReport {
  version: string;
  checked_at: string;
  checks: {group: string; status: "ok" | "warn" | "error" | "info" | "skip"; title: string; detail: string; hint: string}[];
}

export const mtproxylApi = {
  buildInstall: (fields: Record<string, string>, signal: AbortSignal) =>
    send<{ command: string; notes: string[] }>(MTPROXYL_BASE, "/builder", {
      method: "POST", body: JSON.stringify(fields), signal,
    }),
  doctor: (signal: AbortSignal) => request<DoctorReport>(MTPROXYL_BASE, "/doctor", { signal, cache: "no-store" }),
  status: (signal?: AbortSignal, details = false) =>
    request<MtproxylAvailability>(MTPROXYL_BASE, details ? '/status?include=mode' : '/status', { signal }),

  getMtddSuspects: () => request<MtddSuspectsStatus>(MTPROXYL_BASE, '/mtdd/suspects'),
  mtddSuspects: (a: MtddSuspectsAction) =>
    request<{ output: string }>(MTPROXYL_BASE, '/mtdd/suspects', {
      method: 'POST',
      body: JSON.stringify(a),
    }),

  getMtddIps: () => request<MtddIpStats>(MTPROXYL_BASE, '/mtdd/ips'),

  getMedia: () => request<MtddMediaLimits>(MTPROXYL_BASE, '/media'),
  /** Расширенные медиа-лимиты mtdd (download/upload, burst, dcs). */
  setMedia: (payload: MtddMediaLimitsInput) =>
    request<{ output: string }>(MTPROXYL_BASE, '/media', {
      method: 'POST',
      body: JSON.stringify(payload),
    }),

  // Проверка ходит на github и запускает скрипт под sudo, поэтому ответ
  // кэшируется на сервере; refresh — это кнопка «Проверить».
  update: (refresh = false) =>
    request<MtproxylUpdateInfo>(MTPROXYL_BASE, `/update${refresh ? '?refresh=1' : ''}`),
  applyUpdate: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/update/apply', { method: 'POST' }),

  webTLS: (cert: string, key: string, off = false) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/web/tls', {method:'POST', body:JSON.stringify({cert,key,off})}),
  engineKindPlan: (kind: 'mtdd' | 'telemt') =>
    request<{ from: string; to: string; mtdd_channel?: string; blockers: string[]; changes: string[] }>(MTPROXYL_BASE, `/engine/kind/plan?kind=${kind}`),
  engineKindSwitch: (kind: 'mtdd' | 'telemt', mtdd_channel?: string) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/engine/kind', { method: 'POST', body: JSON.stringify({kind, mtdd_channel, confirm: true}) }),
  engineVersions: () =>
    request<MtproxylEngineVersions>(MTPROXYL_BASE, '/engine/versions'),
  engineCleanupPreview: () => request<MtproxylEngineCleanup>(MTPROXYL_BASE, '/engine/cleanup'),
  engineCleanup: () => request<MtproxylOperation>(MTPROXYL_BASE, '/engine/cleanup', {
    method: 'POST', body: JSON.stringify({ confirm: true }),
  }),
  engineUpdate: (tag: string) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/engine/update', {
      method: 'POST',
      body: JSON.stringify({ tag }),
    }),
  // Пустой tag — «на предыдущую»: у бинарного движка другой формы нет.
  engineRollback: (tag = '') =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/engine/rollback', {
      method: 'POST',
      body: JSON.stringify({ tag }),
    }),

  /** random — новое случайное имя службы движка, standard — mtproxyl-telemt. */
  engineServiceName: (naming: 'random' | 'standard') =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/engine/service-name', {
      method: 'POST',
      body: JSON.stringify({ naming }),
    }),

  dcStatus: () => request<MtproxylDCStatus>(MTPROXYL_BASE, '/dc'),

  stats: (signal?: AbortSignal) => request<MtproxylStats>(MTPROXYL_BASE, '/stats', { signal }),
  statsReset: (scope: MtproxylStatsScope, label = '') =>
    request<{ output: string }>(MTPROXYL_BASE, '/stats/reset', {
      method: 'POST',
      body: JSON.stringify({ scope, label }),
    }),

  // Слот операции общий и переживает перезагрузку страницы, поэтому закрытие
  // окна с логом приходится подтверждать на сервере — иначе тот же лог
  // возвращается при следующем открытии панели.
  dismissOperation: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/operation/dismiss', { method: 'POST' }),

  getMode: (signal?: AbortSignal) => request<MtproxylModeStatus>(MTPROXYL_BASE, '/mode', { signal }),
  // container обязателен при переходе в реаниматор: без него CLI выберет
  // умолчание и удалит контейнер, а это решение пользователя.
  switchMode: (mode: MtproxylMode, container?: ContainerDisposition) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/mode', {
      method: 'POST',
      body: JSON.stringify({ mode, container }),
    }),

  proxyAction: (action: ProxyAction) =>
    request<MtproxylOperation>(MTPROXYL_BASE, `/proxy/${action}`, { method: 'POST' }),

  selfmask: (signal?: AbortSignal) => request<SelfmaskStatus>(MTPROXYL_BASE, '/selfmask', { signal }),
  selfmaskParams: (signal?: AbortSignal) => request<SelfmaskParam[]>(MTPROXYL_BASE, '/selfmask/params', { signal }),
  setSelfmaskParam: (key: string, value: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/selfmask/params', {
      method: 'POST',
      body: JSON.stringify({ key, value }),
    }),
  selfmaskApply: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/selfmask/apply', { method: 'POST' }),
  selfmaskVerify: () =>
    request<{ output: string }>(MTPROXYL_BASE, '/selfmask/verify', { method: 'POST' }),
  selfmaskDisable: () =>
    request<{ output: string }>(MTPROXYL_BASE, '/selfmask/disable', { method: 'POST' }),
  selfmaskNginxConfig: () =>
    request<{ content: string }>(MTPROXYL_BASE, '/selfmask/nginx-config'),
  writeSelfmaskNginxConfig: (content: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/selfmask/nginx-config', {
      method: 'PUT',
      body: JSON.stringify({ content }),
    }),
  toggleSelfmaskNginxConfig: (enabled: boolean) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/selfmask/nginx-config/toggle', {
      method: 'POST',
      body: JSON.stringify({ enabled }),
    }),
  /** Переписать свой конфиг держателя актуальным сгенерированным (.bak рядом). */
  resetSelfmaskNginxConfig: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/selfmask/nginx-config/reset', { method: 'POST' }),
  testSelfmaskNginxConfig: () =>
    request<{ output: string }>(MTPROXYL_BASE, '/selfmask/nginx-config/test', { method: 'POST' }),

  web: (signal?: AbortSignal) => request<WebStatus>(MTPROXYL_BASE, '/web', { signal }),
  webParams: (signal?: AbortSignal) => request<WebParam[]>(MTPROXYL_BASE, '/web/params', { signal }),
  setWebParam: (key: string, value: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/web/params', {
      method: 'POST',
      body: JSON.stringify({ key, value }),
    }),
  webEnable: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/web/enable', { method: 'POST' }),
  webDisable: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/web/disable', { method: 'POST' }),
  webDirect: (action: 'on' | 'off') =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/web/direct', {
      method: 'POST',
      body: JSON.stringify({ action }),
    }),
  webMode: (mode: 'web' | 'combined') =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/web/mode', {
      method: 'POST',
      body: JSON.stringify({ mode }),
    }),
  webLinks: () => request<{ output: string }>(MTPROXYL_BASE, '/web/links'),
  webHAProxyConfig: () => request<{ output: string }>(MTPROXYL_BASE, '/web/haproxy-config'),
  // Профиль WEB движок сам не заводит: пользователь, созданный через его
  // /v1/users, попадает только в [access.users] и остаётся без WEB-ссылки.
  webSync: () =>
    request<{ output: string }>(MTPROXYL_BASE, '/web/sync', { method: 'POST' }),

  certs: (refresh = false) =>
    request<{ supported: boolean; status?: CertsStatus }>(
      MTPROXYL_BASE,
      refresh ? '/certs?refresh=1' : '/certs',
      { cache: 'no-store' },
    ),
  certsCheck: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/certs/check', { method: 'POST' }),
  certsApply: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/certs/apply', { method: 'POST' }),
  certsRenew: (force = false) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/certs/renew', {
      method: 'POST',
      body: JSON.stringify({ force }),
    }),
  certsRepairRenew: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/certs/repair-renew', { method: 'POST' }),

  notifications: (refresh = false, signal?: AbortSignal) =>
    request<NotificationsResponse>(
      MTPROXYL_BASE,
      refresh ? '/notifications?refresh=1' : '/notifications',
      { cache: 'no-store', signal },
    ),
  ackNotification: (payload: {
    id?: string;
    all?: boolean;
    action: 'read' | 'unread' | 'dismiss' | 'restore';
  }) =>
    request<NotificationsResponse>(MTPROXYL_BASE, '/notifications/ack', {
      method: 'POST',
      body: JSON.stringify(payload),
    }),

  verifyBackup: (name: string, signal: AbortSignal, password: string) =>
    request<BackupCheck>(MTPROXYL_BASE, `/backups/${encodeURIComponent(name)}/verify`, {
      signal, cache: 'no-store',
      ...(password ? { method: 'POST', body: JSON.stringify({ password }) } : {}),
    }),
  backups: () => request<MtproxylBackup[]>(MTPROXYL_BASE, '/backups'),
  createBackup: (password = '') =>
    request<{ name: string }>(MTPROXYL_BASE, '/backups', {
      method: 'POST', body: password ? JSON.stringify({ password }) : undefined,
    }),
  restoreBackup: (name: string, part: string, digest: string | undefined, password: string) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/backups/restore', {
      method: 'POST',
      body: JSON.stringify(digest ? { name, part, digest, password } : { name }),
    }),
  // Plain link rather than fetch: the browser handles the file download.
  downloadUrl: (name: string) =>
    `${MTPROXYL_BASE}/backups/${encodeURIComponent(name)}/download`,
};

// ── MTProxyL: собственные настройки прокси ──────────────────────────────────
// Живут в settings.conf, а не в конфиге движка: в Manager тот примонтирован
// только для чтения.

export interface MtproxylSetting {
  key: string;
  validator: string;
  description: string;
  value: string;
  /** false — у текущего движка ключа нет (mtdd: настройки telemt). */
  supported?: boolean;
}

export type FrontServer = 'nginx' | 'caddy' | 'haproxy';

/** Кто держит заглушку Selfmask и публичный TLS WEB Proxy. */
export interface FrontStatus {
  server: FrontServer;
  title: string;
  source: string;
  service: string;
  active: boolean;
  custom: boolean;
  custom_file: string;
  choices: FrontServer[];
}

export const mtproxylFrontApi = {
  get: () =>
    request<{ supported: boolean; status?: FrontStatus }>(MTPROXYL_BASE, '/front'),
  set: (server: FrontServer) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/front', {
      method: 'POST',
      body: JSON.stringify({ server }),
    }),
  /** Frontend публичного WEB: держатель MTProxyL или внешний HAProxy. */
  setWebFrontend: (choice: WebFrontendChoice) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/web/frontend', {
      method: 'POST',
      body: JSON.stringify({ choice }),
    }),
};

export type WebFrontendChoice = 'nginx' | 'caddy' | 'haproxy' | 'external' | 'external-nginx';

export interface CertInfo {
  id: string;
  role: string;
  title: string;
  domain: string;
  domains: string[];
  mode: string;
  cert_path: string;
  exists: boolean;
  key_matches: boolean | null;
  san_ok: boolean;
  issuer: string;
  not_before: string;
  not_after: string;
  days_left: number | null;
  fingerprint: string;
  live_port: number;
  live_check: 'match' | 'mismatch' | 'unreachable' | 'skip';
  source_synced: boolean | null;
  status: 'ok' | 'warn' | 'urgent' | 'expired' | 'error';
  problems: string[];
}

export interface CertRenewalStatus {
  certbot_installed: boolean;
  renewal_configs: number;
  scheduler: string;
  scheduler_active: boolean;
  next_run: string;
  deploy_hook_path: string;
  deploy_hook_exists: boolean;
  deploy_hook_current: boolean;
  port80_status: 'free' | 'managed' | 'busy';
  port80_holder: string;
  letsencrypt_needed: boolean;
}

export interface CertsSummary {
  total: number;
  ok: number;
  warn: number;
  urgent: number;
  error: number;
  min_days_left: number | null;
  needs_attention: boolean;
}

export interface CertsStatus {
  certs: CertInfo[];
  renewal: CertRenewalStatus;
  summary: CertsSummary;
}

export interface NotificationItem {
  id: string;
  category: 'proxy' | 'certs' | 'availability' | 'limits' | 'update' | string;
  severity: 'error' | 'warn' | 'info';
  title: string;
  message: string;
  link?: string;
  fingerprint: string;
  read: boolean;
  dismissed: boolean;
}

export interface NotificationsResponse {
  items: NotificationItem[];
  unread: number;
  active: number;
  dismissed: number;
  max_severity: 'error' | 'warn' | 'info' | 'none';
  checked_at: string;
}

/** Внешний API управления MTProxyL (mtproxyl-api). */
export interface ControlApiStatus {
  enabled: boolean;
  active: boolean;
  installed: boolean;
  has_key: boolean;
  listen: string;
  allow: string;
  tls: 'off' | 'selfmask';
  url: string;
  version: string;
}

export const mtproxylControlApi = {
  get: () =>
    request<{ supported: boolean; status?: ControlApiStatus }>(MTPROXYL_BASE, '/api'),
  toggle: (enabled: boolean) =>
    request<{ output: string; key: string }>(MTPROXYL_BASE, '/api/toggle', {
      method: 'POST',
      body: JSON.stringify({ enabled }),
    }),
  rotateKey: () => request<{ key: string }>(MTPROXYL_BASE, '/api/key', { method: 'POST' }),
  set: (key: 'API_LISTEN' | 'API_ALLOW' | 'API_TLS', value: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/api/set', {
      method: 'POST',
      body: JSON.stringify({ key, value }),
    }),
};

export const mtproxylApiAuthApi = {
  get: () => request<{ set: boolean }>(MTPROXYL_BASE, '/api-auth'),
  set: (value: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/api-auth', {
      method: 'POST',
      body: JSON.stringify({ value }),
    }),
};

export interface Changes {
  pending: { id: string; deadline: number; kind: string } | null;
  events: {
    at: string; source: string; action: string; status: string; seconds: number; total: number;
    fields: {key: string; before: string; after: string}[];
  }[];
}
export const changesApi = {
  list: (signal: AbortSignal) => request<Changes>(MTPROXYL_BASE, '/changes', {signal, cache: 'no-store'}),
  resolve: (action: 'undo' | 'confirm', id: string) => request<boolean>(MTPROXYL_BASE, '/changes', {
    method: 'POST', body: JSON.stringify({action, id}),
  }),
};

export interface PanelAccessInfo {
  guarded?: boolean;
  installed: boolean;
  listen: string;
  port: number;
  base_path: string;
  username: string;
  selfmask_enabled: boolean;
}

export const mtproxylPanelAccessApi = {
  get: () => request<PanelAccessInfo>(MTPROXYL_BASE, '/panel-access'),
  update: (payload: {
    action: 'port' | 'path' | 'user' | 'password';
    guarded?: boolean;
    port?: number;
    base_path?: string;
    username?: string;
    password?: string;
  }) =>
    request<{ output: string }>(MTPROXYL_BASE, '/panel-access', {
      method: 'POST',
      body: JSON.stringify(payload),
    }),
};

export const mtproxylSettingsApi = {
  list: (signal?: AbortSignal) => request<MtproxylSetting[]>(MTPROXYL_BASE, '/settings', { signal }),
  set: (key: string, value: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/settings', {
      method: 'POST',
      body: JSON.stringify({ key, value }),
    }),
};

// ── MTProxyL: пользователи (секреты) ────────────────────────────────────────
// В Manager движок не может записать пользователя («Device or resource busy»),
// поэтому правим через CLI; API движка остаётся для чтения статистики.

export interface MtproxylUserIP {
  ip: string;
  first_seen: number;
  last_seen: number;
}

export interface MtproxylUser {
  label: string;
  secret: string;
  created: number;
  enabled: boolean;
  max_conns: number;
  max_ips: number;
  quota_bytes: number;
  /** "0" — бессрочно, иначе RFC3339. */
  expires: string;
  notes: string;
  ad_tag?: string;
  rate_limit_up_bps?: number | null;
  rate_limit_down_bps?: number | null;
  /** Лимит устройств mtdd (Manager); 0 — без лимита или не mtdd. */
  max_devices?: number;
  /** Персональный FakeTLS-домен mtdd; пусто — общий. */
  tls_domain?: string;
  /** Пользователь-ловушка mtdd. */
  canary?: boolean;
  /** 0, если источник не разделяет направления — тогда актуален total_bytes. */
  total_in: number;
  total_out: number;
  /** Накопленное с первого опроса, переживает перезапуск цели/движка. */
  total_bytes: number;
  /** История IP: копится, пока «активные»/«недавние» списки движка живут только сессию. */
  ip_history: MtproxylUserIP[];
}

export interface MtproxylUserLimits {
  max_conns?: number;
  max_ips?: number;
  quota_bytes?: number;
  /** "0" | "never" | "ГГГГ-ММ-ДД"; поле не передано — не менять. */
  expires?: string;
}

export const mtproxylUsersApi = {
  list: (signal?: AbortSignal) => request<MtproxylUser[]>(MTPROXYL_BASE, '/users', { signal }),
  exportUrl: () => `${MTPROXYL_BASE}/users/export`,
  importFile: (body: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/users/import', {
      method: 'POST',
      body: JSON.stringify({ body }),
    }),
  create: (label: string, secret?: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/users', {
      method: 'POST',
      body: JSON.stringify({ label, secret: secret ?? '' }),
    }),
  remove: (label: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}`, {
      method: 'DELETE',
    }),
  setLimits: (label: string, limits: MtproxylUserLimits) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/limits`, {
      method: 'POST',
      body: JSON.stringify(limits),
    }),
  setAdTag: (label: string, adTag: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/adtag`, {
      method: 'POST',
      body: JSON.stringify({ ad_tag: adTag }),
    }),
  setNote: (label: string, note: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/note`, {
      method: 'POST',
      body: JSON.stringify({ note }),
    }),
  setDevices: (label: string, maxDevices: number) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/devices`, {
      method: 'POST',
      body: JSON.stringify({ max_devices: maxDevices }),
    }),
  /** Поля mtdd: домен FakeTLS и ловушка. Шлём только изменённые. */
  setMtdd: (label: string, fields: { tls_domain?: string; canary?: boolean }) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/mtdd`, {
      method: 'POST',
      body: JSON.stringify(fields),
    }),
  setRate: (label: string, upBps: number, downBps: number) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/rate`, {
      method: 'POST',
      body: JSON.stringify({ up_bps: upBps, down_bps: downBps }),
    }),
  resetQuota: (label: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/reset-quota`, {
      method: 'POST',
    }),
  toggle: (label: string, enabled: boolean) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/toggle`, {
      method: 'POST',
      body: JSON.stringify({ enabled }),
    }),
  rotate: (label: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/rotate`, {
      method: 'POST',
    }),
  rename: (label: string, to: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/users/${encodeURIComponent(label)}/rename`, {
      method: 'POST',
      body: JSON.stringify({ to }),
    }),
};

// ── MTProxyL: лимитер, Zapret2, geoblock, маршруты ──────────────────────────

export interface NftParam {
  key: string;
  validator: string;
  description: string;
  value: string;
}

export interface NftStatus {
  nft: { enabled: boolean; mode: string; service_active: boolean; port?: number; rules_active?: boolean };
  ios_fix_v1: { enabled: boolean };
  ios_fix_v2: { enabled: boolean };
  zapret2: {
    applied: boolean;
    service_active: boolean;
    profile?: 'v1' | 'v2' | 'v3' | 'v3.1' | 'v4' | 'v5' | 'v6';
    port?: number;
    instances?: { port: number; profile: string; service_active: boolean }[];
    v2_win?: string;
    v2_len?: string;
    v2_release_at?: string;
    /** Нет у скрипта до 1.8.9. */
    ios?: 'bypass' | 'exclude' | 'split' | 'normal';
    ios_bypass_supported?: boolean;
    ios_mss?: string;
    /** Прежние имена, скрипт до 1.8.9. */
    v2_ios?: boolean;
    v2_ios_mss?: string;
    /** Параметры профиля v3; нет у скрипта до 1.8.9. */
    v3_hold?: string;
    v3_total?: string;
    v3_chop?: string;
    v3_other_fragment?: 'on' | 'off';
    v31_hold?: string;
    v31_total?: string;
    v31_seg?: string;
    v31_chop?: string;
    v31_sh_limit?: string;
    v31_other_fragment?: 'on' | 'off';
    v31_nots?: 'badsum' | 'badack' | 'badseq' | 'datanoack' | 'chop';
    v31_shortch?: string;
    v31_in_bytes?: string;
    v31_out_bytes?: string;
    v31_fb?: string;
    v31_fb_fail?: string;
    v31_fb_stall?: string;
    v31_fb_grace?: string;
    v31_fb_fwin?: string;
    v31_fb_ttl?: string;
    v31_fb_burst?: string;
    v31_fb_bwin?: string;
    v31_fb_win?: string;
    v31_fb_mid?: string;
    v31_fb_bmid?: string;
    v31_fb_reset?: string;
    v4_win?: string;
    v4_ack_win?: string;
    v4_split?: string;
    v4_release?: string;
    v4_total_min?: string;
    v4_total_max?: string;
    v4_in_bytes?: string;
    v4_out_bytes?: string;
    v6_supported?: boolean;
    v5_burst?: string;
    v5_burst_window?: string;
    v5_window?: string;
    v5_idle_reset_mid?: string;
    v5_burst_mid?: string;
    v5_idle_reset?: string;
    v5_sh_chop?: string;
    v5_sh_limit?: string;
    v5_other_fragment?: 'on' | 'off';
    v5_in_bytes?: string;
    v5_out_bytes?: string;

  };
  meko_opt: { applied: boolean };
  /** Нет у MTProxyL до 1.7.8. */
  server_ips?: NftServerIPs;
  params: NftParam[];
}

/** `mtproxyl ips --json`: выбранные публичные адреса и охват правил. */
export interface NftServerIPs {
  /** "" — один адрес, как раньше; "all" — все с интерфейсов; иначе список. */
  server_ips: string;
  selected: string[];
  detected: string[];
  listen_port: number;
  nft: string;
  zapret2: string;
  /** CUSTOM_IP; пусто — адрес определяется сам. */
  links_host: string;
}

export type NftAction =
  | 'apply' | 'remove' | 'service' | 'smart' | 'smart-dec2026'
  | 'ios1' | 'ios1-off' | 'ios2' | 'ios2-off'
  | 'zapret2' | 'zapret2-start' | 'zapret2-stop' | 'zapret2-rm' | 'zapret2-wscale'
  | 'drop';

export type Zapret2Change =
  | {
      action: 'v3.1';
      hold: number;
      total: number;
      seg: number;
      chop: number;
      sh_limit: number;
      other_fragment: 'on' | 'off';
      nots: 'badsum' | 'badack' | 'badseq' | 'datanoack' | 'chop';
      shortch: number;
      in_bytes: number;
      out_bytes: number;
      fb: 0 | 1;
      fb_fail: number;
      fb_stall: number;
      fb_grace: number;
      fb_fwin: number;
      fb_ttl: number;
      fb_burst: number;
      fb_bwin: number;
      fb_win: number;
      fb_mid: number;
      fb_bmid: number;
      fb_reset: number;
    }
  | { action: 'v4'; win: number; ack_win: number; len: number; release_at: number; in_bytes: number; out_bytes: number; total_min: number; total_max: number }
  | { action: 'v5'; burst: number; burst_window: number; window: number; idle_reset_mid: number; burst_mid: number; idle_reset: number; sh_chop: number; sh_limit: number; other_fragment: 'on' | 'off'; in_bytes: number; out_bytes: number }
  | { action: 'profile'; profile: 'v1' | 'v2' | 'v3' | 'v3.1' | 'v4' | 'v5' | 'v6' }
  | { action: 'instance-add'; port: number; profile: NonNullable<NftStatus['zapret2']['profile']> }
  | { action: 'instance-start' | 'instance-stop' | 'instance-remove'; port: number }
  | { action: 'settings'; win: number; len: number; release_at: number }
  | { action: 'ios'; ios: NonNullable<NftStatus['zapret2']['ios']> | 'on' | 'off'; mss: number }
  | { action: 'v3'; hold: number; total: number; chop: number; other_fragment?: NftStatus['zapret2']['v3_other_fragment'] }
  | { action: 'add' | 'remove'; entry: string };

export interface Upstream {
  name: string;
  type: string;
  address: string;
  user: string;
  has_password: boolean;
  weight: number;
  iface: string;
  /** Теги маршрута через запятую; пусто — маршрут для запросов без scope. */
  scopes: string;
  enabled: boolean;
}

export interface UpstreamSpec {
  name: string;
  type: string;
  /** host:port для socks4/socks5, ss://-URL для shadowsocks. */
  address: string;
  user: string;
  password: string;
  weight: number;
  iface: string;
  scopes: string;
}

export interface TrafficUser {
  user: string;
  /** Осмысленны только при directional; иначе весь объём лежит в total. */
  in: number;
  out: number;
  total: number;
  session_in: number;
  session_out: number;
  connections: number;
  unique_ips: number;
  enabled: boolean;
  /** Сводная строка по пользователям, которых больше нет. */
  deleted?: boolean;
}

export interface TrafficReport {
  mode: 'manager' | 'reanimator';
  /** db — своя база менеджера, metrics/api — счётчики цели, none — нет данных. */
  source: 'db' | 'metrics' | 'api' | 'none';
  /** Разделён ли трафик на входящий и исходящий. */
  directional: boolean;
  /** Переживают ли числа перезапуск движка. */
  persistent: boolean;
  error?: string;
  totals: {
    in: number;
    out: number;
    total: number;
    session_in: number;
    session_out: number;
    connections: number;
    unique_ips: number;
  };
  users: TrafficUser[];
}

export interface ShapingConfig {
  enabled: boolean;
  mode: 'manual' | 'fixed' | 'dynamic';
  channel_mbps: number;
  reserve_percent: number;
  expected_users: number;
  manual_total_mbps: number;
  manual_ip_mbps: number;
  profile_exempt: string[];
  ip_exempt: string[];
}

export interface ShapingStatus {
  config: ShapingConfig;
  available_profiles?: string[];
  state: { active_ips?: number; last_update_epoch?: number; last_sample_epoch?: number; last_error?: string | null };
  rates: { total_bps: number; ip_bps: number; denominator: number | null };
  tc_active: boolean;
  tracked_ips: number;
  interface: string;
}

export const mtproxylNetApi = {
  traffic: (signal?: AbortSignal) => request<TrafficReport>(MTPROXYL_BASE, '/traffic', { signal }),
  shaping: (signal?: AbortSignal) => request<ShapingStatus>(MTPROXYL_BASE, '/shaping', { signal }),
  setShaping: (config: ShapingConfig) => request<{ output: string }>(MTPROXYL_BASE, '/shaping', {
    method: 'POST', body: JSON.stringify(config),
  }),
  nft: () => request<NftStatus>(MTPROXYL_BASE, '/nft'),
  setNftParam: (key: string, value: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/nft/params', {
      method: 'POST',
      body: JSON.stringify({ key, value }),
    }),
  nftAction: (action: NftAction) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/nft/action', {
      method: 'POST',
      body: JSON.stringify({ action }),
    }),
  nftPreset: (preset: 'classic' | 'smart' | 'smart_dec2026') =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/nft/preset', {
      method: 'POST',
      body: JSON.stringify({ preset }),
    }),
  zapret2Exclusions: () => request<string[]>(MTPROXYL_BASE, '/nft/zapret2/exclusions'),
  changeZapret2: (change: Zapret2Change) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/nft/zapret2', {
      method: 'POST',
      body: JSON.stringify(change),
    }),

  ipblock: () => request<IpBlockStatus>(MTPROXYL_BASE, '/ipblock'),
  ipblockHits: () => request<{ hits: IpBlockHit[] }>(MTPROXYL_BASE, '/ipblock/hits'),
  ipblockAdd: (entry: string, comment: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/ipblock', {
      method: 'POST',
      body: JSON.stringify({ entry, comment }),
    }),
  ipblockRemove: (entry: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/ipblock?entry=${encodeURIComponent(entry)}`, {
      method: 'DELETE',
    }),
  ipblockState: (body: { enabled?: boolean; action?: string }) =>
    request<{ output: string }>(MTPROXYL_BASE, '/ipblock/state', {
      method: 'POST',
      body: JSON.stringify(body),
    }),
  ipblockImport: (body: string, mode: 'replace' | 'append') =>
    request<{ output: string }>(MTPROXYL_BASE, '/ipblock/import', {
      method: 'POST',
      body: JSON.stringify({ body, mode }),
    }),
  ipblockExportUrl: () => `${MTPROXYL_BASE}/ipblock/export`,

  geoblock: () => request<GeoblockStatus>(MTPROXYL_BASE, '/geoblock'),
  geoblockAdd: (country: string) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/geoblock', {
      method: 'POST',
      body: JSON.stringify({ country }),
    }),
  geoblockRemove: (country: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/geoblock/${encodeURIComponent(country)}`, {
      method: 'DELETE',
    }),
  geoblockMode: (mode: 'blacklist' | 'whitelist') =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/geoblock/mode', {
      method: 'PUT',
      body: JSON.stringify({ mode }),
    }),
  geoblockReapply: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/geoblock/reapply', {
      method: 'POST',
    }),

  upstreams: () => request<Upstream[]>(MTPROXYL_BASE, '/upstreams'),
  upstreamOverlay: () => request<UpstreamOverlay[]>(MTPROXYL_BASE, '/upstreams/overlay'),
  upstreamAdd: (spec: UpstreamSpec) =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/upstreams?async=1', {
      method: 'POST',
      body: JSON.stringify(spec),
    }),
  upstreamRemove: (name: string) =>
    request<MtproxylOperation>(MTPROXYL_BASE, `/upstreams/${encodeURIComponent(name)}?async=1`, {
      method: 'DELETE',
    }),
  upstreamToggle: (name: string, enabled: boolean) =>
    request<MtproxylOperation>(MTPROXYL_BASE, `/upstreams/${encodeURIComponent(name)}/toggle?async=1`, {
      method: 'POST',
      body: JSON.stringify({ enabled }),
    }),
  upstreamTest: (name: string) =>
    request<{ output: string }>(MTPROXYL_BASE, `/upstreams/${encodeURIComponent(name)}/test`, {
      method: 'POST',
    }),
};

// ── MTProxyL: экспертный режим ──────────────────────────────────────────────

export interface ExpertParam {
  managed?: boolean;
  current?: string;
  section: string;
  key: string;
  type: string;
  default: string;
  hot_reload: boolean;
  validator: string;
  hint: string;
  description: string;
  override: string;
  has_override: boolean;
}

export interface SuperExpertStatus {
  enabled: boolean;
  active: boolean;
  file: string;
  file_exists: boolean;
  size: number;
  mtime: number;
}

export const mtproxylExpertApi = {
  catalog: () => request<ExpertParam[]>(MTPROXYL_BASE, '/expert'),
  set: (section: string, key: string, value: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/expert', {
      method: 'POST',
      body: JSON.stringify({ section, key, value }),
    }),
  clear: (section: string, key: string) =>
    request<{ output: string }>(
      MTPROXYL_BASE,
      `/expert/${encodeURIComponent(section)}/${encodeURIComponent(key)}`,
      { method: 'DELETE' },
    ),
  // Правки сохраняются без пересборки конфига, применение — одним вызовом
  // на всю пачку.
  apply: () => request<{ output: string }>(MTPROXYL_BASE, '/expert/apply', { method: 'POST' }),

  superExpert: () => request<SuperExpertStatus>(MTPROXYL_BASE, '/superexpert'),
  superExpertConfig: () => request<{ content: string }>(MTPROXYL_BASE, '/superexpert/config'),
  saveSuperExpertConfig: (content: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/superexpert/config', {
      method: 'PUT',
      body: JSON.stringify({ content }),
    }),
  toggleSuperExpert: (enabled: boolean) =>
    request<{ output: string }>(MTPROXYL_BASE, '/superexpert/toggle', {
      method: 'POST',
      body: JSON.stringify({ enabled }),
    }),
};

/**
 * PQ-проверка домена. Пустой домен означает текущий SNI.
 *
 * censorcheck из меню MTProxyL сюда намеренно не перенесён: он запускает
 * сторонний скрипт, скачанный из сети, и делать это по нажатию кнопки в
 * вебе не стоит — команда остаётся в CLI.
 */
export interface GeoIPStatus {
  city_installed: boolean;
  asn_installed: boolean;
  dir: string;
}

export const mtproxylAddonsApi = {
  pqCheck: (domain: string) =>
    request<{ output: string }>(MTPROXYL_BASE, '/pq-check', {
      method: 'POST',
      body: JSON.stringify({ domain }),
    }),
  /** Поставить PQ OpenSSL, когда системного не хватает. Долгая — операция. */
  pqInstall: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/pq-install', { method: 'POST' }),
  /**
   * Не зависит от режима manager/reanimator: база GeoIP живёт в
   * общесистемном каталоге, а не в конфиге цели или менеджера.
   */
  geoipStatus: () => request<GeoIPStatus>(MTPROXYL_BASE, '/geoip-status'),
  /** Скачивает GeoLite2-City/-ASN с зеркала P3TERX. Долгая — операция. */
  geoipInstall: () =>
    request<MtproxylOperation>(MTPROXYL_BASE, '/geoip-install', { method: 'POST' }),
};

// ── Доступность из России ───────────────────────────────────────────────────
// Проверка снаружи, с зондов на домашних сетях: фильтрация применяется к
// абонентскому трафику. HTTPS HEAD на порт прокси с fake SNI, успех —
// полученный TLS-сертификат.

export type AvailabilityLevel = 'green' | 'yellow' | 'red';

export interface AvailabilityTLSInfo {
  authorized: boolean;
  createdAt: string;
  expiresAt: string;
  issuer: { C: string; O: string; CN: string };
  subject: { CN: string; alt: string };
}

export interface AvailabilityProbe {
  city: string;
  country: string;
  region: string;
  continent: string;
  asn: number;
  network: string;
  tags: string[];
  status: string;
  /** Зонд получил TLS-сертификат — прокси для него доступен. */
  tls_success: boolean;
  tls_info?: AvailabilityTLSInfo | null;
  http_status_code?: number;
  raw_output: string;
  error?: string;
}

export interface AvailabilityResult {
  percentage: number;
  level: AvailabilityLevel;
  total_probes: number;
  success_probes: number;
  /** Что именно проверяли: адрес, порт и SNI. */
  target: string;
  measurement_id: string;
  checked_at: string;
  probes?: AvailabilityProbe[];
  error?: string;
}

/** Короткая точка истории: без тяжёлого списка отдельных зондов. */
export type AvailabilityHistoryPoint = Omit<AvailabilityResult, 'probes'>;

export interface AvailabilityHistoryResponse {
  /** Текущий предел хранения в MTProxyL. */
  limit: number;
  points: AvailabilityHistoryPoint[];
}

/** Часовая квота Globalping: один зонд — один кредит. */
export interface AvailabilityQuota {
  budget: number;
  spent: number;
  remaining: number;
  reset_in_seconds: number;
  has_token: boolean;
}

/** Расписание проверок — то, что оператор задал в MTProxyL. */
export interface AvailabilitySchedule {
  socks?: string;
  /** Идут ли проверки по расписанию. Кнопка «Проверить сейчас» работает всегда. */
  auto_check?: boolean;
  /** Живёт ли systemd-таймер: автопроверка включена, а таймер мог не встать. */
  timer_active?: boolean;
  /** Период автопроверки, минут. */
  interval?: number;
  /** Сколько зондов опрашивается за проверку (кредит за зонд). */
  probes?: number;
  /** Порог доступности для уведомления в телеграм-боте, %. */
  threshold?: number;
  /** Сколько последних проверок хранит MTProxyL. */
  history_limit?: number;
  /** Время следующей проверки, RFC3339. Пусто, если таймер не запущен. */
  next_run?: string;
}

export interface AvailabilityStatusResponse extends AvailabilitySchedule {
  enabled: boolean;
  status?: AvailabilityResult | null;
  quota?: AvailabilityQuota;
  message?: string;
}

export interface AvailabilityDetailsResponse extends AvailabilitySchedule {
  enabled: boolean;
  result?: AvailabilityResult | null;
  quota?: AvailabilityQuota;
  message?: string;
}

/** Что проверять. Пустое поле означает «определить автоматически». */
export interface AvailabilityOverride {
  host?: string;
  port?: number;
  sni?: string;
}

export interface AvailabilityTargetResponse {
  override: AvailabilityOverride;
  /** Что подставится на самом деле — переопределение плюс автоопределение. */
  resolved: { host: string; port: number; sni: string; error?: string };
}

const AVAILABILITY_BASE = `${BASE}/api/availability`;

export const availabilityApi = {
  /** Короткая сводка — для индикатора на дашборде. */
  status: (signal?: AbortSignal) => request<AvailabilityStatusResponse>(AVAILABILITY_BASE, '/status', { signal }),
  /** Полный результат со списком зондов. */
  details: (signal?: AbortSignal) => request<AvailabilityDetailsResponse>(AVAILABILITY_BASE, '/details', { signal }),
  /** Компактная история для графика. */
  history: (signal?: AbortSignal) => request<AvailabilityHistoryResponse>(AVAILABILITY_BASE, '/history', { signal }),
  /** Изменить число хранимых проверок; уменьшение применяется сразу. */
  setHistoryLimit: (limit: number) =>
    request<AvailabilityHistoryResponse>(AVAILABILITY_BASE, '/history', {
      method: 'PUT',
      body: JSON.stringify({ limit }),
    }),
  /** Проверить прямо сейчас. Сервер может отказать: каждый зонд стоит квоты. */
  check: () =>
    request<AvailabilityDetailsResponse>(AVAILABILITY_BASE, '/check', { method: 'POST' }),
  /** Текущая цель проверки и то, что определилось само. */
  target: (signal?: AbortSignal) => request<AvailabilityTargetResponse>(AVAILABILITY_BASE, '/target', { signal }),
  /** Задать цель. Пустые поля возвращают автоопределение. */
  saveTarget: (o: AvailabilityOverride) =>
    request<AvailabilityTargetResponse>(AVAILABILITY_BASE, '/target', {
      method: 'PUT',
      body: JSON.stringify(o),
    }),
  /** Сохранить токен Globalping. Пустая строка — убрать. */
  setToken: (token: string) =>
    request<{ has_token: boolean }>(AVAILABILITY_BASE, '/token', {
      method: 'PUT',
      body: JSON.stringify({ token }),
    }),
  /** Включить или выключить проверку по расписанию. */
  setAutoCheck: (enabled: boolean) =>
    request<{ auto_check: boolean }>(AVAILABILITY_BASE, '/autocheck', {
      method: 'PUT',
      body: JSON.stringify({ enabled }),
    }),
};

// ── Телеграм-бот ─────────────────────────────────────────────────────────────

export interface TgbotConfig {
  admins: number[];
  notify: Record<string, boolean>;
  intervals: Record<string, number>;
  autobackup: { enabled: boolean; time: string; send_file: boolean };
  /** Локальный SOCKS5 для похода в Telegram; пусто — напрямую. */
  proxy?: string;
  has_token: boolean;
}

export interface TgbotStatus {
  installed: boolean;
  configured: boolean;
  /** Служба запущена сейчас. */
  active: boolean;
  /** Включён автозапуск при загрузке сервера. */
  enabled: boolean;
  dir: string;
  service: string;
  config: TgbotConfig;
}

export interface TgbotStatusResponse {
  /** false — установленный MTProxyL старше бота. */
  supported: boolean;
  message?: string;
  status?: TgbotStatus;
  /** Подсказка про @BotFather — приходит с сервера, чтобы не расходилась с CLI. */
  hint?: string;
  operation?: MtproxylOperation;
}

const TGBOT_BASE = `${BASE}/api/tgbot`;

/** SOCKS5, поднятый самим MTProxyL (WARP, донор), и доходит ли он до Telegram. */
export interface TgbotSocksCandidate {
  name: string;
  url: string;
  label: string;
  works: boolean;
}

export const tgbotApi = {
  status: () => request<TgbotStatusResponse>(TGBOT_BASE, '/status'),
  logs: (lines = 100) =>
    request<{ lines: string }>(TGBOT_BASE, `/logs?lines=${lines}`),
  /** Пустой токен — переустановка поверх настроенного бота, без смены токена. */
  install: (token: string, admin: number) =>
    request<MtproxylOperation>(TGBOT_BASE, '/install', {
      method: 'POST',
      body: JSON.stringify({ token, admin }),
    }),
  service: (action: 'start' | 'stop' | 'restart' | 'update') =>
    request<{ output: string }>(TGBOT_BASE, '/service', {
      method: 'POST',
      body: JSON.stringify({ action }),
    }),
  uninstall: () =>
    request<{ output: string }>(TGBOT_BASE, '/uninstall', { method: 'POST' }),
  admin: (id: number, remove = false) =>
    request<TgbotStatusResponse>(TGBOT_BASE, '/admins', {
      method: 'POST',
      body: JSON.stringify({ id, remove }),
    }),
  proxyCandidates: () =>
    request<TgbotSocksCandidate[]>(TGBOT_BASE, '/proxy-candidates'),
  set: (key: string, value: string) =>
    request<TgbotStatusResponse>(TGBOT_BASE, '/settings', {
      method: 'PUT',
      body: JSON.stringify({ key, value }),
    }),
};

// ── Маршрут до Telegram через WARP ──────────────────────────────────────────
// Правила ставит MTProxyL, включение идёт фоновой операцией: разведка минуты.

const WARP_BASE = `${BASE}/api/warp`;

/** Куда выходим по версии самого Cloudflare. */
export interface WarpExit {
  ip: string;
  loc: string;
  colo: string;
  /** false — туннель не ответил: служба может работать, а маршрута нет. */
  confirmed: boolean;
}

export interface WarpStatus {
  mtu?: number;
  active_mtu?: number;
  watchdog_enabled?: boolean;
  active_endpoint?: string;
  active_proto?: string;
  health?: { checked_at?: number; failures?: number; last_recovery_at?: number; result?: string; error?: string };
  enabled: boolean;
  /** socks — A, iface — B, upstream — C. */
  mode: 'socks' | 'iface' | 'upstream';
  proto: string;
  endpoint: string;
  location: string;
  /** Узлы Cloudflare, исключённые из выбора (DME,LED); '' — нет. Нет поля — старый MTProxyL. */
  exclude?: string;
  installed: boolean;
  version: string;
  socks_active: boolean;
  redirect_active: boolean;
  iface_active: boolean;
  nft_applied: boolean;
  cidr_count: number;
  socks_port: number;
  redirect_port: number;
  /** Счётчик nft: сколько пакетов до Telegram ушло в туннель. */
  matched_packets: number;
  exit: WarpExit;
}

export interface WarpStatusResponse {
  /** false — установленный MTProxyL старше этой возможности. */
  supported: boolean;
  message?: string;
  status?: WarpStatus;
}

export interface WarpPreflight {
  mode: 'socks' | 'iface' | 'upstream';
  middle_proxy_enabled: boolean;
  can_disable_middle_proxy: boolean;
  owns_engine_config: boolean;
  manual_engine_config: boolean;
  default_upstreams: string[];
  can_disable_default_upstreams: boolean;
}

export interface WarpScanNode {
  tunnel_ping?: string;
  loss?: string;
  node: string;
  endpoint: string;
  ping: string;
  region: string;
  location: string;
}

export interface WarpScanResult {
  status?: 'running' | 'success' | 'empty' | 'error';
  error?: string;
  best_endpoint?: string;
  scanned_at: number;
  proto?: string;
  filter?: string;
  depth?: 'quick' | 'deep';
  nodes: WarpScanNode[];
  /** Найденные, но исключённые из выбора узлы. */
  excluded?: WarpScanNode[];
}

export interface WarpScanResponse {
  supported: boolean;
  scan?: WarpScanResult;
}

export interface WarpSettingsPatch {
  mtu?: number;
  location?: string;
  endpoint?: string;
  proto?: string;
  /** Коды узлов через запятую; '' — без исключений. */
  exclude?: string;
}

export const warpApi = {
  status: (signal?: AbortSignal) => request<WarpStatusResponse>(WARP_BASE, '/status', { signal }),
  preflight: (mode: 'socks' | 'iface' | 'upstream') =>
    request<WarpPreflight>(WARP_BASE, `/preflight?mode=${encodeURIComponent(mode)}`),
  enable: (
    mode: 'socks' | 'iface' | 'upstream',
    consent: { disableMiddleProxy?: boolean; disableDefaultUpstreams?: boolean; replace?: boolean } = {},
  ) =>
    request<MtproxylOperation>(WARP_BASE, '/enable', {
      method: 'POST',
      body: JSON.stringify({
        mode,
        allow_disable_middle_proxy: Boolean(consent.disableMiddleProxy),
        allow_disable_default_upstreams: Boolean(consent.disableDefaultUpstreams),
        replace: Boolean(consent.replace),
      }),
    }),
  disable: () => request<MtproxylOperation>(WARP_BASE, '/disable', { method: 'POST' }),
  scan: (mode?: 'socks' | 'iface' | 'upstream', deep = false) => request<MtproxylOperation>(WARP_BASE, '/scan', { method: 'POST', body: JSON.stringify({ mode, deep }) }),
  apply: () => request<MtproxylOperation>(WARP_BASE, '/apply', { method: 'POST' }),
  recover: () => request<MtproxylOperation>(WARP_BASE, '/recover', { method: 'POST' }),
  install: () => request<MtproxylOperation>(WARP_BASE, '/install', { method: 'POST' }),
  watchdog: (enabled: boolean) => request<MtproxylOperation>(WARP_BASE, enabled ? '/watchdog-on' : '/watchdog-off', { method: 'POST' }),
  lastScan: (signal?: AbortSignal) => request<WarpScanResponse>(WARP_BASE, '/scan', { signal }),
  reapply: () => request<MtproxylOperation>(WARP_BASE, '/reapply', { method: 'POST' }),
  save: (patch: WarpSettingsPatch) =>
    request<WarpStatusResponse>(WARP_BASE, '/settings', {
      method: 'PUT',
      body: JSON.stringify(patch),
    }),
};

// ── Туннель AWG до сервера-донора ──────────────────────────────────────────
// Настройка ставит пакеты на двух машинах — фоновой операцией. Пароль донора
// уходит в MTProxyL через stdin и нигде не сохраняется.
const DONOR_BASE = `${BASE}/api/donor`;

export interface DonorCheck {
  at: number;
  result: string;
  egress_ip: string;
  rtt_ms: number | null;
  error: string;
}

export interface DonorStatus {
  configured: boolean;
  /** '' — не настроен, pending — ждёт ключ донора, ready — готов. */
  stage: '' | 'pending' | 'ready';
  enabled: boolean;
  setup_mode: '' | 'auto' | 'manual';
  host: string;
  ssh_port: number;
  ssh_user: string;
  awg_port: number;
  mtu: number;
  net: string;
  iface: string;
  remote_iface: string;
  socks: string;
  awg_installed: boolean;
  tunnel_up: boolean;
  handshake_age: number | null;
  rx_bytes: number;
  tx_bytes: number;
  egress_ip: string;
  public_ip: string;
  /** Адрес, на который смотрит туннель; у домена — его текущая A-запись. */
  resolved_ip?: string;
  host_is_name?: boolean;
  ipv6: boolean;
  /** manager — свой конфиг, target — конфиг цели, manual — правится вручную. */
  engine_mode: 'manager' | 'target' | 'manual';
  engine_routed: '' | 'manager' | 'target';
  disabled_upstreams: string;
  default_upstreams: string;
  warp_enabled: boolean;
  i1_mode?: string;
  i1_value?: string;
  setup_at: number;
  check: DonorCheck;
  manual_script: boolean;
}

export interface DonorStatusResponse {
  supported: boolean;
  message?: string;
  status?: DonorStatus;
}

export interface DonorHostKey {
  fingerprint: string;
  type: string;
}

export interface DonorSetupRequest {
  host: string;
  ssh_port: number;
  user: string;
  password: string;
  awg_port: number;
  /** 0 — по умолчанию (1280). */
  mtu: number;
  host_key: string;
  allow_disable_default_upstreams: boolean;
  /** Выключить WARP или свой AWG, если включены. */
  replace?: boolean;
}

export const donorApi = {
  status: () => request<DonorStatusResponse>(DONOR_BASE, '/status'),
  hostKeys: (host: string, port: number) =>
    request<{ fingerprints: DonorHostKey[] }>(
      DONOR_BASE,
      `/hostkey?host=${encodeURIComponent(host)}&port=${port}`,
    ),
  setup: (req: DonorSetupRequest) =>
    request<MtproxylOperation>(DONOR_BASE, '/setup', { method: 'POST', body: JSON.stringify(req) }),
  manual: (host: string, awgPort: number, mtu: number) =>
    request<{ output: string; script: string }>(DONOR_BASE, '/manual', {
      method: 'POST',
      body: JSON.stringify({ host, awg_port: awgPort, mtu }),
    }),
  manualScript: () => request<{ script: string }>(DONOR_BASE, '/manual-script'),
  finish: (key: string, allowDisableDefaultUpstreams: boolean, replace = false) =>
    request<MtproxylOperation>(DONOR_BASE, '/finish', {
      method: 'POST',
      body: JSON.stringify({ key, allow_disable_default_upstreams: allowDisableDefaultUpstreams, replace }),
    }),
  check: () => request<DonorStatusResponse>(DONOR_BASE, '/check', { method: 'POST' }),
  setHost: (host: string) =>
    request<MtproxylOperation>(DONOR_BASE, '/host', { method: 'POST', body: JSON.stringify({ host }) }),
  setI1: (mode: string, value: string) =>
    request<MtproxylOperation>(DONOR_BASE, '/i1', { method: 'POST', body: JSON.stringify({ mode, value }) }),
  enable: (allowDisableDefaultUpstreams: boolean, replace = false) =>
    request<MtproxylOperation>(DONOR_BASE, '/enable', {
      method: 'POST',
      body: JSON.stringify({ allow_disable_default_upstreams: allowDisableDefaultUpstreams, replace }),
    }),
  disable: () => request<MtproxylOperation>(DONOR_BASE, '/disable', { method: 'POST' }),
  remove: (remote: boolean, password: string) =>
    request<MtproxylOperation>(DONOR_BASE, '/remove', {
      method: 'POST',
      body: JSON.stringify({ remote, password }),
    }),
};

// ── Telegram через свой AWG ───────────────────────────────────────────────
// Клиентский конфиг уходит в MTProxyL через stdin; ключи обратно не отдаются.
const AWG_BASE = `${BASE}/api/awg`;

export interface AwgConfigInfo {
  name: string;
  endpoint: string;
  endpoint_family?: 'ipv4' | 'ipv6' | 'hostname';
  address: string;
  obfuscation: boolean;
  /** «AWG 3.x», «AWG 2.0», «AWG 1.0», «WireGuard» или пусто. */
  awg_version?: string;
}

export interface AwgStatus {
  enabled: boolean;
  active: string;
  mtu: number | null;
  iface: string;
  awg_installed: boolean;
  tunnel_up: boolean;
  rules: boolean;
  handshake_age: number | null;
  rx_bytes: number;
  tx_bytes: number;
  egress_ip: string;
  ipv6: boolean;
  /** natip — ME через адрес выхода туннеля. */
  me_mode: '' | 'natip';
  me_disabled: boolean;
  engine_mode: 'manager' | 'target' | 'manual';
  engine_routed: '' | 'manager' | 'target';
  warp_enabled: boolean;
  donor_enabled: boolean;
  enabled_at: number;
  /** Выходы по приоритету: первый — основной, остальные — запасные. */
  order?: string[];
  fail_since?: number;
  last_switch?: { at: number; from: string; to: string; reason: string };
  /** Секунд сбоя до запасного и период проверки основного. */
  failover_after?: number;
  failback_every?: number;
  primary_check?: { at: number; result: '' | 'ok' | 'fail' };
  check: { at: number; result: string; error: string };
  configs: AwgConfigInfo[];
}

export interface AwgStatusResponse {
  supported: boolean;
  message?: string;
  status?: AwgStatus;
}

export interface AwgScanFile {
  path: string;
  name: string;
  valid: boolean;
  endpoint: string;
  endpoint_family?: 'ipv4' | 'ipv6' | 'hostname';
  address: string;
  obfuscation: boolean;
  ipv6: boolean;
  awg_version?: string;
  error: string;
}

export const awgApi = {
  status: () => request<AwgStatusResponse>(AWG_BASE, '/status'),
  scan: () => request<{ files: AwgScanFile[] }>(AWG_BASE, '/scan'),
  importBody: (name: string, body: string) =>
    request<{ output: string }>(AWG_BASE, '/import', { method: 'POST', body: JSON.stringify({ name, body }) }),
  importPath: (name: string, path: string) =>
    request<{ output: string }>(AWG_BASE, '/import', { method: 'POST', body: JSON.stringify({ name, path }) }),
  enable: (names: string[], mtu: number, allowDisableMe: boolean, replace = false) =>
    request<MtproxylOperation>(AWG_BASE, '/enable', {
      method: 'POST',
      body: JSON.stringify({ names, mtu, allow_disable_me: allowDisableMe, replace }),
    }),
  timers: (failoverAfter: number, failbackEvery: number) =>
    request<AwgStatusResponse>(AWG_BASE, '/timers', {
      method: 'POST',
      body: JSON.stringify({ failover_after: failoverAfter, failback_every: failbackEvery }),
    }),
  order: (names: string[]) =>
    request<MtproxylOperation>(AWG_BASE, '/order', { method: 'POST', body: JSON.stringify({ names }) }),
  disable: () => request<MtproxylOperation>(AWG_BASE, '/disable', { method: 'POST' }),
  check: () => request<AwgStatusResponse>(AWG_BASE, '/check', { method: 'POST' }),
  remove: (name: string) =>
    request<{ output: string }>(AWG_BASE, '/remove', { method: 'POST', body: JSON.stringify({ name }) }),
};

// ── Выход к Telegram ─────────────────────────────────────────────────────
export type EgressVia = 'direct' | 'warp' | 'donor' | 'awg' | 'vless';

export interface Egress {
  via: EgressVia;
  label: string;
  /** Имя конфига AWG, хост донора или локация WARP. */
  name: string;
  egress_ip: string;
  /** null — давно не проверяли. */
  ok: boolean | null;
  error: string;
  fail_since: number;
  awg?: {
    order: string[];
    failover_after: number;
    failback_every: number;
    last_switch: { at: number; from: string; to: string; reason: string };
    primary_check: { at: number; result: '' | 'ok' | 'fail' };
  };
}

export const egressApi = {
  get: (signal?: AbortSignal) => request<{ supported: boolean; egress?: Egress }>(PANEL_BASE, '/egress', { signal }),
};

const EGRESS_NAMES: Record<Exclude<EgressVia, 'direct' | 'vless'>, string> = {
  warp: 'WARP',
  donor: 'туннель до донора',
  awg: 'свой AWG',
};

/** Другие включённые выходы, кроме своего: для вопроса «выключить и включить этот?». */
export function otherEgress(e: Egress | undefined | null, self: Exclude<EgressVia, 'direct' | 'vless'>): string | null {
  if (!e || e.via === 'direct' || e.via === 'vless' || e.via === self) return null;
  return EGRESS_NAMES[e.via];
}

// ── История метрик (память панели, 2 часа) ────────────────────────────────

export type HistoryRange = '15m' | '30m' | '1h' | '2h';
export type HistoryMetric =
  | 'connections'
  | 'refusals'
  | 'probes'
  | 'available'
  | 'current_connections'
  | 'active_users'
  | 'active_ips'
  | 'unique_ips'
  | 'traffic';

export interface HistoryPoint {
  ts: number;
  v: number;
}

export interface HistorySeries {
  metric: HistoryMetric;
  range: HistoryRange;
  state: 'ready' | 'partial' | 'empty' | 'disabled';
  requested_from_epoch_secs: number;
  retention_secs: number;
  available_from_epoch_secs?: number;
  source_available?: boolean;
  disabled_reason?: string;
  points: HistoryPoint[];
}

export interface DashboardUsers {
  online: number;
  active_unique_ips: number;
  total_octets: number;
}

export interface HistoryResponse {
  users?: DashboardUsers;
  range: HistoryRange;
  requested_from_epoch_secs: number;
  retention_secs: number;
  series: HistorySeries[];
}

const HISTORY_BASE = `${BASE}/api`;

export const historyApi = {
  get: (metrics: HistoryMetric[], range: HistoryRange = '30m', signal?: AbortSignal, includeUsers = false) => {
    const extra = includeUsers && Date.now() >= readUsersLiveUntil ? '&include=users' : '';
    return request<HistoryResponse>(HISTORY_BASE, `/history?metric=${metrics.join(',')}&range=${range}${extra}`, { signal });
  },
};

export type TrafficHistoryRange = '24h' | '7d' | '30d' | '1y' | 'month';

export interface TrafficHistoryPoint {
  ts: number;
  v: number;
  tier: '15m' | '1h' | '1d';
}

export interface TrafficHistorySummary {
  range: TrafficHistoryRange;
  tier: '15m' | '1h' | '1d';
  state: 'ready' | 'partial' | 'empty';
  requested_from_epoch_secs: number;
  requested_to_epoch_secs: number;
  observed_since_epoch_secs?: number;
  observed_until_epoch_secs?: number;
  total_bytes: number;
  previous_total_bytes?: number;
  today_bytes: number;
  points: TrafficHistoryPoint[];
  top_users?: Array<{ username: string; bytes: number }>;
  username?: string;
}

export const trafficHistoryApi = {
  summary: (range: TrafficHistoryRange) =>
    request<TrafficHistorySummary>(HISTORY_BASE, `/history/traffic?range=${range}`),
  user: (username: string, range: TrafficHistoryRange) =>
    request<TrafficHistorySummary>(HISTORY_BASE, `/history/traffic/users/${encodeURIComponent(username)}?range=${range}`),
};

// ── TLS-отпечатки и хранилище истории ─────────────────────────────────────

export type FingerprintScope = 'by_fingerprint' | 'by_ip' | 'by_cidr' | 'by_user';
export type FingerprintSort = 'key' | 'total' | 'auth_success' | 'bad_or_probe' | 'first_seen' | 'last_seen' | 'country';

export interface FingerprintRow {
  key: string;
  ja3: string;
  ja3_raw: string;
  ja4: string;
  ja4_raw: string;
  total: number;
  auth_success: number;
  bad_or_probe: number;
  first_seen_epoch_secs: number;
  last_seen_epoch_secs: number;
  country?: string;
  country_name?: string;
  city?: string;
  asn_org?: string;
}

export interface FingerprintEngineMeta {
  limit: number;
  retention_secs: number;
  capacity: number;
  dropped_total: number;
  parse_error_total: number;
  fetched_at_epoch_secs?: number;
}

export interface FingerprintsPage {
  scope: FingerprintScope;
  source: 'panel' | 'engine';
  sort: FingerprintSort;
  order: 'asc' | 'desc';
  offset: number;
  limit: number;
  total: number;
  counts: Record<FingerprintScope, number>;
  suspicious: Record<FingerprintScope, number>;
  rows: FingerprintRow[];
  gate: { seen: boolean; enabled: boolean; reason?: string };
  engine: FingerprintEngineMeta;
  geoip: boolean;
  observed_since_epoch_secs?: number;
  observed_until_epoch_secs?: number;
}

export interface FingerprintsQuery {
  scope: FingerprintScope;
  sort: FingerprintSort;
  order: 'asc' | 'desc';
  q?: string;
  suspicious?: boolean;
  offset?: number;
  limit?: number;
}

export const fingerprintsApi = {
  query: (params: FingerprintsQuery) => {
    const search = new URLSearchParams({ scope: params.scope, sort: params.sort, order: params.order });
    if (params.q) search.set('q', params.q);
    if (params.suspicious) search.set('suspicious', '1');
    if (params.offset) search.set('offset', String(params.offset));
    if (params.limit) search.set('limit', String(params.limit));
    return request<FingerprintsPage>(HISTORY_BASE, `/history/fingerprints?${search.toString()}`);
  },
};

export interface HistoryLimits {
  traffic_max_users: number;
  fingerprints_max_records: number;
  fingerprints_retention_days: number;
}

export interface HistoryStorage {
  traffic: {
    enabled: boolean;
    path?: string;
    bytes: number;
    users: number;
    observed_since_epoch_secs?: number;
    observed_until_epoch_secs?: number;
  };
  fingerprints: {
    enabled: boolean;
    path?: string;
    bytes: number;
    counts: Record<FingerprintScope, number> | null;
    records: number;
    observed_since_epoch_secs?: number;
    observed_until_epoch_secs?: number;
  };
  memory: { points: number; bytes: number; retention_secs: number };
  limits: HistoryLimits;
  data_dir: string;
}

export const historyStorageApi = {
  get: () => request<HistoryStorage>(HISTORY_BASE, '/history/storage'),
  setLimits: (limits: HistoryLimits) =>
    request<HistoryStorage>(HISTORY_BASE, '/history/limits', { method: 'PUT', body: JSON.stringify(limits) }),
  clearTraffic: (username?: string) =>
    request<HistoryStorage>(HISTORY_BASE, `/history/traffic${username ? `?user=${encodeURIComponent(username)}` : ''}`, { method: 'DELETE' }),
  clearFingerprints: () => request<HistoryStorage>(HISTORY_BASE, '/history/fingerprints', { method: 'DELETE' }),
};
