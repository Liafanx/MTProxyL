import { memo, useState } from 'react';
import { Link } from 'react-router-dom';
import { LoadChart } from '@/components/charts/LoadChart';
import { lastValue, peakValue } from '@/lib/history';
import { cn, formatNumber } from '@/lib/utils';
import type { HistoryPoint, HistorySeries } from '@/lib/api';

interface LoadCardProps {
  connections?: HistorySeries;
  activeUsers?: HistorySeries;
  uniqueIPs?: HistorySeries;
  telemetryOff: boolean;
  loading: boolean;
  /** Режим Manager: параметр движка можно включить из «Экспертных параметров». */
  manager?: boolean;
}

const series = [
  ['connections', 'Соединения', 'bg-accent'],
  ['users', 'Профили', 'bg-ok'],
  ['ips', 'IP', 'bg-warn'],
] as const;
type Line = typeof series[number][0];
const emptyPoints: HistoryPoint[] = [];

/** Фильтр изменяет только масштаб и линии графика, сводка остаётся на месте. */
export const LoadCard = memo(function LoadCard({ connections, activeUsers, uniqueIPs, telemetryOff, loading, manager = false }: LoadCardProps) {
  const [selected, setSelected] = useState<Line | null>(null);
  const points = { connections: connections?.points, users: activeUsers?.points, ips: uniqueIPs?.points };
  const enabled = (key: Line) => (points[key]?.length ?? 0) > 1;
  const focus = selected && enabled(selected) ? selected : null;
  const visible = (key: Line) => (!focus || focus === key) ? (points[key] ?? emptyPoints) : emptyPoints;
  const now = lastValue(connections);
  const peak = peakValue(connections);
  const users = lastValue(activeUsers);
  const lastIP = uniqueIPs?.points[uniqueIPs.points.length - 1];
  const lastConnection = connections?.points[connections.points.length - 1];
  const ipsFresh = lastIP && (!lastConnection || lastConnection.ts - lastIP.ts <= 30);
  const ips = ipsFresh ? lastValue(uniqueIPs) : null;
  const ipsPeak = peakValue(uniqueIPs);
  return (
    <section className="rounded-xl border border-border bg-surface p-4">
      <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
        <h2 className="text-[17px] font-bold tracking-tight text-text">Нагрузка за 30 минут</h2>
        {!telemetryOff && (
          <div className="inline-flex max-w-full flex-wrap gap-0.5 rounded-xl bg-bg p-1" role="group" aria-label="Линии графика">
            <button type="button" aria-pressed={!focus} onClick={() => setSelected(null)}
              className="min-h-8 rounded-lg px-2 text-xs font-medium text-text-muted hover:text-text aria-pressed:bg-surface-3 aria-pressed:text-text">
              Все
            </button>
            {series.map(([key, name, color]) => (
              <button type="button" key={key} aria-pressed={focus === key} disabled={!enabled(key)}
                onClick={() => setSelected(focus === key ? null : key)}
                className="inline-flex min-h-8 items-center gap-1.5 rounded-lg px-2 text-xs font-medium text-text-muted hover:text-text disabled:opacity-60 aria-pressed:bg-surface-3 aria-pressed:text-text">
                <i className={cn('size-2 rounded-full', color)} aria-hidden="true" />
                {name}
              </button>
            ))}
          </div>
        )}
      </div>
      {telemetryOff ? (
        <div className="rounded-lg border border-dashed border-border-strong px-3 py-4">
          <p className="text-meta font-semibold text-text">Runtime‑телеметрия движка выключена</p>
          <p className="mt-1 text-micro leading-relaxed text-text-muted">
            Telemt по умолчанию не отдаёт текущие соединения. Включите параметр{' '}
            <code className="rounded bg-surface-2 px-1 py-0.5 font-mono text-[11px] text-text">server.api.runtime_edge_enabled = true</code>
            {manager ? (
              <>
                {' '}в разделе{' '}
                <Link to="/expert" className="text-accent hover:underline">Экспертные параметры</Link>
                {' '}или командой <code className="rounded bg-surface-2 px-1 py-0.5 font-mono text-[11px] text-text">mtproxyl expert set server.api runtime_edge_enabled true</code>.
              </>
            ) : (
              <>
                {' '}в{' '}
                <Link to="/config" className="text-accent hover:underline">конфигурации Telemt</Link>.
              </>
            )}
            {' '}После применения движок перезапустится, история появится через минуту.
          </p>
        </div>
      ) : (
        <>
          <div className="mb-1 grid grid-cols-2 gap-y-2.5 min-[740px]:grid-cols-5">
            <Stat label="Соединения" value={now === null ? '—' : formatNumber(now)} />
            <Stat label="Пик за 30 мин" value={peak === null ? '—' : formatNumber(peak)} />
            <Stat label="Пользователей" value={users === null ? '—' : formatNumber(users)} />
            <Stat label="Уникальных IP" value={ips === null ? '—' : formatNumber(ips)} />
            <Stat label="Пик IP за окно" value={ipsPeak === null ? '—' : formatNumber(ipsPeak)} />
          </div>
          <div className="ml-10 mr-1">
            <LoadChart
              connections={visible('connections')}
              activeUsers={visible('users')}
              uniqueIPs={visible('ips')}
              label="Нагрузка за 30 минут"
              emptyLabel={loading ? 'Загрузка истории…' : 'Первые точки появятся примерно через минуту'}
            />
            <div className="mt-1 flex justify-between text-micro text-text-muted">
              <span>30 мин назад</span>
              <span>15 мин</span>
              <span>сейчас</span>
            </div>
          </div>
          <p className="mt-2 text-micro text-text-muted">Общий для нескольких профилей IP учитывается один раз. Выберите точку на графике для подробностей.</p>
        </>
      )}
    </section>
  );
});

function Stat({ label, value }: { label: string; value: string }) {
  return (
    <div className="min-w-0 border-l border-border px-3 odd:max-[739px]:border-l-0 odd:max-[739px]:pl-0 first:border-l-0 first:pl-0">
      <div className="text-meta text-text-muted">{label}</div>
      <div className="mt-1 wrap-anywhere text-[21px] font-semibold leading-tight tabular-nums text-text">{value}</div>
    </div>
  );
}
