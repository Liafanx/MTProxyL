import { Link } from 'react-router-dom'
import { ArrowUpRight } from 'lucide-react'
import type { ReactNode } from 'react'
import { cn } from '@/lib/utils'
import { Sparkline, type SparklineTone } from '@/components/charts/Sparkline'

interface MetricCardProps {
  label: string
  value: string | number
  icon?: ReactNode
  variant?: 'default' | 'success' | 'warning' | 'danger'
  status?: 'ok' | 'warn' | 'error'
  caption?: string
  series?: number[]
  to?: string
  className?: string
}

const TONE: Record<NonNullable<MetricCardProps['variant']>, SparklineTone> = {
  default: 'accent',
  success: 'ok',
  warning: 'warn',
  danger: 'error',
}

const TONE_TEXT: Record<SparklineTone, string> = {
  accent: 'text-accent',
  ok: 'text-ok',
  warn: 'text-warn',
  error: 'text-error',
  muted: 'text-text-muted',
}

/** График занимает отдельную полосу и не закрывает число или подпись. */
export function MetricCard({ label, value, icon, variant = 'default', status, caption, series, to, className }: MetricCardProps) {
  const tone = status === 'warn' ? 'warn' : status === 'error' ? 'error' : TONE[variant]
  const hasSeries = (series?.length ?? 0) >= 2
  return (
    <div className={cn('metric relative flex min-w-0 flex-col overflow-hidden rounded-xl border border-border bg-surface px-3 pt-3', hasSeries ? 'pb-7' : 'pb-3', to && 'transition-colors hover:border-accent/60 hover:bg-surface-2', className)}>
      <div className="flex items-start gap-1.5 text-meta font-medium leading-tight text-text-muted">
        {icon && <span aria-hidden="true" className={cn('mt-px shrink-0', TONE_TEXT[tone])}>{icon}</span>}
        <span className="min-w-0 wrap-anywhere">{label}</span>
        {to && (
          <Link to={to} aria-label={to === '/users' ? 'Перейти к пользователям' : 'Открыть статистику трафика'}
            className="ml-auto shrink-0 text-text-muted after:absolute after:inset-0 after:z-10 after:rounded-xl hover:text-accent focus-visible:after:ring-2 focus-visible:after:ring-inset focus-visible:after:ring-accent">
            <ArrowUpRight size={14} aria-hidden="true" />
          </Link>
        )}
      </div>
      <span className="metric-value mt-2.5 block wrap-anywhere font-bold leading-tight tracking-tight text-text tabular-nums" title={String(value)}>
        {value}
      </span>
      {caption && <span className="mt-1 wrap-anywhere text-micro text-text-muted">{caption}</span>}
      {hasSeries && (
        <span aria-hidden="true" className="pointer-events-none absolute inset-x-0 bottom-0 h-6">
          <Sparkline values={series!} tone={tone} area />
        </span>
      )}
    </div>
  )
}
