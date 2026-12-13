import { SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY } from "./supabase";

export interface LocalSession {
  token: string;
  id: string;
  login: string;
  expiresAt: number;
}
const SESSION_KEY = "crm-local-session";
const CHANGE_EVENT = "crm-local-auth-changed";
export const CRM_API_URL = `${SUPABASE_URL}/functions/v1/crm-gateway`;

export function currentLocalSession(): LocalSession | null {
  if (typeof window === "undefined") return null;
  try {
    const value = window.sessionStorage.getItem(SESSION_KEY);
    if (!value) return null;
    const parsed = JSON.parse(value) as LocalSession;
    if (!/^[0-9a-f]{64}$/i.test(parsed.token) || parsed.expiresAt <= Date.now() || !parsed.id) {
      window.sessionStorage.removeItem(SESSION_KEY);
      return null;
    }
    return parsed;
  } catch {
    window.sessionStorage.removeItem(SESSION_KEY);
    return null;
  }
}

function setLocalSession(session: LocalSession | null) {
  if (typeof window === "undefined") return;
  if (session) window.sessionStorage.setItem(SESSION_KEY, JSON.stringify(session));
  else window.sessionStorage.removeItem(SESSION_KEY);
  window.dispatchEvent(new Event(CHANGE_EVENT));
}

export function onLocalSessionChange(cb: () => void) {
  window.addEventListener(CHANGE_EVENT, cb);
  return () => window.removeEventListener(CHANGE_EVENT, cb);
}

export interface LoginFailureDetails {
  failed_logins?: number;
  remaining_attempts?: number;
  locked_until?: string;
  permanent?: boolean;
  retry_after?: number;
}

export class LocalApiError extends Error {
  constructor(message: string, public status: number, public code?: string,
    public details?: LoginFailureDetails) {
    super(message);
    this.name = "LocalApiError";
  }
}

// Bind reads to the identity that initiated them, not whichever account is
// active when a queued request starts or a slow response completes.
export function assertLocalSession(expected:LocalSession|null):void {
  const active=currentLocalSession();
  if(expected?.token!==active?.token||expected?.id!==active?.id)
    throw new LocalApiError("Сессия изменилась. Повторите действие.",409,"CRM_SESSION_CHANGED");
}

// A response started before a known access change must not repopulate the UI.
let accessEpoch=0;
export function advanceLocalAccessEpoch():void { accessEpoch++; }
export function captureLocalAccessEpoch():number {return accessEpoch;}
export function assertLocalAccessEpoch(expected:number):void {
 if(expected!==accessEpoch)throw new LocalApiError("Разрешения изменились. Обновите данные.",409,"CRM_ACCESS_CHANGED");
}

// The task modal can mount many independent queries at once. Limit only
// read-only calls so a burst of detail queries does not flood one Edge worker.
// Mutations (especially status changes) are never queued behind these reads.
const READ_OPS = new Set([
  "crm_process_editor_list", "crm_process_editor_get",
  "crm_role_admin_get", "crm_org_get", "crm_employee_profile_get", "crm_employee_board_access", "crm_employee_security_get", "crm_admin_scope_get", "crm_admin_employee_names", "crm_admin_audit_list", "crm_system_settings_get", "crm_system_settings_admin_get", "crm_module_availability_get", "crm_module_admin_get", "crm_analytics_catalog", "crm_analytics_overview", "crm_analytics_flow", "crm_reports_list", "crm_report_processes", "crm_report_run", "crm_report_drilldown", "crm_analytics_library_list", "crm_analytics_audience_options", "crm_analytics_library_run", "crm_analytics_library_drilldown",
  "product_list", "crm_global_override_get", "crm_board_acl_get", "crm_board_acl_detail_get",
  "crm_board_request_create_options", "crm_board_request_create_field_options", "crm_board_request_create_responsible_options",
  "crm_request_create_field_options", "crm_request_fields", "crm_request_list", "crm_request_create_options", "crm_request_create_responsible_options", "crm_request_detail",
  "crm_request_participants", "crm_request_handoff_candidates", "crm_request_history", "crm_request_wip_audit",
  "crm_board_list", "crm_board_get", "crm_board_cards", "crm_board_move_options", "crm_board_cards_filtered", "crm_board_display", "crm_board_views", "crm_board_audience", "crm_board_shared_views", "crm_board_wip_warnings", "crm_wip_rules",
  "me","profiles","categories","tasks","task","phase_archives","phase_archive",
  "versions","stylist_conclusions","rejections","test_results","design_submissions",
  "comments","stage_comments","stylist_library_list","stylist_storage_list","product_suggest","category_suggest","asset_url","rejections_between",
]);
const MAX_READ_CONCURRENCY = 6;
let activeReads = 0;
const pendingReads: Array<() => void> = [];
function withReadSlot<T>(work: () => Promise<T>): Promise<T> {
  return new Promise<T>((resolve,reject) => {
    const start = () => {
      activeReads++;
      void work().then(resolve,reject).finally(() => {
        activeReads--;
        pendingReads.shift()?.();
      });
    };
    if (activeReads < MAX_READ_CONCURRENCY) start();
    else pendingReads.push(start);
  });
}

