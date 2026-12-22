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
  const [moreOpen, setMoreOpen] = useState(false);
  const [railMoreOpen, setRailMoreOpen] = useState(false);
  const primary = primaryItems(enabled, mode, engineKind, toolsOnly);
  const visiblePanel = panelItems(engineKind, toolsOnly);
  const primaryPaths = new Set(primary.map((i) => i.to));
  const secondaryPanel = visiblePanel.filter((i) => !primaryPaths.has(i.to));
  const secondaryMtproxyl = mtproxylItems(enabled, mode, engineKind, toolsOnly).filter((i) => !primaryPaths.has(i.to));
  const secondaryActive = [...secondaryPanel, ...secondaryMtproxyl].some((i) => isNavItemActive(i.to, pathname));

  useEffect(() => {
    setMoreOpen(false);
    setRailMoreOpen(false);
  }, [pathname]);

  const railRef = useRef<HTMLDivElement>(null);
  useOverlay(railRef, railMoreOpen, () => setRailMoreOpen(false));

  useEffect(() => {
    const change = () => {
      if (window.innerWidth >= 600) setMoreOpen(false);
      if (window.innerWidth < 600 || window.innerWidth >= 1180) setRailMoreOpen(false);
    };
    window.addEventListener('resize', change);
    return () => window.removeEventListener('resize', change);
  }, []);

  return (
    <div className="flex min-h-dvh min-[600px]:flex-row">
      <FullSidebar panelItems={visiblePanel} mtproxylItems={mtproxylItems(enabled, mode, engineKind, toolsOnly)} />

      <aside className="sticky top-0 z-30 hidden h-dvh w-16 shrink-0 flex-col items-center border-r border-border bg-surface py-3 min-[600px]:flex min-[1180px]:hidden">
        <BrandMark compact />
        <div className="mt-2"><NotificationBell /></div>
        <nav className="mt-3 flex flex-col gap-2" aria-label="Основные разделы">
          {primary.map((item) => (
            <RailLink key={item.to} item={item} active={isNavItemActive(item.to, pathname)} />
          ))}
        </nav>
        <button
          type="button"
          className={cn(
            'tap-target mt-auto flex w-11 items-center justify-center rounded-lg text-text-faint transition-colors hover:bg-surface-2 hover:text-text',
            (secondaryActive || railMoreOpen) && 'bg-accent/14 text-accent',
          )}
          aria-label="Ещё разделы"
          aria-haspopup="dialog"
          aria-expanded={railMoreOpen}
          onClick={() => setRailMoreOpen((v) => !v)}
        >
          <MoreHorizontal size={20} />
        </button>
        {railMoreOpen && (
          <>
            <button type="button" className="fixed inset-0 z-30 cursor-default" aria-label="Закрыть" onClick={() => setRailMoreOpen(false)} />
            <div ref={railRef} tabIndex={-1} role="dialog" aria-modal="true" aria-label="Разделы" className="fixed bottom-3 left-[72px] z-40 max-h-[85dvh] w-72 overflow-y-auto rounded-xl border border-border bg-surface p-2 shadow-2xl">
              <SecondaryLinks panelItems={secondaryPanel} mtproxylItems={secondaryMtproxyl} onNavigate={() => setRailMoreOpen(false)} />
            </div>
          </>
        )}
      </aside>

      <div className="flex min-w-0 flex-1 flex-col">
        <div className="sticky top-0 z-20 flex items-center gap-2 border-b border-border bg-surface px-4 pb-2 pt-[calc(0.5rem+env(safe-area-inset-top))] min-[600px]:hidden">
          <BrandMark compact />
          <PanelTitle />
          <NotificationBell />
        </div>
        <main id="panel-content" tabIndex={-1} className="min-w-0 flex-1 pb-[76px] min-[600px]:pb-0">{children}</main>
        <nav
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
              <MoreHorizontal size={20} />
            </span>
            Ещё
          </button>
        </nav>
      </div>

      <Dialog open={moreOpen} onClose={() => setMoreOpen(false)}>
        <DialogContent className="lg:max-w-md">
          <div className="mb-2 flex items-center justify-between">
            <h2 className="text-[15px] font-bold text-text">Разделы</h2>
            <button type="button" onClick={() => setMoreOpen(false)} className="tap-target -mr-2 flex items-center justify-center rounded-lg text-text-muted hover:bg-surface-2 hover:text-text" aria-label="Закрыть">
              <X size={18} />
            </button>
          </div>
          <SecondaryLinks panelItems={secondaryPanel} mtproxylItems={secondaryMtproxyl} onNavigate={() => setMoreOpen(false)} />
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
      <label className="flex min-h-[38px] items-center gap-3 rounded-lg px-2.5 text-[13.5px] text-text-muted transition-colors hover:bg-surface-2 hover:text-text">
        <Palette size={18} className="shrink-0" />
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
        onClick={logout}
        className="flex min-h-[38px] w-full items-center gap-3 rounded-lg px-2.5 text-[13.5px] text-text-muted transition-colors hover:bg-surface-2 hover:text-error"
      >
        <LogOut size={18} className="shrink-0" />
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
      className={cn('tap-target flex w-11 items-center justify-center rounded-lg text-text-faint transition-colors hover:bg-surface-2 hover:text-text', active && 'bg-accent/14 text-accent')}
    >
      <Icon size={20} />
    </Link>
  );
}

function BottomLink({ item, active }: { item: NavItem; active: boolean }) {
  const { to, label, icon: Icon } = item;
  return (
    <Link
      to={to}
      className={cn('tap-target flex flex-auto flex-col items-center justify-center gap-0.5 py-1 text-[10px] font-semibold', active ? 'text-accent' : 'text-text-faint')}
      aria-current={active ? 'page' : undefined}
    >
      <span className={cn('flex h-7 min-w-10 items-center justify-center rounded-lg', active && 'bg-accent/14')}>
        <Icon size={20} />
      </span>
      <span className="max-w-full truncate px-1">{label}</span>
    </Link>
  );
}

function SecondaryLinks({ panelItems, mtproxylItems: mtItems, onNavigate }: { panelItems: NavItem[]; mtproxylItems: NavItem[]; onNavigate: () => void }) {
  return (
    <div className="flex flex-col gap-1">
      <SectionList panel={panelItems} bridge={mtItems} onNavigate={onNavigate} compact />
      <SidebarFooter />
    </div>
  );
}
