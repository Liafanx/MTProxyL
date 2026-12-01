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
  const { profile, v2_win, v2_len, v2_release_at, ios, ios_mss, v2_ios, v2_ios_mss, pace_rate, pace_burst } = status;
  const v3Ready = Boolean(pace_rate && pace_burst);

  return (
    <Card>
      <CardHeader><CardTitle>Профили Zapret2</CardTitle></CardHeader>
      <CardContent className="space-y-5">
        {profile && v2_win && v2_len && v2_release_at && (ios || (typeof v2_ios === 'boolean' && v2_ios_mss)) ? (
          <>
            <div className="space-y-2">
              <div className="flex flex-wrap items-center gap-2">
                {(['v1', 'v2'] as const).map((value) => (
                  <Button key={value} variant={profile === value ? 'default' : 'outline'}
                    aria-pressed={profile === value} disabled={busy || profile === value}
                    onClick={() => void onChange({ action: 'profile', profile: value })}>
                    {value === 'v1' ? 'Zapret2 v1' : 'Zapret2 v2 (бета)'}
                  </Button>
                ))}
                {v3Ready && (
                  <Button variant={profile === 'v3' ? 'default' : 'outline'}
                    aria-pressed={profile === 'v3'} disabled={busy || profile === 'v3'}
                    onClick={() => void onChange({ action: 'profile', profile: 'v3' })}>
                    Zapret2 v3 (пейсер)
                  </Button>
                )}
              </div>
              <p className="text-xs text-text-secondary">
                {status.service_active ? 'При смене профиля служба Zapret2 перезапускается.' : 'Профиль сохранится для следующего запуска Zapret2.'}
              </p>
            </div>
            {v3Ready && (
              <PaceOptions key={JSON.stringify([pace_rate, pace_burst])}
                rate={pace_rate ?? ''} burst={pace_burst ?? ''} busy={busy} onChange={onChange} />
            )}
            <V2Options key={JSON.stringify([v2_win, v2_len, v2_release_at])}
              win={v2_win} len={v2_len} releaseAt={v2_release_at} busy={busy} onChange={onChange} />
            {ios ? (
              <IOSModes key={JSON.stringify([ios, ios_mss])}
                mode={ios} mss={ios_mss ?? '92'} busy={busy} onChange={onChange} />
            ) : (
              <IOSOptions key={JSON.stringify([v2_ios, v2_ios_mss])}
                ios={v2_ios ?? false} mss={v2_ios_mss ?? '92'} busy={busy} onChange={onChange} />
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

function PaceOptions({ rate, burst, busy, onChange }: {
  rate: string; burst: string; busy: boolean; onChange: Change;
}) {
  const [paceRate, setPaceRate] = useState(rate);
  const [paceBurst, setPaceBurst] = useState(burst);
  const changed = rate !== paceRate || burst !== paceBurst;

  return (
    <form className="border-t border-border pt-4" onSubmit={(event) => {
        event.preventDefault();
        void onChange({ action: 'pace', rate: Number(paceRate), burst: Number(paceBurst) });
      }}>
        <fieldset disabled={busy} className="min-w-0 space-y-3">
          <legend className="mb-3 text-sm font-medium">Темп Zapret2 v3</legend>
          <p className="text-xs text-text-secondary">
            Ограничивает число новых TCP-рукопожатий с одного IP: по умолчанию 14 в минуту, burst 1.
            Установленные соединения и передача данных не ограничиваются.
          </p>
          <div className="grid gap-3 sm:grid-cols-2">
            <NumberField label="Новых рукопожатий на IP в минуту" value={paceRate} onChange={setPaceRate} min={1} max={14} />
            <NumberField label="burst (рекомендуется 1)" value={paceBurst} onChange={setPaceBurst} min={1} max={10} />
          </div>
          {Number(paceBurst) > 1 && <p className="text-xs text-danger">burst больше 1 поднимает несколько рукопожатий сразу и снижает защиту.</p>}
          <Button type="submit" variant="outline" disabled={busy || !changed}>Сохранить темп v3</Button>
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

type IOSMode = 'exclude' | 'split' | 'normal';

const IOS_MODE_LABELS: Record<IOSMode, string> = {
  exclude: 'Исключить из обработки',
  split: 'Только дробление ServerHello',
  normal: 'Обрабатывать как обычный клиент',
};

function IOSModes({ mode, mss, busy, onChange }: {
  mode: IOSMode; mss: string; busy: boolean; onChange: Change;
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
              {(Object.keys(IOS_MODE_LABELS) as IOSMode[]).map((value) => (
                <option key={value} value={value}>{IOS_MODE_LABELS[value]}</option>
              ))}
            </Select>
          </label>
          <div className="sm:max-w-52">
            <NumberField label="MSS для iOS, байт" value={iosMSS} onChange={setIOSMSS} min={64} max={1460} />
          </div>
          <p className="text-xs text-text-secondary">
            Действует во всех профилях Zapret2. «Исключить» пропускает устройства iOS мимо обработчика;
            «дробление» оставляет для них только разбивку ServerHello на части.
          </p>
          <Button type="submit" variant="outline" disabled={busy || (iosMode === mode && iosMSS === mss)}>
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
      <p className="text-xs text-text-secondary">Указанные клиентские IPv4 и подсети пропускаются в обоих профилях.</p>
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
