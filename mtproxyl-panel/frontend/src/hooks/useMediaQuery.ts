import { useMemo, useSyncExternalStore } from 'react';

// Интерфейс перестраивается только при переходе через границу CSS.
export function useMediaQuery(query: string) {
  const media = useMemo(() => {
    const match = window.matchMedia(query);
    return {
      matches: () => match.matches,
      subscribe: (notify: () => void) => {
        match.addEventListener('change', notify);
        return () => match.removeEventListener('change', notify);
      },
    };
  }, [query]);
  return useSyncExternalStore(media.subscribe, media.matches);
}
