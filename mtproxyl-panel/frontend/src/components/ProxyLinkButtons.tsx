import { useState } from 'react';
import { CopyButton } from '@/components/CopyButton';

export interface ProxyLink {
  url: string;     // full tg://proxy link, with the `comment` already appended
  domain: string;  // display label: masking domain, or the real server for the default
  isDefault: boolean;
}

export interface ProxyLinkGroup {
  label: string;
  links: ProxyLink[];
}

function ProxyLinkGroupButtons({ group }: { group: ProxyLinkGroup }) {
  const [idx, setIdx] = useState(0);
  const selected = group.links[Math.min(idx, group.links.length - 1)];
  const showDomainSelect = group.label === 'TLS' && group.links.length > 1;
  // Веб-вариант есть только у tg://proxy. У WEB-ссылки схема tg://webproxy,
  // и replace её не трогал — вторая кнопка копировала то же самое.
  const webUrl = selected.url.startsWith('tg://proxy')
    ? selected.url.replace('tg://proxy', 'https://t.me/proxy')
    : undefined;

  return (
    <div className="flex min-w-0 max-w-full flex-col items-start gap-1.5">
      <div className="flex items-center gap-1">
        <CopyButton text={selected.url} label={group.label} />
        {webUrl && <CopyButton text={webUrl} label="t.me" />}
      </div>
      {showDomainSelect && (
        <select
          value={idx}
          onChange={(e) => setIdx(Number(e.target.value))}
          aria-label="Выбор TLS-домена прокси"
          className="max-w-full w-[200px] min-w-0 truncate rounded-md border border-border bg-background px-2 py-1 font-mono text-xs text-text-primary focus:border-accent focus:outline-none"
        >
          {group.links.map((l, i) => (
            <option key={i} value={i}>
              {l.isDefault ? `${l.domain} (default)` : l.domain}
            </option>
          ))}
        </select>
      )}
    </div>
  );
}

export function ProxyLinkButtons({ links }: { links: ProxyLinkGroup[] }) {
  if (links.length === 0) {
    return <span className="text-text-secondary text-xs">Нет ссылок</span>;
  }
  // Кнопки протоколов идут одной строкой и переносятся только по нехватке
  // ширины: столбиком они раздували высоту строки в списке пользователей.
  return (
    <div className="flex min-w-0 flex-wrap items-start gap-x-1.5 gap-y-1.5">
      {links.map((group) => (
        <ProxyLinkGroupButtons key={group.label} group={group} />
      ))}
    </div>
  );
}
