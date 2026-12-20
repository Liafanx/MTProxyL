import { Component, Suspense, type ReactNode } from 'react';
import { Link, Outlet, useLocation } from 'react-router-dom';
import { useMtproxyl } from '@/hooks/useMtproxyl';
import { ErrorAlert } from '@/components/ErrorAlert';
import { needsEngine, isNavItemActive, isTelemtOnlyPath, MTPROXYL_NAV_ITEMS, mtproxylItems } from './nav';

class SectionBoundary extends Component<{ children: ReactNode }, { failed: boolean }> {
  state = { failed: false };
  static getDerivedStateFromError() { return { failed: true }; }

  render() {
    return this.state.failed ? (
      <div className="p-4 lg:p-6">
        <ErrorAlert message="Не удалось открыть раздел. Обновите страницу, чтобы повторить загрузку." onRetry={() => window.location.reload()} />
      </div>
    ) : this.props.children;
  }
}

function Loading({ children }: { children: ReactNode }) {
  return <div role="status" className="p-4 lg:p-6 text-sm text-text-secondary">{children}</div>;
}

export function EngineGuardedOutlet() {
  const { pathname } = useLocation();
  const { engineKind, mode, enabled, toolsOnly, loading, error, refresh } = useMtproxyl();
  if (loading) return <Loading>Определяем режим и движок…</Loading>;
  if (error && !mode && pathname !== '/panel-settings') {
    return <div className="p-4 lg:p-6"><ErrorAlert message={error} onRetry={refresh} /></div>;
  }

  const item = MTPROXYL_NAV_ITEMS.find(i => isNavItemActive(i.to, pathname));
  const engineBlocked = isTelemtOnlyPath(pathname, engineKind, mode);
  const noTarget = toolsOnly && needsEngine(pathname);
  if (noTarget || engineBlocked || (item && !mtproxylItems(enabled, mode, engineKind).includes(item))) {
    const message = noTarget ? 'В режиме «Только инструменты» нет управляемого движка'
      : item && !enabled ? 'Интеграция с MTProxyL отключена'
      : !engineBlocked ? 'Раздел доступен только в режиме Manager'
      : engineKind === 'mtdd' ? 'У mtdd этого раздела нет' : 'Раздел только для движка mtdd';
    return (
      <div className="p-4 lg:p-6">
        <div className="rounded-xl border border-dashed border-border-strong bg-surface px-4 py-4">
          <h1 className="text-base font-semibold text-text">{message}</h1>
          <Link to="/" className="mt-2 inline-flex text-sm text-accent hover:underline">На дашборд</Link>
        </div>
      </div>
    );
  }
  return (
    <SectionBoundary key={pathname}>
      <Suspense fallback={<Loading>Открываем раздел…</Loading>}>
        <Outlet />
      </Suspense>
    </SectionBoundary>
  );
}
