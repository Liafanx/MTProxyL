import { useState, useEffect, useRef, FormEvent } from 'react';
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogFooter } from '@/components/ui/dialog';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { formatNumber } from '@/lib/utils';

interface UserFormData {
  username: string;
  secret?: string;
  user_ad_tag?: string;
  max_tcp_conns?: number | '';
  expiration_rfc3339?: string;
  data_quota_bytes?: number | '';
  max_unique_ips?: number | '';
  /** Скорость в форме — Мбит/с; в API уходит в бит/с. */
  rate_up_mbps?: number | '';
  rate_down_mbps?: number | '';
  notes?: string;
  /** Лимит устройств mtdd. */
  max_devices?: number | '';
  /** Персональный FakeTLS-домен mtdd; пусто — общий. */
  tls_domain?: string;
  /** Пользователь-ловушка mtdd. */
  canary?: boolean;
}

interface UserFormDialogProps {
  open: boolean;
  onClose: () => void;
  onSubmit: (data: Record<string, unknown>) => Promise<void>;
  initialData?: Partial<UserFormData>;
  mode: 'create' | 'edit';
  currentSecret?: string;
  secretRotateOnly?: boolean;
  usernameEditable?: boolean;
  initialRate?: { up: number; down: number };
  notesEditable?: boolean;
  adTagEditable?: boolean;
  engine?: string;
  initialDevices?: number;
  initialDomain?: string;
  initialCanary?: boolean;
}

// Пределы API mtdd 1.0.0 (src/config.cpp, users API).
const MTDD_MIN_RATE_BPS = 8192;
const MTDD_MAX_COUNT = 1_000_000;
const MTDD_NOTE_BYTES = 256;
const MTDD_MAX_QUOTA = 2 ** 60;

type QuotaUnit = 'B' | 'KB' | 'MB' | 'GB' | 'TB';
const QUOTA_UNITS: { id: QuotaUnit; label: string; factor: number }[] = [
  { id: 'B', label: 'Б', factor: 1 },
  { id: 'KB', label: 'КБ', factor: 1024 },
  { id: 'MB', label: 'МБ', factor: 1024 ** 2 },
  { id: 'GB', label: 'ГБ', factor: 1024 ** 3 },
  { id: 'TB', label: 'ТБ', factor: 1024 ** 4 },
];
const QUOTA_FACTOR: Record<QuotaUnit, number> = {
  B: 1,
  KB: 1024,
  MB: 1024 ** 2,
  GB: 1024 ** 3,
  TB: 1024 ** 4,
};
const QUOTA_PRESETS: { label: string; amount: string; unit: QuotaUnit }[] = [
  { label: '10 ГБ', amount: '10', unit: 'GB' },
  { label: '50 ГБ', amount: '50', unit: 'GB' },
  { label: '100 ГБ', amount: '100', unit: 'GB' },
  { label: 'Безлимит', amount: '', unit: 'GB' },
];
const EXPIRATION_PRESETS: { label: string; days: number }[] = [
  { label: '+7 дней', days: 7 },
  { label: '+30 дней', days: 30 },
  { label: '+90 дней', days: 90 },
  { label: '+1 год', days: 365 },
];

function utf8Bytes(s: string): number {
  return new TextEncoder().encode(s).length;
}

/** Подбирает крупную единицу без потери точности для существующей квоты. */
function splitQuotaBytes(value: number | '' | undefined): { amount: string; unit: QuotaUnit } {
  const n = Number(value);
  if (!value || !Number.isFinite(n) || n <= 0) return { amount: '', unit: 'GB' };
  for (let i = QUOTA_UNITS.length - 1; i >= 0; i--) {
    const u = QUOTA_UNITS[i];
    if (n >= u.factor && n % u.factor === 0) return { amount: String(n / u.factor), unit: u.id };
  }
  return { amount: String(Math.round(n)), unit: 'B' };
}

