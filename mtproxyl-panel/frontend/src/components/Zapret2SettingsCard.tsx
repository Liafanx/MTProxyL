import { useEffect, useState } from 'react';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Input } from '@/components/ui/input';
import { Select } from '@/components/ui/select';
import { ErrorAlert } from '@/components/ErrorAlert';
import { mtproxylNetApi, type NftStatus, type Zapret2Change } from '@/lib/api';

type Status = NftStatus['zapret2'];
type Change = (change: Zapret2Change) => Promise<boolean>;

export function Zapret2SettingsCard({ status, busy, onChange }: { status: Status; busy: boolean; onChange: Change }) {
  const { profile, v2_win, v2_len, v2_release_at, ios, ios_mss, v2_ios, v2_ios_mss, v3_hold, v3_total, v3_chop } = status;
  const v3Ready = Boolean(v3_hold && v3_total && v3_chop);

  const [instancePort, setInstancePort] = useState('');
  const [instanceProfile, setInstanceProfile] = useState<NonNullable<Status['profile']>>('v3.1');
  const port = Number(instancePort);
  const validPort = /^[0-9]{1,5}$/.test(instancePort) && port > 0 && port <= 65535;

  return (
    <Card>
      <CardHeader><CardTitle>Профили Zapret2</CardTitle></CardHeader>
      <CardContent className="space-y-5">
        {status.instances && (
          <section aria-label="Дополнительные экземпляры Zapret2" className="space-y-2 border-b border-border pb-4">
            <h3 className="text-sm font-medium">Дополнительные экземпляры</h3>
            {status.instances.map((instance) => (
              <div key={instance.port} className="flex flex-wrap items-center gap-2 text-sm">
                <span className="mr-auto">:{instance.port} · {instance.profile} · {instance.service_active ? 'работает' : 'остановлен'}</span>
                <Button variant="outline" disabled={busy} onClick={() => void onChange({
                  action: instance.service_active ? 'instance-stop' : 'instance-start', port: instance.port,
                })}>{instance.service_active ? 'Остановить' : 'Запустить'}</Button>
                <Button variant="danger" disabled={busy}
                  onClick={() => void onChange({ action: 'instance-remove', port: instance.port })}>Удалить</Button>
              </div>
            ))}
            <form className="flex flex-wrap items-end gap-2" onSubmit={(event) => {
              event.preventDefault();
              if (validPort) void onChange({ action: 'instance-add', port, profile: instanceProfile })
                .then((saved) => { if (saved) setInstancePort(''); });
            }}>
              <label className="grid gap-1 text-sm">
                Публичный TCP-порт
                <Input inputMode="numeric" value={instancePort} onChange={(event) => setInstancePort(event.target.value)} />
              </label>
              <label className="grid gap-1 text-sm">
                Профиль
                <Select aria-label="Профиль" value={instanceProfile} onChange={(event) => setInstanceProfile(event.target.value as NonNullable<Status['profile']>)}>
                  <option value="v3.1">v3.1</option>
                  {status.v6_supported && <option value="v6">v6</option>}
                  {(['v5', 'v4', 'v3', 'v2', 'v1'] as const).map((value) => <option key={value}>{value}</option>)}
                </Select>
              </label>
              <Button type="submit" disabled={busy || !validPort}>Добавить</Button>
            </form>
          </section>
        )}
        {profile && v2_win && v2_len && v2_release_at && (ios || (typeof v2_ios === 'boolean' && v2_ios_mss)) ? (
          <>
            <div className="space-y-2">
              <div className="flex flex-wrap items-center gap-2">
                {status.v31_hold && (
                  <Button variant={profile === 'v3.1' ? 'default' : 'outline'}
                    aria-pressed={profile === 'v3.1'} disabled={busy || profile === 'v3.1'}
                    onClick={() => void onChange({ action: 'profile', profile: 'v3.1' })}>
                    Zapret2 v3.1 (по умолчанию)
                  </Button>
                )}
                {status.v6_supported && (
                  <Button variant={profile === 'v6' ? 'default' : 'outline'}
                    aria-pressed={profile === 'v6'} disabled={busy || profile === 'v6'}
                    onClick={() => void onChange({ action: 'profile', profile: 'v6' })}>
                    Zapret2 v6
                  </Button>
                )}
                {status.v5_burst && (
                  <Button variant={profile === 'v5' ? 'default' : 'outline'}
                    aria-pressed={profile === 'v5'} disabled={busy || profile === 'v5'}
                    onClick={() => void onChange({ action: 'profile', profile: 'v5' })}>
                    Zapret2 v5 (только для WEB)
                  </Button>
                )}
                {status.v4_win && (
                  <Button variant={profile === 'v4' ? 'default' : 'outline'}
                    aria-pressed={profile === 'v4'} disabled={busy || profile === 'v4'}
                    onClick={() => void onChange({ action: 'profile', profile: 'v4' })}>
                    Zapret2 v4 (экспериментальный)
                  </Button>
                )}
                {v3Ready && (
                  <Button variant={profile === 'v3' ? 'default' : 'outline'}
                    aria-pressed={profile === 'v3'} disabled={busy || profile === 'v3'}
                    onClick={() => void onChange({ action: 'profile', profile: 'v3' })}>
                    Zapret2 v3 (ios+all)
                  </Button>
                )}
                {(['v2', 'v1'] as const).map((value) => (
                  <Button key={value} variant={profile === value ? 'default' : 'outline'}
                    aria-pressed={profile === value} disabled={busy || profile === value}
                    onClick={() => void onChange({ action: 'profile', profile: value })}>
                    {value === 'v1' ? 'Zapret2 v1' : 'Zapret2 v2'}
                  </Button>
                ))}
              </div>
              <p className="text-xs text-text-secondary">
                {status.service_active ? 'При смене профиля служба Zapret2 перезапускается.' : 'Профиль сохранится для следующего запуска Zapret2.'}
              </p>
            </div>
            {profile === 'v6' ? (
              <p className="text-sm text-text-secondary">
                Профиль v6 работает одинаково на всех устройствах. Дополнительные параметры и отдельный режим iOS не требуются.
              </p>
            ) : (
              <>
                {status.v31_hold && <V31Options key={JSON.stringify([
                  status.v31_hold, status.v31_total, status.v31_seg, status.v31_chop, status.v31_sh_limit,
                  status.v31_other_fragment, status.v31_nots, status.v31_shortch, status.v31_in_bytes, status.v31_out_bytes,
                  status.v31_fb, status.v31_fb_fail, status.v31_fb_stall, status.v31_fb_grace, status.v31_fb_fwin,
                  status.v31_fb_ttl, status.v31_fb_burst, status.v31_fb_bwin, status.v31_fb_win, status.v31_fb_mid,
                  status.v31_fb_bmid, status.v31_fb_reset,
                ])} status={status} busy={busy} onChange={onChange} />}
                {status.v5_burst && <V5Options key={JSON.stringify([status.v5_burst, status.v5_burst_window, status.v5_window,
                  status.v5_idle_reset_mid, status.v5_burst_mid, status.v5_idle_reset, status.v5_sh_chop, status.v5_sh_limit,
                  status.v5_other_fragment, status.v5_in_bytes, status.v5_out_bytes])}
                  status={status} busy={busy} onChange={onChange} />}
                {status.v4_win && <V4Options key={JSON.stringify([status.v4_win, status.v4_ack_win, status.v4_split,
                  status.v4_release, status.v4_in_bytes, status.v4_out_bytes, status.v4_total_min, status.v4_total_max])}
                  status={status} busy={busy} onChange={onChange} />}
                {v3Ready && (
                  <V3Options key={JSON.stringify([v3_hold, v3_total, v3_chop, status.v3_other_fragment])}
                    hold={v3_hold ?? ''} total={v3_total ?? ''} chop={v3_chop ?? ''}
                    otherFragment={status.v3_other_fragment} busy={busy} onChange={onChange} />
                )}
                <V2Options key={JSON.stringify([v2_win, v2_len, v2_release_at])}
                  win={v2_win} len={v2_len} releaseAt={v2_release_at} busy={busy} onChange={onChange} />
                {ios ? (
                  <IOSModes key={JSON.stringify([ios, ios_mss, profile])}
                    mode={ios} mss={ios_mss ?? '92'} busy={busy} v3={profile === 'v3'} v31={profile === 'v3.1'} v5={profile === 'v5'}
                    bypassSupported={status.ios_bypass_supported === true} onChange={onChange} />
                ) : (
                  <IOSOptions key={JSON.stringify([v2_ios, v2_ios_mss])}
                    ios={v2_ios ?? false} mss={v2_ios_mss ?? '92'} busy={busy} onChange={onChange} />
                )}
              </>
            )}
            <Exclusions status={status} busy={busy} onChange={onChange} />
          </>
        ) : (
          <p className="text-sm text-text-secondary">Для управления профилями и исключениями нужен MTProxyL 1.8.8 или новее.</p>
        )}
      </CardContent>
    </Card>
  );
}

