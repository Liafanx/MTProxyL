import { useParameterTarget } from '@/hooks/useParameterTarget';
import { useAuth } from '@/hooks/useAuth';
import { ConfigTemplates } from '@/components/ConfigTemplates';
import { useEffect, useState } from 'react';
import { Download, Plus, Terminal, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { CopyButton } from '@/components/CopyButton';
import { ErrorAlert } from '@/components/ErrorAlert';
import { expertCommand, fromBasic, options, sensitive, suggestions, type Draft, type Option } from '@/lib/installExpert';

const card = 'min-w-0 rounded-xl bg-surface border border-border p-4 space-y-3';
const input = 'w-full min-w-0 rounded-lg bg-surface-2 border border-border min-h-11 px-3 focus-visible:outline-2 focus-visible:outline-focus-ring';
const groups = [...new Set(options.map(o => o.group))];

export default function ExpertBuilder({ fields, active }: { fields: Record<string,string>; active: boolean }) {
  const {username} = useAuth();
  const storageKey = JSON.stringify(['mtproxyl-templates-v1',location.pathname,username]);
  const {target, mark, navigationKey} = useParameterTarget();
  const [templates,setTemplates] = useState(false);
  const [values,setValues] = useState<Draft>(() => fromBasic(fields));
  const [aliases,setAliases] = useState<Record<string,string>>({});
  const [query,setQuery] = useState('');
  const [filled,setFilled] = useState(false);
  const [expanded,setExpanded] = useState<string[]>(['Режим установки','Движок']);
  const [command,setCommand] = useState('');
  const [error,setError] = useState('');
  const [show,setShow] = useState(false);
  function invalidate() {
    setCommand('');
    setError('');
    setShow(false);
  }
  useEffect(() => {
    if (!active) invalidate();
  }, [active]);
  function update(name: string, rows: string[]) {
    invalidate();
    setValues({ ...values, [name]: rows.length ? rows : [''] });
  }
  function reset(next: Draft) {
    invalidate();
    setValues(next);
    setAliases({});
    setFilled(false);
    setQuery('');
  }
  useEffect(() => {
    if (!active || !target) return;
    setTemplates(target === 'templates');
    if (options.some(o => o.name === target)) {
      setQuery(target); setFilled(false);
    }
  },[active,target,navigationKey]);
  const enabled = (name: string) => values[name]?.some(Boolean);
  const chosen = options.filter(o => enabled(o.name));
  const secret = chosen.some(o => sensitive(o.name));
  const filter = query.trim().toLowerCase();
  const matches = options.filter(o => (!filled || enabled(o.name)) &&
    [o.name, o.group, o.hint, o.description, ...o.aliases].join(' ').toLowerCase().includes(filter));
  function generate() {
    invalidate();
    try { setCommand(expertCommand(values, aliases)); }
    catch (e) { setError(e instanceof Error ? e.message : 'Проверьте параметры'); }
  }

  function field(option: Option) {
    const {name, description, hint, repeat} = option;
    const rows = values[name] || [''];
    const variants = suggestions(option);
    const flag = aliases[name] || name;
    return <div key={name} {...mark(name)} className="space-y-2 py-3 min-w-0">
      <div className="flex items-center justify-between gap-2 flex-wrap">
        {option.aliases.length ? <select aria-label={'Имя ' + name} value={flag}
          className="max-w-full rounded-lg bg-surface-2 min-h-9 px-2 font-mono text-sm"
          onChange={e => { invalidate(); setAliases({...aliases, [name]: e.target.value}); }}>
          {[name, ...option.aliases].map(v => <option key={v}>{v}</option>)}
        </select> : <code className="font-semibold wrap-anywhere">{name}</code>}
        {repeat && <Button variant="ghost" size="sm" onClick={() => update(name,[...rows,''])}
          aria-label={'Добавить ' + name}><Plus size={14}/>Добавить</Button>}
      </div>
      {description && <p className="text-sm text-text-secondary wrap-anywhere">{description}</p>}
      {name === '--force' ? <label className="flex gap-2 items-center text-warning min-h-10">
        <input type="checkbox" checked={!!enabled(name)} onChange={e => update(name,[e.target.checked ? 'yes' : ''])}/>
        Разрешаю переустановку ({flag})
      </label> : <>
        {rows.map((v,i) => <div key={i} className="flex gap-2 items-center">
          <input className={input + ' font-mono text-sm'} aria-label={flag + (repeat ? ' ' + (i+1) : '')}
            value={v} placeholder={hint} spellCheck={false} autoComplete={sensitive(name) ? 'new-password' : 'off'}
            type={sensitive(name) ? 'password' : 'text'} list={variants.length ? 'values' + name : undefined}
            onChange={e => update(name,rows.map((old,j) => i === j ? e.target.value : old))}/>
          {(v || rows.length > 1) && <Button variant="ghost" aria-label={'Удалить ' + flag + ' ' + (i+1)}
            onClick={() => update(name,rows.filter((_,j) => j !== i))}><X size={15}/></Button>}
        </div>)}
        {variants.length > 0 && <datalist id={'values' + name}>{variants.map(v => <option key={v} value={v}/>)}</datalist>}
        {variants.length > 1 && !repeat && <div className="flex flex-wrap gap-1.5">
          {variants.map(v => <button key={v} type="button" aria-pressed={rows[0] === v}
            className="rounded-md text-xs px-2.5 min-h-8 bg-surface-2 hover:bg-surface-3 aria-pressed:bg-accent-strong aria-pressed:text-accent-text"
            onClick={() => update(name,[v])}>{v}</button>)}
        </div>}
        {hint.length > 18 && <p className="text-xs text-text-secondary wrap-anywhere font-mono">{hint}</p>}
      </>}
    </div>;
  }

  if (!active) return null;
  return <div className="grid gap-4 items-start xl:grid-cols-[minmax(0,3fr)_minmax(0,2fr)]">
    <div className="min-w-0 space-y-3">
      <section {...mark('templates')} className={card}>
        <button className="flex items-center justify-between w-full font-semibold text-base min-h-9" aria-expanded={templates}
          onClick={() => setTemplates(!templates)}>Шаблоны конфигураций <span aria-hidden="true">{templates ? '−' : '+'}</span></button>
        {templates && username && <ConfigTemplates key={storageKey} storageKey={storageKey} draft={values}
          apply={next => { reset(next); setFilled(true); }}/>}
      </section>
      <section className={card}>
        <div className="flex flex-wrap gap-2 items-center justify-between">
          <h2 className="font-semibold text-base">Аргументы установки</h2>
          <div className="flex gap-2 flex-wrap">
            <Button size="sm" variant="outline" onClick={() => reset(fromBasic(fields))}>Из простого режима</Button>
            <Button size="sm" variant="ghost" onClick={() => reset({})}>Очистить</Button>
          </div>
        </div>
        <p className="text-text-secondary">Введите значения без кавычек. Пустые поля пропускаются. Ключи и токены остаются в этой вкладке.</p>
        <input className={input} type="search" aria-label="Поиск аргументов" placeholder="Найти по имени или описанию" value={query} onChange={e => setQuery(e.target.value)}/>
        <div className="flex flex-wrap gap-2 justify-between items-center">
          <label className="flex items-center gap-2 min-h-9"><input type="checkbox" checked={filled} onChange={e => setFilled(e.target.checked)}/>Только заполненные</label>
          <span className="text-text-secondary">{matches.length} из {options.length}</span>
        </div>
      </section>
      {!matches.length && <p role="status">Ничего не найдено. Измените запрос или снимите фильтр.</p>}
      {groups.map(group => {
        const list = matches.filter(o => o.group === group);
        if (!list.length) return null;
        const open = !!filter || filled || expanded.includes(group);
        return <section key={group} className="min-w-0 rounded-xl border border-border bg-surface">
          <button className="p-4 w-full flex gap-2 items-center justify-between font-semibold text-left"
            aria-expanded={open} disabled={filled || !!filter} onClick={() => {
              setExpanded(open ? expanded.filter(g => g !== group) : [...expanded,group]);
            }}>
            <span>{open ? '▾' : '▸'} {group}</span>
            <span className="text-xs text-text-secondary">{list.filter(o => enabled(o.name)).length}/{list.length}</span>
          </button>
          {open && <div className="mx-4 divide-y divide-border border-t border-border">{list.map(field)}</div>}
        </section>;
      })}
    </div>
    <div className="min-w-0 space-y-3 xl:sticky xl:top-4">
      <section className={card}>
        <h2 className="font-semibold text-base flex gap-2 items-center"><Terminal size={18}/>Команда установки</h2>
        <div className="grid gap-3 sm:grid-cols-2">
          <label {...mark('--branch')} className="space-y-1">Ветка<input aria-label="Ветка" className={input} list="branches" placeholder="main" value={values['--branch']?.[0] || ''} onChange={e => update('--branch',[e.target.value])}/></label>
          <datalist id="branches"><option value="main"/><option value="dev"/></datalist>
          <label {...mark('--version')} className="space-y-1">Версия MTProxyL<input aria-label="Версия MTProxyL" className={input} placeholder="Последняя" value={values['--version']?.[0] || ''} onChange={e => update('--version',[e.target.value])}/></label>
        </div>
        <label {...mark('--forced')} className="flex gap-2 items-center min-h-10"><input type="checkbox" checked={!!enabled('--forced')} onChange={e => update('--forced',[e.target.checked ? 'yes' : ''])}/>Восстановить код загрузчиком (--forced)</label>
        <p className="text-text-secondary">Задано параметров — {chosen.length}. Полная проверка значений и совместимости выполняется при установке на целевом сервере.</p>
        {enabled('--force') && <p className="text-warning">Разрешена переустановка поверх действующей конфигурации.</p>}
        {secret && <p className="text-warning">Команда и файл содержат введённые секреты. При вставке в терминал они могут попасть в историю.</p>}
        {error && <ErrorAlert message={error}/>}
        {!command ? <Button className="w-full" onClick={generate}>Собрать команду</Button> : <>
          {secret && <Button variant="outline" onClick={() => setShow(!show)}>{show ? 'Скрыть команду' : 'Показать с секретами'}</Button>}
          {(!secret || show) && <pre className="bg-background p-3 rounded-lg whitespace-pre-wrap wrap-anywhere text-xs leading-relaxed select-all max-h-80 overflow-y-auto">{command}</pre>}
          <div className="flex flex-wrap gap-3">
            <CopyButton text={command} label="Копировать"/>
            <a className="inline-flex items-center gap-2 min-h-10 hover:underline" download="mtproxyl-install.sh"
              href={'data:text/plain;charset=utf-8,' + encodeURIComponent('#!/bin/bash\n' + command + '\n')}><Download size={15}/>Скачать .sh</a>
          </div>
        </>}
      </section>
      <p className="px-2 text-xs text-text-secondary">Все параметры и синонимы в терминале — <code>mtproxyl install --help</code> или <code>mtproxyl install -h</code>.</p>
    </div>
  </div>;
}
