import { Header } from '@/components/layout/Header';
import { MetricCard } from '@/components/MetricCard';
import { ErrorAlert } from '@/components/ErrorAlert';
import { CollapsibleSection } from '@/components/CollapsibleSection';
import { StartupStatus } from '@/components/StartupStatus';
import { ProxyControls } from '@/components/ProxyControls';
import { ConnectionErrors, type ClassCount } from '@/components/ConnectionErrors';
import { AvailabilityCard } from '@/components/AvailabilityCard';
import { MtproxylUpdateBanner } from '@/components/MtproxylUpdateCard';
import { PanelUpdateBanner } from '@/components/PanelUpdateBanner';
import { HealthBanner, type HealthFact } from '@/components/HealthBanner';
import { ProblemsCard, type ProblemItem } from '@/components/ProblemsCard';
import { Card, CardContent } from '@/components/ui/card';
import { StatePill, type PillState } from '@/components/ui/state-pill';
import { StatusBadge } from '@/components/StatusBadge';
import { useWsSubscription, useEndpoint } from '@/hooks/useWebSocket';
import { usePolling } from '@/hooks/usePolling';
import { useHistorySeries } from '@/hooks/useHistorySeries';
import { gaugeValues, rateValues, windowDelta } from '@/lib/history';
import { sumProbes } from '@/lib/probes';
import { LoadCard } from '@/components/LoadCard';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { egressShort, egressText } from '@/lib/egress';
import { egressApi, telemt, mtproxylNetApi, mtproxylSettingsApi, availabilityApi, type AvailabilityStatusResponse, type ShapingStatus } from '@/lib/api';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { formatUptime, formatNumber, formatBytes, cn } from '@/lib/utils';
import { Activity, Users, ArrowUpDown, Globe, ShieldAlert, ShieldBan, Gauge } from 'lucide-react';
import { Link } from 'react-router-dom';
import { useCallback, useEffect, useMemo, useState } from 'react';

interface HealthData {
  status: string;
  read_only: boolean;
}

interface SummaryData {
  uptime_seconds: number;
  connections_total: number;
  connections_bad_total: number;
  // Per-class breakdowns are absent on telemt builds that predate them.
  connections_bad_by_class?: ClassCount[];
  handshake_failures_by_class?: ClassCount[];
  handshake_timeouts_total: number;
  configured_users: number;
}

interface SystemInfoData {
  [key: string]: unknown;
}

interface GatesData {
  startup_status?: string;
  startup_stage?: string;
  startup_progress_pct?: number;
  [key: string]: unknown;
}

interface DcEntry {
  dc: number;
  rtt_ms: number | null;
  alive_writers: number;
  required_writers: number;
  coverage_pct: number;
  /** DC, который движок поднимает только под клиента (CDN 203 у mtdd): без
   * писателей это не сбой, в покрытие он не входит. */
  on_demand?: boolean;
}

interface DcsData {
  middle_proxy_enabled: boolean;
  dcs: DcEntry[];
}

interface UserTrafficData {
  total_octets: number;
  active_unique_ips: number;
  current_connections?: number;
}

const ENDPOINTS = [
  '/v1/health', '/v1/stats/summary', '/v1/system/info', '/v1/runtime/gates', '/v1/stats/dcs',
];

/** Запасное значение, если DC_THRESHOLD не прочитался: как у CLI и бота. */
const DC_THRESHOLD_FALLBACK = 80;

export function DashboardPage() {
  const { toolsOnly } = useMtproxyl();
  if (!toolsOnly) return <EngineDashboard />;
  return (
    <div>
      <Header title="Дашборд" />
      <div className="space-y-4 p-4 lg:p-6">
        <MtproxylUpdateBanner />
        <PanelUpdateBanner />
        <HealthBanner
          state="muted" title="Только инструменты"
          detail="Панель не управляет движком. Доступны инструменты сервера и обновления."
        />
        <div className="grid gap-3 sm:grid-cols-2">
          {[
            ['/mode', 'Выбрать режим'], ['/nft', 'Лимитер и защита'], ['/ipblock', 'Блокировка IP адресов'],
            ['/geoblock', 'Блокировка стран'], ['/addons', 'Дополнения'], ['/update', 'Обновление'],
          ].map(([to, label]) => (
            <Link key={to} to={to} className="rounded-xl border bg-surface p-4 font-semibold hover:bg-surface-2">
              {label}
            </Link>
          ))}
        </div>
      </div>
    </div>
  );
}