export async function gateway<T = unknown>(op: string, data: Record<string, unknown> = {}): Promise<T> {
  const read=READ_OPS.has(op);
  const initiatedSession=currentLocalSession();
  const initiatedEpoch=accessEpoch;
  const request = async (): Promise<T> => {
  assertLocalSession(initiatedSession);
  if(op!=="me"&&op!=="login"&&op!=="logout")assertLocalAccessEpoch(initiatedEpoch);
  const timeoutMs = op === "task_command" ? 20_000 : READ_OPS.has(op) ? 25_000 : null;
  const controller = timeoutMs ? new AbortController() : null;
  const timeout = controller ? setTimeout(() => controller.abort(), timeoutMs!) : null;
  try {
  const session = initiatedSession;
  const response = await fetch(CRM_API_URL, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "apikey": SUPABASE_PUBLISHABLE_KEY,
      ...(session ? { "x-crm-session": session.token } : {}),
    },
    body: JSON.stringify({ op, data }),
    cache: "no-store",
    ...(controller ? {signal: controller.signal} : {}),
  });
  const payload = await response.json().catch(() => ({})) as {
    data?: T; error?: string; code?: string;
    failed_logins?: number; remaining_attempts?: number;
    locked_until?: string; permanent?: boolean;
    retry_after?: number;
  };
  if(op!=="login"&&op!=="logout")assertLocalSession(initiatedSession);
  if (!response.ok || payload.error) {
    if (response.status === 401 && session && op !== "login" && currentLocalSession()?.token === session.token) setLocalSession(null);
    throw new LocalApiError(payload.error || `Ошибка сервера (${response.status})`, response.status, payload.code, {
      ...(payload.failed_logins !== undefined ? {failed_logins:payload.failed_logins} : {}),
      ...(payload.remaining_attempts !== undefined ? {remaining_attempts:payload.remaining_attempts} : {}),
      ...(payload.locked_until !== undefined ? {locked_until:payload.locked_until} : {}),
      ...(payload.permanent !== undefined ? {permanent:payload.permanent} : {}),
      ...(payload.retry_after !== undefined ? {retry_after:payload.retry_after} : {}),
    });
  }
  if(op!=="me"&&op!=="login"&&op!=="logout")assertLocalAccessEpoch(initiatedEpoch);
  return payload.data as T;
  } catch(error) {
    if (controller?.signal.aborted) {
      throw new LocalApiError(
        op === "task_command"
          ? "Сервер не подтвердил изменение статуса. Обновите заявку и проверьте её текущий статус перед повтором."
          : "Сервер слишком долго отвечает. Обновите страницу и повторите запрос.",
        504,"CRM_REQUEST_TIMEOUT",
      );
    }
    throw error;
  } finally {
    if (timeout !== null) clearTimeout(timeout);
  }
  };
  // Session/permission heartbeat must not wait behind queued business reads.
  return read&&op!=="me" ? withReadSlot(request) : request();
}

export async function signInLocal(login: string, password: string) {
  const result = await gateway<{ token: string; id: string; login: string; expires_in: number }>("login", {
    login: login.trim().toLowerCase(), password,
  });
  setLocalSession({ token: result.token, id: result.id, login: result.login, expiresAt: Date.now() + result.expires_in * 1000 });
}

export async function signOutLocal() {
  try { await gateway("logout"); } finally { setLocalSession(null); }
}

export function uploadLocalImage(
  path: string, file: File, onProgress?: (progress: number) => void, signal?: AbortSignal,
) {
  return new Promise<void>((resolve, reject) => {
    const session = currentLocalSession();
    if (!session) { reject(new LocalApiError("Сессия истекла", 401)); return; }
    if (signal?.aborted) { reject(new Error("Загрузка отменена")); return; }
    const xhr = new XMLHttpRequest();
    const onAbort = () => xhr.abort();
    const cleanup = () => signal?.removeEventListener("abort", onAbort);
    xhr.open("POST", CRM_API_URL);
    xhr.setRequestHeader("apikey", SUPABASE_PUBLISHABLE_KEY);
    xhr.setRequestHeader("x-crm-session", session.token);
    signal?.addEventListener("abort", onAbort, { once: true });
    xhr.upload.onprogress = (event) => {
      if (event.lengthComputable && !signal?.aborted) {
        onProgress?.(Math.round(event.loaded / event.total * 100));
      }
    };
    xhr.onload = () => {
      cleanup();
      if (signal?.aborted) { reject(new Error("Загрузка отменена")); return; }
      if (xhr.status >= 200 && xhr.status < 300) { resolve(); return; }
      let message = `Ошибка загрузки (${xhr.status})`;
      try { message = JSON.parse(xhr.responseText).error || message; } catch { /* server unavailable */ }
      reject(new LocalApiError(message, xhr.status));
    };
    xhr.onerror = () => { cleanup(); reject(new LocalApiError("Не удалось загрузить файл", 0)); };
    xhr.onabort = () => { cleanup(); reject(new Error("Загрузка отменена")); };
    const form = new FormData();
    form.append("path", path);
    form.append("file", file);
    xhr.send(form);
  });
}

