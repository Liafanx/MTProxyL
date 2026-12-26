import { useEffect, useRef, useState } from 'react';
import { RefreshCw } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { ErrorAlert } from '@/components/ErrorAlert';
import { changesApi, type Changes } from '@/lib/api';
import { useConfirm } from '@/hooks/useConfirm';

const sources: Record<string,string> = {
  panel:'Панель', cli:'CLI', menu:'Меню', bot:'Telegram', api:'API', timer:'Таймер',
};
const labels: Record<string,string> = {
  settings:'Настройки', port:'Порт прокси', domain:'Домен', engine:'Движок', mode:'Режим работы',
  upstream:'Маршруты', panel:'Доступ к панели', secret:'Пользователи', restore:'Восстановление',
  web:'WEB Proxy', selfmask:'Selfmask', nft:'Лимитер', zapret2:'Zapret2', expert:'Эксперт',
};
const statuses: Record<string,string> = {
  ok:'Сохранено', error:'Ошибка', rollback:'Выполнен откат', confirmed:'Доступ подтверждён',
  pending:'Запрошено подтверждение', conflict:'Конфликт изменений', failed:'Ошибка отката',
};

export default function ChangesPage() {
  const [data,setData] = useState<Changes>();
  const [busy,setBusy] = useState(false);
  const [error,setError] = useState('');
  const confirm = useConfirm();
  const [notice,setNotice] = useState('');
  const [source,setSource] = useState('');
  const [problems,setProblems] = useState(false);
  const request = useRef<AbortController | null>(null);
  const pending = data?.pending;
  const [now,setNow] = useState(Date.now);
  const remaining = pending ? Math.max(0, pending.deadline - Math.floor(now/1000)) : 0;

  async function load(action?: 'confirm' | 'undo') {
    if (request.current) return;
    if (action === 'undo' && !await confirm({
      title: 'Вернуть прежний адрес панели',
      message: 'Вернуть прежний адрес и перезапустить панель?',
      confirmLabel: 'Вернуть адрес',
      variant: 'danger',
    })) return;
    const c = new AbortController();
    request.current = c;
    setBusy(true);
    setError('');
    try {
      if (action && pending) {
        await changesApi.resolve(action,pending.id);
        if (c.signal.aborted) return;
        setNotice(action === 'confirm' ? 'Новый адрес подтверждён.' : 'Перейдите по прежнему адресу панели.');
        setData({...data, pending:null});
        if (action === 'undo') return;
      }
      const result = await changesApi.list(c.signal);
      if (!c.signal.aborted) { setData(result); setNow(Date.now()); }
    } catch (e) {
      if (!c.signal.aborted) setError(e instanceof Error ? e.message : 'Не удалось прочитать журнал');
    } finally {
      if (request.current === c) { request.current = null; setBusy(false); }
    }
  }

  useEffect(() => {
    void load();
    return () => { request.current?.abort(); request.current = null; };
  }, []);
  useEffect(() => {
    if (!pending) return;
    const timer = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, [pending]);

  const rows = data?.events.filter(e => (!source || e.source === source) &&
    (!problems || ['rollback','failed','error','conflict'].includes(e.status))) ?? [];
  return (
    <div className="p-4 lg:p-6 space-y-4">
      <div className="flex items-start justify-between gap-3 flex-wrap">
        <div>
          <h1 className="text-xl font-semibold text-text-primary">Журнал изменений</h1>
          <p className="mt-1 text-sm text-text-secondary">Последние 200 событий MTProxyL. Чувствительные значения скрыты.</p>
        </div>
        <Button variant="outline" disabled={busy} onClick={() => load()}><RefreshCw size={15}/>Обновить</Button>
      </div>
      {pending && <section className="rounded-xl border border-warning/40 bg-warning/10 p-4 space-y-3">
        <h2 className="font-semibold">Подтвердите новый {pending.kind === 'port' ? 'порт' : 'путь'} панели</h2>
        <p className="text-sm">{remaining ? `До возврата прежнего адреса ${remaining} с. Подтвердите, если вошли по новому адресу.` : 'Время истекло. Проверьте прежний адрес или обновите журнал.'}</p>
        <div className="flex gap-2 flex-wrap">
          <Button disabled={busy || !remaining} onClick={() => load('confirm')}>Подтвердить доступ</Button>
          <Button variant="outline" disabled={busy} onClick={() => load('undo')}>Вернуть прежний адрес</Button>
        </div>
      </section>}
      {notice && <p role="status" className="text-success text-sm">{notice}</p>}
      {error && <ErrorAlert message={error} />}
      <div className="flex flex-wrap gap-3 items-center text-sm">
        <select aria-label="Источник" className="rounded-lg min-h-10 px-3 bg-surface-2 text-text-primary" value={source} onChange={e => setSource(e.target.value)}>
          <option value="">Все источники</option>
          {Object.entries(sources).map(([k,v]) => <option value={k} key={k}>{v}</option>)}
        </select>
        <label className="flex items-center gap-2 min-h-10"><input type="checkbox" checked={problems} onChange={e => setProblems(e.target.checked)}/>Ошибки и откаты</label>
      </div>
      {busy && <p role="status">Обновляем журнал…</p>}
      {data && !rows.length && <p className="text-text-secondary">{data.events.length ? 'По этому фильтру событий нет.' : 'Изменений пока нет.'}</p>}
      <div className="rounded-xl bg-surface divide-y divide-border">
        {rows.map((event,i) => (
          <details key={event.at+event.action+i} className="p-4 text-sm">
            <summary className="cursor-pointer wrap-anywhere">
              <strong>{labels[event.action] || event.action}</strong>
              <span className={['error','failed','conflict'].includes(event.status) ? 'ml-2 text-error' : 'ml-2 text-text-secondary'}>{statuses[event.status] || event.status}</span>
              <span className="mt-1 block text-xs text-text-secondary">{new Date(event.at).toLocaleString('ru-RU')} · {sources[event.source] || event.source} · {event.seconds} с · Полей {event.total}</span>
            </summary>
            <ul className="mt-3 space-y-1 text-xs wrap-anywhere">
              {event.fields.map(v => <li key={v.key}><code>{v.key}</code>{v.before || v.after ? ` · ${v.before || '—'} → ${v.after || '—'}` : ''}</li>)}
            </ul>
            {event.total > event.fields.length && <p>Показаны первые {event.fields.length} полей.</p>}
            {!event.total && <p className="text-text-secondary">Нет итоговых изменений полей.</p>}
          </details>
        ))}
      </div>
    </div>
  );
}
