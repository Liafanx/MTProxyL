import { createContext, useCallback, useContext, useEffect, useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { mtproxylApi, type MtproxylAvailability, type MtproxylMode, type MtproxylModeStatus, type MtproxylOperation } from '@/lib/api';

export type EngineKind = 'telemt' | 'mtdd';
interface MtproxylState {
  enabled: boolean;
  mode: MtproxylMode | '';
  apiMismatch?: string;
  engineKind?: EngineKind;
  toolsOnly?: boolean;
  details?: MtproxylModeStatus;
  detailsError?: string;
  loading: boolean;
  error?: string;
  operation?: MtproxylOperation | null;
  refresh?: () => Promise<void>;
  observe?: () => void;
  setOperation?: (op: MtproxylOperation | null) => void;
}

export const MtproxylContext = createContext<MtproxylState>({ enabled: false, mode: '', loading: true });

// У панели один слот операций. Страницы и меню читают его из одного ответа.
export function useMtproxylAvailability(): MtproxylState {
  const { pathname } = useLocation();
  const [status, setStatus] = useState<MtproxylAvailability | null>(null);
  const [error, setError] = useState('');
  const [operation, setOperationState] = useState<MtproxylOperation | null>(null);
  const [poll, setPoll] = useState(0);
  const [detailsError, setDetailsError] = useState('');
  const activePath = useRef('');
  const current = useRef<AbortController | null>(null);
  const lastPath = useRef('');
  const path = useRef(pathname);
  path.current = pathname;

  const refresh = useCallback(async () => {
    if (current.current && activePath.current === path.current) return;
    current.current?.abort();
    const controller = new AbortController();
    current.current = controller;
    const from = path.current;
    activePath.current = from;
    const includeMode = from === '/' || from === '/mode';
    try {
      let next = await mtproxylApi.status(controller.signal, includeMode);
      if (controller.signal.aborted) return;
      if (next.enabled && !next.mode) throw new Error('Не удалось определить режим MTProxyL. Проверьте доступ панели к CLI.');
      let detailFailure = '';
      if (includeMode && next.enabled && !next.mode_status) {
        try {
          const details = await mtproxylApi.getMode(controller.signal);
          next = { ...next, mode_status: details };
        } catch (e) {
          detailFailure = e instanceof Error ? e.message : 'Не удалось получить состояние прокси';
        }
      }
      if (controller.signal.aborted) return;
      lastPath.current = from;
      setOperationState(next.operation ?? null);
      setDetailsError(detailFailure);
      setStatus(next);
      setError('');
    } catch (e) {
      if (!controller.signal.aborted) setError(e instanceof Error ? e.message : 'Не удалось получить статус MTProxyL');
    } finally {
      if (current.current === controller) {
        current.current = null;
        setPoll(n => n + 1);
      }
    }
  }, []);

  useEffect(() => {
    void refresh();
    const visible = () => { if (!document.hidden) void refresh(); };
    document.addEventListener('visibilitychange', visible);
    return () => {
      document.removeEventListener('visibilitychange', visible);
      current.current?.abort();
      current.current = null;
    };
  }, [refresh]);

  useEffect(() => {
    if (operation?.phase !== 'running' || document.hidden) return;
    const timer = window.setTimeout(() => {
      if (!document.hidden) void refresh();
    }, 2000);
    return () => window.clearTimeout(timer);
  }, [operation, poll, refresh]);

  const observe = useCallback(() => {
    if (lastPath.current !== path.current && !document.hidden) void refresh();
  }, [refresh]);

  const setOperation = useCallback((op: MtproxylOperation | null) => {
    current.current?.abort();
    current.current = null;
    setOperationState(op);
    if (op && op.phase !== 'running') void refresh();
  }, [refresh]);

  return {
    enabled: status?.enabled ?? false, mode: status?.mode ?? '',
    apiMismatch: status?.api_mismatch ?? '',
    details: lastPath.current === pathname ? status?.mode_status : undefined,
    toolsOnly: status?.tools_only === true,
    detailsError: error || detailsError,
    engineKind: status?.engine_kind === 'mtdd' ? 'mtdd' : 'telemt',
    loading: !status && !error, error, operation, refresh, observe, setOperation,
  };
}

export const useMtproxyl = () => {
  const ctx = useContext(MtproxylContext);
  return { ...ctx, engineKind: ctx.engineKind ?? ('telemt' as EngineKind) };
};

export const useManagerOnly = () => {
  const { mode, loading } = useMtproxyl();
  return { allowed: mode === 'manager', mode, loading };
};

function belongsHere(op: MtproxylOperation, scope?: string[]): boolean {
  if (!scope?.length) return true;
  if (!op.name) return op.phase === 'idle';
  return scope.some(prefix => op.name!.startsWith(prefix));
}

export function useMtproxylOperation(onFinished?: () => void, scope?: string[]) {
  const { observe, setOperation, operation: shared } = useMtproxyl();
  const operation = shared && belongsHere(shared, scope) ? shared : null;
  const previous = useRef<MtproxylOperation | null>(null);
  const finished = useRef(onFinished);
  finished.current = onFinished;

  useEffect(() => { observe?.(); }, [observe]);
  useEffect(() => {
    const wasRunning = previous.current?.phase === 'running';
    previous.current = operation;
    if (wasRunning && operation?.phase !== 'running') finished.current?.();
  }, [operation]);

  const start = useCallback((op: MtproxylOperation) => {
    setOperation?.(op);
    if (op.phase !== 'running') finished.current?.();
  }, [setOperation]);

  const dismiss = useCallback(() => {
    if (!operation || operation.phase === 'running' || operation !== shared) return;
    setOperation?.(null);
    void mtproxylApi.dismissOperation().catch(() => observe?.());
  }, [operation, shared, setOperation, observe]);

  return { operation, start, dismiss, running: operation?.phase === 'running' };
}
