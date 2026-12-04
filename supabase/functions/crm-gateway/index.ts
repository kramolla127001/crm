import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { sanitizeUploadedImage } from "./image-processing.ts";
import { InvalidImageError } from "./image-validation.ts";
import { hmacLookup } from "./login-security.ts";
import { isUuid } from "./uuid-validation.ts";
import { handleStylistLibrary, uploadStylistStorageImage } from "./stylist-library.ts";
import { assetStorageLocation, type AssetStorageLocation } from "./asset-storage-location.ts";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "apikey, authorization, content-type, x-client-info, x-crm-session",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const respond = (value: unknown, status = 200, extraHeaders:Record<string,string>={}) => new Response(JSON.stringify(value), {
  status, headers: { ...headers, ...extraHeaders, "Content-Type": "application/json; charset=utf-8" },
});
// SQLSTATE controls the HTTP status. For legacy P0001 exceptions only
// explicit authorization messages are treated as permission failures.
function rpcErrorStatus(error: { code?: string; message?: string }): number {
  if (error.code === "28000" || error.code === "28P01") return 401;
  if (error.code === "42501") return 403;
  if (["23503", "23505", "40001"].includes(error.code ?? "")) return 409;
  const message = (error.message ?? "").trim();
  if (/^(?:сессия истекла|сессия недействительна|неверный логин или пароль)/i.test(message)) return 401;
  if (/^(?:недостаточно прав|нет прав|нет доступа|заявка недоступна|только superuser|only superuser|forbidden|not allowed|not permitted|not found or forbidden)/i.test(message)) return 403;
  return 400;
}

// Preserve actionable, explicitly known business failures. All other database
// diagnostics stay in server logs instead of reaching browsers.
function safeRpcResponse(error: {code?:string;message?:string}) {
  const status=rpcErrorStatus(error);
  const message=(error.message??"").trim();
  const knownMessages: Array<[RegExp,string]> = [
    [/^Заявка закрыта$/i,"Заявка уже закрыта. Обновите карточку."],
    [/^Этап не найден/i,"Этап больше не доступен. Обновите карточку заявки."],
    [/^Файл версии уже удалён/i,"Эта версия удалена по сроку хранения."],
    [/^Версия сейчас очищается/i,"Версия сейчас очищается. Обновите карточку."],
    [/^Файл версии отсутствует/i,"Исходный файл версии отсутствует в хранилище."],
    [/^Версия не найдена$/i,"Выбранная версия больше не найдена."],
    [/^Выбор версии разрешён/i,"Выбирать прошлую версию можно только при доработке назначенных фотографий."],
    [/^Нельзя прикрепить более 20 фотографий/i,"В этой группе уже 20 фотографий. Удалите лишние перед загрузкой."],
     [/^Нельзя прикрепить более 15 фотографий/i,"В этой группе уже 15 фотографий. Удалите лишние перед загрузкой."],
    [/^К комментарию можно приложить не более 15/i,"К одному комментарию можно приложить максимум 15 фотографий."],
    [/^Файл не найден или превышен лимит/i,"Фотография отсутствует или превышает 15 МБ."],
    [/^Неверный текущий пароль$/i,"Текущий пароль указан неверно."],
    [/^Сотрудник не найден$/i,"Сотрудник не найден. Обновите список."],
    [/^Категория не найдена/i,"Категория не найдена или уже удалена."],
    [/^Заявка удаляется/i,"Заявка удаляется. Повторите действие позже."],
    [/^Cannot submit AI$/i,"Отправка AI-фотографий доступна назначенному креатору на этапе подготовки или доработки."],
    [/^Missing AI images or replacements$/i,"Для проверки нужна хотя бы одна AI-фотография. Замените все отклонённые фотографии."],
    [/^Cannot submit design$/i,"Отправка дизайна доступна на этапе дизайна или его доработки."],
    [/^Cannot approve design$/i,"Утвердить дизайн можно только на этапе согласования."],
    [/^Rejection reason required$/i,"Укажите причину возврата фотографии на доработку."],
    [/^Сначала возьмите заявку в работу/i,"Сначала закрепите заявку за собой, затем повторите действие."],
    [/^Для отправки дизайна загрузите хотя бы одну фотографию/i,"Добавьте хотя бы одну фотографию дизайна перед отправкой."],
    [/^Замените отклонённые фотографии дизайна/i,"Замените все отклонённые фото дизайна перед новой проверкой."],
    [/^Нельзя утвердить неполный комплект дизайна/i,"Нельзя утвердить дизайн, пока есть отклонённые или отсутствующие фотографии."],
    [/^Для проверки нужны AI-изображения/i,"Загрузите AI-изображения перед проверкой."],
    [/^Материал удалён или удаляется/i,"Материал больше не доступен. Обновите заявку."],
    [/^Upload not found$/i,"Загрузка не найдена в хранилище. Повторите передачу файла."],
    [/^Артикул отсутствует в каталоге товаров/i,"Артикул отсутствует в каталоге товаров. Выберите другой."],
    [/^Категория товара недоступна/i,"Категория товара недоступна. Обратитесь к администратору."],
    [/^Not permitted to version this slot$/i,"Добавление новой версии запрещено для данного этапа или фотографии."],
    [/^Не удалось сохранить/i,"Не удалось сохранить изменения. Проверьте данные и повторите попытку."],
  ];
  const known=knownMessages.find(([pattern])=>pattern.test(message));
  const publicMessage=known?.[1] ??
    (status===401?"Сессия истекла. Войдите снова.":
     status===403?"Недостаточно прав для этого действия.":
     status===409?"Данные изменились или операция конфликтует с другой. Обновите карточку и повторите.":
     status===400?"Не удалось выполнить действие. Проверьте введённые данные и попробуйте снова.":
     "Внутренняя ошибка сервера. Повторите попытку позже.");
  console.error("CRM RPC failure",{code:error.code,status});
  return respond({error:publicMessage,code:error.code??"CRM_REQUEST_FAILED"},status);
}
// Do not expose index names, DB fields or raw uniqueness errors to end users.
// PostgreSQL remains the source of truth for concurrent task creation/updates.
function taskConflictResponse(error: { code?: string; message?: string; details?: string }) {
  const diagnostic = [error.message, error.details].filter(Boolean).join(" ");
  if (error.code === "23505" && diagnostic.includes("tasks_active_article_category")) {
    return respond({
      error: "В выбранной категории уже есть незавершённая заявка с таким артикулом. Найдите её в списке заявок или измените артикул.",
      code: "TASK_ACTIVE_ARTICLE_DUPLICATE",
    }, 409);
  }
  if (error.code === "23505" &&
      diagnostic.includes("review_rejections_slot_id_cycle_stage_key")) {
    // A rejection was already recorded for this exact photo in the same
    // review cycle. Only the stable code and a workflow hint reach the UI.
    return respond({
      error: "Одна или несколько выбранных фотографий уже отправлялись на доработку в текущем цикле проверки. " +
        "Повторно отклонить их в этом же цикле нельзя. Загрузите исправленные версии и отправьте заявку " +
        "на новую проверку. Если это уже новая проверка, обновите заявку и проверьте её статус.",
      code: "REWORK_REJECTION_ALREADY_RECORDED",
    }, 409);
  }
  return safeRpcResponse(error);
}