function EngineDashboard() {
  const { data: wsData, errors, connected, refresh } = useWsSubscription('dashboard', ENDPOINTS, 5);

  const health = useEndpoint<HealthData>(wsData, '/v1/health');
  const summary = useEndpoint<SummaryData>(wsData, '/v1/stats/summary');
  const system = useEndpoint<SystemInfoData>(wsData, '/v1/system/info');
  const gates = useEndpoint<GatesData>(wsData, '/v1/runtime/gates');
  const dcs = useEndpoint<DcsData>(wsData, '/v1/stats/dcs');
  const { enabled: mtproxylEnabled, mode: mtproxylMode, engineKind, details, refresh: refreshStatus } = useMtproxyl();
  const engineName = engineKind === 'mtdd' ? 'mtdd' : 'Telemt';

  const availabilityPoll = usePolling<AvailabilityStatusResponse>(availabilityApi.status, 60000, undefined, mtproxylEnabled);
  const { data: availability } = availabilityPoll;

  const { data: egressData } = usePolling(egressApi.get, 30000, undefined, mtproxylEnabled);
  const egress = mtproxylEnabled && egressData?.supported ? egressData.egress ?? null : null;

  const history = useHistorySeries(
    ['connections', 'refusals', 'probes', 'active_ips', 'unique_ips', 'traffic', 'current_connections', 'active_users'],
    '30m',
    10_000, true,
  );
  // Если история отключена или ещё нет свежего замера, читаем живые данные движка.
  const live = usePolling(async signal => {
    const users = await telemt.get<UserTrafficData[]>('/v1/users', signal);
    const totals = { online: 0, active_unique_ips: 0, total_octets: 0 };
    for (const user of users) {
      if ((user.current_connections ?? 0) > 0 || user.active_unique_ips > 0) totals.online++;
      totals.active_unique_ips += user.active_unique_ips ?? 0;
      totals.total_octets += user.total_octets ?? 0;
    }
    return totals;
  }, 10_000, undefined, !history.loading && !history.users);
  const totals = history.users ?? live.data;
  const { connectionsSeries, badSeries, trafficSeries, ipsSeries, connectionsDelta, badDelta, probeSeries, probeDelta, trafficDelta } = useMemo(() => {
    const connectionsSeries = rateValues(history.series.connections);
    const badSeries = rateValues(history.series.refusals);
    const trafficSeries = rateValues(history.series.traffic);
    const ipsSeries = gaugeValues(history.series.active_ips);
    const connectionsDelta = windowDelta(history.series.connections);
    const badDelta = windowDelta(history.series.refusals);
    const probeSeries = rateValues(history.series.probes);
    const probeDelta = windowDelta(history.series.probes);
    const trafficDelta = windowDelta(history.series.traffic);
    return { connectionsSeries, badSeries, trafficSeries, ipsSeries, connectionsDelta, badDelta, probeSeries, probeDelta, trafficDelta };
  }, [history.series]);
  const telemetryOff = history.series.current_connections?.state === 'disabled';

  const isHealthy = health?.status === 'ok';
  const firstError = Object.values(errors)[0] || (!history.users && live.error?.message);

  const dcThreshold = useDcThreshold(mtproxylEnabled && mtproxylMode === 'manager');
  const dcSummary = useMemo(() => summarizeDcs(dcs, dcThreshold.value), [dcs, dcThreshold.value]);

  const badRecent = badDelta ?? 0;
  // Пробы и сканеры — не ошибки прокси: считаются отдельно.
  const probesTotal = summary ? Math.min(sumProbes(summary.connections_bad_by_class), summary.connections_bad_total) : 0;
  // Как история на бэкенде (recorder.go): плюс сбои рукопожатия.
  const handshakeTotal = summary
    ? summary.handshake_failures_by_class?.length
      ? summary.handshake_failures_by_class.reduce((sum, c) => sum + c.total, 0)
      : summary.handshake_timeouts_total ?? 0
    : 0;
  const badTotal = summary ? summary.connections_bad_total - probesTotal + handshakeTotal : 0;
  const startupStatus = gates?.startup_status?.toLowerCase();
  const starting = startupStatus !== undefined && startupStatus !== 'ready' && startupStatus !== 'done';

  // Неудавшаяся проверка (квота, сеть) — не вердикт: зонды ничего не измерили.
  const availStatus = availability?.status;
  const availVerdict = availStatus && !availStatus.error && availStatus.total_probes > 0 ? availStatus : null;
  const disagreement = connected && isHealthy && details?.running === false;
  const hero = describeHealth({ health, connected, hasData: Boolean(summary), starting, dcOk: dcSummary?.ok ?? true, availability: availVerdict?.level, engineName });

  const facts: HealthFact[] = [];
  if (typeof system?.version === 'string') facts.push({ key: 'version', label: 'Версия', value: system.version });
  if (summary) facts.push({ key: 'uptime', label: 'Работает', value: formatUptime(summary.uptime_seconds) });
  if (summary) facts.push({ key: 'users', label: 'Пользователей', value: summary.configured_users });
  if (mtproxylEnabled && mtproxylMode) {
    facts.push({ key: 'mode', label: 'Режим', value: mtproxylMode === 'manager' ? 'Manager' : 'Reanimator' });
  }
  if (egress) {
    facts.push({ key: 'egress', label: 'Выход', value: <span title={egressText(egress)}>{egressShort(egress)}</span> });
  }

  const problems: ProblemItem[] = [];
  if (!connected && (health || summary || firstError)) {
    problems.push({ key: 'ws', severity: 'warn', label: 'Нет живого соединения с панелью', detail: 'Данные обновятся после переподключения WebSocket.' });
  }
  if (connected && health && !isHealthy) {
    problems.push({ key: 'health', severity: 'error', label: `${engineName} не отвечает`, detail: `Состояние: ${health.status}`, to: '/logs' });
  }
  if (disagreement) {
    problems.push({
      key: 'service',
      severity: 'warn',
      label: 'Проверить подключение к движку',
      detail: 'Открыть режим работы и состояние службы',
      to: '/mode',
    });
  }
  if (health?.read_only) {
    problems.push({ key: 'ro', severity: 'warn', label: 'API движка в режиме «только чтение»', detail: 'Изменения конфигурации и пользователей сейчас недоступны.', to: engineKind === 'mtdd' ? undefined : '/config' });
  }
  if (starting) {
    problems.push({ key: 'startup', severity: 'warn', label: 'Движок ещё запускается', detail: gates?.startup_stage ? `Этап: ${gates.startup_stage}` : undefined });
  }
  if (egress && egress.ok === false) {
    problems.push({
      key: 'egress',
      severity: 'error',
      label: `Выход к Telegram не отвечает: ${egressText(egress)}`,
      detail: [
        egress.error,
        egress.fail_since ? `с ${new Date(egress.fail_since * 1000).toLocaleTimeString('ru-RU')}` : '',
      ].filter(Boolean).join(' · ') || undefined,
      to: `/${egress.via}`,
    });
  }
  if (dcSummary && !dcSummary.ok) {
    problems.push({
      key: 'dc',
      severity: dcSummary.zero.length > 0 ? 'error' : 'warn',
      label: `Покрытие дата-центров ${dcSummary.coverage}%`,
      detail: dcSummary.zero.length > 0
        ? `Без писателей: ${dcSummary.zero.map((d) => `DC ${d}`).join(', ')}`
        : `Ниже порога ${dcThreshold.value}%`,
      to: engineKind === 'mtdd' ? undefined : '/upstreams',
    });
  }
  if (badRecent > 0) {
    problems.push({ key: 'bad', severity: 'info', label: `Ошибочных соединений за 15 минут: ${formatNumber(badRecent)}`, detail: 'Разбивка по классам — в блоке «Ошибки соединений» ниже.' });
  }
  if (availability?.enabled && availVerdict && availVerdict.level !== 'green') {
    problems.push({
      key: 'availability',
      severity: availVerdict.level === 'red' ? 'error' : 'warn',
      label: availVerdict.level === 'red' ? 'Прокси не виден из России' : 'Прокси виден из России частично',
      detail: `${availVerdict.percentage.toFixed(0)}% зондов дошли (${availVerdict.success_probes}/${availVerdict.total_probes})`,
      to: '/availability',
    });
  } else if (availability?.enabled && availStatus?.error) {
    problems.push({
      key: 'availability',
      severity: 'info',
      label: 'Проверка доступности не выполнена',
      detail: availStatus.error,
      to: '/availability',
    });
  }

  function refreshAll() {
    refresh();
    history.refresh();
    if (!history.users) live.refresh();
    void refreshStatus?.();
  }

  return (
    <div>
      <Header title="Дашборд" refreshing={!connected} onRefresh={refreshAll} />

      <div className="p-4 lg:px-6 lg:py-4 space-y-3 lg:space-y-4">
        {firstError && <ErrorAlert message={firstError} onRetry={refreshAll} />}

        <MtproxylUpdateBanner />
        <PanelUpdateBanner />

        <HealthBanner
          state={disagreement ? 'warn' : hero.state}
          title={disagreement ? 'Состояния расходятся' : hero.title}
          detail={disagreement
            ? 'API движка отвечает, но MTProxyL видит остановленную службу. Проверьте адрес API и выбранный режим.'
            : hero.detail}
          facts={facts}
          aside={
            <>
              {!connected && <StatePill state="warn">переподключение</StatePill>}
              {health?.read_only && <StatePill state="warn">только чтение</StatePill>}
            </>
          }
        />

        {mtproxylEnabled && <ShapingSummary />}

        {/* Metric Cards */}
        {summary && (
          <div className="dashboard-metrics grid grid-cols-2 gap-2.5 sm:grid-cols-3 lg:gap-3">
            <MetricCard
              label="Соединения"
              value={formatNumber(summary.connections_total)}
              icon={<Activity size={14} />}
              variant="success"
              series={connectionsSeries}
              caption={connectionsDelta === null ? undefined : `+${formatNumber(connectionsDelta)} за 15 мин`}
            />
            <MetricCard
              label="Ошибки связи"
              value={formatNumber(badTotal)}
              icon={<ShieldAlert size={14} />}
              variant={badRecent > 0 ? 'warning' : 'default'}
              status={badRecent > 0 ? 'warn' : 'ok'}
              series={badSeries}
              caption={badDelta === null ? undefined : `+${formatNumber(badDelta)} за 15 мин`}
            />
            <MetricCard
              label="Отбито проб"
              value={formatNumber(probesTotal)}
              icon={<ShieldBan size={14} />}
              series={probeSeries}
              caption={probeDelta === null ? undefined : `+${formatNumber(probeDelta)} за 15 мин`}
            />
            <MetricCard
              label="Онлайн сейчас" to="/users"
              value={totals ? formatNumber(totals.online) : '—'}
              icon={<Users size={14} />}
              caption={`из ${formatNumber(summary.configured_users)} профилей`}
            />
            <MetricCard
              label="Активные IP"
              value={totals ? formatNumber(totals.active_unique_ips) : '—'}
              icon={<Globe size={14} />}
              caption="По профилям"
              series={ipsSeries}
            />
            <MetricCard
              label="Всего трафика" to={mtproxylEnabled ? '/traffic' : undefined}
              value={totals ? formatBytes(totals.total_octets) : '—'}
              icon={<ArrowUpDown size={14} />}
              series={trafficSeries}
              caption={trafficDelta === null ? undefined : `+${formatBytes(trafficDelta)} за 15 мин`}
            />
          </div>
        )}

        {problems.length > 0 && <ProblemsCard items={problems} />}

        {!history.disabled && (
          <LoadCard
            connections={history.series.current_connections}
            activeUsers={history.series.active_users}
            uniqueIPs={history.series.unique_ips}
            telemetryOff={telemetryOff}
            loading={history.loading}
            manager={mtproxylEnabled && mtproxylMode === 'manager'}
          />
        )}

        {mtproxylEnabled && <AvailabilityCard {...availabilityPoll} />}

        {/* Startup Status */}
        {gates && (
          <StartupStatus
            status={gates.startup_status}
            stage={gates.startup_stage}
            progressPct={gates.startup_progress_pct}
          />
        )}

        {/* Запуск/перезапуск/остановка движка — только при включённом мосте
            MTProxyL: он знает, контейнер это или чужая цель. */}
        <ProxyControls />

        {/* Connection Errors breakdown */}
        {summary && (
          <ConnectionErrors
            badByClass={summary.connections_bad_by_class}
            handshakeFailuresByClass={summary.handshake_failures_by_class}
          />
        )}

        {/* Дата-центры Telegram: связь движка с Telegram, а не доступность
            прокси снаружи. Числа те же, что показывает `mtproxyl dc`. */}
        {dcs && (
          <DcCard
            data={dcs}
            threshold={dcThreshold.value}
            editable={dcThreshold.editable}
            onSave={dcThreshold.save}
          />
        )}

        {/* System Info */}
        {system && (
          <CollapsibleSection title="Информация о системе" defaultOpen={false}>
            <div className="grid grid-cols-2 md:grid-cols-3 gap-2 lg:gap-3">
              {Object.entries(system)
                // mtdd: путь — в config_file, пустой config_path не дублируем.
                .filter(([key, value]) => !(key === 'config_path' && !value && 'config_file' in system))
                .map(([key, value]) => {
                const { label, text, hint } = describeSystemField(key, value);
                return (
                  <div key={key} className="min-w-0">
                    <div className="text-micro text-text-muted">{label}</div>
                    <div className="text-xs lg:text-sm text-text truncate" title={String(value ?? '')}>
                      {typeof value === 'boolean' ? <StatusBadge status={value} /> : text}
                    </div>
                    {hint && <div className="text-[11px] text-text-faint">{hint}</div>}
                  </div>
                );
              })}
            </div>
          </CollapsibleSection>
        )}

      </div>
    </div>
  );
}

