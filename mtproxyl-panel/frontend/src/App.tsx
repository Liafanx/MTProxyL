import { lazy, type ReactNode } from 'react';
import { Routes, Route, Navigate, useLocation } from 'react-router-dom';
import { AuthContext, useAuthProvider, useAuth } from '@/hooks/useAuth';
import { WsContext, useWsProvider } from '@/hooks/useWebSocket';
import { ThemeContext, useThemeProvider } from '@/hooks/useTheme';
import { NavLayoutContext, useNavLayoutProvider } from '@/hooks/useNavLayout';
import { AppLayout } from '@/components/layout/AppLayout';
import { LoginPage } from '@/pages/LoginPage';
import { DashboardPage } from '@/pages/DashboardPage';
import { UsersPage } from '@/pages/UsersPage';
import { MtproxylContext, useMtproxylAvailability } from '@/hooks/useMtproxyl';
import { BrandingContext, useBrandingProvider } from '@/hooks/useBranding';
import { ConfirmProvider } from '@/hooks/useConfirm';

const ModePage = lazy(() => import('@/pages/ModePage').then(m => ({ default: m.ModePage })));
const SettingsPage = lazy(() => import('@/pages/SettingsPage').then(m => ({ default: m.SettingsPage })));
const SelfmaskPage = lazy(() => import('@/pages/SelfmaskPage').then(m => ({ default: m.SelfmaskPage })));
const WebPage = lazy(() => import('@/pages/WebPage').then(m => ({ default: m.WebPage })));
const TrafficPage = lazy(() => import('@/pages/TrafficPage').then(m => ({ default: m.TrafficPage })));
const UserDetailPage = lazy(() => import('@/pages/UserDetailPage').then(m => ({ default: m.UserDetailPage })));
const RuntimePage = lazy(() => import('@/pages/RuntimePage').then(m => ({ default: m.RuntimePage })));
const SecurityPage = lazy(() => import('@/pages/SecurityPage').then(m => ({ default: m.SecurityPage })));
const UpstreamsPage = lazy(() => import('@/pages/UpstreamsPage').then(m => ({ default: m.UpstreamsPage })));
const UpdatePage = lazy(() => import('@/pages/UpdatePage').then(m => ({ default: m.UpdatePage })));
const ConfigPage = lazy(() => import('@/pages/ConfigPage').then(m => ({ default: m.ConfigPage })));
const LogsPage = lazy(() => import('@/pages/LogsPage').then(m => ({ default: m.LogsPage })));
const MaintenancePage = lazy(() => import('@/pages/MaintenancePage').then(m => ({ default: m.MaintenancePage })));
const ControlApiPage = lazy(() => import('@/pages/ControlApiPage').then(m => ({ default: m.ControlApiPage })));
const BackupsPage = lazy(() => import('@/pages/BackupsPage').then(m => ({ default: m.BackupsPage })));
const NftPage = lazy(() => import('@/pages/NftPage').then(m => ({ default: m.NftPage })));
const GeoblockPage = lazy(() => import('@/pages/GeoblockPage').then(m => ({ default: m.GeoblockPage })));
const IpBlockPage = lazy(() => import('@/pages/IpBlockPage').then(m => ({ default: m.IpBlockPage })));
const RoutesPage = lazy(() => import('@/pages/RoutesPage').then(m => ({ default: m.RoutesPage })));
const ShapingPage = lazy(() => import('@/pages/ShapingPage').then(m => ({ default: m.ShapingPage })));
const MtddIpsPage = lazy(() => import('@/pages/MtddIpsPage').then(m => ({ default: m.MtddIpsPage })));
const MtddSuspectsPage = lazy(() => import('@/pages/MtddSuspectsPage').then(m => ({ default: m.MtddSuspectsPage })));
const MtddEventsPage = lazy(() => import('@/pages/MtddEventsPage').then(m => ({ default: m.MtddEventsPage })));
const VlessPage = lazy(() => import('@/pages/VlessPage').then(m => ({ default: m.VlessPage })));
const ExpertPage = lazy(() => import('@/pages/ExpertPage').then(m => ({ default: m.ExpertPage })));
const SuperExpertPage = lazy(() => import('@/pages/SuperExpertPage').then(m => ({ default: m.SuperExpertPage })));
const AddonsPage = lazy(() => import('@/pages/AddonsPage').then(m => ({ default: m.AddonsPage })));
const BuilderPage = lazy(() => import("@/pages/BuilderPage"));
const ChangesPage = lazy(() => import("@/pages/ChangesPage"));
const DoctorPage = lazy(() => import("@/pages/DoctorPage"));
const CertsPage = lazy(() => import("@/pages/CertsPage"));
const NotificationsPage = lazy(() => import("@/pages/NotificationsPage"));
const AvailabilityPage = lazy(() => import('@/pages/AvailabilityPage').then(m => ({ default: m.AvailabilityPage })));
const WarpPage = lazy(() => import('@/pages/WarpPage').then(m => ({ default: m.WarpPage })));
const DonorPage = lazy(() => import('@/pages/DonorPage').then(m => ({ default: m.DonorPage })));
const AwgPage = lazy(() => import('@/pages/AwgPage').then(m => ({ default: m.AwgPage })));
const TgbotPage = lazy(() => import('@/pages/TgbotPage').then(m => ({ default: m.TgbotPage })));
const PanelSettingsPage = lazy(() => import('@/pages/PanelSettingsPage').then(m => ({ default: m.PanelSettingsPage })));

