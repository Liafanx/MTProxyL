import { usePolling } from '@/hooks/usePolling';
import { useActionLock, usePageRead } from '@/hooks/usePageRequests';
import { useState, useEffect, useRef } from 'react';
import { Header } from '@/components/layout/Header';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { MetricCard } from '@/components/MetricCard';
import { ErrorAlert } from '@/components/ErrorAlert';
import { panelApi } from '@/lib/api';
import { panelVersionLabel, usePanelUpdate } from '@/hooks/usePanelUpdate';
import { MtproxylUpdateCard } from '@/components/MtproxylUpdateCard';
import { EngineSwitchCard } from '@/components/EngineSwitchCard';
import { MtproxylEngineCard } from '@/components/MtproxylEngineCard';
import { cn } from '@/lib/utils';
import { RefreshCw, Download, CheckCircle2, XCircle, Loader2 } from 'lucide-react';

interface UpdateStatus {
  phase: string;
  message?: string;
  error?: string;
  log?: string[];
}

interface ReleaseInfo {
  version: string;
  name: string;
  changelog: string;
  published_at: string;
  html_url: string;
  prerelease: boolean;
  is_downgrade: boolean;
  asset_url: string;
  asset_size: number;
  checksum_url: string;
}

interface ReleasesResult {
  current_version: string;
  releases: ReleaseInfo[];
}

const PHASE_STEPS = ['checking', 'downloading', 'verifying', 'replacing', 'restarting'];
const PHASE_LABELS: Record<string, string> = {
  checking: 'Проверка',
  downloading: 'Загрузка',
  verifying: 'Верификация',
  replacing: 'Установка',
  restarting: 'Перезапуск',
};

function getLogLineColor(line: string): string {
  if (line.includes('error') || line.includes('failed') || line.includes('rollback')) return 'text-danger';
  if (line.includes('verified OK') || line.includes('healthy') || line.includes('complete')) return 'text-success';
  if (line.startsWith('[')) return 'text-accent';
  return 'text-text-secondary';
}

interface AutoUpdateConfig {
  enabled: boolean;
  check_interval: string;
  auto_apply: boolean;
}

interface AutoUpdateComponentState {
  config: AutoUpdateConfig;
  last_check: { current_version: string; latest_version: string; update_available: boolean; release_name: string } | null;
  last_check_at: string | null;
}

interface AutoUpdateStatus {
  panel: AutoUpdateComponentState;
  telemt: AutoUpdateComponentState;
}

const INTERVAL_OPTIONS = [
  { value: '5m', label: '5 минут' },
  { value: '15m', label: '15 минут' },
  { value: '30m', label: '30 минут' },
  { value: '1h', label: '1 час' },
  { value: '3h', label: '3 часа' },
  { value: '6h', label: '6 часов' },
  { value: '12h', label: '12 часов' },
  { value: '24h', label: '24 часа' },
];

