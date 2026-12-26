import { useParameterTarget } from '@/hooks/useParameterTarget';
import { EmptyState } from '@/components/ui/empty-state';
import { useActionLock, usePageRead, remainingEdits } from '@/hooks/usePageRequests';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { ErrorAlert } from '@/components/ErrorAlert';
import { MtddAdTagCard } from '@/components/MtddAdTagCard';
import { ParamField } from '@/components/ParamField';
import { ManagerOnlyNotice } from '@/components/ManagerOnlyNotice';
import { useManagerOnly, useMtproxyl } from '@/hooks/useMtproxyl';
import { useNavLayout } from '@/hooks/useNavLayout';
import { useConfirm } from '@/hooks/useConfirm';
import { useUnsavedChanges } from '@/hooks/useUnsavedChanges';
import { mtproxylSettingsApi, type MtproxylSetting } from '@/lib/api';
import { MAINTENANCE_KEYS, AVAILABILITY_KEYS } from './settingsKeys';

/**
 * Настройки сгруппированы по смыслу, а не свалены одним списком из 16 полей.
 */
const GROUPS: { title: string; description: string; keys: string[] }[] = [
  {
    title: 'Подключение',
    description: 'Куда подключаются клиенты и какой адрес попадает в ссылки.',
    keys: ['PROXY_PORT', 'PROXY_BIND_IP', 'PROXY_IPV6', 'CUSTOM_IP', 'PROXY_DOMAIN', 'AD_TAG'],
  },
  {
    title: 'Маскировка',
    description:
      'Что прокси отдаёт тому, кто пришёл не по протоколу MTProto: настоящий сайт вместо ' +
      'разрыва соединения делает сервер похожим на обычный веб-сервер.',
    keys: ['MASKING_ENABLED', 'MASKING_HOST', 'MASKING_PORT', 'UNKNOWN_SNI_ACTION', 'FAKE_CERT_LEN'],
  },
  {
    title: 'Нагрузка и протокол',
    description: 'Ограничения движка и приём заголовка от вышестоящего балансировщика.',
    keys: ['PROXY_CONCURRENCY', 'PROXY_PROTOCOL', 'PROXY_PROTOCOL_TRUSTED_CIDRS', 'PROXY_LOG_LEVEL'],
  },
  {
    title: 'Метрики и API',
    description:
      'Слушаются только на localhost. Меняются не на лету — движок открывает сокеты ' +
      'при старте, так что нужен перезапуск. Через порт API с движком работает панель: ' +
      'после его смены она переключится на новый порт сама.',
    keys: ['PROXY_METRICS_PORT', 'PROXY_API_PORT'],
  },
];

/**
 * Ключи, разложенные по группам выше, плюс те, что живут в «Обслуживании»
 * и «Доступности»: они доступны в обоих режимах, дублировать их незачем. Всё остальное
 * показываем блоком «Прочее», чтобы новая настройка не пропала молча.
 */
const GROUPED_KEYS = new Set([...GROUPS.flatMap((g) => g.keys), ...MAINTENANCE_KEYS, ...AVAILABILITY_KEYS]);

/** Ключи, смена которых рвёт активные соединения или требует действий от вас. */
const WARNINGS: Record<string, string> = {
  PROXY_BIND_IP: 'Прокси и WEB перезапустятся. DNS доменов должен вести на выбранный IPv4; порты 80/443 должны быть свободны на нём. При ошибке вернётся прежний адрес.',
  PROXY_IPV6: 'Прокси, фронтенд, Zapret2 и SYN-лимитер перезапустятся с обновлёнными правилами. Для mtdd без общего фронтенда нужны все IPv4 и net.ipv6.bindv6only=0.',
  PROXY_PORT: 'Прокси перезапустится, ссылки изменятся, правила гео-блокировки переедут на новый порт.',
  PROXY_DOMAIN: 'Ссылки изменятся — старые перестанут работать.',
  PROXY_METRICS_PORT: 'Применится только после перезапуска прокси.',
  PROXY_API_PORT: 'Прокси перезапустится, панель переподключится к движку — страница обновится сама.',
};

/** После смены порта API панель перезапускается — страницу перечитываем. */
const API_PORT_RELOAD_MS = 8000;

