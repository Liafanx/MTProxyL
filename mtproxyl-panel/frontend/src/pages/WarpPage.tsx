import { usePageRead } from '@/hooks/usePageRequests';
import { usePolling } from '@/hooks/usePolling';
import { useCallback, useEffect, useState } from 'react';
import { Waypoints, RefreshCw, Search } from 'lucide-react';
import { Header } from '@/components/layout/Header';
import { Card } from '@/components/ui/card';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { CollapsibleSection } from '@/components/CollapsibleSection';
import { ErrorAlert } from '@/components/ErrorAlert';
import { OperationProgress } from '@/components/OperationProgress';
import { useConfirm } from '@/hooks/useConfirm';
import { useMtproxylOperation } from '@/hooks/useMtproxyl';
import {
  egressApi,
  otherEgress,
  warpApi,
  type MtproxylOperation,
  type WarpPreflight,
  type WarpScanResult,
  type WarpStatus,
} from '@/lib/api';
import { cn } from '@/lib/utils';

type WarpMode = 'socks' | 'iface' | 'upstream';
type EnableReview = {
  mode: WarpMode;
  preflight: WarpPreflight;
  disableMiddleProxy: boolean;
  disableDefaultUpstreams: boolean;
  /** Выключить донор или свой AWG — пользователь согласился. */
  replace: boolean;
};

