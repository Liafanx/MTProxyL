import { usePolling } from './usePolling';
import { useMemo } from 'react';
import { telemt } from '@/lib/api';
import { QUOTA_ENDPOINT } from './useQuotaEndpoint';

export interface QuotaEntry {
  username: string;
  data_quota_bytes: number;
  used_bytes: number;
  last_reset_epoch_secs: number;
}

interface QuotaListData {
  users: QuotaEntry[];
}

export interface UseQuotaResult {
  /** Quota usage keyed by username. Only users with a positive quota are present. */
  quotaByUser: Map<string, QuotaEntry>;
  /** False when the telemt build predates the quota endpoint (graceful degradation). */
  supported: boolean;
  refresh: () => void;
}

export function resetUserQuota(username: string): Promise<unknown> {
  return telemt.post(`/v1/users/${encodeURIComponent(username)}/reset-quota`, {});
}

export function useQuota(intervalMs = 10000): UseQuotaResult {
  const { data, error, refresh } = usePolling(
    signal => telemt.get<QuotaListData>(QUOTA_ENDPOINT, signal), intervalMs,
  );
  const quotaByUser = useMemo(() => new Map((data?.users ?? []).map(item => [item.username, item])), [data]);
  return { quotaByUser, supported: data !== null || !error, refresh };
}
