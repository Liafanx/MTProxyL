import { useState } from 'react';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { ErrorAlert } from '@/components/ErrorAlert';
import { OperationProgress } from '@/components/OperationProgress';
import { mtproxylApi } from '@/lib/api';
import { useMtproxylOperation } from '@/hooks/useMtproxyl';
import { useConfirm } from '@/hooks/useConfirm';

export function MtddWebTLSCard() {
  const [cert, setCert] = useState('');
  const [key, setKey] = useState('');
  const [error, setError] = useState<string | null>(null);
  const confirm = useConfirm();
  const { operation, start, dismiss, running } = useMtproxylOperation(undefined, ['web:tls']);

  const apply = async (off = false) => {
    const ok = await confirm({
      title: off ? 'Отключить встроенный TLS mtdd' : 'Включить встроенный TLS mtdd',
      message: off
        ? 'Вернуть завершение TLS во frontend? WEB будет переприменён.'
        : 'Включить встроенный TLS mtdd? WEB будет переприменён.',
      confirmLabel: off ? 'Отключить' : 'Включить',
      variant: 'default',
    });
    if (!ok) return;
    try {
      setError(null);
      start(await mtproxylApi.webTLS(cert, key, off));
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось изменить TLS');
    }
  };

  return (
    <Card>
      <CardHeader><CardTitle>Встроенный TLS mtdd</CardTitle></CardHeader>
      <CardContent className="space-y-3">
        <p className="text-sm text-text-secondary">
          mtdd может завершать TLS самостоятельно. Укажите PEM-файлы,
          доступные пользователю службы. При продлении mtdd перечитывает их автоматически.
        </p>
        {error && <ErrorAlert message={error} />}
        {operation && <OperationProgress operation={operation} onDismiss={dismiss} />}
        <div className="grid gap-3 md:grid-cols-2">
          <label className="text-sm">
            Сертификат PEM
            <Input value={cert} onChange={(e) => setCert(e.target.value)}
              placeholder="/etc/mtdd/web-tls/cert.pem" disabled={running} />
          </label>
          <label className="text-sm">
            Приватный ключ PEM
            <Input value={key} onChange={(e) => setKey(e.target.value)}
              placeholder="/etc/mtdd/web-tls/key.pem" disabled={running} />
          </label>
        </div>
        <div className="flex gap-2 flex-wrap">
          <Button onClick={() => void apply()} disabled={running || !cert || !key}>
            Включить TLS mtdd
          </Button>
          <Button variant="outline" onClick={() => void apply(true)} disabled={running}>
            TLS во frontend
          </Button>
        </div>
      </CardContent>
    </Card>
  );
}