const formatMbps = (bps: number) => (bps / 1_000_000).toLocaleString('ru-RU', { maximumFractionDigits: 6 });

function ShapingSummary() {
  const { data, error } = usePolling<ShapingStatus>(mtproxylNetApi.shaping, 30_000);
  if (error || !data?.config.enabled) return null;

  const { config, rates, state, tc_active: tcActive } = data;
  const total = formatMbps(rates.total_bps);
  const divisor = Math.max(1, rates.denominator ?? config.expected_users);
  const calculated = config.mode === 'manual'
    ? config.manual_ip_mbps.toLocaleString('ru-RU', { maximumFractionDigits: 6 })
    : formatMbps(Math.floor(rates.total_bps / divisor));
  const capacity = config.mode === 'manual'
    ? `Общий потолок: ${total} Мбит/с (ручной режим)`
    : `Канал ${config.channel_mbps} Мбит/с − резерв ${config.reserve_percent}% = ${total} Мбит/с`;
  const split = config.mode === 'manual'
    ? `На один IPv4 задано ${calculated} Мбит/с; деления по числу IP нет.`
    : config.mode === 'fixed'
      ? `${total} Мбит/с ÷ ${divisor} ожидаемых IP = ${calculated} Мбит/с на IP.`
      : `${total} Мбит/с ÷ max(${config.expected_users} минимум, ${state.active_ips ?? 0} активных по замеру) = ${calculated} Мбит/с на IP (делитель ${divisor}).`;

  return <Card>
    <CardContent className="flex flex-wrap items-start justify-between gap-3 p-4">
      <div className="min-w-0 space-y-1">
        <h2 className="flex items-center gap-2 text-sm font-semibold text-text-primary"><Gauge size={16} /> Шейпинг IPv4</h2>
        <p className="text-sm text-text-secondary">{capacity}</p>
        <p className="text-sm text-text-secondary">{split}</p>
        <p className={tcActive ? 'text-sm text-accent' : 'text-sm text-warning'}>
          {tcActive ? `Сейчас выставлено: ${formatMbps(rates.ip_bps)} Мбит/с на IP.` : 'Правила tc сейчас не активны — лимит не применяется.'}
        </p>
      </div>
      <Link to="/shaping" className="shrink-0 text-sm text-accent hover:underline">Настройки →</Link>
    </CardContent>
  </Card>;
}

