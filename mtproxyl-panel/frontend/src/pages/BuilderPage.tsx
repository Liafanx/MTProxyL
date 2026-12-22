import { useNavigate } from 'react-router-dom';
import { useParameterTarget } from '@/hooks/useParameterTarget';
import { lazy, Suspense, useEffect, useRef, useState, type FormEvent } from 'react';
import { CheckCircle2, Download, RotateCcw, Terminal, WandSparkles } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { CopyButton } from '@/components/CopyButton';
import { ErrorAlert } from '@/components/ErrorAlert';
import { mtproxylApi } from '@/lib/api';

const ExpertBuilder = lazy(() => import('./ExpertBuilder'));

const engines = { binary: 'Telemt · systemd', docker: 'Telemt · Docker', mtdd: 'mtdd · systemd' };
const protocols = { mtproto: 'MTProto', combined: 'MTProto + WEB', web: 'Только WEB' };
const defaults = {
  mode: 'manager', engine: 'binary', proxy: 'mtproto', port: '443', host: '', sni: '',
  cert: 'off', template: 'stub', web: '', decoy: 'empty', front: 'nginx',
  channel: 'main', net: 'no', direct: 'no', own: 'no', fix: 'v3.1', ipv6: 'auto', branch: 'main',
};
const yesNo = { no: 'Нет', yes: 'Да' };
const control = 'w-full min-w-0 rounded-lg bg-surface-2 border border-border min-h-11 px-3 text-text-primary focus-visible:outline-2 focus-visible:outline-focus-ring';
const card = 'min-w-0 rounded-xl bg-surface border border-border p-4 sm:p-5 space-y-4';
const grid = 'grid min-w-0 gap-4 sm:grid-cols-2';
type Preview = Awaited<ReturnType<typeof mtproxylApi.buildInstall>>;

