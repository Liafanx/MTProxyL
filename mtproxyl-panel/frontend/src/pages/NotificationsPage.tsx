import { useCallback, useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import {
  AlertTriangle,
  ArrowRight,
  Bell,
  Bot,
  Check,
  CheckCheck,
  CheckCircle2,
  Eye,
  EyeOff,
  Info,
  RefreshCw,
  XCircle,
} from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Card, CardContent } from '@/components/ui/card';
import { ErrorAlert } from '@/components/ErrorAlert';
import { emitNotificationsUpdate } from '@/components/NotificationBell';
import { mtproxylApi, type NotificationItem, type NotificationsResponse } from '@/lib/api';

type SeverityFilter = 'all' | 'error' | 'warn' | 'info';

const CATEGORY_LABELS: Record<string, string> = {
  proxy: 'Прокси',
  certs: 'Сертификаты',
  availability: 'Доступность',
  limits: 'Лимиты',
  update: 'Обновление',
};

const SEVERITY_META: Record<
  string,
  { label: string; icon: typeof Info; badgeCls: string; borderCls: string }
> = {
  error: {
    label: 'Ошибка',
    icon: XCircle,
    badgeCls: 'bg-error/15 text-error border-error/30',
    borderCls: 'border-l-error',
  },
  warn: {
    label: 'Предупреждение',
    icon: AlertTriangle,
    badgeCls: 'bg-warning/15 text-warning border-warning/30',
    borderCls: 'border-l-warning',
  },
  info: {
    label: 'Информация',
    icon: Info,
    badgeCls: 'bg-accent/15 text-accent border-accent/30',
    borderCls: 'border-l-accent',
  },
};

