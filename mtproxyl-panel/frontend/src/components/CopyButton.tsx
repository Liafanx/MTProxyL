import { useEffect, useRef, useState } from 'react';
import { Copy, Check, AlertTriangle } from 'lucide-react';

export function CopyButton({ text, label }: { text: string; label?: string }) {
  const [result, setResult] = useState<'idle' | 'done' | 'error'>('idle');
  const attempt = useRef(0);

  useEffect(() => {
    setResult('idle');
    return () => { attempt.current++; };
  }, [text]);
  useEffect(() => {
    if (result === 'idle') return;
    const timer = window.setTimeout(() => setResult('idle'), 2000);
    return () => window.clearTimeout(timer);
  }, [result]);

  const handleCopy = async () => {
    const id = ++attempt.current;
    try {
      if (navigator.clipboard) {
        await navigator.clipboard.writeText(text);
      } else {
        const textarea = document.createElement('textarea');
        textarea.value = text;
        textarea.style.position = 'fixed';
        textarea.style.opacity = '0';
        document.body.appendChild(textarea);
        try {
          textarea.select();
          if (!document.execCommand('copy')) throw new Error();
        } finally { textarea.remove(); }
      }
      if (id === attempt.current) setResult('done');
    } catch {
      if (id === attempt.current) setResult('error');
    }
  };

  const status = result === 'done' ? 'Скопировано' : result === 'error' ? 'Не удалось скопировать' : '';
  const Icon = result === 'done' ? Check : result === 'error' ? AlertTriangle : Copy;
  return (
    <button
      type="button" onClick={handleCopy}
      className="inline-flex min-h-7 items-center gap-1 rounded-md bg-surface-2 px-2 py-1 text-xs text-text-secondary transition-colors hover:bg-accent/15 hover:text-accent"
      title={status || label || 'Копировать'}
      aria-label={status || label || 'Копировать'}
    >
      <Icon aria-hidden="true" size={12} className={result === 'done' ? 'text-ok' : result === 'error' ? 'text-error' : ''} />
      {label && <span>{label}</span>}
      {status && <span className="sr-only" role="status">{status}</span>}
    </button>
  );
}
