import { useEffect, useState } from 'react';
import { Save } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { mtproxylPanelAccessApi, type PanelAccessInfo } from '@/lib/api';
import { useConfirm } from '@/hooks/useConfirm';

const REDIRECT_MS = 3500;

export function PanelAccessCard({ onError, onNotice }: {
  onError: (msg: string) => void;
  onNotice: (msg: string) => void;
}) {
  const { enabled } = useMtproxyl();
  const [info, setInfo] = useState<PanelAccessInfo | null>(null);
  const [port, setPort] = useState('');
  const [basePath, setBasePath] = useState('');
  const [username, setUsername] = useState('');
  const [password, setPassword] = useState('');
  const [passwordConfirm, setPasswordConfirm] = useState('');
  const confirm = useConfirm();
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    if (!enabled) return;
    mtproxylPanelAccessApi.get()
      .then((res) => {
        if (!res.installed) return;
        setInfo(res);
        setPort(String(res.port || ''));
        setBasePath(res.base_path || '/');
        setUsername(res.username || '');
      })
      .catch(() => setInfo(null));
  }, [enabled]);

  if (!enabled || !info) return null;

  const portValid = /^\d+$/.test(port) && Number(port) >= 1 && Number(port) <= 65535;
  const normPath = basePath.trim() === '' || basePath.trim() === '/' || basePath.trim() === '-'
    ? ''
    : (basePath.trim().startsWith('/') ? basePath.trim() : `/${basePath.trim()}`).replace(/\/+$/, '');
  const pathValid = (normPath === '' && !info.selfmask_enabled)
    || (/^\/[A-Za-z0-9._/-]{1,128}$/.test(normPath) && !normPath.includes('..') && !normPath.includes('//'));
  const userValid = /^[A-Za-z0-9._-]{1,64}$/.test(username.trim());
  const passwordValid = password.length >= 6 && password.length <= 256 && password === passwordConfirm;

  const runUpdate = async (
    payload: Parameters<typeof mtproxylPanelAccessApi.update>[0],
    doneMessage: string,
    targetUrl?: string,
  ) => {
    const guarded = info.guarded && (payload.action === 'port' || payload.action === 'path');
    if (guarded && !await confirm({
      title: 'Сменить адрес панели',
      message: 'Панель перезапустится. В течение 120 секунд войдите по новому адресу и подтвердите доступ в журнале изменений. Иначе вернётся прежний адрес.',
      confirmLabel: 'Применить и перезапустить',
      variant: 'default',
    })) return;
    if (guarded) {
      payload.guarded = true;
      targetUrl = new URL('changes', targetUrl || buildNextUrl(null, info.base_path)).toString();
      doneMessage = 'Откройте журнал изменений по новому адресу и подтвердите доступ за 120 секунд.';
    }
    setSaving(true);
    try {
      await mtproxylPanelAccessApi.update(payload);
      onNotice(doneMessage);
      window.setTimeout(() => {
        if (targetUrl) {
          window.location.href = targetUrl;
        } else {
          window.location.reload();
        }
      }, REDIRECT_MS);
    } catch (e) {
      onError(e instanceof Error ? e.message : 'Не удалось применить настройку панели');
      setSaving(false);
    }
  };

  const buildNextUrl = (nextPort: number | null, nextPath: string) => {
    const loc = new URL(window.location.href);
    if (nextPort && !info.selfmask_enabled) {
      loc.port = String(nextPort);
    }
    loc.pathname = nextPath ? `${nextPath}/` : '/';
    loc.search = '';
    loc.hash = '';
    return loc.toString();
  };

  return (
    <Card>
      <CardHeader>
        <CardTitle>Доступ к панели</CardTitle>
      </CardHeader>
      <CardContent className="space-y-4">
        <p className="text-sm text-text-secondary">
          Порт, директория (base_path), логин и пароль самой веб-панели. После каждого изменения
          панель перезапустится.
          {info.guarded && ' Для нового порта или пути подтвердите доступ в журнале изменений за 120 секунд, иначе прежний адрес вернётся автоматически.'}
          {info.selfmask_enabled
            ? ' Включён общий путь через Selfmask / WEB: порт относится к локальному backend (127.0.0.1), nginx обновляется автоматически.'
            : ''}
        </p>

        <div className="flex flex-wrap items-end gap-2">
          <div className="space-y-1">
            <Label htmlFor="panel-port">Порт панели ({info.listen})</Label>
            <Input
              id="panel-port"
              inputMode="numeric"
              value={port}
              onChange={(e) => setPort(e.target.value.trim())}
              className="w-36"
            />
          </div>
          <Button
            disabled={saving || !portValid || Number(port) === info.port}
            onClick={() => {
              const p = Number(port);
              const nextUrl = info.selfmask_enabled ? undefined : buildNextUrl(p, info.base_path);
              void runUpdate(
                { action: 'port', port: p },
                nextUrl
                  ? `Порт изменён на ${p}. Панель перезапускается — переход на ${nextUrl}`
                  : `Локальный порт панели изменён на ${p}. Панель перезапускается…`,
                nextUrl,
              );
            }}
          >
            <Save size={14} className="mr-2" />
            Сменить порт
          </Button>
        </div>

        <div className="flex flex-wrap items-end gap-2 border-t border-border pt-3">
          <div className="space-y-1 min-w-0 flex-1 max-w-md">
            <Label htmlFor="panel-base-path">Директория (путь панели)</Label>
            <Input
              id="panel-base-path"
              value={basePath}
              placeholder="/panel или /"
              onChange={(e) => setBasePath(e.target.value)}
            />
          </div>
          <Button
            disabled={saving || !pathValid || normPath === info.base_path}
            onClick={() => {
              const nextUrl = buildNextUrl(null, normPath);
              void runUpdate(
                { action: 'path', base_path: normPath || '-' },
                `Путь изменён на ${normPath || '/'}. Панель перезапускается — переход на ${nextUrl}`,
                nextUrl,
              );
            }}
          >
            <Save size={14} className="mr-2" />
            Сменить путь
          </Button>
        </div>

        <div className="flex flex-wrap items-end gap-2 border-t border-border pt-3">
          <div className="space-y-1 min-w-0 flex-1 max-w-md">
            <Label htmlFor="panel-username">Логин администратора</Label>
            <Input
              id="panel-username"
              value={username}
              autoComplete="username"
              onChange={(e) => setUsername(e.target.value)}
            />
          </div>
          <Button
            disabled={saving || !userValid || username.trim() === info.username}
            onClick={() =>
              void runUpdate(
                { action: 'user', username: username.trim() },
                'Логин изменён. Панель перезапускается — потребуется повторный вход.',
              )
            }
          >
            <Save size={14} className="mr-2" />
            Сменить логин
          </Button>
        </div>

        <div className="space-y-2 border-t border-border pt-3">
          <div className="grid gap-3 sm:grid-cols-2">
            <div className="space-y-1">
              <Label htmlFor="panel-password">Новый пароль (от 6 символов)</Label>
              <Input
                id="panel-password"
                type="password"
                autoComplete="new-password"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
              />
            </div>
            <div className="space-y-1">
              <Label htmlFor="panel-password-confirm">Повторите пароль</Label>
              <Input
                id="panel-password-confirm"
                type="password"
                autoComplete="new-password"
                value={passwordConfirm}
                onChange={(e) => setPasswordConfirm(e.target.value)}
              />
            </div>
          </div>
          {password && passwordConfirm && password !== passwordConfirm && (
            <p className="text-xs text-danger">Пароли не совпадают.</p>
          )}
          <Button
            disabled={saving || !passwordValid}
            onClick={() =>
              void runUpdate(
                { action: 'password', password },
                'Пароль изменён. Панель перезапускается — войдите с новым паролем.',
              )
            }
          >
            <Save size={14} className="mr-2" />
            Сменить пароль
          </Button>
        </div>
      </CardContent>
    </Card>
  );
}
