import { useCallback, useEffect, useState } from 'react';
import { CheckCircle2, Download, RefreshCw, Undo2 } from 'lucide-react';
import { MetricCard } from '@/components/MetricCard';
import { ErrorAlert } from '@/components/ErrorAlert';
import { OperationProgress } from '@/components/OperationProgress';
import { mtproxylApi, type MtproxylEngineVersions, type MtproxylEngineCleanup } from '@/lib/api';
import { useMtproxyl, useMtproxylOperation } from '@/hooks/useMtproxyl';
import { useConfirm } from '@/hooks/useConfirm';
import { cn } from '@/lib/utils';

/** Версии движка (telemt или mtdd): что стоит, что лежит на диске, что опубликовано. */
export function MtproxylEngineCard() {
  const { enabled, mode, engineKind, refresh } = useMtproxyl();
  const [info, setInfo] = useState<MtproxylEngineVersions | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const confirm = useConfirm();
  const [loading, setLoading] = useState(false);
  const [tag, setTag] = useState('');
  const [cleanup, setCleanup] = useState<MtproxylEngineCleanup | null>(null);
  const [cleanupLoading, setCleanupLoading] = useState(false);

  const load = useCallback(async () => {
    if (!enabled) return;
    setLoading(true);
    try {
      setInfo(await mtproxylApi.engineVersions());
      setCleanup(null);
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось получить версии движка');
    } finally {
      setLoading(false);
    }
  }, [enabled, engineKind]);

  const { operation, start, dismiss, running } = useMtproxylOperation(() => { void refresh?.(); void load(); }, ['engine:']);

  useEffect(() => {
    void load();
  }, [load]);

  if (!enabled) return null;
  // В реаниматоре меняется только бинарник цели под telemt.service; цель в
  // Docker обновляет её образ, и здесь ей предложить нечего.
  const isTarget = mode === 'reanimator';
  // mtdd поддерживает стабильный канал, dev и номерные релизы.
  const isMtdd = engineKind === 'mtdd';
  if ((isTarget || isMtdd) && info && info.supported === false) {
    return (
      <div className="bg-surface rounded-lg p-4 lg:p-5 border border-border">
        <h2 className="text-xs lg:text-sm font-semibold text-text-primary mb-2">Версия движка</h2>
        <p className="text-sm text-text-secondary">
          {info.reason || 'Версию этой цели из панели не сменить.'}
        </p>
      </div>
    );
  }

  const update = async (t: string) => {
    if (isMtdd && !await confirm({
      title: 'Установить сборку mtdd',
      message: `Поставить сборку mtdd ${t}? Движок перезапустится, конфиг и пользователи не изменятся.`,
      confirmLabel: 'Установить',
      variant: 'default',
    })) return;
    if (!isMtdd && isTarget && !await confirm({
      title: 'Установить telemt на цель',
      message: `Поставить telemt ${t} на цель? Движок перезапустится, конфиг цели не изменится.`,
      confirmLabel: 'Установить',
      variant: 'default',
    })) return;
    try {
      setActionError(null);
      start(await mtproxylApi.engineUpdate(t));
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'Не удалось запустить установку');
    }
  };

  const rollback = async (t = '') => {
    if ((isTarget || isMtdd) && !await confirm({
      title: 'Откатить движок',
      message: 'Вернуть предыдущую версию движка? Он перезапустится.',
      confirmLabel: 'Откатить',
      variant: 'default',
    })) return;
    try {
      setActionError(null);
      start(await mtproxylApi.engineRollback(t));
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'Не удалось запустить откат');
    }
  };

  const rename = async (naming: 'random' | 'standard') => {
    const msg = naming === 'random'
      ? 'Выдать службе движка новое случайное имя? Движок перезапустится.'
      : 'Вернуть службе движка стандартное имя mtproxyl-telemt? Движок перезапустится.';
    if (!await confirm({
      title: 'Переименовать службу движка',
      message: msg,
      confirmLabel: 'Переименовать',
      variant: 'default',
    })) return;
    try {
      setActionError(null);
      start(await mtproxylApi.engineServiceName(naming));
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'Не удалось переименовать службу');
    }
  };

  const current = info?.current ?? '';
  const currentVersion = isMtdd ? info?.current_version || current : current;
  const previewCleanup = async () => {
    setCleanupLoading(true);
    setActionError(null);
    try { setCleanup(await mtproxylApi.engineCleanupPreview()); }
    catch (e) { setActionError(e instanceof Error ? e.message : 'Не удалось получить список очистки'); }
    finally { setCleanupLoading(false); }
  };
  const applyCleanup = async () => {
    if (!cleanup?.candidates.length || !await confirm({
      title: 'Удалить неиспользуемые образы',
      message: 'Удалить показанные неиспользуемые теги образов? Для этих версий потребуется повторное скачивание.',
      confirmLabel: 'Удалить образы',
      variant: 'danger',
    })) return;
    try { start(await mtproxylApi.engineCleanup()); }
    catch (e) { setActionError(e instanceof Error ? e.message : 'Не удалось запустить очистку'); }
  };
  const latest = (isMtdd ? info?.releases?.[0]?.version : '') || info?.releases?.[0]?.tag || '';
  const isLatest = Boolean(latest) && latest.replace(/^v/, '') === currentVersion.replace(/^v/, '');
  // Откатываться есть куда, только если на диске лежит не только текущая.
  const rollbackTargets = (info?.local ?? []).filter(
    (v) => v.replace(/^v/, '') !== current.replace(/^v/, ''),
  );

  return (
    <div className="bg-surface rounded-lg p-4 lg:p-5 border border-border">
      <div className="flex items-center justify-between mb-3 lg:mb-4">
        <h2 className="text-xs lg:text-sm font-semibold text-text-primary">Версия движка</h2>
        <button
          onClick={() => void load()}
          disabled={loading || running}
          className={cn(
            'flex items-center gap-1.5 lg:gap-2 px-2.5 lg:px-3 py-1.5 rounded-md text-xs font-medium transition-colors',
            'bg-accent/15 text-accent hover:bg-accent/25',
            'disabled:opacity-50 disabled:cursor-not-allowed',
          )}
        >
          <RefreshCw size={12} className={cn('lg:w-3.5 lg:h-3.5', loading && 'animate-spin')} />
          Обновить список
        </button>
      </div>

      {error && (
        <ErrorAlert
          message={isTarget && !info
            ? `${error}. Смена версии цели из панели появилась в MTProxyL 1.6.29 — обновите скрипт.`
            : error}
        />
      )}
      {actionError && <ErrorAlert message={actionError} />}

      <div className="space-y-3 lg:space-y-4">
        <div className={cn("grid gap-2 lg:gap-3", isMtdd ? "grid-cols-1 sm:grid-cols-2" : "grid-cols-2")}>
          <MetricCard label="Установлена" value={(isMtdd ? currentVersion : current) || '—'} />
          {isTarget ? (
            <MetricCard label="Бинарник цели" value={info?.bin_path || '—'} />
          ) : isMtdd ? (
            <MetricCard label="Служба mtdd" value={info?.service || '—'} />
          ) : (
            <MetricCard
              label="Носитель"
              value={info?.binary ? 'бинарник' : info ? 'docker' : '—'}
            />
          )}
        </div>

        {isTarget && info && (
          <p className="text-xs text-text-secondary">
            Меняется только бинарник цели, конфиг{' '}
            {info.config_path && <code className="font-mono text-text-primary">{info.config_path}</code>}{' '}
            не трогается. Если новая версия не поднимется с этим конфигом, прежняя вернётся сама.
          </p>
        )}

        {info && isLatest && (
          <div className="flex items-center gap-2 text-xs lg:text-sm text-success">
            <CheckCircle2 size={14} className="lg:w-4 lg:h-4" />
            Установлена последняя опубликованная версия
          </div>
        )}

        {info && info.releases.length > 0 && (
          <div>
            <p className="text-xs text-text-secondary mb-2">Опубликованные версии</p>
            <div className="space-y-1.5 max-h-64 overflow-y-auto">
              {info.releases.map((r) => {
                const isCurrent = (isMtdd ? r.version || r.tag : r.tag).replace(/^v/, '') === currentVersion.replace(/^v/, '');
                return (
                  <div
                    key={r.tag}
                    className="flex items-center justify-between gap-3 rounded-md border border-border px-3 py-2"
                  >
                    <div className="min-w-0">
                      <p className="text-xs lg:text-sm font-mono text-text-primary break-words">
                        {r.tag}
                        {isCurrent && <span className="ml-2 text-success">— текущая</span>}
                      </p>
                      <p className="text-xs text-text-secondary truncate">
                        {r.name}
                        {r.date && ` · ${r.date}`}
                      </p>
                    </div>
                    <button
                      onClick={() => void update(r.tag)}
                      disabled={running || isCurrent}
                      className={cn(
                        'flex items-center gap-1.5 px-2.5 py-1.5 rounded-md text-xs font-medium transition-colors shrink-0',
                        'bg-accent/15 text-accent hover:bg-accent/25',
                        'disabled:opacity-40 disabled:cursor-not-allowed',
                      )}
                    >
                      <Download size={12} />
                      Поставить
                    </button>
                  </div>
                );
              })}
            </div>
          </div>
        )}

        <div className="flex flex-col sm:flex-row gap-2">
          <input
            value={tag}
            onChange={(e) => setTag(e.target.value)}
            placeholder={isMtdd ? "Версия mtdd, например 1.0.1; пусто — последняя" : "Версия вручную, например v3.4.25"}
            className="flex-1 px-3 py-2 rounded-md bg-background border border-border text-xs lg:text-sm text-text-primary font-mono"
          />
          <button
            onClick={() => void update(tag.trim() || 'latest')}
            disabled={running || (!isMtdd && tag.trim() === '')}
            className={cn(
              'flex items-center justify-center gap-2 px-3 py-2 rounded-md text-xs lg:text-sm font-medium transition-colors',
              'bg-accent-strong text-accent-text hover:bg-accent-hover',
              'disabled:opacity-50 disabled:cursor-not-allowed',
            )}
          >
            <Download size={14} />
            Поставить
          </button>
        </div>

        <div className="rounded-md border border-border p-3">
          <p className="text-xs lg:text-sm font-medium text-text-primary mb-1">Откат</p>
          <p className="text-xs text-text-secondary mb-2">
            {isMtdd && !isTarget
              ? 'Предыдущая сборка mtdd лежит рядом с текущей — откат идёт без сети. На другую версию — кнопкой «Поставить» в списке.'
              : isTarget
              ? 'Предыдущий бинарник цели MTProxyL хранит у себя — откат идёт без сети. На любую другую версию — кнопкой «Поставить» в списке.'
              : info?.binary
                ? 'Предыдущий бинарник лежит рядом с текущим — откат идёт без сети.'
                : 'Откат переключает на образ, который уже лежит на диске.'}
          </p>
          {rollbackTargets.length === 0 ? (
            <p className="text-xs text-text-secondary">Откатываться не к чему: на диске только текущая версия.</p>
          ) : info?.binary ? (
            <button
              onClick={() => void rollback()}
              disabled={running}
              className={cn(
                'flex items-center gap-1.5 px-3 py-2 rounded-md text-xs font-medium transition-colors',
                'bg-warning/15 text-warning hover:bg-warning/25',
                'disabled:opacity-50 disabled:cursor-not-allowed',
              )}
            >
              <Undo2 size={12} />
              Откатить на {rollbackTargets[0]}
            </button>
          ) : (
            <div className="flex flex-wrap gap-2">
              {rollbackTargets.map((v) => (
                <button
                  key={v}
                  onClick={() => void rollback(v)}
                  disabled={running}
                  className={cn(
                    'flex items-center gap-1.5 px-3 py-2 rounded-md text-xs font-mono transition-colors',
                    'bg-warning/15 text-warning hover:bg-warning/25',
                    'disabled:opacity-50 disabled:cursor-not-allowed',
                  )}
                >
                  <Undo2 size={12} />
                  {v}
                </button>
              ))}
            </div>
          )}
        </div>

        {!isTarget && !isMtdd && info?.binary && info.service && (
          <div className="rounded-md border border-border p-3 space-y-2">
            <p className="text-xs lg:text-sm font-medium text-text-primary">Имя службы</p>
            <p className="text-xs text-text-secondary">
              Сейчас <code className="font-mono text-text-primary">{info.service}.service</code>
              {info.service_naming === 'random' ? ' — случайное имя' : ' — стандартное имя'}.
              Случайное имя прячет прокси в списке служб и процессов; служба и бинарник называются одинаково.
            </p>
            <div className="flex flex-wrap gap-2">
              <button
                onClick={() => void rename('random')}
                disabled={running}
                className="rounded-md bg-accent/15 text-accent hover:bg-accent/25 px-3 py-2 text-xs font-medium disabled:opacity-50"
              >
                {info.service_naming === 'random' ? 'Новое случайное имя' : 'Случайное имя'}
              </button>
              <button
                onClick={() => void rename('standard')}
                disabled={running || info.service_naming !== 'random'}
                className="rounded-md bg-accent/15 text-accent hover:bg-accent/25 px-3 py-2 text-xs font-medium disabled:opacity-50"
              >
                Стандартное mtproxyl-telemt
              </button>
            </div>
          </div>
        )}

        <p className="text-xs text-text-secondary">
          Смена версии перезапускает движок: активные соединения оборвутся, клиенты
          переподключатся сами.
        </p>

        <OperationProgress operation={operation?.name === 'engine:kind' ? null : operation} onDismiss={dismiss} />
        {info && (info.docker_available ?? !info.binary) && (
          <div className="rounded-md border border-border p-3 space-y-2 text-xs">
            <p className="font-medium">Очистка Docker-образов</p>
            <p className="text-text-secondary">Освобождает место на диске. Сохраняются используемые контейнерами образы, latest, текущая и одна версия для отката. Чужие образы и кэш сборки не удаляются.</p>
            <button onClick={() => void previewCleanup()} disabled={running || cleanupLoading}
              className="rounded bg-accent/15 text-accent px-3 py-2 disabled:opacity-50">Показать список очистки</button>
            {cleanup && (
              <>
                <div className="max-h-48 overflow-auto space-y-1">
                  {cleanup.candidates.map(c => <p key={c.reference} className="break-all font-mono">{c.reference} — {c.size}</p>)}
                </div>
                <p className="text-text-secondary">{cleanup.candidates.length ? 'Размеры включают общие слои; фактически освобождённое место может быть меньше.' : 'Нет образов для очистки.'}</p>
                <button onClick={() => void applyCleanup()} disabled={running || !cleanup.candidates.length}
                  className="rounded bg-warning/15 text-warning px-3 py-2 disabled:opacity-50">Очистить неиспользуемые</button>
              </>
            )}
          </div>
        )}
      </div>
    </div>
  );
}
