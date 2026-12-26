import type { LucideIcon } from 'lucide-react';
import { LayoutDashboard, Users, Activity, Shield, Network, Settings, ArrowUpCircle, ScrollText, ToggleLeft, Globe, Globe2, Archive, ShieldAlert, MapPin, Route, SlidersHorizontal, Gauge, FileCode, Puzzle, Radar, Wrench, Bot, Waypoints, ShieldBan, PanelTop, Cable, KeyRound, Router, Fingerprint, ScanSearch, History, WandSparkles, Stethoscope, Link2, ShieldCheck, Bell } from 'lucide-react';

export type NavGroup = 'Доступ и WEB' | 'Защита и скорость' | 'Туннели и маршруты' | 'Диагностика' | 'Система';

export const MTPROXYL_GROUP_ORDER: NavGroup[] = [
  'Доступ и WEB',
  'Защита и скорость',
  'Туннели и маршруты',
  'Диагностика',
  'Система',
];

export interface NavItem {
  to: string;
  icon: LucideIcon;
  label: string;
  /** Группа в боковом меню MTProxyL. */
  group?: NavGroup;
  /** Раздел требует владения конфигом движка (режим Manager). */
  managerOnly?: boolean;
  /** Раздел имеет смысл только для движка telemt: у mtdd его нет. */
  telemtOnly?: boolean;
  /** Исключение из telemtOnly: у mtdd в режиме Manager раздел есть (маршруты mtdd 1.0.0+). */
  mtddManager?: boolean;
  /** Раздел только для движка mtdd. */
  mtddOnly?: boolean;
  mtddAny?: boolean;
  /** Показывается в нижних табах и на рельсе. */
  primary?: boolean;
}

export const PANEL_NAV_ITEMS: NavItem[] = [
  { to: '/', icon: LayoutDashboard, label: 'Дашборд', primary: true },
  { to: '/users', icon: Users, label: 'Пользователи', primary: true },
  { to: '/runtime', icon: Activity, label: 'Телеметрия', telemtOnly: true, primary: true },
  { to: '/security', icon: Shield, label: 'Безопасность', telemtOnly: true },
  { to: '/upstreams', icon: Network, label: 'Апстримы и DC', telemtOnly: true },
  { to: '/config', icon: Settings, label: 'Конфигурация', telemtOnly: true },
  { to: '/panel-settings', icon: PanelTop, label: 'Настройки панели' },
  { to: '/update', icon: ArrowUpCircle, label: 'Обновление' },
  { to: '/logs', icon: ScrollText, label: 'Логи' },
];

// Показываются только при включённом мосте MTProxyL.
export const MTPROXYL_NAV_ITEMS: NavItem[] = [
  { to: '/mode', icon: ToggleLeft, label: 'Режим работы', group: 'Доступ и WEB' },
  { to: '/proxy-settings', icon: SlidersHorizontal, label: 'Настройки прокси', group: 'Доступ и WEB', managerOnly: true, telemtOnly: true, mtddManager: true },
  { to: '/selfmask', icon: Globe, label: 'Selfmask', group: 'Доступ и WEB' },
  { to: '/web', icon: Globe2, label: 'WEB Proxy', group: 'Доступ и WEB' },
  { to: '/certs', icon: ShieldCheck, label: 'Сертификаты', group: 'Доступ и WEB' },
  { to: '/traffic', icon: Gauge, label: 'Трафик', group: 'Доступ и WEB', primary: true },

  { to: '/nft', icon: ShieldAlert, label: 'Лимитер и защита', group: 'Защита и скорость' },
  { to: '/shaping', icon: Gauge, label: 'Ограничение скорости', group: 'Защита и скорость' },
  { to: '/geoblock', icon: MapPin, label: 'Блокировка стран', group: 'Защита и скорость' },
  { to: '/ipblock', icon: ShieldBan, label: 'Блокировка IP адресов', group: 'Защита и скорость' },
  { to: '/mtdd-ips', icon: Fingerprint, label: 'Уникальные IP (mtdd)', group: 'Защита и скорость', mtddOnly: true },
  { to: '/mtdd-suspects', icon: ScanSearch, label: 'Подозрительные адреса (mtdd)', group: 'Защита и скорость', mtddOnly: true },

  { to: '/vless', icon: Link2, label: 'Telegram через VLESS', group: 'Туннели и маршруты', managerOnly: true, mtddManager: true },
  { to: '/warp', icon: Waypoints, label: 'Telegram через WARP', group: 'Туннели и маршруты', telemtOnly: true, mtddManager: true },
  { to: '/donor', icon: Cable, label: 'Туннель AWG до донора', group: 'Туннели и маршруты', telemtOnly: true, mtddManager: true },
  { to: '/awg', icon: Router, label: 'Telegram через свой AWG', group: 'Туннели и маршруты', telemtOnly: true, mtddManager: true },
  { to: '/routes', icon: Route, label: 'Маршруты', group: 'Туннели и маршруты', managerOnly: true, telemtOnly: true, mtddManager: true },

  { to: '/doctor', icon: Stethoscope, label: 'MTProxyL Doctor', group: 'Диагностика' },
  { to: '/notifications', icon: Bell, label: 'Уведомления', group: 'Диагностика' },
  { to: '/availability', icon: Radar, label: 'Доступность из России', group: 'Диагностика' },
  { to: '/mtdd-events', icon: History, label: 'Журнал движка (mtdd)', group: 'Диагностика', mtddOnly: true },
  { to: '/changes', icon: History, label: 'Журнал изменений', group: 'Диагностика' },

  { to: '/backups', icon: Archive, label: 'Бэкапы', group: 'Система', managerOnly: true },
  { to: '/expert', icon: SlidersHorizontal, label: 'Экспертные параметры', group: 'Система', managerOnly: true, telemtOnly: true, mtddAny: true },
  { to: '/superexpert', icon: FileCode, label: 'Супер эксперт', group: 'Система', managerOnly: true, telemtOnly: true },
  { to: '/maintenance', icon: Wrench, label: 'Обслуживание', group: 'Система' },
  { to: '/control-api', icon: KeyRound, label: 'API управления', group: 'Система' },
  { to: '/tgbot', icon: Bot, label: 'Телеграм-бот', group: 'Система' },
  { to: '/builder', icon: WandSparkles, label: 'Конструктор установки', group: 'Система' },
  { to: '/addons', icon: Puzzle, label: 'Дополнения', group: 'Система' },
];

