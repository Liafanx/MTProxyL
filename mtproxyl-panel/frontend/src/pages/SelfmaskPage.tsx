import { useUnsavedChanges } from '@/hooks/useUnsavedChanges';
import { useParameterTarget } from '@/hooks/useParameterTarget';
import { useActionLock, usePageRead, remainingEdits } from '@/hooks/usePageRequests';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import { StatusRow } from '@/components/ui/status-row';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { StatusBadge } from '@/components/StatusBadge';
import { ErrorAlert } from '@/components/ErrorAlert';
import { ConfirmDialog } from '@/components/ConfirmDialog';
import { OperationProgress } from '@/components/OperationProgress';
import { ParamField } from '@/components/ParamField';
import { NginxCustomConfigCard } from '@/components/NginxCustomConfigCard';
import { FrontServerCard } from '@/components/FrontServerCard';
import { HttpsHeadersCard } from '@/components/HttpsHeadersCard';
import { SiteSourcePicker, siteSourceLabel } from '@/components/SiteSourcePicker';
import { mtproxylApi, type SelfmaskParam, type SelfmaskStatus, type WebStatus } from '@/lib/api';
import { useMtproxylOperation } from '@/hooks/useMtproxyl';

const CERT_MODE_LABELS: Record<string, string> = {
  letsencrypt: "Let's Encrypt",
  selfsigned: 'Самоподписанный',
  external: 'Внешний сертификат',
};

