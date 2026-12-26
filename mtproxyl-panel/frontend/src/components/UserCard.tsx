import { Pencil, Trash2, RotateCcw, Power, PowerOff, CalendarClock, Globe, Activity } from 'lucide-react';
import { Link } from 'react-router-dom';
import { cn, formatBytes } from '@/lib/utils';
import { QuotaBar } from '@/components/QuotaBar';
import { ProxyLinkButtons, type ProxyLinkGroup } from '@/components/ProxyLinkButtons';

export interface UserCardProps {
  username: string;
  detailHref: string;
  /** Состояние навигации (откуда пришли), чтобы кнопка «Назад» возвращала на ту же страницу списка. */
  detailState?: { from?: string };
  onOpenDetail?: () => void;
  connections: number;
  activeUniqueIps: number;
  maxUniqueIps?: number;
  totalTraffic: number;
  /** Накопленное за всё время (переживает рестарт); undefined — MTProxyL об этом пользователе не знает. */
  accumulatedTraffic?: number;
  online: boolean;
  /** Выключен в MTProxyL: без ссылки на подробности, с кнопкой «Включить». */
  disabled?: boolean;
  notes?: string;
  expiration?: string;
  links?: ProxyLinkGroup[];
  linksPending?: boolean;
  quotaUsed?: number;
  quotaLimit?: number;
  onEdit?: () => void;
  onDelete: () => void;
  onToggle?: () => void;
  onResetQuota?: () => void;
  className?: string;
}

const palette = [
  'bg-accent/20 text-accent',
  'bg-status-ok/20 text-status-ok',
  'bg-status-warn/20 text-status-warn',
  'bg-error/20 text-error',
  'bg-accent-strong/20 text-accent',
  'bg-muted/20 text-text-muted',
];

function colorFromName(name: string): string {
  let hash = 0;
  for (let i = 0; i < name.length; i++) hash = name.charCodeAt(i) + ((hash << 5) - hash);
  return palette[Math.abs(hash) % palette.length];
}

function initials(name: string): string {
  return name.split(/[\s_-]+/).slice(0, 2).map((w) => w[0]?.toUpperCase() ?? '').join('');
}

