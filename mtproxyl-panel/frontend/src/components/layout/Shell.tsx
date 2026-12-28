import { useMediaQuery } from '@/hooks/useMediaQuery';
import { useOverlay } from '@/hooks/useOverlay';
import { SectionList } from './SectionList';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { LogOut, MoreHorizontal, Palette, X } from 'lucide-react';
import { cn } from '@/lib/utils';
import { useAuth } from '@/hooks/useAuth';
import { useTheme, THEMES, THEME_LABELS, isTheme } from '@/hooks/useTheme';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { useBranding } from '@/hooks/useBranding';
import { NotificationBell } from '@/components/NotificationBell';
import { useKeyboardInset } from '@/hooks/useKeyboardInset';
import { Dialog, DialogContent } from '@/components/ui/dialog';
import { panelItems, isNavItemActive, mtproxylItems, primaryItems, type NavItem } from './nav';

/** Одна навигация в трёх геометриях: табы до 600px, рельса до 1180px, полное меню шире. */
export function Shell({ children }: { children: ReactNode }) {
  const { pathname } = useLocation();
  const { enabled, mode, engineKind, toolsOnly } = useMtproxyl();
  const keyboardInset = useKeyboardInset();
  const desktop = useMediaQuery('(min-width: 1180px)');
  const mobile = !useMediaQuery('(min-width: 600px)');
  const [moreOpen, setMoreOpen] = useState(false);
  const [railMoreOpen, setRailMoreOpen] = useState(false);
  const primary = primaryItems(enabled, mode, engineKind, toolsOnly);
  const visiblePanel = panelItems(engineKind, toolsOnly);
  const visibleMtproxyl = mtproxylItems(enabled, mode, engineKind, toolsOnly);
  const primaryPaths = new Set(primary.map((i) => i.to));
  const secondaryPanel = visiblePanel.filter((i) => !primaryPaths.has(i.to));
  const secondaryMtproxyl = visibleMtproxyl.filter((i) => !primaryPaths.has(i.to));
  const secondaryActive = [...secondaryPanel, ...secondaryMtproxyl].some((i) => isNavItemActive(i.to, pathname));

  useEffect(() => {
    setMoreOpen(false);
    setRailMoreOpen(false);
  }, [pathname]);

  const railRef = useRef<HTMLDivElement>(null);
  useOverlay(railRef, railMoreOpen, () => setRailMoreOpen(false));

  useEffect(() => {
    if (!mobile) setMoreOpen(false);
    if (mobile || desktop) setRailMoreOpen(false);
  }, [mobile, desktop]);

  useEffect(() => {
    const focusSearch = () => {
      const inputs = Array.from(document.querySelectorAll<HTMLInputElement>('input[data-nav-search="true"]'));
      const visible = inputs.find((el) => el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden');
      if (visible) {
        visible.focus();
        visible.select();
        return true;
      }
      return false;
    };
    let pendingFocus: number | undefined;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.defaultPrevented || e.isComposing) return;
      const isCtrlK = (e.ctrlKey || e.metaKey) && !e.altKey && e.key.toLowerCase() === 'k';
      const target = e.target as HTMLElement | null;
      const inEditable = Boolean(target && (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA' || target.tagName === 'SELECT' || target.isContentEditable));
      const isSlash = e.key === '/' && !e.ctrlKey && !e.metaKey && !e.altKey && !inEditable && !document.querySelector('[role="dialog"]');
      if (!isCtrlK && !isSlash) return;
      const modal = document.querySelector('[aria-modal="true"]');
      if (modal && !modal.querySelector('[data-nav-search]')) return;
      e.preventDefault();
      if (focusSearch()) return;
      if (window.innerWidth < 600) setMoreOpen(true);
      else if (window.innerWidth < 1180) setRailMoreOpen(true);
      window.clearTimeout(pendingFocus);
      pendingFocus = window.setTimeout(focusSearch, 40);
    };
    window.addEventListener('keydown', onKeyDown);
    return () => { window.clearTimeout(pendingFocus); window.removeEventListener('keydown', onKeyDown); };
  }, [pathname]);

  return (
    <div className="flex min-h-dvh min-[600px]:flex-row">
      {desktop && <FullSidebar panelItems={visiblePanel} mtproxylItems={visibleMtproxyl} />}

      {!mobile && !desktop && <aside className="sticky top-0 z-30 hidden h-dvh w-[96px] shrink-0 flex-col items-center border-r border-border bg-surface px-1 py-3 min-[600px]:flex min-[1180px]:hidden">
        <BrandMark compact />
        <div className="mt-2"><NotificationBell /></div>
        <nav className="mt-3 flex w-full flex-col items-center gap-1.5" aria-label="Основные разделы">
          {primary.map((item) => (
            <RailLink key={item.to} item={item} active={isNavItemActive(item.to, pathname)} />
          ))}
        </nav>
        <button
          type="button"
          className={cn(
            'tap-target mt-auto flex w-full flex-col items-center justify-center gap-0.5 rounded-lg py-1.5 text-[10px] font-semibold text-text-faint transition-colors hover:bg-surface-2 hover:text-text',
            (secondaryActive || railMoreOpen) && 'bg-accent/14 text-accent',
          )}
          aria-label="Ещё разделы"
          aria-haspopup="dialog"
          aria-expanded={railMoreOpen}
          onClick={() => setRailMoreOpen((v) => !v)}
        >
          <MoreHorizontal size={20} aria-hidden="true" />
          <span aria-hidden="true">Ещё</span>
        </button>
        {railMoreOpen && (
          <>
            <button type="button" className="fixed inset-0 z-30 cursor-default" aria-label="Закрыть" onClick={() => setRailMoreOpen(false)} />
            <div ref={railRef} tabIndex={-1} role="dialog" aria-modal="true" aria-label="Разделы" className="fixed bottom-3 left-[104px] z-40 max-h-[85dvh] w-72 overflow-y-auto overscroll-contain rounded-xl border border-border bg-surface p-2 shadow-2xl">
              <SecondaryLinks
                panelItems={secondaryPanel}
                mtproxylItems={secondaryMtproxyl}
                allPanel={visiblePanel}
                allBridge={visibleMtproxyl}
                onNavigate={() => setRailMoreOpen(false)}
              />
            </div>
          </>
        )}
      </aside>}

      <div className="flex min-w-0 flex-1 flex-col">
        {mobile && <div className="sticky top-0 z-20 flex items-center gap-2 border-b border-border bg-surface px-4 pb-2 pt-[calc(0.5rem+env(safe-area-inset-top))] min-[600px]:hidden">
          <BrandMark compact />
          <PanelTitle />
          <NotificationBell />
        </div>}
        <main id="panel-content" tabIndex={-1} className="min-w-0 flex-1 pb-[76px] min-[600px]:pb-0">{children}</main>
        {mobile && <nav
          className="fixed inset-x-0 bottom-0 z-40 flex min-h-[60px] border-t border-border bg-surface pb-safe min-[600px]:hidden"
          style={{ bottom: keyboardInset }}
          aria-label="Основные разделы"
        >
          {primary.map((item) => (
            <BottomLink key={item.to} item={item} active={isNavItemActive(item.to, pathname)} />
          ))}
          <button
            type="button"
            className={cn(
              'tap-target flex flex-auto flex-col items-center justify-center gap-0.5 py-1 text-[10px] font-semibold',
              secondaryActive || moreOpen ? 'text-accent' : 'text-text-faint',
            )}
            aria-label="Ещё разделы"
            aria-haspopup="dialog"
            aria-expanded={moreOpen}
            onClick={() => setMoreOpen(true)}
          >
            <span className={cn('flex h-7 min-w-10 items-center justify-center rounded-lg', (secondaryActive || moreOpen) && 'bg-accent/14')}>
              <MoreHorizontal size={20} aria-hidden="true" />
            </span>
            Ещё
          </button>
        </nav>}
      </div>

      <Dialog open={moreOpen} onClose={() => setMoreOpen(false)}>
        <DialogContent className="lg:max-w-md">
          <div className="mb-2 flex items-center justify-between">
            <h2 className="text-[15px] font-bold text-text">Разделы</h2>
            <button type="button" onClick={() => setMoreOpen(false)} className="tap-target -mr-2 flex items-center justify-center rounded-lg text-text-muted hover:bg-surface-2 hover:text-text" aria-label="Закрыть">
              <X size={18} aria-hidden="true" />
            </button>
          </div>
          <SecondaryLinks
            panelItems={secondaryPanel}
            mtproxylItems={secondaryMtproxyl}
            allPanel={visiblePanel}
            allBridge={visibleMtproxyl}
            onNavigate={() => setMoreOpen(false)}
          />
        </DialogContent>
      </Dialog>
    </div>
  );
}

function PanelTitle() {
  const { branding } = useBranding();
  return <span className="min-w-0 flex-1 truncate text-[15px] font-bold text-text" title={branding.panel_name}>{branding.panel_name}</span>;
}

function BrandMark({ compact = false }: { compact?: boolean }) {
  const { branding } = useBranding();
  const initial = (branding.panel_name || 'M').trim().charAt(0).toUpperCase();
  return (
    <span
      className={cn('brand-gradient flex shrink-0 items-center justify-center rounded-xl font-extrabold text-brand-text', compact ? 'h-8 w-8 text-sm' : 'h-10 w-10 text-base')}
      aria-hidden="true"
    >
      {initial}
    </span>
  );
}

function FullSidebar({ panelItems, mtproxylItems: mtItems }: { panelItems: NavItem[]; mtproxylItems: NavItem[] }) {
  const { branding } = useBranding();
  const { engineKind, mode, enabled } = useMtproxyl();
  return (
    <aside className="sticky top-0 z-30 hidden h-dvh w-[276px] shrink-0 flex-col border-r border-border bg-surface px-3 py-4 min-[1180px]:flex">
      <div className="flex items-center gap-2.5 px-2.5 pb-4">
        <BrandMark />
        <div className="min-w-0 flex-1">
          <div title={branding.panel_name} className="truncate text-sm font-bold text-text">{branding.panel_name}</div>
          {enabled && mode && <div className="mt-0.5 text-meta text-text-muted">
            {engineKind === 'mtdd' ? 'mtdd' : 'Telemt'} · {mode === 'manager' ? 'Manager' : 'Reanimator'}
          </div>}
        </div>
        <NotificationBell />
      </div>
      <SectionList panel={panelItems} bridge={mtItems} />
      <SidebarFooter />
    </aside>
  );
}

function SidebarFooter() {
  const { logout, username } = useAuth();
  const { theme, setTheme } = useTheme();
  return (
    <div className="mt-2 flex shrink-0 flex-col gap-0.5 border-t border-border pt-2">
      <div className="truncate px-2.5 text-meta text-text-muted">{username}</div>
      <label className="flex min-h-[38px] items-center gap-3 rounded-lg px-2.5 text-[13.5px] text-text-muted transition-colors hover:bg-surface-2 hover:text-text focus-within:ring-2 focus-within:ring-focus-ring/60">
        <Palette size={18} className="shrink-0" aria-hidden="true" />
        <span className="sr-only">Тема</span>
        <select
          value={theme}
          onChange={(e) => {
            if (isTheme(e.target.value)) setTheme(e.target.value);
          }}
          className="min-h-[30px] w-full min-w-0 cursor-pointer rounded-md bg-transparent text-[13.5px] text-inherit focus:outline-none"
          aria-label="Тема оформления"
        >
          {THEMES.map((value) => (
            <option key={value} value={value} className="bg-surface text-text">{THEME_LABELS[value]}</option>
          ))}
        </select>
      </label>
      <button
        type="button"
        onClick={logout}
        className="flex min-h-[38px] w-full items-center gap-3 rounded-lg px-2.5 text-[13.5px] text-text-muted transition-colors hover:bg-surface-2 hover:text-error"
      >
        <LogOut size={18} className="shrink-0" aria-hidden="true" />
        Выйти
      </button>
    </div>
  );
}

function RailLink({ item, active }: { item: NavItem; active: boolean }) {
  const { to, label, icon: Icon } = item;
  return (
    <Link
      to={to}
      title={label}
      aria-label={label}
      aria-current={active ? 'page' : undefined}
      className={cn(
        'tap-target flex w-full flex-col items-center justify-center gap-0.5 rounded-lg px-0.5 py-1.5 text-[10px] font-semibold leading-tight text-text-faint transition-colors hover:bg-surface-2 hover:text-text',
        active && 'bg-accent/14 text-accent',
      )}
    >
      <Icon size={19} aria-hidden="true" />
      <span aria-hidden="true" className="max-w-full text-center leading-tight wrap-anywhere">{label}</span>
    </Link>
  );
}

function BottomLink({ item, active }: { item: NavItem; active: boolean }) {
  const { to, label, icon: Icon } = item;
  return (
    <Link
      to={to}
      aria-label={label}
      className={cn('tap-target flex flex-auto flex-col items-center justify-center gap-0.5 py-1 text-[10px] font-semibold', active ? 'text-accent' : 'text-text-faint')}
      aria-current={active ? 'page' : undefined}
    >
      <span className={cn('flex h-7 min-w-10 items-center justify-center rounded-lg', active && 'bg-accent/14')}>
        <Icon size={20} aria-hidden="true" />
      </span>
      <span className="max-w-full truncate px-1">{label}</span>
    </Link>
  );
}

function SecondaryLinks({
  panelItems,
  mtproxylItems: mtItems,
  allPanel,
  allBridge,
  onNavigate,
}: {
  panelItems: NavItem[];
  mtproxylItems: NavItem[];
  allPanel: NavItem[];
  allBridge: NavItem[];
  onNavigate: () => void;
}) {
  return (
    <div className="flex flex-col gap-1">
      <SectionList panel={panelItems} bridge={mtItems} allPanel={allPanel} allBridge={allBridge} onNavigate={onNavigate} compact />
      <SidebarFooter />
    </div>
  );
}
