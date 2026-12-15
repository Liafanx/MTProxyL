import { useState } from 'react';
import { ArrowRightLeft } from 'lucide-react';
import { Select } from '@/components/ui/select';
import { Input } from '@/components/ui/input';
import { Button } from '@/components/ui/button';
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogFooter } from '@/components/ui/dialog';
import { ErrorAlert } from '@/components/ErrorAlert';
import { OperationProgress } from '@/components/OperationProgress';
import { mtproxylApi } from '@/lib/api';
import { useMtproxyl, useMtproxylOperation } from '@/hooks/useMtproxyl';

type SwitchPlan = Awaited<ReturnType<typeof mtproxylApi.engineKindPlan>>;

export function EngineSwitchCard() {
  const { enabled, mode, engineKind, refresh } = useMtproxyl();
  const [plan, setPlan] = useState<SwitchPlan | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [channel, setChannel] = useState('main');
  const [version, setVersion] = useState('');
  const canChoose = plan?.to === 'mtdd' && !!plan.mtdd_channel;
  const selection = channel === 'version' ? version.trim() : channel;
  const invalidVersion = canChoose && channel === 'version' && !/^v?\d+\.\d+\.\d+(-mtproxyl\.\d+)?$/.test(selection);
  const [previewing, setPreviewing] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const { operation, start, dismiss, running } = useMtproxylOperation(
    () => { void refresh?.(); }, ['engine:kind'],
  );

  if (!enabled || mode !== 'manager') return null;

  const preview = async () => {
    setError(null);
    setChannel('main');
    setVersion('');
    setPreviewing(true);
    try {
      setPlan(await mtproxylApi.engineKindPlan(engineKind === 'mtdd' ? 'telemt' : 'mtdd'));
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось проверить переход');
    } finally {
      setPreviewing(false);
    }
  };

  const confirm = async () => {
    if (!plan || plan.blockers.length || invalidVersion || running || submitting) return;
    if (plan.from !== engineKind || (plan.to !== 'telemt' && plan.to !== 'mtdd')) {
      setPlan(null);
      setError('Движок изменился. Проверьте переход заново.');
      void refresh?.();
      return;
    }
    setSubmitting(true);
    try {
      start(await mtproxylApi.engineKindSwitch(plan.to, canChoose ? selection : undefined));
      setPlan(null);
    } catch (e) {
      setPlan(null);
      setError(e instanceof Error ? e.message : 'Не удалось сменить движок');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <section className="rounded-lg border border-border bg-surface p-4 lg:p-5 space-y-3" aria-label="Смена движка">
      <h2 className="text-sm font-semibold text-text-primary">Движок прокси</h2>
      <div className="flex flex-wrap items-center justify-between gap-3">
        <p className="text-sm text-text-secondary">Сейчас используется <strong className="text-text-primary">{engineKind}</strong></p>
        <Button onClick={() => void preview()} disabled={previewing || submitting || running}>
          <ArrowRightLeft size={16} className="mr-2 shrink-0" />
          {previewing ? 'Проверяем переход…' : `Сменить на ${engineKind === 'mtdd' ? 'telemt' : 'mtdd'}`}
        </Button>
      </div>
      <p className="text-xs text-text-secondary">Перед переключением будут показаны изменения настроек. Движок перезапустится.</p>
      {error && <ErrorAlert message={error} />}
      <OperationProgress operation={operation} onDismiss={dismiss} />
      <Dialog open={plan !== null} onClose={() => { if (!submitting) setPlan(null); }}>
        <DialogContent>
          <DialogHeader><DialogTitle>Смена движка: {plan?.from} → {plan?.to}</DialogTitle></DialogHeader>
          {plan && <div className="space-y-3 text-sm text-text-secondary break-words">
            {plan.blockers.length > 0 ? <>
              <p className="text-warning">Переход пока недоступен:</p>
              <ul className="list-disc pl-5 space-y-2">{plan.blockers.map((reason, i) => <li key={i}>{reason}</li>)}</ul>
            </> : <>
              {canChoose && <div className="space-y-2">
                <label className="block font-medium text-text-primary" htmlFor="mtdd-channel">Сборка mtdd</label>
                <Select id="mtdd-channel" value={channel} disabled={submitting} onChange={(e) => setChannel(e.target.value)}>
                  <option value="main">main — последняя стабильная</option>
                  <option value="dev">dev — тестовая</option>
                  <option value="version">Указать версию</option>
                </Select>
                {channel === 'version' && <>
                  <Input aria-label="Версия mtdd" placeholder="Например, 1.0.3" value={version} disabled={submitting}
                    onChange={(e) => setVersion(e.target.value)} />
                  {invalidVersion && version && <p className="text-warning">Введите номер версии, например 1.0.3.</p>}
                </>}
              </div>}
              <p>Прокси перезапустится, активные соединения переподключатся. При ошибке MTProxyL вернёт прежний движок.</p>
              {plan.changes.length > 0 && <>
                <p className="font-medium text-text-primary">Изменения настроек</p>
                <ul className="list-disc pl-5 space-y-2">{plan.changes.map((change, i) => <li key={i}>{change}</li>)}</ul>
              </>}
            </>}
          </div>}
          <DialogFooter>
            <Button variant="outline" onClick={() => setPlan(null)} disabled={submitting}>Отмена</Button>
            <Button onClick={() => void confirm()} disabled={!plan || plan.blockers.length > 0 || invalidVersion || running || submitting}>
              {submitting ? 'Переключаем…' : 'Подтвердить переключение'}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </section>
  );
}