const url = Deno.env.get("SUPABASE_URL") || "";
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
const auditPepper = Deno.env.get("AUTH_SECURITY_PEPPER") || serviceKey;
if (!url || !serviceKey) console.error("Missing Supabase service environment");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, {
    status: 204,
    // Cache only the CORS permission check; authenticated API responses remain no-store.
    headers: { ...headers, "Cache-Control": "public, max-age=600", "Access-Control-Max-Age": "600" },
  });
  if (req.method !== "POST") return respond({ error: "Only POST is allowed" }, 405);
  if (!url || !serviceKey) return respond({ error: "Сервер не настроен" }, 503);
  const admin = createClient(url, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const token = req.headers.get("x-crm-session") ?? "";
  const contentType = req.headers.get("content-type") ?? "";
  try {
    if (contentType.includes("multipart/form-data")) {
      if (!/^[0-9a-f]{64}$/i.test(token)) return respond({ error: "Необходим вход" }, 401);
      const form = await req.formData();
      const file = form.get("file");
      const path = form.get("path");
      if (!(file instanceof File)) return respond({ error: "Файл не передан" }, 400);
      if (file.size > 15 * 1024 * 1024 || file.size === 0) return respond({ error: "Файл должен быть не более 15 МБ" }, 400);
      if (!["image/jpeg", "image/png", "image/webp", "image/gif"].includes(file.type)) return respond({ error: "Неподдерживаемый формат изображения" }, 400); 
      // Independent gallery Storage uploads. No task-level permission is implied.
      if (form.get("purpose")==="stylist_storage")
        return uploadStylistStorageImage(admin,token,form.get("folder")??"",file,respond);
      // Comment photos use a distinct, server-generated path and CRM permissions.
      // Uploading a photo alone never makes it visible to other CRM users.
      if (form.get("purpose") === "stage_comment") {
        const taskId = form.get("task_id");
        const stageId = form.get("stage_id");
        const isUuid = (id: unknown) => typeof id === "string" &&
          /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id);
        if (!isUuid(taskId) || typeof stageId !== "string" ||
            !/^[a-z0-9_:]{3,120}$/.test(stageId)) {
          return respond({ error: "Некорректная заявка или этап" }, 400);
        }
        const { data: authorized, error: authError } = await admin.rpc("local_stage_comment_photo_access", {
          p_token: token, p_task_id: taskId, p_stage_id: stageId,
        });
        if (authError) return safeRpcResponse(authError);
        if (!isUuid(authorized?.actor_id)) return respond({ error: "Нет прав на комментарий" }, 403);
        const extension: Record<string, string> = {
          "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/gif": "gif",
        };
        const storagePath = `${taskId}/comments-${authorized.actor_id}/${crypto.randomUUID()}.${extension[file.type]}`;
        const filename = (file.name || "image").slice(0, 200);
        const clean = await sanitizeUploadedImage(file);
        const { error: storageError } = await admin.storage.from("task-assets").upload(storagePath, clean, {
          upsert: false, contentType: file.type,
        });
        if (storageError) return respond({ error: "Не удалось сохранить изображение в хранилище. Повторите загрузку.", code: "STORAGE_UPLOAD_FAILED" }, 502);
        return respond({ data: {
          storage_path: storagePath, filename, mime_type: file.type, byte_size: clean.size,
        } });
      }

      // Pre-upload manager references before the task exists. The database
      // reserves the final task ID and slot ID, validates ownership and
      // permissions, and registers only after secure Storage upload.
      if (form.get("purpose") === "task_draft") {
        const draftId=form.get("draft_id"),fileId=form.get("file_id");
        if(!isUuid(draftId)||!isUuid(fileId))
          return respond({error:"Некорректный черновик загрузки"},400);
        const params={draft_id:draftId,file_id:fileId};
        const invoke=(op:string,data:Record<string,unknown>)=>admin.rpc("local_gateway",{
          p_token:token,p_op:op,p_data:data,
        });
        const {data:prepared,error:prepareError}=await invoke("task_draft_file_prepare",{
          ...params,filename:(file.name||"image").slice(0,200),mime_type:file.type,
        });
        if(prepareError)return safeRpcResponse(prepareError);
        const storagePath=prepared?.path;
        if(typeof storagePath!=="string"||!storagePath.startsWith(draftId+"/"+fileId+"/"))
          return respond({error:"Не удалось подготовить загрузку"},502);
        let draftRegistered=false;
        try {
          const clean=await sanitizeUploadedImage(file);
          const {error:storageError}=await admin.storage.from("task-assets")
            .upload(storagePath,clean,{upsert:false,contentType:file.type});
          if(storageError)return respond({error:"Не удалось загрузить фотографию",code:"STORAGE_UPLOAD_FAILED"},502);
          const {data:completed,error:completionError}=await invoke("task_draft_file_complete",params);
          if(completionError||!completed?.ok)
            return completionError?safeRpcResponse(completionError):
              respond({error:"Не удалось зарегистрировать фотографию"},502);
          draftRegistered=true;
          return respond({data:{file_id:fileId,ok:true}});
        } finally {
          // Failed/stale submissions must not leave visible or untracked files.
          // A completed upload cannot be removed by this path because its
          // status has changed from uploading to uploaded.
          if(!draftRegistered) {
            // The draft can be cancelled while this upload is in flight.
            // Always remove our own server-generated path even when the draft
            // row is already gone, so a late Storage write cannot leak.
            const {error:cleanupError}=await admin.storage.from("task-assets")
              .remove([storagePath]);
            if(!cleanupError) {
              await invoke("task_draft_cleanup_prepare",params);
              await invoke("task_draft_cleanup_finalize",params);
            }else console.error("Draft upload cleanup failed",cleanupError.name);
          }
        }
      }

      if (typeof path !== "string" || !/^[0-9a-f-]{36}\/\w[0-9a-f-]{35,}\/[a-zA-Z0-9_.-]{1,130}$/.test(path)) return respond({ error: "Некорректный путь" }, 400);
      const { data: rights, error: rightsError } = await admin.rpc("local_gateway", {
        p_token: token, p_op: "asset_allowed", p_data: { mode: "upload", path },
      });
      if (rightsError) return respond({ error: "Нет прав на загрузку", code: rightsError.code }, rpcErrorStatus(rightsError));
      if (!rights?.ok) return respond({ error: "Нет прав на загрузку" }, 403);
      // Do not trust File.type or the extension: decode pixels and save clean bytes.
      const clean = await sanitizeUploadedImage(file);
      const { error } = await admin.storage.from("task-assets").upload(path, clean, { upsert: false, contentType: file.type });
      if (error) return respond({ error: "Не удалось сохранить изображение в хранилище. Повторите загрузку.", code: "STORAGE_UPLOAD_FAILED" }, 502);
      return respond({ ok: true });
    }
    if (!contentType.includes("application/json")) return respond({ error: "Ожидался JSON" }, 415);
    const body = await req.json();
    if (!body || typeof body !== "object" || typeof body.op !== "string" || !/^[a-z_]{2,40}$/.test(body.op)) return respond({ error: "Неверный запрос" }, 400);
    const op = body.op;
    const data = typeof body.data === "object" && body.data && !Array.isArray(body.data) ? body.data : {};
    if (op === "register") return respond({ error: "Самостоятельная регистрация отключена" }, 403);
    if (op === "login") {
      // Never trust client-supplied address/risk fields. Throttle by the target
      // normalized login across ALL IPs and user agents.
      const agent=(req.headers.get("user-agent")||"").slice(0,300);
      const normalizedLogin=typeof data.login==="string"
        ? data.login.trim().toLowerCase().slice(0,100):"";
      const sourceKey=await hmacLookup(auditPepper,"agent:"+agent);
      const loginKey=await hmacLookup(auditPepper,"target-login:"+normalizedLogin);
      const {data:preflight,error:preflightError}=await admin.rpc("crm_auth_preflight_v2",{
        p_source_key:sourceKey,p_login_key:loginKey,p_user_agent:agent,
      });
      if (preflightError || !preflight?.event_id) {
        console.error("CRM login preflight unavailable",preflightError?.code);
        return respond({error:"Система защиты входа временно недоступна",code:"AUTH_GUARD_UNAVAILABLE"},503);
      }
      const finish=async(result:string,accountId:string|null=null)=>{
        const {error}=await admin.rpc("crm_auth_finish_v2",{
          p_event_id:preflight.event_id,p_source_key:sourceKey,p_result:result,
          p_account_id:accountId,
        });
        if(error) console.error("CRM login audit finalization failed",error.code);
      };
      if (preflight.rate_limited) {
        const retryAfter=Math.max(1,Number(preflight.retry_after)||60);
        return respond({error:"Слишком много попыток входа. Повторите позже.",
          code:"LOGIN_RATE_LIMITED",retry_after:retryAfter},429,
          {"Retry-After":String(retryAfter)});
      }
      // Per-account lockouts are still enforced by local_identity.
      const { data: result, error } = await admin.rpc("local_identity", {
        p_action:"login",
        p_data:{login:data.login,password:data.password},
      });
      if (error) {
        await finish(error.code==="28P01"?"invalid_credentials":"error");
        if(error.code==="28P01")
          return respond({error:"Неверный логин или пароль",code:"INVALID_CREDENTIALS"},401);
        return safeRpcResponse(error);
      }
      if (result?.error) {
        const locked=result.code==="ACCOUNT_LOCKED_TEMP" ||
          result.code==="ACCOUNT_LOCKED_PERMANENT";
        const outcome=locked?"locked":result.code==="ACCOUNT_DISABLED"?"disabled":
          result.code==="INVALID_CREDENTIALS"?"invalid_credentials":"error";
        await finish(outcome);
        return respond({
          error: result.error,code: result.code,
          failed_logins:result.failed_logins,remaining_attempts:result.remaining_attempts,
          locked_until:result.locked_until,permanent:result.permanent,
        },locked?423:401);
      }
      await finish("success",result.id);
      return respond({data:result});
    }
        if (op === "logout") {
      const {data:result,error}=await admin.rpc("local_identity",{
        p_action:"logout",p_data:{token},
      });
      if(error)return safeRpcResponse(error);
      return respond({data:result});
    }
    if (!/^[0-9a-f]{64}$/i.test(token)) return respond({ error: "Необходим вход" }, 401);
    if (op==="stylist_library_list" || op==="stylist_library_attach" || op==="stylist_storage_list" || op==="stylist_storage_mkdir")
      return handleStylistLibrary(admin,token,op,data,respond);
    if (op === "product_suggest") {
      if (typeof data.query !== "string" || data.query.length > 100 ||
          /[\x00-\x1f\x7f]/.test(data.query))
        return respond({error:"Некорректный поисковый запрос"},400);
      const {data:products,error:catalogError}=await admin.rpc("local_product_suggestions",{
        p_token:token,p_query:data.query,
      });
      if(catalogError)return safeRpcResponse(catalogError);
      return respond({data:products??[]});
    }
    if (op === "account_security_list" || op === "account_security_unlock" ||
        op === "account_security_activate") {
      const { data: result, error } = await admin.rpc("local_account_security", {
        p_token: token,
        p_action: op === "account_security_list" ? "list" :
          op === "account_security_activate" ? "activate" : "unlock",
        p_user_id: op === "account_security_list" ? null : data.user_id,
      });
      if (error) return safeRpcResponse(error);
      return respond({ data: result });
    }
    if (op === "manager_assign") {
      // Manager and initiator are separate: never change immutable created_by.
      const { task_id, manager_id, expected_version } = data;
      const isUuid = (value: unknown) => typeof value === "string" &&
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
      if (!isUuid(task_id) || !isUuid(manager_id) ||
          !Number.isInteger(expected_version) || expected_version < 0) {
        return respond({ error: "Некорректное назначение менеджера" }, 400);
      }
      const { data: result, error } = await admin.rpc("local_assign_manager", {
        p_token: token, p_task_id: task_id, p_manager_id: manager_id,
        p_expected_version: expected_version,
      });
      if (error) return taskConflictResponse(error);
      return respond({ data: result });
    }
    if (op === "secondary_manager_assign") {
      // The second manager is optional. All authorization, duplicate and
      // optimistic-concurrency checks occur inside PostgreSQL.
      const { task_id, manager_id, expected_version } = data;
      const isUuid = (value: unknown) => typeof value === "string" &&
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
      if (!isUuid(task_id) || !(manager_id === null || isUuid(manager_id)) ||
          !Number.isInteger(expected_version) || expected_version < 0) {
        return respond({ error: "Некорректное назначение второго менеджера" }, 400);
      }
      const { data: result, error } = await admin.rpc("local_assign_secondary_manager", {
        p_token: token, p_task_id: task_id, p_manager_id: manager_id,
        p_expected_version: expected_version,
      });
      if (error) return taskConflictResponse(error);
      return respond({ data: result });
    }
    if (op === "stage_comments" || op === "add_stage_comment") {
      // All read/write permissions and stage ownership are checked in Postgres.
      // The only trusted user identity is the validated x-crm-session token.
      const uuid = (value: unknown) => typeof value === "string" &&
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
      if (!uuid(data.task_id)) {
        return respond({ error: "Некорректная заявка" }, 400);
      }
      const adding = op === "add_stage_comment";
      if (adding && (
        typeof data.stage_id !== "string" || data.stage_id.length > 120 ||
        !/^[a-z0-9_:]+$/.test(data.stage_id) ||
        typeof data.body !== "string" || data.body.length > 10000 ||
        (!data.body.trim() && (!Array.isArray(data.photos) || data.photos.length === 0)) ||
        (data.photos !== undefined && (!Array.isArray(data.photos) || data.photos.length > 15))
      )) {
        return respond({ error: "Некорректный комментарий или этап" }, 400);
      }
      const { data: result, error } = await admin.rpc(
        adding
          ? (Array.isArray(data.photos) ? "local_add_stage_comment_with_photos" : "local_add_stage_comment")
          : "local_list_stage_comments",
        adding ? {
          p_token: token, p_task_id: data.task_id,
          p_stage_id: data.stage_id, p_body: data.body,
          ...(Array.isArray(data.photos) ? { p_photos: data.photos } : {}),
        } : { p_token: token, p_task_id: data.task_id },
      );
      if (error) return safeRpcResponse(error);
      return respond({ data: result });
    }
    if (op === "profile_update") {
      const { data: result, error } = await admin.rpc("local_profile_update", {
        p_token: token, p_data: data,
      });
      if (error) return safeRpcResponse(error);
      return respond({ data: result });
    }
    if (op === "staff_update") {
      const { data: result, error } = await admin.rpc("local_employee_update", {
        p_token: token, p_data: data,
      });
      if (error) return safeRpcResponse(error);
      return respond({ data: result });
    }
    if (op === "change_password") {
      const { data: profile, error: profileError } = await admin.rpc("local_gateway", {
        p_token: token, p_op: "me", p_data: {},
      });
      if (profileError || !profile) return respond({ error: "Сессия недействительна" }, 401);
      if (profile.role !== "superuser" &&
          !(Array.isArray(profile.permissions) && profile.permissions.includes("profile.change_password"))) {
        return respond({ error: "Смена пароля запрещена настройками роли" }, 403);
      }
    }
    if (op === "asset_version_select") {
      const isUuid=(id:unknown)=>typeof id==="string" &&
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id);
      if(!isUuid(data.task_id)||!isUuid(data.slot_id)||!isUuid(data.version_id))
        return respond({error:"Выберите фотографию и её версию."},400);
      const {data:result,error}=await admin.rpc("local_select_asset_version",{
        p_token:token,p_task_id:data.task_id,p_slot_id:data.slot_id,p_version_id:data.version_id,
      });
      if(error)return safeRpcResponse(error);
      return respond({data:result});
    }
    if (op === "comment_photo_cleanup") {
      if(!Array.isArray(data.paths)||data.paths.length>15||
         !data.paths.every((path:unknown)=>typeof path==="string"&&path.length<300))
        return respond({error:"Некорректные пути файлов"},400);
      const {data:allowed,error}=await admin.rpc("local_comment_photo_cleanup_paths",{
        p_token:token,p_paths:data.paths,
      });
      if(error)return safeRpcResponse(error);
      const paths=Array.isArray(allowed)?allowed.filter((path:unknown)=>typeof path==="string"):[];
      if(paths.length){
        const {error:storageError}=await admin.storage.from("task-assets").remove(paths);
        if(storageError)return respond({error:"Не удалось очистить временные вложения.",code:"COMMENT_CLEANUP_FAILED"},502);
      }
      return respond({data:{removed:paths.length}});
    }
    if (op === "kanban_covers") {
      const isUuid=(id:unknown)=>typeof id==="string" &&
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id);
      if(!Array.isArray(data.task_ids)||data.task_ids.length>100||
         !data.task_ids.every(isUuid))
        return respond({error:"Некорректный список заявок"},400);
      if(data.task_ids.length===0)return respond({data:{}});
      const {data:rows,error}=await admin.rpc("local_kanban_cover_paths",{
        p_token:token,p_task_ids:data.task_ids,
      });
      if(error)return safeRpcResponse(error);
      if(!Array.isArray(rows))return respond({error:"Не удалось получить обложки"},502);
      const valid=rows.filter((item:unknown):item is {task_id:string;path:string}=>
        !!item&&typeof item==="object" &&
        typeof (item as {task_id?:unknown}).task_id==="string" &&
        typeof (item as {path?:unknown}).path==="string");
      if(!valid.length)return respond({data:{}});
      // Referenced stylist-library objects are never copied into task-assets.
      // The SQL RPC above has already checked which covers this CRM session may see.
      const {data:references,error:referenceError}=await admin.from("asset_versions")
        .select("storage_path,library_source_path")
        .in("storage_path",valid.map(item=>item.path));
      if(referenceError)return respond({error:"Не удалось получить пути обложек",code:"COVER_URL_FAILED"},502);
      const locations=new Map<string,AssetStorageLocation>(
        (references??[]).map((version):[string,AssetStorageLocation]=>[
          version.storage_path,
          assetStorageLocation(version.storage_path,version.library_source_path),
        ]));
      const locationFor=(path:string)=>locations.get(path)??assetStorageLocation(path,null);
      const result:Record<string,string>={};
      for(const bucket of ["task-assets","stylist-library"] as const){
        const selected=valid.filter(item=>locationFor(item.path).bucket===bucket);
        if(!selected.length)continue;
        const {data:signed,error:storageError}=await admin.storage.from(bucket)
          .createSignedUrls(selected.map(item=>locationFor(item.path).path),120);
        if(storageError){
          console.error("CRM cover signing failed",{bucket,error:storageError.name});
          continue;
        }
        selected.forEach((item,index)=>{
          if(signed?.[index]?.signedUrl)result[item.task_id]=signed[index]!.signedUrl;
        });
      }
      return respond({data:result});
    }
    if (op === "asset_url") {
      if (typeof data.path !== "string") return respond({ error: "Нет пути файла" }, 400);
      const isCommentPhoto = data.path.includes("/comments-") &&
        /^[0-9a-f-]{36}[/]comments-[0-9a-f-]{36}[/]/i.test(data.path);
      const { data: right, error: authError } = isCommentPhoto
        ? await admin.rpc("local_comment_photo_url_allowed", { p_token: token, p_path: data.path })
        : await admin.rpc("local_gateway", {
          p_token: token, p_op: "asset_allowed", p_data: { mode: "read", path: data.path },
        });
      if (authError) return respond({ error: "Нет доступа к файлу", code: authError.code }, rpcErrorStatus(authError));
      if (!right?.ok) return respond({ error: "Нет доступа к файлу" }, 403);
      // Only after normal task/slot permission checks: map the unique virtual
      // version key to its real Storage object in the private shared library.
      const {data:reference,error:referenceError}=isCommentPhoto
        ?{data:null,error:null}
        :await admin.from("asset_versions")
          .select("library_source_path").eq("storage_path",data.path).maybeSingle();
      if(referenceError)return respond({error:"Не удалось получить путь фотографии",code:"ASSET_URL_FAILED"},502);
      const location=assetStorageLocation(data.path,reference?.library_source_path);
      const { data: signed, error } = await admin.storage
        .from(location.bucket).createSignedUrl(
        location.path, 120,
        data.download ? { download: String(data.download) } : undefined,
      );
      if (error || !signed?.signedUrl) return respond({ error: "Не удалось получить ссылку на фотографию. Попробуйте снова.", code: "ASSET_URL_FAILED" }, 502);
      return respond({ data: { signedUrl: signed.signedUrl } });
    }

    if (op === "task_delete") {
      // Irreversible removal. Only the custom-session RPC can authorize this.
      // Never trust a bucket path, user role or deletion token from the browser.
      const taskId = data.task_id;
      if (typeof taskId !== "string" ||
          !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(taskId)) {
        return respond({ error: "Некорректная заявка" }, 400);
      }
      const invoke = (action: string, payload: Record<string, unknown>) =>
        admin.rpc("local_gateway", { p_token: token, p_op: action, p_data: payload });
      const { data: prepared, error: preparationError } = await invoke("task_delete_prepare", { task_id: taskId });
      if (preparationError) return taskConflictResponse(preparationError);
      if (typeof prepared?.token !== "string" ||
          !/^[0-9a-f]{8}-[0-9a-f-]{27,}$/i.test(prepared.token)) {
        return respond({ error: "Не удалось подготовить удаление заявки" }, 500);
      }
      const confirmation = { task_id: taskId, token: prepared.token };
      let emptied = false;
      // Read all objects under the task prefix (including abandoned uploads and
      // all historical versions). Storage.remove accepts at most 1000 paths.
      // Each iteration loads up to 400 verified paths directly from PostgreSQL.
      for (let pass = 0; pass < 100; pass++) {
        const { data: batch, error: listingError } = await invoke("task_delete_paths", confirmation);
        if (listingError) return taskConflictResponse(listingError);
        const paths: unknown = batch?.paths;
        if (!Array.isArray(paths) || paths.length > 400 ||
            !paths.every((path: unknown) => typeof path === "string" &&
              path.startsWith(`${taskId}/`))) {
          return respond({ error: "Ошибка проверки файлов заявки" }, 500);
        }
        if (paths.length === 0) { emptied = true; break; }
        const { error: storageError } = await admin.storage.from("task-assets").remove(paths);
        if (storageError) {
          console.error("CRM task delete Storage failure", { code: storageError.name });
          return respond({ error: "Не удалось удалить все файлы заявки. Повторите удаление.",
            code: "TASK_DELETE_RETRY" }, 502);
        }
      }
      if (!emptied) return respond({
        error: "Слишком много файлов для одного запроса. Повторите удаление.",
        code: "TASK_DELETE_RETRY",
      }, 409);
      // Database cleanup is atomic: related rows are deleted only after
      // Storage is empty, or remain intact so the action can be retried.
      const { data: finalized, error: finalizeError } = await invoke("task_delete_finalize", confirmation);
      if (finalizeError || !finalized?.ok) {
        console.error("CRM task delete finalization failure", { code: finalizeError?.code });
        return respond({
          error: "Не удалось завершить удаление данных заявки. Повторите удаление.",
          code: "TASK_DELETE_RETRY",
        }, 409);
      }
      return respond({ data: { id: taskId, number: finalized.number } });
    }
    if(op==="task_draft_cancel"||op==="task_draft_remove"){
      if(!isUuid(data.draft_id)||(op==="task_draft_remove"&&!isUuid(data.file_id)))
        return respond({error:"Некорректный запрос на удаление черновика"},400);
      const params={draft_id:data.draft_id,
        ...(op==="task_draft_remove"?{file_id:data.file_id}:{})};
      const {data:prepared,error:prepareError}=await admin.rpc("local_gateway",{
        p_token:token,p_op:"task_draft_cleanup_prepare",p_data:params,
      });
      if(prepareError)return safeRpcResponse(prepareError);
      const paths:unknown=prepared?.paths;
      if(!Array.isArray(paths)||paths.length>20||
        !paths.every((v:unknown)=>typeof v==="string"&&
          v.startsWith(String(data.draft_id)+"/"))) {
        return respond({error:"Некорректные временные файлы"},500);
      }
      if(paths.length){
        const {error:storageError}=await admin.storage.from("task-assets").remove(paths);
        if(storageError)return respond({
          error:"Не удалось очистить временные фотографии. Повторите действие.",
          code:"DRAFT_CLEANUP_RETRY",
        },502);
      }
      const {data:result,error:finishError}=await admin.rpc("local_gateway",{
        p_token:token,p_op:"task_draft_cleanup_finalize",p_data:params,
      });
      if(finishError)return safeRpcResponse(finishError);
      return respond({data:result??{ok:true}});
    }
    if (op === "asset_upload_cancel") {
      // The database validates the CRM session, task, slot and uploader rights.
      // Only an unregistered object can be removed; saved versions are immutable here.
      const isUuid = (value: unknown) => typeof value === "string" &&
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
      if (!isUuid(data.task_id) || !isUuid(data.slot_id) ||
          (data.path !== undefined && (typeof data.path !== "string" || data.path.length > 300))) {
        return respond({ error: "Некорректная отмена загрузки" }, 400);
      }
      const { data: cancelled, error: cancelError } = await admin.rpc("local_cancel_asset_upload", {
        p_token: token, p_task_id: data.task_id, p_slot_id: data.slot_id,
        p_path: data.path ?? null,
      });
      if (cancelError) return safeRpcResponse(cancelError);
      if (!cancelled?.ok) return respond({ data: { cancelled: false, registered: !!cancelled?.registered } });
      if (typeof cancelled.path === "string" && cancelled.path.length > 0) {
        const { error: storageError } = await admin.storage.from("task-assets").remove([cancelled.path]);
        if (storageError) {
          console.error("Cancel upload storage cleanup failed", { code: storageError.name });
          return respond({ error: "Не удалось очистить отменённую загрузку" }, 502);
        }
      }
      return respond({ data: { cancelled: true } });
    }
    if (op === "asset_remove") {
      // All authorization and hard-vs-soft decisions are performed in Postgres.
      // The browser never supplies Storage paths or chooses the deletion mode.
      if (typeof data.task_id !== "string" || typeof data.slot_id !== "string" ||
          !/^[0-9a-f-]{36}$/i.test(data.task_id) ||
          !/^[0-9a-f-]{36}$/i.test(data.slot_id)) {
        return respond({ error: "Не указана фотография" }, 400);
      }
      const params = { task_id: data.task_id, slot_id: data.slot_id };
      const { data: planned, error: planError } = await admin.rpc("local_gateway", {
        p_token: token, p_op: "asset_remove_prepare", p_data: params,
      });
      if (planError) return taskConflictResponse(planError);
      if (planned?.mode === "soft") return respond({ data: { mode: "soft" } });
      if (planned?.mode !== "hard" || typeof planned.token !== "string" ||
          !Array.isArray(planned.paths) || planned.paths.length > 1000 ||
          !planned.paths.every((path: unknown) => typeof path === "string" &&
            path.startsWith(`${data.task_id}/${data.slot_id}/`))) {
        return respond({ error: "Некорректное подтверждение удаления" }, 500);
      }

      // Supabase requires permanent deletion through the Storage API, not SQL.
      // If it fails, the prepared action remains retryable by the same actor.
      if (planned.paths.length > 0) {
        const { error: storageError } = await admin.storage.from("task-assets").remove(planned.paths);
        if (storageError) {
          console.error("CRM asset storage removal failed", { code: storageError.name });
          return respond({
            error: "Не удалось удалить файл из хранилища. Повторите действие.",
            code: "ASSET_REMOVAL_RETRY",
          }, 502);
        }
      }
      const { data: finalized, error: finalError } = await admin.rpc("local_gateway", {
        p_token: token, p_op: "asset_remove_finalize",
        p_data: { ...params, token: planned.token },
      });
      if (finalError) {
        console.error("CRM asset removal finalize failed", { code: finalError.code });
        return respond({
          error: "Не удалось завершить удаление. Повторите действие.",
          code: "ASSET_REMOVAL_RETRY",
        }, 409);
      }
      if (!finalized?.ok) return respond({ error: "Не удалось завершить удаление" }, 500);
      return respond({ data: { mode: "hard" } });
    }
    // Status transitions are normally sub-second DB operations. An upstream
    // PostgREST stall must not hold an Edge worker until its wall-clock limit.
    // Never retry a mutation automatically: the database may have committed.
    const statusDeadline = op === "task_command" ? AbortSignal.timeout(15_000) : null;
    const request = admin.rpc("local_gateway", {
      p_token: token, p_op: op, p_data: data,
    });
    const timedOut = () => respond({
      error: "Сервер не подтвердил изменение заявки. Обновите карточку и проверьте текущий статус перед повтором.",
      code: "TASK_COMMAND_TIMEOUT",
    }, 504);
    let response;
    try {
      response = await (statusDeadline ? request.abortSignal(statusDeadline) : request);
    } catch (error) {
      if (statusDeadline?.aborted) {
        console.error("CRM task command upstream timeout", { op });
        return timedOut();
      }
      throw error;
    }
    if (statusDeadline?.aborted) {
      console.error("CRM task command upstream timeout", { op });
      return timedOut();
    }
    const {data:result,error}=response;
    if (error) {
      console.error("CRM gateway failed", { op, code: error.code });
      return taskConflictResponse(error);
    }
    return respond({ data: result });
  } catch (error) {
    // Invalid bytes are a client validation failure, not a Storage outage.
    // These diagnostic strings are authored by our image validator, never copied from file content.
    if (error instanceof InvalidImageError) return respond({ error: error.message, code: "INVALID_IMAGE" }, 422);
    console.error("Gateway request failure", error instanceof Error ? error.name : "Unknown");
    return respond({ error: "Некорректный запрос" }, 400);
  }
});
