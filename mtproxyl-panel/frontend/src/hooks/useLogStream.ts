import { useState, useRef, useCallback, useEffect } from 'react';
import { checkSession } from '@/lib/api';

interface LogLine {
  id: number;
  text: string;
}

interface ServerMsg {
  type: 'line' | 'history' | 'status' | 'error';
  data?: string;
  lines?: string[];
  streaming?: boolean;
  message?: string;
}

const MAX_BUFFER = 10_000;

export function useLogStream() {
  const [lines, setLines] = useState<LogLine[]>([]);
  const [streaming, setStreaming] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [paused, setPaused] = useState(false);
  const [bufferedCount, setBufferedCount] = useState(0);
  const pausedRef = useRef(false);
  const socket = useRef<WebSocket | null>(null);
  const timeout = useRef<number | undefined>(undefined);
  const frame = useRef<number | undefined>(undefined);
  const buffer = useRef<LogLine[]>([]);
  const nextId = useRef(0);

  const flush = useCallback(() => {
    if (frame.current !== undefined) cancelAnimationFrame(frame.current);
    frame.current = undefined;
    if (pausedRef.current) {
      setBufferedCount(buffer.current.length);
      return;
    }
    const batch = buffer.current;
    buffer.current = [];
    setBufferedCount(0);
    if (batch.length) setLines(prev => prev.concat(batch).slice(-MAX_BUFFER));
  }, []);

  const append = useCallback((incoming: string[]) => {
    for (const text of incoming) {
      if (typeof text === 'string') buffer.current.push({ id: nextId.current++, text });
    }
    if (buffer.current.length > MAX_BUFFER) {
      buffer.current.splice(0, buffer.current.length - MAX_BUFFER);
    }
    if (frame.current === undefined) frame.current = requestAnimationFrame(flush);
  }, [flush]);

  const disconnect = useCallback(() => {
    window.clearTimeout(timeout.current);
    const ws = socket.current;
    socket.current = null;
    ws?.close();
    if (frame.current !== undefined) cancelAnimationFrame(frame.current);
    frame.current = undefined;
  }, []);
  useEffect(() => disconnect, [disconnect]);

  const clear = useCallback(() => {
    buffer.current = [];
    setLines([]);
    setBufferedCount(0);
  }, []);

  const resume = useCallback(() => {
    pausedRef.current = false;
    setPaused(false);
    flush();
  }, [flush]);

  const stop = useCallback(() => {
    disconnect();
    setStreaming(false);
    resume();
  }, [disconnect, resume]);

  const start = useCallback((count = 200, since = '1h') => {
    if (socket.current) return;
    const base = (window as any).__BASE_PATH__ || '';
    const proto = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
    const ws = new WebSocket(`${proto}//${window.location.host}${base}/api/ws/logs`);
    socket.current = ws;
    setStreaming(true);
    setError(null);
    clear();
    timeout.current = window.setTimeout(() => {
      if (socket.current !== ws) return;
      stop();
      setError('Истекло время подключения к журналу. Попробуйте снова.');
    }, 15000);
    ws.onopen = () => {
      if (socket.current !== ws) return;
      window.clearTimeout(timeout.current);
      ws.send(JSON.stringify({ action: 'start', lines: count, since }));
    };
    ws.onmessage = event => {
      if (socket.current !== ws) return;
      let msg: ServerMsg;
      try { msg = JSON.parse(event.data); }
      catch { setError('Некорректное сообщение журнала'); return; }
      if (!msg) return;
      if (msg.type === 'history' && Array.isArray(msg.lines)) append(msg.lines);
      if (msg.type === 'line' && msg.data) append([msg.data]);
      // Сервер опускает поле streaming со значением false.
      if (msg.type === 'status' && !msg.streaming) stop();
      if (msg.type === 'error') {
        setError(msg.message ?? 'Ошибка чтения журнала');
        stop();
      }
    };
    ws.onclose = () => {
      if (socket.current !== ws) return;
      stop();
      setError('Соединение с журналом прервалось. Нажмите «Старт», чтобы подключиться снова.');
      void checkSession();
    };
  }, [append, clear, stop]);

  const pause = useCallback(() => {
    flush();
    pausedRef.current = true;
    setPaused(true);
  }, [flush]);

  return { lines, streaming, error, paused, bufferedCount, start, stop, pause, resume, clear };
}