type V31Nots = NonNullable<Status['v31_nots']>;

function V31Options({ status, busy, onChange }: { status: Status; busy: boolean; onChange: Change }) {
  const initial = {
    hold: status.v31_hold ?? '500',
    total: status.v31_total ?? '3584',
    seg: status.v31_seg ?? '1280',
    chop: status.v31_chop ?? '0',
    sh_limit: status.v31_sh_limit ?? '2048',
    other_fragment: (status.v31_other_fragment ?? 'off') as 'on' | 'off',
    nots: (status.v31_nots ?? 'badack') as V31Nots,
    shortch: status.v31_shortch ?? '0',
    in_bytes: status.v31_in_bytes ?? '4096',
    out_bytes: status.v31_out_bytes ?? '8192',
    fb: (status.v31_fb ?? '0') === '1' ? '1' : '0',
    fb_fail: status.v31_fb_fail ?? '3',
    fb_stall: status.v31_fb_stall ?? '5000',
    fb_grace: status.v31_fb_grace ?? '2000',
    fb_fwin: status.v31_fb_fwin ?? '120000',
    fb_ttl: status.v31_fb_ttl ?? '1800',
    fb_burst: status.v31_fb_burst ?? '3',
    fb_bwin: status.v31_fb_bwin ?? '7100',
    fb_win: status.v31_fb_win ?? '6100',
    fb_mid: status.v31_fb_mid ?? '32000',
    fb_bmid: status.v31_fb_bmid ?? '2',
    fb_reset: status.v31_fb_reset ?? '66000',
  };
  const [values, setValues] = useState(initial);
  const hold = Number(values.hold);
  const total = Number(values.total);
  const seg = Number(values.seg);
  const chop = Number(values.chop);
  const shLimit = Number(values.sh_limit);
  const shortch = Number(values.shortch);
  const fbBurst = Number(values.fb_burst);
  const fbBmid = Number(values.fb_bmid);
  const fbMid = Number(values.fb_mid);
  const fbReset = Number(values.fb_reset);
  const invalidTotal = total !== 0 && (total < 512 || total > 200000);
  const invalidChop = chop !== 0 && (chop < 32 || chop > 1460);
  const invalidShortch = shortch !== 0 && (shortch < 100 || shortch > 1000);
  const invalidMid = fbMid !== 0 && (fbMid < 15000 || fbMid > 60000);
  const invalid = hold < 100 || hold > 4000 || invalidTotal || seg < 512 || seg > 1400
    || invalidChop || shLimit < 512 || shLimit > 65535 || invalidShortch
    || Number(values.fb_fail) < 1 || Number(values.fb_fail) > 20
    || Number(values.fb_stall) < 1000 || Number(values.fb_stall) > 60000
    || Number(values.fb_grace) < 500 || Number(values.fb_grace) > 30000
    || Number(values.fb_fwin) < 10000 || Number(values.fb_fwin) > 600000
    || Number(values.fb_ttl) < 60 || Number(values.fb_ttl) > 86400
    || fbBurst < 1 || fbBurst > 4 || fbBmid < 1 || fbBmid > fbBurst
    || Number(values.fb_bwin) < 4000 || Number(values.fb_bwin) > 15000
    || Number(values.fb_win) < 4000 || Number(values.fb_win) > 12000
    || invalidMid || fbReset < 20000 || fbReset > 120000 || fbReset < fbMid;

  type NumKey = Exclude<keyof typeof initial, 'other_fragment' | 'nots' | 'fb'>;
  const coreFields: [NumKey, string, number, number][] = [
    ['hold', 'Окно SYN+ACK (hold), байт', 100, 4000],
    ['total', 'Объём PAWS (total), байт', 0, 200000],
    ['seg', 'Сегмент PAWS (seg), байт', 512, 1400],
    ['chop', 'Фрагмент ServerHello (sh), байт', 0, 1460],
    ['sh_limit', 'Предел нарезки (sh_limit), байт', 512, 65535],
    ['shortch', 'Порог короткого CH (shortch), байт', 0, 1000],
    ['in_bytes', 'Бюджет клиент → сервер (v3.1), байт', 0, 1048576],
    ['out_bytes', 'Бюджет сервер → клиент (v3.1), байт', 0, 1048576],
  ];
  const fbFields: [NumKey, string, number, number][] = [
    ['fb_fail', 'Порог сбоев (fb_fail)', 1, 20],
    ['fb_stall', 'Таймаут зависания (fb_stall), мс', 1000, 60000],
    ['fb_grace', 'Выдержка FIN/RST (fb_grace), мс', 500, 30000],
    ['fb_fwin', 'Окно связности (fb_fwin), мс', 10000, 600000],
    ['fb_ttl', 'Длительность (fb_ttl), с', 60, 86400],
    ['fb_burst', 'Стартовый burst (fb_burst), SYN', 1, 4],
    ['fb_bwin', 'Пауза после burst (fb_bwin), мс', 4000, 15000],
    ['fb_win', 'Интервал 1 SYN (fb_win), мс', 4000, 12000],
    ['fb_mid', 'Промежуточный сброс (fb_mid), мс', 0, 60000],
    ['fb_bmid', 'Всплеск после mid (fb_bmid), SYN', 1, 4],
    ['fb_reset', 'Полный сброс (fb_reset), мс', 20000, 120000],
  ];

  return (
    <form className="border-t border-border pt-4" onSubmit={(event) => {
      event.preventDefault();
      if (!invalid) {
        void onChange({
          action: 'v3.1',
          hold: Number(values.hold),
          total: Number(values.total),
          seg: Number(values.seg),
          chop: Number(values.chop),
          sh_limit: Number(values.sh_limit),
          other_fragment: values.other_fragment,
          nots: values.nots,
          shortch: Number(values.shortch),
          in_bytes: Number(values.in_bytes),
          out_bytes: Number(values.out_bytes),
          fb: values.fb === '1' ? 1 : 0,
          fb_fail: Number(values.fb_fail),
          fb_stall: Number(values.fb_stall),
          fb_grace: Number(values.fb_grace),
          fb_fwin: Number(values.fb_fwin),
          fb_ttl: Number(values.fb_ttl),
          fb_burst: Number(values.fb_burst),
          fb_bwin: Number(values.fb_bwin),
          fb_win: Number(values.fb_win),
          fb_mid: Number(values.fb_mid),
          fb_bmid: Number(values.fb_bmid),
          fb_reset: Number(values.fb_reset),
        });
      }
    }}>
      <fieldset disabled={busy} className="min-w-0 space-y-3">
        <legend className="mb-1 text-sm font-medium">Параметры Zapret2 v3.1</legend>
        <p className="text-xs text-text-secondary">
          По умолчанию fallback и нарезка ServerHello выключены. При стандартных бюджетах без нарезки в очередь попадают до 8 пакетов на вход (2560 байт) и до 4 на выход (512 байт). С нарезкой, включая iOS split, предел составляет 16 пакетов в каждом направлении. Нулевой бюджет снимает оба ограничения для выбранного направления.
        </p>
        <div className="grid gap-3 sm:grid-cols-2">
          {coreFields.map(([key, label, min, max]) => <NumberField key={key} label={label} value={values[key]}
            onChange={(value) => setValues((current) => ({ ...current, [key]: value }))} min={min} max={max} />)}
        </div>
        <div className="sm:max-w-64">
          <label className="block space-y-1.5 text-sm">
            <span>Метод без TCP Timestamps (nots)</span>
            <Select value={values.nots} onChange={(event) => setValues((current) => ({ ...current, nots: event.target.value as V31Nots }))}>
              <option value="badsum">badsum (резервный)</option>
              <option value="badack">badack (по умолчанию)</option>
              <option value="badseq">badseq</option>
              <option value="datanoack">datanoack (устаревший)</option>
              <option value="chop">chop</option>
            </Select>
          </label>
        </div>
        <div className="space-y-2">
          <label className="flex items-center gap-2 text-sm">
            <input type="checkbox" className="size-4 accent-accent" checked={values.other_fragment === 'on'}
              onChange={(event) => setValues((current) => ({ ...current, other_fragment: event.target.checked ? 'on' : 'off' }))} />
            Нарезать ServerHello для остальных устройств (v3.1)
          </label>
          <label className="flex items-center gap-2 text-sm">
            <input type="checkbox" className="size-4 accent-accent" checked={values.fb === '1'}
              onChange={(event) => setValues((current) => ({ ...current, fb: event.target.checked ? '1' : '0' }))} />
            Адаптивный fallback SYN-лимитер (fb)
          </label>
        </div>
        <div className="space-y-2 rounded-lg border border-border/70 p-3">
          <p className="text-xs font-medium text-text-secondary">Параметры адаптивного fallback-лимитера</p>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
            {fbFields.map(([key, label, min, max]) => <NumberField key={key} label={label} value={values[key]}
              onChange={(value) => setValues((current) => ({ ...current, [key]: value }))} min={min} max={max} />)}
          </div>
        </div>
        {invalid && (
          <p className="text-xs text-danger">
            Проверьте диапазоны: hold 100–4000, total 0 или 512–200000, seg 512–1400, sh 0 или 32–1460, shortch 0 или 100–1000, fb_bmid 1..fb_burst, fb_mid 0 или 15000–60000, fb_reset ≥ fb_mid.
          </p>
        )}
        <Button type="submit" variant="outline" disabled={busy || invalid || JSON.stringify(initial) === JSON.stringify(values)}>
          Сохранить параметры v3.1
        </Button>
      </fieldset>
    </form>
  );
}