function AutoUpdateCard({
  title,
  state,
  onSave,
}: {
  title: string;
  state: AutoUpdateComponentState;
  onSave: (config: AutoUpdateConfig) => Promise<void>;
}) {
  const [enabled, setEnabled] = useState(state.config.enabled);
  const [interval, setInterval] = useState(state.config.check_interval || '1h');
  const [autoApply, setAutoApply] = useState(state.config.auto_apply);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    setEnabled(state.config.enabled);
    setInterval(state.config.check_interval || '1h');
    setAutoApply(state.config.auto_apply);
  }, [state.config.enabled, state.config.check_interval, state.config.auto_apply]);

  const handleSave = async () => {
    setSaving(true);
    try {
      await onSave({ enabled, check_interval: interval, auto_apply: autoApply });
    } finally {
      setSaving(false);
    }
  };

  const hasChanges = enabled !== state.config.enabled || interval !== (state.config.check_interval || '1h') || autoApply !== state.config.auto_apply;

  return (
    <div className="bg-surface rounded-lg p-4 lg:p-5 border border-border">
      <div className="flex items-center justify-between mb-3">
        <h3 className="text-xs lg:text-sm font-semibold text-text-primary">{title}</h3>
        {state.last_check_at && (
          <span className="text-[10px] lg:text-xs text-text-secondary">
            Последняя проверка: {new Date(state.last_check_at).toLocaleString('ru-RU')}
          </span>
        )}
      </div>

      <div className="space-y-3">
        <div className="flex items-center justify-between">
          <span className="text-sm text-text-secondary">{enabled ? "Вкл" : "Выкл"}</span>
          <button
            onClick={() => setEnabled(!enabled)}
            className={cn(
              'relative w-10 h-5 rounded-full transition-colors',
              enabled ? 'bg-accent' : 'bg-border'
            )}
          >
            <span className={cn(
              'absolute top-0.5 w-4 h-4 rounded-full bg-white transition-transform',
              enabled ? 'left-5' : 'left-0.5'
            )} />
          </button>
        </div>

        {enabled && (
          <>
            <div className="flex items-center justify-between">
              <span className="text-sm text-text-secondary">Интервал проверки</span>
              <select
                value={interval}
                onChange={(e) => setInterval(e.target.value)}
                className="bg-background text-text-primary rounded px-2 py-1 text-sm border border-border focus:border-accent focus:outline-none"
              >
                {INTERVAL_OPTIONS.map((o) => (
                  <option key={o.value} value={o.value}>{o.label}</option>
                ))}
              </select>
            </div>

            <div className="flex items-center justify-between">
              <span className="text-sm text-text-secondary">Автоустановка</span>
              <button
                onClick={() => setAutoApply(!autoApply)}
                className={cn(
                  'relative w-10 h-5 rounded-full transition-colors',
                  autoApply ? 'bg-accent' : 'bg-border'
                )}
              >
                <span className={cn(
                  'absolute top-0.5 w-4 h-4 rounded-full bg-white transition-transform',
                  autoApply ? 'left-5' : 'left-0.5'
                )} />
              </button>
            </div>
          </>
        )}

        {state.last_check && (
          <div className="flex items-center gap-2 text-xs">
            {state.last_check.update_available ? (
              <span className="text-accent">
                Доступно: {state.last_check.latest_version}
              </span>
            ) : (
              <span className="text-success">
                Актуально ({state.last_check.current_version})
              </span>
            )}
          </div>
        )}

        {hasChanges && (
          <button
            onClick={handleSave}
            disabled={saving}
            className="px-3 py-1.5 text-sm rounded-lg bg-accent-strong text-accent-text hover:bg-accent-hover disabled:opacity-50 transition-colors"
          >
            {saving ? 'Сохранение…' : 'Сохранить'}
          </button>
        )}
      </div>
    </div>
  );
}


function VersionSelect({
  releases,
  selected,
  onSelect,
  loading,
  error,
  onRetry,
  currentVersion,
}: {
  releases: ReleaseInfo[];
  selected: ReleaseInfo | null;
  onSelect: (r: ReleaseInfo) => void;
  loading: boolean;
  error: string;
  onRetry: () => void;
  currentVersion: string;
}) {
  if (loading) {
    return <div className="text-sm text-text-secondary">Загрузка релизов…</div>;
  }
  if (error) {
    return (
      <div className="text-sm text-error">
        {error}{' '}
        <button onClick={onRetry} className="underline hover:text-error/80">
          Повторить
        </button>
      </div>
    );
  }
  if (releases.length === 0) {
    return <div className="text-sm text-text-secondary">Нет доступных версий</div>;
  }
  return (
    <select
      className="w-full bg-surface text-text-primary rounded px-3 py-1.5 text-sm border border-border focus:border-accent focus:outline-none"
      value={selected?.version || ''}
      onChange={(e) => {
        const r = releases.find((r) => r.version === e.target.value);
        if (r) onSelect(r);
      }}
    >
      <option value="" disabled>
        Выберите версию
      </option>
      {currentVersion && (
        <option value="__current__" disabled>
          {currentVersion} (текущая)
        </option>
      )}
      {releases.map((r) => (
        <option key={r.version} value={r.version}>
          {r.version}
          {r.prerelease ? ' \u26A0 pre-release' : ''}
          {r.is_downgrade ? ' \u2193 downgrade' : ''}
        </option>
      ))}
    </select>
  );
}

