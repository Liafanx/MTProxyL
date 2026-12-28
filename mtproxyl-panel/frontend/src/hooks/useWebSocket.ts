import { checkSession } from '@/lib/api';
import { createContext, useContext, useEffect, useRef, useState, useCallback } from 'react';

interface ServerMessage {
  type: 'data' | 'error';
  endpoint: string;
  data?: unknown;
  error?: string;
  timestamp: number;
}

type DataMap = Record<string, unknown>;
type ErrorMap = Record<string, string>;
type Subscriber = { endpoints: string[]; interval: number };

interface WsContextValue {
  data: DataMap;
  errors: ErrorMap;
  connected: boolean;
  subscribe: (id: string, endpoints: string[], interval?: number) => void;
  unsubscribe: (id: string) => void;
  refresh: () => void;
}

export const WsContext = createContext<WsContextValue>({
  data: {},
  errors: {},
  connected: false,
  subscribe: () => {},
  unsubscribe: () => {},
  refresh: () => {},
});

export function useWsProvider(): WsContextValue {
  const [data, setData] = useState<DataMap>({});
  const [errors, setErrors] = useState<ErrorMap>({});
  const [connected, setConnected] = useState(false);
  const wsRef = useRef<WebSocket | null>(null);
  const reconnectTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const subscribers = useRef<Map<string, Subscriber>>(new Map());
  const active = useRef(false);
  const connectionStarted = useRef(0);
  const responses = useRef<Map<string, number>>(new Map());
  const frame = useRef<number | null>(null);
  const pending = useRef(new Map<string, { data?: unknown; error?: string }>());

  const getAggregated = useCallback(() => {
    const endpointIntervals = new Map<string, number>();
    for (const sub of subscribers.current.values()) {
      for (const ep of sub.endpoints) {
        const existing = endpointIntervals.get(ep);
        if (!existing || sub.interval < existing) {
          endpointIntervals.set(ep, sub.interval);
        }
      }
    }
    return endpointIntervals;
  }, []);

  const lastSubscription = useRef('');
  const idleTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const watchdog = useRef<ReturnType<typeof setInterval> | undefined>(undefined);

  const disconnect = useCallback(() => {
    clearTimeout(idleTimer.current);
    clearTimeout(reconnectTimer.current);
    clearInterval(watchdog.current);
    const previous = wsRef.current;
    wsRef.current = null;
    lastSubscription.current = '';
    responses.current.clear();
    if (frame.current !== null) cancelAnimationFrame(frame.current);
    frame.current = null;
    pending.current.clear();
    previous?.close();
    setConnected(false);
  }, []);

  const sendSubscriptions = useCallback(() => {
    const ws = wsRef.current;
    if (ws?.readyState !== WebSocket.OPEN) return;
    const agg = getAggregated();
    const endpoints = [...agg.keys()].sort();
    const interval = agg.size ? Math.min(...agg.values()) : 5;
    const message = JSON.stringify({ type: 'subscribe', endpoints, interval });
    if (message === lastSubscription.current) return;
    responses.current = new Map(endpoints.map(ep => [ep, responses.current.get(ep) ?? Date.now()]));
    lastSubscription.current = message;
    ws.send(message);
  }, [getAggregated]);

  const connect = useCallback(() => {
    if (!active.current || document.hidden || !subscribers.current.size) return;
    if (wsRef.current) return;
    clearTimeout(reconnectTimer.current);
    const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
    const base = (window as any).__BASE_PATH__ || '';
    const ws = new WebSocket(`${proto}//${location.host}${base}/api/ws`);
    wsRef.current = ws;
    connectionStarted.current = Date.now();
    const current = () => active.current && wsRef.current === ws;
    ws.onopen = () => {
      if (!current()) return;
      setConnected(true);
      sendSubscriptions();
    };
    // Снимки всех метрик за кадр обновляют React вместе. Очередь ограничена подписками.
    const flush = () => {
      frame.current = null;
      if (!current()) return;
      const batch = [...pending.current];
      pending.current.clear();
      if (!batch.length) return;
      const updates = batch.filter(([, entry]) => 'data' in entry);
      if (updates.length) {
        setData(prev => {
          const next = { ...prev };
          for (const [endpoint, entry] of updates) next[endpoint] = entry.data;
          return next;
        });
      }
      setErrors(prev => {
        let next = prev;
        for (const [endpoint, entry] of batch) {
          if (prev[endpoint] === entry.error) continue;
          if (next === prev) next = { ...prev };
          if (entry.error) next[endpoint] = entry.error;
          else delete next[endpoint];
        }
        return next;
      });
    };
    ws.onmessage = event => {
      if (!current()) return;
      let msg: ServerMessage;
      try { msg = JSON.parse(event.data); } catch { return; }
      if (!msg || !responses.current.has(msg.endpoint)) return;
      responses.current.set(msg.endpoint, Date.now());
      if (msg.type === 'data') {
        pending.current.set(msg.endpoint, { data: msg.data });
      } else if (msg.type === 'error') {
        pending.current.set(msg.endpoint, {
          ...pending.current.get(msg.endpoint),
          error: msg.error || 'Не удалось получить данные',
        });
      } else return;
      if (frame.current === null) frame.current = requestAnimationFrame(flush);
    };
    ws.onclose = () => {
      if (!current()) return;
      disconnect();
      if (document.hidden || !subscribers.current.size) return;
      void checkSession();
      reconnectTimer.current = setTimeout(connect, 3000);
    };
    ws.onerror = () => { if (current()) ws.close(); };

    watchdog.current = setInterval(() => {
      if (!current() || document.hidden) return;
      const now = Date.now();
      const interval = Math.min(...getAggregated().values());
      const limit = Math.max(30000, interval * 1000 + 15000);
      if ((ws.readyState === WebSocket.CONNECTING && now - connectionStarted.current > 30000)
        || (ws.readyState === WebSocket.OPEN && [...responses.current.values()].some(t => now - t > limit))) {
        disconnect();
        connect();
      }
    }, 5000);
  }, [disconnect, getAggregated, sendSubscriptions]);

  const restart = useCallback(() => {
    disconnect();
    connect();
  }, [connect, disconnect]);

  useEffect(() => {
    active.current = true;
    connect();
    const visible = () => { if (document.hidden) disconnect(); else connect(); };
    const onPageShow = (event: PageTransitionEvent) => { if (event.persisted) restart(); };
    document.addEventListener('visibilitychange', visible);
    window.addEventListener('pageshow', onPageShow);
    window.addEventListener('online', restart);
    return () => {
      active.current = false;
      disconnect();
      document.removeEventListener('visibilitychange', visible);
      window.removeEventListener('pageshow', onPageShow);
      window.removeEventListener('online', restart);
    };
  }, [connect, disconnect, restart]);

  const subscribe = useCallback((id: string, endpoints: string[], interval = 5) => {
    clearTimeout(idleTimer.current);
    subscribers.current.set(id, { endpoints, interval });
    connect();
    sendSubscriptions();
  }, [connect, sendSubscriptions]);

  const unsubscribe = useCallback((id: string) => {
    subscribers.current.delete(id);
    if (!active.current) return;
    const wanted = getAggregated();
    for (const endpoint of pending.current.keys()) {
      if (!wanted.has(endpoint)) pending.current.delete(endpoint);
    }
    const prune = <T,>(obj: Record<string, T>) => Object.fromEntries(
      Object.entries(obj).filter(([ep]) => wanted.has(ep)),
    );
    setData(prune);
    setErrors(prune);
    // Переход между двумя страницами за один кадр не требует нового соединения.
    queueMicrotask(() => {
      if (!active.current) return;
      sendSubscriptions();
      if (!subscribers.current.size && wsRef.current) {
        clearTimeout(idleTimer.current);
        idleTimer.current = setTimeout(disconnect, 1500);
      }
    });
  }, [disconnect, getAggregated, sendSubscriptions]);

  return { data, errors, connected, subscribe, unsubscribe, refresh: restart };
}

// Hook for pages to subscribe to specific endpoints
export function useWsSubscription(id: string, endpoints: string[], interval = 5) {
  const ctx = useContext(WsContext);
  const endpointsKey = endpoints.join(',');

  useEffect(() => {
    ctx.subscribe(id, endpoints, interval);
    return () => ctx.unsubscribe(id);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [id, endpointsKey, interval]);

  return {
    data: Object.fromEntries(endpoints.filter(endpoint => endpoint in ctx.data).map(endpoint => [endpoint, ctx.data[endpoint]])),
    errors: Object.fromEntries(endpoints.filter(endpoint => endpoint in ctx.errors).map(endpoint => [endpoint, ctx.errors[endpoint]])),
    loading: endpoints.some(endpoint => !(endpoint in ctx.data) && !(endpoint in ctx.errors)),
    connected: ctx.connected,
    refresh: ctx.refresh,
  };
}

// Helper to get typed data from the map
export function useEndpoint<T>(dataMap: DataMap, endpoint: string): T | null {
  return (dataMap[endpoint] as T) ?? null;
}