function V5Options({ status, busy, onChange }: { status: Status; busy: boolean; onChange: Change }) {
  const initial = {
    burst: status.v5_burst ?? '3',
    burst_window: status.v5_burst_window ?? '7100',
    window: status.v5_window ?? '6100',
    idle_reset_mid: status.v5_idle_reset_mid ?? '32000',
    burst_mid: status.v5_burst_mid ?? '2',
    idle_reset: status.v5_idle_reset ?? '66000',
    sh_chop: status.v5_sh_chop ?? '92',
    sh_limit: status.v5_sh_limit ?? '8192',
    in_bytes: status.v5_in_bytes ?? '15360',
    out_bytes: status.v5_out_bytes ?? '15360',
    other_fragment: (status.v5_other_fragment ?? 'off') as 'on' | 'off',
  };
  const [values, setValues] = useState(initial);
  const burst = Number(values.burst);
  const burstMid = Number(values.burst_mid);
  const idleMid = Number(values.idle_reset_mid);
  const idleFull = Number(values.idle_reset);
  const shChop = Number(values.sh_chop);
  const invalidMid = idleMid !== 0 && (idleMid < 15000 || idleMid > 60000);
  const invalidChop = shChop !== 0 && (shChop < 32 || shChop > 1460);
  const invalid = burst < 1 || burst > 4 || burstMid < 1 || burstMid > burst
    || invalidMid || idleFull < 20000 || idleFull > 120000 || idleFull < idleMid || invalidChop;

  const fields: [Exclude<keyof typeof initial, 'other_fragment'>, string, number, number][] = [
    ['burst', 'Стартовый всплеск (burst), SYN', 1, 4],
    ['burst_window', 'Пауза после burst, мс', 4000, 15000],
    ['window', 'Интервал 1 SYN (window), мс', 4000, 12000],
    ['idle_reset_mid', 'Промежуточный сброс (mid), мс', 0, 60000],
    ['burst_mid', 'Всплеск после mid (burst_mid), SYN', 1, 4],
    ['idle_reset', 'Полный сброс (idle_reset), мс', 20000, 120000],
    ['sh_chop', 'Фрагмент ServerHello (SH_CHOP), байт', 0, 1460],
    ['sh_limit', 'Предел нарезки (SH_LIMIT), байт', 512, 65535],
    ['in_bytes', 'Бюджет клиент → сервер, байт', 0, 1048576],
    ['out_bytes', 'Бюджет сервер → клиент, байт', 0, 1048576],
  ];

  return (
    <form className="border-t border-border pt-4" onSubmit={(event) => {
      event.preventDefault();
      if (!invalid) {
        void onChange({
          action: 'v5',
          burst: Number(values.burst),
          burst_window: Number(values.burst_window),
          window: Number(values.window),
          idle_reset_mid: Number(values.idle_reset_mid),
          burst_mid: Number(values.burst_mid),
          idle_reset: Number(values.idle_reset),
          sh_chop: Number(values.sh_chop),
          sh_limit: Number(values.sh_limit),
          other_fragment: values.other_fragment,
          in_bytes: Number(values.in_bytes),
          out_bytes: Number(values.out_bytes),
        });
      }
    }}>
      <fieldset disabled={busy} className="min-w-0 space-y-3">
        <legend className="mb-1 text-sm font-medium">Параметры Zapret2 v5 (безопасный лимитер — нормально работает только с WEB)</legend>
        <p className="text-xs text-text-secondary">
          Не зажимает TCP-окно и не меняет ClientHello. Нормально работает только с WEB Proxy (мало одновременных соединений); на обычном MTProto создаёт задержки при подключении и загрузке медиа. По умолчанию iOS получает только нарезку ServerHello, остальные устройства — только SYN-лимитер.
        </p>
        <div className="grid gap-3 sm:grid-cols-2">
          {fields.map(([key, label, min, max]) => <NumberField key={key} label={label} value={values[key]}
            onChange={(value) => setValues((current) => ({ ...current, [key]: value }))} min={min} max={max} />)}
        </div>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" className="size-4 accent-accent" checked={values.other_fragment === 'on'}
            onChange={(event) => setValues((current) => ({ ...current, other_fragment: event.target.checked ? 'on' : 'off' }))} />
          Нарезать ServerHello для остальных устройств (иначе — только iOS)
        </label>
        {invalid && (
          <p className="text-xs text-danger">
            Проверьте диапазоны: burst 1–4, burst_mid 1..burst, mid 0 или 15000–60000 мс, idle_reset 20000–120000 мс (≥ mid), SH_CHOP 0 или 32–1460 байт.
          </p>
        )}
        <Button type="submit" variant="outline" disabled={busy || invalid || JSON.stringify(initial) === JSON.stringify(values)}>
          Сохранить параметры v5
        </Button>
      </fieldset>
    </form>
  );
}

