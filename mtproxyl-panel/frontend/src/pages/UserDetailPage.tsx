import { useMtproxyl } from '@/hooks/useMtproxyl';
import { useState, useEffect, useMemo, useCallback } from 'react';
import { useParams, useLocation, Link } from 'react-router-dom';
import { Header } from '@/components/layout/Header';
import { ErrorAlert } from '@/components/ErrorAlert';
import { TrafficHistoryCard } from '@/components/TrafficHistoryCard';
import { ConfirmDialog } from '@/components/ConfirmDialog';
import { QuotaBar } from '@/components/QuotaBar';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import {
  Table, TableHeader, TableBody, TableRow, TableHead, TableCell,
} from '@/components/ui/table';
import { usePolling } from '@/hooks/usePolling';
import { useQuota, resetUserQuota } from '@/hooks/useQuota';
import { telemt, panelApi, mtproxylUsersApi, ApiError, type MtproxylUserIP } from '@/lib/api';
import { mergeUserStats, USERS_BACK_URL_KEY } from './usersPage.helpers';
import { formatBytes } from '@/lib/utils';
import {
  ArrowLeft, ChevronDown, ChevronRight, Search, AlertTriangle, RotateCcw,
  ArrowUp, ArrowDown, ArrowUpDown,
} from 'lucide-react';

interface UserInfo {
  username: string;
  user_ad_tag?: string;
  max_tcp_conns?: number;
  expiration_rfc3339?: string;
  data_quota_bytes?: number;
  max_unique_ips?: number;
  current_connections: number;
  active_unique_ips: number;
  recent_unique_ips: number;
  total_octets: number;
  active_unique_ips_list?: string[];
  recent_unique_ips_list?: string[];
}

interface GeoIPInfo {
  ip: string;
  country: string;
  country_name: string;
  city: string;
  asn?: number;
  asn_org?: string;
}

function countryFlag(code: string): string {
  if (!code || code === '??' || code.length !== 2) return '';
  const base = 0x1F1E6;
  const first = code.charCodeAt(0) - 65;
  const second = code.charCodeAt(1) - 65;
  return String.fromCodePoint(base + first, base + second);
}

const PAGE_SIZE = 50;

