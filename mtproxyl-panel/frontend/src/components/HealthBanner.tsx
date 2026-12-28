import type { ReactNode } from 'react';
import { cn } from '@/lib/utils';
import type { PillState } from '@/components/ui/state-pill';

const tones: Record<PillState, string> = {
  ok: 'bg-ok text-ok', warn: 'bg-warn text-warn', error: 'bg-error text-error', muted: 'bg-muted text-muted',
};

export interface HealthFact {
  key: string;
  label: string;
  value: ReactNode;
}

interface HealthBannerProps {
  state: PillState;
  title: string;
  detail?: string;
  facts?: HealthFact[];
  aside?: ReactNode;
}

export function HealthBanner({ state, title, detail, facts = [], aside }: HealthBannerProps) {
  return (
    <section className="flex flex-col gap-3 rounded-2xl border border-border bg-surface px-4 py-3.5 lg:px-5 lg:py-4 xl:flex-row xl:items-center xl:justify-between">
      <div className="flex min-w-0 items-start gap-3">
        <span aria-hidden="true" className={cn('mt-1.5 size-2.5 shrink-0 rounded-full shadow-[0_0_0_5px_color-mix(in_srgb,currentColor_13%,transparent)]', tones[state])} />
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-2">
            <h2 className="text-[17px] font-bold leading-tight tracking-tight text-text md:text-[19px]">{title}</h2>
            {aside}
          </div>
          {detail && <p className="mt-1 text-meta text-text-muted wrap-anywhere">{detail}</p>}
        </div>
      </div>
      {facts.length > 0 && (
        <dl className="grid grid-cols-2 gap-x-4 gap-y-2 border-t border-border pt-3 min-[480px]:grid-cols-4 xl:flex xl:flex-wrap xl:justify-end xl:gap-x-6 xl:border-0 xl:pt-0">
          {facts.map((fact) => (
            <div key={fact.key} className="min-w-0">
              <dt className="text-meta text-text-muted">{fact.label}</dt>
              <dd className="mt-0.5 wrap-anywhere text-row font-semibold tabular-nums text-text">{fact.value}</dd>
            </div>
          ))}
        </dl>
      )}
    </section>
  );
}
