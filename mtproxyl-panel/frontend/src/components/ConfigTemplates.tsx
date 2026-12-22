import { useState } from 'react';
import { Button } from '@/components/ui/button';
import { ConfirmDialog } from '@/components/ConfirmDialog';
import { builtin, readTemplates, templateFields, type Template } from '@/lib/configTemplates';
import type { Draft } from '@/lib/installExpert';

interface Props {
  storageKey:string;
  draft:Draft;
  apply:(values:Draft) => void;
}

export function ConfigTemplates({storageKey,draft,apply}:Props) {
  const [items,setItems] = useState<Template[] | null>(() => {
    try { return readTemplates(storageKey); } catch { return null; }
  });
  const [name,setName] = useState('');
  const [selected,setSelected] = useState('');
  const [action,setAction] = useState<'load'|'delete'>();
  const [notice,setNotice] = useState('');
  const [error,setError] = useState('');
  const personal = items || [];
  const current = [...builtin,...personal].find(item => item.name === selected);
  const local = current && personal.includes(current);
  const {values,omitted} = templateFields(draft);
  const control = 'w-full min-w-0 rounded-lg bg-surface-2 border border-border min-h-11 px-3 focus-visible:outline-2 focus-visible:outline-focus-ring';

  function persist(next:Template[]) {
    setError('');
    try {
      const latest = readTemplates(storageKey);
      if (JSON.stringify(latest) !== JSON.stringify(items)) {
        setItems(latest);
        setError('Шаблоны изменились в другой вкладке. Список обновлён, повторите действие.');
        return false;
      }
      localStorage.setItem(storageKey,JSON.stringify(next));
      setItems(next);
      return true;
    } catch { setError('Не удалось записать шаблоны. Проверьте доступ к хранилищу браузера.'); return false; }
  }
  function save() {
    const title = name.trim();
    setNotice('');
    if (!title || !Object.keys(values).length) return setError('Нужны название и хотя бы один сохраняемый параметр.');
    if ([...builtin,...personal].some(item => item.name.toLowerCase() === title.toLowerCase()))
      return setError('Такое имя уже занято. Выберите другое.');
    if (personal.length >= 30) return setError('Сохранено 30 шаблонов. Удалите ненужные.');
    if (persist([...personal,{name:title,values}])) {
      setName(''); setSelected(title); setNotice('Шаблон сохранён в этом браузере.');
    }
  }
  function confirm() {
    setAction(undefined);
    setNotice('');
    if (!current) return;
    if (action === 'load') {
      apply(current.values);
      setNotice('Черновик загружен. Проверьте домены, порты и пути перед сборкой команды.');
    } else if (action === 'delete' && local && persist(personal.filter(item => item !== current))) {
      setSelected(''); setNotice('Шаблон удалён. Черновик сохранён.');
    }
  }
  return <div className="space-y-3 pt-3">
    <select aria-label="Выбор шаблона" className={control} value={selected}
      onChange={e => { setSelected(e.target.value); setError(''); setNotice(''); }}>
      <option value="">Выберите шаблон</option>
      <optgroup label="Готовые">{builtin.map(item => <option key={item.name}>{item.name}</option>)}</optgroup>
      {!!personal.length && <optgroup label="Мои шаблоны">{personal.map(item => <option key={item.name}>{item.name}</option>)}</optgroup>}
    </select>
    {current && <>
      <div className="rounded-lg bg-background p-3 max-h-56 overflow-y-auto font-mono text-xs space-y-1">
        {Object.entries(current.values).map(([k,rows]) => <div key={k} className="wrap-anywhere">{k} {rows.join(', ')}</div>)}
      </div>
      <div className="flex flex-wrap gap-2">
        <Button onClick={() => setAction('load')}>Загрузить в черновик</Button>
        {local && <Button variant="danger" onClick={() => setAction('delete')}>Удалить шаблон</Button>}
      </div>
    </>}
    {items === null ? <p role="alert">Личные шаблоны недоступны. Проверьте хранилище браузера.</p> : <>
      <div className="flex flex-col sm:flex-row gap-2">
        <input aria-label="Название шаблона" maxLength={60} className={control} placeholder="Название нового шаблона"
          value={name} onChange={e => setName(e.target.value)}/>
        <Button className="shrink-0" variant="outline" onClick={save}>Сохранить шаблон</Button>
      </div>
      <p className="text-xs text-text-secondary">Сохраняются заполненные поля всего черновика в этом браузере, включая домены и пути. Ключи пользователей и токены бота исключены.</p>
      {!!omitted.length && <p className="text-xs text-warning wrap-anywhere">Не сохранятся {omitted.join(', ')}</p>}
    </>}
    {notice && <p role="status" className="text-success">{notice}</p>}
    {error && <p role="alert" className="text-error">{error}</p>}
    <ConfirmDialog open={!!action} onClose={() => setAction(undefined)} onConfirm={confirm}
      title={action === 'load' ? 'Заменить черновик?' : 'Удалить шаблон?'}
      message={action === 'load' ? 'Шаблон «' + selected + '» заменит все поля, включая введённые секреты. Настройки сервера не изменятся.' : 'Удалить «' + selected + '» из браузера?'}
      confirmVariant={action === 'load' ? 'default' : 'danger'} confirmLabel={action === 'load' ? 'Заменить черновик' : 'Удалить'}/>
  </div>;
}
