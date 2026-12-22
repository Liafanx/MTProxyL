import { useCallback, useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import {
  AlertTriangle,
  CheckCircle2,
  Clock,
  FileKey2,
  RefreshCw,
  RotateCw,
  ShieldAlert,
  ShieldCheck,
  Wrench,
  XCircle,
} from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { ErrorAlert } from '@/components/ErrorAlert';
import { OperationProgress } from '@/components/OperationProgress';
import { useMtproxylOperation } from '@/hooks/useMtproxyl';
import { mtproxylApi, type CertInfo, type CertsStatus } from '@/lib/api';

const MODE_LABELS: Record<string, string> = {
  letsencrypt: "Let's Encrypt",
  selfsigned: 'Самоподписанный',
  external: 'Внешний PEM',
  mtdd_copy: 'Копия mtdd',
  api_copy: 'Копия API',
  panel_file: 'Файл панели',
  panel_acme: 'ACME панели',
};

const SCHEDULER_LABELS: Record<string, string> = {
  systemd: 'systemd (certbot.timer)',
  'cron.d': '/etc/cron.d/certbot',
  crontab: 'crontab (root)',
  none: 'не настроено',
};

const STATUS_META: Record<string, { label: string; cls: string; icon: typeof CheckCircle2 }> = {
  ok: { label: 'В норме', cls: 'bg-success/15 text-success border-success/30', icon: CheckCircle2 },
  warn: { label: 'Внимание', cls: 'bg-warning/15 text-warning border-warning/30', icon: AlertTriangle },
  urgent: { label: 'Срочно', cls: 'bg-error/15 text-error border-error/30', icon: ShieldAlert },
  expired: { label: 'Истёк', cls: 'bg-error/15 text-error border-error/30', icon: XCircle },
  error: { label: 'Ошибка', cls: 'bg-error/15 text-error border-error/30', icon: XCircle },
};

function formatDate(iso: string): string {
  if (!iso) return '—';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return iso.slice(0, 10);
  return d.toLocaleDateString('ru-RU', { day: '2-digit', month: '2-digit', year: 'numeric' });
}

function liveCheckLabel(c: CertInfo): { text: string; cls: string } {
  if (!c.live_port || c.live_check === 'skip') return { text: '—', cls: 'text-text-secondary' };
  if (c.live_check === 'match') return { text: `порт ${c.live_port}: совпадает`, cls: 'text-success' };
  if (c.live_check === 'mismatch') return { text: `порт ${c.live_port}: отдаётся другой`, cls: 'text-warning' };
  return { text: `порт ${c.live_port}: недоступен`, cls: 'text-text-secondary' };
}

export default function CertsPage() {
  const [supported, setSupported] = useState(true);
  const [status, setStatus] = useState<CertsStatus | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [confirmForce, setConfirmForce] = useState(false);

  const load = useCallback(async (refresh = false) => {
    setLoading(true);
    setError(null);
    try {
      const res = await mtproxylApi.certs(refresh);
      setSupported(res.supported);
      setStatus(res.status ?? null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось получить сведения о сертификатах');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load(false);
  }, [load]);

  const { operation, start, dismiss, running } = useMtproxylOperation(
    () => {
      load(true);
    },
    ['certs:'],
  );

  async function runAction(fn: () => Promise<import('@/lib/api').MtproxylOperation>) {
    setError(null);
    setConfirmForce(false);
    try {
      start(await fn());
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось запустить операцию');
    }
  }

  const summary = status?.summary;
  const renewal = status?.renewal;
  const certs = status?.certs ?? [];
  const attentionCount = (summary?.warn ?? 0) + (summary?.urgent ?? 0) + (summary?.error ?? 0);

  return (
    <div className="p-4 lg:p-6 space-y-4">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <h1 className="text-xl font-semibold text-text-primary flex items-center gap-2">
            <ShieldCheck className="w-5 h-5 text-accent shrink-0" />
            Сертификаты
          </h1>
          <p className="text-sm text-text-secondary mt-1">
            Сроки действия, сверка живых портов, автопродление Let&apos;s Encrypt и доставка обновлённых
            сертификатов в Selfmask, WEB, mtdd, API и панель.
          </p>
        </div>
        <Button variant="outline" size="sm" onClick={() => load(true)} disabled={loading || running}>
          <RefreshCw className={`w-4 h-4 ${loading ? 'animate-spin' : ''}`} />
          Обновить
        </Button>
      </div>

      {error && <ErrorAlert message={error} onRetry={() => load(true)} />}
      <OperationProgress operation={operation} onDismiss={dismiss} />

      {!supported ? (
        <Card>
          <CardContent className="p-4 text-sm text-text-secondary">
            Установленная версия MTProxyL не поддерживает команду <code className="font-mono">mtproxyl certs</code>.
            Обновите MTProxyL на странице{' '}
            <Link to="/update" className="text-accent hover:underline">
              Обновление
            </Link>
            .
          </CardContent>
        </Card>
      ) : loading && !status ? (
        <div role="status" className="text-sm text-text-secondary">
          Проверка сертификатов…
        </div>
      ) : (
        status && (
          <>
            <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
              <Card>
                <CardContent className="p-3.5">
                  <div className="text-xs text-text-secondary">Всего сертификатов</div>
                  <div className="text-xl font-semibold text-text-primary mt-1">{summary?.total ?? 0}</div>
                </CardContent>
              </Card>
              <Card>
                <CardContent className="p-3.5">
                  <div className="text-xs text-text-secondary">В норме</div>
                  <div className="text-xl font-semibold text-success mt-1">{summary?.ok ?? 0}</div>
                </CardContent>
              </Card>
              <Card>
                <CardContent className="p-3.5">
                  <div className="text-xs text-text-secondary">Требуют внимания</div>
                  <div className={`text-xl font-semibold mt-1 ${attentionCount > 0 ? 'text-warning' : 'text-text-primary'}`}>
                    {attentionCount}
                  </div>
                </CardContent>
              </Card>
              <Card>
                <CardContent className="p-3.5">
                  <div className="text-xs text-text-secondary">Ближайшее истечение</div>
                  <div className="text-xl font-semibold text-text-primary mt-1">
                    {summary?.min_days_left !== null && summary?.min_days_left !== undefined
                      ? `${summary.min_days_left} дн.`
                      : '—'}
                  </div>
                </CardContent>
              </Card>
            </div>

            <Card>
              <CardHeader className="pb-2">
                <CardTitle className="text-base">Обслуживание</CardTitle>
              </CardHeader>
              <CardContent className="space-y-3">
                <div className="flex flex-wrap gap-2">
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={running}
                    onClick={() => runAction(() => mtproxylApi.certsCheck())}
                  >
                    <Clock className="w-4 h-4" />
                    Проверить продление (dry-run)
                  </Button>
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={running}
                    onClick={() => runAction(() => mtproxylApi.certsApply())}
                  >
                    <RotateCw className="w-4 h-4" />
                    Применить сертификаты
                  </Button>
                  {renewal?.certbot_installed && renewal.renewal_configs > 0 && (
                    <>
                      <Button
                        size="sm"
                        disabled={running}
                        onClick={() => runAction(() => mtproxylApi.certsRenew(false))}
                      >
                        <ShieldCheck className="w-4 h-4" />
                        Продлить Let&apos;s Encrypt
                      </Button>
                      <Button
                        size="sm"
                        variant="outline"
                        disabled={running}
                        onClick={() => setConfirmForce((v) => !v)}
                      >
                        Перевыпустить (--force)
                      </Button>
                    </>
                  )}
                  <Button
                    size="sm"
                    variant="outline"
                    disabled={running}
                    onClick={() => runAction(() => mtproxylApi.certsRepairRenew())}
                  >
                    <Wrench className="w-4 h-4" />
                    Починить хук и таймер
                  </Button>
                </div>

                {confirmForce && (
                  <div className="rounded-lg border border-warning/40 bg-warning/10 p-3 text-sm space-y-2">
                    <p className="text-text-primary">
                      Принудительный перевыпуск запрашивает новые сертификаты даже если текущие ещё действуют, и
                      расходует недельные лимиты Let&apos;s Encrypt. Продолжить?
                    </p>
                    <div className="flex flex-wrap gap-2">
                      <Button
                        size="sm"
                        variant="danger"
                        disabled={running}
                        onClick={() => runAction(() => mtproxylApi.certsRenew(true))}
                      >
                        Да, перевыпустить
                      </Button>
                      <Button size="sm" variant="outline" onClick={() => setConfirmForce(false)}>
                        Отмена
                      </Button>
                    </div>
                  </div>
                )}
              </CardContent>
            </Card>

            {certs.length === 0 ? (
              <Card>
                <CardContent className="p-4 text-sm text-text-secondary space-y-2">
                  <p>Активных TLS-сертификатов не найдено.</p>
                  <p>
                    Включите{' '}
                    <Link to="/selfmask" className="text-accent hover:underline">
                      Selfmask
                    </Link>{' '}
                    или{' '}
                    <Link to="/web" className="text-accent hover:underline">
                      WEB Proxy
                    </Link>
                    , чтобы управлять сертификатами с этой страницы.
                  </p>
                </CardContent>
              </Card>
            ) : (
              <div className="space-y-3">
                {certs.map((cert) => {
                  const meta = STATUS_META[cert.status] ?? STATUS_META.ok;
                  const Icon = meta.icon;
                  const live = liveCheckLabel(cert);
                  return (
                    <Card key={cert.id}>
                      <CardHeader className="pb-2">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <CardTitle className="text-base flex flex-wrap items-center gap-2 min-w-0">
                            <FileKey2 className="w-4 h-4 text-accent shrink-0" />
                            <span className="break-words">{cert.title}</span>
                            <span className="text-xs font-normal px-2 py-0.5 rounded bg-bg-tertiary text-text-secondary">
                              {MODE_LABELS[cert.mode] ?? cert.mode}
                            </span>
                          </CardTitle>
                          <span
                            className={`inline-flex items-center gap-1 text-xs font-medium px-2.5 py-1 rounded-full border ${meta.cls}`}
                          >
                            <Icon className="w-3.5 h-3.5 shrink-0" />
                            {meta.label}
                          </span>
                        </div>
                      </CardHeader>
                      <CardContent className="space-y-2 text-sm">
                        <div className="grid grid-cols-1 md:grid-cols-2 gap-x-6 gap-y-1.5">
                          <InfoRow label="Домен" value={cert.domain || '—'} />
                          <InfoRow
                            label="Действует до"
                            value={
                              cert.not_after
                                ? `${formatDate(cert.not_after)}${cert.days_left !== null ? ` (${cert.days_left} дн.)` : ''}`
                                : '—'
                            }
                          />
                          <InfoRow label="Издатель" value={cert.issuer || '—'} />
                          <InfoRow
                            label="Живой порт"
                            value={<span className={live.cls}>{live.text}</span>}
                          />
                          {cert.key_matches !== null && (
                            <InfoRow
                              label="Пара ключ / сертификат"
                              value={
                                cert.key_matches ? (
                                  <span className="text-success">совпадает</span>
                                ) : (
                                  <span className="text-error">не совпадает</span>
                                )
                              }
                            />
                          )}
                          {cert.source_synced !== null && (
                            <InfoRow
                              label="Синхронизация копии"
                              value={
                                cert.source_synced ? (
                                  <span className="text-success">актуальна</span>
                                ) : (
                                  <span className="text-warning">устарела — нажмите «Применить»</span>
                                )
                              }
                            />
                          )}
                        </div>

                        {cert.domains.length > 1 && (
                          <div className="text-xs text-text-secondary break-words">
                            <span className="font-medium">SAN:</span> {cert.domains.join(', ')}
                          </div>
                        )}
                        {cert.cert_path && (
                          <div className="text-xs text-text-secondary font-mono break-all">
                            {cert.cert_path}
                            {cert.fingerprint ? ` · SHA256 ${cert.fingerprint}…` : ''}
                          </div>
                        )}
                        {cert.problems.length > 0 && (
                          <ul className="rounded-md bg-error/10 border border-error/25 px-3 py-2 text-xs text-error space-y-1">
                            {cert.problems.map((p, idx) => (
                              <li key={idx}>• {p}</li>
                            ))}
                          </ul>
                        )}
                      </CardContent>
                    </Card>
                  );
                })}
              </div>
            )}

            {renewal && (
              <Card>
                <CardHeader className="pb-2">
                  <CardTitle className="text-base">Автопродление и deploy-hook</CardTitle>
                </CardHeader>
                <CardContent className="space-y-1.5 text-sm">
                  <InfoRow
                    label="certbot"
                    value={
                      renewal.certbot_installed
                        ? `установлен (конфигов renewal: ${renewal.renewal_configs})`
                        : 'не установлен'
                    }
                  />
                  <InfoRow
                    label="Расписание"
                    value={
                      <span>
                        {SCHEDULER_LABELS[renewal.scheduler] ?? renewal.scheduler}{' '}
                        <span className={renewal.scheduler_active ? 'text-success' : 'text-warning'}>
                          ({renewal.scheduler_active ? 'активно' : 'не активно'})
                        </span>
                        {renewal.next_run ? ` · ${renewal.next_run}` : ''}
                      </span>
                    }
                  />
                  <InfoRow
                    label="Deploy-hook"
                    value={
                      renewal.deploy_hook_current ? (
                        <span className="text-success">актуален</span>
                      ) : renewal.deploy_hook_exists ? (
                        <span className="text-warning">устарел — нажмите «Починить хук и таймер»</span>
                      ) : (
                        <span className="text-warning">отсутствует</span>
                      )
                    }
                  />
                  <InfoRow
                    label="Порт 80 (HTTP-01)"
                    value={
                      renewal.port80_status === 'free' ? (
                        <span className="text-success">свободен</span>
                      ) : renewal.port80_status === 'managed' ? (
                        <span className="text-text-primary">
                          занят нашим фронтендом ({renewal.port80_holder || 'web'})
                        </span>
                      ) : (
                        <span className="text-warning">
                          занят: {renewal.port80_holder || 'неизвестный процесс'}
                        </span>
                      )
                    }
                  />
                  {renewal.deploy_hook_path && (
                    <div className="text-xs text-text-secondary font-mono break-all pt-1">
                      {renewal.deploy_hook_path}
                    </div>
                  )}
                </CardContent>
              </Card>
            )}
          </>
        )
      )}
    </div>
  );
}

function InfoRow({ label, value }: { label: string; value: React.ReactNode }) {
  return (
    <div className="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-0.5 border-b border-border/50 pb-1">
      <span className="text-text-secondary shrink-0">{label}</span>
      <span className="text-text-primary text-right break-words min-w-0">{value}</span>
    </div>
  );
}
