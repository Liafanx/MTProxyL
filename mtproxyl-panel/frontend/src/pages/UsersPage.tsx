import { useParameterTarget } from '@/hooks/useParameterTarget';
import { useActionLock, usePageRead } from '@/hooks/usePageRequests';
import { useState, useCallback, useMemo, useEffect, useLayoutEffect, useRef } from 'react';
import { Header } from '@/components/layout/Header';
import { ErrorAlert } from '@/components/ErrorAlert';
import { ConfirmDialog } from '@/components/ConfirmDialog';
import { UserFormDialog } from '@/components/UserFormDialog';
import { UserCard } from '@/components/UserCard';
import { ProxyLinkButtons } from '@/components/ProxyLinkButtons';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import {
  Table, TableHeader, TableBody, TableRow, TableHead, TableCell,
} from '@/components/ui/table';
import { usePolling } from '@/hooks/usePolling';
import { telemt, panelApi, ApiError, mtproxylUsersApi, mtproxylApi } from '@/lib/api';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { Link, useSearchParams, useLocation, useNavigationType } from 'react-router-dom';
import {
  Plus, Pencil, Trash2, ArrowUp, ArrowDown, ArrowUpDown, Search, X,
  ChevronLeft, ChevronRight, ChevronsLeft, ChevronsRight, RotateCcw,
  ArrowLeftRight, Power, PowerOff, LayoutGrid, Table as TableIcon,
} from 'lucide-react';
import { UsersTransfer } from '@/components/UsersTransfer';
import { cn, formatBytes } from '@/lib/utils';
import { useQuota, resetUserQuota, type QuotaEntry } from '@/hooks/useQuota';
import { QuotaBar } from '@/components/QuotaBar';
import {
  buildProxyLinks, disabledOnlyUsers, extractSecret, mergeUserStats,
  loadUsersPrefs, saveUsersPrefs, USERS_BACK_URL_KEY, USERS_SCROLL_KEY,
  type UserLinks, type UserStats,
  type UsersSortKey, type UsersStatusFilter, type UsersDesktopView,
} from './usersPage.helpers';

type SortKey = UsersSortKey;

interface UserInfo {
  username: string;
  user_ad_tag?: string;
  max_tcp_conns?: number;
  expiration_rfc3339?: string;
  data_quota_bytes?: number;
  max_unique_ips?: number;
  rate_limit_up_bps?: number | null;
  rate_limit_down_bps?: number | null;
  current_connections: number;
  active_unique_ips: number;
  recent_unique_ips: number;
  total_octets: number;
  active_unique_ips_list?: string[];
  recent_unique_ips_list?: string[];
  links?: UserLinks;
}

async function applyMtproxylLimits(label: string, data: Record<string, unknown>, adTagSupported = true) {
  const limits: Parameters<typeof mtproxylUsersApi.setLimits>[1] = {};
  if ('max_tcp_conns' in data) limits.max_conns = Number(data.max_tcp_conns ?? 0);
  if ('max_unique_ips' in data) limits.max_ips = Number(data.max_unique_ips ?? 0);
  if ('data_quota_bytes' in data) limits.quota_bytes = Number(data.data_quota_bytes ?? 0);
  if ('expiration_rfc3339' in data) limits.expires = String(data.expiration_rfc3339 ?? '').slice(0, 10) || '0';
  if (Object.keys(limits).length) await mtproxylUsersApi.setLimits(label, limits);
  // Метка живёт в отдельной секции конфига, и у MTProxyL для неё отдельная
  // команда: в лимиты её не сложить. Форма отдаёт пустую строку, когда поле
  // очистили, — это снятие метки.
  if (adTagSupported && 'user_ad_tag' in data) {
    await mtproxylUsersApi.setAdTag(label, data.user_ad_tag ? String(data.user_ad_tag) : '');
  }
  if ('notes' in data) {
    await mtproxylUsersApi.setNote(label, String(data.notes ?? ''));
  }
  if ('rate_limit_up_bps' in data || 'rate_limit_down_bps' in data) {
    await mtproxylUsersApi.setRate(label, Number(data.rate_limit_up_bps ?? 0), Number(data.rate_limit_down_bps ?? 0));
  }
  if ('max_devices' in data) {
    await mtproxylUsersApi.setDevices(label, Number(data.max_devices ?? 0));
  }
  if ('tls_domain' in data || 'canary' in data) {
    const fields: { tls_domain?: string; canary?: boolean } = {};
    if ('tls_domain' in data) fields.tls_domain = String(data.tls_domain ?? '');
    if ('canary' in data) fields.canary = Boolean(data.canary);
    await mtproxylUsersApi.setMtdd(label, fields);
  }
}

function QuotaCell({ user, entry }: { user: UserInfo; entry?: QuotaEntry }) {
  const limit = entry?.data_quota_bytes || user.data_quota_bytes || 0;
  if (entry && limit > 0) {
    return <QuotaBar used={entry.used_bytes} limit={limit} />;
  }
  if (user.data_quota_bytes) {
    return <Badge variant="outline">{formatBytes(user.data_quota_bytes)}</Badge>;
  }
  return <span className="text-text-secondary">-</span>;
}