function formatSeen(epochSecs: number): string {
  if (!Number.isFinite(epochSecs) || epochSecs <= 0) return '—';
  const date = new Date(epochSecs * 1000);
  if (Number.isNaN(date.getTime())) return '—';
  const pad = (value: number) => String(value).padStart(2, '0');
  return `${pad(date.getDate())}/${pad(date.getMonth() + 1)}/${date.getFullYear()} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

interface IPTableProps {
  ips: string[];
  geoData: Map<string, GeoIPInfo>;
  hasGeo: boolean;
  /** Заданы только для «Истории IP» — там же первое/последнее появление. */
  historyByIp?: Map<string, MtproxylUserIP>;
}

type IPSortKey = 'ip' | 'country' | 'first_seen' | 'last_seen';
type SortDir = 'asc' | 'desc';

function SortableHead({ label, sortKey, active, dir, onSort }: {
  label: string;
  sortKey: IPSortKey;
  active: IPSortKey;
  dir: SortDir;
  onSort: (key: IPSortKey) => void;
}) {
  const isActive = active === sortKey;
  return (
    <TableHead aria-sort={isActive ? (dir === 'asc' ? 'ascending' : 'descending') : 'none'}>
      <button
        type="button"
        onClick={() => onSort(sortKey)}
        className="inline-flex items-center gap-1 rounded px-0.5 py-0.5 text-left hover:text-text-primary transition-colors"
      >
        <span>{label}</span>
        {isActive ? (
          dir === 'asc' ? <ArrowUp size={12} aria-hidden="true" /> : <ArrowDown size={12} aria-hidden="true" />
        ) : (
          <ArrowUpDown size={12} aria-hidden="true" className="text-text-secondary/40" />
        )}
      </button>
    </TableHead>
  );
}

function IPTable({ ips, geoData, hasGeo, historyByIp }: IPTableProps) {
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(0);
  // Свежие подключения интереснее старых, поэтому история открывается
  // отсортированной по последнему появлению, а не по порядку из базы.
  const [sortKey, setSortKey] = useState<IPSortKey>(historyByIp ? 'last_seen' : 'ip');
  const [sortDir, setSortDir] = useState<SortDir>(historyByIp ? 'desc' : 'asc');

  const toggleSort = (key: IPSortKey) => {
    if (key === sortKey) {
      setSortDir((d) => (d === 'asc' ? 'desc' : 'asc'));
    } else {
      setSortKey(key);
      // Даты полезнее сначала свежие, текст — по алфавиту.
      setSortDir(key === 'first_seen' || key === 'last_seen' ? 'desc' : 'asc');
    }
    setPage(0);
  };

  useEffect(() => setPage(0), [search]);

  const filtered = useMemo(() => {
    if (!search) return ips;
    const q = search.toLowerCase();
    return ips.filter((ip) => {
      if (ip.toLowerCase().includes(q)) return true;
      const geo = geoData.get(ip);
      if (geo) {
        if (geo.country.toLowerCase().includes(q)) return true;
        if (geo.country_name.toLowerCase().includes(q)) return true;
        if (geo.city.toLowerCase().includes(q)) return true;
        if (geo.asn && String(geo.asn).includes(q)) return true;
        if (geo.asn_org && geo.asn_org.toLowerCase().includes(q)) return true;
      }
      return false;
    });
  }, [ips, search, geoData]);

  const sorted = useMemo(() => {
    const dir = sortDir === 'asc' ? 1 : -1;
    return [...filtered].sort((a, b) => {
      let cmp = 0;
      switch (sortKey) {
        case 'country':
          cmp = (geoData.get(a)?.country_name ?? '').localeCompare(geoData.get(b)?.country_name ?? '');
          break;
        case 'first_seen':
          cmp = (historyByIp?.get(a)?.first_seen ?? 0) - (historyByIp?.get(b)?.first_seen ?? 0);
          break;
        case 'last_seen':
          cmp = (historyByIp?.get(a)?.last_seen ?? 0) - (historyByIp?.get(b)?.last_seen ?? 0);
          break;
        default:
          // Числовое сравнение по октетам: строковое ставило бы .10 перед .9.
          cmp = a.localeCompare(b, undefined, { numeric: true });
      }
      // Разные адреса не должны меняться местами между рендерами, когда
      // ключ сортировки у них совпадает (нет геоданных, одинаковая секунда).
      return cmp !== 0 ? cmp * dir : a.localeCompare(b, undefined, { numeric: true });
    });
  }, [filtered, sortKey, sortDir, geoData, historyByIp]);

  const totalPages = Math.ceil(sorted.length / PAGE_SIZE);
  const pageIps = sorted.slice(page * PAGE_SIZE, (page + 1) * PAGE_SIZE);

  return (
    <div className="space-y-2">
      <div className="flex items-center gap-2">
        <div className="relative flex-1 max-w-xs">
          <Search size={14} className="absolute left-2.5 top-1/2 -translate-y-1/2 text-text-secondary" />
          <input
            type="text"
            placeholder="Поиск по IP, стране, городу, ASN…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            className="w-full pl-8 pr-3 py-1.5 text-sm rounded-md border border-border bg-background text-text-primary placeholder:text-text-secondary focus:outline-none focus:ring-1 focus:ring-accent"
          />
        </div>
        <span className="text-xs text-text-secondary">
          {filtered.length} IP{filtered.length !== 1 ? 's' : ''}
        </span>
      </div>

      <div className="border border-border rounded-lg overflow-hidden">
        <div className="overflow-x-auto">
          <Table>
            <TableHeader className="[&_th]:font-medium [&_th]:normal-case [&_th]:tracking-normal [&_th]:text-text-secondary">
              <TableRow>
                <SortableHead label="IP-адрес" sortKey="ip" active={sortKey} dir={sortDir} onSort={toggleSort} />
                {hasGeo && (
                  <SortableHead label="Страна" sortKey="country" active={sortKey} dir={sortDir} onSort={toggleSort} />
                )}
                {hasGeo && <TableHead>Город</TableHead>}
                {hasGeo && <TableHead>ASN</TableHead>}
                {historyByIp && (
                  <SortableHead label="Впервые" sortKey="first_seen" active={sortKey} dir={sortDir} onSort={toggleSort} />
                )}
                {historyByIp && (
                  <SortableHead label="Последний раз" sortKey="last_seen" active={sortKey} dir={sortDir} onSort={toggleSort} />
                )}
              </TableRow>
            </TableHeader>
            <TableBody>
              {pageIps.length === 0 ? (
                <TableRow>
                  <TableCell
                    colSpan={1 + (hasGeo ? 3 : 0) + (historyByIp ? 2 : 0)}
                    className="text-center text-text-secondary py-6"
                  >
                    {search ? 'Ничего не найдено' : 'Нет IP-адресов'}
                  </TableCell>
                </TableRow>
              ) : (
                pageIps.map((ip) => {
                  const geo = geoData.get(ip);
                  const hist = historyByIp?.get(ip);
                  return (
                    <TableRow key={ip}>
                      <TableCell className="font-mono text-sm">{ip}</TableCell>
                      {hasGeo && (
                        <TableCell>
                          <span className="mr-1.5">{geo ? countryFlag(geo.country) : ''}</span>
                          <span className="text-sm">{geo?.country_name || '—'}</span>
                          {geo?.country && geo.country !== '??' && (
                            <span className="text-xs text-text-secondary ml-1">({geo.country})</span>
                          )}
                        </TableCell>
                      )}
                      {hasGeo && (
                        <TableCell className="text-sm">{geo?.city || '—'}</TableCell>
                      )}
                      {hasGeo && (
                        <TableCell className="text-sm">
                          {geo?.asn ? (
                            <span>
                              <span className="font-mono">{geo.asn}</span>
                              {geo.asn_org && (
                                <span className="text-text-secondary ml-1.5">{geo.asn_org}</span>
                              )}
                            </span>
                          ) : '—'}
                        </TableCell>
                      )}
                      {historyByIp && (
                        <TableCell className="text-sm whitespace-nowrap">
                          {hist ? formatSeen(hist.first_seen) : '—'}
                        </TableCell>
                      )}
                      {historyByIp && (
                        <TableCell className="text-sm whitespace-nowrap">
                          {hist ? formatSeen(hist.last_seen) : '—'}
                        </TableCell>
                      )}
                    </TableRow>
                  );
                })
              )}
            </TableBody>
          </Table>
        </div>
      </div>

      {totalPages > 1 && (
        <div className="flex items-center justify-between text-sm">
          <button
            onClick={() => setPage((p) => Math.max(0, p - 1))}
            disabled={page === 0}
            className="px-3 py-1 rounded border border-border text-text-secondary hover:text-text-primary disabled:opacity-40 disabled:cursor-not-allowed"
          >
            Previous
          </button>
          <span className="text-text-secondary">
            Page {page + 1} of {totalPages}
          </span>
          <button
            onClick={() => setPage((p) => Math.min(totalPages - 1, p + 1))}
            disabled={page >= totalPages - 1}
            className="px-3 py-1 rounded border border-border text-text-secondary hover:text-text-primary disabled:opacity-40 disabled:cursor-not-allowed"
          >
            Next
          </button>
        </div>
      )}
    </div>
  );
}

function CollapsibleSection({ title, count, defaultOpen, children }: {
  title: string;
  count: number;
  defaultOpen?: boolean;
  children: React.ReactNode;
}) {
  const [open, setOpen] = useState(defaultOpen ?? false);

  return (
    <div className="border border-border rounded-lg bg-surface">
      <button
        onClick={() => setOpen(!open)}
        className="w-full flex items-center justify-between p-3 hover:bg-surface-hover transition-colors rounded-lg"
      >
        <div className="flex items-center gap-2">
          {open ? <ChevronDown size={16} /> : <ChevronRight size={16} />}
          <span className="font-medium text-text-primary">{title}</span>
          <Badge variant="outline">{count}</Badge>
        </div>
      </button>
      {open && <div className="px-3 pb-3">{children}</div>}
    </div>
  );
}

export function UserDetailPage() {
  const { username } = useParams<{ username: string }>();
  const location = useLocation();
  const backToUsers = useMemo(() => {
    const fromState = (location.state as { from?: string } | null)?.from;
    if (fromState && fromState.startsWith('/users')) return fromState;
    try {
      const saved = sessionStorage.getItem(USERS_BACK_URL_KEY);
      if (saved && saved.startsWith('/users')) return saved;
    } catch {
      // ignore
    }
    return '/users';
  }, [location.state]);
  const { enabled: mtproxylEnabled } = useMtproxyl();
  const { data: users, error, loading, refreshing, refresh: refreshLive } = usePolling<UserInfo[]>(
    signal => telemt.get('/v1/users', signal),
    10000
  );
  const { quotaByUser, supported: quotaSupported, refresh: refreshQuota } = useQuota(10000);
  const quota = username ? quotaByUser.get(username) : undefined;

  // Накопленный трафик и история IP живут отдельно от сессионных данных
  // движка (см. UsersPage) — MTProxyL хранит их на диске, они переживают
  // рестарт цели/движка и одинаково доступны в обоих режимах.
  const { data: mtproxylUsers, refresh: refreshStored, error: storedError } = usePolling(
    signal => mtproxylUsersApi.list(signal), 10000, undefined, mtproxylEnabled,
  );
  const refresh = useCallback(() => {
    refreshLive();
    refreshStored();
  }, [refreshLive, refreshStored]);
  const mtproxylUser = useMemo(() => {
    if (!username) return undefined;
    return mergeUserStats([{ username }], mtproxylUsers)[0];
  }, [username, mtproxylUsers]);

  const [resetOpen, setResetOpen] = useState(false);
  const [resetting, setResetting] = useState(false);
  const [resetError, setResetError] = useState('');

  const handleResetQuota = useCallback(async () => {
    if (!username) return;
    setResetting(true);
    setResetError('');
    try {
      await resetUserQuota(username);
      setResetOpen(false);
      refresh();
      refreshQuota();
    } catch (err) {
      setResetError(err instanceof ApiError ? err.message : 'Не удалось сбросить');
    } finally {
      setResetting(false);
    }
  }, [username, refresh, refreshQuota]);

  const [geoData, setGeoData] = useState<Map<string, GeoIPInfo>>(new Map());
  const [geoError, setGeoError] = useState<string | null>(null);
  const [geoUnavailable, setGeoUnavailable] = useState(false);

  const user = useMemo(
    () => users?.find((u) => u.username === username) ?? null,
    [users, username]
  );

  const historyByIp = useMemo(() => {
    const map = new Map<string, MtproxylUserIP>();
    for (const entry of mtproxylUser?.ip_history ?? []) map.set(entry.ip, entry);
    return map;
  }, [mtproxylUser]);

  const geoLookupKey = useMemo(() => {
    if (!user) return '';
    const set = new Set<string>();
    for (const ip of user.active_unique_ips_list ?? []) set.add(ip);
    for (const ip of user.recent_unique_ips_list ?? []) set.add(ip);
    for (const entry of mtproxylUser?.ip_history ?? []) set.add(entry.ip);
    // Опрос возвращает новые объекты каждые 10 секунд. Не запрашиваем GeoIP
    // повторно, пока фактический набор адресов остаётся прежним.
    return Array.from(set).sort().join('\n');
  }, [user, mtproxylUser]);

  useEffect(() => {
    if (!geoLookupKey) {
      setGeoData(new Map());
      setGeoError(null);
      setGeoUnavailable(false);
      return;
    }

    let cancelled = false;

    panelApi.post<GeoIPInfo[]>('/geoip/lookup', { ips: geoLookupKey.split('\n') })
      .then((results) => {
        if (cancelled) return;
        const map = new Map<string, GeoIPInfo>();
        for (const info of results) map.set(info.ip, info);
        setGeoData(map);
        setGeoError(null);
        setGeoUnavailable(false);
      })
      .catch((err) => {
        if (cancelled) return;
        // Отсутствие базы GeoIP — не сбой: панель работает без неё, просто без
        // страны и провайдера. Предупреждение там, где всё исправно, вредно.
        if (err instanceof ApiError && err.code === 'geoip_disabled') {
          setGeoData(new Map());
          setGeoUnavailable(true);
          setGeoError(null);
          return;
        }
        setGeoError(err instanceof Error ? err.message : 'Не удалось выполнить GeoIP-запрос');
      });

    return () => { cancelled = true; };
  }, [geoLookupKey]);

  const hasGeo = geoData.size > 0;

  return (
    <div className="min-h-screen">
      <Header title={user ? user.username : 'Пользователь'} refreshing={loading || refreshing} onRefresh={refresh} />

      <div className="p-4 lg:p-6 space-y-4">
        <Link
          to={backToUsers}
          state={{ restoreScroll: true }}
          className="inline-flex items-center gap-1.5 text-sm text-text-secondary hover:text-text-primary transition-colors"
        >
          <ArrowLeft size={14} />
          К пользователям
        </Link>

        {storedError && <ErrorAlert message={storedError.message} onRetry={refreshStored} />}
        {error && <ErrorAlert message={error.message} onRetry={refresh} />}

        {!loading && !error && !user && (
          <ErrorAlert message={`Пользователь «${username}» не найден`} onRetry={refresh} />
        )}

        {user && (
          <>
            {/* Metric cards */}
            <div className="grid grid-cols-2 md:grid-cols-4 2xl:grid-cols-7 gap-3">
              <MetricCard label="Соединения" value={String(user.current_connections)} />
              <MetricCard label="Активные IP" value={`${user.active_unique_ips}${user.max_unique_ips ? ` / ${user.max_unique_ips}` : ''}`} />
              <MetricCard label="Недавние IP" value={String(user.recent_unique_ips)} />
              <MetricCard label="Трафик (сессия)" value={formatBytes(user.total_octets)} />
              <MetricCard
                label="Накоплено"
                value={mtproxylUser?.total_bytes !== undefined ? formatBytes(mtproxylUser.total_bytes) : '—'}
              />
              <MetricCard label="Квота" value={user.data_quota_bytes ? formatBytes(user.data_quota_bytes) : '—'} />
              <MetricCard
                label="Срок действия"
                value={user.expiration_rfc3339 ? new Date(user.expiration_rfc3339).toLocaleDateString() : '—'}
              />
            </div>

            {/* Data quota */}
            {quotaSupported && quota && quota.data_quota_bytes > 0 && (
              <div className="bg-surface border border-border rounded-lg p-4 space-y-3">
                <div className="flex items-center justify-between gap-3">
                  <span className="font-medium text-text-primary">Квота трафика</span>
                  <Button variant="outline" size="sm" onClick={() => setResetOpen(true)}>
                    <RotateCcw size={14} className="mr-1.5" />
                    Сбросить
                  </Button>
                </div>
                <QuotaBar used={quota.used_bytes} limit={quota.data_quota_bytes} />
                <div className="text-xs text-text-secondary">
                  Последний сброс:{' '}
                  {quota.last_reset_epoch_secs > 0
                    ? new Date(quota.last_reset_epoch_secs * 1000).toLocaleString()
                    : 'никогда'}
                </div>
              </div>
            )}

            {resetError && <ErrorAlert message={resetError} />}

            <TrafficHistoryCard
              username={user.username}
              title="История трафика"
              description="Байты этого пользователя по данным движка, накопленные панелью: сегодня, за период и по корзинам времени."
              defaultRange="24h"
            />

            {/* GeoIP status banner */}
            {geoError && (
              <div className="flex items-center gap-2 p-3 rounded-lg border border-warn/30 bg-warn/10 text-sm text-warn">
                <AlertTriangle size={16} className="shrink-0" />
                <span>GeoIP недоступен: {geoError}. IP-адреса показаны без геоданных.</span>
              </div>
            )}

            {geoUnavailable && (
              <div className="p-3 rounded-lg border border-border bg-surface text-xs text-text-secondary">
                База GeoIP не установлена — адреса показаны без страны и провайдера. Поставить
                можно прямо из панели: <Link to="/addons" className="text-accent hover:underline">Дополнения</Link>.
                Она также подхватит базу, установленную системным пакетом или geoipupdate.
              </div>
            )}

            {/* IP sections */}
            <CollapsibleSection
              title="Активные IP"
              count={user.active_unique_ips_list?.length ?? 0}
              defaultOpen={true}
            >
              <IPTable
                ips={user.active_unique_ips_list ?? []}
                geoData={geoData}
                hasGeo={hasGeo}
              />
            </CollapsibleSection>

            <CollapsibleSection
              title="Недавние IP"
              count={user.recent_unique_ips_list?.length ?? 0}
            >
              <IPTable
                ips={user.recent_unique_ips_list ?? []}
                geoData={geoData}
                hasGeo={hasGeo}
              />
            </CollapsibleSection>

            <CollapsibleSection
              title="История IP"
              count={mtproxylUser?.ip_history.length ?? 0}
            >
              <p className="text-xs text-text-secondary mb-2">
                Раз увиденный IP остаётся здесь и после того, как «активные»/«недавние» списки
                опустели — движок помнит только текущую сессию, а MTProxyL копит историю на диске.
              </p>
              <IPTable
                ips={(mtproxylUser?.ip_history ?? []).map((entry) => entry.ip)}
                geoData={geoData}
                hasGeo={hasGeo}
                historyByIp={historyByIp}
              />
            </CollapsibleSection>
          </>
        )}
      </div>

      <ConfirmDialog
        open={resetOpen}
        onClose={() => setResetOpen(false)}
        onConfirm={handleResetQuota}
        title="Сброс квоты"
        message={`Reset the data-quota counter for "${username}"? Used traffic will be set back to zero.`}
        confirmLabel="Сбросить"
        loadingLabel="Сброс…"
        confirmVariant="default"
        loading={resetting}
      />
    </div>
  );
}

function MetricCard({ label, value }: { label: string; value: string }) {
  return (
    <div className="bg-surface border border-border rounded-lg p-3">
      <div className="text-xs text-text-secondary">{label}</div>
      <div className="text-base font-semibold text-text-primary mt-1 wrap-anywhere">{value}</div>
    </div>
  );
}
