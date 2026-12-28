import { useMediaQuery } from '@/hooks/useMediaQuery';
import { useRef, useEffect } from 'react';
import { SectionList } from './SectionList';
import { useOverlay } from '@/hooks/useOverlay';
import { NavLink } from 'react-router-dom';
import { LogOut, X, Palette } from 'lucide-react';
import { panelItems, mtproxylItems, primaryItems } from './nav';
import { cn } from '@/lib/utils';
import { useAuth } from '@/hooks/useAuth';
import { useTheme, THEMES, THEME_LABELS, isTheme } from '@/hooks/useTheme';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { useBranding } from '@/hooks/useBranding';
import { NotificationBell } from '@/components/NotificationBell';

interface SidebarProps {
  isOpen?: boolean;
  onClose?: () => void;
}

export function Sidebar({ isOpen = false, onClose }: SidebarProps) {
  const desktop = useMediaQuery('(min-width: 64rem)');
  const { logout, username } = useAuth();
  const { theme, setTheme } = useTheme();
  const { enabled: mtproxylEnabled, mode: mtproxylMode, engineKind, toolsOnly } = useMtproxyl();
  const { branding } = useBranding();
  const panel = useRef<HTMLElement>(null);
  useOverlay(panel, isOpen, onClose);
  useEffect(() => {
    if (!isOpen) return;
    const screen = window.matchMedia('(min-width: 1024px)');
    const onDesktop = () => { if (screen.matches) onClose?.(); };
    screen.addEventListener('change', onDesktop);
    return () => screen.removeEventListener('change', onDesktop);
  }, [isOpen, onClose]);

  if (!desktop && !isOpen) return null;

  return (
    <>
      {/* Mobile overlay */}
      {isOpen && (
        <div
          className="fixed inset-0 bg-scrim/60 z-40 lg:hidden"
          onClick={onClose}
          aria-hidden="true"
        />
      )}

      {/* Sidebar */}
      <aside ref={panel} tabIndex={-1} role={isOpen ? 'dialog' : undefined}
        aria-modal={isOpen || undefined} aria-label="Разделы" className={cn(
        "w-[min(288px,90vw)] h-dvh bg-surface border-r border-border flex flex-col fixed left-0 top-0 z-50 transition-transform duration-150",
        "lg:translate-x-0 lg:visible",
        isOpen ? "translate-x-0" : "invisible -translate-x-full"
      )}>
        <div className="p-4 border-b border-border flex items-center justify-between gap-2">
          <div className="min-w-0 flex-1">
            <div
              className="text-[15px] font-extrabold text-text tracking-tight truncate"
              title={branding.panel_name}
            >
              {branding.panel_name}
            </div>
            {mtproxylEnabled && mtproxylMode && (
              <div className="mt-0.5 text-meta text-text-muted">
                {engineKind === 'mtdd' ? 'mtdd' : 'Telemt'} · {mtproxylMode === 'manager' ? 'Manager' : 'Reanimator'}
              </div>
            )}
          </div>
          {desktop && <NotificationBell />}
          <button
            type="button"
            onClick={onClose}
            className="lg:hidden tap-target flex items-center justify-center rounded-lg text-text-muted hover:bg-surface-2 hover:text-text"
            aria-label="Закрыть меню"
          >
            <X size={20} aria-hidden="true" />
          </button>
        </div>

        <div className="flex min-h-0 flex-1 flex-col p-3">
          <SectionList panel={panelItems(engineKind, toolsOnly)} bridge={mtproxylItems(mtproxylEnabled, mtproxylMode, engineKind, toolsOnly)}
            onNavigate={onClose} />
        </div>

        <div className="p-3 border-t border-border">
          <div className="text-micro text-text-faint mb-1 px-3 truncate">
            {username}
          </div>
          <label className="flex items-center gap-3 px-3 py-1.5 rounded-lg text-[13.5px] text-text-muted hover:text-text hover:bg-surface-2 w-full transition-colors focus-within:ring-2 focus-within:ring-focus-ring/60">
            <Palette size={18} className="shrink-0" aria-hidden="true" />
            <span className="sr-only">Тема</span>
            <select
              value={theme}
              onChange={(e) => {
                if (isTheme(e.target.value)) setTheme(e.target.value);
              }}
              className="min-h-[32px] w-full min-w-0 cursor-pointer rounded-md bg-transparent text-[13.5px] text-inherit focus:outline-none"
              aria-label="Тема оформления"
            >
              {THEMES.map((value) => (
                <option key={value} value={value} className="bg-surface text-text">{THEME_LABELS[value]}</option>
              ))}
            </select>
          </label>
          <a
            href="https://github.com/Liafanx/MTProxyL"
            target="_blank"
            rel="noopener noreferrer"
            className="flex min-h-[40px] items-center gap-3 px-3 py-2 rounded-lg text-[13.5px] text-text-muted hover:text-text hover:bg-surface-2 w-full transition-colors"
          >
            <svg aria-hidden="true" xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M15 22v-4a4.8 4.8 0 0 0-1-3.5c3 0 6-2 6-5.5.08-1.25-.27-2.48-1-3.5.28-1.15.28-2.35 0-3.5 0 0-1 0-3 1.5-2.64-.5-5.36-.5-8 0C6 2 5 2 5 2c-.3 1.15-.3 2.35 0 3.5A5.403 5.403 0 0 0 4 9c0 3.5 3 5.5 6 5.5-.39.49-.68 1.05-.85 1.65S8.93 17.38 9 18v4"/><path d="M9 18c-4.51 2-5-2-7-2"/></svg>
            GitHub
          </a>
          <button
            type="button"
            onClick={logout}
            className="flex min-h-[40px] items-center gap-3 px-3 py-2 rounded-lg text-[13.5px] text-text-muted hover:text-error hover:bg-surface-2 w-full transition-colors"
          >
            <LogOut size={18} aria-hidden="true" />
            Выйти
          </button>
        </div>
      </aside>
    </>
  );
}

// Mobile bottom navigation
export function BottomNav() {
  const { engineKind, toolsOnly, enabled, mode } = useMtproxyl();
  const navItems = primaryItems(enabled, mode, engineKind, toolsOnly);

  return (
    <nav className="lg:hidden fixed bottom-0 left-0 right-0 bg-surface border-t border-border z-30 pb-safe" aria-label="Основные разделы">
      <div className="flex min-h-[60px] items-stretch">
        {navItems.map(({ to, icon: Icon, label }) => (
          <NavLink
            key={to}
            to={to}
            end={to === '/'}
            className={({ isActive }) =>
              cn(
                'tap-target flex flex-auto flex-col items-center justify-center gap-0.5 py-1 text-[10px] font-semibold transition-colors min-w-0',
                isActive ? 'text-accent' : 'text-text-faint'
              )
            }
          >
            {({ isActive }) => (
              <>
                <span className={cn('flex h-7 min-w-10 items-center justify-center rounded-lg', isActive && 'bg-accent/14')}>
                  <Icon size={20} aria-hidden="true" />
                </span>
                <span className="truncate max-w-full">{label}</span>
              </>
            )}
          </NavLink>
        ))}
      </div>
    </nav>
  );
}
