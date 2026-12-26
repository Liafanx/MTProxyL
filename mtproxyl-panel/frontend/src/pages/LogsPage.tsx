import { panelApi } from '@/lib/api';
import { usePolling } from '@/hooks/usePolling';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { ErrorAlert } from '@/components/ErrorAlert';
import { Button } from '@/components/ui/button';
import { useState, useEffect, useRef, useCallback, memo, useMemo } from 'react';
import { useLogStream } from '@/hooks/useLogStream';
import { parseLogLineParts, type LogPartKind } from '@/pages/logsPage.helpers';
import { Play, Square, Pause, Download, Trash2, Search, X } from 'lucide-react';

interface LogSourceStatus {
  available: boolean;
  source: string;
  target: string;
  error?: string;
}

const ANSI_RE = /\x1b\[([0-9;]*)m/g;

const ANSI_FG: Record<number, string> = {
  30: '#6b7280', 31: '#f87171', 32: '#4ade80', 33: '#facc15',
  34: '#60a5fa', 35: '#c084fc', 36: '#22d3ee', 37: '#d1d5db',
  90: '#4b5563', 91: '#f87171', 92: '#4ade80', 93: '#fde047',
  94: '#93c5fd', 95: '#d8b4fe', 96: '#67e8f9', 97: '#f9fafb',
};

interface AnsiSpan {
  text: string;
  color?: string;
  dim?: boolean;
  italic?: boolean;
  bold?: boolean;
}

function parseAnsi(raw: string): AnsiSpan[] {
  const spans: AnsiSpan[] = [];
  let lastIndex = 0;
  let color: string | undefined;
  let dim = false, italic = false, bold = false;

  const flush = (text: string) => {
    if (text) spans.push({ text, color, dim, italic, bold });
  };

  ANSI_RE.lastIndex = 0;
  let m: RegExpExecArray | null;
  while ((m = ANSI_RE.exec(raw)) !== null) {
    flush(raw.slice(lastIndex, m.index));
    lastIndex = m.index + m[0].length;
    for (const code of m[1].split(';').map(Number)) {
      if (code === 0)  { color = undefined; dim = false; italic = false; bold = false; }
      else if (code === 1) bold   = true;
      else if (code === 2) dim    = true;
      else if (code === 3) italic = true;
      else if (ANSI_FG[code]) color = ANSI_FG[code];
    }
  }
  flush(raw.slice(lastIndex));
  return spans;
}

const LOG_PART_CLASSES: Record<LogPartKind, string> = {
  timestamp: 'text-text-secondary',
  host: 'text-text-secondary',
  service: 'text-accent font-semibold',
  'level-error': 'text-danger font-semibold',
  'level-warn': 'text-warning font-semibold',
  'level-info': 'text-success font-semibold',
  'level-debug': 'text-text-secondary font-semibold',
  ip: 'text-accent',
  key: 'text-primary',
  plain: '',
};

function renderStructuredText(text: string): React.ReactNode[] {
  return parseLogLineParts(text).map((part, i) => (
    <span key={i} className={LOG_PART_CLASSES[part.kind]}>
      {part.text}
    </span>
  ));
}

function renderLogLine(raw: string): React.ReactNode {
  const spans = parseAnsi(raw);

  return (
    <>
      {spans.map((s, i) => {
        const style: React.CSSProperties = {};
        if (s.color)  style.color      = s.color;
        if (s.dim)    style.opacity    = 0.45;
        if (s.italic) style.fontStyle  = 'italic';
        if (s.bold)   style.fontWeight = 600;

        return (
          <span key={i} style={style}>
            {renderStructuredText(s.text)}
          </span>
        );
      })}
    </>
  );
}

const LINE_OPTIONS = [100, 200, 500, 1000];
const SINCE_OPTIONS = [
  { value: '1h', label: 'Последний час' },
  { value: '2h', label: '2 часа' },
  { value: '12h', label: '12 часов' },
  { value: '24h', label: '24 часа' },
  { value: '7d', label: '7 дней' },
  { value: 'all', label: 'Всё доступное' },
];

const LogRow = memo(function LogRow({ text }: { text: string }) {
  return <div className="whitespace-pre-wrap break-all">{renderLogLine(text)}</div>;
});

export function LogsPage() {
  const { engineKind } = useMtproxyl();
  const { data: status, loading: statusLoading, error: statusError, refresh } = usePolling(
    signal => panelApi.get<LogSourceStatus>('/logs/status', signal), 0,
  );
  const [search, setSearch] = useState('');
  const [initialLines, setInitialLines] = useState(200);
  const [since, setSince] = useState('1h');
  const logContainerRef = useRef<HTMLDivElement>(null);
  const autoScrollRef = useRef(true);
  const [showScrollButton, setShowScrollButton] = useState(false);

  const {
    lines,
    streaming,
    error,
    paused,
    bufferedCount,
    start,
    stop,
    pause,
    resume,
    clear,
  } = useLogStream();

  useEffect(() => {
    if (autoScrollRef.current && logContainerRef.current) {
      logContainerRef.current.scrollTop = logContainerRef.current.scrollHeight;
    }
  }, [lines]);

  const handleScroll = useCallback(() => {
    const el = logContainerRef.current;
    if (!el) return;
    const atBottom = el.scrollHeight - el.scrollTop - el.clientHeight < 50;
    autoScrollRef.current = atBottom;
    setShowScrollButton(!atBottom && streaming);
  }, [streaming]);

  const scrollToBottom = useCallback(() => {
    if (logContainerRef.current) {
      logContainerRef.current.scrollTop = logContainerRef.current.scrollHeight;
      autoScrollRef.current = true;
      setShowScrollButton(false);
    }
  }, []);

  const handleDownload = useCallback(() => {
    const text = lines.map((l) => l.text).join('\n');
    const blob = new Blob([text], { type: 'text/plain' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    const prefix = engineKind === 'mtdd' ? 'mtdd' : 'telemt';
    a.download = `${prefix}-logs-${new Date().toISOString().slice(0, 19).replace(/:/g, '-')}.log`;
    a.click();
    URL.revokeObjectURL(url);
  }, [lines, engineKind]);

  const filteredLines = useMemo(() => {
    const query = search.toLowerCase();
    return query ? lines.filter(line => line.text.toLowerCase().includes(query)) : lines;
  }, [lines, search]);

  if (statusLoading) {
    return (
      <div className="p-4 lg:p-6">
        <h1 className="text-xl font-semibold text-text-primary mb-4">Логи</h1>
        <div role="status" className="text-text-secondary">Загрузка…</div>
      </div>
    );
  }

  if (statusError || (status && !status.available)) {
    return (
      <div className="p-4 lg:p-6">
        <h1 className="text-xl font-semibold text-text-primary mb-4">Логи</h1>
        <ErrorAlert message={statusError?.message || status?.error || 'Источник логов недоступен'} onRetry={refresh} />
      </div>
    );
  }

  return (
    <div className="p-4 lg:p-6 flex flex-col h-[calc(100dvh-7.5rem-env(safe-area-inset-top)-env(safe-area-inset-bottom))] min-[600px]:h-dvh">
      <div className="flex items-center justify-between mb-3 gap-2 flex-wrap">
        <div className="flex items-center gap-2.5 flex-wrap min-w-0">
          <h1 className="text-xl font-semibold text-text-primary">Логи</h1>
          {status && (
            <span className="text-xs px-2 py-1 rounded-md bg-surface-secondary text-text-secondary truncate max-w-full">
              {status.source}: {status.target}
            </span>
          )}
        </div>
        {search && lines.length > 0 && (
          <span role="status" className="text-xs text-text-secondary tabular-nums">
            Найдено: {filteredLines.length} из {lines.length}
          </span>
        )}
      </div>

      {/* Controls */}
      <div className="flex items-center gap-2 mb-3 flex-wrap">
        {!streaming ? (
          <Button size="sm" onClick={() => start(initialLines, since)}>
            <Play className="w-3.5 h-3.5" aria-hidden="true" />
            Старт
          </Button>
        ) : (
          <Button
            size="sm"
            onClick={stop}
            className="bg-error-strong text-error-text hover:bg-error-strong/85"
          >
            <Square className="w-3.5 h-3.5" aria-hidden="true" />
            Остановить
          </Button>
        )}

        {streaming && (
          <Button size="sm" variant="outline" onClick={paused ? resume : pause}>
            <Pause className="w-3.5 h-3.5" aria-hidden="true" />
            {paused ? `Продолжить (${bufferedCount})` : 'Пауза'}
          </Button>
        )}

        <select
          aria-label="Количество строк"
          value={initialLines}
          onChange={(e) => setInitialLines(Number(e.target.value))}
          disabled={streaming}
          className="min-h-10 sm:min-h-9 px-2.5 py-1.5 text-sm bg-surface-secondary text-text-primary rounded-lg border border-border disabled:opacity-50"
        >
          {LINE_OPTIONS.map((n) => (
            <option key={n} value={n}>{n} строк</option>
          ))}
        </select>

        <select
          aria-label="Период"
          value={since}
          onChange={(e) => setSince(e.target.value)}
          disabled={streaming}
          className="min-h-10 sm:min-h-9 px-2.5 py-1.5 text-sm bg-surface-secondary text-text-primary rounded-lg border border-border disabled:opacity-50"
        >
          {SINCE_OPTIONS.map((opt) => (
            <option key={opt.value} value={opt.value}>{opt.label}</option>
          ))}
        </select>

        <div className="relative flex-1 min-w-[180px] max-w-[400px]">
          <Search className="pointer-events-none absolute left-2.5 top-1/2 -translate-y-1/2 w-4 h-4 text-text-secondary" aria-hidden="true" />
          <input
            type="search"
            aria-label="Фильтр логов"
            placeholder="Фильтр логов…"
            autoComplete="off"
            spellCheck={false}
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            className="min-h-10 sm:min-h-9 w-full pl-8 pr-9 py-1.5 text-sm bg-surface-secondary text-text-primary rounded-lg border border-border placeholder:text-text-secondary [&::-webkit-search-cancel-button]:hidden"
          />
          {search && (
            <button
              type="button"
              onClick={() => setSearch('')}
              aria-label="Очистить фильтр логов"
              className="absolute inset-y-0 right-0 flex w-9 items-center justify-center rounded-lg text-text-secondary hover:text-text-primary"
            >
              <X className="w-4 h-4" aria-hidden="true" />
            </button>
          )}
        </div>

        <div className="flex items-center gap-1 ml-auto">
          <button
            type="button"
            onClick={handleDownload}
            disabled={lines.length === 0}
            className="flex h-10 w-10 sm:h-9 sm:w-9 items-center justify-center text-text-secondary hover:text-text-primary hover:bg-surface-2 rounded-lg transition-colors disabled:opacity-30"
            title="Скачать логи"
            aria-label="Скачать логи"
          >
            <Download className="w-4 h-4" aria-hidden="true" />
          </button>
          <button
            type="button"
            onClick={clear}
            disabled={lines.length === 0}
            className="flex h-10 w-10 sm:h-9 sm:w-9 items-center justify-center text-text-secondary hover:text-text-primary hover:bg-surface-2 rounded-lg transition-colors disabled:opacity-30"
            title="Очистить логи"
            aria-label="Очистить логи"
          >
            <Trash2 className="w-4 h-4" aria-hidden="true" />
          </button>
        </div>
      </div>

      {/* Error */}
      {error && (
        <div role="alert" className="mb-3 bg-error/10 border border-error/30 rounded-lg px-3 py-2 text-sm text-error">
          {error}
        </div>
      )}

      {/* Log output */}
      <div className="relative flex-1 min-h-0 flex flex-col">
        <div
          ref={logContainerRef}
          onScroll={handleScroll}
          className="flex-1 overflow-auto overscroll-contain bg-surface text-text-primary rounded-lg border border-border font-mono text-xs leading-5 p-3"
        >
          {filteredLines.length === 0 && !streaming ? (
            <div className="text-text-secondary text-center py-8">
              {lines.length === 0
                ? 'Нажмите «Старт», чтобы начать поток логов'
                : 'Нет строк, подходящих под фильтр'}
            </div>
          ) : (
            filteredLines.map((line) => (
              <LogRow key={line.id} text={line.text} />
            ))
          )}
        </div>

        {showScrollButton && (
          <button
            type="button"
            onClick={scrollToBottom}
            className="absolute bottom-3 right-3 px-3 py-2 text-xs font-semibold bg-accent-strong text-accent-text rounded-full shadow-lg z-10 hover:bg-accent-hover transition-colors"
          >
            Новые строки ↓
          </button>
        )}
      </div>
    </div>
  );
}