export function UserCard({
  username,
  detailHref,
  detailState,
  onOpenDetail,
  connections,
  activeUniqueIps,
  maxUniqueIps,
  totalTraffic,
  accumulatedTraffic,
  online,
  disabled,
  notes,
  expiration,
  links,
  linksPending,
  quotaUsed,
  quotaLimit,
  onEdit,
  onDelete,
  onToggle,
  onResetQuota,
  className,
}: UserCardProps) {
  const expDate = expiration ? new Date(expiration) : null;
  const expValid = expDate && !Number.isNaN(expDate.getTime());
  const expSoon = expValid && expDate.getTime() - Date.now() < 3 * 86400 * 1000;

  return (
    <div
      className={cn(
        'bg-surface border border-border rounded-xl p-3.5 flex flex-col gap-2.5',
        'hover:border-border-hi transition-colors',
        online && !disabled && 'border-status-ok/35',
        disabled && 'opacity-65',
        className,
      )}
    >
      {/* Верхняя строка: аватар + имя/статус слева, компактные действия справа */}
      <div className="flex items-start justify-between gap-2">
        <div className="flex items-center gap-2.5 min-w-0 flex-1">
          <div className="relative shrink-0">
            <span
              className={cn(
                'inline-flex items-center justify-center rounded-full h-9 w-9 text-xs font-mono font-semibold',
                colorFromName(username),
              )}
            >
              {initials(username)}
            </span>
            <span
              className={cn(
                'absolute -bottom-0.5 -right-0.5 h-2.5 w-2.5 rounded-full border-2 border-surface',
                disabled ? 'bg-text-secondary/30' : online ? 'bg-status-ok' : 'bg-text-secondary/40',
              )}
            />
          </div>

          <div className="min-w-0 flex-1">
            <div className="flex items-center gap-1.5 min-w-0">
              {disabled ? (
                <span className="text-[14.5px] font-semibold text-text-primary truncate">{username}</span>
              ) : (
                <Link
                  to={detailHref}
                  state={detailState}
                  onClick={onOpenDetail}
                  className="text-[14.5px] font-semibold text-accent hover:underline truncate"
                >
                  {username}
                </Link>
              )}
              {disabled ? (
                <span className="rounded-full px-1.5 py-0.5 text-[10px] font-medium leading-none shrink-0 bg-surface-2 text-text-secondary">
                  выкл
                </span>
              ) : (
                <span
                  className={cn(
                    'inline-flex items-center gap-1 rounded-full px-1.5 py-0.5 text-[10.5px] font-mono leading-none shrink-0 tabular-nums',
                    online
                      ? 'bg-status-ok/15 text-status-ok'
                      : 'bg-surface-2 text-text-secondary',
                  )}
                  title="Активные соединения"
                >
                  <span className={cn('h-1.5 w-1.5 rounded-full', online ? 'bg-status-ok' : 'bg-text-secondary/40')} />
                  {connections}
                </span>
              )}
            </div>
            {notes && (
              <p className="text-xs text-text-secondary truncate mt-0.5" title={notes}>
                {notes}
              </p>
            )}
          </div>
        </div>

        {/* Компактные иконки действий в правом верхнем углу; удаление отделено от правки */}
        <div className="flex items-center gap-1 shrink-0 -mr-1 -mt-1">
          {onResetQuota && (
            <button
              type="button"
              onClick={onResetQuota}
              className="h-9 w-9 rounded-lg text-text-secondary hover:text-accent hover:bg-surface-hover transition-colors flex items-center justify-center"
              title="Сбросить квоту"
              aria-label="Сбросить квоту"
            >
              <RotateCcw size={15} aria-hidden="true" />
            </button>
          )}
          {onToggle && (
            <button
              type="button"
              onClick={onToggle}
              className="h-9 w-9 rounded-lg text-text-secondary hover:text-accent hover:bg-surface-hover transition-colors flex items-center justify-center"
              title={disabled ? 'Включить' : 'Выключить'}
              aria-label={disabled ? 'Включить' : 'Выключить'}
            >
              {disabled ? <Power size={15} aria-hidden="true" /> : <PowerOff size={15} aria-hidden="true" />}
            </button>
          )}
          {onEdit && (
            <button
              type="button"
              onClick={onEdit}
              className="h-9 w-9 rounded-lg text-text-secondary hover:text-text-primary hover:bg-surface-hover transition-colors flex items-center justify-center"
              title="Изменить"
              aria-label="Изменить"
            >
              <Pencil size={15} aria-hidden="true" />
            </button>
          )}
          <button
            type="button"
            onClick={onDelete}
            className="ml-1.5 h-9 w-9 rounded-lg text-text-secondary hover:text-danger hover:bg-danger/10 transition-colors flex items-center justify-center"
            title="Удалить"
            aria-label="Удалить"
          >
            <Trash2 size={15} aria-hidden="true" />
          </button>
        </div>
      </div>

      {/* Метрики на всю ширину карточки — без разрыва чисел и единиц */}
      <div className="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-lg bg-surface-2/60 px-2.5 py-1.5 text-xs text-text-secondary tabular-nums">
        <span className="inline-flex items-center gap-1 whitespace-nowrap" title="Трафик за текущую сессию">
          <Activity size={12} className="text-text-muted shrink-0" />
          <span className="text-text-primary font-medium">{formatBytes(totalTraffic)}</span>
        </span>
        {accumulatedTraffic !== undefined && (
          <span className="inline-flex items-center gap-1 whitespace-nowrap" title="Накоплено за всё время">
            <span className="text-text-muted">Σ</span>
            <span>{formatBytes(accumulatedTraffic)}</span>
          </span>
        )}
        <span className="inline-flex items-center gap-1 whitespace-nowrap" title="Активные уникальные IP">
          <Globe size={12} className="text-text-muted shrink-0" />
          <span>
            {activeUniqueIps}
            {maxUniqueIps != null && maxUniqueIps > 0 ? ` / ${maxUniqueIps}` : ''} IP
          </span>
        </span>
        {expValid && (
          <span
            className={cn(
              'inline-flex items-center gap-1 whitespace-nowrap',
              expSoon && 'text-status-warn font-medium',
            )}
            title="Срок действия"
          >
            <CalendarClock size={12} className="shrink-0" />
            <span>до {expDate.toLocaleDateString('ru-RU')}</span>
          </span>
        )}
      </div>

      {/* Квота */}
      {quotaLimit !== undefined && quotaLimit > 0 && quotaUsed !== undefined && (
        <QuotaBar used={quotaUsed} limit={quotaLimit} />
      )}

      {/* Ссылки на всю ширину карточки */}
      {!disabled && (
        linksPending ? (
          <div className="text-xs text-text-secondary">Загрузка ссылок…</div>
        ) : links && links.length > 0 ? (
          <div className="pt-1 border-t border-border/60">
            <ProxyLinkButtons links={links} />
          </div>
        ) : null
      )}
    </div>
  );
}