export default function BuilderPage() {
  const navigate = useNavigate();
  const {target,navigationKey} = useParameterTarget();
  const [expert, setExpert] = useState(false);
  const [draft, setDraft] = useState(0);
  useEffect(() => {
    if (target) { setExpert(true); setDraft(previous => previous || 1); }
  }, [target,navigationKey]);
  const [form, setForm] = useState(defaults);
  const [result, setResult] = useState<Preview>();
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const pending = useRef<AbortController | null>(null);
  useEffect(() => () => pending.current?.abort(), []);

  const reanimator = form.mode === 'reanimator';
  const engine = reanimator ? 'mtdd' : form.engine;
  const proxy = reanimator ? 'mtproto' : form.proxy;
  const mt = proxy !== 'web';
  const web = proxy !== 'mtproto';
  const mask = mt && form.cert !== 'off';
  const split = web && mt && form.port !== '443';
  const direct = engine === 'mtdd' && web && !split;
  const own = engine === 'mtdd' && mask && !reanimator && (!web || (direct && form.direct === 'yes'));

  function change(next: typeof form) {
    pending.current?.abort();
    pending.current = null;
    setBusy(false);
    setResult(undefined);
    setError('');
    setForm(next);
  }
  function select(key: keyof typeof form, label: string, choices: Record<string, string>) {
    return <label className="block min-w-0 space-y-1.5">
      <span className="block text-text-secondary">{label}</span>
      <select aria-label={label} className={control} value={form[key]} onChange={e => change({ ...form, [key]: e.target.value })}>
        {Object.entries(choices).map(([v, name]) => <option key={v} value={v}>{name}</option>)}
      </select>
    </label>;
  }
  function input(key: 'host' | 'sni' | 'web' | 'port', label: string, placeholder: string, required = false) {
    return <label className="block min-w-0 space-y-1.5">
      <span className="block text-text-secondary">{label}</span>
      <input className={control} required={required} placeholder={placeholder} value={form[key]}
        maxLength={key === 'port' ? 5 : 253} inputMode={key === 'port' ? 'numeric' : 'text'}
        autoComplete="off" spellCheck={false} onChange={e => change({ ...form, [key]: e.target.value.trim() })}/>
    </label>;
  }
  function basicFields() {
    const fields: Record<string, string> = {
      mode: form.mode, engine, 'proxy-mode': proxy, branch: form.branch, fix: form.fix,
    };
    if (form.host) fields.host = form.host;
    if (!reanimator && form.ipv6 !== 'auto') fields.ipv6 = form.ipv6;
    if (mt) fields.port = form.port;
    if (mt && form.sni) fields.sni = form.sni;
    if (mask) fields['selfmask-cert'] = form.cert;
    if (mask && !web) fields['selfmask-template'] = form.template;
    if (web) {
      fields['web-domain'] = form.web;
      fields['web-decoy'] = form.decoy;
    }
    if (mask || web) fields.front = form.front;
    if (engine === 'mtdd') {
      fields['mtdd-channel'] = form.channel;
      fields['mtdd-net-opt'] = form.net;
      if (direct) fields['mtdd-web-direct'] = form.direct;
      if (own) fields['mtdd-own-tls'] = form.own;
    }
    return fields;
  }
  async function generate(event: FormEvent) {
    event.preventDefault();
    if (pending.current) return;
    const controller = new AbortController();
    pending.current = controller;
    setError('');
    setBusy(true);
    const fields = basicFields();
    try {
      const preview = await mtproxylApi.buildInstall(fields, controller.signal);
      if (!controller.signal.aborted) setResult(preview);
    } catch (e) {
      if (!controller.signal.aborted) setError(e instanceof Error ? e.message : 'Не удалось проверить параметры');
    } finally {
      if (pending.current === controller) {
        pending.current = null;
        setBusy(false);
      }
    }
  }

  return <div className="mx-auto max-w-7xl p-4 lg:p-6 space-y-5 text-sm text-text-primary">
    <div className="flex items-start justify-between gap-3 flex-wrap">
      <div>
        <h1 className="text-xl font-semibold">Конструктор установки</h1>
        <p className="mt-1 text-text-secondary">Подготовьте команду для нового сервера. Настройки и ключи этого сервера останутся без изменений.</p>
      </div>
      <Button variant="outline" type="button" onClick={() => { change(defaults); setDraft(expert ? draft + 1 : 0); }}><RotateCcw size={15}/>Сбросить</Button>
    </div>
    <div className="flex flex-wrap gap-2" role="group" aria-label="Режим конструктора">
      <Button variant={!expert ? 'default' : 'outline'} aria-pressed={!expert} onClick={() => setExpert(false)}>Простой</Button>
      <Button variant={expert ? 'default' : 'outline'} aria-pressed={expert} onClick={() => {
        if (!expert) { change(form); setDraft(draft || 1); setExpert(true); }
      }}>Экспертный</Button>
      {!expert && <Button variant="outline" onClick={() => navigate('?param=templates')}>Шаблоны</Button>}
    </div>
    {draft > 0 && <Suspense fallback={<p>Загружаем параметры…</p>}>
      <ExpertBuilder key={draft} active={expert} fields={basicFields()}/>
    </Suspense>}
    {!expert && <div className="grid gap-4 items-start xl:grid-cols-[minmax(0,3fr)_minmax(0,2fr)]">
      <form className="min-w-0 space-y-4" onSubmit={generate} id="install-builder">
        <section className={card}>
          <h2 className="font-semibold text-base">Сервер и движок</h2>
          <div className={grid}>
            {select('mode', 'Режим работы', { manager: 'Manager', reanimator: 'Реаниматор' })}
            {select('branch', 'Ветка MTProxyL', { main: 'main · стабильная', dev: 'dev · тестовая' })}
            {!reanimator && select('engine', 'Движок', engines)}
            {!reanimator && select('proxy', 'Тип прокси', protocols)}
          </div>
          {reanimator && <p className="text-text-secondary">В этом режиме установщик поддерживает только mtdd с MTProto.</p>}
        </section>
        <section className={card}>
          <h2 className="font-semibold text-base">Подключение и маскировка</h2>
          <div className={grid}>
            {input('host', 'Адрес в ссылках', 'Определить автоматически')}
            {mt && input('port', 'Порт MTProto', '443', true)}
            {mt && input('sni', 'Домен FakeTLS (SNI)', mask ? 'proxy.example.org' : 'По умолчанию', mask)}
            {mt && select('cert', 'Selfmask на домене SNI', { off: 'Отключён', letsencrypt: "Let's Encrypt", selfsigned: 'Самоподписанный' })}
            {mask && !web && select('template', 'Заглушка Selfmask', { stub: 'Стандартная', filemanager: 'Файловый менеджер', catrunner: 'Cat Runner', mekorunner: 'Meko Runner', mekodoom: 'MekoDoom' })}
            {web && input('web', 'Домен WEB', 'web.example.org', true)}
            {web && select('decoy', 'Заглушка WEB', { empty: 'Пустая', site: 'Сайт', mekodoom: 'MekoDoom' })}
            {(web || mask) && select('front', 'Веб-сервер', { nginx: 'nginx', caddy: 'Caddy', haproxy: 'HAProxy' })}
          </div>
          {web && <p className="text-text-secondary">WEB использует порт 443 и сертификат Let’s Encrypt. {mt && !split && 'Для общего порта укажите разные домены WEB и FakeTLS.'}</p>}
        </section>
        <section className={card}>
          <h2 className="font-semibold text-base">Сетевые параметры</h2>
          <div className={grid}>
            {select('fix', 'Профиль', {
              'v3.1': 'Zapret2 v3.1', v6: 'Zapret2 v6', v5: 'Zapret2 v5', v4: 'Zapret2 v4',
              v3: 'Zapret2 v3', v2: 'Zapret2 v2', v1: 'Zapret2 v1', dec2026: 'Smart Limiter December 2026',
              meko: 'Smart Limiter Meko', classic: 'Classic Limiter', off: 'Без профиля',
            })}
            {!reanimator && select('ipv6', 'Поддержка IPv6', { auto: 'Авто (по умолчанию)', yes: 'Включить (IPv4 + IPv6)', no: 'Выключить (только IPv4)' })}
            {engine === 'mtdd' && select('channel', 'Канал mtdd', { main: 'main', dev: 'dev' })}
            {engine === 'mtdd' && select('net', 'Оптимизация сети mtdd', yesNo)}
            {direct && select('direct', 'Прямой WEB/TLS на mtdd', yesNo)}
            {own && select('own', 'Свой TLS mtdd для Selfmask', yesNo)}
          </div>
          {engine === 'mtdd' && mask && web && !own && <p className="text-text-secondary">Для своего TLS mtdd вместе с WEB выберите порт 443 и включите прямой WEB/TLS.</p>}
        </section>
      </form>
      <section className={card + ' xl:sticky xl:top-4'}>
        <h2 className="flex items-center gap-2 font-semibold text-base"><Terminal size={18}/>План установки</h2>
        <dl className="space-y-2">
          {[
            ['Движок', engines[engine as keyof typeof engines]],
            ['MTProto', mt ? 'TCP ' + (form.port || '—') : 'Отключён'],
            ['WEB', web ? 'TCP 443' : 'Отключён'],
            ['IPv6', reanimator ? 'Только Manager' : ({ auto: 'Авто', yes: 'Включена', no: 'Выключена' }[form.ipv6] || form.ipv6)],
            ['Ветка', form.branch],
          ].map(([label, value]) => <div key={label} className="flex justify-between gap-2">
            <dt className="text-text-secondary">{label}</dt><dd className="text-right">{value}</dd>
          </div>)}
        </dl>
        {error && <ErrorAlert message={error}/>}
        {!result ? <>
          <p className="text-text-secondary">Проверим параметры без запуска установки. Новые ключи создаст установщик на целевом сервере.</p>
          <Button className="w-full" type="submit" form="install-builder" disabled={busy}>
            <WandSparkles size={16}/>{busy ? 'Проверяем…' : 'Собрать команду'}
          </Button>
        </> : <>
          <p className="flex items-center gap-2 text-success" role="status"><CheckCircle2 size={16}/>Параметры проверены</p>
          <pre className="bg-background p-3 rounded-lg whitespace-pre-wrap wrap-anywhere text-xs leading-relaxed select-all">{result.command}</pre>
          <div className="flex flex-wrap gap-3">
            <CopyButton text={result.command} label="Копировать"/>
            <a className="inline-flex items-center gap-2 min-h-10 hover:underline" download="mtproxyl-install.sh"
              href={'data:text/plain;charset=utf-8,' + encodeURIComponent('#!/bin/bash\n' + result.command + '\n')}>
              <Download size={15}/>Скачать .sh
            </a>
          </div>
          <ul className="text-text-secondary list-disc pl-5 space-y-2">{result.notes.map(note => <li key={note}>{note}</li>)}</ul>
        </>}
      </section>
    </div>}
  </div>;
}