function quotaToBytes(amount: string, unit: QuotaUnit): number | '' {
  const trimmed = amount.trim().replace(',', '.');
  if (!trimmed) return '';
  const n = Number(trimmed);
  if (!Number.isFinite(n) || n <= 0) return '';
  return Math.round(n * QUOTA_FACTOR[unit]);
}

function quotaHint(value: number | '' | undefined): string {
  const n = Number(value);
  if (!value || !Number.isFinite(n) || n <= 0) return 'Пустое поле или 0 — без ограничения.';
  const units = ['Б', 'КБ', 'МБ', 'ГБ', 'ТБ'];
  let v = n;
  let i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  const readable = `${v.toFixed(v < 10 && i > 0 ? 1 : 0)} ${units[i]}`;
  return i > 0 ? `Это ${readable} (${formatNumber(Math.round(n))} Б).` : `Это ${formatNumber(Math.round(n))} Б.`;
}

function pad2(n: number): string {
  return String(n).padStart(2, '0');
}

function rfc3339ToLocalInput(value: string | undefined): string {
  const trimmed = (value ?? '').trim();
  if (!trimmed) return '';
  const dt = new Date(trimmed);
  if (Number.isNaN(dt.getTime())) return '';
  return `${dt.getFullYear()}-${pad2(dt.getMonth() + 1)}-${pad2(dt.getDate())}T${pad2(dt.getHours())}:${pad2(dt.getMinutes())}`;
}

function localInputToRfc3339(localValue: string): string {
  const trimmed = localValue.trim();
  if (!trimmed) return '';
  const dt = new Date(trimmed);
  if (Number.isNaN(dt.getTime())) return '';
  return dt.toISOString().replace(/\.\d{3}Z$/, 'Z');
}

const emptyForm: UserFormData = {
  username: '',
  secret: '',
  user_ad_tag: '',
  max_tcp_conns: '',
  expiration_rfc3339: '',
  data_quota_bytes: '',
  max_unique_ips: '',
  rate_up_mbps: '',
  rate_down_mbps: '',
  notes: '',
  max_devices: '',
};

const MBIT = 1_000_000;

function mbpsToBps(v: number | '' | undefined): number {
  const n = Number(v);
  return v === '' || v === undefined || !Number.isFinite(n) || n <= 0 ? 0 : Math.round(n * MBIT);
}

const presetChipCls =
  'rounded-md border border-border bg-surface-2 px-2.5 py-1 text-xs font-medium text-text-secondary hover:border-border-strong hover:text-text-primary transition-colors';

