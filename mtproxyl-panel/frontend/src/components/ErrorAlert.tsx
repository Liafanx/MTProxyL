import { AlertTriangle } from 'lucide-react';

interface ErrorAlertProps {
  message: string;
  onRetry?: () => void;
}

export function ErrorAlert({ message, onRetry }: ErrorAlertProps) {
  return (
    <div role="alert" className="flex min-w-0 flex-wrap items-center gap-3 rounded-xl border border-error/30 bg-error/10 p-4">
      <AlertTriangle size={18} className="shrink-0 text-error" />
      <span className="min-w-[min(100%,160px)] flex-1 wrap-anywhere text-sm text-error">{message}</span>
      {onRetry && (
        <button
          type="button"
          onClick={onRetry}
          className="ml-auto min-h-10 rounded-md bg-error/12 px-3 text-xs font-semibold text-error transition-colors hover:bg-error/20"
        >
          Повторить
        </button>
      )}
    </div>
  );
}
