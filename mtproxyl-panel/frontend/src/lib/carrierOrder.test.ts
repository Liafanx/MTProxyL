import {
  canMoveMtddCarrier,
  canToggleMtddCarrier,
  isValidMtddCarriers,
  moveMtddCarrier,
  mtddAvailableCarriers,
  mtddCarrierLockReason,
  parseMtddCarriers,
  toggleMtddCarrier,
  type MtddCarrier,
} from './carrierOrder';

function assertDeepEqual(actual: unknown, expected: unknown, label?: string) {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e) {
    throw new Error(`${label ? label + ': ' : ''}expected ${e}, got ${a}`);
  }
}

// Все 15 непустых перестановок {websocket, https, webrtc} против правил _mtdd_carriers_valid.
const valid = new Set([
  'websocket',
  'https',
  'websocket,https',
  'https,websocket',
  'websocket,webrtc',
  'webrtc,websocket',
  'websocket,https,webrtc',
  'websocket,webrtc,https',
  'webrtc,websocket,https',
]);
const all: MtddCarrier[] = ['websocket', 'https', 'webrtc'];
const perms: MtddCarrier[][] = [];
for (const a of all) {
  perms.push([a]);
  for (const b of all) {
    if (b === a) continue;
    perms.push([a, b]);
    for (const c of all) {
      if (c === a || c === b) continue;
      perms.push([a, b, c]);
    }
  }
}
for (const p of perms) {
  const key = p.join(',');
  assertDeepEqual(isValidMtddCarriers(p), valid.has(key), `valid(${key})`);
}
assertDeepEqual(isValidMtddCarriers([]), false, 'empty invalid');
assertDeepEqual(isValidMtddCarriers(['websocket', 'websocket']), false, 'duplicate invalid');

assertDeepEqual(parseMtddCarriers(''), ['websocket', 'https']);
assertDeepEqual(parseMtddCarriers('https,websocket'), ['https', 'websocket']);
assertDeepEqual(parseMtddCarriers('websocket,https,webrtc'), ['websocket', 'https', 'webrtc']);
assertDeepEqual(parseMtddCarriers('https,websocket,webrtc'), ['websocket', 'https', 'webrtc']);
assertDeepEqual(parseMtddCarriers('websocket-lanes,https'), ['https']);

// Включение webrtc из https-only или https,websocket поднимает websocket в начало.
assertDeepEqual(toggleMtddCarrier(['https'], 'webrtc'), ['websocket', 'https', 'webrtc']);
assertDeepEqual(toggleMtddCarrier(['https', 'websocket'], 'webrtc'), ['websocket', 'https', 'webrtc']);
assertDeepEqual(toggleMtddCarrier(['websocket'], 'webrtc'), ['websocket', 'webrtc']);
assertDeepEqual(toggleMtddCarrier(['websocket', 'https'], 'webrtc'), ['websocket', 'https', 'webrtc']);

// Нельзя выключить последний транспорт и нельзя выключить websocket при активном webrtc.
assertDeepEqual(canToggleMtddCarrier(['websocket'], 'websocket'), false);
assertDeepEqual(canToggleMtddCarrier(['https'], 'https'), false);
assertDeepEqual(canToggleMtddCarrier(['websocket', 'https'], 'websocket'), true);
assertDeepEqual(toggleMtddCarrier(['websocket', 'https'], 'websocket'), ['https']);
assertDeepEqual(canToggleMtddCarrier(['websocket', 'https', 'webrtc'], 'websocket'), false);
assertDeepEqual(toggleMtddCarrier(['websocket', 'https', 'webrtc'], 'webrtc'), ['websocket', 'https']);
assertDeepEqual(mtddCarrierLockReason(['websocket'], 'websocket'), 'Должен остаться хотя бы один транспорт');
assertDeepEqual(mtddCarrierLockReason(['websocket', 'https', 'webrtc'], 'websocket'), 'WebSocket нужен, пока включён WebRTC');
assertDeepEqual(mtddCarrierLockReason(['websocket', 'https'], 'websocket'), null);

// Перестановки с webrtc допускают только допустимые позиции, но позволяют обойти все 3 порядка.
assertDeepEqual(canMoveMtddCarrier(['websocket', 'https', 'webrtc'], 1, -1), false);
assertDeepEqual(moveMtddCarrier(['websocket', 'https', 'webrtc'], 2, -1), ['websocket', 'webrtc', 'https']);
assertDeepEqual(moveMtddCarrier(['websocket', 'webrtc', 'https'], 1, -1), ['webrtc', 'websocket', 'https']);
assertDeepEqual(canMoveMtddCarrier(['webrtc', 'websocket', 'https'], 1, 1), false);
assertDeepEqual(canMoveMtddCarrier(['webrtc', 'websocket', 'https'], 2, -1), false);
assertDeepEqual(moveMtddCarrier(['websocket', 'https'], 1, -1), ['https', 'websocket']);

assertDeepEqual(mtddAvailableCarriers(['websocket', 'https'], false), ['websocket', 'https']);
assertDeepEqual(mtddAvailableCarriers(['websocket', 'https'], true), ['websocket', 'https', 'webrtc']);
assertDeepEqual(mtddAvailableCarriers(['websocket', 'webrtc'], false), ['websocket', 'https', 'webrtc']);
