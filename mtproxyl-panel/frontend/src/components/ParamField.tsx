import { Input } from '@/components/ui/input';
import { Toggle } from '@/components/ui/toggle';
import { cn } from '@/lib/utils';

/**
 * Минимум, который нужен полю: строка валидатора из каталога MTProxyL.
 *
 * Каталоги разные (NFT, Selfmask, экспертный) и поля у записей отличаются,
 * поэтому требуем только то, что действительно используется.
 */
export interface CatalogParam {
  validator: string;
  description?: string;
  key?: string;
}

/**
 * Подбирает поле ввода по валидатору, пришедшему от MTProxyL.
 *
 * Правила проверки живут в bash-каталоге, поэтому интерфейс их не дублирует,
 * а выводит из строки валидатора — иначе они разъезжались бы при изменении
 * каталога.
 */
export function ParamField({
  param,
  value,
  onChange,
  disabled,
}: {
  param: CatalogParam;
  value: string;
  onChange: (v: string) => void;
  disabled?: boolean;
}) {
  const label = param.description || param.key;
  const selectClass =
    'h-10 w-full min-w-0 sm:max-w-sm rounded-lg border border-border bg-surface-2 px-3 text-base sm:text-sm text-text-primary focus:outline-none focus:ring-2 focus:ring-accent/50 disabled:opacity-50 disabled:cursor-not-allowed';

  if (param.validator === 'bool') {
    const checked = value === 'true';
    return (
      <label className={cn('inline-flex min-h-10 items-center gap-3 select-none', disabled ? 'cursor-not-allowed opacity-60' : 'cursor-pointer')}>
        <Toggle
          checked={checked}
          disabled={disabled}
          aria-label={label || 'Переключатель'}
          onChange={(next) => onChange(next ? 'true' : 'false')}
        />
        <span className="text-sm text-text-secondary">{checked ? 'Включено' : 'Выключено'}</span>
      </label>
    );
  }

  if (param.validator.startsWith('enum:')) {
    const options = param.validator.slice('enum:'.length).split(',');
    return (
      <select aria-label={label} value={value} disabled={disabled} onChange={(e) => onChange(e.target.value)} className={selectClass}>
        {options.map((o) => (
          <option key={o} value={o}>
            {(param.key === 'PROXY_IPV6' ? { auto: 'Авто (по умолчанию)', true: 'Включено', false: 'Выключено' } : { silent: 'Тихий', normal: 'Обычный', verbose: 'Подробный', debug: 'Отладка' } as Record<string, string>)[o] || o}
          </option>
        ))}
      </select>
    );
  }

  const range = param.validator.match(/^range:(\d+):(\d+)$/);
  return (
    <Input
      aria-label={label}
      value={value}
      disabled={disabled}
      type={range ? 'number' : 'text'}
      min={range?.[1]}
      max={range?.[2]}
      onChange={(e) => onChange(e.target.value)}
      className="sm:max-w-sm"
    />
  );
}