function ProgressSteps({ phase, currentStep }: { phase: string; currentStep: number }) {
  return (
    <div className="flex items-center mb-4">
      {PHASE_STEPS.map((step, i) => {
        const isActive = step === phase;
        const isCompleted = currentStep > i;
        const isFailed = phase === 'error' && currentStep === i;

        return (
          <div key={step} className="flex items-center flex-1 min-w-0">
            <div className="flex flex-col items-center flex-1 min-w-0">
              <div
                className={cn(
                  'w-8 h-8 rounded-full flex items-center justify-center text-xs border-2 transition-colors shrink-0',
                  isCompleted && 'bg-success/20 border-success text-success',
                  isActive && !isFailed && 'bg-accent/20 border-accent text-accent',
                  isFailed && 'bg-danger/20 border-danger text-danger',
                  !isCompleted && !isActive && !isFailed && 'border-border text-text-secondary'
                )}
              >
                {isCompleted ? (
                  <CheckCircle2 size={16} />
                ) : isActive && !isFailed ? (
                  <Loader2 size={16} className="animate-spin" />
                ) : isFailed ? (
                  <XCircle size={16} />
                ) : (
                  i + 1
                )}
              </div>
              <span className={cn(
                'text-[10px] mt-1.5 truncate max-w-full text-center px-0.5',
                isActive && 'text-accent font-medium',
                isCompleted && 'text-success',
                isFailed && 'text-danger',
                !isCompleted && !isActive && !isFailed && 'text-text-secondary'
              )}>
                {PHASE_LABELS[step]}
              </span>
            </div>
            {i < PHASE_STEPS.length - 1 && (
              <div className={cn(
                'h-0.5 w-full mx-1 shrink-0 rounded-full transition-colors',
                isCompleted ? 'bg-success' : 'bg-border'
              )} />
            )}
          </div>
        );
      })}
    </div>
  );
}

function UpdateLog({ log, defaultOpen }: { log: string[]; defaultOpen?: boolean }) {
  const logRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (logRef.current && defaultOpen) {
      logRef.current.scrollTop = logRef.current.scrollHeight;
    }
  }, [log, defaultOpen]);

  return (
    <details className="mt-3" open={defaultOpen}>
      <summary className="text-xs text-text-secondary cursor-pointer hover:text-text-primary">
        Журнал ({log.length} записей)
      </summary>
      <div
        ref={logRef}
        className="mt-2 max-h-56 overflow-y-auto bg-background rounded-md p-3 font-mono text-[11px] leading-relaxed space-y-px"
      >
        {log.map((line, i) => (
          <div key={i} className={getLogLineColor(line)}>{line}</div>
        ))}
      </div>
    </details>
  );
}

function ConfirmModal({
  release,
  onConfirm,
  onCancel,
}: {
  release: ReleaseInfo;
  onConfirm: () => void;
  onCancel: () => void;
}) {
  const warnings: string[] = [];
  if (release.prerelease) {
    warnings.push(`Это pre-release версия ${release.version}. Она может быть нестабильной.`);
  }
  if (release.is_downgrade) {
    warnings.push(`Вы собираетесь откатиться на более старую версию ${release.version}.`);
  }

  return (
    <div className="fixed inset-0 bg-scrim/60 flex items-center justify-center z-50">
      <div className="bg-surface rounded-lg p-6 max-w-md mx-4 border border-border">
        <h3 className="text-lg font-semibold text-text-primary mb-4">Подтверждение</h3>
        {warnings.map((w, i) => (
          <p key={i} className="text-warning text-sm mb-2">{w}</p>
        ))}
        <p className="text-text-secondary text-sm mt-4">Продолжить установку?</p>
        <div className="flex gap-3 mt-6 justify-end">
          <button
            onClick={onCancel}
            className="px-4 py-2 rounded bg-surface-hover text-text-primary hover:bg-border text-sm"
          >
            Отмена
          </button>
          <button
            onClick={onConfirm}
            className="px-4 py-2 rounded bg-warn/15 text-warn hover:bg-warn/25 text-sm"
          >
            Продолжить
          </button>
        </div>
      </div>
    </div>
  );
}

