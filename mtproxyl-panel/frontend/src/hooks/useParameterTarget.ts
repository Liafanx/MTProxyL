import { useCallback, useRef } from 'react';
import { useLocation } from 'react-router-dom';

// Повторная ссылка на ту же страницу не должна сбрасывать её несохранённые поля.
export function useParameterTarget() {
  const location = useLocation();
  const target = new URLSearchParams(location.search).get('param') || '';
  const pending = useRef(0);
  const focus = useCallback((el: HTMLElement | null) => {
    cancelAnimationFrame(pending.current);
    if (!el) return;
    pending.current = requestAnimationFrame(() => {
      if (!el.isConnected) return;
      el.focus({preventScroll:true});
      el.scrollIntoView({block:'center'});
    });
  }, [location.key]);
  function mark(key:string) {
    return target && key === target ? {ref:focus, tabIndex:-1, 'data-param-target':key} : {};
  }
  return { target, mark, navigationKey:location.key };
}
