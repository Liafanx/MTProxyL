import { useCallback, useEffect, useRef, useState } from 'react';

// Каждое чтение формы заменяет предыдущее. Запись завершается даже после ухода.
export function usePageRead() {
  const request = useRef<AbortController | null>(null);
  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
      request.current?.abort();
    };
  }, []);
  return useCallback(() => {
    request.current?.abort();
    const next = new AbortController();
    if (!mounted.current) next.abort();
    request.current = next;
    return next.signal;
  }, []);
}

// Между двумя событиями React может не успеть отрисовать disabled.
export function useActionLock() {
  const lock = useRef(false);
  const [pending, setPending] = useState(false);
  const exclusive = <Args extends unknown[]>(action: (...args: Args) => Promise<void>) =>
    async (...args: Args) => {
      if (lock.current) return;
      lock.current = true;
      setPending(true);
      try {
        await action(...args);
      } finally {
        lock.current = false;
        setPending(false);
      }
    };
  return { pending, exclusive };
}

export function remainingEdits(params: { key: string; value: string }[]) {
  const values = new Map(params.map(p => [p.key, p.value]));
  return (edits: Record<string, string>) => Object.fromEntries(
    Object.entries(edits).filter(([key, value]) => values.has(key) && values.get(key) !== value),
  );
}
