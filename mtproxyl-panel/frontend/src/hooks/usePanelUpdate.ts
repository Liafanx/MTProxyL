import { usePolling } from './usePolling';
import { panelApi } from '@/lib/api';

export interface PanelUpdateInfo {
  current_version: string;
  latest_version: string;
  update_available: boolean;
  release_url: string;
}

export function panelVersionLabel(version: string) {
  return version.replace(/^mtproxyl-panel-v/, '').replace(/^v(?=\d)/, '');
}

export function usePanelUpdate() {
  const { data, loading, refreshing, error, refresh } = usePolling(
    signal => panelApi.get<PanelUpdateInfo>('/panel/update/check', signal), 300_000,
  );
  return { info: data, error: error?.message ?? '', loading: loading || refreshing, load: refresh };
}
