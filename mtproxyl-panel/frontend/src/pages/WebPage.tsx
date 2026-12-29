import { useUnsavedChanges } from '@/hooks/useUnsavedChanges';
import { useParameterTarget } from '@/hooks/useParameterTarget';
import { useActionLock, usePageRead, remainingEdits } from '@/hooks/usePageRequests';
import { MtddWebTLSCard } from '@/components/MtddWebTLSCard';
import { lazy, useCallback, useEffect, useState } from 'react';
import { StatusRow } from '@/components/ui/status-row';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { StatusBadge } from '@/components/StatusBadge';
import { ErrorAlert } from '@/components/ErrorAlert';
import { ConfirmDialog } from '@/components/ConfirmDialog';
import { OperationProgress } from '@/components/OperationProgress';
import { ParamField } from '@/components/ParamField';
import { NginxCustomConfigCard } from '@/components/NginxCustomConfigCard';
import { HttpsHeadersCard } from '@/components/HttpsHeadersCard';
import { SiteSourcePicker, siteSourceLabel } from '@/components/SiteSourcePicker';
import { CopyButton } from '@/components/CopyButton';
import { CarrierOrderPicker, MtddCarrierOrderPicker } from '@/components/CarrierOrderPicker';
import { mtproxylApi, mtproxylFrontApi, type SelfmaskStatus, type WebFrontendChoice, type WebParam, type WebStatus } from '@/lib/api';
import { useManagerOnly, useMtproxyl, useMtproxylOperation } from '@/hooks/useMtproxyl';

const ExpertPage = lazy(() => import('./ExpertPage').then(m => ({ default: m.ExpertPage })));

const DECOY_LABELS: Record<string, string> = {
  empty: 'Пустой ответ',
  static_directory: 'Сайт или шаблон',
  mekodoom: 'MEKODOOM для WEB',
  http_upstream: 'HTTP-origin',
};

const LAYOUT_LABELS: Record<string, string> = {
  web: 'WEB-only — без обычного MTProto',
  shared: 'shared — один порт с обычным прокси, разбор по SNI',
  split: 'split — у WEB свой порт',
};

// Frontend и держатель заглушки — один выбор, как в меню терминала.
const FRONTEND_CHOICES: { id: WebFrontendChoice; title: string }[] = [
  { id: 'nginx', title: 'nginx MTProxyL' },
  { id: 'caddy', title: 'Caddy MTProxyL' },
  { id: 'haproxy', title: 'HAProxy MTProxyL' },
  { id: 'external', title: 'Внешний HAProxy' },
  { id: 'external-nginx', title: 'Внешний HAProxy → nginx MTProxyL' },
];

const CARRIER_LABELS: Record<string, string> = {
  websocket: 'websocket — по умолчанию, стабильный один сокет',
  'websocket-lanes': 'websocket-lanes — сокет на каждый поток',
  'https-lanes': 'https-lanes — потоки не блокируют друг друга, нужен HTTP/2',
  https: 'https — максимальная совместимость',
};

