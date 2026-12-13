/** UI freshness only: server authorization remains mandatory for each call. */
export const REQUEST_ACCESS_REFRESH_MS=30_000;
export const requestAccessRefresh={
 staleTime:0,gcTime:0,retry:false,
 refetchOnMount:"always",refetchOnWindowFocus:"always",refetchOnReconnect:"always",
 refetchInterval:REQUEST_ACCESS_REFRESH_MS,refetchIntervalInBackground:false,
} as const;

/** Analytics results are heavier than request projections; refresh only mounted,
 * enabled foreground views. Configuration/profile revocation still uses 30s. */
export const analyticsResultRefresh={...requestAccessRefresh,refetchInterval:60_000} as const;
