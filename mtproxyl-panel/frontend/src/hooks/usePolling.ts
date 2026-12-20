import { useState, useEffect, useCallback, useRef } from 'react';

// Таймер запускается после завершения чтения. При смене параметров, уходе
// со страницы или ручном обновлении предыдущий результат больше не нужен.
export function usePolling<T>(
  fetcher: (signal: AbortSignal) => Promise<T>,
  intervalMs: number | ((value: T | undefined) => number) = 5000,
  queryKey?: string,
  enabled = true,
) {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<Error | null>(null);
  const [loading, setLoading] = useState(enabled);
  const [refreshing, setRefreshing] = useState(false);
  const fetcherRef = useRef(fetcher);
  fetcherRef.current = fetcher;
  const intervalRef = useRef(intervalMs);
  intervalRef.current = intervalMs;
  const fixedInterval = typeof intervalMs === 'number' ? intervalMs : undefined;
  const refreshRef = useRef<() => void>(() => {});
  const refresh = useCallback(() => refreshRef.current(), []);

  useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    let active: AbortController | undefined;
    let disposed = false;

    const stop = () => {
      clearTimeout(timer);
      active?.abort();
      active = undefined;
    };

    const tick = async (manual = false) => {
      if (disposed || !enabled || document.hidden || (active && !manual)) return;
      stop();
      const request = new AbortController();
      active = request;
      if (manual) setRefreshing(true);
      let result: T | undefined;
      try {
        result = await fetcherRef.current(request.signal);
        if (request.signal.aborted) return;
        setData(result);
        setError(null);
      } catch (e) {
        if (!request.signal.aborted) setError(e instanceof Error ? e : new Error(String(e)));
      } finally {
        if (active === request && !disposed) {
          active = undefined;
          setLoading(false);
          setRefreshing(false);
          const interval = intervalRef.current;
          const delay = typeof interval === 'number' ? interval : interval(result);
          if (!document.hidden && delay > 0) timer = setTimeout(tick, delay);
        }
      }
    };

    const visible = () => {
      if (document.hidden) stop();
      else void tick();
    };
    setData(null);
    setError(null);
    setLoading(enabled);
    setRefreshing(false);
    if (!enabled) return;
    refreshRef.current = () => { void tick(true); };
    document.addEventListener('visibilitychange', visible);
    void tick();
    return () => {
      disposed = true;
      stop();
      refreshRef.current = () => {};
      document.removeEventListener('visibilitychange', visible);
    };
  }, [fixedInterval, queryKey, enabled]);

  return { data, error, loading, refreshing, refresh };
}
