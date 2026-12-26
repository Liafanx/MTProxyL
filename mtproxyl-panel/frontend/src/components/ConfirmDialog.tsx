import { useActionLock } from '@/hooks/usePageRequests';
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogFooter } from '@/components/ui/dialog';
import { Button, type ButtonProps } from '@/components/ui/button';

interface ConfirmDialogProps {
  open: boolean;
  onClose: () => void;
  onConfirm: () => void;
  title: string;
  message: string;
  confirmLabel?: string;
  loadingLabel?: string;
  confirmVariant?: ButtonProps['variant'];
  loading?: boolean;
}

export function ConfirmDialog({
  open,
  onClose,
  onConfirm,
  title,
  message,
  confirmLabel = 'Удалить',
  loadingLabel = 'Удаление…',
  confirmVariant = 'danger',
  loading,
}: ConfirmDialogProps) {
  const { pending, exclusive } = useActionLock();
  const busy = loading || pending;
  const confirm = exclusive(async () => { await onConfirm(); });
  return (
    <Dialog open={open} onClose={() => { if (!busy) onClose(); }}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{title}</DialogTitle>
        </DialogHeader>
        <p className="text-sm text-text-secondary leading-relaxed whitespace-pre-line">{message}</p>
        <DialogFooter>
          <Button variant="outline" onClick={onClose} disabled={busy}>
            Отмена
          </Button>
          <Button variant={confirmVariant} onClick={confirm} aria-busy={!!busy} disabled={busy}>
            {busy ? loadingLabel : confirmLabel}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