function describeHealth(input: {
  health: HealthData | null;
  connected: boolean;
  hasData: boolean;
  starting: boolean;
  dcOk: boolean;
  availability?: 'green' | 'yellow' | 'red';
  engineName: string;
}): { state: PillState; title: string; detail?: string } {
  if (!input.hasData && !input.health) {
    return { state: 'muted', title: 'Ждём данные движка', detail: `Панель подключается к API ${input.engineName}.` };
  }
  if (input.health && input.health.status !== 'ok') {
    return { state: 'error', title: `${input.engineName} недоступен`, detail: `API ответил состоянием «${input.health.status}».` };
  }
  if (input.starting) {
    return { state: 'warn', title: 'Движок запускается', detail: 'Клиенты подключатся, когда запуск завершится.' };
  }
  if (input.availability === 'red') {
    return { state: 'error', title: 'Работает, но не виден из России', detail: 'Последняя проверка зондами не дошла до прокси.' };
  }
  if (!input.dcOk || input.availability === 'yellow' || !input.connected) {
    return { state: 'warn', title: 'Работает с замечаниями', detail: 'Подробности в списке проблем ниже.' };
  }
  return { state: 'ok', title: `${input.engineName} работает`, detail: 'Клиенты принимаются, связь с Telegram в норме.' };
}

