import { useCallback, useEffect, useRef, useState } from 'react';
import { Download, RotateCcw } from 'lucide-react';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Input } from '@/components/ui/input';
import { Button } from '@/components/ui/button';
import { ErrorAlert } from '@/components/ErrorAlert';
import { OperationProgress } from '@/components/OperationProgress';
import { Dialog, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { mtproxylApi, type MtproxylBackup, type BackupCheck } from '@/lib/api';
import { useManagerOnly, useMtproxylOperation } from '@/hooks/useMtproxyl';
import { formatBytes } from '@/lib/utils';
import { ManagerOnlyNotice } from '@/components/ManagerOnlyNotice';

function formatDate(unixSeconds: number): string {
  if (!unixSeconds) return '—';
  return new Date(unixSeconds * 1000).toLocaleString('ru-RU');
}

const labels: Record<string, string> = {
  all: 'Вся конфигурация',
  users: 'Пользователи и лимиты',
  upstreams: 'Маршруты',
  availability: 'История доступности',
};

export function BackupsPage() {
  const [backups, setBackups] = useState<MtproxylBackup[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [creating, setCreating] = useState(false);
  const [restoreTarget, setRestoreTarget] = useState<MtproxylBackup | null>(null);

  const { allowed, loading: modeLoading } = useManagerOnly();

  const load = useCallback(async () => {
    // В реаниматоре MTProxyL отклонит команду — не дёргаем её вовсе.
    if (!allowed) {
      setLoading(false);
      return;
    }
    setLoading(true);
    try {
      setBackups(await mtproxylApi.backups());
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось получить список бэкапов');
    } finally {
      setLoading(false);
    }
  }, [allowed]);

  const { operation, start, dismiss, running } = useMtproxylOperation(load, ['backup:']);

  useEffect(() => {
    void load();
  }, [load]);

  const [protect, setProtect] = useState(false);
  const [password, setPassword] = useState('');
  const [repeat, setRepeat] = useState('');
  const [part, setPart] = useState('all');
  const [check, setCheck] = useState<BackupCheck>();
  const [checkError, setCheckError] = useState('');
  const [checking, setChecking] = useState(false);
  const [starting, setStarting] = useState(false);
  const request = useRef<AbortController | null>(null);
  const busy = starting || creating || running;
  const encrypted = restoreTarget?.name.endsWith('.enc');

  const close = useCallback(() => {
    request.current?.abort();
    request.current = null;
    setProtect(false);
    setPassword('');
    setRepeat('');
    setPart('all');
    setRestoreTarget(null);
    setCheck(undefined);
    setChecking(false);
    setCheckError('');
  }, []);

  useEffect(() => {
    if (!allowed) close();
    return () => request.current?.abort();
  }, [allowed, close]);

  const createBackup = async () => {
    if (busy) return;
    setCreating(true);
    try {
      await mtproxylApi.createBackup(protect ? password : '');
      close();
      await load();
    } catch (e) {
      const message = e instanceof Error ? e.message : 'Не удалось создать бэкап';
      if (protect) setCheckError(message);
      else setError(message);
    } finally {
      setCreating(false);
    }
  };

  const verify = async (target: MtproxylBackup) => {
    if (request.current) return;
    const controller = new AbortController();
    request.current = controller;
    setChecking(true);
    setCheckError('');
    try {
      const result = await mtproxylApi.verifyBackup(target.name, controller.signal, password);
      if (!controller.signal.aborted) setCheck(result);
    } catch (e) {
      if (!controller.signal.aborted) setCheckError(e instanceof Error ? e.message : 'Ошибка проверки архива');
    } finally {
      if (request.current === controller) {
        request.current = null;
        setChecking(false);
      }
    }
  };

  const confirmRestore = async () => {
    if (!restoreTarget || !check || busy || !allowed) return;
    setStarting(true);
    try {
      start(await mtproxylApi.restoreBackup(restoreTarget.name, part, check.digest, password));
      close();
      setError(null);
    } catch (e) {
      setCheckError(e instanceof Error ? e.message : 'Не удалось запустить восстановление');
    } finally {
      setStarting(false);
    }
  };

  return (
    <div className="p-4 lg:p-6 space-y-4">
      <div className="flex items-start justify-between gap-4 flex-wrap">
        <div>
          <h1 className="text-xl font-semibold text-text-primary">Бэкапы</h1>
          <p className="text-sm text-text-secondary mt-1">
            Настройки MTProxyL: секреты, апстримы, правила NFT и экспертные параметры.
            Конфиг движка в архив не входит — он генерируется заново при восстановлении.
          </p>
        </div>
        {allowed && (
          <div className="flex flex-wrap gap-2">
            <Button disabled={busy} variant="outline" onClick={() => setProtect(true)}>Создать с паролем</Button>
            <Button onClick={createBackup} disabled={busy}>
              {creating ? 'Создание…' : 'Создать бэкап'}
            </Button>
          </div>
        )}
      </div>

      {!modeLoading && !allowed && <ManagerOnlyNotice feature="Бэкапы" />}

      {allowed && (
        <>
      {error && <ErrorAlert message={error} onRetry={load} />}
      <OperationProgress operation={operation} onDismiss={dismiss} />

      <Card>
        <CardHeader>
          <CardTitle>Доступные бэкапы</CardTitle>
        </CardHeader>
        <CardContent>
          {loading && backups.length === 0 ? (
            <div className="text-sm text-text-secondary">Загрузка…</div>
          ) : backups.length === 0 ? (
            <div className="text-sm text-text-secondary">Бэкапов пока нет</div>
          ) : (
            <ul className="divide-y divide-border">
              {backups.map(b => (
                <li key={b.name} className="py-4 flex flex-wrap items-center justify-between gap-3">
                  <div className="min-w-0">
                    <div className="font-mono text-sm break-all">{b.name}</div>
                    <div className="text-xs text-text-secondary mt-1">
                      {formatDate(b.mtime)} · {formatBytes(b.size)}{b.name.endsWith('.enc') && ' · С паролем'}
                    </div>
                  </div>
                  <div className="flex flex-wrap gap-2 items-center">
                    <a href={mtproxylApi.downloadUrl(b.name)} className="inline-flex items-center gap-1.5 px-3 h-9 text-xs rounded-md border border-border hover:bg-surface-hover">
                      <Download size={14} />Скачать
                    </a>
                    <Button size="sm" variant="outline" disabled={busy} onClick={() => {
                      setRestoreTarget(b);
                      if (!b.name.endsWith('.enc')) void verify(b);
                    }}>
                      <RotateCcw size={14} className="mr-1.5" />Проверить и восстановить
                    </Button>
                  </div>
                </li>
              ))}
            </ul>
          )}
        </CardContent>
      </Card>
        </>
      )}

      <Dialog open={allowed && (protect || !!restoreTarget)} onClose={() => { if (!creating && !starting) close(); }}>
        <DialogContent className="lg:w-[32rem] lg:max-w-lg">
          <DialogHeader>
            <DialogTitle>{protect ? 'Создать бэкап с паролем' : 'Проверка перед восстановлением'}</DialogTitle>
          </DialogHeader>
          <div className="space-y-3 text-sm text-text-secondary">
            {restoreTarget && <p className="font-mono break-all">{restoreTarget.name}</p>}
            {protect && <p>Сохраните пароль отдельно. Без него восстановить копию не получится.</p>}
            {(protect || encrypted) && !check && (
              <label className="block">Пароль архива
                <Input type="password" autoComplete={protect ? 'new-password' : 'off'} disabled={checking || creating}
                  value={password} onChange={e => setPassword(e.target.value)} />
              </label>
            )}
            {protect && <>
              <label className="block">Повторите пароль
                <Input type="password" autoComplete="new-password" value={repeat} disabled={creating} onChange={e => setRepeat(e.target.value)} />
              </label>
              <p>{repeat && repeat !== password ? 'Пароли не совпадают.' : 'Минимум 8 символов.'}</p>
            </>}
            {checking && <p role="status">Проверяем архив без применения…</p>}
            {checkError && <ErrorAlert message={checkError} />}
            {check && <>
              <p role="status" className="text-success">Архив читается. Файлов — {check.files}.</p>
              <p>Пользователи — {check.users ?? 'нет файла'}, маршруты — {check.upstreams ?? 'нет файла'}.</p>
              {check.external && <p className="text-warning">Внешний сертификат и ключ потребуются отдельно.</p>}
              <details>
                <summary className="cursor-pointer">Отличия настроек — {check.changes.length}</summary>
                <div className="max-h-32 overflow-auto font-mono text-xs mt-2">
                  {check.changes.map(k => <div key={k}>{k}{check.missing?.includes(k) && ' · нет в копии'}</div>)}
                </div>
              </details>
              {check.members && <details>
                <summary className="cursor-pointer">Основные файлы в копии</summary>
                <div className="max-h-32 overflow-auto font-mono text-xs mt-2">
                  {check.members.map(k => <div key={k}>{k}</div>)}
                </div>
              </details>}
              <label className="block text-text-primary">Что восстановить
                <select className="block w-full mt-1 bg-surface-2 border border-border rounded-lg px-3 py-2"
                  value={part} disabled={starting} onChange={e => setPart(e.target.value)}>
                  {['all', ...(check.digest ? check.parts || [] : [])].filter(k => labels[k]).map(k =>
                    <option key={k} value={k}>{labels[k]}</option>)}
                </select>
              </label>
              <p className="text-warning">{part === 'all' ? 'Файлы из архива заменят текущую конфигурацию. Возможен перезапуск прокси.'
                : `Раздел «${labels[part]}» будет заменён целиком. Остальные настройки сохранятся.`}</p>
              <p>Перед заменой MTProxyL сохранит текущую конфигурацию в отдельный бэкап без пароля.</p>
            </>}
          </div>
          <DialogFooter>
            <Button variant="outline" disabled={creating || starting} onClick={close}>Отмена</Button>
            {protect ? <Button disabled={busy || Array.from(password).length < 8 || password !== repeat} onClick={createBackup}>
              {creating ? 'Создание…' : 'Зашифровать'}
            </Button> : check ? <Button variant="danger" disabled={busy} onClick={confirmRestore}>
              {starting ? 'Запуск…' : 'Восстановить'}
            </Button> : <Button disabled={checking || (encrypted && !password)} onClick={() => restoreTarget && verify(restoreTarget)}>
              Проверить архив
            </Button>}
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
