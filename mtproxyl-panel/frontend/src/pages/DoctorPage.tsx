import { useEffect, useRef, useState } from 'react';
import { AlertTriangle, CheckCircle2, CircleHelp, Download, Info, Stethoscope, XCircle } from 'lucide-react';
import { Link } from 'react-router-dom';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { ErrorAlert } from '@/components/ErrorAlert';
import { mtproxylApi, type DoctorReport } from '@/lib/api';

const states = {
  ok: { icon: CheckCircle2, text: 'В норме', color: 'text-success' },
  error: { icon: XCircle, text: 'Ошибка', color: 'text-error' },
  warn: { icon: AlertTriangle, text: 'Внимание', color: 'text-warning' },
  skip: { icon: CircleHelp, text: 'Не проверено', color: 'text-text-secondary' },
  info: { icon: Info, text: 'Сведения', color: 'text-accent' },
};

function download(report: DoctorReport) {
  const link = document.createElement('a');
  link.href = URL.createObjectURL(new Blob([JSON.stringify(report, null, 2)], { type: 'application/json' }));
  link.download = `mtproxyl-doctor-${report.checked_at.replace(/:/g, '-')}.json`;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 1000);
}

export default function DoctorPage() {
  const [report, setReport] = useState<DoctorReport>();
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [issuesOnly, setIssuesOnly] = useState(false);
  const running = useRef<AbortController | null>(null);
  useEffect(() => () => running.current?.abort(), []);

  async function run() {
    if (running.current) return;
    const controller = new AbortController();
    running.current = controller;
    setError('');
    setReport(undefined);
    setBusy(true);
    setIssuesOnly(false);
    try {
      const result = await mtproxylApi.doctor(controller.signal);
      if (!controller.signal.aborted) setReport(result);
    } catch (e) {
      if (!controller.signal.aborted) setError(e instanceof Error ? e.message : 'Не удалось проверить сервер');
    } finally {
      running.current = null;
      if (!controller.signal.aborted) setBusy(false);
    }
  }

  const checks = report?.checks ?? [];
  const count = (status: string) => checks.filter(c => c.status === status).length;
  const issues = checks.filter(c => c.status === 'error' || c.status === 'warn');
  const rows = issuesOnly ? issues : checks;
  const groups = [...new Set(rows.map(c => c.group))];
  return (
    <div className="p-4 lg:p-6 space-y-4">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h1 className="text-xl font-semibold text-text-primary">MTProxyL Doctor</h1>
          <p className="mt-1 text-sm text-text-secondary">Проверка сервера без изменения настроек и перезапуска служб.</p>
        </div>
        <Button onClick={run} disabled={busy}>
          <Stethoscope size={16} aria-hidden />{busy ? 'Проверяем…' : report ? 'Проверить снова' : 'Проверить сервер'}
        </Button>
      </div>
      {error && <ErrorAlert message={error} />}
      <div role="status" className="text-sm text-text-secondary">
        {busy && 'Проверяем ресурсы, движок, порты и сертификаты. Это может занять до минуты.'}
        {report && <>MTProxyL {report.version} · {new Date(report.checked_at).toLocaleString('ru-RU')} · Ошибок {count('error')} · Предупреждений {count('warn')} · Не проверено {count('skip')}</>}
      </div>
      {report && (
        <div className="flex flex-wrap items-center gap-2">
          {issues.length > 0 && <Button variant="outline" aria-pressed={issuesOnly} onClick={() => setIssuesOnly(!issuesOnly)}>
            {issuesOnly ? 'Все проверки' : 'Только проблемы'}
          </Button>}
          <Button variant="outline" onClick={() => download(report)}><Download size={16} aria-hidden />Скачать отчёт</Button>
        </div>
      )}
      <div className="grid gap-4 xl:grid-cols-2 items-start">
        {groups.map(group => (
          <Card key={group} className="min-w-0">
            <CardHeader><CardTitle>{group}</CardTitle></CardHeader>
            <CardContent>
              <ul className="space-y-4">
                {rows.filter(c => c.group === group).map((row, i) => {
                  const { icon: Icon, text, color } = states[row.status];
                  return (
                    <li key={i} className="flex gap-2 text-sm wrap-anywhere">
                      <Icon className={`mt-0.5 shrink-0 ${color}`} size={17} aria-hidden />
                      <div>
                        <div className="font-medium text-text-primary">{row.title} <span className={`ml-1 text-xs ${color}`}>{text}</span></div>
                        <p className="text-text-secondary">{row.detail}</p>
                        {row.hint && <p className="mt-1 text-text-primary">{row.hint}</p>}
                      </div>
                    </li>
                  );
                })}
              </ul>
            </CardContent>
          </Card>
        ))}
      </div>
      <p className="text-sm text-text-secondary max-w-3xl">
        Doctor проверяет сервер изнутри. Отсутствие IPv6 само по себе не означает сбой.
        Для проверки извне откройте <Link to="/availability" className="text-accent underline">«Доступность из России»</Link>.
        В отчёт входят версии, порты и счётчики без имён пользователей, ключей, IP и доменов.
      </p>
    </div>
  );
}