interface DcSummary {
  ok: boolean;
  coverage: number;
  alive: number;
  required: number;
  covered: number;
  zero: number[];
}

function summarizeDcs(data: DcsData | null, threshold: number): DcSummary | null {
  if (!data || !data.middle_proxy_enabled || !data.dcs?.length) return null;
  const rows = data.dcs;
  const alive = rows.reduce((s, d) => s + (d.alive_writers || 0), 0);
  const required = rows.reduce((s, d) => s + (d.required_writers || 0), 0);
  const covered = rows.reduce((sum, dc) => sum + Math.min(dc.alive_writers || 0, dc.required_writers || 0), 0);
  const coverage = required > 0 ? Math.round((covered * 100) / required) : 0;
  const zero = rows.filter((dc) => dc.required_writers > 0 && dc.alive_writers === 0).map((dc) => dc.dc);
  // Нулевой порог выключает процентный приговор, но пустой DC остаётся фактом.
  const ok = zero.length === 0 && (threshold <= 0 || coverage >= threshold);
  return { ok, coverage, alive, required, covered, zero };
}

function DcCard({
  data,
  threshold,
  editable,
  onSave,
}: {
  data: DcsData;
  threshold: number;
  editable: boolean;
  onSave: (next: number) => Promise<void>;
}) {
  const rows = data.dcs ?? [];
  const summary = summarizeDcs(data, threshold);
  if (!summary) return null;
  const rowOk = (cov: number) => (threshold <= 0 ? cov > 0 : cov >= threshold);
  return (
    <section className="rounded-xl border border-border bg-surface p-4">
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <h3 className="text-[13px] font-semibold text-text">Дата-центры Telegram</h3>
        <StatePill state={summary.ok ? 'ok' : summary.zero.length > 0 ? 'error' : 'warn'}>
          покрытие {summary.coverage}%
        </StatePill>
      </div>
      <div className="grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-5">
        {rows.map((d) => {
          if (d.on_demand) {
            return (
              <div key={d.dc} className="flex gap-3 rounded-lg bg-bg p-3">
                <div className="flex h-14 w-2 shrink-0 rounded-full bg-bar-track" aria-hidden="true" />
                <div className="min-w-0 flex-1">
                  <div className="flex items-baseline justify-between gap-2">
                    <span className="text-row font-semibold text-text">DC {d.dc}</span>
                    <span className="text-micro text-text-faint">по требованию</span>
                  </div>
                  <div className="mt-1 text-micro text-text-muted">0 пис. — нет клиентов</div>
                  <div className="text-micro text-text-faint">в покрытие не входит</div>
                </div>
              </div>
            );
          }
          const cov = Math.round(d.coverage_pct ?? 0);
          const ok = rowOk(cov);
          const empty = d.required_writers > 0 && d.alive_writers === 0;
          return (
            <div key={d.dc} className="flex gap-3 rounded-lg bg-bg p-3">
              <div className="flex h-14 w-2 shrink-0 flex-col justify-end overflow-hidden rounded-full bg-bar-track" aria-hidden="true">
                <div
                  className={cn('w-full rounded-full', empty ? 'bg-bar-fill-full' : ok ? 'bg-bar-fill' : 'bg-bar-fill-warn')}
                  style={{ height: `${Math.max(cov > 0 ? 6 : 0, Math.min(100, cov))}%` }}
                />
              </div>
              <div className="min-w-0 flex-1">
                <div className="flex items-baseline justify-between gap-2">
                  <span className="text-row font-semibold text-text">DC {d.dc}</span>
                  <span className={cn('font-mono text-[15px] font-bold tabular-nums', empty ? 'text-error' : ok ? 'text-text' : 'text-warn')}>{cov}%</span>
                </div>
                <div className="mt-1 text-micro text-text-muted">
                  {d.alive_writers} / {d.required_writers} пис.
                </div>
                <div className="text-micro text-text-faint">
                  {d.rtt_ms == null ? 'RTT —' : `RTT ${Math.round(d.rtt_ms)} мс`}
                </div>
              </div>
            </div>
          );
        })}
      </div>
      <p className="mt-3 text-micro leading-relaxed text-text-faint">
        В зачёт покрытия {summary.covered} из {summary.required}; живых всего {summary.alive}.
        {summary.zero.length > 0 && ` Без писателей: ${summary.zero.map((dc) => `DC ${dc}`).join(', ')}.`}
        {' '}Это связь движка с Telegram, а не доступность прокси для клиентов.
      </p>
      <DcThresholdForm threshold={threshold} editable={editable} onSave={onSave} />
    </section>
  );
}