function updating(status?: UpdateStatus | null) {
  return !!status?.phase && !['idle', 'done', 'error'].includes(status.phase);
}

function useUpdateJob(path: string, enabled: boolean, onComplete: () => void) {
  const { pending, exclusive } = useActionLock();
  const [failure, setFailure] = useState('');
  const started = useRef(false);
  const completed = useRef(onComplete);
  completed.current = onComplete;
  const { data: status, error, refresh, refreshing, loading } = usePolling<UpdateStatus>(
    signal => panelApi.get<UpdateStatus>(path + '/status', signal),
    result => !result ? 5000 : updating(result) ? 1000 : 0,
    path, enabled,
  );
  useEffect(() => {
    if (!status) return;
    if (updating(status)) started.current = true;
    else if (started.current) {
      started.current = false;
      if (status.phase !== 'error') completed.current();
    }
  }, [status]);

  const busy = loading || pending || refreshing || updating(status);
  const apply = exclusive(async (version: string) => {
    if (!enabled || busy) return;
    setFailure('');
    try {
      await panelApi.post(path + '/apply', { version });
      started.current = true;
    } catch (e) {
      setFailure(e instanceof Error ? e.message : 'Не удалось начать обновление');
    }
    refresh();
  });
  return { status, apply, busy, error: failure || error?.message };
}