/** Маршрут до Telegram через WARP. */
export function WarpPage() {
  const confirm = useConfirm();
  const [status, setStatus] = useState<WarpStatus | null>(null);
  const [scan, setScan] = useState<WarpScanResult | null>(null);
  const [unsupported, setUnsupported] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [scanError, setScanError] = useState<string | null>(null);
  const [scanMode, setScanMode] = useState<'upstream' | 'iface'>('upstream');
  const [enableReview, setEnableReview] = useState<EnableReview | null>(null);

  const beginRead = usePageRead();
  const load = useCallback(async () => {
    const signal = beginRead();
    if (signal.aborted) return;
    setLoading(true);
    try {
      const res = await warpApi.status(signal);
      if (signal.aborted) return;
      if (!res.supported) {
        setUnsupported(res.message || 'Возможность недоступна');
        setStatus(null);
      } else {
        setUnsupported(null);
        setStatus(res.status ?? null);
        // Результат разведки — вспомогательный: его отсутствие не ошибка.
        try {
          const sc = await warpApi.lastScan(signal);
          if (signal.aborted) return;
          setScan(sc.supported ? sc.scan ?? null : null);
          setScanError(null);
        } catch (e) {
          if (!signal.aborted) setScanError(e instanceof Error ? e.message : 'Не удалось прочитать результаты разведки');
        }
      }
      setError(null);
    } catch (e) {
      if (!signal.aborted) setError(e instanceof Error ? e.message : 'Не удалось получить состояние');
    } finally {
      if (!signal.aborted) setLoading(false);
    }
  }, [beginRead]);

  useEffect(() => {
    void load();
  }, [load]);

  const { operation, start, dismiss, running } = useMtproxylOperation(load, ['warp:']);

  const progress = usePolling(warpApi.lastScan, 3000, undefined, running && !!operation?.name?.startsWith('warp:scan'));
  useEffect(() => {
    if (!running) return;
    if (progress.error) setScanError(progress.error.message);
    else if (progress.data) {
      setScan(progress.data.scan ?? null);
      setScanError(null);
    }
  }, [progress.data, progress.error, running]);

  // Всё, кроме настроек, идёт фоновой операцией: разведка занимает минуты.
  const act = async (fn: () => Promise<MtproxylOperation>) => {
    setBusy(true);
    setError(null);
    try {
      start(await fn());
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Команда не выполнилась');
    } finally {
      setBusy(false);
    }
  };

  const prepareEnable = async (mode: WarpMode) => {
    setBusy(true);
    setError(null);
    try {
      const eg = await egressApi.get().catch(() => null);
      const other = otherEgress(eg?.egress, 'warp');
      if (other && !await confirm({
        title: 'Переключить выход на WARP',
        message: `Сейчас включён ${other}. Выключить его и включить WARP?`,
        confirmLabel: 'Переключить на WARP',
        variant: 'default',
      })) return;
      const replace = Boolean(other);
      const preflight = await warpApi.preflight(mode);
      if (preflight.middle_proxy_enabled || preflight.default_upstreams.length || preflight.manual_engine_config) {
        setEnableReview({
          mode,
          preflight,
          disableMiddleProxy: false,
          disableDefaultUpstreams: false,
          replace,
        });
      } else {
        start(await warpApi.enable(mode, { replace }));
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось проверить условия включения WARP');
    } finally {
      setBusy(false);
    }
  };

  const scanAll = async () => {
    setBusy(true);
    setError(null);
    try {
      await warpApi.save({ location: '', endpoint: '' });
      start(await warpApi.scan(scanMode));
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось запустить разведку без фильтра');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div>
      <Header title="Telegram через WARP" refreshing={loading} onRefresh={load} />

      <div className="p-4 lg:p-6 space-y-4 lg:space-y-6">
        <p className="text-sm text-text-secondary max-w-3xl">
          Нужно там, где Telegram с сервера недоступен. В A/B WARP направляет
          подсети Telegram; в C — исходящие соединения telemt. Клиенты приходят
          на сервер как раньше. Эндпоинты ищет{' '}
          <a
            href="https://github.com/vernette/warpscout"
            target="_blank"
            rel="noopener noreferrer"
            className="text-accent hover:underline"
          >
            warpscout
          </a>
          , правила ставит MTProxyL.
        </p>

        {error && <ErrorAlert message={error} onRetry={load} />}
        {scanError && <ErrorAlert message={scanError} onRetry={load} />}
        <OperationProgress operation={operation} onDismiss={dismiss} />

        {unsupported && <Card className="p-6 text-sm text-text-secondary">{unsupported}</Card>}

        {status && (
          <>
            <StateCard status={status} />

            <SettingsForm status={status} onSaved={load} disabled={busy || running} />

            <Card className="p-4 space-y-3">
              <div className="text-sm font-medium text-text-primary">Включение</div>
              <p className="text-xs text-text-secondary">
                Сохранённый рабочий адрес используется без новой разведки. Если адреса нет,
                MTProxyL выполнит быструю проверку: до 2 адресов на подсеть.
                Расширенная разведка ниже проверяет больше адресов и портов.
              </p>
              <div className="flex flex-wrap items-center gap-2 [&>button]:max-w-full [&>button]:whitespace-normal [&>button]:py-1.5">
                <Button
                  onClick={() => void prepareEnable('socks')}
                  disabled={busy || running}
                  variant={status.enabled && status.mode === 'socks' ? 'default' : 'outline'}
                  size="sm"
                  className="gap-2"
                >
                  <Waypoints size={14} /> A — SOCKS5 + redsocks (совместимость)
                </Button>
                <Button
                  onClick={() => void prepareEnable('iface')}
                  disabled={busy || running}
                  variant={status.enabled && status.mode === 'iface' ? 'default' : 'outline'}
                  size="sm"
                  className="gap-2"
                >
                  <Waypoints size={14} /> B — WireGuard (меньше CPU)
                </Button>
                <Button
                  onClick={() => void prepareEnable('upstream')}
                  disabled={busy || running}
                  variant={status.enabled && status.mode === 'upstream' ? 'default' : 'outline'}
                  size="sm"
                  className="gap-2"
                >
                  <Waypoints size={14} /> C — upstream движка (рекомендуем)
                </Button>
                <Button
                  onClick={() => void act(() => warpApi.disable())}
                  disabled={busy || running || !status.enabled}
                  variant="outline"
                  size="sm"
                >
                  Выключить
                </Button>
                <Button
                  onClick={() => void act(() => warpApi.scan(scanMode))}
                  disabled={busy || running}
                  variant="outline"
                  size="sm"
                  className="gap-2"
                >
                  <Search size={14} /> Быстрая разведка{status.location ? `: ${status.location}` : ''}
                </Button>
                <Button
                  onClick={() => void act(() => warpApi.scan(scanMode, true))}
                  disabled={busy || running}
                  variant="outline"
                  size="sm"
                  className="gap-2"
                >
                  <Search size={14} /> Расширенная разведка (адреса и порты)
                </Button>
                <select
                  aria-label="Протокол разведки WARP"
                  value={scanMode}
                  onChange={(e) => setScanMode(e.target.value as 'upstream' | 'iface')}
                  disabled={busy || running}
                  className="h-8 rounded-md border border-border bg-surface px-2 text-xs text-text-primary"
                >
                  <option value="upstream">Проверять {status.proto} (A/C)</option>
                  <option value="iface">Проверять обычный WG (B)</option>
                </select>
                {(status.location || status.endpoint) && (
                  <Button onClick={() => void scanAll()} disabled={busy || running}
                    variant="outline" size="sm" className="gap-2">
                    <Search size={14} /> Снять фильтр и разведать всё
                  </Button>
                )}
                <Button
                  onClick={() => void act(() => warpApi.reapply())}
                  disabled={busy || running || !status.enabled}
                  variant="outline"
                  size="sm"
                  className="gap-2"
                >
                  <RefreshCw size={14} /> Переприменить правила
                </Button>
              </div>
              <div className="flex flex-wrap gap-2">
                <Button size="sm" variant="outline" disabled={busy || running || !status.enabled}
                  onClick={() => void act(warpApi.apply)}>Применить сохранённый выбор</Button>
                <Button size="sm" variant="outline" disabled={busy || running || !status.enabled}
                  onClick={() => void act(warpApi.recover)}>Восстановить туннель</Button>
                <Button size="sm" variant="outline" disabled={busy || running}
                  onClick={() => void act(warpApi.install)}>Обновить warpscout</Button>
                <Button size="sm" variant="outline" disabled={busy || running}
                  onClick={() => void act(() => warpApi.watchdog(!status.watchdog_enabled))}>
                  Автовосстановление: {status.watchdog_enabled
                    ? status.enabled ? 'включено' : 'запустится вместе с WARP'
                    : 'выключено'}
                </Button>
              </div>
              {enableReview && (
                <EnableReviewCard
                  review={enableReview}
                  busy={busy || running}
                  onChange={setEnableReview}
                  onCancel={() => setEnableReview(null)}
                  onConfirm={() => {
                    const review = enableReview;
                    setEnableReview(null);
                    void act(() => warpApi.enable(review.mode, {
                      disableMiddleProxy: review.disableMiddleProxy,
                      disableDefaultUpstreams: review.disableDefaultUpstreams,
                      replace: review.replace,
                    }));
                  }}
                />
              )}
              <WarningMe />
            </Card>

            <ScanResults
              scan={scan}
              exclude={status.exclude}
              busy={busy || running}
              onPick={async (patch) => {
                setBusy(true);
                setError(null);
                try {
                  await warpApi.save(patch);
                  await load();
                } catch (e) {
                  setError(e instanceof Error ? e.message : 'Не удалось сохранить');
                } finally {
                  setBusy(false);
                }
              }}
            />

            <VariantsHelp />
          </>
        )}
      </div>
    </div>
  );
}

function EnableReviewCard({
  review,
  busy,
  onChange,
  onCancel,
  onConfirm,
}: {
  review: EnableReview;
  busy: boolean;
  onChange: (review: EnableReview) => void;
  onCancel: () => void;
  onConfirm: () => void;
}) {
  const p = review.preflight;
  const middleBlocked = p.middle_proxy_enabled && !p.can_disable_middle_proxy;
  const routesBlocked = p.default_upstreams.length > 0 && !p.can_disable_default_upstreams;
  const ready =
    !middleBlocked &&
    !routesBlocked &&
    (!p.middle_proxy_enabled || review.disableMiddleProxy) &&
    (!p.default_upstreams.length || review.disableDefaultUpstreams);

  return (
    <div className="rounded-md border border-warning/40 bg-warning/5 p-3 space-y-3 text-sm">
      <div className="font-medium text-text-primary">Перед включением варианта {review.mode}</div>

      {p.middle_proxy_enabled && (
        <label className="flex items-start gap-2">
          <input
            type="checkbox"
            className="mt-1"
            checked={review.disableMiddleProxy}
            disabled={busy || !p.can_disable_middle_proxy}
            onChange={(e) => onChange({ ...review, disableMiddleProxy: e.target.checked })}
          />
          <span>
            <span className="block text-text-primary">Разрешаю выключить middle proxy</span>
            <span className="block text-xs text-text-secondary">
              WARP несовместим с ME. Движок перейдёт на прямую маршрутизацию,
              рекламная метка перестанет действовать. При выключении WARP ME автоматически не включается.
            </span>
          </span>
        </label>
      )}

      {p.default_upstreams.length > 0 && (
        <label className="flex items-start gap-2">
          <input
            type="checkbox"
            className="mt-1"
            checked={review.disableDefaultUpstreams}
            disabled={busy || !p.can_disable_default_upstreams}
            onChange={(e) => onChange({ ...review, disableDefaultUpstreams: e.target.checked })}
          />
          <span>
            <span className="block text-text-primary">
              Разрешаю временно выключить маршруты: {p.default_upstreams.join(', ')}
            </span>
            <span className="block text-xs text-text-secondary">
              Иначе часть соединений варианта C пойдёт мимо WARP. Эти маршруты
              включатся обратно при выключении WARP.
            </span>
          </span>
        </label>
      )}

      {middleBlocked && (
        <p className="text-xs text-warning">
          Панель не владеет конфигурацией движка. Выключите use_middle_proxy в конфиге цели,
          перезапустите её и повторите включение.
        </p>
      )}
      {routesBlocked && (
        <p className="text-xs text-warning">
          Маршруты цели нужно отключить в её конфигурации вручную.
        </p>
      )}
      {p.manual_engine_config && !middleBlocked && (
        <p className="text-xs text-warning">
          В режиме Reanimator панель поднимет туннель, но маршрут нужно добавить в конфиг
          цели вручную. Команда покажет необходимые параметры в журнале операции.
        </p>
      )}

      <div className="flex gap-2">
        <Button size="sm" disabled={busy || !ready} onClick={onConfirm}>Продолжить включение</Button>
        <Button size="sm" variant="outline" disabled={busy} onClick={onCancel}>Отмена</Button>
      </div>
    </div>
  );
}

// Результаты последней разведки: без них локацию приходилось искать
// warpscout'ом в консоли и вписывать в настройки руками.
function ScanResults({
  scan,
  exclude,
  busy,
  onPick,
}: {
  scan: WarpScanResult | null;
  /** undefined — установленный MTProxyL не умеет исключать узлы. */
  exclude?: string;
  busy: boolean;
  onPick: (patch: { location?: string; endpoint?: string; exclude?: string }) => Promise<void>;
}) {
  const [visibleCount, setVisibleCount] = useState(20);
  useEffect(() => { setVisibleCount(20); }, [scan?.scanned_at]);
  const excluded = excludeList(exclude);
  const setExcluded = (nodes: string[]) => void onPick({ exclude: nodes.join(',') });
  const excludedBlock = exclude !== undefined && (
    <ExcludedNodes
      scan={scan}
      excluded={excluded}
      busy={busy}
      onRestore={(node) => setExcluded(excluded.filter((x) => x !== node))}
    />
  );
  if (!scan || scan.nodes.length === 0) {
    return (
      <Card className="p-4 space-y-2">
        <div className="text-sm font-medium text-text-primary">Результаты разведки</div>
        <p className="text-xs text-text-secondary">
          {scan?.status === 'running' ? 'Разведка выполняется. Рабочий туннель не переключается.'
            : scan?.status === 'error'
              ? `${scan.error || 'Ошибка разведки. Подробности — в журнале операции.'}${scan.proto === 'wg' ? ' Для B нужен обычный WireGuard; при его блокировке используйте C с awg.' : ''}`
            : scan?.scanned_at ? scan.proto === 'wg'
              ? 'Обычный WireGuard не нашёл рабочий адрес. Снимите фильтр или используйте C с awg.'
              : 'Рабочих узлов не найдено. Проверьте протокол и фильтр локации.'
            : 'Разведки ещё не было. Нажмите «Разведка», чтобы получить список узлов.'}
        </p>
        {scan?.filter && (
          <Button size="sm" variant="outline" disabled={busy}
            onClick={() => void onPick({ location: '', endpoint: '' })}>
            Снять фильтр {scan.filter} (затем запустить разведку)
          </Button>
        )}
        {excludedBlock}
      </Card>
    );
  }
  const when = scan.scanned_at ? new Date(scan.scanned_at * 1000).toLocaleString('ru-RU') : '—';
  return (
    <Card className="p-4 space-y-3">
      <div className="flex flex-wrap items-baseline gap-2">
        <div className="text-sm font-medium text-text-primary">Результаты разведки</div>
        <span className="text-xs text-text-secondary">
          {when}
          {` · адресов: ${scan.nodes.length}`}
          {scan.proto ? ` · ${scan.proto}` : ''}
          {scan.filter ? ` · фильтр ${scan.filter}` : ''}
          {scan.depth ? ` · ${scan.depth === 'deep' ? 'расширенная' : 'быстрая'}` : ''}
        </span>
      </div>
      <div className="overflow-x-auto">
        <table className="w-full text-sm">
          <thead>
            <tr className="text-left text-xs text-text-secondary">
              <th className="py-1 pr-3 font-medium">Узел</th>
              <th className="py-1 pr-3 font-medium">Город узла</th>
              <th className="py-1 pr-3 font-medium">Cloudflare loc</th>
              <th className="py-1 pr-3 font-medium">Пинг</th>
              <th className="py-1 pr-3 font-medium">Эндпоинт</th>
              <th className="py-1 font-medium">Выбрать</th>
            </tr>
          </thead>
          <tbody>
            {scan.nodes.slice(0, visibleCount).map((n) => (
              <tr key={n.node + n.endpoint} className="border-t border-border">
                <td className="py-1.5 pr-3 font-mono">{n.node}{n.endpoint === scan.best_endpoint && ' ★'}</td>
                <td className="py-1.5 pr-3">{n.location}</td>
                <td className="py-1.5 pr-3 font-mono">{n.region}</td>
                <td className="py-1.5 pr-3 whitespace-nowrap">{n.tunnel_ping || n.ping}{n.loss && ` · потери ${n.loss}`}</td>
                <td className="py-1.5 pr-3 font-mono">{n.endpoint}</td>
                <td className="py-1.5">
                  <div className="flex flex-wrap gap-1.5">
                    <Button
                      size="sm"
                      variant="outline"
                      disabled={busy}
                      onClick={() => void onPick({ location: n.node, endpoint: '' })}
                    >
                      Выбрать узел {n.node} и этот адрес
                    </Button>
                    <Button
                      size="sm"
                      variant="outline"
                      disabled={busy}
                      onClick={() => void onPick({ endpoint: n.endpoint, location: scan.filter || '' })}
                    >
                      Использовать этот адрес
                    </Button>
                    {exclude !== undefined && (
                      <Button
                        size="sm"
                        variant="outline"
                        disabled={busy}
                        onClick={() => setExcluded([...excluded, n.node.toUpperCase()])}
                      >
                        Исключить узел {n.node}
                      </Button>
                    )}
                  </div>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <p className="text-xs text-text-secondary">
        {visibleCount < scan.nodes.length && <Button size="sm" variant="outline" onClick={() => setVisibleCount(n => n + 20)}>Показать ещё адреса ({scan.nodes.length - visibleCount})</Button>}
        {' '}★ — рекомендованный адрес. Выбор сохраняется отдельно; для работающего WARP нажмите «Применить сохранённый выбор».{' '}
        «Выбирать узел» сохраняет код узла Cloudflare и снимает точный адрес: при
        следующей разведке MTProxyL сможет взять другой IP или порт, ведущий на этот
        узел. «Использовать этот адрес» фиксирует показанный IP:порт и позволяет
        запускаться без полной разведки; если он перестанет отвечать, MTProxyL ищет замену
        с учётом сохранённого фильтра. Код и город — физический узел Cloudflare;
        <code>loc</code> — геометка выходного IP, она может указывать другую страну.
      </p>
      {excludedBlock}
    </Card>
  );
}

function excludeList(exclude?: string): string[] {
  return (exclude ?? '').split(',').map((x) => x.trim().toUpperCase()).filter(Boolean);
}

/** Исключённые узлы: найденные разведкой и просто записанные в список. */
function ExcludedNodes({
  scan,
  excluded,
  busy,
  onRestore,
}: {
  scan: WarpScanResult | null;
  excluded: string[];
  busy: boolean;
  onRestore: (node: string) => void;
}) {
  if (excluded.length === 0) {
    return <p className="text-xs text-text-secondary">Исключённых узлов нет.</p>;
  }
  const found = new Map<string, number>();
  for (const n of scan?.excluded ?? []) {
    const key = n.node.toUpperCase();
    found.set(key, (found.get(key) ?? 0) + 1);
  }
  return (
    <div className="space-y-2 border-t border-border pt-3">
      <div className="text-xs font-medium text-text-primary">Исключены из выбора</div>
      <div className="flex flex-wrap gap-2">
        {excluded.map((node) => (
          <span key={node} className="inline-flex items-center gap-2 rounded-md border border-border px-2 py-1 text-xs">
            <span className="font-mono">{node}</span>
            <span className="text-text-secondary">
              {found.get(node) ? `найдено адресов: ${found.get(node)}` : 'в разведке не встречался'}
            </span>
            <Button size="sm" variant="outline" disabled={busy} onClick={() => onRestore(node)}>
              Вернуть
            </Button>
          </span>
        ))}
      </div>
      <p className="text-[11px] text-text-secondary/80">
        Исключённые узлы не выбираются разведкой и автовосстановлением. Вернуть
        узел можно без новой разведки: его адреса сохраняются.
      </p>
    </div>
  );
}

function StateCard({ status }: { status: WarpStatus }) {
  const variant =
    status.mode === 'iface'
      ? 'B — интерфейс WireGuard'
      : status.mode === 'upstream'
        ? 'C — socks5-upstream движка'
        : 'A — SOCKS5 + redsocks';
  const working =
    status.enabled &&
    status.exit.confirmed &&
    status.health?.result !== 'unhealthy' &&
    status.health?.result !== 'failed' &&
    (status.mode === 'upstream' ? status.socks_active : status.nft_applied);

  return (
    <Card className="p-4 space-y-3">
      <div className="flex items-center justify-between gap-3 flex-wrap">
        <div className="text-sm">
          <span className="text-text-primary font-medium">
            {status.enabled ? `Включён, вариант ${variant}` : 'Выключен'}
          </span>
          <div className="text-xs text-text-secondary mt-0.5">
            {status.enabled
              ? working
                ? 'Cloudflare подтверждает туннель; доступность Telegram проверяет watchdog'
                : 'Туннель или маршрут WARP не подтверждён'
              : 'Трафик до Telegram идёт напрямую'}
          </div>
        </div>
        <Badge variant={status.enabled ? (working ? 'success' : 'warning') : 'outline'}>
          {status.enabled ? (working ? 'работает' : 'проверьте') : 'выключен'}
        </Badge>
      </div>

      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 text-sm">
        <Cell label="Выход" value={status.exit.confirmed ? `${status.exit.ip}` : '—'} />
        <Cell
          label="GeoIP WARP и узел Cloudflare"
          value={status.exit.confirmed
            ? `loc ${status.exit.loc} · узел ${status.exit.colo}`
            : '—'}
        />
        <Cell label="Рабочий эндпоинт" value={status.enabled ? status.active_endpoint || '—' : '—'} />
        <Cell label="Закреплённый адрес" value={status.endpoint || 'автовыбор'} />
        <Cell label="Протокол туннеля" value={status.active_proto || status.proto} />
        {status.mtu !== undefined && <Cell label="MTU туннеля" value={status.enabled && status.active_mtu != null ? String(status.active_mtu) : '—'} />}
        <Cell label="Последняя проверка" value={status.health?.checked_at ? new Date(status.health.checked_at * 1000).toLocaleString('ru-RU') : '—'} />
        <Cell label="Восстановление" value={status.health?.last_recovery_at ? new Date(status.health.last_recovery_at * 1000).toLocaleString('ru-RU') : 'не требовалось'} />
        {status.health?.error && <Cell label="Причина сбоя" value={status.health.error} />}
        <Cell
          label="Уведено пакетов"
          value={status.matched_packets.toLocaleString('ru-RU')}
        />
        <Cell label="Подсетей Telegram" value={String(status.cidr_count)} />
        <Cell
          label={status.mode === 'iface' ? 'Интерфейс' : 'Туннель'}
          value={
            status.mode === 'iface'
              ? status.iface_active
                ? 'поднят'
                : 'нет'
              : status.mode === 'upstream'
                ? status.socks_active
                  ? 'socks ✓'
                  : 'socks ✗'
                : `${status.socks_active ? 'socks ✓' : 'socks ✗'} · ${
                    status.redirect_active ? 'redsocks ✓' : 'redsocks ✗'
                  }`
          }
        />
        <Cell label="warpscout" value={status.installed ? status.version || 'установлен' : 'нет'} />
      </div>
    </Card>
  );
}

function Cell({ label, value }: { label: string; value: string }) {
  return (
    <div className="min-w-0">
      <div className="text-xs text-text-secondary">{label}</div>
      <div className="text-text-primary truncate" title={value}>
        {value}
      </div>
    </div>
  );
}

/** Про несовместимость с ME полезнее прочитать до включения, а не после. */
function WarningMe() {
  return (
    <p className="text-xs text-warning/90">
      WARP работает только с прямой маршрутизацией движка. Если включён middle proxy
      (<code>use_middle_proxy</code>), перед запуском появится отдельное согласие на его
      отключение. Для варианта C панель также покажет маршруты без области, которые
      нужно временно выключить, чтобы весь трафик Telegram шёл через WARP.
    </p>
  );
}

function VariantsHelp() {
  return (
    <CollapsibleSection title="Чем отличаются варианты" defaultOpen={false}>
      <div className="space-y-3 text-sm">
        <div>
          <div className="text-text-primary font-medium">Вариант A — SOCKS5 warpscout + redsocks</div>
          <p className="text-xs text-text-secondary mt-1">
            Туннель поднимает сам warpscout, ядро ни при чём. Умеет обфускацию
            (awg, masque) — проходит там, где обычный WireGuard режут по сигнатуре
            рукопожатия. Туннель один, без встроенного переподключения: systemd
            повторяет тот же адрес, watchdog при необходимости ищет замену. Redsocks
            добавляет ещё один процесс и точку отказа; заворачивается только TCP.
          </p>
        </div>
        <div>
          <div className="text-text-primary font-medium">Вариант B — интерфейс WireGuard</div>
          <p className="text-xs text-text-secondary mt-1">
            Обычный wg-туннель в ядре, маршрут выбирается по метке. Переподключается
            сам, лишних процессов нет. Подводные камни: только чистый WireGuard — там,
            где его блокируют по сигнатуре, рукопожатия не будет вовсе; нужен модуль
            ядра wireguard и пакет wireguard-tools.
          </p>
        </div>
        <div>
          <div className="text-text-primary font-medium">Вариант C — socks5-upstream движка</div>
          <p className="text-xs text-text-secondary mt-1">
            Правил в ядре нет вовсе: туннель поднимает warpscout, а telemt сам ходит
            через него по своему конфигу. Самый простой путь, если движок наш — в
            режиме менеджера MTProxyL пропишет маршрут сам. У чужой цели реаниматора
            он поднимет туннель и покажет в логе операции, что дописать в её конфиг.
            Подводные камни: через socks уходит весь исходящий трафик движка, и
            локальный mask-бэкенд приходится возвращать на прямой маршрут отдельной
            областью.
          </p>
        </div>
        <p className="text-xs text-text-secondary">
          Свой telemt — C. Если обычный WireGuard проходит и важна нагрузка CPU — B.
          A оставлен для совместимости; при блокировке WG выбирайте C с awg.
        </p>
      </div>
    </CollapsibleSection>
  );
}

function SettingsForm({ status, onSaved, disabled }: { status: WarpStatus; onSaved: () => void; disabled: boolean }) {
  const [location, setLocation] = useState(status.location);
  const [endpoint, setEndpoint] = useState(status.endpoint);
  const [proto, setProto] = useState(status.proto);
  const [exclude, setExclude] = useState(status.exclude ?? '');
  const [mtu, setMtu] = useState(String(status.mtu ?? 1280));
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);

  useEffect(() => {
    setLocation(status.location);
    setEndpoint(status.endpoint);
    setProto(status.proto);
    setExclude(status.exclude ?? '');
    setMtu(String(status.mtu ?? 1280));
  }, [status.location, status.endpoint, status.proto, status.exclude, status.mtu]);

  const save = async () => {
    if (status.mtu !== undefined && (!/^\d{4}$/.test(mtu) || Number(mtu) < 1000 || Number(mtu) > 1500)) {
      setError('MTU: введите целое число от 1000 до 1500. По умолчанию — 1280.');
      setSaved(false);
      return;
    }
    setSaving(true);
    setError(null);
    setSaved(false);
    try {
      await warpApi.save({
        location: location.trim(),
        endpoint: endpoint.trim(),
        proto,
        // Старый MTProxyL не знает исключений — поле не отправляем.
        ...(status.exclude !== undefined ? { exclude: exclude.trim() } : {}),
        ...(status.mtu !== undefined ? { mtu: Number(mtu) } : {}),
      });
      setSaved(true);
      onSaved();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось сохранить');
    } finally {
      setSaving(false);
    }
  };

  return (
    <CollapsibleSection title="Где выходить и через что" defaultOpen>
      <div className="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-3">
        <label className="flex flex-col gap-1">
          <span className="text-xs text-text-secondary">Фильтр разведки и автовыбора</span>
          <Input
            value={location}
            onChange={(e) => setLocation(e.target.value)}
            placeholder="пусто — лучший по задержке"
            spellCheck={false}
          />
          <span className="text-[11px] text-text-secondary/80">
            Пусто — проверять все доступные адреса. Страна физического узла —
            две буквы (DE, SE), код узла — три (FRA, ARN). Через запятую,
            можно смешивать. Это не геометка выходного WARP-IP (Cloudflare loc):
            они могут различаться. Фильтр не создаёт нужную локацию: если с этого
            сервера все рабочие адреса ведут в ARN, другие узлы не появятся.
            Для masque и masque-h2 фильтр не применяется: у них фиксированные
            anycast-адреса и один узел выхода.
          </span>
        </label>
        <label className="flex flex-col gap-1">
          <span className="text-xs text-text-secondary">Эндпоинт</span>
          <Input
            value={endpoint}
            onChange={(e) => setEndpoint(e.target.value)}
            placeholder="188.114.98.58:2408"
            spellCheck={false}
          />
          <span className="text-[11px] text-text-secondary/80">
            Пусто — выбирать адрес разведкой по фильтру выше. Адрес, выбранный из
            результатов, используется при включении без повторной разведки.
          </span>
        </label>
        <label className="flex flex-col gap-1">
          <span className="text-xs text-text-secondary">Протокол (варианты A и C)</span>
          <select
            value={proto}
            onChange={(e) => setProto(e.target.value)}
            className="h-9 rounded-md border border-border bg-surface px-3 text-sm text-text-primary"
          >
            <option value="awg">awg — обфусцированный, проходит чаще всего</option>
            <option value="awg31">awg3.1 — AmneziaWG 3.1: расширенная обфускация и тайминги (padding, rekey, trailers)</option>
            <option value="wg">wg — обычный WireGuard, быстрее</option>
            <option value="masque">masque — поверх QUIC</option>
            <option value="masque-h2">masque-h2 — поверх HTTP/2</option>
          </select>
          <span className="text-[11px] text-text-secondary/80">
            Вариант B всегда идёт по чистому wg: awg, awg3.1 и masque умеет только
            userspace-туннель warpscout. Для awg3.1 нужен warpscout 0.17.0 и новее
            («Обновить warpscout» на странице).
          </span>
        </label>
        {status.mtu !== undefined && (
          <label className="flex flex-col gap-1">
            <span className="text-xs text-text-secondary">MTU туннеля</span>
            <Input
              type="number" aria-label="MTU туннеля" min={1000} max={1500} step={1} required
              value={mtu} onChange={(e) => setMtu(e.target.value)} placeholder="1280"
            />
            <span className="text-[11px] text-text-secondary/80">
              Для всех вариантов WARP. По умолчанию 1280; допустимо 1000–1500.
              Изменение вступит в силу после применения сохранённого выбора.
              {status.active_mtu != null && ` Сейчас в туннеле: ${status.active_mtu}.`}
            </span>
          </label>
        )}
        {status.exclude !== undefined && (
          <label className="flex flex-col gap-1">
            <span className="text-xs text-text-secondary">Исключённые узлы</span>
            <Input
              value={exclude}
              onChange={(e) => setExclude(e.target.value)}
              placeholder="пусто — без исключений"
              spellCheck={false}
            />
            <span className="text-[11px] text-text-secondary/80">
              Коды узлов Cloudflare через запятую (DME, LED). Такие узлы не
              выбираются разведкой, а если туннель всё же вышел через них, он
              переподключается. По умолчанию исключён DME: Telegram через него
              не отвечает. Очистите поле, чтобы вернуть все узлы.
            </span>
          </label>
        )}
      </div>

      {error && (
        <div className="mt-3">
          <ErrorAlert message={error} />
        </div>
      )}

      <div className="flex items-center gap-2 mt-3 flex-wrap">
        <Button onClick={save} disabled={saving || disabled} size="sm">
          {saving ? 'Сохраняем…' : 'Сохранить'}
        </Button>
        <span className={cn('text-xs', saved && !error ? 'text-success' : 'text-text-secondary')}>
          {saved && !error
            ? 'Сохранено. Нажмите «Применить сохранённый выбор» или включите WARP.'
            : 'Сохранение и разведка не переключают работающий туннель.'}
        </span>
      </div>
    </CollapsibleSection>
  );
}