function V4Options({ status, busy, onChange }: { status: Status; busy: boolean; onChange: Change }) {
  const initial = { win: status.v4_win ?? '500', ack_win: status.v4_ack_win ?? '512',
    len: status.v4_split ?? '92', release_at: status.v4_release ?? '8192',
    in_bytes: status.v4_in_bytes ?? '15360', out_bytes: status.v4_out_bytes ?? '15360',
    total_min: status.v4_total_min ?? '2560', total_max: status.v4_total_max ?? '2560' };
  const [values, setValues] = useState(initial);
  const shChop = Number(values.len);
  const invalidChop = shChop !== 0 && (shChop < 32 || shChop > 1460);
  const invalid = invalidChop || Number(values.total_min) > Number(values.total_max)
    || !((Number(values.total_min) === 0 && Number(values.total_max) === 0)
      || (Number(values.total_min) >= 512 && Number(values.total_max) <= 200000));
  const fields: [keyof typeof initial, string, number, number][] = [
    ['win', 'Окно SYN+ACK (HOLD_WIN), байт', 2, 65535], ['ack_win', 'Целевое окно ACK (ACK_WIN), байт', 1, 65535],
    ['len', 'Фрагмент ответа (SH_CHOP), байт', 0, 1460], ['release_at', 'Предел нарезки (SH_LIMIT), байт', 1, 65535],
    ['in_bytes', 'Бюджет клиент → сервер, байт', 0, 1048576], ['out_bytes', 'Бюджет сервер → клиент, байт', 0, 1048576],
    ['total_min', 'Минимальный объём PAWS, байт', 0, 200000], ['total_max', 'Максимальный объём PAWS, байт', 0, 200000],
  ];
  return (
    <form className="border-t border-border pt-4" onSubmit={(event) => {
      event.preventDefault();
      if (!invalid) void onChange({ action: 'v4', win: Number(values.win), ack_win: Number(values.ack_win),
        len: Number(values.len), release_at: Number(values.release_at), in_bytes: Number(values.in_bytes),
        out_bytes: Number(values.out_bytes), total_min: Number(values.total_min), total_max: Number(values.total_max) });
    }}>
      <fieldset disabled={busy} className="min-w-0 space-y-3">
        <legend className="mb-3 text-sm font-medium">Параметры Zapret2 v4 (экспериментальный)</legend>
        <div className="grid gap-3 sm:grid-cols-2">
          {fields.map(([key, label, min, max]) => <NumberField key={key} label={label} value={values[key]}
            onChange={(value) => setValues((current) => ({ ...current, [key]: value }))} min={min} max={max} />)}
        </div>
        <p className="text-xs text-text-secondary">Окно ACK задаётся в байтах с учётом wscale. Ноль в SH_CHOP отключает нарезку ServerHello, нулевой бюджет отключает потолок очереди.</p>
        {invalid && <p className="text-xs text-danger">SH_CHOP: 0 или 32–1460. Объём PAWS: оба значения 0 или от 512 до 200000, минимум не больше максимума.</p>}
        <Button type="submit" variant="outline" disabled={busy || invalid || JSON.stringify(initial) === JSON.stringify(values)}>
          Сохранить параметры v4
        </Button>
      </fieldset>
    </form>
  );
}

