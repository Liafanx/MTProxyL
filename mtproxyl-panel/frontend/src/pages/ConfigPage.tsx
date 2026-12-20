import { useCallback, useState, useEffect } from 'react';
import { Settings, Save, RotateCw, X, Info, AlertTriangle } from 'lucide-react';
import { Link } from 'react-router-dom';
import { useActionLock, usePageRead } from '@/hooks/usePageRequests';
import { ConfirmDialog } from '@/components/ConfirmDialog';
import { ErrorAlert } from '@/components/ErrorAlert';
import { Button } from '@/components/ui/button';
import { ApiError, panelApi } from '@/lib/api';
import { QuickSettingsTab } from '@/components/config/QuickSettingsTab';
import { AdvancedEditorTab } from '@/components/config/AdvancedEditorTab';
import { useMtproxyl } from '@/hooks/useMtproxyl';

type Tab = 'quick' | 'advanced';

interface ConfigData {
  content: string;
  path: string;
  hash: string;
  mode: 'api' | 'file';
  /** "reanimator" — файловый режим навязан текущим режимом MTProxyL. */
  mode_reason?: string;
}

export function ConfigPage() {
  const [activeTab, setActiveTab] = useState<Tab>('quick');
  const [loading, setLoading] = useState(true);
  const {pending: saving, exclusive} = useActionLock();
  const beginRead = usePageRead();
  const [confirm, setConfirm] = useState<'reload' | 'discard' | 'restart' | null>(null);
  const [conflict, setConflict] = useState(false);
  const [notice, setNotice] = useState('');
  const [error, setError] = useState<string | null>(null);

  const [originalContent, setOriginalContent] = useState('');
  const [currentContent, setCurrentContent] = useState('');
  const [configPath, setConfigPath] = useState('');
  const hasChanges = currentContent !== originalContent;
  const [mode, setMode] = useState<'api' | 'file'>('api');
  const [modeReason, setModeReason] = useState<string | undefined>();
  const [configHash, setConfigHash] = useState('');

  // В режиме manager конфигом движка владеет MTProxyL: он пересобирает
  // config.toml из своих настроек и экспертных правок. Правка здесь переживёт
  // только до ближайшей пересборки, поэтому об этом надо сказать прямо.
  const { enabled: mtproxylEnabled, mode: mtproxylMode } = useMtproxyl();
  const configOwnedByMtproxyl = mtproxylEnabled && mtproxylMode === 'manager';

  const loadConfig = useCallback(async () => {
    const signal = beginRead();
    try {
      setLoading(true);
      setError(null);
      const data = await panelApi.get<ConfigData>('/telemt/config/raw', signal);
      if (signal.aborted) return;
      setOriginalContent(data.content);
      setCurrentContent(data.content);
      setConfigPath(data.path);
      setMode(data.mode ?? 'file');
      setModeReason(data.mode_reason);
      setConfigHash(data.hash ?? '');
      setConflict(false);
      setNotice('');
    } catch (err) {
      if (!signal.aborted) setError(err instanceof Error ? err.message : 'Не удалось загрузить конфиг');
    } finally {
      if (!signal.aborted) setLoading(false);
    }
  }, [beginRead]);

  useEffect(() => { void loadConfig(); }, [loadConfig]);

  useEffect(() => {
    if (!hasChanges) return;
    const warn = (e: BeforeUnloadEvent) => { e.preventDefault(); e.returnValue = ''; };
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [hasChanges]);

  const handleSave = exclusive(async (restart: boolean) => {
    if (!hasChanges || configOwnedByMtproxyl || conflict) return;
    setError(null);
    setNotice('');
    try {
      const result = await panelApi.post<{ new_hash?: string; restart_required?: boolean }>(
        '/telemt/config/save', { content: currentContent, hash: configHash, restart },
      );
      setOriginalContent(currentContent);
      if (result?.new_hash) setConfigHash(result.new_hash);
      setNotice(restart || result?.restart_required ? 'Конфиг сохранён, Telemt перезапускается…' : 'Конфиг сохранён');
    } catch (err) {
      if (err instanceof ApiError && err.code === 'revision_conflict') {
        setConflict(true);
        setError('Конфиг изменился на сервере. Скопируйте свои правки из редактора перед загрузкой новой версии.');
        return;
      }
      setError(err instanceof Error ? err.message : 'Не удалось сохранить конфиг');
    }
  });

  const handleContentChange = (content: string) => {
    if (configOwnedByMtproxyl || saving) return;
    setNotice('');
    setCurrentContent(content);
  };

  if (loading || (error && !configPath && !currentContent)) {
    return (
      <div className="space-y-4 p-4 lg:p-6">
        <h1>Конфигурация Telemt</h1>
        {loading ? <p role="status">Загрузка конфигурации…</p> : <ErrorAlert message={error!} onRetry={loadConfig} />}
      </div>
    );
  }

  return (
    <div className="flex min-h-[85dvh] flex-col">
      {configOwnedByMtproxyl && (
        <div className="px-4 py-3 bg-warning/10 border-b border-warning/30 text-sm flex items-start gap-2">
          <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5 text-warning" />
          <div className="space-y-1 text-text-secondary">
            <p className="text-text-primary">
              В режиме Manager сохранение отсюда недоступно — только просмотр.
            </p>
            <p>
              MTProxyL собирает <code>config.toml</code> заново. Порт, домен и маскировку меняйте в{' '}
              <Link to="/proxy-settings" className="text-accent hover:underline">
                настройках прокси
              </Link>
              , остальное — через{' '}
              <Link to="/expert" className="text-accent hover:underline">
                экспертные параметры
              </Link>{' '}
              или возьмите конфиг под себя целиком в{' '}
              <Link to="/superexpert" className="text-accent hover:underline">
                супер эксперте
              </Link>
              .
            </p>
          </div>
        </div>
      )}
      {mode === 'file' && modeReason === 'reanimator' && (
        <div className="px-4 py-3 bg-surface border-b border-border text-sm flex items-start gap-2">
          <Info className="w-4 h-4 shrink-0 mt-0.5 text-text-secondary" />
          <div className="text-text-secondary">
            Режим реаниматора: правится файл цели как есть. В конфиг попадёт только то, что
            вы здесь напишете — заводские значения движка не подставляются и от обновлений
            telemt не отвязываются.
          </div>
        </div>
      )}
      {mode === 'api' && (
        <div className="px-4 py-3 bg-accent/10 border-b border-accent/20 text-sm flex items-start gap-2">
          <Info className="w-4 h-4 shrink-0 mt-0.5 text-accent" />
          <div className="space-y-1 text-text-secondary">
            <p className="text-text-primary">
              Значения читаются через API движка — показаны все, включая заводские.
            </p>
            <p>
              Панель отправляет изменённые разделы. Для прямого редактирования файла задайте{' '}
              <code>config_edit_mode = "file"</code> в конфиге панели.
            </p>
          </div>
        </div>
      )}
      {/* Header */}
      <div className="flex flex-col gap-3 p-4 border-b border-border xl:flex-row xl:items-center xl:justify-between">
        <div className="flex items-center gap-3 min-w-0">
          <Settings className="w-5 h-5 text-primary shrink-0" />
          <div className="min-w-0">
            <h1 className="text-lg font-semibold text-text-primary">Конфигурация Telemt</h1>
            <p className="text-sm text-text-secondary wrap-anywhere">{configPath}</p>
          </div>
        </div>

        <div className="flex flex-wrap items-center gap-2 shrink-0">
          {hasChanges && (
            <button
              onClick={() => setConfirm('discard')}
              disabled={saving}
              className="min-h-10 px-3 py-1.5 text-sm rounded-lg border border-border hover:bg-surface-hover transition-colors flex items-center gap-2"
            >
              <X className="w-4 h-4" />
              Отменить
            </button>
          )}

          <button
            onClick={() => handleSave(false)}
            disabled={!hasChanges || saving || configOwnedByMtproxyl || conflict}
            className="min-h-10 px-3 py-1.5 text-sm rounded-lg bg-accent-strong text-accent-text hover:bg-accent-hover disabled:opacity-50 disabled:cursor-not-allowed transition-colors flex items-center gap-2"
          >
            <Save className="w-4 h-4" />
            {saving ? 'Сохранение…' : 'Сохранить'}
          </button>

          <button
            onClick={() => setConfirm('restart')}
            disabled={!hasChanges || saving || configOwnedByMtproxyl || conflict}
            className="min-h-10 px-3 py-1.5 text-sm rounded-lg bg-warn/15 text-warn hover:bg-warn/25 disabled:opacity-50 disabled:cursor-not-allowed transition-colors flex items-center gap-2"
          >
            <RotateCw className="w-4 h-4" />
            {saving ? 'Сохранение…' : 'Сохранить и перезапустить'}
          </button>
        </div>
      </div>

      {notice && <p role="status" className="p-4 text-sm text-ok">{notice}</p>}
      {(error || conflict) && (
        <div className="space-y-2 p-4">
          <ErrorAlert message={error || 'Загрузите текущую версию с сервера'} />
          {conflict && <Button variant="outline" onClick={() => setConfirm('reload')}>Загрузить с сервера</Button>}
        </div>
      )}
      <ConfirmDialog
        open={confirm !== null}
        onClose={() => setConfirm(null)}
        title={confirm === 'restart' ? 'Перезапустить Telemt?' : 'Отменить правки?'}
        message={confirm === 'restart'
          ? 'Конфиг будет сохранён. Активные соединения прервутся на время перезапуска.'
          : 'Несохранённые изменения будут потеряны.'}
        confirmLabel={confirm === 'restart' ? 'Перезапустить' : confirm === 'reload' ? 'Загрузить' : 'Отменить правки'}
        loadingLabel="Выполняется…"
        onConfirm={async () => {
          setConfirm(null);
          if (confirm === 'restart') await handleSave(true);
          else if (confirm === 'reload' || conflict) await loadConfig();
          else {
            setCurrentContent(originalContent);
            setError(null);
          }
        }}
      />
      {/* Tabs */}
      <div className="flex border-b border-border">
        <button
          onClick={() => setActiveTab('quick')}
          className={`px-4 py-2 text-sm font-medium transition-colors ${
            activeTab === 'quick'
              ? 'text-primary border-b-2 border-primary'
              : 'text-text-secondary hover:text-text-primary'
          }`}
        >
          Быстрые настройки
        </button>
        <button
          onClick={() => setActiveTab('advanced')}
          className={`px-4 py-2 text-sm font-medium transition-colors ${
            activeTab === 'advanced'
              ? 'text-primary border-b-2 border-primary'
              : 'text-text-secondary hover:text-text-primary'
          }`}
        >
          Редактор конфига
        </button>
      </div>

      {/* Content */}
      <div className="flex-1 overflow-auto">
        {activeTab === 'quick' ? (
          <QuickSettingsTab
            readOnly={configOwnedByMtproxyl || saving}
            content={currentContent}
            onChange={handleContentChange}
            mode={mode}
          />
        ) : (
          <AdvancedEditorTab
            onSave={() => handleSave(false)}
            readOnly={configOwnedByMtproxyl || saving}
            content={currentContent}
            onChange={handleContentChange}
          />
        )}
      </div>

      {hasChanges && (
        <div className="px-4 py-2 bg-warn/10 border-t border-warn/20 text-sm text-warn">
          Есть несохранённые изменения
        </div>
      )}
    </div>
  );
}
