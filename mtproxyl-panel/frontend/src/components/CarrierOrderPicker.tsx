import { ArrowDown, ArrowUp } from 'lucide-react';
import { Toggle } from '@/components/ui/toggle';
import {
  canMoveMtddCarrier,
  canToggleMtddCarrier,
  moveMtddCarrier,
  mtddAvailableCarriers,
  mtddCarrierLockReason,
  parseMtddCarriers,
  toggleMtddCarrier,
  type MtddCarrier,
} from '@/lib/carrierOrder';

const CARRIERS = ['websocket', 'websocket-lanes', 'https-lanes', 'https'];

const MOVE_BTN =
  'p-1.5 rounded text-text-secondary hover:text-text-primary hover:bg-surface-2 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-accent/50 disabled:opacity-30 disabled:hover:bg-transparent';

interface Props {
  /** Запасные carrier после основного через запятую, по порядку. */
  value: string;
  /** Основной carrier: идёт первым в цепочке перебора. */
  main: string;
  onChange: (next: string) => void;
  disabled?: boolean;
}

// Основной сверху (#1), ниже включённые запасные по порядку, затем выключенные.
export function CarrierOrderPicker({ value, main, onChange, disabled }: Props) {
  const order = value.split(',').map((c) => c.trim()).filter((c) => CARRIERS.includes(c) && c !== main);
  const off = CARRIERS.filter((c) => c !== main && !order.includes(c));
  // Пустое значение CLI принимает словом none.
  const emit = (next: string[]) => onChange(next.join(',') || 'none');
  const move = (i: number, d: number) => {
    const next = [...order];
    [next[i], next[i + d]] = [next[i + d], next[i]];
    emit(next);
  };

  return (
    <div className="space-y-1.5 w-full sm:w-80">
      <div className="flex items-center gap-2 text-xs text-text-primary">
        <span className="w-[42px] shrink-0 text-center text-text-secondary">—</span>
        <span className="font-mono whitespace-nowrap">1. {main}</span>
        <span className="whitespace-nowrap text-text-secondary">— основной</span>
      </div>
      {order.map((c, i) => (
        <div key={c} className="flex items-center gap-2">
          <Toggle checked onChange={() => emit(order.filter((x) => x !== c))} disabled={disabled} aria-label={`Убрать ${c} из перебора`} />
          <span className="font-mono text-xs text-text-primary flex-1">{i + 2}. {c}</span>
          <button type="button" className={MOVE_BTN} disabled={disabled || i === 0} onClick={() => move(i, -1)} aria-label="Выше" title="Выше">
            <ArrowUp size={14} aria-hidden="true" />
          </button>
          <button type="button" className={MOVE_BTN} disabled={disabled || i === order.length - 1} onClick={() => move(i, 1)} aria-label="Ниже" title="Ниже">
            <ArrowDown size={14} aria-hidden="true" />
          </button>
        </div>
      ))}
      {off.map((c) => (
        <div key={c} className="flex items-center gap-2">
          <Toggle checked={false} onChange={() => emit([...order, c])} disabled={disabled} aria-label={`Добавить ${c} в перебор`} />
          <span className="font-mono text-xs text-text-secondary flex-1">{c}</span>
        </div>
      ))}
    </div>
  );
}

interface MtddProps {
  /** Список носителей mtdd через запятую по приоритету. */
  value: string;
  /** Сборка mtdd поддерживает WebRTC (доступен параметр WEB_MTDD_RTC). */
  webrtcSupported: boolean;
  /** Адрес WebRTC задан (или режим auto в реаниматоре). */
  rtcConfigured: boolean;
  onChange: (next: string) => void;
  disabled?: boolean;
}

// У mtdd единый список носителей без отдельного поля основного транспорта.
export function MtddCarrierOrderPicker({ value, webrtcSupported, rtcConfigured, onChange, disabled }: MtddProps) {
  const order = parseMtddCarriers(value);
  const available = mtddAvailableCarriers(order, webrtcSupported);
  const off = available.filter((c) => !order.includes(c));
  const hasWebRtc = order.includes('webrtc');

  const toggle = (carrier: MtddCarrier) => {
    const next = toggleMtddCarrier(order, carrier);
    if (next) onChange(next.join(','));
  };

  const move = (index: number, delta: -1 | 1) => {
    const next = moveMtddCarrier(order, index, delta);
    if (next) onChange(next.join(','));
  };

  return (
    <div className="space-y-1.5 w-full sm:w-80">
      {order.map((c, i) => {
        const canToggle = canToggleMtddCarrier(order, c);
        const lockReason = mtddCarrierLockReason(order, c);
        return (
          <div key={c} className="flex items-center gap-2">
            <Toggle
              checked
              onChange={() => toggle(c)}
              disabled={disabled || !canToggle}
              aria-label={lockReason ? `${c}: ${lockReason}` : `Убрать ${c} из списка транспортов`}
              title={lockReason ?? undefined}
            />
            <span className="font-mono text-xs text-text-primary flex-1 min-w-0 truncate">
              {i + 1}. {c}
              {i === 0 && <span className="font-sans text-text-secondary"> — основной</span>}
            </span>
            <button
              type="button"
              className={MOVE_BTN}
              disabled={disabled || !canMoveMtddCarrier(order, i, -1)}
              onClick={() => move(i, -1)}
              aria-label={`Поднять ${c} выше`}
              title="Выше"
            >
              <ArrowUp size={14} aria-hidden="true" />
            </button>
            <button
              type="button"
              className={MOVE_BTN}
              disabled={disabled || !canMoveMtddCarrier(order, i, 1)}
              onClick={() => move(i, 1)}
              aria-label={`Опустить ${c} ниже`}
              title="Ниже"
            >
              <ArrowDown size={14} aria-hidden="true" />
            </button>
          </div>
        );
      })}
      {off.map((c) => (
        <div key={c} className="flex items-center gap-2">
          <Toggle
            checked={false}
            onChange={() => toggle(c)}
            disabled={disabled}
            aria-label={`Включить ${c}`}
          />
          <span className="font-mono text-xs text-text-secondary flex-1">{c}</span>
        </div>
      ))}
      {hasWebRtc && (
        <div className="text-xs text-text-secondary pt-0.5">
          С WebRTC транспорт WebSocket должен идти раньше HTTPS.
        </div>
      )}
      {hasWebRtc && !rtcConfigured && (
        <div className="text-xs text-warning">
          Чтобы WebRTC заработал, укажите адрес в WEB_MTDD_RTC ниже.
        </div>
      )}
    </div>
  );
}
