import { createContext, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useRouter } from "@tanstack/react-router";
import { currentLocalSession, onLocalSessionChange, signOutLocal, advanceLocalAccessEpoch, type LocalSession } from "@/lib/local-client";
import { fetchProfile, qk } from "@/lib/api";
import type { Profile } from "@/lib/types";
import {isSystemOwner} from "@/lib/permissions";

interface AuthState {
  ready: boolean;
  session: LocalSession | null;
  user: { id: string; login: string } | null;
  profile: Profile | null;
  profileLoading: boolean;
  profileError: Error | null;
  refetchProfile: () => Promise<void>;
  signOut: () => Promise<void>;
}
const AuthContext = createContext<AuthState | null>(null);

// The bound owner is not subject to ordinary ACL changes. Do not close the
// owner\'s editor on each configuration save. Role/active/permission changes
// still invalidate the owner session workspace like any other employee.
function accessFingerprint(profile:Profile):string {
 return JSON.stringify([profile.id,profile.role,profile.active,
  [...(profile.permissions??[])].sort(),isSystemOwner(profile)?"owner":profile.access_revision??"missing"]);
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<LocalSession | null>(null);
  const [ready, setReady] = useState(false);
  const router = useRouter();
  const qc = useQueryClient();
  const sessionRef=useRef<LocalSession|null>(null);
  const [acceptedAccess,setAcceptedAccess]=useState<string|null>(null);

  useEffect(() => {
    const sync = () => {
      const next = currentLocalSession();
      if(sessionRef.current?.token!==next?.token){
        sessionRef.current=next;
        advanceLocalAccessEpoch();
        setAcceptedAccess(null);
        qc.clear();
        void router.invalidate();
      }
      setSession(next);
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
    staleTime: 0,
    retry:false,
    networkMode:"always",
    refetchOnMount:"always",
    refetchOnWindowFocus:"always",
    refetchOnReconnect:"always",
    refetchInterval:30_000,
    refetchIntervalInBackground:false,
  });

  const { data: profileData, isPending: profilePending, error: profileError,
    refetch: refetchProfile } = profileQuery;
  const currentProfile=profileData&&profileData.id===uid&&!profileError?profileData:null;
  const fingerprint=currentProfile?accessFingerprint(currentProfile):null;
  const accessRefreshing=!!fingerprint&&acceptedAccess!==fingerprint;
  useEffect(()=>{
    if(acceptedAccess===fingerprint)return;
    if(acceptedAccess!==null){
      // AppLayout already hides the previous workspace for this render.
      // Cancel/remove all other queries before mounting a fresh workspace.
      // In-flight gateway results are also rejected by their access epoch.
      advanceLocalAccessEpoch();
      const filter={predicate:(query:{queryKey:readonly unknown[]})=>
        !(query.queryKey[0]==="profile"&&query.queryKey[1]===uid)};
      void qc.cancelQueries(filter);
      qc.removeQueries(filter);
    }
    setAcceptedAccess(fingerprint);
  },[acceptedAccess,fingerprint,qc,uid]);
  const state = useMemo<AuthState>(() => ({
    ready, session,
    user: session ? { id: session.id, login: session.login } : null,
    profile: accessRefreshing?null:currentProfile,
    profileLoading: !!uid && (profilePending||accessRefreshing),
    profileError: (profileError as Error | null) ?? null,
    refetchProfile: async () => { await refetchProfile(); },
    signOut: async () => {
      try { await signOutLocal(); } finally {
        qc.clear();
        await router.navigate({ to: "/login" });
      }
    },
  }), [ready, session, uid, currentProfile, profilePending, profileError, accessRefreshing, refetchProfile, qc, router]);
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