/** Русские подписи для полей, которые движок отдаёт как есть. */
const SYSTEM_LABELS: Record<string, string> = {
  version: 'Версия движка',
  build_profile: 'Профиль сборки',
  config_hash: 'Хеш конфига',
  config_path: 'Путь к конфигу',
  config_file: 'Путь к конфигу',
  config_reload_count: 'Перечитываний конфига',
  process_started_at_epoch_secs: 'Запущен',
  uptime_seconds: 'Работает',
  target_arch: 'Архитектура',
  target_os: 'Операционная система',
};

/** Значения, которые сами по себе ничего не говорят, поясняем. */
const VALUE_HINTS: Record<string, Record<string, string>> = {
  build_profile: {
    unknown: 'сборка не сообщает профиль — это нормально для релизов telemt',
    release: 'оптимизированная сборка',
    debug: 'отладочная сборка, медленнее релизной',
  },
};

function formatDuration(totalSeconds: number): string {
  const d = Math.floor(totalSeconds / 86400);
  const h = Math.floor((totalSeconds % 86400) / 3600);
  const m = Math.floor((totalSeconds % 3600) / 60);
  const parts: string[] = [];
  if (d) parts.push(`${d} д`);
  if (h) parts.push(`${h} ч`);
  if (m || parts.length === 0) parts.push(`${m} мин`);
  return parts.join(' ');
}