function V3Options({ hold, total, chop, otherFragment, busy, onChange }: {
  hold: string; total: string; chop: string; otherFragment: Status['v3_other_fragment']; busy: boolean; onChange: Change;
}) {
  const [v3Hold, setV3Hold] = useState(hold);
  const [v3Total, setV3Total] = useState(total);
  const [v3Chop, setV3Chop] = useState(chop);
  const [v3OtherFragment, setV3OtherFragment] = useState(otherFragment);
  const changed = hold !== v3Hold || total !== v3Total || chop !== v3Chop || otherFragment !== v3OtherFragment;

  return (
    <form className="border-t border-border pt-4" onSubmit={(event) => {
        event.preventDefault();
        void onChange({ action: 'v3', hold: Number(v3Hold), total: Number(v3Total), chop: Number(v3Chop), other_fragment: v3OtherFragment });
      }}>
        <fieldset disabled={busy} className="min-w-0 space-y-3">
          <legend className="mb-3 text-sm font-medium">Параметры Zapret2 v3</legend>
          <p className="text-xs text-text-secondary">
            Значения по умолчанию подходят для большинства серверов. Объём PAWS: 0 или от 512 до 200000 байт. Ноль отключает соответствующую часть обработки.
          </p>
          <div className="grid gap-3 sm:grid-cols-3">
            <NumberField label="Окно SYN+ACK, байт" value={v3Hold} onChange={setV3Hold} min={100} max={4000} />
            <NumberField label="Объём служебного потока, байт" value={v3Total} onChange={setV3Total} min={0} max={200000} />
            <NumberField label="Фрагмент ответа, байт" value={v3Chop} onChange={setV3Chop} min={0} max={1460} />
          </div>
          {otherFragment !== undefined && (
            <label className="flex items-center gap-2 text-sm">
              <input type="checkbox" checked={v3OtherFragment === 'on'}
                onChange={(event) => setV3OtherFragment(event.target.checked ? 'on' : 'off')} />
              Фрагментация ответа для остальных устройств
            </label>
          )}
          <Button type="submit" variant="outline" disabled={busy || !changed}>Сохранить параметры v3</Button>
        </fieldset>
    </form>
  );
}

