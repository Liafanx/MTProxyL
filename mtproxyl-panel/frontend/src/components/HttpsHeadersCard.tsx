import { useState } from 'react';
import { CollapsibleSection } from '@/components/CollapsibleSection';
import { ErrorAlert } from '@/components/ErrorAlert';
import { ParamField } from '@/components/ParamField';
import { useActionLock, usePageRead } from '@/hooks/usePageRequests';
import { mtproxylSettingsApi, type MtproxylSetting } from '@/lib/api';

export function HttpsHeadersCard({ disabled = false }: { disabled?: boolean }) {
  const [params, setParams] = useState<MtproxylSetting[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [saved, setSaved] = useState(false);
  const beginRead = usePageRead();
  const {pending, exclusive} = useActionLock();

  const load = async () => {
    const signal = beginRead();
    if (signal.aborted) return;
    setError('');
    setLoading(true);
    try {
      const values = await mtproxylSettingsApi.list(signal);
      if (!signal.aborted) setParams(values.filter(p => p.key.startsWith('HTTPS_') && p.supported !== false));
    } catch (e) {
      if (!signal.aborted) setError(e instanceof Error ? e.message : 'Не удалось прочитать заголовки');
    } finally {
      if (!signal.aborted) setLoading(false);
    }
  };

  const save = exclusive(async (key: string, value: string) => {
    setSaved(false);
    setError('');
    try {
      await mtproxylSettingsApi.set(key, value);
      await load();
      setSaved(true);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось сохранить заголовки');
    }
  });

  return (
    <CollapsibleSection title="HTTPS-заголовки Selfmask и WEB" defaultOpen={false}
      onOpen={() => { setSaved(false); if (!pending) void load(); }}>
      <div className="space-y-3">
        <p className="text-sm text-text-secondary">
          HSTS переводит HTTP на HTTPS на всех портах домена с доверенным сертификатом.
          Отключение отправляет max-age=0. Permissions-Policy запрещает камеру, микрофон и геолокацию.
          Свой конфиг и внешний HAProxy нужно обновить вручную.
        </p>
        {error && <ErrorAlert message={error} onRetry={load} />}
        {loading && <p role="status">Загрузка заголовков…</p>}
        {!loading && !error && !params.length && <p>Параметры недоступны в этой версии MTProxyL.</p>}
        {params.map(p => (
          <label key={p.key} className="flex flex-wrap items-center justify-between gap-2 text-sm">
            <span className="min-w-0 flex-1 basis-64">{p.description}</span>
            <ParamField param={p} value={p.value} disabled={disabled || pending || loading}
              onChange={value => void save(p.key, value)} />
          </label>
        ))}
        {saved && !error && <p role="status" className="text-sm text-ok">Заголовки сохранены</p>}
      </div>
    </CollapsibleSection>
  );
}
