import {createContext,useContext,type ReactNode} from "react";
import {useQuery} from "@tanstack/react-query";
import {DEFAULT_SYSTEM_SETTINGS,getSystemSettings,type SystemSettings} from "@/lib/api/system-settings";
const SettingsContext=createContext<SystemSettings>(DEFAULT_SYSTEM_SETTINGS);
export function useSystemSettings(){return useContext(SettingsContext);}
export function SystemSettingsProvider({userId,children}:{userId:string;children:ReactNode}){
 const query=useQuery({queryKey:["crm-system-settings",userId],queryFn:getSystemSettings,retry:false,staleTime:60_000,gcTime:0});
 // Older staged Gateway may not yet implement this presentation endpoint.
 // A fallback never expands actual API access or changes workflow rules.
 return <SettingsContext.Provider value={!query.isError&&query.data?query.data:DEFAULT_SYSTEM_SETTINGS}>{children}</SettingsContext.Provider>;
}