/** Upload a manager reference before task creation. PostgreSQL has reserved
 * the future task ID and exact file slot; the Edge function generates the
 * final private Storage path and sanitizes the image pixels.
 */
export function uploadCreationDraftImage(
 draftId:string,fileId:string,file:File,
 onProgress?:(progress:number)=>void,signal?:AbortSignal,
):Promise<void>{
 return new Promise((resolve,reject)=>{
  const session=currentLocalSession();
  if(!session){reject(new LocalApiError("Сессия истекла",401));return;}
  if(signal?.aborted){reject(new Error("Загрузка отменена"));return;}
  const xhr=new XMLHttpRequest();
  const abort=()=>xhr.abort();
  const cleanup=()=>signal?.removeEventListener("abort",abort);
  xhr.open("POST",CRM_API_URL);
  xhr.setRequestHeader("apikey",SUPABASE_PUBLISHABLE_KEY);
  xhr.setRequestHeader("x-crm-session",session.token);
  signal?.addEventListener("abort",abort,{once:true});
  xhr.upload.onprogress=event=>{
   if(event.lengthComputable&&!signal?.aborted)
    onProgress?.(Math.round(event.loaded/event.total*100));
  };
  xhr.onload=()=>{
   cleanup();
   if(signal?.aborted){reject(new Error("Загрузка отменена"));return;}
   let result: {data?:{ok:boolean};error?:string;code?:string}={};
   try{result=JSON.parse(xhr.responseText);}catch{ /* server unavailable */ }
   if(xhr.status>=200&&xhr.status<300&&result.data?.ok){
    onProgress?.(100);resolve();return;
   }
   reject(new LocalApiError(result.error||"Не удалось загрузить фотографию",
    xhr.status,result.code));
  };
  xhr.onerror=()=>{cleanup();reject(new LocalApiError("Не удалось загрузить файл",0));};
  xhr.onabort=()=>{cleanup();reject(new Error("Загрузка отменена"));};
  const form=new FormData();
  form.append("purpose","task_draft");
  form.append("draft_id",draftId);
  form.append("file_id",fileId);
  form.append("file",file);
  xhr.send(form);
 });
}

/** Upload a CRM comment image to a server-generated, private Storage path. */
export async function uploadLocalCommentImage(
  taskId: string, stageId: string, file: File,
): Promise<{ storage_path: string; filename: string; mime_type: string; byte_size: number }> {
  const session = currentLocalSession();
  if (!session) throw new LocalApiError("Сессия истекла", 401);
  const form = new FormData();
  form.append("purpose", "stage_comment");
  form.append("task_id", taskId);
  form.append("stage_id", stageId);
  form.append("file", file);
  const response = await fetch(CRM_API_URL, {
    method: "POST",
    headers: { "apikey": SUPABASE_PUBLISHABLE_KEY, "x-crm-session": session.token },
    body: form,
    cache: "no-store",
  });
  const payload = await response.json().catch(() => ({})) as {
    data?: { storage_path: string; filename: string; mime_type: string; byte_size: number };
    error?: string;
    code?: string;
  };
  if (!response.ok || !payload.data) {
    if (response.status === 401 && currentLocalSession()?.token === session.token) setLocalSession(null);
    throw new LocalApiError(payload.error || `Ошибка загрузки (${response.status})`, response.status, payload.code);
  }
  return payload.data;
}

/** Upload to the private stylist library through the Edge Function.
 * The server validates the CRM session and storage.manage on every request,
 * sanitizes the image, and computes its bucket key from the folder/name.
 */
export async function uploadLocalStylistStorageImage(folder:string,file:File):Promise<{ok:boolean;path:string;catalog_synced:boolean}> {
 const session=currentLocalSession();
 if(!session)throw new LocalApiError("Сессия истекла",401);
 const epoch=captureLocalAccessEpoch();
 const form=new FormData();
 form.append("purpose","stylist_storage");
 form.append("folder",folder);
 form.append("file",file);
 const response=await fetch(CRM_API_URL,{
  method:"POST",
  headers:{"apikey":SUPABASE_PUBLISHABLE_KEY,"x-crm-session":session.token},
  body:form,
  cache:"no-store",
 });
 const body=await response.json().catch(()=>({})) as {
  data?:{ok:boolean;path:string;catalog_synced:boolean};error?:string;code?:string;
 };
 assertLocalSession(session);
 if(!response.ok||!body.data?.ok){
  if(response.status===401&&currentLocalSession()?.token===session.token)setLocalSession(null);
  throw new LocalApiError(body.error||"Не удалось загрузить фотографию",response.status,body.code);
 }
 // An already accepted upload may have committed; never present a stale receipt
 // as confirmation for a changed access context or continue the old batch.
 assertLocalAccessEpoch(epoch);
 return body.data;
}
