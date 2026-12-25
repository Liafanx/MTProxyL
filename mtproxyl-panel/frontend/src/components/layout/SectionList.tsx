import { useMtproxyl } from '@/hooks/useMtproxyl';
import type { findParameters } from '@/lib/parameterSearch';
import { useEffect, useState } from 'react';
import { Link, useLocation, useNavigate } from 'react-router-dom';
import { Search, X } from 'lucide-react';
import { cn } from '@/lib/utils';
import { isNavItemActive, type NavItem } from './nav';

interface Props {
  panel: NavItem[];
  bridge: NavItem[];
  onNavigate?: () => void;
  compact?: boolean;
}

export function SectionList({ panel, bridge, onNavigate, compact }: Props) {
  const { pathname } = useLocation();
  const navigate = useNavigate();
  const [query, setQuery] = useState('');
  const words = query.trim().toLowerCase().split(/\s+/);
  const filter = (item: NavItem) => words.every(word =>
    (item.label + ' ' + item.to).toLowerCase().includes(word));
  const top = panel.filter(filter);
  const rest = bridge.filter(filter);
  const { engineKind, toolsOnly } = useMtproxyl();
  const [find,setFind] = useState<typeof findParameters>();
  const [limit,setLimit] = useState(12);
  const [failed,setFailed] = useState(false);
  const active = query.trim().length >= 2;
  useEffect(() => {
    if (!active || find) return;
    let live = true;
    setFailed(false);
    import('@/lib/parameterSearch').then(m => {
      if (live) setFind(() => m.findParameters);
    }).catch(() => { if (live) setFailed(true); });
    return () => { live = false; };
  },[active,find]);
  const names = new Map([...panel,...bridge].map(item => [item.to,item.label]));
  // В мобильном меню пользователи уже вынесены на нижнюю панель.
  if (!toolsOnly) names.set('/users','Пользователи');
  const results = active && find ? find(query.trim(),new Set(names.keys()),engineKind || 'telemt') : [];
  const links = results.slice(0,limit).map(entry => ({
    ...entry, to: entry.path + '?param=' + encodeURIComponent(entry.key),
  }));
  const first = top[0] ?? rest[0] ?? links[0];

  const done = () => {
    setQuery('');
    onNavigate?.();
  };
  const group = (title: string, items: NavItem[]) => items.length > 0 && (
    <nav aria-label={title} className="mb-3 last:mb-0">
      <p className="px-2.5 pb-1.5 pt-1 text-[11px] font-semibold uppercase tracking-[0.1em] text-text-faint">{title}</p>
      <div className="flex flex-col gap-0.5">
        {items.map(({ to, label, icon: Icon }) => {
          const active = isNavItemActive(to, pathname);
          return (
            <Link key={to} to={to} aria-current={active ? 'page' : undefined}
              onClick={done}
              className={cn(
                'flex min-h-10 items-center gap-2.5 rounded-lg px-2.5 py-1.5 text-row font-medium transition-colors',
                compact && 'min-h-11 text-sm',
                active ? 'bg-accent/12 font-semibold text-accent' : 'text-text-muted hover:bg-surface-2 hover:text-text',
              )}>
              <Icon size={17} className="shrink-0" aria-hidden="true" />
              <span className="min-w-0 wrap-anywhere leading-snug">{label}</span>
            </Link>
          );
        })}
      </div>
    </nav>
  );

  return (
    <>
      <div className="relative mb-3 shrink-0">
        <Search size={16} aria-hidden="true" className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2 text-text-muted" />
        <input type="search" name="mtproxyl-nav-search" aria-label="Поиск разделов" placeholder="Разделы и параметры"
          autoComplete="off" autoCorrect="off" autoCapitalize="off" spellCheck={false}
          data-lpignore="true" data-1p-ignore="true" data-form-type="other"
          className="h-10 w-full min-w-0 rounded-lg border border-border bg-bg pl-9 pr-9 text-sm text-text placeholder:text-text-faint [&::-webkit-search-cancel-button]:hidden"
          value={query} onChange={event => { setQuery(event.target.value); setLimit(12); }}
          onKeyDown={event => {
            if (event.nativeEvent.isComposing) return;
            if (event.key === 'Escape' && query) {
              event.preventDefault();
              setQuery('');
            } else if (event.key === 'Enter' && first) {
              event.preventDefault();
              done();
              navigate(first.to);
            }
          }}
        />
        {query && (
          <button type="button" aria-label="Очистить поиск разделов" className="absolute inset-y-0 right-0 flex w-10 items-center justify-center rounded-lg text-text-muted hover:text-text"
            onClick={event => {
              event.currentTarget.parentElement?.querySelector('input')?.focus();
              setQuery('');
            }}>
            <X size={16} aria-hidden="true" />
          </button>
        )}
      </div>
      <div className={cn('min-h-0', !compact && 'flex-1 overflow-y-auto overscroll-contain pr-1')} style={compact ? undefined : { scrollbarGutter: 'stable' }}>
        {group('Панель', top)}
        {group('MTProxyL', rest)}
        {!!links.length && <nav aria-label="Параметры">
          <p className="px-2 pt-1 text-xs text-text-muted">Параметры · {results.length}</p>
          {links.map(entry => <Link key={entry.to} to={entry.to} onClick={done}
            className="block rounded-lg px-2.5 py-2 hover:bg-surface-2 wrap-anywhere">
            <span className="block text-xs text-text-muted">{names.get(entry.path)}</span>
            <span className="block text-sm font-medium">{entry.title}</span>
            <span className="block text-xs text-text-secondary line-clamp-2">{entry.description}</span>
          </Link>)}
          {links.length < results.length && <button className="min-h-10 p-2 text-sm" onClick={() => setLimit(limit + 20)}>Показать ещё</button>}
        </nav>}
        {active && !find && <p role="status" className="px-2 py-4 text-sm">{failed ? 'Не удалось загрузить каталог' : 'Поиск параметров…'}</p>}
        {!first && (!active || find) && <p role="status" className="px-2 py-4 text-sm text-text-muted">Раздел не найден. Попробуйте другое название.</p>}
      </div>
    </>
  );
}
