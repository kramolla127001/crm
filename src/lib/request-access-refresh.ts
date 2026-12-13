/** UI freshness only: server authorization remains mandatory for each call. */
export const REQUEST_ACCESS_REFRESH_MS=30_000;
export const requestAccessRefresh={
 staleTime:0,gcTime:0,retry:false,
 refetchOnMount:"always",refetchOnWindowFocus:"always",refetchOnReconnect:"always",
 refetchInterval:REQUEST_ACCESS_REFRESH_MS,refetchIntervalInBackground:false,
} as const;