export function SettingsPage() {
  const [params, setParams] = useState<MtproxylSetting[]>([]);
  const [edits, setEdits] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const { target, mark } = useParameterTarget();
  const [loading, setLoading] = useState(true);
  const [reloading, setReloading] = useState(false);
  useEffect(() => {
    if (!reloading) return;
    const timer = window.setTimeout(() => window.location.reload(), API_PORT_RELOAD_MS);
    return () => window.clearTimeout(timer);
  }, [reloading]);

  const { allowed, loading: modeLoading } = useManagerOnly();
  const { engineKind } = useMtproxyl();
  const { layout } = useNavLayout();
  const confirm = useConfirm();
  const isMtdd = engineKind === 'mtdd';

  const beginRead = usePageRead();
  const { pending, exclusive } = useActionLock();
  const load = useCallback(async () => {
    // Настройки принадлежат собственному прокси MTProxyL. В реаниматоре его
    // нет — там конфигом владеет чужая цель, и править её надо в её же файле.
    if (!allowed) {
      setLoading(false);
      return;
    }
    const signal = beginRead();
    if (signal.aborted) return;
    setLoading(true);
    try {
      // Ключи telemt, которых у движка нет (mtdd: SNI-политика, длина
      // сертификата, уровень логов…), MTProxyL помечает supported:false.
      const next = (await mtproxylSettingsApi.list(signal)).filter((p) => p.supported !== false);
      if (signal.aborted) return;
      setParams(next);
      setEdits(remainingEdits(next));
      setError(null);
    } catch (e) {
      if (!signal.aborted) setError(e instanceof Error ? e.message : 'Не удалось загрузить настройки');
    } finally {
      if (!signal.aborted) setLoading(false);
    }
  }, [beginRead, allowed]);

  useEffect(() => {
    void load();
  }, [load]);

  const byKey = useMemo(() => new Map(params.map((p) => [p.key, p])), [params]);
  const valueOf = (key: string) => edits[key] ?? byKey.get(key)?.value ?? '';

  const dirty = useMemo(
    () => Object.keys(edits).filter((k) => edits[k] !== byKey.get(k)?.value),
    [edits, byKey],
  );
  useUnsavedChanges(dirty.length > 0);

  const save = exclusive(async () => {
    if (!dirty.length || loading || reloading) return;
    const risky = dirty.filter(k => ['PROXY_PORT', 'PROXY_API_PORT', 'PROXY_DOMAIN', 'PROXY_BIND_IP', 'PROXY_IPV6', 'PROXY_PROTOCOL'].includes(k));
    if (risky.length && !await confirm({
      title: 'Применить изменения прокси',
      message: [
        'Изменения могут прервать активные соединения. Проверьте параметры перед применением:',
        ...risky.map(k => `• ${byKey.get(k)?.description || k}: ${byKey.get(k)?.value || 'авто'} → ${edits[k] || 'авто'}`),
        'Настройки применяются по очереди. При ошибке предыдущие успешные изменения сохранятся.',
      ].join('\n'),
      confirmLabel: 'Применить',
      variant: 'default',
    })) return;
    setNotice(null);
    try {
      // Последовательно: смена порта перезапускает контейнер, и параллельные
      // записи в settings.conf затёрли бы друг друга.
      const ordered = [...dirty].sort((a, b) => Number(a === 'PROXY_API_PORT') - Number(b === 'PROXY_API_PORT'));
      for (const key of ordered) {
        await mtproxylSettingsApi.set(key, edits[key]);
      }
      setNotice(`Сохранено настроек: ${dirty.length}`);
      setError(null);
      if (dirty.includes('PROXY_API_PORT')) {
        setNotice(`Сохранено настроек: ${dirty.length}. Панель переключается на новый порт API — страница обновится сама.`);
        setEdits({});
        setReloading(true);
        return;
      }
      await load();
    } catch (e) {
      // Часть могла примениться — перечитываем, чтобы форма не врала.
      await load();
      setError(e instanceof Error ? e.message : 'Не удалось сохранить настройки');
    }
  });

  const dirtyWarnings = dirty.map((k) => WARNINGS[k]).filter(Boolean);

  return (
    <div className="p-4 lg:p-6 space-y-4">
      <div>
        <h1 className="text-xl font-semibold text-text-primary">Настройки прокси</h1>
        {target && !loading && !(byKey.has(target)) && <p role="status" className="text-sm text-text-secondary wrap-anywhere">Параметр {target} недоступен при текущих настройках.</p>}
        <p className="text-sm text-text-secondary mt-1">
          {isMtdd
            ? 'MTProxyL сохранит изменения в конфигурации mtdd. Таймауты, буферы и middle proxy доступны в разделе «Экспертные параметры».'
            : 'MTProxyL применит изменения к выбранному движку. Уровень логирования меняется сразу, если его не задаёт переменная RUST_LOG.'}
        </p>
      </div>

      {!modeLoading && !allowed && <ManagerOnlyNotice feature="Настройки прокси" />}

      {allowed && (
        <>
          {error && <ErrorAlert message={error} onRetry={load} />}
          {notice && (
            <div role="status" className="bg-accent/10 border border-accent/30 rounded-lg p-3 text-sm text-text-primary">
              {notice}
            </div>
          )}

          {isMtdd && <MtddAdTagCard />}

          {loading && params.length === 0 ? (
            <div role="status" className="text-sm text-text-secondary">Загрузка настроек…</div>
          ) : !params.length ? (
            !error && <EmptyState title="Нет доступных настроек для этого движка" />
          ) : (
            <div className="space-y-4">
              {GROUPS.map((group) => {
                const present = group.keys.filter((k) => byKey.has(k));
                if (present.length === 0) return null;
                return (
                  <Card key={group.title}>
                    <CardHeader>
                      <CardTitle>{group.title}</CardTitle>
                    </CardHeader>
                    <CardContent className="space-y-4">
                      <p className="text-sm text-text-secondary">{group.description}</p>
                      <div className="space-y-3">
                        {present.map((key) => {
                          const p = byKey.get(key)!;
                          return (
                            <div
                              key={key} {...mark(key)}
                              className="flex flex-col sm:flex-row sm:items-start gap-2 sm:gap-4"
                            >
                              <div className="sm:w-1/2 min-w-0">
                                <div className="text-sm text-text-primary">{p.description}</div>
                                <div className="text-xs text-text-secondary font-mono truncate">
                                  {p.key}
                                </div>
                              </div>
                              <ParamField
                                disabled={pending}
                                param={p}
                                value={valueOf(key)}
                                onChange={(v) => setEdits((prev) => ({ ...prev, [key]: v }))}
                              />
                            </div>
                          );
                        })}
                      </div>
                    </CardContent>
                  </Card>
                );
              })}

              {/* Ключи, которых нет ни в одной группе. Без этого настройка,
                  добавленная в CLI, молча не появлялась бы в панели. */}
              {(() => {
                const rest = params.filter((p) => !GROUPED_KEYS.has(p.key));
                if (rest.length === 0) return null;
                return (
                  <Card>
                    <CardHeader>
                      <CardTitle>Прочее</CardTitle>
                    </CardHeader>
                    <CardContent className="space-y-4">
                      <p className="text-sm text-text-secondary">
                        Настройки, появившиеся в MTProxyL позже этой версии панели.
                      </p>
                      <div className="space-y-3">
                        {rest.map((p) => (
                          <div
                            key={p.key} {...mark(p.key)}
                            className="flex flex-col sm:flex-row sm:items-start gap-2 sm:gap-4"
                          >
                            <div className="sm:w-1/2 min-w-0">
                              <div className="text-sm text-text-primary">{p.description}</div>
                              <div className="text-xs text-text-secondary font-mono truncate">
                                {p.key}
                              </div>
                            </div>
                            <ParamField
                              disabled={pending}
                              param={p}
                              value={valueOf(p.key)}
                              onChange={(v) => setEdits((prev) => ({ ...prev, [p.key]: v }))}
                            />
                          </div>
                        ))}
                      </div>
                    </CardContent>
                  </Card>
                );
              })()}
            </div>
          )}

          {dirty.length > 0 && (
            <div className={`sticky bottom-[calc(4.5rem+env(safe-area-inset-bottom))] ${layout === 'modern' ? 'min-[600px]:bottom-4' : 'lg:bottom-4'} z-10 max-h-[45dvh] overflow-y-auto bg-surface border border-accent/40 rounded-lg p-3 space-y-2 shadow-lg`}>
              {dirtyWarnings.length > 0 && (
                <ul className="text-xs text-warning space-y-0.5">
                  {dirtyWarnings.map((wtext) => (
                    <li key={wtext}>• {wtext}</li>
                  ))}
                </ul>
              )}
              <div className="flex items-center gap-3 flex-wrap">
                <span role="status" className="text-sm text-text-primary basis-full sm:flex-1">
                  Изменено настроек: {dirty.length}
                </span>
                <Button variant="outline" onClick={() => setEdits({})} disabled={pending || loading || reloading}>
                  Отменить
                </Button>
                <Button onClick={save} disabled={pending || loading || reloading}>
                  {pending ? 'Сохранение…' : 'Сохранить'}
                </Button>
              </div>
            </div>
          )}
        </>
      )}
    </div>
  );
}
