type Flight = {
  controller: AbortController;
  result: Promise<unknown>;
  waiters: number;
};

const pending = new Map<string, Flight>();

// После записи следующий читатель не должен присоединяться к предыдущей загрузке.
export function forgetReads() {
  pending.clear();
}

// Общим бывает только незавершённый GET. У каждого потребителя своя отмена.
export function sharedRead<T>(url: string, run: (signal: AbortSignal) => Promise<T>, signal?: AbortSignal | null): Promise<T> {
  const abort = () => new DOMException('Запрос отменён', 'AbortError');
  if (signal?.aborted) return Promise.reject(abort());
  let current = pending.get(url);
  if (!current) {
    const controller = new AbortController();
    current = { controller, result: run(controller.signal), waiters: 0 };
    if (pending.size < 64) pending.set(url, current);
    const remove = () => { if (pending.get(url) === current) pending.delete(url); };
    current.result.then(remove, remove);
  }
  const flight = current;
  flight.waiters++;
  if (!signal) return flight.result as Promise<T>;
  return new Promise<T>((resolve, reject) => {
    const cancel = () => {
      if (--flight.waiters === 0) {
        if (pending.get(url) === flight) pending.delete(url);
        flight.controller.abort();
      }
      reject(abort());
    };
    signal.addEventListener('abort', cancel, { once: true });
    flight.result.then(
      value => { signal.removeEventListener('abort', cancel); resolve(value as T); },
      error => { signal.removeEventListener('abort', cancel); reject(error); },
    );
  });
}