export function UserFormDialog({
  open,
  onClose,
  onSubmit,
  initialData,
  mode,
  currentSecret,
  secretRotateOnly,
  usernameEditable = true,
  initialRate,
  notesEditable,
  adTagEditable = true,
  engine = 'telemt',
  initialDevices,
  initialDomain,
  initialCanary,
}: UserFormDialogProps) {
  const isMtdd = engine === 'mtdd';
  const [form, setForm] = useState<UserFormData>(emptyForm);
  const [quotaAmount, setQuotaAmount] = useState('');
  const [quotaUnit, setQuotaUnit] = useState<QuotaUnit>('GB');
  const [expLocal, setExpLocal] = useState('');
  const submitting = useRef(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [secretShown, setSecretShown] = useState(false);

  useEffect(() => {
    if (open) {
      const init = { ...emptyForm, ...initialData };
      if (init.max_tcp_conns === 0) init.max_tcp_conns = '';
      if (init.data_quota_bytes === 0) init.data_quota_bytes = '';
      if (init.max_unique_ips === 0) init.max_unique_ips = '';
      init.rate_up_mbps = initialRate?.up ? initialRate.up / MBIT : '';
      init.rate_down_mbps = initialRate?.down ? initialRate.down / MBIT : '';
      init.max_devices = initialDevices ? initialDevices : '';
      init.tls_domain = initialDomain ?? '';
      init.canary = Boolean(initialCanary);
      const split = splitQuotaBytes(init.data_quota_bytes);
      setQuotaAmount(split.amount);
      setQuotaUnit(split.unit);
      setExpLocal(rfc3339ToLocalInput(init.expiration_rfc3339));
      setForm(init);
      setError('');
      setSecretShown(false);
    }
  }, [open, initialData, initialRate, initialDevices, initialDomain, initialCanary]);

  const updateQuota = (nextAmount: string, nextUnit: QuotaUnit) => {
    setQuotaAmount(nextAmount);
    setQuotaUnit(nextUnit);
    setForm((prev) => ({ ...prev, data_quota_bytes: quotaToBytes(nextAmount, nextUnit) }));
  };

  const applyExpirationDays = (days: number) => {
    const dt = new Date();
    dt.setDate(dt.getDate() + days);
    dt.setHours(23, 59, 0, 0);
    const localVal = `${dt.getFullYear()}-${pad2(dt.getMonth() + 1)}-${pad2(dt.getDate())}T23:59`;
    setExpLocal(localVal);
    setForm((prev) => ({ ...prev, expiration_rfc3339: localInputToRfc3339(localVal) }));
  };

  const clearExpiration = () => {
    setExpLocal('');
    setForm((prev) => ({ ...prev, expiration_rfc3339: '' }));
  };

  const handleSubmit = async (e: FormEvent) => {
    e.preventDefault();
    if (submitting.current) return;
    submitting.current = true;
    setLoading(true);
    setError('');

    try {
      const payload: Record<string, unknown> = {};

      if (isMtdd) {
        for (const [v, name] of [[form.max_tcp_conns, 'Соединений'], [form.max_unique_ips, 'Уникальных IP'], [form.max_devices, 'Устройств']] as const) {
          if (v !== '' && v !== undefined && Number(v) > MTDD_MAX_COUNT) throw new Error(`${name}: у mtdd не больше 1 000 000`);
        }
        if (Number(form.data_quota_bytes) > MTDD_MAX_QUOTA) throw new Error('Квота: у mtdd не больше 2^60 байт');
        for (const [v, name] of [[form.rate_down_mbps, 'к клиенту'], [form.rate_up_mbps, 'от клиента']] as const) {
          const bps = mbpsToBps(v);
          if (bps > 0 && bps < MTDD_MIN_RATE_BPS) throw new Error(`Скорость ${name}: у mtdd не меньше 8192 бит/с (0.0082 Мбит/с)`);
        }
        const dom = String(form.tls_domain ?? '').trim().toLowerCase();
        if (dom && (!/^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$/.test(dom) || dom.length > 253 || !dom.includes('.'))) {
          throw new Error('Домен: DNS-имя в нижнем регистре, например example.org');
        }
        if (notesEditable && utf8Bytes(String(form.notes ?? '').trim()) > MTDD_NOTE_BYTES) {
          throw new Error('Заметка: у mtdd не длиннее 256 байт (≈128 букв кириллицы)');
        }
      }

      const username = form.username.trim();
      if (mode === 'create' || username !== String(initialData?.username ?? '')) {
        payload.username = username;
      }
      if (form.secret) payload.secret = form.secret;
      const adTag = String(form.user_ad_tag ?? '').trim();
      if (adTagEditable && (mode === 'create' ? !!adTag : adTag !== (initialData?.user_ad_tag ?? ''))) {
        payload.user_ad_tag = adTag || null;
      }

      for (const key of ['max_tcp_conns', 'max_unique_ips', 'data_quota_bytes'] as const) {
        const value = Number(form[key]) || 0;
        const before = mode === 'edit' ? Number(initialData?.[key]) || 0 : 0;
        if (value !== before) payload[key] = value > 0 ? value : null;
      }
      const expires = (form.expiration_rfc3339 ?? '').trim();
      if (expires !== (mode === 'edit' ? initialData?.expiration_rfc3339 ?? '' : '')) {
        payload.expiration_rfc3339 = expires || null;
      }

      const up = mbpsToBps(form.rate_up_mbps);
      const down = mbpsToBps(form.rate_down_mbps);
      const prevUp = initialRate?.up ?? 0;
      const prevDown = initialRate?.down ?? 0;
      if (up !== prevUp || down !== prevDown) {
        payload.rate_limit_up_bps = up > 0 ? up : null;
        payload.rate_limit_down_bps = down > 0 ? down : null;
      }

      if (notesEditable) {
        const notes = String(form.notes ?? '').trim();
        if (notes !== String(initialData?.notes ?? '')) payload.notes = notes;
      }

      if (isMtdd) {
        const dev = form.max_devices === '' || form.max_devices === undefined ? 0 : Math.max(0, Math.floor(Number(form.max_devices)));
        if (dev !== (initialDevices ?? 0)) payload.max_devices = dev;
        const dom = String(form.tls_domain ?? '').trim().toLowerCase();
        if (dom !== String(initialDomain ?? '')) payload.tls_domain = dom;
        if (Boolean(form.canary) !== Boolean(initialCanary)) payload.canary = Boolean(form.canary);
      }

      await onSubmit(payload);
      onClose();
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Ошибка');
    } finally {
      submitting.current = false;
      setLoading(false);
    }
  };

  const set = (key: keyof UserFormData) => (e: React.ChangeEvent<HTMLInputElement>) =>
    setForm((prev) => ({ ...prev, [key]: e.target.value }));

  return (
    <Dialog open={open} onClose={() => { if (!submitting.current) onClose(); }}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{mode === 'create' ? 'Создание пользователя' : 'Редактирование пользователя'}</DialogTitle>
        </DialogHeader>

        <form onSubmit={handleSubmit} className="space-y-4 py-4" autoComplete="off">
          <div className="space-y-1.5">
            <Label htmlFor="username">Имя пользователя *</Label>
            <Input
              id="username"
              name="mtproxyl-client-name"
              autoComplete="off"
              autoCorrect="off"
              autoCapitalize="none"
              spellCheck={false}
              data-lpignore="true"
              data-1p-ignore="true"
              value={form.username}
              onChange={set('username')}
              placeholder="user1"
              required
              maxLength={64}
              pattern="[A-Za-z0-9_.\-]+"
              disabled={mode === 'edit' && !usernameEditable}
            />
            <p className="text-xs text-text-secondary">
              {mode === 'edit' && !usernameEditable
                ? 'Переименование доступно при включённой интеграции с MTProxyL.'
                : 'Латиница, цифры, точка, дефис и подчёркивание.'}
            </p>
          </div>

          <div className="space-y-1.5">
            <Label htmlFor="secret">Секрет</Label>
            {mode === 'edit' && currentSecret && (
              <div className="flex items-center gap-2">
                <code className="flex-1 min-w-0 truncate rounded border border-border bg-background px-2 py-1.5 text-xs font-mono text-text-secondary">
                  {secretShown ? currentSecret : '•'.repeat(32)}
                </code>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  onClick={() => setSecretShown((v) => !v)}
                >
                  {secretShown ? 'Скрыть' : 'Показать'}
                </Button>
              </div>
            )}
            {mode === 'edit' && secretRotateOnly ? (
              <>
                <label className="flex items-center gap-2 text-sm text-text-primary cursor-pointer">
                  <input
                    type="checkbox"
                    checked={Boolean(form.secret)}
                    onChange={(e) =>
                      setForm((prev) => ({ ...prev, secret: e.target.checked ? 'rotate' : '' }))
                    }
                    className="accent-[var(--color-accent,#3b82f6)]"
                  />
                  Перевыпустить секрет
                </label>
                <p className="text-xs text-text-secondary">
                  MTProxyL сгенерирует новый секрет сам — задать свой при правке нельзя.
                  После перевыпуска старые ссылки перестанут работать.
                </p>
              </>
            ) : (
              <>
                <Input
                  id="secret"
                  name="mtproxyl-client-secret"
                  autoComplete="off"
                  autoCorrect="off"
                  autoCapitalize="none"
                  spellCheck={false}
                  data-lpignore="true"
                  data-1p-ignore="true"
                  value={form.secret}
                  onChange={set('secret')}
                  placeholder={mode === 'edit' ? 'оставьте пустым — секрет не изменится' : 'создастся автоматически'}
                  pattern="[0-9a-fA-F]{32}"
                />
                <p className="text-xs text-text-secondary">
                  {mode === 'edit'
                    ? 'Новый секрет — 32 шестнадцатеричных символа. После смены старые ссылки перестанут работать.'
                    : '32 шестнадцатеричных символа. Пустое поле — секрет сгенерируется сам.'}
                </p>
              </>
            )}
          </div>

          {adTagEditable && <div className="space-y-1.5">
            <Label htmlFor="ad_tag">Рекламная метка</Label>
            <Input
              id="ad_tag"
              name="mtproxyl-client-adtag"
              autoComplete="off"
              spellCheck={false}
              value={form.user_ad_tag}
              onChange={set('user_ad_tag')}
              placeholder="необязательно"
              pattern="[0-9a-fA-F]{32}"
            />
            <p className="text-xs text-text-secondary">
              32 шестнадцатеричных символа от @MTProxybot — только для этого пользователя.
            </p>
          </div>}

          <div className="grid grid-cols-2 gap-3">
            <div className="space-y-1.5">
              <Label htmlFor="max_tcp">Макс. TCP-соединений</Label>
              <Input
                id="max_tcp"
                type="number"
                value={form.max_tcp_conns}
                onChange={set('max_tcp_conns')}
                min={0}
                max={isMtdd ? MTDD_MAX_COUNT : undefined}
              />
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="max_ips">Макс. уникальных IP</Label>
              <Input
                id="max_ips"
                type="number"
                value={form.max_unique_ips}
                onChange={set('max_unique_ips')}
                min={0}
                max={isMtdd ? MTDD_MAX_COUNT : undefined}
              />
            </div>
          </div>

          {isMtdd && (
            <div className="space-y-1.5">
              <Label htmlFor="max_devices">Лимит устройств</Label>
              <Input
                id="max_devices"
                type="number"
                value={form.max_devices}
                onChange={set('max_devices')}
                min={0}
                max={MTDD_MAX_COUNT}
                placeholder="без ограничения"
              />
              <p className="text-xs text-text-secondary">
                Сколько разных устройств может работать по ссылке (1–1 000 000). Пусто или 0 — без ограничения.
              </p>
            </div>
          )}

          {isMtdd && (
            <div className="space-y-1.5">
              <Label htmlFor="tls_domain">Свой домен FakeTLS</Label>
              <Input
                id="tls_domain"
                name="mtproxyl-client-domain"
                autoComplete="off"
                autoCapitalize="none"
                spellCheck={false}
                value={form.tls_domain ?? ''}
                onChange={set('tls_domain')}
                placeholder="example.org"
                maxLength={253}
              />
              <p className="text-xs text-text-secondary">
                Пусто — общий домен сервера. С домена идёт ссылка и маскировка пользователя.
              </p>
            </div>
          )}

          {isMtdd && (
            <label className="flex items-center gap-2 text-sm text-text-primary cursor-pointer">
              <input
                type="checkbox"
                checked={Boolean(form.canary)}
                onChange={(e) => setForm((prev) => ({ ...prev, canary: e.target.checked }))}
                className="accent-[var(--color-accent,#3b82f6)]"
              />
              Пользователь-ловушка (каждое подключение помечается как canary)
            </label>
          )}

          <div className="space-y-1.5">
            <Label htmlFor="quota">Квота трафика</Label>
            <div className="flex gap-2">
              <Input
                id="quota"
                type="number"
                inputMode="decimal"
                step="any"
                value={quotaAmount}
                onChange={(e) => updateQuota(e.target.value, quotaUnit)}
                min={0}
                placeholder="без ограничения"
                className="flex-1 min-w-0"
              />
              <select
                aria-label="Единица квоты"
                value={quotaUnit}
                onChange={(e) => updateQuota(quotaAmount, e.target.value as QuotaUnit)}
                className="h-10 rounded-lg border border-border bg-surface-2 px-2.5 text-sm text-text focus:outline-none focus:ring-2 focus:ring-focus-ring/50"
              >
                {QUOTA_UNITS.map((u) => (
                  <option key={u.id} value={u.id}>{u.label}</option>
                ))}
              </select>
            </div>
            <div className="flex flex-wrap gap-1.5 pt-0.5">
              {QUOTA_PRESETS.map((p) => (
                <button
                  key={p.label}
                  type="button"
                  onClick={() => updateQuota(p.amount, p.unit)}
                  className={presetChipCls}
                >
                  {p.label}
                </button>
              ))}
            </div>
            <p className="text-xs text-text-secondary">
              {quotaHint(form.data_quota_bytes)}
            </p>
          </div>

          <div className="grid grid-cols-2 gap-3">
            <div className="space-y-1.5">
              <Label htmlFor="rate_down">Скорость к клиенту, Мбит/с</Label>
              <Input
                id="rate_down"
                type="number"
                step="0.1"
                value={form.rate_down_mbps}
                onChange={set('rate_down_mbps')}
                min={0}
                placeholder="без ограничения"
              />
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="rate_up">Скорость от клиента, Мбит/с</Label>
              <Input
                id="rate_up"
                type="number"
                step="0.1"
                value={form.rate_up_mbps}
                onChange={set('rate_up_mbps')}
                min={0}
                placeholder="без ограничения"
              />
            </div>
          </div>
          <p className="-mt-2 text-xs text-text-secondary">
            {isMtdd
              ? 'Пусто или 0 — без ограничения. У mtdd не меньше 8192 бит/с (0.0082 Мбит/с).'
              : 'Нужен telemt 3.4.1+. Пусто или 0 — без ограничения.'}
          </p>

          <div className="space-y-1.5">
            <Label htmlFor="expiration">Действует до</Label>
            <Input
              id="expiration"
              type="datetime-local"
              value={expLocal}
              onChange={(e) => {
                const next = e.target.value;
                setExpLocal(next);
                setForm((prev) => ({ ...prev, expiration_rfc3339: localInputToRfc3339(next) }));
              }}
            />
            <div className="flex flex-wrap gap-1.5 pt-0.5">
              {EXPIRATION_PRESETS.map((p) => (
                <button
                  key={p.label}
                  type="button"
                  onClick={() => applyExpirationDays(p.days)}
                  className={presetChipCls}
                >
                  {p.label}
                </button>
              ))}
              <button type="button" onClick={clearExpiration} className={presetChipCls}>
                Бессрочно
              </button>
            </div>
            <p className="text-xs text-text-secondary">
              {form.expiration_rfc3339
                ? `В движок уйдёт UTC: ${form.expiration_rfc3339}`
                : 'Пустое поле — бессрочно.'}
            </p>
          </div>

          {notesEditable && (
            <div className="space-y-1.5">
              <Label htmlFor="notes">Заметка</Label>
              <Input
                id="notes"
                value={form.notes}
                onChange={set('notes')}
                placeholder="кому выдан, оплата — видно только вам"
                maxLength={200}
              />
              {isMtdd && (
                <p className="text-xs text-text-secondary">
                  У mtdd до 256 байт (≈128 букв кириллицы): {utf8Bytes(String(form.notes ?? '').trim())} / 256.
                </p>
              )}
            </div>
          )}

          {error && <p role="alert" className="text-sm text-danger">{error}</p>}

          <DialogFooter>
            <Button variant="outline" type="button" onClick={onClose} disabled={loading}>
              Отмена
            </Button>
            <Button type="submit" disabled={loading}>
              {loading ? 'Сохранение…' : mode === 'create' ? 'Создать' : 'Сохранить'}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