export default function NotificationsPage() {
  const [data, setData] = useState<NotificationsResponse | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [filter, setFilter] = useState<SeverityFilter>('all');
  const [showDismissed, setShowDismissed] = useState(false);

  const load = useCallback(async (refresh = false) => {
    setLoading(true);
    setError(null);
    try {
      const res = await mtproxylApi.notifications(refresh);
      setData(res);
      emitNotificationsUpdate(res);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось загрузить уведомления');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load(false);
  }, [load]);

  async function ack(payload: { id?: string; all?: boolean; action: 'read' | 'unread' | 'dismiss' | 'restore' }) {
    setBusy(true);
    setError(null);
    try {
      const res = await mtproxylApi.ackNotification(payload);
      setData(res);
      emitNotificationsUpdate(res);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось обновить статус уведомления');
    } finally {
      setBusy(false);
    }
  }

  const allItems = data?.items ?? [];
  const visibleItems = allItems.filter((it) => {
    if (!showDismissed && it.dismissed) return false;
    if (filter !== 'all' && it.severity !== filter) return false;
    return true;
  });

  const countBySev = (sev: 'error' | 'warn' | 'info') =>
    allItems.filter((it) => !it.dismissed && it.severity === sev).length;

  return (
    <div className="p-4 lg:p-6 space-y-4">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <h1 className="text-xl font-semibold text-text-primary flex items-center gap-2">
            <Bell className="w-5 h-5 text-accent shrink-0" />
            Уведомления
          </h1>
          <p className="text-sm text-text-secondary mt-1">
            Актуальные предупреждения по движку, сертификатам, доступности, срокам доступа и обновлениям.
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          {(data?.unread ?? 0) > 0 && (
            <Button
              size="sm"
              variant="outline"
              disabled={busy || loading}
              onClick={() => ack({ all: true, action: 'read' })}
            >
              <CheckCheck className="w-4 h-4" />
              Прочитать все
            </Button>
          )}
          <Button size="sm" variant="outline" disabled={loading || busy} onClick={() => load(true)}>
            <RefreshCw className={`w-4 h-4 ${loading ? 'animate-spin' : ''}`} />
            Обновить
          </Button>
        </div>
      </div>

      {error && <ErrorAlert message={error} onRetry={() => load(true)} />}

      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex flex-wrap gap-1.5" role="group" aria-label="Фильтр по уровню">
          {(
            [
              ['all', `Все (${data?.active ?? 0})`],
              ['error', `Ошибки (${countBySev('error')})`],
              ['warn', `Предупреждения (${countBySev('warn')})`],
              ['info', `Информация (${countBySev('info')})`],
            ] as const
          ).map(([key, label]) => (
            <Button
              key={key}
              size="sm"
              variant={filter === key ? 'default' : 'outline'}
              onClick={() => setFilter(key)}
            >
              {label}
            </Button>
          ))}
        </div>

        {(data?.dismissed ?? 0) > 0 && (
          <div className="flex flex-wrap items-center gap-2">
            <Button
              size="sm"
              variant="ghost"
              onClick={() => setShowDismissed((v) => !v)}
            >
              {showDismissed ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
              {showDismissed ? 'Скрыть убранные' : `Показать скрытые (${data?.dismissed ?? 0})`}
            </Button>
            {showDismissed && (
              <Button
                size="sm"
                variant="outline"
                disabled={busy}
                onClick={() => ack({ all: true, action: 'restore' })}
              >
                Вернуть все
              </Button>
            )}
          </div>
        )}
      </div>

      {loading && !data ? (
        <div role="status" className="text-sm text-text-secondary">
          Проверка уведомлений…
        </div>
      ) : visibleItems.length === 0 ? (
        <Card>
          <CardContent className="p-6 flex items-center gap-3 text-sm text-text-secondary">
            <CheckCircle2 className="w-5 h-5 text-success shrink-0" />
            <span>
              {filter === 'all'
                ? 'Активных уведомлений нет — все проверяемые узлы и сертификаты в порядке.'
                : 'По выбранному фильтру уведомлений нет.'}
            </span>
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-3">
          {visibleItems.map((item) => (
            <NotificationCard
              key={item.id}
              item={item}
              busy={busy}
              onAck={(action) => ack({ id: item.id, action })}
            />
          ))}
        </div>
      )}

      <Card>
        <CardContent className="p-4 flex flex-wrap items-center justify-between gap-3 text-sm">
          <div className="flex items-center gap-2.5 min-w-0">
            <Bot className="w-4 h-4 text-accent shrink-0" />
            <span className="text-text-secondary">
              Для доставки оповещений в Telegram (включая сертификаты, DC, доступность и лимиты) настройте бота.
            </span>
          </div>
          <Link to="/tgbot" className="text-accent font-medium hover:underline inline-flex items-center gap-1 shrink-0">
            Телеграм-бот
            <ArrowRight className="w-3.5 h-3.5" />
          </Link>
        </CardContent>
      </Card>
    </div>
  );
}

function NotificationCard({
  item,
  busy,
  onAck,
}: {
  item: NotificationItem;
  busy: boolean;
  onAck: (action: 'read' | 'unread' | 'dismiss' | 'restore') => void;
}) {
  const meta = SEVERITY_META[item.severity] ?? SEVERITY_META.info;
  const Icon = meta.icon;

  return (
    <Card
      className={`border-l-4 ${meta.borderCls} ${item.dismissed ? 'opacity-60' : item.read ? 'opacity-85' : ''}`}
    >
      <CardContent className="p-4 space-y-2.5">
        <div className="flex flex-wrap items-start justify-between gap-2">
          <div className="flex flex-wrap items-center gap-2 min-w-0">
            <span
              className={`inline-flex items-center gap-1 text-xs font-medium px-2 py-0.5 rounded-full border ${meta.badgeCls}`}
            >
              <Icon className="w-3.5 h-3.5 shrink-0" />
              {meta.label}
            </span>
            <span className="text-xs px-2 py-0.5 rounded bg-bg-tertiary text-text-secondary">
              {CATEGORY_LABELS[item.category] ?? item.category}
            </span>
            {!item.read && !item.dismissed && (
              <span className="text-[11px] font-semibold text-accent">Новое</span>
            )}
            {item.dismissed && (
              <span className="text-[11px] text-text-secondary">Скрыто</span>
            )}
          </div>
          <div className="flex flex-wrap items-center gap-1.5">
            {!item.dismissed && (
              <Button
                size="sm"
                variant="ghost"
                disabled={busy}
                onClick={() => onAck(item.read ? 'unread' : 'read')}
              >
                <Check className="w-3.5 h-3.5" />
                {item.read ? 'Не прочитано' : 'Прочитано'}
              </Button>
            )}
            <Button
              size="sm"
              variant="ghost"
              disabled={busy}
              onClick={() => onAck(item.dismissed ? 'restore' : 'dismiss')}
            >
              {item.dismissed ? 'Вернуть' : 'Скрыть'}
            </Button>
          </div>
        </div>

        <div className="space-y-1">
          <div className="text-sm font-semibold text-text-primary break-words">{item.title}</div>
          <p className="text-sm text-text-secondary break-words">{item.message}</p>
        </div>

        {item.link && (
          <div>
            <Link
              to={item.link}
              className="text-xs font-medium text-accent hover:underline inline-flex items-center gap-1"
            >
              Открыть раздел
              <ArrowRight className="w-3.5 h-3.5" />
            </Link>
          </div>
        )}
      </CardContent>
    </Card>
  );
}