function AuthenticatedApp() {
  const { pathname } = useLocation();
  const { username, loading } = useAuth();

  if (loading) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-bg">
        <div role="status" className="text-text-secondary">Проверяем сессию…</div>
      </div>
    );
  }

  if (!username) {
    return <Navigate to="/login" state={{ changes: pathname === "/changes" }} replace />;
  }

  return <Panel key={username} />;
}

function Panel() {
  const mtproxyl = useMtproxylAvailability();
  return (
    <MtproxylContext.Provider value={mtproxyl}>
      <PanelRoutes key={`${mtproxyl.enabled}:${mtproxyl.mode}:${mtproxyl.engineKind}:${mtproxyl.toolsOnly}`} />
    </MtproxylContext.Provider>
  );
}

// Обновления сокета получают подписчики, без пересборки дерева маршрутов.
function LiveData({ children }: { children: ReactNode }) {
  const ws = useWsProvider();
  return <WsContext.Provider value={ws}>{children}</WsContext.Provider>;
}

function PanelRoutes() {
  return (
    <LiveData>
      <Routes>
        <Route element={<AppLayout />}>
          <Route path="/" element={<DashboardPage />} />
          <Route path="/users/:username" element={<UserDetailPage />} />
          <Route path="/users" element={<UsersPage />} />
          <Route path="/runtime" element={<RuntimePage />} />
          <Route path="/security" element={<SecurityPage />} />
          <Route path="/upstreams" element={<UpstreamsPage />} />
          <Route path="/config" element={<ConfigPage />} />
          <Route path="/update" element={<UpdatePage />} />
          <Route path="/logs" element={<LogsPage />} />
          <Route path="/panel-settings" element={<PanelSettingsPage />} />
          <Route path="/mode" element={<ModePage />} />
          <Route path="/proxy-settings" element={<SettingsPage />} />
          <Route path="/maintenance" element={<MaintenancePage />} />
          <Route path="/selfmask" element={<SelfmaskPage />} />
          <Route path="/web" element={<WebPage />} />
          <Route path="/certs" element={<CertsPage />} />
          <Route path="/notifications" element={<NotificationsPage />} />
          <Route path="/control-api" element={<ControlApiPage />} />
          <Route path="/backups" element={<BackupsPage />} />
          <Route path="/nft" element={<NftPage />} />
          <Route path="/geoblock" element={<GeoblockPage />} />
          <Route path="/ipblock" element={<IpBlockPage />} />
          <Route path="/routes" element={<RoutesPage />} />
          <Route path="/traffic" element={<TrafficPage />} />
          <Route path="/shaping" element={<ShapingPage />} />
          <Route path="/mtdd-ips" element={<MtddIpsPage />} />
          <Route path="/mtdd-suspects" element={<MtddSuspectsPage />} />
          <Route path="/mtdd-events" element={<MtddEventsPage />} />
          <Route path="/vless" element={<VlessPage />} />
          <Route path="/expert" element={<ExpertPage />} />
          <Route path="/superexpert" element={<SuperExpertPage />} />
          <Route path="/addons" element={<AddonsPage />} />
          <Route path="/builder" element={<BuilderPage />} />
          <Route path="/changes" element={<ChangesPage />} />
          <Route path="/doctor" element={<DoctorPage />} />
          <Route path="/availability" element={<AvailabilityPage />} />
          <Route path="/warp" element={<WarpPage />} />
          <Route path="/donor" element={<DonorPage />} />
          <Route path="/awg" element={<AwgPage />} />
          <Route path="/tgbot" element={<TgbotPage />} />
          <Route path="*" element={<Navigate to="/" replace />} />
        </Route>
      </Routes>
    </LiveData>
  );
}

export default function App() {
  const auth = useAuthProvider();
  const themeCtx = useThemeProvider(Boolean(auth.username));
  const navCtx = useNavLayoutProvider();
  const branding = useBrandingProvider();

  return (
    <BrandingContext.Provider value={branding}>
      <ThemeContext.Provider value={themeCtx}>
      <NavLayoutContext.Provider value={navCtx}>
        <AuthContext.Provider value={auth}>
          <ConfirmProvider>
            <Routes>
              <Route path="/login" element={<LoginPage />} />
              <Route path="*" element={<AuthenticatedApp />} />
            </Routes>
          </ConfirmProvider>
        </AuthContext.Provider>
      </NavLayoutContext.Provider>
      </ThemeContext.Provider>
    </BrandingContext.Provider>
  );
}
