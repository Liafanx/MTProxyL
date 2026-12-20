import React, { useId, useLayoutEffect, useRef } from 'react'
import { useOverlay } from '@/hooks/useOverlay'
import { createPortal } from 'react-dom'
import { cn } from '@/lib/utils'

interface DialogProps {
  open: boolean
  onClose: () => void
  children: React.ReactNode
}

function Dialog({ open, onClose, children }: DialogProps) {
  const panelRef = useRef<HTMLDivElement>(null)
  const titleId = useId()
  useOverlay(panelRef, open, onClose)
  useLayoutEffect(() => {
    const node = panelRef.current
    if (!node || !open) return
    const title = node.querySelector('h1,h2,h3')
    if (title) {
      if (!title.id) title.id = titleId
      node.setAttribute('aria-labelledby', title.id)
    }
  }, [open, titleId])

  if (!open) return null

  return createPortal(
    <div className="fixed inset-0 z-50 flex items-end justify-center lg:items-center">
      <div className="absolute inset-0 bg-scrim/60" onClick={onClose} aria-hidden="true" />
      <div ref={panelRef} tabIndex={-1} role="dialog" aria-modal="true" className="relative z-50 flex w-full min-w-0 max-w-full justify-center outline-none lg:m-4 lg:w-auto">
        {children}
      </div>
    </div>,
    document.body,
  )
}

const DialogContent = React.forwardRef<HTMLDivElement, React.HTMLAttributes<HTMLDivElement>>(
  ({ className, children, ...props }, ref) => (
    <div
      ref={ref}
      className={cn(
        'relative flex max-h-[85dvh] w-full flex-col overflow-hidden bg-surface shadow-2xl',
        'rounded-t-3xl pb-safe lg:max-w-md lg:rounded-3xl lg:border lg:border-border lg:pb-0',
        className,
      )}
      {...props}
    >
      <div className="mx-auto mt-2 h-1 w-10 shrink-0 rounded-full bg-muted/40 lg:hidden" aria-hidden="true" />
      <div className="min-h-0 min-w-0 flex-1 overflow-y-auto overscroll-contain wrap-anywhere px-5 pt-3 pb-5 lg:p-6">{children}</div>
    </div>
  ),
)
DialogContent.displayName = 'DialogContent'

const DialogHeader = React.forwardRef<HTMLDivElement, React.HTMLAttributes<HTMLDivElement>>(
  ({ className, ...props }, ref) => (
    <div ref={ref} className={cn('mb-4 flex flex-col space-y-1.5', className)} {...props} />
  ),
)
DialogHeader.displayName = 'DialogHeader'

const DialogTitle = React.forwardRef<HTMLHeadingElement, React.HTMLAttributes<HTMLHeadingElement>>(
  ({ className, ...props }, ref) => (
    <h2
      ref={ref}
      className={cn('text-base font-bold leading-snug text-text', className)}
      {...props}
    />
  ),
)
DialogTitle.displayName = 'DialogTitle'

const DialogFooter = React.forwardRef<HTMLDivElement, React.HTMLAttributes<HTMLDivElement>>(
  ({ className, ...props }, ref) => (
    <div
      ref={ref}
      className={cn('mt-6 flex flex-col-reverse gap-2 sm:flex-row sm:flex-wrap sm:justify-end', className)}
      {...props}
    />
  ),
)
DialogFooter.displayName = 'DialogFooter'

export { Dialog, DialogContent, DialogHeader, DialogTitle, DialogFooter }
