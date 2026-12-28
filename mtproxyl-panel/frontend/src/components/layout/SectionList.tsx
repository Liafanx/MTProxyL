import { useMtproxyl } from '@/hooks/useMtproxyl';
import type { findParameters } from '@/lib/parameterSearch';
import { useEffect, useRef, useState } from 'react';
import { Link, useLocation, useNavigate } from 'react-router-dom';
import { Search, X } from 'lucide-react';
import { cn } from '@/lib/utils';
import { isNavItemActive, MTPROXYL_GROUP_ORDER, type NavItem } from './nav';

interface Props {
  panel: NavItem[];
  bridge: NavItem[];
  /** Полный список разделов для поиска (включая вынесенные в нижние табы). */
  allPanel?: NavItem[];
  allBridge?: NavItem[];
  onNavigate?: () => void;
  compact?: boolean;
}

export function SectionList({ panel, bridge, allPanel, allBridge, onNavigate, compact }: Props) {
  const { pathname } = useLocation();
  const navigate = useNavigate();
  const listRef = useRef<HTMLDivElement>(null);
  const [query, setQuery] = useState('');
  const [highlight, setHighlight] = useState(0);
  const trimmed = query.trim();
  const words = trimmed ? trimmed.toLowerCase().split(/\s+/) : [];
  const filter = (item: NavItem) => words.every(word =>
    (item.label + ' ' + item.to + ' ' + (item.group ?? '')).toLowerCase().includes(word));
  const searchPanel = trimmed ? (allPanel ?? panel) : panel;
  const searchBridge = trimmed ? (allBridge ?? bridge) : bridge;
  const top = searchPanel.filter(filter);
  const rest = searchBridge.filter(filter);
  const { engineKind, toolsOnly } = useMtproxyl();
  const [find, setFind] = useState<typeof findParameters>();
  const [limit, setLimit] = useState(12);
  const [failed, setFailed] = useState(false);
  const active = trimmed.length >= 2;
  useEffect(() => {
    if (!active || find) return;
    let live = true;
    setFailed(false);
    import('@/lib/parameterSearch').then(m => {
      if (live) setFind(() => m.findParameters);
    }).catch(() => { if (live) setFailed(true); });
    return () => { live = false; };
  }, [active, find]);

  // Автопрокрутка активного пункта в видимую область сайдбара.
  useEffect(() => {
    if (trimmed) return;
    const activeLink = listRef.current?.querySelector<HTMLElement>('[aria-current="page"]');
    activeLink?.scrollIntoView({ block: 'nearest' });
  }, [pathname, trimmed]);

  const fullPanel = allPanel ?? panel;
  const fullBridge = allBridge ?? bridge;
  const names = new Map([...fullPanel, ...fullBridge].map(item => [item.to, item.label]));
  if (!toolsOnly) names.set('/users', 'Пользователи');
  const results = active && find ? find(trimmed, new Set(names.keys()), engineKind || 'telemt') : [];
  const links = results.slice(0, limit).map(entry => ({
    ...entry, to: entry.path + '?param=' + encodeURIComponent(entry.key),
  }));

  const groupedBridge: { title: string; items: NavItem[] }[] = MTPROXYL_GROUP_ORDER
    .map(title => ({ title, items: rest.filter(item => item.group === title) }))
    .filter(g => g.items.length > 0);
  const ungroupedBridge = rest.filter(item => !item.group);
  if (ungroupedBridge.length > 0) groupedBridge.push({ title: 'MTProxyL', items: ungroupedBridge });

  const orderedBridgeItems = groupedBridge.flatMap(g => g.items);
  const matches = trimmed
    ? [...top.map(i => i.to), ...orderedBridgeItems.map(i => i.to), ...links.map(i => i.to)]
    : [];
  const activeIndex = matches.length ? Math.min(highlight, matches.length - 1) : -1;
  const highlightedTo = activeIndex >= 0 ? matches[activeIndex] : '';
  useEffect(() => {
    if (!highlightedTo) return;
    listRef.current?.querySelector('[data-highlighted="true"]')?.scrollIntoView({ block: 'nearest' });
  }, [highlightedTo]);

  const first = top[0] ?? orderedBridgeItems[0] ?? links[0];

  const done = () => {
    setQuery('');
    setHighlight(0);
    onNavigate?.();
  };
  const group = (title: string, items: NavItem[]) => items.length > 0 && (
    <nav key={title} aria-label={title} className="mb-3 last:mb-0">
      <p className="px-2.5 pb-1.5 pt-1 text-[12px] font-semibold tracking-wide text-text-faint">{title}</p>
      <div className="flex flex-col gap-0.5">
        {items.map(({ to, label, icon: Icon }) => {
          const isCurrent = isNavItemActive(to, pathname);
          const isHighlighted = Boolean(trimmed) && highlightedTo === to;
          return (
            <Link key={to} to={to} data-highlighted={isHighlighted || undefined} aria-current={isCurrent ? 'page' : undefined}
              onClick={done}
              className={cn(
                'flex min-h-10 items-center gap-2.5 rounded-lg px-2.5 py-1.5 text-[14px] font-medium transition-colors',
                compact && 'min-h-11 text-sm',
                isCurrent ? 'bg-accent/12 font-semibold text-accent shadow-[inset_3px_0_rgb(var(--accent))]' : 'text-text-muted hover:bg-surface-2 hover:text-text',
                isHighlighted && 'ring-1 ring-accent/60 bg-surface-2 text-text',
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
      <div className={cn('relative mb-3 shrink-0', compact && 'sticky top-0 z-10 bg-surface pt-1 pb-1')}>
        <Search size={16} aria-hidden="true" className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2 text-text-muted" />
        <input type="search" name="mtproxyl-nav-search" data-nav-search="true" aria-label="Поиск разделов" placeholder="Поиск…"
          autoComplete="off" autoCorrect="off" autoCapitalize="off" spellCheck={false}
          data-lpignore="true" data-1p-ignore="true" data-form-type="other"
          className="h-10 w-full min-w-0 rounded-lg border border-border bg-bg pl-9 pr-14 text-sm text-text placeholder:text-text-faint [&::-webkit-search-cancel-button]:hidden"
          value={query} onChange={event => { setQuery(event.target.value); setLimit(12); setHighlight(0); }}
          onKeyDown={event => {
            if (event.nativeEvent.isComposing) return;
            if (event.key === 'Escape' && query) {
              event.preventDefault();
              setQuery('');
              setHighlight(0);
            } else if (event.key === 'ArrowDown' && matches.length > 0) {
              event.preventDefault();
              setHighlight((activeIndex + 1) % matches.length);
            } else if (event.key === 'ArrowUp' && matches.length > 0) {
              event.preventDefault();
              setHighlight((activeIndex - 1 + matches.length) % matches.length);
            } else if (event.key === 'Enter' && (highlightedTo || first)) {
              event.preventDefault();
              const target = highlightedTo || first!.to;
              done();
              navigate(target);
            }
          }}
        />
        {query ? (
          <button type="button" aria-label="Очистить поиск разделов" className="absolute inset-y-0 right-0 flex w-10 items-center justify-center rounded-lg text-text-muted hover:text-text"
            onClick={event => {
              event.currentTarget.parentElement?.querySelector('input')?.focus();
              setQuery('');
              setHighlight(0);
            }}>
            <X size={16} aria-hidden="true" />
          </button>
        ) : !compact && (
          <kbd aria-hidden="true" className="pointer-events-none absolute right-2.5 top-1/2 -translate-y-1/2 hidden rounded border border-border bg-surface-2 px-1.5 py-0.5 font-mono text-[10px] text-text-faint lg:inline-block">
            Ctrl K
          </kbd>
        )}
      </div>
      <div ref={listRef} className={cn('min-h-0', !compact && 'flex-1 overflow-y-auto overscroll-contain pr-1')} style={compact ? undefined : { scrollbarGutter: 'stable' }}>
        {group('Панель', top)}
        {groupedBridge.map(g => group(g.title, g.items))}
        {!!links.length && <nav aria-label="Параметры">
          <p className="px-2 pt-1 text-xs text-text-muted">Параметры · {results.length}</p>
          {links.map(entry => <Link key={entry.to} to={entry.to} data-highlighted={highlightedTo === entry.to || undefined} onClick={done}
            className={cn(
              'block rounded-lg px-2.5 py-2 hover:bg-surface-2 wrap-anywhere',
              Boolean(trimmed) && highlightedTo === entry.to && 'ring-1 ring-accent/60 bg-surface-2',
            )}>
            <span className="block text-xs text-text-muted">{names.get(entry.path)}</span>
            <span className="block text-sm font-medium">{entry.title}</span>
            <span className="block text-xs text-text-secondary line-clamp-2">{entry.description}</span>
          </Link>)}
          {links.length < results.length && <button type="button" className="min-h-10 p-2 text-sm text-accent hover:underline" onClick={() => setLimit(limit + 20)}>Показать ещё</button>}
        </nav>}
        {active && !find && <p role="status" className="px-2 py-4 text-sm">{failed ? 'Не удалось загрузить каталог' : 'Поиск параметров…'}</p>}
        {!first && (!active || find) && <p role="status" className="px-2 py-4 text-sm text-text-muted">Раздел не найден. Попробуйте другое название.</p>}
      </div>
    </>
  );
}
