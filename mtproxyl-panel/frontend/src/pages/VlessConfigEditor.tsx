import { useUnsavedChanges } from '@/hooks/useUnsavedChanges';
import { useState } from 'react';
import { Braces, ChevronDown, ChevronUp } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { ConfirmDialog } from '@/components/ConfirmDialog';
import { vlessApi, type VlessConfig } from '@/lib/api';

const pretty = (value: unknown) => JSON.stringify(value, null, 2);

const editorText = (doc: VlessConfig) => pretty(doc.full ?? doc.config);

function parseDraft(text: string) {
  try {
    const config = JSON.parse(text);
    const out = config?.outbounds?.[0];
    if (!Array.isArray(config?.outbounds) || out?.tag !== 'vless-out') {
      return { error: 'Первым выходом должен быть vless-out.' };
    }
    if (out.sendThrough !== undefined && typeof out.sendThrough !== 'string') {
      return { error: 'Значение sendThrough должно быть строкой.' };
    }
    return { config, out };
  } catch (e) {
    return { error: e instanceof Error ? `Ошибка JSON. ${e.message}` : 'Ошибка JSON' };
  }
}

export function VlessConfigEditor({ busy, onSaved }: { busy: boolean; onSaved: () => void }) {
  const [open, setOpen] = useState(false);
  const [saved, setSaved] = useState<VlessConfig | null>(null);
  const [draft, setDraft] = useState('');
  const [pending, setPending] = useState<'load' | 'check' | 'write' | null>(null);
  const [confirmReload, setConfirmReload] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const parsed = parseDraft(draft);
  const dirty = saved && draft !== editorText(saved);
  useUnsavedChanges(Boolean(dirty));
  const disabled = busy || !!pending;

  const edit = (value: string) => {
    setDraft(value);
    setError('');
    setNotice('');
  };

  const apply = async (action: 'load' | 'check' | 'write') => {
    if (disabled) return;
    setConfirmReload(false);
    setPending(action);
    setError('');
    setNotice('');
    try {
      if (action === 'load') {
        const doc = await vlessApi.config();
        setSaved(doc);
        setDraft(editorText(doc));
      } else if (saved && parsed.config) {
        if (action === 'check') {
          await vlessApi.checkConfig(saved.revision, parsed.config);
          setNotice('Xray принял конфигурацию. Проверка не меняет файл.');
        } else {
          const doc = await vlessApi.writeConfig(saved.revision, parsed.config);
          setSaved(doc);
          setDraft(editorText(doc));
          setNotice(doc.enabled ? 'Сохранено. Xray работает.' : 'Сохранено. Настройки применятся при включении VLESS.');
          onSaved();
        }
      }
    } catch (e) {
      setError(e instanceof TypeError
        ? 'Связь прервалась. Проверьте конфиг на сервере перед повторным сохранением.'
        : e instanceof Error ? e.message : 'Не удалось обработать конфиг Xray');
    } finally {
      setPending(null);
    }
  };

  return (
    <section className="min-w-0 overflow-hidden rounded-lg border border-border bg-surface text-sm">
      <button type="button" aria-expanded={open} aria-controls="xray-editor"
        className="flex w-full items-center gap-2 p-3 text-left font-medium hover:bg-surface-2"
        onClick={() => {
          if (!open && !saved) void apply('load');
          setOpen(!open);
        }}>
        <Braces size={18} className="shrink-0 text-accent" />
        <span className="flex-1">Редактировать конфиг Xray</span>
        {dirty && <span className="text-xs text-warning">Не сохранено</span>}
        {open ? <ChevronUp size={16} /> : <ChevronDown size={16} />}
      </button>
      {open && (
        <div id="xray-editor" className="space-y-3 border-t border-border p-3">
          {saved && (
            <>
              <div className="flex flex-wrap items-center gap-2">
                <Label htmlFor="vless-bind">Исходящий IP · sendThrough</Label>
                <Input id="vless-bind" className="w-full sm:w-56 font-mono" autoComplete="off"
                  placeholder="Автоматически" disabled={disabled || !parsed.out}
                  value={parsed.out?.sendThrough ?? ''}
                  onChange={(e) => {
                    const value = e.target.value.trim();
                    if (value) parsed.out.sendThrough = value;
                    else delete parsed.out.sendThrough;
                    edit(pretty(parsed.config));
                  }} />
              </div>
              <p className="text-text-secondary">
                {saved.full && <>Вход и транспорт задаёт MTProxyL. Звёздочками (***) скрыты ключи и другие защищённые значения. </>}
                Правки общие для всех ссылок. Можно менять dns, routing, policy, а в vless-out — sendThrough,
                mux, proxySettings и streamSettings.sockopt.
              </p>
              <div className="flex flex-wrap items-center justify-between gap-2">
                <Label htmlFor="vless-json">{saved.full ? 'Полный конфиг Xray · JSON' : 'Ручные параметры JSON'}</Label>
                <Button variant="ghost" size="sm" disabled={disabled || !parsed.config}
                  onClick={() => edit(pretty(parsed.config))}>Форматировать</Button>
              </div>
              <textarea id="vless-json" value={draft} onChange={(e) => edit(e.target.value)}
                spellCheck={false} autoCorrect="off" autoCapitalize="off" wrap="off" readOnly={!!pending}
                className="block h-[min(44vh,420px)] min-h-48 w-full resize-y rounded-md border border-border bg-background p-3 font-mono text-xs leading-relaxed text-text-primary focus:outline-accent" />
              {parsed.error && <p role="alert" className="break-words text-danger">{parsed.error}</p>}
              <p className="text-xs text-text-secondary">
                {saved.enabled ? 'При сохранении Xray перезапустится. Если запуск не удастся, вернётся прежний конфиг.'
                  : 'VLESS выключен. Сохранение не запустит службу.'}
              </p>
            </>
          )}
          {error && <p role="alert" className="break-words text-danger">{error}</p>}
          {notice && <p role="status" className="text-success">{notice}</p>}
          <div className="flex flex-wrap gap-2">
            {saved && <>
              <Button disabled={disabled || !parsed.config || !dirty} onClick={() => void apply('write')}>
                {pending === 'write' ? 'Сохранение…' : 'Сохранить конфиг'}
              </Button>
              <Button variant="outline" disabled={disabled || !parsed.config} onClick={() => void apply('check')}>
                {pending === 'check' ? 'Проверка…' : 'Проверить в Xray'}
              </Button>
            </>}
            <Button variant="ghost" disabled={disabled} onClick={() => dirty ? setConfirmReload(true) : void apply('load')}>
              {pending === 'load' ? 'Загрузка…' : saved ? 'Загрузить заново' : 'Загрузить конфиг'}
            </Button>
          </div>
        </div>
      )}
      <ConfirmDialog open={confirmReload} onClose={() => setConfirmReload(false)}
        title="Загрузить конфиг с сервера?" message="Несохранённые изменения в редакторе будут потеряны."
        confirmLabel="Загрузить" onConfirm={() => void apply('load')} />
    </section>
  );
}