export function UsersPage() {
  const { enabled: mtproxylEnabled, mode: mtproxylMode, engineKind } = useMtproxyl();
  const { data: users, error, loading, refreshing, refresh: refreshLive } = usePolling<UserInfo[]>(
    signal => telemt.get('/v1/users', signal),
    10000
  );
  // Живые данные — сессионные, обнуляются при рестарте движка. Накопленный
  // трафик и историю IP MTProxyL хранит отдельно и отдаёт по тому же label —
  // мержим, а не показываем как ещё одну независимую таблицу.
  const { data: mtproxylUsers, refresh: refreshStored, error: storedError } = usePolling(
    signal => mtproxylUsersApi.list(signal), 10000, undefined, mtproxylEnabled,
  );
  const refresh = useCallback(() => {
    refreshLive();
    refreshStored();
  }, [refreshLive, refreshStored]);
  // Статус WEB нужен, чтобы дособрать tg://webproxy: движок такие ссылки не
  // отдаёт. Опрашиваем редко — он меняется вручную.
  const { data: webStatus, error: webError, refresh: refreshWeb } = usePolling(
    signal => mtproxylApi.web(signal), 60000, undefined, mtproxylEnabled,
  );
  // Не подставляем в ссылки домен предыдущей сессии или другого режима.
  const linksPending = mtproxylEnabled && !webStatus;
  const mergedUsers = useMemo(() => {
    const live = mergeUserStats(users ?? [], mtproxylUsers);
    const off = disabledOnlyUsers(users ?? [], mtproxylUsers).map((m): UserInfo & UserStats => ({
      username: m.label,
      user_ad_tag: m.ad_tag || undefined,
      max_tcp_conns: m.max_conns,
      max_unique_ips: m.max_ips,
      data_quota_bytes: m.quota_bytes,
      expiration_rfc3339: m.expires && m.expires !== '0' ? m.expires : undefined,
      rate_limit_up_bps: m.rate_limit_up_bps ?? null,
      rate_limit_down_bps: m.rate_limit_down_bps ?? null,
      current_connections: 0,
      active_unique_ips: 0,
      recent_unique_ips: 0,
      total_octets: 0,
      total_bytes: m.total_bytes,
      ip_history: m.ip_history ?? [],
      enabled: false,
      notes: m.notes || undefined,
    }));
    return [...live, ...off];
  }, [users, mtproxylUsers]);
  const { quotaByUser, supported: quotaSupported, refresh: refreshQuota } = useQuota(10000);

  const { target, mark } = useParameterTarget();
  const [searchParams, setSearchParams] = useSearchParams();
  const location = useLocation();
  const navigationType = useNavigationType();
  const [prefs, setPrefs] = useState(loadUsersPrefs);
  const { sortKey, sortDir, perPage, statusFilter, desktopView } = prefs;

  const updatePrefs = useCallback((patch: Partial<typeof prefs>) => {
    setPrefs((prev) => {
      const next = { ...prev, ...patch };
      saveUsersPrefs(next);
      return next;
    });
  }, []);

  const urlSearch = searchParams.get('q') ?? '';
  const [search, setSearch] = useState(urlSearch);
  useEffect(() => {
    setSearch((prev) => (prev === urlSearch ? prev : urlSearch));
  }, [urlSearch]);
  const rawPage = Number(searchParams.get('page') ?? '1');
  const page = Number.isInteger(rawPage) && rawPage >= 1 ? rawPage : 1;

  const setUrlParams = useCallback((nextPage: number, nextSearch: string) => {
    const params = new URLSearchParams(searchParams);
    if (nextPage > 1) params.set('page', String(nextPage));
    else params.delete('page');
    if (nextSearch) params.set('q', nextSearch);
    else params.delete('q');
    setSearchParams(params, { replace: true });
  }, [searchParams, setSearchParams]);

  const setPage = useCallback((updater: number | ((p: number) => number)) => {
    const next = typeof updater === 'function' ? updater(page) : updater;
    const clamped = Math.max(1, next);
    if (clamped !== page) {
      setUrlParams(clamped, search);
      window.scrollTo({ top: 0, behavior: 'smooth' });
    }
  }, [page, search, setUrlParams]);

  const usersListUrl = `${location.pathname}${location.search}`;
  useEffect(() => {
    try {
      sessionStorage.setItem(USERS_BACK_URL_KEY, usersListUrl);
    } catch {
      // ignore
    }
  }, [usersListUrl]);

  const saveScrollPosition = useCallback(() => {
    try {
      sessionStorage.setItem(
        USERS_SCROLL_KEY,
        JSON.stringify({ url: usersListUrl, y: window.scrollY }),
      );
    } catch {
      // ignore
    }
  }, [usersListUrl]);

  // При возврате из карточки пользователя (кнопкой «К пользователям» или
  // системной кнопкой «Назад») ждём отрисовку карточек и восстанавливаем скролл.
  const pendingScrollYRef = useRef<number | null>(null);
  const scrollRestoredOnMountRef = useRef(false);
  if (!scrollRestoredOnMountRef.current) {
    scrollRestoredOnMountRef.current = true;
    const shouldRestore =
      navigationType === 'POP' ||
      Boolean((location.state as { restoreScroll?: boolean } | null)?.restoreScroll);
    if (shouldRestore) {
      try {
        const raw = sessionStorage.getItem(USERS_SCROLL_KEY);
        if (raw) {
          const parsed = JSON.parse(raw) as { url?: string; y?: number };
          if (typeof parsed.y === 'number' && parsed.y > 0) {
            pendingScrollYRef.current = parsed.y;
          }
        }
      } catch {
        // ignore
      }
    }
  }

  const toggleSort = useCallback((key: SortKey) => {
    setPrefs((prev) => {
      const next: typeof prev = prev.sortKey === key
        ? { ...prev, sortDir: prev.sortDir === 'asc' ? 'desc' : 'asc' }
        : { ...prev, sortKey: key, sortDir: key === 'username' ? 'asc' : 'desc' };
      saveUsersPrefs(next);
      return next;
    });
  }, []);

  const setSortKeyDirect = useCallback((key: SortKey) => {
    setPrefs((prev) => {
      const next: typeof prev = { ...prev, sortKey: key, sortDir: key === 'username' ? 'asc' : 'desc' };
      saveUsersPrefs(next);
      return next;
    });
  }, []);

  const toggleSortDir = useCallback(() => {
    setPrefs((prev) => {
      const next: typeof prev = { ...prev, sortDir: prev.sortDir === 'asc' ? 'desc' : 'asc' };
      saveUsersPrefs(next);
      return next;
    });
  }, []);

  const counts = useMemo(() => {
    let online = 0;
    let active = 0;
    let disabled = 0;
    for (const u of mergedUsers) {
      if (!u.enabled) disabled++;
      else {
        active++;
        if (u.current_connections > 0) online++;
      }
    }
    return { all: mergedUsers.length, online, active, disabled };
  }, [mergedUsers]);

  const filteredUsers = useMemo(() => {
    if (!users) return [];
    const q = search.trim().toLowerCase();
    return mergedUsers.filter((u) => {
      if (statusFilter === 'online' && (!u.enabled || u.current_connections <= 0)) return false;
      if (statusFilter === 'active' && !u.enabled) return false;
      if (statusFilter === 'disabled' && u.enabled) return false;
      if (q && !u.username.toLowerCase().includes(q) && !(u.notes ?? '').toLowerCase().includes(q)) {
        return false;
      }
      return true;
    });
  }, [users, mergedUsers, search, statusFilter]);

  const sortedUsers = useMemo(() => {
    return [...filteredUsers].sort((a, b) => {
      let cmp = 0;
      switch (sortKey) {
        case 'username':
          cmp = a.username.localeCompare(b.username);
          break;
        case 'current_connections':
          cmp = a.current_connections - b.current_connections;
          break;
        case 'active_unique_ips':
          cmp = a.active_unique_ips - b.active_unique_ips;
          break;
        case 'total_octets':
          cmp = a.total_octets - b.total_octets;
          break;
        case 'total_bytes':
          cmp = (a.total_bytes ?? 0) - (b.total_bytes ?? 0);
          break;
        case 'expiration_rfc3339': {
          const ta = a.expiration_rfc3339 ? new Date(a.expiration_rfc3339).getTime() : 0;
          const tb = b.expiration_rfc3339 ? new Date(b.expiration_rfc3339).getTime() : 0;
          cmp = ta - tb;
          break;
        }
      }
      return sortDir === 'asc' ? cmp : -cmp;
    });
  }, [filteredUsers, sortKey, sortDir]);

  const showAll = perPage === 0;
  const totalPages = showAll ? 1 : Math.max(1, Math.ceil(sortedUsers.length / perPage));
  const safePage = users === null ? page : Math.min(page, totalPages);
  const pagedUsers = useMemo(() => {
    if (showAll) return sortedUsers;
    const start = (safePage - 1) * perPage;
    return sortedUsers.slice(start, start + perPage);
  }, [sortedUsers, safePage, perPage, showAll]);

  // Восстанавливаем сохранённый скролл после того как карточки/таблица
  // реально появились в DOM (учитываем и догрузку заметок/выключенных из MTProxyL).
  const userScrolledManuallyRef = useRef(false);
  useEffect(() => {
    if (pendingScrollYRef.current === null) return;
    const onInput = () => { userScrolledManuallyRef.current = true; };
    window.addEventListener('wheel', onInput, { passive: true });
    window.addEventListener('touchstart', onInput, { passive: true });
    return () => {
      window.removeEventListener('wheel', onInput);
      window.removeEventListener('touchstart', onInput);
    };
  }, []);

  useLayoutEffect(() => {
    const targetY = pendingScrollYRef.current;
    if (targetY === null || users === null || pagedUsers.length === 0) return;
    if (userScrolledManuallyRef.current) {
      pendingScrollYRef.current = null;
      return;
    }
    const raf = requestAnimationFrame(() => {
      window.scrollTo({ top: targetY, left: 0, behavior: 'instant' as ScrollBehavior });
      if (mtproxylUsers !== null) {
        pendingScrollYRef.current = null;
        try { sessionStorage.removeItem(USERS_SCROLL_KEY); } catch { /* ignore */ }
      }
    });
    const timer = window.setTimeout(() => {
      pendingScrollYRef.current = null;
      try { sessionStorage.removeItem(USERS_SCROLL_KEY); } catch { /* ignore */ }
    }, 1200);
    return () => {
      cancelAnimationFrame(raf);
      window.clearTimeout(timer);
    };
  }, [users, mtproxylUsers, pagedUsers.length]);

  const handleSearchChange = useCallback((value: string) => {
    setSearch(value);
    setUrlParams(1, value);
  }, [setUrlParams]);

  const handleStatusFilterChange = useCallback((value: UsersStatusFilter) => {
    updatePrefs({ statusFilter: value });
    if (page !== 1) setUrlParams(1, search);
  }, [updatePrefs, page, search, setUrlParams]);

  const handlePerPageChange = useCallback((value: number) => {
    updatePrefs({ perPage: value });
    if (page !== 1) setUrlParams(1, search);
  }, [updatePrefs, page, search, setUrlParams]);

  const handleDesktopViewChange = useCallback((value: UsersDesktopView) => {
    updatePrefs({ desktopView: value });
  }, [updatePrefs]);

  const [createOpen, setCreateOpen] = useState(false);
  const [transferOpen, setTransferOpen] = useState(false);
  // В режиме Manager конфиг движка примонтирован в контейнер только для
  // чтения — telemt отвечает на запись «Device or resource busy». Владелец
  // пользователей там MTProxyL, и правим мы их через его CLI. Чтение
  // статистики остаётся у API движка: трафик и соединения знает только он.
  // У mtdd пользователей тоже ведёт MTProxyL: мост отвечает на чтение
  // telemt-эндпоинтов, а запись через них отклоняет.
  const usersOwnedByMtproxyl = mtproxylEnabled && (mtproxylMode === 'manager' || engineKind === 'mtdd');
  // Метку на пользователя держат telemt и mtdd 1.0.0+.
  const adTagSupported = true;

  const [editUser, setEditUser] = useState<UserInfo | null>(null);
  // Один объект на открытие формы: иначе её useEffect сбрасывал бы ввод.
  const editRate = useMemo(
    () => ({ up: editUser?.rate_limit_up_bps ?? 0, down: editUser?.rate_limit_down_bps ?? 0 }),
    [editUser],
  );
  // Лимит устройств mtdd знает только MTProxyL (secret list --json).
  const editDevices = useMemo(
    () => (mtproxylUsers ?? []).find((m) => m.label === editUser?.username)?.max_devices ?? 0,
    [mtproxylUsers, editUser],
  );
  const editMtdd = useMemo(
    () => (mtproxylUsers ?? []).find((m) => m.label === editUser?.username),
    [mtproxylUsers, editUser],
  );
  const [deleteUser, setDeleteUser] = useState<string | null>(null);
  const [deleting, setDeleting] = useState(false);
  const [disableUser, setDisableUser] = useState<string | null>(null);
  const [toggling, setToggling] = useState(false);
  const [resetUser, setResetUser] = useState<string | null>(null);
  const [resetting, setResetting] = useState(false);
  const [resetAllOpen, setResetAllOpen] = useState(false);
  const [resettingAll, setResettingAll] = useState(false);
  const [actionError, setActionError] = useState('');
  const [userDefaults, setUserDefaults] = useState<{
    user_ad_tag?: string;
    max_tcp_conns?: number;
    data_quota_bytes?: number;
    max_unique_ips?: number;
    expiration_rfc3339?: string;
  }>({});

  const defaultsRead = usePageRead();
  const { pending: openingForm, exclusive } = useActionLock();
  const openCreate = exclusive(async () => {
    const signal = defaultsRead();
    try {
      const defaults = await panelApi.get<typeof userDefaults>('/users/defaults', signal);
      if (signal.aborted) return;
      setUserDefaults(defaults ?? {});
      setActionError('');
      setCreateOpen(true);
    } catch (e) {
      if (!signal.aborted) setActionError(e instanceof Error ? e.message : 'Не удалось получить начальные настройки пользователя');
    }
  });

  // Движок профиль WEB не заводит и не снимает: пользователь, созданный через
  // его /v1/users, остаётся без WEB-ссылки, а профиль удалённого делает конфиг
  // невалидным. Сводит их MTProxyL — там, где пользователей ведём не мы.
  const syncWebProfiles = useCallback(async () => {
    if (!mtproxylEnabled || !webStatus?.enabled) return;
    try {
      await mtproxylApi.webSync();
    } catch {
      // Не критично: ссылка появится после `mtproxyl web sync` вручную.
    }
  }, [mtproxylEnabled, webStatus?.enabled]);

  const handleCreate = useCallback(async (data: Record<string, unknown>) => {
    if (usersOwnedByMtproxyl) {
      await mtproxylUsersApi.create(String(data.username), data.secret ? String(data.secret) : undefined);
      await applyMtproxylLimits(String(data.username), data, adTagSupported);
    } else {
      await telemt.post('/v1/users', data);
      await syncWebProfiles();
    }
    refresh();
  }, [refresh, usersOwnedByMtproxyl, syncWebProfiles, adTagSupported]);

  const handleEdit = useCallback(async (data: Record<string, unknown>) => {
    if (!editUser) return;
    const nextUsername = String(data.username ?? editUser.username).trim();
    const renamed = nextUsername !== editUser.username;
    const changes = { ...data };
    delete changes.username;
    if (usersOwnedByMtproxyl) {
      // Смена секрета у MTProxyL — отдельная команда: он его перевыпускает,
      // задать произвольный при правке нельзя.
      if (changes.secret) {
        await mtproxylUsersApi.rotate(editUser.username);
      }
      await applyMtproxylLimits(editUser.username, changes, adTagSupported);
    } else if (Object.keys(changes).length > 0) {
      await telemt.patch(`/v1/users/${encodeURIComponent(editUser.username)}`, changes);
    }
    // У telemt нет операции rename. MTProxyL переносит имя во всех связанных
    // секциях (лимиты, квота, WEB-профиль), поэтому переименовываем последним:
    // если другая правка не прошла, имя останется прежним.
    if (renamed) {
      if (!mtproxylEnabled) {
        throw new Error('Переименование доступно только при включённой интеграции с MTProxyL');
      }
      await mtproxylUsersApi.rename(editUser.username, nextUsername);
    }
    refresh();
  }, [editUser, refresh, usersOwnedByMtproxyl, mtproxylEnabled, adTagSupported]);

  const handleDelete = useCallback(async () => {
    if (!deleteUser) return;
    setDeleting(true);
    setActionError('');
    try {
      // Профиль WEB, ссылающийся на пользователя, движок снять не даст:
      // MTProxyL убирает профиль раньше пользователя.
      const isOff = mergedUsers.some((u) => u.username === deleteUser && !u.enabled);
      if (usersOwnedByMtproxyl || isOff || (mtproxylEnabled && webStatus?.enabled)) {
        await mtproxylUsersApi.remove(deleteUser);
      } else {
        await telemt.delete(`/v1/users/${encodeURIComponent(deleteUser)}`);
        await syncWebProfiles();
      }
      setDeleteUser(null);
      refresh();
    } catch (err) {
      const msg = err instanceof ApiError ? err.message : 'Не удалось удалить';
      setActionError(msg.includes('references unknown access user')
        ? 'У пользователя есть профиль WEB Proxy в конфиге движка — сначала уберите его из [[web.vhosts.profiles]] или включите интеграцию с MTProxyL'
        : msg);
    } finally {
      setDeleting(false);
    }
  }, [deleteUser, mergedUsers, refresh, usersOwnedByMtproxyl, mtproxylEnabled, webStatus?.enabled, syncWebProfiles]);

  // Выключает и включает MTProxyL в обоих режимах: движок про выключенных
  // не знает, их секрет и лимиты хранятся у MTProxyL.
  const handleToggle = useCallback(async (label: string, enabled: boolean) => {
    setToggling(true);
    setActionError('');
    try {
      await mtproxylUsersApi.toggle(label, enabled);
      setDisableUser(null);
      refresh();
    } catch (err) {
      setActionError(err instanceof ApiError ? err.message : 'Не удалось изменить состояние пользователя');
    } finally {
      setToggling(false);
    }
  }, [refresh]);

  const handleResetQuota = useCallback(async () => {
    if (!resetUser) return;
    setResetting(true);
    setActionError('');
    try {
      await resetUserQuota(resetUser);
      setResetUser(null);
      refresh();
      refreshQuota();
    } catch (err) {
      setActionError(err instanceof ApiError ? err.message : 'Не удалось сбросить');
    } finally {
      setResetting(false);
    }
  }, [resetUser, refresh, refreshQuota]);

  // Users with a quota configured — the targets for a bulk reset.
  const quotaUsers = useMemo(
    () => (users ?? []).filter((u) => !!u.data_quota_bytes),
    [users],
  );

  // No bulk endpoint exists, so reset each user's quota with its own request.
  const handleResetAllQuotas = useCallback(async () => {
    setResettingAll(true);
    setActionError('');
    const failed: string[] = [];
    for (const u of quotaUsers) {
      try {
        await resetUserQuota(u.username);
      } catch {
        failed.push(u.username);
      }
    }
    setResettingAll(false);
    setResetAllOpen(false);
    refresh();
    refreshQuota();
    if (failed.length) {
      setActionError(`Failed to reset quota for ${failed.length} user(s): ${failed.join(', ')}`);
    }
  }, [quotaUsers, refresh, refreshQuota]);

  return (
    <div className="min-h-screen">
      <Header title="Пользователи" refreshing={loading || refreshing} onRefresh={refresh} />

      <div className="p-4 lg:p-6 space-y-4">
        {['max_unique_ips','max_tcp_conns','data_quota_bytes','expiration_rfc3339'].includes(target) &&
          <p {...mark(target)} className="text-sm p-3 bg-surface rounded-lg">Выберите пользователя и откройте редактирование. Лимиты IP и TCP, квота и срок действия задаются отдельно для каждого пользователя.</p>}
        {storedError && <ErrorAlert message={storedError.message} onRetry={refreshStored} />}
        {error && <ErrorAlert message={error.message} onRetry={refresh} />}
        {webError && <ErrorAlert message={`Не удалось проверить ссылки WEB. ${webError.message}`} onRetry={refreshWeb} />}
        {actionError && <ErrorAlert message={actionError} />}

        {/* Поиск + действия */}
        <div className="flex flex-col sm:flex-row gap-2.5 sm:items-center sm:justify-between">
          <div className="relative flex-1 max-w-md">
            <Search size={16} className="absolute left-3 top-1/2 -translate-y-1/2 text-text-secondary pointer-events-none" />
            <input
              type="text"
              placeholder="Поиск пользователей…"
              value={search}
              onChange={(e) => handleSearchChange(e.target.value)}
              className="w-full pl-9 pr-9 py-2 min-h-[42px] rounded-lg border border-border bg-surface text-sm text-text-primary placeholder:text-text-secondary focus:outline-none focus:ring-2 focus:ring-accent/50"
            />
            {search && (
              <button
                type="button"
                onClick={() => handleSearchChange('')}
                aria-label="Очистить поиск"
                className="absolute right-2 top-1/2 -translate-y-1/2 p-1 rounded text-text-secondary hover:text-text-primary"
              >
                <X size={15} />
              </button>
            )}
          </div>
          <div className="flex flex-wrap items-center gap-2">
            {quotaSupported && quotaUsers.length > 0 && (
              <Button variant="outline" onClick={() => setResetAllOpen(true)}>
                <RotateCcw size={16} className="mr-1.5" />
                <span className="hidden sm:inline">Сбросить все квоты</span>
                <span className="sm:hidden">Сбросить всё</span>
              </Button>
            )}
            {mtproxylEnabled && (
              <Button variant="outline" onClick={() => setTransferOpen((v) => !v)}>
                <ArrowLeftRight size={16} className="mr-1.5" />
                <span className="hidden sm:inline">Экспорт и импорт</span>
                <span className="sm:hidden">Файл</span>
              </Button>
            )}
            <Button onClick={openCreate} disabled={openingForm} aria-busy={openingForm}>
              <Plus size={16} className="mr-1.5" />
              <span className="hidden sm:inline">Создать пользователя</span>
              <span className="sm:hidden">Создать</span>
            </Button>
          </div>
        </div>

        {/* Фильтры статуса + сортировка / переключатель вида */}
        <div className="flex flex-col gap-2.5 lg:flex-row lg:items-center lg:justify-between">
          <div className="flex flex-wrap items-center gap-1.5" role="group" aria-label="Фильтр по статусу">
            {(
              [
                { id: 'all', label: 'Все', count: counts.all },
                { id: 'online', label: 'Онлайн', count: counts.online },
                { id: 'active', label: 'Активные', count: counts.active },
                ...(counts.disabled > 0 || statusFilter === 'disabled'
                  ? [{ id: 'disabled' as const, label: 'Выкл', count: counts.disabled }]
                  : []),
              ] as const
            ).map((tab) => {
              const active = statusFilter === tab.id;
              return (
                <button
                  key={tab.id}
                  type="button"
                  onClick={() => handleStatusFilterChange(tab.id)}
                  aria-pressed={active}
                  className={cn(
                    'inline-flex items-center gap-1.5 rounded-lg border px-2.5 py-1.5 text-xs font-medium transition-colors tabular-nums',
                    active
                      ? 'border-accent/50 bg-accent/15 text-accent'
                      : 'border-border bg-surface text-text-secondary hover:text-text-primary hover:bg-surface-hover',
                  )}
                >
                  <span>{tab.label}</span>
                  <span className={cn('rounded-full px-1.5 py-0.2 text-[11px]', active ? 'bg-accent/20' : 'bg-surface-2')}>
                    {tab.count}
                  </span>
                </button>
              );
            })}
          </div>

          <div className="flex items-center gap-2">
            {/* Сортировка: всегда видна на мобилке и в режиме карточек на десктопе */}
            <div className={cn('flex items-center gap-1.5 flex-1 min-w-0', desktopView === 'table' && 'lg:hidden')}>
              <select
                value={sortKey}
                onChange={(e) => setSortKeyDirect(e.target.value as SortKey)}
                aria-label="Сортировка"
                className="flex-1 min-w-0 min-h-[38px] bg-surface text-text-primary rounded-lg px-2.5 py-1.5 text-xs sm:text-sm border border-border focus:border-accent focus:outline-none"
              >
                <option value="username">Сортировка: имя</option>
                <option value="current_connections">Сортировка: соединения</option>
                <option value="active_unique_ips">Сортировка: активные IP</option>
                <option value="total_octets">Сортировка: трафик (сессия)</option>
                <option value="total_bytes">Сортировка: накоплено</option>
                <option value="expiration_rfc3339">Сортировка: срок действия</option>
              </select>
              <button
                type="button"
                onClick={toggleSortDir}
                aria-label={sortDir === 'asc' ? 'Сортировать по убыванию' : 'Сортировать по возрастанию'}
                title={sortDir === 'asc' ? 'По возрастанию (нажмите для убывания)' : 'По убыванию (нажмите для возрастания)'}
                className="h-[38px] w-[38px] rounded-lg border border-border bg-surface hover:bg-surface-hover text-text-secondary flex items-center justify-center shrink-0 transition-colors"
              >
                {sortDir === 'asc' ? <ArrowUp size={15} /> : <ArrowDown size={15} />}
              </button>
            </div>

            {/* Переключатель Таблица / Карточки на десктопе */}
            <div className="hidden lg:inline-flex items-center rounded-lg border border-border bg-surface p-0.5 shrink-0" role="group" aria-label="Вид списка">
              <button
                type="button"
                onClick={() => handleDesktopViewChange('table')}
                aria-pressed={desktopView === 'table'}
                title="Таблица"
                className={cn(
                  'inline-flex items-center gap-1.5 rounded-md px-2.5 py-1.5 text-xs font-medium transition-colors',
                  desktopView === 'table' ? 'bg-accent/15 text-accent' : 'text-text-secondary hover:text-text-primary',
                )}
              >
                <TableIcon size={14} />
                Таблица
              </button>
              <button
                type="button"
                onClick={() => handleDesktopViewChange('cards')}
                aria-pressed={desktopView === 'cards'}
                title="Карточки"
                className={cn(
                  'inline-flex items-center gap-1.5 rounded-md px-2.5 py-1.5 text-xs font-medium transition-colors',
                  desktopView === 'cards' ? 'bg-accent/15 text-accent' : 'text-text-secondary hover:text-text-primary',
                )}
              >
                <LayoutGrid size={14} />
                Карточки
              </button>
            </div>
          </div>
        </div>

        {mtproxylEnabled && transferOpen && <UsersTransfer onImported={refresh} />}

        {/* Desktop Table */}
        <div className={cn('border border-border rounded-lg overflow-hidden', desktopView === 'table' ? 'hidden lg:block' : 'hidden')}>
          <div className="overflow-x-auto">
            <Table className="table-fixed min-w-[1320px] [&_th]:whitespace-nowrap [&_td]:tabular-nums">
              <colgroup>
                {[165, 220, 130, 130, 160, 115, 150, 150, 100].map((width, index) => (
                  <col key={index} style={{ width }} />
                ))}
              </colgroup>
              <TableHeader className="[&_th]:font-medium [&_th]:normal-case [&_th]:tracking-normal [&_th]:text-text-secondary">
                <TableRow>
                  <TableHead className="cursor-pointer select-none" onClick={() => toggleSort('username')}>
                    <span className="inline-flex items-center gap-1">
                      Имя
                      {sortKey === 'username' ? (sortDir === 'asc' ? <ArrowUp size={12} /> : <ArrowDown size={12} />) : <ArrowUpDown size={12} className="text-text-secondary/40" />}
                    </span>
                  </TableHead>
                  <TableHead>Ссылки</TableHead>
                  <TableHead className="cursor-pointer select-none" onClick={() => toggleSort('current_connections')}>
                    <span className="inline-flex items-center gap-1">
                      Соединения
                      {sortKey === 'current_connections' ? (sortDir === 'asc' ? <ArrowUp size={12} /> : <ArrowDown size={12} />) : <ArrowUpDown size={12} className="text-text-secondary/40" />}
                    </span>
                  </TableHead>
                  <TableHead className="cursor-pointer select-none" onClick={() => toggleSort('active_unique_ips')}>
                    <span className="inline-flex items-center gap-1">
                      Активные IP
                      {sortKey === 'active_unique_ips' ? (sortDir === 'asc' ? <ArrowUp size={12} /> : <ArrowDown size={12} />) : <ArrowUpDown size={12} className="text-text-secondary/40" />}
                    </span>
                  </TableHead>
                  <TableHead className="cursor-pointer select-none" onClick={() => toggleSort('total_octets')}>
                    <span className="inline-flex items-center gap-1">
                      Трафик (сессия)
                      {sortKey === 'total_octets' ? (sortDir === 'asc' ? <ArrowUp size={12} /> : <ArrowDown size={12} />) : <ArrowUpDown size={12} className="text-text-secondary/40" />}
                    </span>
                  </TableHead>
                  <TableHead className="cursor-pointer select-none" onClick={() => toggleSort('total_bytes')}>
                    <span className="inline-flex items-center gap-1">
                      Накоплено
                      {sortKey === 'total_bytes' ? (sortDir === 'asc' ? <ArrowUp size={12} /> : <ArrowDown size={12} />) : <ArrowUpDown size={12} className="text-text-secondary/40" />}
                    </span>
                  </TableHead>
                  <TableHead>Квота</TableHead>
                  <TableHead className="cursor-pointer select-none" onClick={() => toggleSort('expiration_rfc3339')}>
                    <span className="inline-flex items-center gap-1">
                      Срок действия
                      {sortKey === 'expiration_rfc3339' ? (sortDir === 'asc' ? <ArrowUp size={12} /> : <ArrowDown size={12} />) : <ArrowUpDown size={12} className="text-text-secondary/40" />}
                    </span>
                  </TableHead>
                  <TableHead className="text-right">Действия</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {pagedUsers.length === 0 ? (
                  <TableRow>
                    <TableCell colSpan={9} className="text-center text-text-secondary py-8">
                      {search ? 'Пользователи не найдены' : 'Пользователи не заданы'}
                    </TableCell>
                  </TableRow>
                ) : (
                  pagedUsers.map((u) => {
                    const hasConns = u.current_connections > 0;
                    const off = !u.enabled;

                    return (
                      <TableRow key={u.username} className={off ? 'opacity-60' : hasConns ? 'bg-success/5 hover:bg-success/10' : ''}>
                        <TableCell className="font-medium">
                          {off ? (
                            <span title={u.username} className="flex items-center gap-1.5 min-w-0">
                              <span className="truncate">{u.username}</span>
                              <Badge variant="outline">выкл</Badge>
                            </span>
                          ) : (
                            <Link to={`/users/${u.username}`} state={{ from: usersListUrl }} onClick={saveScrollPosition} title={u.username} className="block truncate text-accent hover:underline">{u.username}</Link>
                          )}
                          {u.notes && (
                            <span title={u.notes} className="block truncate text-xs font-normal text-text-secondary">{u.notes}</span>
                          )}
                        </TableCell>
                        <TableCell>
                          {off
                            ? <span className="text-xs text-text-secondary">выключен</span>
                            : linksPending
                            ? <span className="text-xs text-text-secondary">…</span>
                            : <ProxyLinkButtons links={buildProxyLinks(u.links, webStatus ?? undefined)} />}
                        </TableCell>
                        <TableCell>
                          <Badge variant={u.current_connections > 0 ? 'default' : 'outline'}>
                            {u.current_connections}
                          </Badge>
                        </TableCell>
                        <TableCell>
                          <span className="text-sm">{u.active_unique_ips}</span>
                          {u.max_unique_ips != null && u.max_unique_ips > 0 && (
                            <span className="text-xs text-text-secondary ml-1">/ {u.max_unique_ips}</span>
                          )}
                        </TableCell>
                        <TableCell>
                          <Badge variant="outline">{formatBytes(u.total_octets)}</Badge>
                        </TableCell>
                        <TableCell>
                          {u.total_bytes !== undefined ? (
                            <span className="text-sm">{formatBytes(u.total_bytes)}</span>
                          ) : (
                            <span className="text-text-secondary">-</span>
                          )}
                        </TableCell>
                        <TableCell>
                          <QuotaCell user={u} entry={quotaByUser.get(u.username)} />
                        </TableCell>
                        <TableCell>
                          {u.expiration_rfc3339 ? (
                            <span className="text-xs">{new Date(u.expiration_rfc3339).toLocaleDateString()}</span>
                          ) : (
                            <span className="text-text-secondary">-</span>
                          )}
                        </TableCell>
                        <TableCell className="text-right">
                          <div className="flex justify-end gap-1">
                            {quotaSupported && !!u.data_quota_bytes && (
                              <button
                                onClick={() => setResetUser(u.username)}
                                title="Сбросить квоту"
                                className="p-1.5 rounded text-text-secondary hover:text-accent hover:bg-surface-hover"
                              >
                                <RotateCcw size={14} />
                              </button>
                            )}
                            {mtproxylEnabled && (
                              <button
                                onClick={() => (off ? handleToggle(u.username, true) : setDisableUser(u.username))}
                                disabled={toggling}
                                title={off ? 'Включить' : 'Выключить'}
                                className="p-1.5 rounded text-text-secondary hover:text-accent hover:bg-surface-hover disabled:opacity-40"
                              >
                                {off ? <Power size={14} /> : <PowerOff size={14} />}
                              </button>
                            )}
                            {(!off || usersOwnedByMtproxyl) && (
                              <button
                                onClick={() => setEditUser(u)}
                                title="Изменить"
                                className="p-1.5 rounded text-text-secondary hover:text-accent hover:bg-surface-hover"
                              >
                                <Pencil size={14} />
                              </button>
                            )}
                            <button
                              onClick={() => setDeleteUser(u.username)}
                              title="Удалить"
                              className="p-1.5 rounded text-text-secondary hover:text-danger hover:bg-surface-hover"
                            >
                              <Trash2 size={14} />
                            </button>
                          </div>
                        </TableCell>
                      </TableRow>
                    );
                  })
                )}
              </TableBody>
            </Table>
          </div>
        </div>

        {/* Cards (всегда на мобильных/планшетах, на десктопе — в режиме «Карточки») */}
        <div className={cn(
          'grid grid-cols-1 gap-3 sm:grid-cols-2 xl:grid-cols-3',
          desktopView === 'table' && 'lg:hidden',
        )}>
          {pagedUsers.length === 0 ? (
            <div className="col-span-full text-center text-text-secondary py-8 bg-surface border border-border rounded-xl">
              {search || statusFilter !== 'all' ? 'Пользователи не найдены' : 'Пользователи не заданы'}
            </div>
          ) : (
            pagedUsers.map((u) => {
              return (
                <UserCard
                  key={u.username}
                  username={u.username}
                  detailHref={`/users/${u.username}`}
                  detailState={{ from: usersListUrl }}
                  onOpenDetail={saveScrollPosition}
                  connections={u.current_connections}
                  activeUniqueIps={u.active_unique_ips}
                  maxUniqueIps={u.max_unique_ips}
                  totalTraffic={u.total_octets}
                  accumulatedTraffic={u.total_bytes}
                  online={u.current_connections > 0}
                  disabled={!u.enabled}
                  notes={u.notes}
                  expiration={u.expiration_rfc3339}
                  linksPending={linksPending}
                  links={linksPending || !u.enabled ? [] : buildProxyLinks(u.links, webStatus ?? undefined)}
                  onEdit={!u.enabled && !usersOwnedByMtproxyl ? undefined : () => setEditUser(u)}
                  onToggle={mtproxylEnabled
                    ? () => (u.enabled ? setDisableUser(u.username) : handleToggle(u.username, true))
                    : undefined}
                  onDelete={() => setDeleteUser(u.username)}
                  quotaUsed={quotaByUser.get(u.username)?.used_bytes}
                  quotaLimit={quotaByUser.get(u.username)?.data_quota_bytes}
                  onResetQuota={
                    quotaSupported && !!u.data_quota_bytes
                      ? () => setResetUser(u.username)
                      : undefined
                  }
                />
              );
            })
          )}
        </div>

        {/* Pagination */}
        {sortedUsers.length > 0 && (
          <div className="flex flex-col sm:flex-row items-center justify-between gap-3 text-sm text-text-secondary">
            <div className="flex items-center gap-2">
              <span>Показывать</span>
              <select
                value={perPage}
                onChange={(e) => handlePerPageChange(Number(e.target.value))}
                aria-label="Количество пользователей на странице"
                className="rounded-lg border border-border bg-surface px-2.5 py-1.5 text-sm text-text-primary focus:outline-none focus:ring-2 focus:ring-accent/50"
              >
                {[10, 25, 50, 100].map((n) => (
                  <option key={n} value={n}>{n}</option>
                ))}
                <option value={0}>Все</option>
              </select>
              <span className="tabular-nums">
                из {sortedUsers.length}
                {(search || statusFilter !== 'all') && ` (всего ${mergedUsers.length})`}
              </span>
            </div>
            {!showAll && totalPages > 1 && (
              <div className="flex items-center gap-1.5">
                <button
                  type="button"
                  onClick={() => setPage(1)}
                  disabled={safePage <= 1}
                  aria-label="Первая страница"
                  className="p-2 rounded-lg border border-border bg-surface hover:bg-surface-hover disabled:opacity-40 disabled:cursor-not-allowed"
                >
                  <ChevronsLeft size={16} />
                </button>
                <button
                  type="button"
                  onClick={() => setPage((p) => Math.max(1, p - 1))}
                  disabled={safePage <= 1}
                  aria-label="Предыдущая страница"
                  className="p-2 rounded-lg border border-border bg-surface hover:bg-surface-hover disabled:opacity-40 disabled:cursor-not-allowed"
                >
                  <ChevronLeft size={16} />
                </button>
                <span className="px-2 tabular-nums font-medium text-text-primary">{safePage} / {totalPages}</span>
                <button
                  type="button"
                  onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
                  disabled={safePage >= totalPages}
                  aria-label="Следующая страница"
                  className="p-2 rounded-lg border border-border bg-surface hover:bg-surface-hover disabled:opacity-40 disabled:cursor-not-allowed"
                >
                  <ChevronRight size={16} />
                </button>
                <button
                  type="button"
                  onClick={() => setPage(totalPages)}
                  disabled={safePage >= totalPages}
                  aria-label="Последняя страница"
                  className="p-2 rounded-lg border border-border bg-surface hover:bg-surface-hover disabled:opacity-40 disabled:cursor-not-allowed"
                >
                  <ChevronsRight size={16} />
                </button>
              </div>
            )}
          </div>
        )}
      </div>

      <UserFormDialog
        open={createOpen}
        onClose={() => setCreateOpen(false)}
        onSubmit={handleCreate}
        initialData={userDefaults}
        mode="create"
        notesEditable={usersOwnedByMtproxyl}
        adTagEditable={adTagSupported}
        engine={usersOwnedByMtproxyl ? engineKind : 'telemt'}
      />

      <UserFormDialog
        open={!!editUser}
        onClose={() => setEditUser(null)}
        onSubmit={handleEdit}
        initialData={editUser ?? undefined}
        mode="edit"
        currentSecret={extractSecret(editUser?.links)}
        secretRotateOnly={usersOwnedByMtproxyl}
        usernameEditable={mtproxylEnabled}
        initialRate={editRate}
        notesEditable={usersOwnedByMtproxyl}
        adTagEditable={adTagSupported}
        engine={usersOwnedByMtproxyl ? engineKind : 'telemt'}
        initialDevices={editDevices}
        initialDomain={editMtdd?.tls_domain ?? ''}
        initialCanary={Boolean(editMtdd?.canary)}
      />

      <ConfirmDialog
        open={!!deleteUser}
        onClose={() => setDeleteUser(null)}
        onConfirm={handleDelete}
        title="Удаление пользователя"
        message={`Удалить пользователя «${deleteUser}»? Действие необратимо.`}
        loading={deleting}
      />

      <ConfirmDialog
        open={!!disableUser}
        onClose={() => setDisableUser(null)}
        onConfirm={() => disableUser && handleToggle(disableUser, false)}
        title="Выключение пользователя"
        message={`Выключить «${disableUser}»? Его подключения оборвутся, ссылки перестанут работать до включения. Секрет и лимиты сохранятся.`}
        confirmLabel="Выключить"
        loadingLabel="Выключение…"
        loading={toggling}
      />

      <ConfirmDialog
        open={!!resetUser}
        onClose={() => setResetUser(null)}
        onConfirm={handleResetQuota}
        title="Сбросить квоту"
        message={`Сбросить счётчик квоты для «${resetUser}»? Израсходованный трафик обнулится.`}
        confirmLabel="Сбросить"
        loadingLabel="Сброс…"
        confirmVariant="default"
        loading={resetting}
      />

      <ConfirmDialog
        open={resetAllOpen}
        onClose={() => setResetAllOpen(false)}
        onConfirm={handleResetAllQuotas}
        title="Сброс всех квот"
        message={`Сбросить счётчик квоты у всех пользователей с квотой (${quotaUsers.length})? Израсходованный трафик обнулится у каждого. Отправляется по одному запросу на пользователя.`}
        confirmLabel="Сбросить всё"
        loadingLabel="Сброс…"
        confirmVariant="default"
        loading={resettingAll}
      />
    </div>
  );
}