/**
 * Приводит поле /v1/system к читаемому виду.
 *
 * Движок отдаёт сырые значения: время как epoch-секунды, аптайм в секундах,
 * профиль сборки как «unknown». Без обработки на дашборде получается список
 * чисел, по которому непонятно, что хорошо, а что плохо.
 */
/** Порог покрытия DC из настроек MTProxyL — он общий с телеграм-ботом. */
function useDcThreshold(enabled: boolean) {
  const [value, setValue] = useState(DC_THRESHOLD_FALLBACK);
  const [editable, setEditable] = useState(false);

  useEffect(() => {
    if (!enabled) return;
    const controller = new AbortController();
    mtproxylSettingsApi
      .list(controller.signal)
      .then((list) => {
        const found = list.find((p) => p.key === 'DC_THRESHOLD');
        if (!found) return;
        const n = Number(found.value);
        if (Number.isInteger(n) && n >= 0 && n <= 100) setValue(n);
        setEditable(true);
      })
      .catch(() => undefined);
    return () => controller.abort();
  }, [enabled]);

  const save = useCallback(async (next: number) => {
    await mtproxylSettingsApi.set('DC_THRESHOLD', String(next));
    setValue(next);
  }, []);

  return { value, editable, save };
}

/** Порог просадки: тот же, по которому пишет бот. Ноль — не предупреждать. */
function DcThresholdForm({
  threshold,
  editable,
  onSave,
}: {
  threshold: number;
  editable: boolean;
  onSave: (next: number) => Promise<void>;
}) {
  const [draft, setDraft] = useState(String(threshold));
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);

  useEffect(() => {
    setDraft(String(threshold));
  }, [threshold]);

  if (!editable) {
    return (
      <p className="text-xs text-text-secondary/70 mt-1">
        Порог {threshold}% задаётся в MTProxyL: <code>mtproxyl dc threshold</code>.
      </p>
    );
  }

  const submit = async () => {
    const n = Number(draft.trim());
    if (!/^\d+$/.test(draft.trim()) || !Number.isInteger(n) || n < 0 || n > 100) {
      setError('Порог: целое число от 0 до 100');
      return;
    }
    setSaving(true);
    setError(null);
    setSaved(false);
    try {
      await onSave(n);
      setSaved(true);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось сохранить порог');
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="mt-3 flex items-center gap-2 flex-wrap text-xs text-text-secondary">
      <label htmlFor="dc-threshold">Порог, %</label>
      <Input
        id="dc-threshold" name="dc-threshold" autoComplete="off"
        value={draft}
        onChange={(e) => { setDraft(e.target.value); setSaved(false); setError(null); }}
        inputMode="numeric"
        className="w-20 h-8"
      />
      <Button onClick={submit} disabled={saving || draft === String(threshold)} size="sm" variant="outline">
        {saving ? 'Сохраняем…' : 'Сохранить'}
      </Button>
      <span>При нуле уведомления отключены. Порог общий с Telegram-ботом.</span>
      {saved && !error && <span role="status" className="text-success">Сохранено</span>}
      {error && <span role="alert" className="text-danger">{error}</span>}
    </div>
  );
}

