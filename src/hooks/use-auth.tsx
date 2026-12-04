import { createContext, useContext, useEffect, useMemo, useState, type ReactNode } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useRouter } from "@tanstack/react-router";
import { currentLocalSession, onLocalSessionChange, signOutLocal, type LocalSession } from "@/lib/local-client";
import { fetchProfile, qk } from "@/lib/api";
import type { Profile } from "@/lib/types";

interface AuthState {
  ready: boolean;
  session: LocalSession | null;
  user: { id: string; login: string } | null;
  profile: Profile | null;
  profileLoading: boolean;
  profileError: Error | null;
  refetchProfile: () => void;
  signOut: () => Promise<void>;
}
const AuthContext = createContext<AuthState | null>(null);

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<LocalSession | null>(null);
  const [ready, setReady] = useState(false);
  const router = useRouter();
  const qc = useQueryClient();

  useEffect(() => {
    const sync = () => {
      const next = currentLocalSession();
      setSession((previous) => {
        if (previous?.token !== next?.token) {
          qc.clear();
          router.invalidate();
        }
        return next;
      });
    };
    sync();
    setReady(true);
    const unsub = onLocalSessionChange(sync);
    return unsub;
  }, [router, qc]);

  const uid = session?.id;
  const profileQuery = useQuery({
    queryKey: qk.profile(uid ?? "none"),
    queryFn: () => fetchProfile(uid!),
    enabled: !!uid,
    staleTime: 15_000,
    refetchOnWindowFocus: true,
  });

  const { data: profileData, isPending: profilePending, error: profileError,
    refetch: refetchProfile } = profileQuery;
  const state = useMemo<AuthState>(() => ({
    ready, session,
    user: session ? { id: session.id, login: session.login } : null,
    profile: profileData ?? null,
    profileLoading: !!uid && profilePending,
    profileError: (profileError as Error | null) ?? null,
    refetchProfile: () => { void refetchProfile(); },
    signOut: async () => {
      try { await signOutLocal(); } finally {
        qc.clear();
        await router.navigate({ to: "/login" });
      }
    },
  }), [ready, session, uid, profileData, profilePending, profileError, refetchProfile, qc, router]);
  return <AuthContext.Provider value={state}>{children}</AuthContext.Provider>;
}
export function useAuth() {
  const state = useContext(AuthContext);
  if (!state) throw new Error("useAuth must be used inside AuthProvider");
  return state;
}
export function useMe(): Profile {
  const { profile } = useAuth();
  if (!profile) throw new Error("Profile not loaded");
  return profile;
}
