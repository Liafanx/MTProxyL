import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Bell } from 'lucide-react';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { mtproxylApi, type NotificationsResponse } from '@/lib/api';

const NOTIF_EVENT = 'mtproxyl:notifications';

export function emitNotificationsUpdate(data: NotificationsResponse) {
  window.dispatchEvent(new CustomEvent<NotificationsResponse>(NOTIF_EVENT, { detail: data }));
}

export function NotificationBell() {
  const { enabled: connected, toolsOnly } = useMtproxyl();
  const enabled = connected && !toolsOnly;
  const [unread, setUnread] = useState(0);
  const [severity, setSeverity] = useState<'error' | 'warn' | 'info' | 'none'>('none');

  useEffect(() => {
    if (!enabled) {
      setUnread(0);
      setSeverity('none');
      return;
    }
    let active: AbortController | null = null;

    const apply = (data: NotificationsResponse) => {
      setUnread(data.unread || 0);
      setSeverity(data.max_severity || 'none');
    };

    const load = () => {
      if (document.hidden || active) return;
      const request = new AbortController();
      active = request;
      mtproxylApi.notifications(false, request.signal).then(data => {
        if (!request.signal.aborted) apply(data);
      }).catch(() => {}).finally(() => {
        if (active === request) active = null;
      });
    };

    const cancel = () => {
      active?.abort();
      active = null;
    };

    const onEvent = (ev: Event) => {
      const detail = (ev as CustomEvent<NotificationsResponse>).detail;
      if (detail) { cancel(); apply(detail); }
    };

    const onVis = () => {
      if (document.hidden) cancel(); else load();
    };

    load();
    const timer = window.setInterval(load, 60_000);
    window.addEventListener(NOTIF_EVENT, onEvent);
    document.addEventListener('visibilitychange', onVis);

    return () => {
      cancel();
      window.clearInterval(timer);
      window.removeEventListener(NOTIF_EVENT, onEvent);
      document.removeEventListener('visibilitychange', onVis);
    };
  }, [enabled]);

  if (!enabled) return null;

  const badgeCls =
    severity === 'error'
      ? 'bg-error-strong text-error-text'
      : severity === 'warn'
        ? 'bg-warn text-bg'
        : 'bg-accent-strong text-accent-text';

  const label = unread > 0 ? `Уведомления (${unread})` : 'Уведомления';

  return (
    <Link
      to="/notifications"
      aria-label={label}
      title={label}
      className="relative tap-target flex shrink-0 items-center justify-center rounded-lg text-text-muted transition-colors hover:bg-surface-2 hover:text-text"
    >
      <Bell size={18} aria-hidden="true" />
      {unread > 0 && (
        <span
          className={`absolute right-0.5 top-0.5 flex min-w-[18px] h-[18px] items-center justify-center rounded-full px-1 text-[10px] font-bold leading-none ${badgeCls}`}
        >
          {unread > 99 ? '99+' : unread}
        </span>
      )}
    </Link>
  );
}