function NumberField({ label, value, onChange, min, max }: {
  label: string; value: string; onChange: (value: string) => void; min: number; max: number;
}) {
  return (
    <label className="block min-w-0 space-y-1.5 text-sm">
      <span>{label}</span>
      <Input type="number" inputMode="numeric" required min={min} max={max}
        value={value} onChange={(event) => onChange(event.target.value)} />
    </label>
  );
}

function V2Options({ win, len, releaseAt, busy, onChange }: {
  win: string; len: string; releaseAt: string; busy: boolean; onChange: Change;
}) {
  const [windowSize, setWindowSize] = useState(win);
  const [segmentLen, setSegmentLen] = useState(len);
  const [release, setRelease] = useState(releaseAt);
  const invalidLen = Boolean(windowSize && segmentLen && Number(segmentLen) >= Number(windowSize));
  const optionsChanged = win !== windowSize || len !== segmentLen || releaseAt !== release;

  return (
    <form className="border-t border-border pt-4" onSubmit={(event) => {
        event.preventDefault();
        if (!invalidLen) {
          void onChange({ action: 'settings', win: Number(windowSize), len: Number(segmentLen), release_at: Number(release) });
        }
      }}>
        <fieldset disabled={busy} className="min-w-0 space-y-3">
          <legend className="mb-3 text-sm font-medium">Параметры Zapret2 v2</legend>
          <div className="grid gap-3 sm:grid-cols-3">
            <NumberField label="Окно (win), байт" value={windowSize} onChange={setWindowSize} min={2} max={1400} />
            <NumberField label="Длина (len), байт" value={segmentLen} onChange={setSegmentLen} min={1} max={1399} />
            <NumberField label="Порог освобождения окна, байт" value={release} onChange={setRelease} min={1} max={65535} />
          </div>
          {invalidLen && <p className="text-xs text-danger">Длина должна быть меньше окна.</p>}
          <Button type="submit" variant="outline" disabled={busy || invalidLen || !optionsChanged}>Сохранить параметры v2</Button>
        </fieldset>
    </form>
  );
}

