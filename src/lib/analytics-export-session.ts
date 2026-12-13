import {assertLocalSession,currentLocalSession,LocalApiError,captureLocalAccessEpoch,assertLocalAccessEpoch} from "./local-client";
import {downloadReport,type ExportSource,type ExportFormat} from "./analytics-export";

// Separate the live authorization/load phase from file creation. A panel
// must belong to the current user, and the original session must still be
// current when the fresh response returns. Unmounted panels never download.
export async function exportFreshReport(userId:string,load:()=>Promise<ExportSource>,format:ExportFormat,isMounted:()=>boolean):Promise<void>{
 const session=currentLocalSession();
 if(!session||session.id!==userId)throw new LocalApiError("Сессия изменилась. Повторите действие.",409,"CRM_SESSION_CHANGED");
 const epoch=captureLocalAccessEpoch();
 const source=await load();
 if(!isMounted())return;
 assertLocalSession(session);
 assertLocalAccessEpoch(epoch);
 downloadReport(source,format);
}
