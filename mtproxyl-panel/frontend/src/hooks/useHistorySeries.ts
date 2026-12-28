import { useCallback, useMemo } from 'react';
import { usePolling } from '@/hooks/usePolling';
import { ApiError, historyApi, type HistoryMetric, type HistoryRange, type HistorySeries } from '@/lib/api';

type SeriesMap = Partial<Record<HistoryMetric, HistorySeries>>;

/** История метрик с бэкенда панели; опрос ставится на паузу в скрытой вкладке. */
export function useHistorySeries(metrics: HistoryMetric[], range: HistoryRange = '30m', intervalMs = 10_000, includeUsers = false) {
  const key = metrics.join(',');
  const fetcher = useCallback(
    (signal: AbortSignal) => historyApi.get(key.split(',') as HistoryMetric[], range, signal, includeUsers),
    [key, range, includeUsers],
  );
  const { data, error, loading, refresh } = usePolling(fetcher, intervalMs, `${key}:${range}:${includeUsers}`);
  const series = useMemo(() => {
    const map: SeriesMap = {};
    if (data?.range === range) {
      for (const s of data.series) map[s.metric] = s;
    }
    return map;
  }, [data, range]);
  return { series, users: error ? undefined : data?.users, error, loading, refresh, disabled: (error instanceof ApiError && error.code === 'history_disabled') || !!error?.message.includes('history_disabled') };
}
