import { useMediaQuery } from '@/hooks/useMediaQuery';
import { NotificationBell } from '@/components/NotificationBell';
import { useEffect, useState } from 'react';
import { Navigate, useLocation, useNavigationType } from 'react-router-dom';
import { Sidebar, BottomNav } from './Sidebar';
import { Shell } from './Shell';
import { EngineGuardedOutlet } from './EngineGuardedOutlet';
import { useNavLayout } from '@/hooks/useNavLayout';
import { useAuth } from '@/hooks/useAuth';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { Menu, AlertTriangle } from 'lucide-react';
import { useBranding } from '@/hooks/useBranding';
import { activePanelBackgroundURL } from '@/lib/api';

export function AppLayout() {
  const { username, loading } = useAuth();
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const { pathname, state } = useLocation();
  const navigationType = useNavigationType();
  // Показываем на всех страницах, а не только на дашборде: несоответствие
  // адреса API одинаково искажает и пользователей, и телеметрию, и статус.
  const { apiMismatch } = useMtproxyl();
  const { branding } = useBranding();
  const { layout } = useNavLayout();
  const desktop = useMediaQuery('(min-width: 64rem)');
  const backgroundURL = activePanelBackgroundURL(branding);

  // При переходе в другой раздел сбрасываем прокрутку наверх, чтобы новая
  // страница не открывалась внизу на уровне скролла предыдущего раздела.
  // При возврате «Назад» (POP) или явном restoreScroll даём странице самой
  // восстановить позицию списка.
  useEffect(() => {
    const restore = Boolean((state as { restoreScroll?: boolean } | null)?.restoreScroll);
    if (navigationType === 'POP' || restore) return;
    window.scrollTo(0, 0);
    document.documentElement.scrollTop = 0;
    document.body.scrollTop = 0;
    document.getElementById('panel-content')?.focus({ preventScroll: true });
  }, [pathname, navigationType, state]);

  useEffect(() => {
    if (layout !== 'classic') return;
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
      if ((!isCtrlK && !isSlash) || document.querySelector('[aria-modal="true"]:not(aside)')) return;
      e.preventDefault();
      if (focusSearch()) return;
      setSidebarOpen(true);
      window.clearTimeout(pendingFocus);
      pendingFocus = window.setTimeout(focusSearch, 60);
    };
    window.addEventListener('keydown', onKeyDown);
    return () => { window.clearTimeout(pendingFocus); window.removeEventListener('keydown', onKeyDown); };
  }, [layout]);

  if (loading) {
    return (
      <div className="h-screen flex items-center justify-center bg-background">
        <div className="w-6 h-6 border-2 border-accent border-t-transparent rounded-full animate-spin" />
      </div>
    );
  }

  if (!username) {
    return <Navigate to="/login" replace />;
  }

  const mismatch = apiMismatch && (
    <div className="m-4 rounded-lg border border-error/40 bg-error/10 p-4 flex items-start gap-3">
      <AlertTriangle size={18} className="text-error shrink-0 mt-0.5" />
      <div className="min-w-0 space-y-1">
        <p className="text-sm text-text">Данные могут быть от другого движка</p>
        <p className="text-sm text-text-muted break-words">{apiMismatch}</p>
      </div>
    </div>
  );
  const backgroundClass = `bg-bg bg-cover bg-center bg-fixed ${backgroundURL ? 'panel-background' : ''}`;
  const backgroundStyle = backgroundURL
    ? { backgroundImage: `linear-gradient(rgb(var(--bg) / 0.72), rgb(var(--bg) / 0.84)), url("${backgroundURL}")` }
    : undefined;

  const skipLink = (
    <a className="sr-only focus:not-sr-only focus:fixed focus:left-2 focus:top-2 focus:z-50 focus:rounded-lg focus:bg-surface focus:p-3 focus:text-accent"
      href="#panel-content">К содержимому</a>
  );

  if (layout === 'modern') {
    return (
      <div className={`min-h-dvh ${backgroundClass}`} style={backgroundStyle}>
        {skipLink}
        <Shell>
          {mismatch}
          <EngineGuardedOutlet />
        </Shell>
      </div>
    );
  }

  return (
    <div className={`flex min-h-screen ${backgroundClass}`} style={backgroundStyle}>
      {skipLink}
      <Sidebar isOpen={sidebarOpen} onClose={() => setSidebarOpen(false)} />

      <main id="panel-content" tabIndex={-1} className="flex-1 min-w-0 lg:ml-[288px] pb-16 lg:pb-0">
        <div className="lg:hidden sticky top-0 z-20 bg-surface border-b border-border px-4 pb-2 flex items-center gap-2 pt-[calc(0.5rem+env(safe-area-inset-top))]">
          <button
            onClick={() => setSidebarOpen(true)}
            className="tap-target -ml-2 flex items-center justify-center rounded-lg text-text-muted hover:bg-surface-2 hover:text-text"
            aria-label="Открыть меню" aria-haspopup="dialog" aria-expanded={sidebarOpen}
          >
            <Menu size={20} />
          </button>
          <span className="text-[15px] font-bold text-text truncate flex-1" title={branding.panel_name}>
            {branding.panel_name}
          </span>
          {!desktop && <NotificationBell />}
        </div>

        {mismatch}

        <EngineGuardedOutlet />
      </main>

      {!desktop && <BottomNav />}
    </div>
  );
}