function IOSOptions({ ios, mss, busy, onChange }: {
  ios: boolean; mss: string; busy: boolean; onChange: Change;
}) {
  const [iosEnabled, setIOSEnabled] = useState(ios);
  const [iosMSS, setIOSMSS] = useState(mss);

  return (
    <form className="border-t border-border pt-4" onSubmit={(event) => {
        event.preventDefault();
        void onChange({ action: 'ios', ios: iosEnabled ? 'on' : 'off', mss: Number(iosMSS) });
      }}>
        <fieldset disabled={busy} className="min-w-0 space-y-3">
          <legend className="mb-3 text-sm font-medium">Профиль iOS в Zapret2 v2</legend>
          <label className="flex min-h-10 items-center gap-2 text-sm">
            <input type="checkbox" className="size-4 accent-accent" checked={iosEnabled}
              onChange={(event) => setIOSEnabled(event.target.checked)} />
            Использовать отдельный профиль iOS
          </label>
          <div className="sm:max-w-52">
            <NumberField label="MSS для iOS, байт" value={iosMSS} onChange={setIOSMSS} min={64} max={1460} />
          </div>
          <p className="text-xs text-text-secondary">Если профиль выключен, iOS использует общую схему v2.</p>
          <Button type="submit" variant="outline" disabled={busy || (iosEnabled === ios && iosMSS === mss)}>
            Сохранить профиль iOS
          </Button>
        </fieldset>
    </form>
  );
}

type IOSMode = NonNullable<Status['ios']>;

const IOS_MODE_LABELS: Record<IOSMode, string> = {
  bypass: 'Полный пропуск iOS',
  exclude: 'Исключить из обработки',
  split: 'Только дробление ServerHello',
  normal: 'Обрабатывать как обычный клиент',
};

