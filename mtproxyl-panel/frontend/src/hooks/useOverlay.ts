import { useEffect, useRef, type RefObject } from 'react';

const overlays: HTMLElement[] = [];
let originalOverflow = '';
const focusable = 'a[href],button,input,textarea,select,[tabindex]';

// У вложенных окон Tab и Escape обрабатывает только верхнее.
export function useOverlay<T extends HTMLElement>(ref: RefObject<T | null>, open: boolean, close?: () => void) {
  const closeRef = useRef(close);
  closeRef.current = close;

  useEffect(() => {
    const node = ref.current;
    if (!node || !open) return;
    const previous = document.activeElement as HTMLElement | null;
    if (!overlays.length) originalOverflow = document.body.style.overflow;
    overlays.push(node);
    document.body.style.overflow = 'hidden';
    node.focus({ preventScroll: true });

    const onKey = (e: KeyboardEvent) => {
      if (e.defaultPrevented || e.isComposing || overlays[overlays.length - 1] !== node) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        closeRef.current?.();
      }
      if (e.key !== 'Tab') return;
      const targets = Array.from(node.querySelectorAll<HTMLElement>(focusable)).filter(
        el => el.tabIndex >= 0 && !el.matches(':disabled') && el.getClientRects().length > 0 &&
          getComputedStyle(el).visibility !== 'hidden',
      );
      const first = targets[0];
      const last = targets[targets.length - 1];
      if (!first) {
        e.preventDefault();
        node.focus();
      } else if (document.activeElement === node || !node.contains(document.activeElement)
          || document.activeElement === (e.shiftKey ? first : last)) {
        e.preventDefault();
        (e.shiftKey ? last : first).focus();
      }
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
      overlays.splice(overlays.indexOf(node), 1);
      if (!overlays.length) document.body.style.overflow = originalOverflow;
      if (previous?.isConnected) previous.focus({ preventScroll: true });
    };
  }, [open, ref]);
}