export function UpdatePage() {
  const panelUpdate = usePanelUpdate();
  const { enabled: mtproxylEnabled, toolsOnly } = useMtproxyl();
  const beginReleases = usePageRead();
  const beginPanelReleases = usePageRead();
  const beginAutoStatus = usePageRead();
  // Telemt update state
  const [currentVersion, setCurrentVersion] = useState('');

  // Panel update state
  const [panelCurrentVersion, setPanelCurrentVersion] = useState('');

  // Telemt releases
  const [releases, setReleases] = useState<ReleaseInfo[]>([]);
  const [selectedRelease, setSelectedRelease] = useState<ReleaseInfo | null>(null);
  const [releasesLoading, setReleasesLoading] = useState(false);
  const [releasesError, setReleasesError] = useState('');
  const [showConfirm, setShowConfirm] = useState(false);

  // Panel releases
  const [panelReleases, setPanelReleases] = useState<ReleaseInfo[]>([]);
  const [panelSelectedRelease, setPanelSelectedRelease] = useState<ReleaseInfo | null>(null);
  const [panelReleasesLoading, setPanelReleasesLoading] = useState(false);
  const [panelReleasesError, setPanelReleasesError] = useState('');
  const [panelShowConfirm, setPanelShowConfirm] = useState(false);

  // Auto-update state
  const [autoStatus, setAutoStatus] = useState<AutoUpdateStatus | null>(null);

  // Fetch auto-update status
  const fetchAutoStatus = async () => {
    const signal = beginAutoStatus();
    if (signal.aborted) return;
    try {
      const res = await panelApi.get<AutoUpdateStatus>('/auto-update/status', signal);
      if (signal.aborted) return;
      setAutoStatus(res);
    } catch {
      // Ignore - feature may not be available
    }
  };

  const [autoError, setAutoError] = useState('');

  const handleAutoUpdateConfig = async (component: 'panel' | 'telemt', cfg: AutoUpdateConfig) => {
    setAutoError('');
    try {
      const fallback: AutoUpdateConfig = { enabled: false, check_interval: '1h', auto_apply: false };
      const payload = {
        panel: component === 'panel' ? cfg : (autoStatus?.panel?.config || fallback),
        telemt: component === 'telemt' ? cfg : (autoStatus?.telemt?.config || fallback),
      };
      const res = await panelApi.put<AutoUpdateStatus>('/auto-update/config', payload);
      setAutoStatus(res);
    } catch (e: any) {
      setAutoError(e?.message || 'Не удалось сохранить настройки автообновления');
    }
  };


  // Fetch releases functions
  const fetchReleases = async () => {
    if (mtproxylEnabled) return;
    const signal = beginReleases();
    if (signal.aborted) return;
    setReleasesLoading(true);
    setReleasesError('');
    try {
      const res = await panelApi.get<ReleasesResult>('/update/releases', signal);
      if (signal.aborted) return;
      setCurrentVersion(res.current_version || '');
      setReleases(res.releases || []);
      const defaultRelease = (res.releases || []).find(r => !r.prerelease && !r.is_downgrade);
      setSelectedRelease(defaultRelease || null);
    } catch (e: any) {
      if (signal.aborted) return;
      setReleasesError(e.message || 'Ошибка загрузки релизов');
    } finally {
      if (!signal.aborted) setReleasesLoading(false);
    }
  };

  const fetchPanelReleases = async () => {
    const signal = beginPanelReleases();
    if (signal.aborted) return;
    setPanelReleasesLoading(true);
    setPanelReleasesError('');
    try {
      const res = await panelApi.get<ReleasesResult>('/panel/update/releases', signal);
      if (signal.aborted) return;
      setPanelCurrentVersion(res.current_version || '');
      setPanelReleases(res.releases || []);
      const defaultRelease = (res.releases || []).find(r => !r.prerelease && !r.is_downgrade);
      setPanelSelectedRelease(defaultRelease || null);
    } catch (e: any) {
      if (signal.aborted) return;
      setPanelReleasesError(e.message || 'Ошибка загрузки релизов');
    } finally {
      if (!signal.aborted) setPanelReleasesLoading(false);
    }
  };

  const { status, error, busy: isUpdating, apply } = useUpdateJob('/update', !mtproxylEnabled, fetchReleases);
  const { status: panelStatus, error: panelError, busy: isPanelUpdating, apply: applyPanel } =
    useUpdateJob('/panel/update', true, () => { void fetchPanelReleases(); panelUpdate.load(); });

  const doApply = () => {
    setShowConfirm(false);
    if (selectedRelease) void apply(selectedRelease.version);
  };
  const handleApply = () => {
    if (selectedRelease?.prerelease || selectedRelease?.is_downgrade) setShowConfirm(true);
    else doApply();
  };
  const doPanelApply = () => {
    setPanelShowConfirm(false);
    if (panelSelectedRelease) void applyPanel(panelSelectedRelease.version);
  };
  const handlePanelApply = () => {
    if (panelSelectedRelease?.prerelease || panelSelectedRelease?.is_downgrade) setPanelShowConfirm(true);
    else doPanelApply();
  };

  useEffect(() => {
    void fetchReleases();
    void fetchPanelReleases();
    void fetchAutoStatus();
  }, [mtproxylEnabled]);

  const currentStep = status ? PHASE_STEPS.indexOf(status.phase) : -1;
  const panelCurrentStep = panelStatus ? PHASE_STEPS.indexOf(panelStatus.phase) : -1;

  return (
    <div className="min-h-screen">
      <Header title="Обновление" onRefresh={() => { fetchReleases(); fetchPanelReleases(); }} />
      <div className="p-4 lg:p-6 space-y-4 lg:space-y-6 max-w-3xl">

        {/* MTProxyL сам обновляет себя, поэтому раздел живёт отдельно от
            автообновления панели и движка. */}
        <MtproxylUpdateCard />

        {/* Версия движка живёт отдельно от версии скрипта: их обновляют
            независимо, и путать их — терять час на «почему не изменилось». */}
        {!toolsOnly && <><EngineSwitchCard /><MtproxylEngineCard /></>}

        {/* Auto-update settings */}
        {autoStatus && (
          <div className="bg-surface rounded-lg p-4 lg:p-5 border border-border">
            <h2 className="text-xs lg:text-sm font-semibold text-text-primary mb-3 lg:mb-4">Автообновление</h2>
            {autoError && (
              <div role="alert" className="mb-3 rounded-lg border border-error/30 bg-error/10 px-3 py-2 text-sm text-error">
                {autoError}
              </div>
            )}
            <div className="grid grid-cols-1 md:grid-cols-2 gap-3 lg:gap-4">
              <AutoUpdateCard
                title="Panel"
                state={autoStatus.panel}
                onSave={(cfg) => handleAutoUpdateConfig('panel', cfg)}
              />
              {!mtproxylEnabled && (
                <AutoUpdateCard
                  title="Telemt"
                  state={autoStatus.telemt}
                  onSave={(cfg) => handleAutoUpdateConfig('telemt', cfg)}
                />
              )}
            </div>
          </div>
        )}

        {/* Panel Update Section */}
        <div className="bg-surface rounded-lg p-4 lg:p-5 border border-border">
          <div className="flex items-center justify-between mb-3 lg:mb-4">
            <h2 className="text-xs lg:text-sm font-semibold text-text-primary">Версия панели</h2>
            <button
              onClick={fetchPanelReleases}
              disabled={panelReleasesLoading || !!isPanelUpdating}
              className={cn(
                'flex items-center gap-1.5 lg:gap-2 px-2.5 lg:px-3 py-1.5 rounded-md text-xs font-medium transition-colors',
                'bg-accent/15 text-accent hover:bg-accent/25',
                'disabled:opacity-50 disabled:cursor-not-allowed'
              )}
            >
              <RefreshCw size={12} className={cn('lg:w-3.5 lg:h-3.5', panelReleasesLoading && 'animate-spin')} />
              <span className="hidden sm:inline">Обновить список</span>
              <span className="sm:hidden">Обновить</span>
            </button>
          </div>

          {panelError && <ErrorAlert message={panelError} />}

          <div className="space-y-3 lg:space-y-4">
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2 lg:gap-3">
              <MetricCard label="Текущая версия" value={panelCurrentVersion || '—'} />
              <div className="min-w-0 self-center text-xs leading-relaxed" role="status">
                {panelUpdate.loading ? <span className="text-text-muted">Проверка версии…</span>
                  : panelUpdate.error ? <span className="text-warn">Не удалось проверить версию <button className="underline" onClick={() => { void panelUpdate.load(); }}>Повторить</button></span>
                  : panelUpdate.info?.update_available ? <span className="inline-flex max-w-full rounded bg-accent/15 px-2 py-1 text-accent">Доступна {panelVersionLabel(panelUpdate.info.latest_version)}</span>
                  : panelUpdate.info && /^v?\d+\.\d+\.\d+$/.test(panelUpdate.info.current_version) ? <div className="flex items-center gap-2 text-xs lg:text-sm text-success">
                    <CheckCircle2 size={14} className="shrink-0 lg:w-4 lg:h-4" />
                    Установлена последняя версия панели
                  </div>
                  : <span className="text-text-muted">Сборка из исходников</span>}
              </div>
              <div className="min-w-0 flex items-center sm:col-span-2">
                <VersionSelect
                  releases={panelReleases}
                  selected={panelSelectedRelease}
                  onSelect={setPanelSelectedRelease}
                  loading={panelReleasesLoading}
                  error={panelReleasesError}
                  onRetry={fetchPanelReleases}
                  currentVersion={panelCurrentVersion}
                />
              </div>
            </div>

            {panelSelectedRelease && (
              <div className="bg-accent/10 border border-accent/30 rounded-md p-3 lg:p-4">
                <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3">
                  <div className="min-w-0">
                    <p className="text-xs lg:text-sm font-medium text-accent">
                      {panelSelectedRelease.name}
                    </p>
                    <p className="text-xs text-text-secondary mt-1">
                      Опубликовано {new Date(panelSelectedRelease.published_at).toLocaleDateString('ru-RU')}
                      {' · '}
                      <a
                        href={panelSelectedRelease.html_url}
                        target="_blank"
                        rel="noopener noreferrer"
                        className="text-accent hover:underline"
                      >
                        заметки о релизе
                      </a>
                    </p>
                  </div>
                  <button
                    onClick={handlePanelApply}
                    disabled={!panelSelectedRelease || !!isPanelUpdating}
                    className={cn(
                      'flex items-center justify-center gap-2 px-3 lg:px-4 py-2 rounded-md text-xs lg:text-sm font-medium transition-colors w-full sm:w-auto',
                      'bg-accent-strong text-accent-text hover:bg-accent-hover',
                      'disabled:opacity-50 disabled:cursor-not-allowed'
                    )}
                  >
                    <Download size={14} className="lg:w-4 lg:h-4" />
                    Обновить
                  </button>
                </div>

                {panelSelectedRelease.changelog && (
                  <details className="mt-3">
                    <summary className="text-xs text-text-secondary cursor-pointer hover:text-text-primary">
                      Список изменений
                    </summary>
                    <pre className="mt-2 text-xs text-text-secondary whitespace-pre-wrap bg-background rounded p-2 lg:p-3 max-h-48 overflow-y-auto">
                      {panelSelectedRelease.changelog}
                    </pre>
                  </details>
                )}
              </div>
            )}

            {!panelSelectedRelease && !panelReleasesLoading && panelReleases.length === 0 && !panelReleasesError && (
              <div className="flex items-center gap-2 text-xs lg:text-sm text-success">
                <CheckCircle2 size={14} className="lg:w-4 lg:h-4" />
                Установлена последняя версия
              </div>
            )}
          </div>
        </div>

        {/* Panel Update Progress */}
        {panelStatus && panelStatus.phase !== 'idle' && (
          <div className="bg-surface rounded-lg p-4 lg:p-5 border border-border">
            <h2 className="text-xs lg:text-sm font-semibold text-text-primary mb-3 lg:mb-4">Ход обновления Panel</h2>

            <ProgressSteps phase={panelStatus.phase} currentStep={panelCurrentStep} />

            {panelStatus.phase !== 'done' && panelStatus.message && (
              <p className="text-xs text-text-secondary bg-background rounded p-2.5">
                {panelStatus.message}
              </p>
            )}

            {panelStatus.phase === 'error' && panelStatus.error && (
              <div className="mt-3">
                <ErrorAlert message={panelStatus.error} />
              </div>
            )}

            {panelStatus.phase === 'done' && (
              <div className="flex items-center gap-2 text-xs lg:text-sm text-success mt-2">
                <CheckCircle2 size={14} className="lg:w-4 lg:h-4" />
                {panelStatus.message}
              </div>
            )}

            {panelStatus.log && panelStatus.log.length > 0 && (
              <UpdateLog log={panelStatus.log} defaultOpen={panelStatus.phase === 'error'} />
            )}
          </div>
        )}

        {/* Telemt Update Section */}
        {toolsOnly ? null : mtproxylEnabled ? (
          <div className="bg-surface rounded-lg p-4 lg:p-5 border border-border">
            <h2 className="text-xs lg:text-sm font-semibold text-text-primary mb-2">Версия Telemt</h2>
            <p className="text-sm text-text-secondary">
              Версией telemt управляет MTProxyL: карточка «Версия движка» выше или{' '}
              <code className="font-mono text-text-primary">mtproxyl engine</code>.
            </p>
          </div>
        ) : (
        <>
        {error && <ErrorAlert message={error} />}

        <div className="bg-surface rounded-lg p-4 lg:p-5 border border-border">
          <div className="flex items-center justify-between mb-3 lg:mb-4">
            <h2 className="text-xs lg:text-sm font-semibold text-text-primary">Версия Telemt</h2>
            <button
              onClick={fetchReleases}
              disabled={releasesLoading || !!isUpdating}
              className={cn(
                'flex items-center gap-1.5 lg:gap-2 px-2.5 lg:px-3 py-1.5 rounded-md text-xs font-medium transition-colors',
                'bg-accent/15 text-accent hover:bg-accent/25',
                'disabled:opacity-50 disabled:cursor-not-allowed'
              )}
            >
              <RefreshCw size={12} className={cn('lg:w-3.5 lg:h-3.5', releasesLoading && 'animate-spin')} />
              <span className="hidden sm:inline">Обновить список</span>
              <span className="sm:hidden">Обновить</span>
            </button>
          </div>

          <div className="space-y-3 lg:space-y-4">
            <div className="grid grid-cols-2 gap-2 lg:gap-3">
              <MetricCard label="Текущая версия" value={currentVersion || '—'} />
              <div className="flex items-center">
                <VersionSelect
                  releases={releases}
                  selected={selectedRelease}
                  onSelect={setSelectedRelease}
                  loading={releasesLoading}
                  error={releasesError}
                  onRetry={fetchReleases}
                  currentVersion={currentVersion}
                />
              </div>
            </div>

            {selectedRelease && (
              <div className="bg-accent/10 border border-accent/30 rounded-md p-3 lg:p-4">
                <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3">
                  <div className="min-w-0">
                    <p className="text-xs lg:text-sm font-medium text-accent">
                      {selectedRelease.name}
                    </p>
                    <p className="text-xs text-text-secondary mt-1">
                      Опубликовано {new Date(selectedRelease.published_at).toLocaleDateString('ru-RU')}
                      {' · '}
                      <a
                        href={selectedRelease.html_url}
                        target="_blank"
                        rel="noopener noreferrer"
                        className="text-accent hover:underline"
                      >
                        заметки о релизе
                      </a>
                    </p>
                  </div>
                  <button
                    onClick={handleApply}
                    disabled={!selectedRelease || !!isUpdating}
                    className={cn(
                      'flex items-center justify-center gap-2 px-3 lg:px-4 py-2 rounded-md text-xs lg:text-sm font-medium transition-colors w-full sm:w-auto',
                      'bg-accent-strong text-accent-text hover:bg-accent-hover',
                      'disabled:opacity-50 disabled:cursor-not-allowed'
                    )}
                  >
                    <Download size={14} className="lg:w-4 lg:h-4" />
                    Обновить
                  </button>
                </div>

                {selectedRelease.changelog && (
                  <details className="mt-3">
                    <summary className="text-xs text-text-secondary cursor-pointer hover:text-text-primary">
                      Список изменений
                    </summary>
                    <pre className="mt-2 text-xs text-text-secondary whitespace-pre-wrap bg-background rounded p-2 lg:p-3 max-h-48 overflow-y-auto">
                      {selectedRelease.changelog}
                    </pre>
                  </details>
                )}
              </div>
            )}

            {!selectedRelease && !releasesLoading && releases.length === 0 && !releasesError && (
              <div className="flex items-center gap-2 text-xs lg:text-sm text-success">
                <CheckCircle2 size={14} className="lg:w-4 lg:h-4" />
                Установлена последняя версия
              </div>
            )}
          </div>
        </div>

        {/* Update Progress */}
        {status && status.phase !== 'idle' && (
          <div className="bg-surface rounded-lg p-4 lg:p-5 border border-border">
            <h2 className="text-xs lg:text-sm font-semibold text-text-primary mb-3 lg:mb-4">Ход обновления Telemt</h2>

            <ProgressSteps phase={status.phase} currentStep={currentStep} />

            {status.phase !== 'done' && status.message && (
              <p className="text-xs text-text-secondary bg-background rounded p-2.5">
                {status.message}
              </p>
            )}

            {status.phase === 'error' && status.error && (
              <div className="mt-3">
                <ErrorAlert message={status.error} />
              </div>
            )}

            {status.phase === 'done' && (
              <div className="flex items-center gap-2 text-xs lg:text-sm text-success mt-2">
                <CheckCircle2 size={14} className="lg:w-4 lg:h-4" />
                {status.message}
              </div>
            )}

            {status.log && status.log.length > 0 && (
              <UpdateLog log={status.log} defaultOpen={status.phase === 'error'} />
            )}
          </div>
        )}

        {showConfirm && selectedRelease && (
          <ConfirmModal
            release={selectedRelease}
            onConfirm={doApply}
            onCancel={() => setShowConfirm(false)}
          />
        )}
        </>
        )}

        {/* Confirm Modals */}
        {panelShowConfirm && panelSelectedRelease && (
          <ConfirmModal
            release={panelSelectedRelease}
            onConfirm={doPanelApply}
            onCancel={() => setPanelShowConfirm(false)}
          />
        )}
      </div>
    </div>
  );
}