export function WebPage() {
  const { engineKind } = useMtproxyl();
  const [status, setStatus] = useState<WebStatus | null>(null);
  const [showConfig, setShowConfig] = useState(false);
  const [nginxStatus, setNginxStatus] = useState<SelfmaskStatus | null>(null);
  const [params, setParams] = useState<WebParam[]>([]);
  const [edits, setEdits] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const { target, mark } = useParameterTarget();
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [links, setLinks] = useState<string | null>(null);
  const [haproxyConfig, setHAProxyConfig] = useState<string | null>(null);
  const [confirmDisable, setConfirmDisable] = useState(false);
  const [pendingDirect, setPendingDirect] = useState<'on' | 'off' | null>(null);
  const [pendingFrontend, setPendingFrontend] = useState<WebFrontendChoice | null>(null);

  const beginRead = usePageRead();
  const { pending, exclusive } = useActionLock();
  const load = useCallback(async () => {
    const signal = beginRead();
    if (signal.aborted) return;
    setLoading(true);
    try {
      const [st, ps] = await Promise.all([
        mtproxylApi.web(signal),
        mtproxylApi.webParams(signal),
      ]);
      if (signal.aborted) return;
      setStatus(st);
      setParams(ps);
      setEdits(remainingEdits(ps));
      setHAProxyConfig(null);
      setError(null);
    } catch (e) {
      if (!signal.aborted) setError(e instanceof Error ? e.message : 'Не удалось получить статус WEB Proxy');
    } finally {
      if (!signal.aborted) setLoading(false);
    }
  }, [beginRead]);

  const { operation, start, dismiss, running: inProgress } = useMtproxylOperation(load, [
    'web:',
    'selfmask:nginx-custom-',
    'front:',
  ]);
  const running = inProgress || pending;
  // В реаниматоре WEB цели поднимает MTProxyL, если его не настроил её хозяин:
  // тогда owner = target, и мы только читаем конфиг и собираем ссылки.
  const { allowed: isManagerMode, loading: modeLoading } = useManagerOnly();
  const isManager = isManagerMode || status?.owner === 'mtproxyl';
  const reanimator = !!status?.reanimator;
  // Основной carrier идёт первым, выбранные в WEB_CARRIERS — запасными после него.
  const carrierChain = status?.carriers_supported === false ? [] : (status?.carriers ?? '')
    .split(',').filter((c) => c && c !== status?.carrier);

  useEffect(() => {
    void load();
  }, [load]);

  const valueOf = (key: string) => edits[key] ?? params.find((p) => p.key === key)?.value ?? '';
  const decoyMode = valueOf('WEB_DECOY_MODE') || 'static_directory';
  const dirty = Object.keys(edits).filter((k) => {
    if (decoyMode !== 'static_directory' && ['WEB_DECOY_SOURCE', 'WEB_DECOY_DIR'].includes(k)) return false;
    if (decoyMode !== 'http_upstream' && k === 'WEB_DECOY_UPSTREAM') return false;
    return edits[k] !== params.find((p) => p.key === k)?.value;
  });
  useUnsavedChanges(dirty.length > 0);

  // В shared публичный порт задаёт сам прокси, поэтому поле не показываем.
  const layout = status?.reanimator ? status.layout : valueOf('WEB_LAYOUT') || 'shared';
  // Держатель заглушки: nginx, Caddy или HAProxy (MTProxyL 1.7.0+).
  const fr = status?.front_title || 'nginx';
  const frontend = valueOf('WEB_FRONTEND') || 'nginx';
  const frontendChoice: WebFrontendChoice = frontend === 'haproxy'
    ? 'external'
    : frontend === 'haproxy-nginx'
      ? 'external-nginx'
      : status?.front ?? 'nginx';
  const frontendTitle = (c: WebFrontendChoice) => FRONTEND_CHOICES.find((x) => x.id === c)?.title ?? c;

  const [configError, setConfigError] = useState('');
  useEffect(() => {
    if (!showConfig || !isManager || frontend !== 'nginx' || !status) return;
    const controller = new AbortController();
    const {signal} = controller;
    setConfigError('');
    mtproxylApi.selfmask(signal).then(next => {
      if (!signal.aborted) setNginxStatus(next);
    }).catch(e => {
      if (!signal.aborted) setConfigError(e instanceof Error ? e.message : 'Не удалось прочитать состояние сайта');
    });
    return () => controller.abort();
  }, [showConfig, status, isManager, frontend]);

  const changeFrontend = exclusive(async () => {
    const target = pendingFrontend;
    setPendingFrontend(null);
    if (!target) return;
    try {
      start(await mtproxylFrontApi.setWebFrontend(target));
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  });
  const changeDirect = exclusive(async () => {
    const action = pendingDirect;
    setPendingDirect(null);
    if (!action) return;
    try {
      start(await mtproxylApi.webDirect(action));
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  });
  const visibleParams = params.filter((p) => {
    if (status?.proxy_mode === 'web' && ['WEB_LAYOUT', 'WEB_TLS_PORT', 'WEB_MTPROXY_PORT'].includes(p.key)) return false;
    if (layout === 'split' && ['WEB_TLS_PORT', 'WEB_MTPROXY_PORT'].includes(p.key)) return false;
    if (frontend.startsWith('haproxy') && p.key === 'WEB_PUBLIC_PORT') return false;
    if (frontend !== 'haproxy' && p.key === 'WEB_HAPROXY_CERT') return false;
    if (p.key === 'WEB_DEBUG_SIDEBAND' && status?.path_supported === false) return false;
    if (decoyMode === 'empty' || decoyMode === 'mekodoom') {
      if (['WEB_DECOY_SOURCE', 'WEB_DECOY_DIR', 'WEB_DECOY_UPSTREAM'].includes(p.key)) return false;
    } else if (decoyMode === 'http_upstream') {
      if (['WEB_DECOY_SOURCE', 'WEB_DECOY_DIR'].includes(p.key)) return false;
    } else if (p.key === 'WEB_DECOY_UPSTREAM') {
      return false;
    }
    return layout === 'split' || status?.proxy_mode === 'web' || p.key !== 'WEB_PUBLIC_PORT';
  });

  const saveParams = async (): Promise<boolean> => {
    if (dirty.length === 0) return true;
    setSaving(true);
    try {
      // Последовательно: каждая запись переписывает файл настроек целиком.
      for (const key of dirty) {
        await mtproxylApi.setWebParam(key, edits[key]);
      }
      setError(null);
      return true;
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось сохранить параметры');
      return false;
    } finally {
      setSaving(false);
    }
  };

  const enable = exclusive(async () => {
    setNotice(null);
    if (dirty.length > 0 && !(await saveParams())) return;
    try {
      start(await mtproxylApi.webEnable());
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось запустить включение');
    }
  });

  const runDisable = exclusive(async () => {
    setConfirmDisable(false);
    try {
      start(await mtproxylApi.webDisable());
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось отключить WEB Proxy');
    }
  });

  const changeMode = exclusive(async (mode: 'web' | 'combined') => {
    setNotice(null);
    if (dirty.length > 0 && !(await saveParams())) return;
    try {
      start(await mtproxylApi.webMode(mode));
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось переключить режим');
    }
  });

  const showLinks = exclusive(async () => {
    try {
      const r = await mtproxylApi.webLinks();
      setLinks(r.output);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось получить ссылки');
    }
  });

  const showHAProxyConfig = exclusive(async () => {
    if (dirty.length > 0 && !(await saveParams())) return;
    try {
      const r = await mtproxylApi.webHAProxyConfig();
      setHAProxyConfig(r.output);
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось получить конфигурацию HAProxy');
    }
  });

  // Предполётные причины приходят одной строкой через точку с запятой.
  const problems = (status?.problems ?? '').split(';').map((p) => p.trim()).filter(Boolean);
  const proxyMode = status?.proxy_mode || (status?.enabled ? 'combined' : 'mtproto');

  return (
    <div className="p-4 lg:p-6 space-y-4">
      <div>
        <h1 className="text-xl font-semibold text-text-primary">WEB Proxy</h1>
        {target && !loading && !(visibleParams.some(p => p.key === target)) && <p role="status" className="text-sm text-text-secondary wrap-anywhere">Параметр {target} недоступен при текущих настройках.</p>}
        <p className="text-sm text-text-secondary mt-1">
          {engineKind === 'mtdd'
            ? 'WEB Proxy mtdd поддерживает HTTPS и WebSocket. Дополнительные транспорты зависят от сборки. TLS завершает выбранный frontend либо сам mtdd с собственной PEM-парой.'
            : <>WEB передаёт MTProto по HTTPS. TLS принимает {fr} или внешний HAProxy. Движок получает HTTP на локальном порту.</>}
        </p>
      </div>

      {error && <ErrorAlert message={error} onRetry={load} />}
      {notice && (
        <div className="bg-accent/10 border border-accent/30 rounded-lg p-3 text-sm text-text-primary">
          {notice}
        </div>
      )}
      <OperationProgress operation={operation} onDismiss={dismiss} />

      {loading && !status ? (
        <div role="status" className="text-sm text-text-secondary">Загрузка WEB…</div>
      ) : (
        status && (
          <>
            {isManager && (
              <div className="flex flex-wrap items-center gap-2">
                {/* Кнопку не блокируем списком причин: он собран при загрузке
                    страницы и после неудачного включения оставался бы вечным.
                    Предполёт всё равно повторяет CLI и назовёт свежую причину. */}
                <Button onClick={enable} disabled={saving || running}>
                  {status.enabled ? 'Применить заново' : 'Включить'}
                </Button>
                <Button variant="outline" onClick={() => void load()} disabled={loading || running}>
                  Проверить снова
                </Button>
                {status.enabled && (
                  <>
                    <Button variant="outline" onClick={showLinks} disabled={running}>
                      Ссылки
                    </Button>
                    {proxyMode !== 'web' && !(status.frontend.startsWith('haproxy') && status.layout === 'shared') && <Button
                      variant="danger"
                      onClick={() => setConfirmDisable(true)}
                      disabled={running}
                    >
                      Выключить
                    </Button>}
                  </>
                )}
              </div>
            )}

            <Card>
              <CardHeader>
                <CardTitle className="flex items-center gap-3">
                  Состояние
                  <StatusBadge status={status.enabled} labelOn="ВКЛЮЧЁН" labelOff="ВЫКЛЮЧЕН" />
                </CardTitle>
              </CardHeader>
              <CardContent className="space-y-2 text-sm">
                <StatusRow label="Домены" value={status.hosts?.join(', ') || status.domain || 'не задан'} mono />
                <StatusRow
                  label="Режим"
                  value={proxyMode === 'web' ? 'Только WEB' : proxyMode === 'combined' ? 'MTProto + WEB' : 'Только MTProto'}
                />
                {/* У цели раскладку и порты задаёт её хозяин, и MTProxyL их не знает:
                    показывать нули и пустые поля честнее не показывать вовсе. */}
                {status.layout !== 'target' && (
                  <>
                    <StatusRow label="Раскладка" value={LAYOUT_LABELS[status.layout] ?? status.layout} />
                    <StatusRow
                      label="Frontend"
                      value={status.frontend === 'haproxy'
                        ? 'Внешний HAProxy'
                        : status.frontend === 'haproxy-nginx'
                          ? `Внешний HAProxy → ${fr} MTProxyL`
                          : `${fr} MTProxyL`}
                    />
                    <StatusRow
                      label="Транспорт"
                      value={carrierChain.length > 0
                        ? `перебор: ${[status.carrier, ...carrierChain].join(' → ')}`
                        : CARRIER_LABELS[status.carrier] ?? status.carrier}
                    />
                    <StatusRow label="Секрет в ссылке" value={status.secret_mode} />
                    <StatusRow label="public_addr" value={status.public_addr || 'не определён'} mono />
                    {(status.base_path_saved || status.base_path) && (
                      <StatusRow
                        label="Путь WEB"
                        value={status.path_supported ? `/${status.base_path}/` : `/${status.base_path_saved}/ — не действует, нужен telemt 3.5.8+`}
                        mono
                      />
                    )}
                    <StatusRow
                      label="Порты"
                      value={
                        status.mtdd_direct_active
                          ? `mtdd :${status.public_port} (WEB TLS/kTLS), ${fr} 127.0.0.1:${status.tls_port} (заглушка)`
                          : status.frontend === 'haproxy-nginx'
                          ? `HAProxy :443 → nginx :${status.tls_port} → WEB :${status.listen_port}${status.layout === 'shared' ? `; MTProto :${status.mtproxy_port}` : status.layout === 'split' ? `, MTProto HAProxy :${status.proxy_port}` : ''}`
                          : status.frontend === 'haproxy'
                          ? status.layout === 'shared'
                            ? `HAProxy :443 → MTProto :${status.mtproxy_port}, TLS :${status.tls_port} → WEB :${status.listen_port}`
                            : `HAProxy :443 → WEB :${status.listen_port}${status.layout === 'split' ? `, MTProto :${status.proxy_port}` : ''}`
                          : status.layout === 'split'
                            ? `${fr} :${status.public_port} → WEB :${status.listen_port}`
                            : status.layout === 'web'
                              ? `${fr} :${status.public_port} → WEB :${status.listen_port}`
                              : `${fr} :${status.public_port} → движок :${status.mtproxy_port}, WEB :${status.listen_port}`
                      }
                      mono
                    />
                    {status.frontend.startsWith('haproxy') && (
                      <>
                        <StatusRow label="HAProxy" value={status.haproxy_ready ? 'слушает ожидаемые порты' : 'нужно применить конфигурацию'} />
                        {status.frontend === 'haproxy' && <StatusRow label="PEM" value={status.haproxy_cert} mono />}
                      </>
                    )}
                    {status.decoy_mode === 'empty' ? (
                      <StatusRow label="Сайт-заглушка" value="Выключен — пустой ответ" />
                    ) : status.decoy_mode === 'static_directory' || status.decoy_mode === 'mekodoom' ? (
                      <>
                        <StatusRow label="Шаблон заглушки" value={siteSourceLabel(status.decoy_source || 'stub')} />
                        <StatusRow label="Сайт-заглушка" value={status.decoy_dir} mono />
                      </>
                    ) : (
                      <StatusRow label="Сайт-заглушка" value="HTTP upstream" />
                    )}
                  </>
                )}
                {status.layout === 'target' && (
                  <>
                    <StatusRow label="Секрет в ссылке" value={status.secret_mode || '—'} />
                    <StatusRow label="Порт цели" value={String(status.public_port)} mono />
                  </>
                )}
              </CardContent>
            </Card>

            {problems.length > 0 && (
              <Card>
                <CardHeader>
                  <CardTitle>Мешает включению</CardTitle>
                </CardHeader>
                <CardContent>
                  <ul className="space-y-1 text-sm text-text-primary list-disc pl-5">
                    {problems.map((p) => (
                      <li key={p}>{p}</li>
                    ))}
                  </ul>
                </CardContent>
              </Card>
            )}

            {reanimator && isManager && (
              <Card>
                <CardContent className="pt-4 text-sm text-text-secondary">
                  WEB поднимается в конфиге цели отдельным блоком; остальной конфиг не меняется.
                  {status.layout === 'shared'
                    ? ` Цель на :443 — её обычный MTProto уходит на приватный порт, публичный :443 разбирает по SNI ${fr} MTProxyL.`
                    : ` Цель не на :443 — её обычный MTProto остаётся на своём порту, WEB принимает ${fr} на :443.`}
                  {status.engine_version && status.engine_version !== 'unknown' && ` Версия telemt цели: ${status.engine_version}.`}
                </CardContent>
              </Card>
            )}

            {!modeLoading && !isManager && (
              <Card>
                <CardContent className="pt-4 space-y-2 text-sm text-text-secondary">
                  <p>
                    Конфигом владеет цель, поэтому WEB Proxy включает и настраивает её
                    хозяин. MTProxyL показывает состояние и собирает ссылки.
                  </p>
                  <Button variant="outline" onClick={showLinks} disabled={running}>
                    Ссылки
                  </Button>
                </CardContent>
              </Card>
            )}

            {isManager && !reanimator && (
              <Card>
                <CardHeader>
                  <CardTitle>Режим транспорта</CardTitle>
                </CardHeader>
                <CardContent className="flex flex-wrap gap-2">
                  <Button
                    variant={proxyMode === 'web' ? 'default' : 'outline'}
                    onClick={() => void changeMode('web')}
                    disabled={running || saving}
                  >
                    Только WEB
                  </Button>
                  <Button
                    variant={proxyMode === 'combined' ? 'default' : 'outline'}
                    onClick={() => void changeMode('combined')}
                    disabled={running || saving}
                  >
                    MTProto + WEB
                  </Button>
                </CardContent>
              </Card>
            )}

            {isManager && status.mtdd_direct_supported && !reanimator && (
              <Card>
                <CardHeader>
                  <CardTitle>Прямой WEB/TLS на mtdd</CardTitle>
                </CardHeader>
                <CardContent className="space-y-3">
                  <p className="text-sm text-text-secondary">
                    {status.mtdd_direct_active
                      ? `Порт 443 принимает mtdd. Сервер заглушки — ${fr}.`
                      : status.mtdd_direct_enabled
                        ? 'Режим выбран и заработает после включения WEB.'
                        : 'mtdd будет принимать соединения на порту 443. Сертификат WEB подставится автоматически, указывать PEM вручную не нужно.'}
                  </p>
                  <Button
                    variant="outline"
                    onClick={() => setPendingDirect(status.mtdd_direct_enabled ? 'off' : 'on')}
                    disabled={saving || running}
                  >
                    {status.mtdd_direct_enabled ? 'Отключить прямой режим' : 'Включить прямой режим'}
                  </Button>
                </CardContent>
              </Card>
            )}

            {isManager && (
              <Card>
                <CardHeader>
                  <CardTitle>Параметры</CardTitle>
                </CardHeader>
                <CardContent className="space-y-3">
                  <p className="text-sm text-text-secondary">
                    WEB_HOSTS добавляет домены к основному WEB_DOMAIN. У них общие пользователи,
                    заглушка и путь WEB; для каждого домена нужна DNS-запись и сертификат.
                    Кнопка «Ссылки» покажет адреса для всех точных доменов.
                  </p>
                  {status.hosts_supported === false && (
                    <p className="text-sm text-warning">Дополнительные домены требуют telemt 3.5.15+. Перед применением обновите движок.</p>
                  )}
                  {engineKind === 'mtdd' ? <p className="text-sm text-text-secondary">
                    Поддерживаются до 16 точных доменов. Расширенные настройки WEB находятся ниже.
                  </p> : <p className="text-sm text-text-secondary">
                    Шаблоны *.example.org и * доступны через внешний HAProxy с вашим сертификатом
                    и экспертным allow_wildcard_hosts. Задержки HTTP-повторов настраиваются
                    в экспертном разделе web.retry_jitter (telemt 3.5.16+).
                  </p>}
                  {visibleParams.map((p) => (
                    <div key={p.key} {...mark(p.key)} className="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between sm:gap-4">
                      <div className="min-w-0">
                        <div className="text-sm text-text-primary">
                          {p.key === 'WEB_FRONTEND' && status.mtdd_direct_enabled
                            ? 'Сервер заглушки'
                            : p.key === 'WEB_CARRIERS' && engineKind === 'mtdd'
                              ? 'Транспорты WEB по порядку'
                              : p.desc}
                        </div>
                        <div className="font-mono text-xs text-text-secondary">{p.key}</div>
                      </div>
                      {p.key === 'WEB_CARRIERS' && engineKind === 'mtdd' ? (
                        <MtddCarrierOrderPicker
                          value={valueOf(p.key)}
                          webrtcSupported={params.some((x) => x.key === 'WEB_MTDD_RTC')}
                          rtcConfigured={reanimator ? valueOf('WEB_MTDD_RTC') !== 'off' : valueOf('WEB_MTDD_RTC').includes('@')}
                          onChange={(v) => setEdits((e) => ({ ...e, [p.key]: v }))}
                          disabled={saving || running}
                        />
                      ) : p.key === 'WEB_CARRIERS' ? (
                        <div className="space-y-1">
                          <CarrierOrderPicker
                            value={valueOf(p.key)}
                            main={valueOf('WEB_CARRIER') || 'websocket'}
                            onChange={(v) => setEdits((e) => ({ ...e, [p.key]: v }))}
                            disabled={saving || running}
                          />
                          {status.carriers_supported === false && (
                            <div className="text-xs text-warning">Перебор работает с telemt 3.5.4+</div>
                          )}
                        </div>
                      ) : p.key === 'WEB_FRONTEND' ? (
                        <select
                          aria-label={status.mtdd_direct_enabled ? 'Сервер заглушки' : 'Frontend WEB'}
                          value={frontendChoice}
                          disabled={saving || running || reanimator}
                          onChange={(e) => setPendingFrontend(e.target.value as WebFrontendChoice)}
                          className="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text-primary focus:outline-none focus:ring-2 focus:ring-accent/50 disabled:opacity-50 disabled:cursor-not-allowed"
                        >
                          {FRONTEND_CHOICES.filter((c) => !status.mtdd_direct_enabled || !c.id.startsWith('external')).map((c) => (
                            <option key={c.id} value={c.id}>{c.title}</option>
                          ))}
                        </select>
                      ) : p.key === 'WEB_DECOY_MODE' ? (
                        <div className="min-w-0 max-w-[260px] space-y-2">
                          <select
                            aria-label="Тип сайта-заглушки WEB"
                            value={decoyMode}
                            disabled={saving || running}
                            onChange={(event) => {
                              const mode = event.target.value;
                              setEdits((prev) => ({ ...prev, WEB_DECOY_MODE: mode }));
                            }}
                            className="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text-primary"
                          >
                            {p.validator.slice(5).split(',').map((mode) => (
                              <option key={mode} value={mode}>{DECOY_LABELS[mode] ?? mode}</option>
                            ))}
                          </select>
                          {decoyMode === 'mekodoom' && (
                            <p className="text-xs text-text-secondary">
                              Отдельная игра на домене WEB. Сайт Selfmask сохранится. При первом запуске браузер загрузит около 11 МБ.
                            </p>
                          )}
                        </div>
                      ) : p.key === 'WEB_DECOY_SOURCE' ? (
                        <SiteSourcePicker
                          value={valueOf(p.key)}
                          onChange={(v) => setEdits((e) => ({ ...e, [p.key]: v }))}
                          disabled={saving || running}
                        />
                      ) : (
                        <ParamField
                          param={p}
                          value={valueOf(p.key)}
                          onChange={(v) => setEdits((e) => ({ ...e, [p.key]: v }))}
                          disabled={saving || running}
                        />
                      )}
                    </div>
                  ))}
                </CardContent>
              </Card>
            )}

            <HttpsHeadersCard disabled={running} />
            {isManager && frontend === 'nginx' && !showConfig && (
              <Button variant="outline" disabled={running} onClick={() => setShowConfig(true)}>
                Свой конфиг {fr}
              </Button>
            )}
            {showConfig && frontend === 'nginx' && configError && (
              <ErrorAlert message={configError} onRetry={load} />
            )}
            {showConfig && frontend === 'nginx' && !configError && !nginxStatus && (
              <p role="status">Загрузка конфигурации…</p>
            )}
            {isManager && frontend === 'nginx' && nginxStatus && (
              <NginxCustomConfigCard
                status={nginxStatus}
                running={running}
                onStart={start}
                onError={setError}
              />
            )}

            {isManager && frontend.startsWith('haproxy') && (
              <Card>
                <CardHeader>
                  <CardTitle>Конфигурация HAProxy</CardTitle>
                </CardHeader>
                <CardContent className="space-y-3">
                  <p className="text-sm text-text-secondary">
                    MTProxyL не изменяет и не перезапускает HAProxy. Добавьте этот
                    фрагмент в существующую конфигурацию и примените её самостоятельно.
                    {frontend === 'haproxy-nginx' && ' Сертификат остаётся у nginx MTProxyL — PEM для HAProxy не нужен.'}
                  </p>
                  <Button variant="outline" onClick={() => void showHAProxyConfig()} disabled={running}>
                    Показать конфигурацию
                  </Button>
                  {haproxyConfig && (
                    <div className="space-y-2">
                      <CopyButton text={haproxyConfig} label="Копировать" />
                      <pre className="font-mono text-xs text-text-primary whitespace-pre-wrap break-all bg-background rounded-lg p-3 border border-border">
                        {haproxyConfig}
                      </pre>
                    </div>
                  )}
                </CardContent>
              </Card>
            )}

            {links && (
              <Card>
                <CardHeader>
                  <CardTitle>Ссылки tg://webproxy</CardTitle>
                </CardHeader>
                <CardContent>
                  <pre className="font-mono text-xs text-text-primary whitespace-pre-wrap break-all">
                    {links}
                  </pre>
                </CardContent>
              </Card>
            )}
          </>
        )
      )}

      <ConfirmDialog
        open={confirmDisable}
        title="Выключить WEB Proxy?"
        message={status?.frontend === 'haproxy'
          ? 'WEB-listener будет выключен, но конфигурация HAProxy останется без изменений. Удалите его WEB-маршрут самостоятельно.'
          : 'Публичный порт вернётся движку, ссылки tg://webproxy перестанут работать.'}
        confirmLabel="Выключить"
        confirmVariant="danger"
        onConfirm={runDisable}
        onClose={() => setConfirmDisable(false)}
      />
      <ConfirmDialog
        open={pendingDirect !== null}
        title={pendingDirect === 'off' ? 'Отключить прямой WEB/TLS?' : 'Включить прямой WEB/TLS?'}
        message={status?.enabled
          ? 'MTProxyL перенастроит общий порт 443. Действующие соединения могут оборваться.'
          : 'Настройка вступит в силу после включения WEB.'}
        confirmLabel={pendingDirect === 'off' ? 'Отключить' : 'Включить'}
        onConfirm={() => void changeDirect()}
        onClose={() => setPendingDirect(null)}
      />
      <ConfirmDialog
        open={pendingFrontend !== null}
        title={status?.mtdd_direct_enabled ? 'Сменить сервер заглушки?' : 'Сменить frontend WEB?'}
        message={status?.mtdd_direct_enabled
          ? `Заглушку и HTTP-01 будет обслуживать ${frontendTitle(pendingFrontend ?? 'nginx')}. Сайт может быть недоступен несколько секунд.`
          : pendingFrontend === 'external' || pendingFrontend === 'external-nginx'
          ? `Публичный WEB будет принимать ваш HAProxy (${frontendTitle(pendingFrontend)}). MTProxyL его не меняет: после выбора добавьте фрагмент конфигурации и нажмите «Применить заново».`
          : `Заглушку и публичный TLS будет держать ${frontendTitle(pendingFrontend ?? 'nginx')}. Если держатель меняется, MTProxyL поставит сборку и переприменит Selfmask и WEB — сайт на несколько секунд станет недоступен.`}
        confirmLabel="Сменить"
        loadingLabel="Меняем…"
        confirmVariant="default"
        onConfirm={() => void changeFrontend()}
        onClose={() => setPendingFrontend(null)}
      />
      {engineKind === 'mtdd' && <>{isManager && !status?.mtdd_direct_enabled && <MtddWebTLSCard />}<ExpertPage sectionPrefix="web" /></>}
    </div>
  );
}