function describeSystemField(
  key: string,
  value: unknown,
): { label: string; text: string; hint?: string } {
  const label = SYSTEM_LABELS[key] ?? key.replace(/_/g, ' ');
  const hint = typeof value === 'string' ? VALUE_HINTS[key]?.[value] : undefined;

  if (value === null || value === undefined || value === '') {
    return { label, text: '—' };
  }

  if (key === 'process_started_at_epoch_secs' && typeof value === 'number') {
    const when = new Date(value * 1000);
    return {
      label,
      text: when.toLocaleString('ru-RU'),
      hint: `${formatDuration(Math.max(0, Date.now() / 1000 - value))} назад`,
    };
  }

  if (key === 'uptime_seconds' && typeof value === 'number') {
    return { label, text: formatDuration(value) };
  }

  if (key === 'config_hash' && typeof value === 'string' && value.length > 16) {
    return { label, text: `${value.slice(0, 12)}…`, hint: 'меняется при правке конфига' };
  }

  // В режиме Manager движок работает в контейнере, и путь он сообщает свой,
  // внутренний. На хосте файла по этому пути нет — без пояснения это сбивает
  // с толку при попытке его открыть.
  if (key === 'config_path' && value === '/etc/telemt.toml') {
    return {
      label,
      text: String(value),
      hint: 'путь внутри контейнера; на хосте — /opt/mtproxyl/mtproxy/config.toml',
    };
  }

  return { label, text: String(value), hint };
}
