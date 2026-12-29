export const MTDD_CARRIERS = ['websocket', 'https', 'webrtc'] as const;
export type MtddCarrier = (typeof MTDD_CARRIERS)[number];

const isMtddCarrier = (value: string): value is MtddCarrier =>
  value === 'websocket' || value === 'https' || value === 'webrtc';

/** Повторяет правила _mtdd_carriers_valid из lib/mtdd_web.sh. */
export function isValidMtddCarriers(order: readonly string[]): boolean {
  if (order.length === 0 || order.length > MTDD_CARRIERS.length) return false;
  const seen = new Set<string>();
  for (const item of order) {
    if (!isMtddCarrier(item) || seen.has(item)) return false;
    seen.add(item);
  }
  if (!seen.has('webrtc')) return true;
  return order[0] === 'websocket' || (order[0] === 'webrtc' && order[1] === 'websocket');
}

export function parseMtddCarriers(value: string): MtddCarrier[] {
  const seen = new Set<MtddCarrier>();
  const parsed: MtddCarrier[] = [];
  for (const raw of value.split(',')) {
    const item = raw.trim();
    if (isMtddCarrier(item) && !seen.has(item)) {
      seen.add(item);
      parsed.push(item);
    }
  }
  if (parsed.length === 0) return ['websocket', 'https'];
  if (isValidMtddCarriers(parsed)) return parsed;
  // При невалидном порядке с webrtc ставим websocket первым.
  const rest = parsed.filter((c) => c !== 'websocket');
  return ['websocket', ...rest];
}

export function mtddAvailableCarriers(order: readonly MtddCarrier[], webrtcSupported: boolean): MtddCarrier[] {
  return webrtcSupported || order.includes('webrtc') ? [...MTDD_CARRIERS] : ['websocket', 'https'];
}

export function toggleMtddCarrier(order: readonly MtddCarrier[], carrier: MtddCarrier): MtddCarrier[] | null {
  if (order.includes(carrier)) {
    const next = order.filter((c) => c !== carrier);
    return isValidMtddCarriers(next) ? next : null;
  }
  if (carrier === 'webrtc') {
    if (order[0] === 'websocket') return [...order, 'webrtc'];
    const withoutWs = order.filter((c) => c !== 'websocket');
    return ['websocket', ...withoutWs, 'webrtc'];
  }
  const next = [...order, carrier];
  return isValidMtddCarriers(next) ? next : null;
}

export function canToggleMtddCarrier(order: readonly MtddCarrier[], carrier: MtddCarrier): boolean {
  return toggleMtddCarrier(order, carrier) !== null;
}

export function moveMtddCarrier(order: readonly MtddCarrier[], index: number, delta: -1 | 1): MtddCarrier[] | null {
  const target = index + delta;
  if (index < 0 || index >= order.length || target < 0 || target >= order.length) return null;
  const next = [...order];
  [next[index], next[target]] = [next[target], next[index]];
  return isValidMtddCarriers(next) ? next : null;
}

export function canMoveMtddCarrier(order: readonly MtddCarrier[], index: number, delta: -1 | 1): boolean {
  return moveMtddCarrier(order, index, delta) !== null;
}

export function mtddCarrierLockReason(order: readonly MtddCarrier[], carrier: MtddCarrier): string | null {
  if (!order.includes(carrier)) return null;
  if (order.length <= 1) return 'Должен остаться хотя бы один транспорт';
  if (carrier === 'websocket' && order.includes('webrtc')) return 'WebSocket нужен, пока включён WebRTC';
  return null;
}