export function SelfmaskPage() {
  const [status, setStatus] = useState<SelfmaskStatus | null>(null);
  const [webStatus, setWebStatus] = useState<WebStatus | null>(null);
  const [params, setParams] = useState<SelfmaskParam[]>([]);
  const [edits, setEdits] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const { target, mark } = useParameterTarget();
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [verifyOutput, setVerifyOutput] = useState<string | null>(null);
  const [verifying, setVerifying] = useState(false);
  const [disabling, setDisabling] = useState(false);
  const [confirmDisable, setConfirmDisable] = useState(false);
  const [confirmUseWebSite, setConfirmUseWebSite] = useState(false);
  const [usingWebSite, setUsingWebSite] = useState(false);

  const beginRead = usePageRead();
  const { pending, exclusive } = useActionLock();
  const load = useCallback(async () => {
    const signal = beginRead();
    if (signal.aborted) return;
    setLoading(true);
    try {
      const [st, ps] = await Promise.all([
        mtproxylApi.selfmask(signal),
        mtproxylApi.selfmaskParams(signal),
      ]);
      if (signal.aborted) return;
      setStatus(st);
      setWebStatus(null);
      if (st.enabled) {
        mtproxylApi.web(signal).then(web => {
          if (!signal.aborted) setWebStatus(web);
        }).catch(() => {});
      }
      setParams(ps);
      setEdits(remainingEdits(ps));
      setError(null);
    } catch (e) {
      if (!signal.aborted) setError(e instanceof Error ? e.message : 'Не удалось получить статус Selfmask');
    } finally {
      if (!signal.aborted) setLoading(false);
    }
  }, [beginRead]);

  const { operation, start, dismiss, running: inProgress } = useMtproxylOperation(load, ['selfmask:', 'front:']);
  const running = inProgress || pending;

  useEffect(() => {
    void load();
  }, [load]);

  const valueOf = (key: string) => edits[key] ?? params.find((p) => p.key === key)?.value ?? '';

  const dirty = useMemo(
    () => Object.keys(edits).filter((k) => edits[k] !== params.find((p) => p.key === k)?.value),
    [edits, params],
  );
  useUnsavedChanges(dirty.length > 0);

  // certMode decides whether the Let's Encrypt fields are meaningful at all.
  const certMode = valueOf('SELFMASK_CERT_MODE') || 'letsencrypt';

  const visibleParams = params.filter((p) => {
    if (certMode !== 'letsencrypt') {
      return p.key !== 'SELFMASK_CERT_EMAIL' && p.key !== 'SELFMASK_AUTO_RENEW';
    }
    return true;
  });

  const saveParams = async (): Promise<boolean> => {
    if (dirty.length === 0) return true;
    setSaving(true);
    try {
      // Последовательно: каждая запись переписывает файл настроек целиком.
      for (const key of dirty) {
        await mtproxylApi.setSelfmaskParam(key, edits[key]);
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

  const saveOnly = exclusive(async () => {
    setNotice(null);
    if (await saveParams()) {
      setNotice(
        `Сохранено параметров: ${dirty.length}. Нажмите «Применить», чтобы перевыпустить сайт и сертификат.`,
      );
      await load();
    }
  });

  const apply = exclusive(async () => {
    setNotice(null);
    if (dirty.length > 0 && !(await saveParams())) return;
    try {
      start(await mtproxylApi.selfmaskApply());
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось запустить установку');
    }
  });

  const runVerify = exclusive(async () => {
    setVerifying(true);
    setVerifyOutput(null);
    try {
      const res = await mtproxylApi.selfmaskVerify();
      setVerifyOutput(res.output || 'Проверка завершена без вывода');
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Проверка не удалась');
    } finally {
      setVerifying(false);
    }
  });

  const runDisable = exclusive(async () => {
    setDisabling(true);
    try {
      await mtproxylApi.selfmaskDisable();
      setConfirmDisable(false);
      setError(null);
      await load();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось отключить Selfmask');
      setConfirmDisable(false);
    } finally {
      setDisabling(false);
    }
  });
  const useSiteForWeb = exclusive(async () => {
    if (!status || usingWebSite) return;
    setUsingWebSite(true);
    try {
      // Save the directory first: if the second write fails, WEB keeps its
      // previous decoy mode instead of switching to the wrong site.
      await mtproxylApi.setWebParam('WEB_DECOY_DIR', status.site_dir);
      await mtproxylApi.setWebParam('WEB_DECOY_MODE', 'static_directory');
      setConfirmUseWebSite(false);
      start(await mtproxylApi.webEnable());
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось настроить WEB-заглушку');
    } finally {
      setUsingWebSite(false);
    }
  });
  const webUsesSameSite = webStatus?.decoy_mode === 'static_directory'
    && webStatus.decoy_dir?.replace(/\/+$/, '') === status?.site_dir?.replace(/\/+$/, '');

  return (
    <div className="p-4 lg:p-6 space-y-4">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div>
        <h1 className="text-xl font-semibold text-text-primary">Selfmask</h1>
        {target && !loading && !(visibleParams.some(p => p.key === target)) && <p role="status" className="text-sm text-text-secondary wrap-anywhere">Параметр {target} недоступен при текущих настройках.</p>}
        <p className="text-sm text-text-secondary mt-1">
          Свой HTTPS-сайт-заглушка на том же порту: при проверке домена извне отдаётся настоящий
          сайт, а клиенты Telegram продолжают получать MTProto.
        </p>
        </div>
        <Link to="/certs" className="text-xs font-medium text-accent hover:underline shrink-0 pt-1">
          Обслуживание сертификатов →
        </Link>
      </div>

      {error && <ErrorAlert message={error} onRetry={load} />}
      {notice && (
        <div className="bg-accent/10 border border-accent/30 rounded-lg p-3 text-sm text-text-primary">
          {notice}
        </div>
      )}
      <OperationProgress operation={operation} onDismiss={dismiss} />

      {loading && !status ? (
        <div role="status" className="text-sm text-text-secondary">Загрузка Selfmask…</div>
      ) : (
        status && (
          <>
            <Card>
              <CardHeader>
                <CardTitle className="flex items-center gap-3">
                  Состояние
                  <StatusBadge status={status.enabled} labelOn="ВКЛЮЧЁН" labelOff="ВЫКЛЮЧЕН" />
                </CardTitle>
              </CardHeader>
              <CardContent className="space-y-2 text-sm">
                <StatusRow label="Домен" value={status.domain || 'не задан'} />
                <StatusRow label="Источник сайта" value={siteSourceLabel(status.site_source)} />
                <StatusRow label="Каталог сайта" value={status.site_dir} mono />
                <StatusRow label="Backend" value={`127.0.0.1:${status.backend_port}`} mono />
                <StatusRow
                  label="Тип сертификата"
                  value={CERT_MODE_LABELS[status.cert_mode] ?? status.cert_mode}
                />
                {status.cert_mode === 'letsencrypt' && (
                  <StatusRow label="Автопродление" value={status.auto_renew ? 'включено' : 'выключено'} />
                )}
                <StatusRow
                  label={`Конфиг ${status.front_title || 'nginx'}`}
                  value={status.nginx_conf_exists ? status.nginx_conf : 'не найден'}
                  mono
                />
                <StatusRow label="Сертификат" value={status.cert_found ? 'найден' : 'не найден'} />
                <StatusRow label={status.front_title || 'PQ nginx'} value={status.pq_nginx_active ? 'активен' : 'не запущен'} />
              </CardContent>
            </Card>
            {status.enabled && webStatus?.enabled && !webUsesSameSite && (
              <div className="rounded-lg border border-warn/30 bg-warn/10 p-3 text-sm text-text-secondary space-y-2">
                <p>
                  WEB-домен {webStatus.domain} использует отдельную заглушку
                  {webStatus.decoy_mode === 'empty' ? ' — сейчас это пустой ответ 200.' : '.'}
                  {' '}Порт {webStatus.tls_port} должен передавать WEB-запросы движку; сайт Selfmask обслуживается на порту {status.backend_port}.
                </p>
                <Button variant="outline" size="sm" disabled={running || usingWebSite || dirty.length > 0} onClick={() => setConfirmUseWebSite(true)}>
                  Показывать сайт Selfmask и на WEB
                </Button>
                {dirty.length > 0 && <p className="text-xs">Сначала сохраните и примените изменения Selfmask.</p>}
              </div>
            )}

            <Card>
              <CardHeader>
                <CardTitle>Параметры</CardTitle>
              </CardHeader>
              <CardContent className="space-y-4">
                <p className="text-sm text-text-secondary">
                  Значения сохраняются отдельно от установки. «Применить» развернёт сайт и выпустит
                  сертификат по этим параметрам — это занимает несколько минут.
                </p>

                <div className="space-y-3">
                  {visibleParams.map((p) => (
                    <div
                      key={p.key} {...mark(p.key)}
                      className="flex flex-col sm:flex-row sm:items-start gap-2 sm:gap-4"
                    >
                      <div className="sm:w-1/2 min-w-0">
                        <div className="text-sm text-text-primary">{p.description}</div>
                        <div className="text-xs text-text-secondary font-mono truncate">{p.key}</div>
                      </div>
                      {p.key === 'SELFMASK_SITE_SOURCE' ? (
                        <SiteSourcePicker
                          value={valueOf(p.key)}
                          disabled={running}
                          onChange={(v) => setEdits((prev) => ({ ...prev, [p.key]: v }))}
                        />
                      ) : (
                        <ParamField
                          param={p}
                          value={valueOf(p.key)}
                          disabled={running}
                          onChange={(v) => setEdits((prev) => ({ ...prev, [p.key]: v }))}
                        />
                      )}
                    </div>
                  ))}
                </div>

                {certMode === 'external' && (
                  <p className="text-xs text-text-secondary">
                    Сертификат обновляет владелец узла. После замены fullchain.pem и privkey.pem
                    в каталоге, указанном при установке, нажмите «Применить».
                  </p>
                )}
                {certMode === 'letsencrypt' && (
                  <p className="text-xs text-text-secondary">
                    Для Let's Encrypt домену нужна A-запись на этот сервер и свободный порт 80.
                    Самоподписанный сертификат работает с любым доменом, даже несуществующим.
                  </p>
                )}
              </CardContent>
            </Card>

            <Card>
              <CardHeader>
                <CardTitle>Действия</CardTitle>
              </CardHeader>
              <CardContent className="space-y-3">
                <div className="flex flex-wrap gap-2">
                  <Button onClick={apply} disabled={running || saving}>
                    {saving ? 'Сохранение…' : dirty.length > 0 ? 'Сохранить и применить' : 'Применить'}
                  </Button>
                  {dirty.length > 0 && (
                    <Button variant="outline" onClick={saveOnly} disabled={running || saving}>
                      Только сохранить
                    </Button>
                  )}
                  <Button variant="outline" onClick={runVerify} disabled={verifying || running}>
                    {verifying ? 'Проверка…' : 'Проверить'}
                  </Button>
                  {status.enabled && (
                    <Button
                      variant="danger"
                      onClick={() => setConfirmDisable(true)}
                      disabled={running}
                    >
                      Отключить
                    </Button>
                  )}
                </div>
                {dirty.length > 0 && (
                  <p className="text-xs text-text-secondary">
                    Изменено параметров: {dirty.length}
                  </p>
                )}
                {verifyOutput && (
                  <pre className="text-xs text-text-secondary bg-background border border-border rounded-md p-3 whitespace-pre-wrap break-words font-mono max-h-64 overflow-y-auto">
                    {verifyOutput}
                  </pre>
                )}
              </CardContent>
            </Card>

            <HttpsHeadersCard disabled={running} />
            <FrontServerCard
              running={running}
              onStart={start}
              onError={setError}
              refreshKey={operation?.phase}
            />
            <NginxCustomConfigCard
              status={status}
              running={running}
              onStart={start}
              onError={setError}
            />
          </>
        )
      )}

      <ConfirmDialog
        open={confirmDisable}
        onClose={() => setConfirmDisable(false)}
        onConfirm={runDisable}
        title="Отключить Selfmask"
        message={
          status?.prev_saved
            ? `Сайт-заглушка будет отключена, а FakeTLS вернётся к тому, что было до включения${
                status.prev_domain ? ` (${status.prev_domain})` : ''
              }. Ссылки при этом изменятся. Продолжить?`
            : 'Сайт-заглушка будет отключена. Прежний fake SNI не сохранён — домен останется selfmask’овым, задайте нужный вручную в настройках. Продолжить?'
        }
        confirmLabel="Отключить"
        loadingLabel="Отключение…"
        loading={disabling}
      />
      <ConfirmDialog
        open={confirmUseWebSite}
        onClose={() => setConfirmUseWebSite(false)}
        onConfirm={() => void useSiteForWeb()}
        title="Показывать сайт Selfmask на WEB"
        message={`WEB-домен ${webStatus?.domain ?? ''} будет отдавать файлы из ${status?.site_dir ?? ''} через движок. WEB-транспорт сохранится, прокси перезапустится.`}
        confirmLabel="Настроить WEB"
        loadingLabel="Настройка…"
        loading={usingWebSite}
      />
    </div>
  );
}