export function isNavItemActive(to: string, pathname: string): boolean {
  if (to === '/') return pathname === '/';
  return pathname === to || pathname.startsWith(`${to}/`);
}

/** Есть ли раздел у движка: telemtOnly скрыт при mtdd (кроме mtddManager в Manager), mtddOnly — при telemt. */
export function engineHasItem(i: NavItem, engineKind: string = 'telemt', mode: string = ''): boolean {
  if (engineKind === 'mtdd') return !i.telemtOnly || !!i.mtddAny || (!!i.mtddManager && mode === 'manager');
  return !i.mtddOnly;
}

// Режим «Только инструменты» не привязан к API, пользователям и портам движка.
const hostRoutes = new Set(['/', '/panel-settings', '/update', '/mode', '/builder', '/changes', '/nft', '/ipblock', '/geoblock', '/addons']);

export function needsEngine(path: string) {
  return !hostRoutes.has(path);
}

/** Пункты панели с учётом движка: у mtdd нет телеметрии, безопасности, апстримов и конфига telemt. */
export function panelItems(engineKind: string = 'telemt', toolsOnly = false): NavItem[] {
  return PANEL_NAV_ITEMS.filter((i) => (!toolsOnly || !needsEngine(i.to)) && engineHasItem(i, engineKind));
}

/** Путь, недоступный текущему движку (для заглушки при прямом заходе по URL). */
export function isTelemtOnlyPath(pathname: string, engineKind: string = 'mtdd', mode: string = ''): boolean {
  return [...PANEL_NAV_ITEMS, ...MTPROXYL_NAV_ITEMS].some((i) => !engineHasItem(i, engineKind, mode) && isNavItemActive(i.to, pathname));
}

/** Видимые пункты MTProxyL с учётом режима и движка. */
export function mtproxylItems(enabled: boolean, mode: string, engineKind: string = 'telemt', toolsOnly = false): NavItem[] {
  if (!enabled) return [];
  return MTPROXYL_NAV_ITEMS.filter((i) => (!toolsOnly || !needsEngine(i.to)) && (!i.managerOnly || mode === 'manager' || (engineKind === 'mtdd' && !!i.mtddAny)) && engineHasItem(i, engineKind, mode));
}

/** Первичные пункты для табов и рельсы: до четырёх, «Трафик» только при мосте. */
export function primaryItems(enabled: boolean, mode: string, engineKind: string = 'telemt', toolsOnly = false): NavItem[] {
  if (toolsOnly) return [...panelItems(engineKind, true), ...mtproxylItems(enabled, mode, engineKind, true)]
    .filter(i => ['/', '/mode', '/nft', '/update'].includes(i.to));
  const items = [...panelItems(engineKind), ...mtproxylItems(enabled, mode, engineKind)].filter((i) => i.primary);
  if (!enabled) items.push(PANEL_NAV_ITEMS.find((i) => i.to === '/logs')!);
  return items.slice(0, 4);
}