function IOSModes({ mode, mss, busy, v3, v31, v5, bypassSupported, onChange }: {
  mode: IOSMode; mss: string; busy: boolean; v3: boolean; v31: boolean; v5: boolean; bypassSupported: boolean; onChange: Change;
}) {
  const [iosMode, setIOSMode] = useState(mode);
  const [iosMSS, setIOSMSS] = useState(mss);

  return (
    <form className="border-t border-border pt-4" onSubmit={(event) => {
        event.preventDefault();
        void onChange({ action: 'ios', ios: iosMode, mss: Number(iosMSS) });
      }}>
        <fieldset disabled={busy} className="min-w-0 space-y-3">
          <legend className="mb-3 text-sm font-medium">Устройства iOS</legend>
          <label className="block space-y-1.5 text-sm">
            <span>Режим обработки</span>
            <Select value={iosMode} onChange={(event) => setIOSMode(event.target.value as IOSMode)}>
              {(Object.keys(IOS_MODE_LABELS) as IOSMode[])
                .filter((value) => value !== 'bypass' || bypassSupported || mode === 'bypass')
                .map((value) => (
                  <option key={value} value={value}>
                    {v3 && value === 'exclude' ? 'Только дробление ServerHello (exclude)' : IOS_MODE_LABELS[value]}
                  </option>
                ))}
            </Select>
          </label>
          {!v3 && !v31 && !v5 && (
            <div className="sm:max-w-52">
              <NumberField label="MSS для iOS, байт" value={iosMSS} onChange={setIOSMSS} min={64} max={1460} />
            </div>
          )}
          <p className="text-xs text-text-secondary">
            {v31
              ? 'В профиле v3.1 «Обрабатывать как обычный клиент» (по умолчанию) применяет к iOS PAWS (TSval) без нарезки ServerHello (нарезка включается параметром sh); «Только дробление ServerHello» оставляет только нарезку ответа (92 байта, если sh=0); «Исключить/Полный пропуск» полностью пропускает iOS.'
              : v3
                ? 'В профиле v3 режимы exclude и split оставляют фрагментацию ответа для iOS.'
                : v5
                  ? 'В профиле v5 «Только дробление ServerHello» (по умолчанию) пускает iOS мимо SYN-лимитера и режет ServerHello по SH_CHOP; «Исключить/Полный пропуск» полностью пропускает iOS; «Как обычный клиент» направляет iOS в общий SYN-лимитер.'
                  : '«Исключить» пропускает устройства iOS мимо обработчика; «дробление» оставляет для них только разбивку ServerHello на части.'}
          </p>
          <Button type="submit" variant="outline" disabled={busy || (iosMode === mode && (v3 || v31 || v5 || iosMSS === mss))}>
            Сохранить режим iOS
          </Button>
        </fieldset>
    </form>
  );
}

function Exclusions({ status, busy, onChange }: { status: Status; busy: boolean; onChange: Change }) {
  const [entry, setEntry] = useState('');
  const [entries, setEntries] = useState<string[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [reload, setReload] = useState(0);

  useEffect(() => {
    let current = true;
    setError(null);
    setEntries(null);
    mtproxylNetApi.zapret2Exclusions().then((entries) => {
      if (current) setEntries(entries);
    }, (error) => {
      if (current) setError(error instanceof Error ? error.message : 'Не удалось загрузить IP-исключения');
    });
    return () => { current = false; };
  }, [status, reload]);

  return (
    <section className="space-y-3 border-t border-border pt-4">
      <h3 className="text-sm font-medium">IP-исключения Zapret2</h3>
      <p className="text-xs text-text-secondary">Указанные клиентские IPv4 и подсети пропускаются во всех профилях.</p>
      {error && <ErrorAlert message={error} onRetry={() => setReload((value) => value + 1)} />}
      {entries === null && !error && <p className="text-sm text-text-secondary">Загрузка списка…</p>}
      {entries?.length === 0 && <p className="text-sm text-text-secondary">Список пуст.</p>}
      {entries && entries.length > 0 && (
        <ul className="divide-y divide-border rounded-lg border border-border">
          {entries.map((entry) => (
            <li key={entry} className="flex items-center justify-between gap-2 px-3 py-1.5">
              <code className="min-w-0 break-all text-sm">{entry}</code>
              <Button variant="ghost" size="sm" disabled={busy} aria-label={`Убрать исключение ${entry}`}
                onClick={() => void onChange({ action: 'remove', entry })}>Убрать</Button>
            </li>
          ))}
        </ul>
      )}
      <form className="flex flex-col gap-2 sm:flex-row sm:items-end" onSubmit={async (event) => {
        event.preventDefault();
        if (await onChange({ action: 'add', entry: entry.trim() })) setEntry('');
      }}>
        <label className="block min-w-0 flex-1 space-y-1.5 text-sm">
          <span>IPv4-адрес или подсеть</span>
          <Input value={entry} onChange={(event) => setEntry(event.target.value)}
            placeholder="192.0.2.0/24" required maxLength={18}
            autoCapitalize="none" autoCorrect="off" spellCheck={false} disabled={busy || entries === null} />
        </label>
        <Button type="submit" variant="outline" disabled={busy || entries === null || !entry.trim()}>
          Добавить исключение
        </Button>
      </form>
    </section>
  );
}
