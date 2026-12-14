import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { sanitizeUploadedImage } from "./image-processing.ts";
import { InvalidImageError } from "./image-validation.ts";
import { hmacLookup } from "./login-security.ts";
import { isUuid } from "./uuid-validation.ts";
import { handleStylistLibrary, uploadStylistStorageImage } from "./stylist-library.ts";
import { assetStorageLocation, type AssetStorageLocation } from "./asset-storage-location.ts";

import { headers, respond } from "./http.ts";
import { handleWipRoute } from "./wip-routes.ts";
import { handleAnalyticsRoute } from "./analytics-routes.ts";
import { rpcErrorStatus, safeRpcResponse, taskConflictResponse } from "./rpc-errors.ts";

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
    if (!body || typeof body !== "object" || typeof body.op !== "string" || !/^[a-z_]{2,64}$/.test(body.op)) return respond({ error: "Неверный запрос" }, 400);
    const op = body.op;
    // Retired production analytics, legacy administration and separate board/process editors. Reject before dispatch,
    // including the generic local_gateway fallback. Account recovery is separate.
    if (["rejections_between","manage_employee","manage_role","role_category_manage","role_categories","role_grants","role_audit","permissions","category_save","category_delete","staff_create","staff_update","reset_password","account_security_activate","crm_transition_access_set","crm_board_audience","crm_board_audience_set","crm_board_save","crm_primary_board_publish","crm_primary_board_update","crm_primary_board_context","crm_process_editor_list","crm_process_editor_get","crm_process_draft_save","crm_process_publish"].includes(op))
      return respond({error:"Этот раздел выведен из эксплуатации. Используйте актуальные настройки CRM.",code:"LEGACY_MODULE_RETIRED"},410);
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
    // Unified board-first commands. The database owns identity, revision and authorization.
    if (op === "crm_board_create" || op === "crm_board_configuration_get" || op === "crm_board_configuration_update") {
      let params:Record<string,unknown>;
      if(op==="crm_board_configuration_get"){
        if(!isUuid(data.board_id))return respond({error:"Некорректная доска."},400);
        params={p_token:token,p_board:data.board_id};
      }else{
        const rev=data.configuration_revision,graph=data.graph;
        if(typeof rev!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(rev)||BigInt(rev)>9223372036854775807n||
          !isUuid(data.operation_id)||typeof data.name!=="string"||data.name.trim().length<1||data.name.trim().length>120||
          !graph||typeof graph!=="object"||Array.isArray(graph)||
          !Array.isArray(graph.stages)||graph.stages.length<2||graph.stages.length>24||
          !Array.isArray(graph.transitions)||graph.transitions.length>992)
          return respond({error:"Проверьте название и колонки доски (от 2 до 24)."},400);
        params={p_token:token,p_expected_revision:rev,p_operation_id:data.operation_id,p_name:data.name,p_graph:graph};
        if(op==="crm_board_configuration_update"){
          if(!isUuid(data.board_id)||typeof data.active!=="boolean")return respond({error:"Некорректная доска или состояние."},400);
          params.p_board=data.board_id;params.p_active=data.active;
        }
      }
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Настройки изменились или операция уже использована. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="55000")return respond({error:error.message?.includes("Column is occupied")?"Колонку нельзя убрать: в ней есть заявки или к ней ведут переходы существующих заявок.":"Настройки доски недоступны.",code:"BOARD_CONFIGURATION_UNAVAILABLE"},409);
      if(error?.code==="22023"||error?.code==="22P02"||error?.code==="23505"||error?.code==="23514")return respond({error:"Проверьте названия колонок, переходы и настройки заявки.",code:"INVALID_BOARD_GRAPH"},422);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if (op === "crm_primary_board_context" || op === "crm_primary_board_update") {
      if(!isUuid(data.version_id))return respond({error:"Некорректная версия доски"},400);
      const params:Record<string,unknown>={p_token:token,p_version:data.version_id};
      if(op==="crm_primary_board_update"){
        const rev=data.configuration_revision,mapping=data.column_mapping;
        if(typeof rev!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(rev)||BigInt(rev)>9223372036854775807n||!mapping||typeof mapping!=="object"||Array.isArray(mapping)||Object.keys(mapping).length>24||!Object.entries(mapping).every(([k,v])=>isUuid(k)&&isUuid(v)))
          return respond({error:"Некорректное сопоставление колонок"},400);
        params.p_expected_revision=rev;params.p_mapping=mapping;
      }
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Конфигурация изменилась. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="55000")return respond({error:"Версия доски недоступна.",code:"BOARD_VERSION_UNAVAILABLE"},409);
      if(error?.code==="22023")return respond({error:"Проверьте схему и сопоставление колонок.",code:"INVALID_BOARD_GRAPH"},422);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if (op === "crm_primary_board_publish") {
      const revision=data.configuration_revision;
      if(!isUuid(data.version_id)||typeof revision!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(revision)||BigInt(revision)>9223372036854775807n||
        !Array.isArray(data.allowed_roles)||data.allowed_roles.length!==0)
        return respond({error:"Некорректная конфигурация доски"},400);
      const {data:result,error}=await admin.rpc("local_crm_primary_board_publish",{p_token:token,p_expected_revision:revision,p_version:data.version_id,p_roles:data.allowed_roles});
      if(error?.code==="40001")return respond({error:"Конфигурация изменилась. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="55000")return respond({error:"Для этой доски требуется обновление версии. Обновите редактор.",code:"BOARD_VERSION_UNAVAILABLE"},409);
      if(error?.code==="22023")return respond({error:"Проверьте схему и число колонок (2–24). Доступ настраивается в персональных разрешениях Canvas.",code:"INVALID_BOARD_GRAPH"},422);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // E1 read-only route. The SQL RPC checks the actual session and resource
    // scope in the same statement that reads the summary; never fall back to
    // local_gateway or accept a caller-provided permission, role or scope.
    // E2 editor operations are explicit and fail closed. The custom session
    // and owner binding are checked in SQL; no legacy routing or client actor.
    // E3.6 explicit WIP routes, with SQL as the authorization authority.
    const wipResponse=await handleWipRoute(op,data,token,(name,params)=>admin.rpc(name,params));
    if(wipResponse)return wipResponse;
    // E3.5 team and personal board audience; restrictive scope.
    // E3.5 shared board templates; owner-only mutations.
    if (op === "crm_board_effective_view" || op === "crm_board_view_assignments" || op === "crm_board_view_assignment_set") {
      if(!isUuid(data.board_id))return respond({error:"Некорректная доска."},400);
      const params:Record<string,unknown>={p_token:token,p_board:data.board_id};
      if(op==="crm_board_view_assignment_set"){
        const rev=data.configuration_revision;
        const employee=data.employee_id,team=data.team_id,role=data.role_slug;
        if(typeof rev!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(rev)||BigInt(rev)>9223372036854775807n||
          !(data.view_id===null||isUuid(data.view_id))||
          !(employee===null||isUuid(employee))||!(team===null||isUuid(team))||
          !(role===null||(typeof role==="string"&&role.length>0&&role.length<=120))||
          [employee,team,role].filter(x=>x!==null).length!==1||
          typeof data.priority!=="number"||!Number.isInteger(data.priority)||data.priority<0||data.priority>10000)
          return respond({error:"Некорректное назначение представления."},400);
        Object.assign(params,{p_revision:rev,p_view:data.view_id,p_employee:employee,p_team:team,p_role:role,p_priority:data.priority});
      }
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Конфигурация изменилась. Обновите список.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="22023")return respond({error:"Проверьте назначение представления.",code:"INVALID_VIEW_ASSIGNMENT"},422);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if (op === "crm_board_view_default") {
      const rev=data.revision;
      if(!isUuid(data.board_id)||!((data.view_id===null&&rev===null)||(isUuid(data.view_id)&&typeof rev==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(rev)&&BigInt(rev)<=9223372036854775807n)))
        return respond({error:"Некорректное представление по умолчанию."},400);
      const {data:result,error}=await admin.rpc("local_crm_board_view_default",{p_token:token,p_board:data.board_id,p_view:data.view_id,p_revision:rev});
      if(error?.code==="40001")return respond({error:"Представление изменилось. Обновите список.",code:"CONFIGURATION_CONFLICT"},409);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if (op === "crm_board_view_save_complete" || op === "crm_board_view_save_grouped") {
      const order=data.column_order,hidden=data.hidden_columns,rev=data.revision;
      const validRevision=typeof rev==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(rev)&&BigInt(rev)<=9223372036854775807n;
      const fields=data.card_fields;
      if(!isUuid(data.board_id)||typeof data.shared!=="boolean"||
        !((data.view_id===null&&rev===null)||(isUuid(data.view_id)&&validRevision))||
        typeof data.name!=="string"||!data.name.trim()||data.name.trim().length>120||
        typeof data.search!=="string"||data.search.length>120||!(data.terminal===null||typeof data.terminal==="boolean")||
        !(fields===null||(Array.isArray(fields)&&fields.length<=4&&new Set(fields).size===fields.length&&fields.every(x=>typeof x==="string"&&["number","process_name","stage_name","terminal"].includes(x))))||
        !Array.isArray(order)||order.length>24||!order.every(isUuid)||new Set(order).size!==order.length||
        !Array.isArray(hidden)||hidden.length>24||!hidden.every(isUuid)||new Set(hidden).size!==hidden.length)
        return respond({error:"Некорректное представление доски."},400);
      const grouped=op==="crm_board_view_save_grouped";
      const group=data.group_by;
      if(grouped&&group!=="none"&&group!=="process"&&group!=="priority"&&group!=="responsible")return respond({error:"Некорректная группировка."},400);
      const {data:result,error}=await admin.rpc("local_"+op,{...(grouped?{p_group:group}:{}),p_token:token,p_board:data.board_id,p_view:data.view_id,p_revision:rev,p_name:data.name,p_search:data.search,p_terminal:data.terminal,p_fields:fields,p_shared:data.shared,p_order:order,p_hidden:hidden});
      if(error?.code==="40001")return respond({error:"Представление изменилось. Обновите список.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="22023")return respond({error:"Проверьте параметры представления.",code:"INVALID_BOARD_LAYOUT"},422);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if (op === "crm_board_view_layout") {
      const order=data.column_order,hidden=data.hidden_columns,rev=data.revision;
      if(!isUuid(data.board_id)||!isUuid(data.view_id)||typeof data.shared!=="boolean"||
        typeof rev!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(rev)||BigInt(rev)>9223372036854775807n||
        !Array.isArray(order)||order.length>24||!order.every(isUuid)||new Set(order).size!==order.length||
        !Array.isArray(hidden)||hidden.length>24||!hidden.every(isUuid)||new Set(hidden).size!==hidden.length)
        return respond({error:"Некорректное расположение колонок."},400);
      const {data:result,error}=await admin.rpc("local_crm_board_view_layout",{p_token:token,p_board:data.board_id,p_view:data.view_id,p_shared:data.shared,p_revision:rev,p_order:order,p_hidden:hidden});
      if(error?.code==="40001")return respond({error:"Представление изменилось. Обновите список.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="22023")return respond({error:"Проверьте порядок и видимость колонок.",code:"INVALID_BOARD_LAYOUT"},422);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if (op === "crm_board_shared_views" || op === "crm_board_shared_view_save" || op === "crm_board_shared_view_archive") {
      const decimal=(v:unknown)=>typeof v==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(v)&&BigInt(v)<=9223372036854775807n;
      const fields=["number","process_name","stage_name","terminal"];
      if(!isUuid(data.board_id))return respond({error:"Некорректная доска."},400);
      if(op==="crm_board_shared_view_archive"&&(!isUuid(data.view_id)||!decimal(data.revision)))return respond({error:"Некорректное представление."},400);
      if(op==="crm_board_shared_view_save"&&(!((data.view_id===null&&data.revision===null)||(isUuid(data.view_id)&&decimal(data.revision)))||
        typeof data.name!=="string"||!data.name.trim()||data.name.length>120||typeof data.search!=="string"||data.search.length>120||
        (data.terminal!==null&&typeof data.terminal!=="boolean")||(data.card_fields!==null&&(!Array.isArray(data.card_fields)||data.card_fields.length>4||
        !data.card_fields.every((x:unknown)=>typeof x==="string"&&fields.includes(x))||new Set(data.card_fields).size!==data.card_fields.length))))
        return respond({error:"Некорректные настройки представления."},400);
      const common={p_token:token,p_board:data.board_id};
      const params=op==="crm_board_shared_view_save"?{...common,p_view:data.view_id,p_revision:data.revision,p_name:data.name,p_search:data.search,p_terminal:data.terminal,p_fields:data.card_fields}:
        op==="crm_board_shared_view_archive"?{...common,p_view:data.view_id,p_revision:data.revision}:common;
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Представление изменилось. Обновите список.",code:"VIEW_CONFLICT"},409);
      if(error?.code==="23505")return respond({error:"Представление с таким названием уже существует.",code:"VIEW_NAME_CONFLICT"},409);
      if(error?.code==="22023")return respond({error:"Проверьте параметры. Допустимо до 20 активных представлений.",code:"INVALID_VIEW"},422);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Представления ещё не подключены.",code:"E3_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // E3.5 personal saved views; owner derived from verified session.
    if (op === "crm_board_views" || op === "crm_board_view_save" || op === "crm_board_view_archive") {
      const decimal=(v:unknown)=>typeof v==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(v)&&BigInt(v)<=9223372036854775807n;
      const fields=["number","process_name","stage_name","terminal"];
      if(!isUuid(data.board_id))return respond({error:"Некорректная доска."},400);
      if(op==="crm_board_view_archive"&&(!isUuid(data.view_id)||!decimal(data.revision)))return respond({error:"Некорректное представление."},400);
      if(op==="crm_board_view_save"&&(!((data.view_id===null&&data.revision===null)||(isUuid(data.view_id)&&decimal(data.revision)))||
        typeof data.name!=="string"||!data.name.trim()||data.name.length>120||typeof data.search!=="string"||data.search.length>120||
        (data.terminal!==null&&typeof data.terminal!=="boolean")||(data.card_fields!==null&&(!Array.isArray(data.card_fields)||data.card_fields.length>4||
        !data.card_fields.every((x:unknown)=>typeof x==="string"&&fields.includes(x))||new Set(data.card_fields).size!==data.card_fields.length))))
        return respond({error:"Некорректные настройки представления."},400);
      const common={p_token:token,p_board:data.board_id};
      const params=op==="crm_board_view_save"?{...common,p_view:data.view_id,p_revision:data.revision,p_name:data.name,p_search:data.search,p_terminal:data.terminal,p_fields:data.card_fields}:
        op==="crm_board_view_archive"?{...common,p_view:data.view_id,p_revision:data.revision}:common;
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Представление изменилось. Обновите список.",code:"VIEW_CONFLICT"},409);
      if(error?.code==="23505")return respond({error:"Представление с таким названием уже существует.",code:"VIEW_NAME_CONFLICT"},409);
      if(error?.code==="22023")return respond({error:"Проверьте параметры. Допустимо до 20 активных представлений.",code:"INVALID_VIEW"},422);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Представления ещё не подключены.",code:"E3_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // E3 search and presentation; scoped rows, owner-only audited configuration.
    if (op === "crm_board_cards_filtered" || op === "crm_board_display" || op === "crm_board_display_set") {
      const decimal=(v:unknown)=>typeof v==="string" && /^(0|[1-9][0-9]{0,18})$/.test(v) && BigInt(v)<=9223372036854775807n;
      const fields=["number","process_name","stage_name","terminal"];
      if(!isUuid(data.board_id))return respond({error:"Некорректная доска."},400);
      if(op==="crm_board_cards_filtered"&&(!isUuid(data.column_id)||!Number.isInteger(data.limit)||data.limit<1||data.limit>100||
        (data.before!==null&&(!decimal(data.before)||data.before==="0"))||typeof data.search!=="string"||data.search.length>120||
        (data.terminal!==null&&typeof data.terminal!=="boolean")))return respond({error:"Некорректный фильтр доски."},400);
      if(op==="crm_board_display_set"&&(!decimal(data.configuration_revision)||!Array.isArray(data.card_fields)||data.card_fields.length>4||
        !data.card_fields.every((x:unknown)=>typeof x==="string"&&fields.includes(x))||new Set(data.card_fields).size!==data.card_fields.length))
        return respond({error:"Некорректные поля карточки."},400);
      const common={p_token:token,p_board:data.board_id};
      const params=op==="crm_board_cards_filtered"?{...common,p_column:data.column_id,p_limit:data.limit,p_before:data.before,p_search:data.search,p_terminal:data.terminal}:
        op==="crm_board_display_set"?{...common,p_expected_revision:data.configuration_revision,p_fields:data.card_fields}:common;
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Конфигурация изменилась. Обновите доску.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="22023")return respond({error:"Проверьте параметры доски."},422);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Фильтры и оформление ещё не подключены.",code:"E3_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // E3.4: board-constrained canonical transitions; no legacy fallback.
    if (op === "crm_board_move_options" || op === "crm_board_move") {
      const decimal=(v:unknown)=>typeof v==="string" && /^(0|[1-9][0-9]{0,18})$/.test(v) && BigInt(v)<=9223372036854775807n;
      if(!isUuid(data.board_id)||!isUuid(data.request_id)||!isUuid(data.source_column_id)||!decimal(data.revision)||
        (op==="crm_board_move"&&(!isUuid(data.target_column_id)||!isUuid(data.to_stage_id)||typeof data.confirmed!=="boolean")))
        return respond({error:"Некорректное перемещение карточки."},400);
      const common={p_token:token,p_board:data.board_id,p_request:data.request_id,p_source:data.source_column_id,p_expected_revision:data.revision};
      const params=op==="crm_board_move"?{...common,p_target:data.target_column_id,p_to_stage:data.to_stage_id,p_confirmed:data.confirmed}:common;
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Доска или заявка изменилась. Обновите данные.",code:"BOARD_MOVE_CONFLICT"},409);
      if(error?.code==="22023"||error?.code==="55000")return respond({error:"Переход недоступен или не выполнены его условия.",code:"BOARD_MOVE_BLOCKED"},422);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Перемещение карточек ещё не подключено.",code:"E3_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // E3 board configuration and card reads. No board-based grant of request access.
    if (op === "crm_board_list" || op === "crm_board_get" || op === "crm_board_save" || op === "crm_board_cards") {
      const decimal=(v:unknown)=>typeof v==="string" && /^(0|[1-9][0-9]{0,18})$/.test(v) && BigInt(v)<=9223372036854775807n;
      if(op==="crm_board_save"){
        if(!decimal(data.configuration_revision) || (data.board_id!==null && !isUuid(data.board_id)) ||
          typeof data.name!=="string" || data.name.trim().length<1 || data.name.trim().length>120 ||
          typeof data.active!=="boolean" || !Array.isArray(data.columns) || data.columns.length<1 || data.columns.length>24 ||
          JSON.stringify(data.columns).length>262144 || !Array.isArray(data.allowed_roles) || data.allowed_roles.length!==0)
          return respond({error:"Некорректная конфигурация доски."},400);
      }else if(op!=="crm_board_list" && !isUuid(data.board_id))return respond({error:"Некорректная доска."},400);
      if(op==="crm_board_list" || op==="crm_board_cards"){
        if(!Number.isInteger(data.limit)||data.limit<1||data.limit>100 ||
         (op==="crm_board_list" && (!Number.isInteger(data.offset)||data.offset<0||data.offset>1000000)) ||
         (op==="crm_board_cards" && (!isUuid(data.column_id)||(data.before!==null&&(!decimal(data.before)||data.before==="0")))))
          return respond({error:"Некорректная страница доски."},400);
      }
      const params=op==="crm_board_save"?{p_token:token,p_expected_revision:data.configuration_revision,p_board:data.board_id,p_name:data.name,p_active:data.active,p_columns:data.columns,p_roles:data.allowed_roles}:
        op==="crm_board_list"?{p_token:token,p_limit:data.limit,p_offset:data.offset}:
        op==="crm_board_get"?{p_token:token,p_board:data.board_id}:
        {p_token:token,p_board:data.board_id,p_column:data.column_id,p_limit:data.limit,p_before:data.before};
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Конфигурация изменилась. Обновите доску.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="23505"||error?.code==="22023"||error?.code==="22P02")return respond({error:"Проверьте колонки и привязки этапов. Этап не может входить в две колонки одной доски. Доступ настраивается отдельно.",code:"INVALID_BOARD_CONFIG"},422);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Универсальные доски ещё не подключены.",code:"E3_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if(op==="crm_request_handoff_candidates"){
      if(!isUuid(data.request_id)||!isUuid(data.to_stage_id)||!Number.isInteger(data.limit)||data.limit<1||data.limit>100||
        !Number.isInteger(data.offset)||data.offset<0||data.offset>1000000)
        return respond({error:"Некорректный этап или страница кандидатов."},400);
      const {data:result,error}=await admin.rpc("local_crm_request_handoff_candidates",
        {p_token:token,p_request:data.request_id,p_to_stage:data.to_stage_id,p_limit:data.limit,p_offset:data.offset});
      if(error?.code==="40001")return respond({error:"Заявка или разрешения изменились. Обновите карточку.",code:"REQUEST_CONFLICT"},409);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Выбор ответственных ещё не подключён.",code:"E1_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if (op === "crm_request_participants" || op === "crm_request_participant_set" || op === "crm_request_history") {
      const decimal = (v:unknown) => typeof v==="string" && /^(0|[1-9][0-9]{0,18})$/.test(v) && BigInt(v)<=9223372036854775807n;
      if (!isUuid(data.request_id)) return respond({error:"Некорректная заявка."},400);
      if (op==="crm_request_participant_set") {
        if (!decimal(data.revision) || !isUuid(data.user_id) || typeof data.active!=="boolean")
          return respond({error:"Некорректное назначение участника."},400);
      } else {
        if (!Number.isInteger(data.limit) || data.limit<1 || data.limit>100 ||
          (op==="crm_request_participants" && (!Number.isInteger(data.offset) || data.offset<0 || data.offset>1000000)) ||
          (op==="crm_request_history" && data.before!==null && (!decimal(data.before) || data.before==="0")))
          return respond({error:"Некорректная страница."},400);
      }
      const params = op==="crm_request_participant_set" ?
        {p_token:token,p_request:data.request_id,p_expected_revision:data.revision,p_user:data.user_id,p_active:data.active} :
        op==="crm_request_participants" ? {p_token:token,p_request:data.request_id,p_limit:data.limit,p_offset:data.offset} :
        {p_token:token,p_request:data.request_id,p_limit:data.limit,p_before:data.before};
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001") return respond({error:"Заявка изменилась. Обновите карточку.",code:"REQUEST_CONFLICT"},409);
      if(error?.code==="55000") return respond({error:"Заявка недоступна для изменения.",code:"REQUEST_STATE_CONFLICT"},409);
      if(error?.code==="PGRST202" || error?.code==="42883") return respond({error:"Функция ещё не подключена.",code:"E1_NOT_AVAILABLE"},503);
      return error ? safeRpcResponse(error) : respond({data:result});
    }
    if (op === "crm_request_list" || op === "crm_request_create_options" || op === "crm_request_detail" ||
        op === "crm_request_create" || op === "crm_request_edit_description" || op === "crm_request_transition") {
      const decimal = (v: unknown) => typeof v==="string" && /^(0|[1-9][0-9]{0,18})$/.test(v) && BigInt(v)<=9223372036854775807n;
      const nullableUuid = (v: unknown) => v===null || isUuid(v);
      const page = op==="crm_request_list" || op==="crm_request_create_options";
      if (page && (!Number.isInteger(data.limit) || data.limit<1 || data.limit>100))
        return respond({error:"Некорректный размер страницы."},400);
      if (op==="crm_request_list" && data.before!==null && (!decimal(data.before) || data.before==="0"))
        return respond({error:"Некорректная страница заявок."},400);
      if (op==="crm_request_create_options" && (!Number.isInteger(data.offset) || data.offset<0 || data.offset>1000000))
        return respond({error:"Некорректная страница процессов."},400);
      if (op==="crm_request_create" && (!isUuid(data.operation_id) || !isUuid(data.process_id) || !nullableUuid(data.department_id) ||
        !nullableUuid(data.team_id) || typeof data.title!=="string" || data.title.trim().length<1 || data.title.trim().length>200 ||
        typeof data.description!=="string" || data.description.length>20000))
        return respond({error:"Проверьте поля и процесс заявки."},400);
      if ((op==="crm_request_detail" || op==="crm_request_edit_description" || op==="crm_request_transition") && !isUuid(data.request_id))
        return respond({error:"Некорректная заявка."},400);
      if ((op==="crm_request_edit_description" || op==="crm_request_transition") && !decimal(data.revision))
        return respond({error:"Некорректная версия заявки."},400);
      if (op==="crm_request_edit_description" && (typeof data.description!=="string" || data.description.length>20000))
        return respond({error:"Некорректное описание."},400);
      if (op==="crm_request_transition" && (!isUuid(data.to_stage_id) || typeof data.confirmed!=="boolean"))
        return respond({error:"Некорректный переход."},400);
      const rpcName = op==="crm_request_transition" ? "local_crm_request_transition_checked" : op==="crm_request_create" ? "local_crm_request_create_once" : "local_"+op;
      const params = op==="crm_request_list" ? {p_token:token,p_limit:data.limit,p_before:data.before} :
        op==="crm_request_create_options" ? {p_token:token,p_limit:data.limit,p_offset:data.offset} :
        op==="crm_request_detail" ? {p_token:token,p_request:data.request_id} :
        op==="crm_request_create" ? {p_token:token,p_operation_id:data.operation_id,p_process:data.process_id,p_department:data.department_id,p_team:data.team_id,p_title:data.title,p_description:data.description} :
        op==="crm_request_edit_description" ? {p_token:token,p_request:data.request_id,p_expected_revision:data.revision,p_description:data.description} :
        {p_token:token,p_request:data.request_id,p_expected_revision:data.revision,p_to_stage:data.to_stage_id,p_confirmed:data.confirmed};
      const {data:result,error}=await admin.rpc(rpcName,params);
      if (op==="crm_request_create" && error?.code==="22023" && error.message==="Creation operation payload mismatch") return respond({error:"Ключ отправки уже связан с другими данными. Проверьте предыдущую заявку.",code:"CREATE_PAYLOAD_CONFLICT"},409);
      if (error?.code==="40001") return respond({error:"Заявка изменилась. Обновите карточку.",code:"REQUEST_CONFLICT"},409);
      if (error?.code==="55000") return respond({error:"Операция недоступна на текущем этапе.",code:"REQUEST_STATE_CONFLICT"},409);
      if (error?.code==="PGRST202" || error?.code==="42883") return respond({error:"Новая модель заявок ещё не подключена.",code:"E1_NOT_AVAILABLE"},503);
      return error ? safeRpcResponse(error) : respond({data:result});
    }
    // Employee-centric Canvas directory; authorization remains in PostgreSQL.
    if(op==="crm_employee_board_access"){
      if(!isUuid(data.user_id)||typeof data.limit!=="number"||!Number.isInteger(data.limit)||data.limit<1||data.limit>50||
        typeof data.offset!=="number"||!Number.isInteger(data.offset)||data.offset<0||data.offset>1000000)
        return respond({error:"Некорректный сотрудник или страница."},400);
      const {data:result,error}=await admin.rpc("local_crm_employee_board_access",{p_token:token,p_user:data.user_id,p_limit:data.limit,p_offset:data.offset});
      if(error?.code==="40001")return respond({error:"Настройки изменились. Обновите список досок.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Список доступа сотрудника ещё не подключён.",code:"EMPLOYEE_BOARD_ACCESS_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // Scoped administrative name edit. Never infer scope from client-supplied role.
    if(["crm_admin_scope_get","crm_admin_scope_set","crm_admin_employee_names","crm_admin_employee_name_set"].includes(op)){
      const revision=data.configuration_revision,write=op==="crm_admin_scope_set"||op==="crm_admin_employee_name_set";
      if(write&&(typeof revision!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(revision)||BigInt(revision)>9223372036854775807n))
        return respond({error:"Некорректная версия настроек."},400);
      if((op==="crm_admin_scope_get"||op==="crm_admin_scope_set")&&!isUuid(data.delegate_id))
        return respond({error:"Некорректный сотрудник."},400);
      if(op==="crm_admin_scope_set"&&(!isUuid(data.target_id)||typeof data.allowed!=="boolean"))
        return respond({error:"Некорректная область доступа."},400);
      if(op==="crm_admin_employee_name_set"&&(!isUuid(data.target_id)||typeof data.expected_name!=="string"||
        typeof data.name!=="string"||data.name.trim().length<2||data.name.trim().length>160))
        return respond({error:"Проверьте ФИО сотрудника."},400);
      const params=op==="crm_admin_scope_get"?{p_token:token,p_delegate:data.delegate_id}:
        op==="crm_admin_scope_set"?{p_token:token,p_expected_revision:revision,p_delegate:data.delegate_id,p_target:data.target_id,p_allowed:data.allowed}:
        op==="crm_admin_employee_names"?{p_token:token}:
        {p_token:token,p_expected_revision:revision,p_target:data.target_id,p_expected_name:data.expected_name,p_name:data.name};
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Настройки или ФИО изменились. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Делегирование пока недоступно.",code:"ADMIN_SCOPE_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // Security of existing accounts; no activation, no credential output.
    // Dedicated owner-only reset: current security snapshot and revision are mandatory.
    if(op==="crm_employee_password_reset"){
      const revision=data.configuration_revision;
      if(!isUuid(data.user_id)||typeof revision!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(revision)||BigInt(revision)>9223372036854775807n||
        !data.expected||typeof data.expected!=="object"||Array.isArray(data.expected)||
        typeof data.new_password!=="string"||data.new_password.length<12||data.new_password.length>256)
        return respond({error:"Проверьте пароль и обновите состояние учётной записи."},422);
      const {data:result,error}=await admin.rpc("local_crm_employee_password_reset",{p_token:token,p_expected_revision:revision,p_user:data.user_id,p_expected:data.expected,p_new_password:data.new_password});
      if(error){
        if(error.code==="40001")return respond({error:"Состояние безопасности изменилось. Обновите карточку.",code:"CONFIGURATION_CONFLICT"},409);
        if(error.code==="42501")return respond({error:"Недостаточно прав для сброса пароля."},403);
        if(error.code==="28000")return respond({error:"Сессия истекла."},401);
        if(error.code==="22023")return respond({error:"Проверьте требования к паролю."},422);
        if(error.code==="PGRST202"||error.code==="42883")return respond({error:"Серверный обработчик сброса пароля недоступен."},503);
        return respond({error:"Не удалось подтвердить сброс пароля. Обновите карточку перед повтором."},500);
      }
      if(typeof result?.configuration_revision!=="string"||result?.changed!==true)return respond({error:"Сброс не подтверждён. Обновите карточку."},502);
      return respond({data:{configuration_revision:result.configuration_revision,changed:true}});
    }
    if(op==="crm_employee_security_get"||op==="crm_employee_security_set"){
      const read=op==="crm_employee_security_get",revision=data.configuration_revision;
      if(!isUuid(data.user_id)||(!read&&(typeof revision!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(revision)||BigInt(revision)>9223372036854775807n||
        (data.action!=="lock"&&data.action!=="unlock")||!data.expected||typeof data.expected!=="object"||Array.isArray(data.expected))))
        return respond({error:"Некорректное состояние сотрудника. Обновите карточку."},400);
      const params=read?{p_token:token,p_user:data.user_id}:{p_token:token,p_user:data.user_id,p_expected_revision:revision,p_expected:data.expected,p_action:data.action};
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Состояние безопасности изменилось. Обновите карточку.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Управление блокировками ещё не подключено.",code:"EMPLOYEE_SECURITY_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // Owner-bound profile fields; separate from account creation/activation.
    if (op === "crm_employee_profile_get" || op === "crm_employee_profile_set") {
      const read=op==="crm_employee_profile_get", revision=data.configuration_revision;
      if(!isUuid(data.user_id)) return respond({error:"Некорректный сотрудник."},400);
      if(!read && (typeof revision!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(revision)||BigInt(revision)>9223372036854775807n||
        typeof data.login!=="string"||!/^[a-z][a-z0-9_.-]{2,39}$/.test(data.login.trim().toLowerCase())||
        typeof data.name!=="string"||data.name.trim().length<2||data.name.trim().length>160||
        typeof data.telegram!=="string"||data.telegram.trim().length>100||
        (data.telegram_id!==null&&(typeof data.telegram_id!=="string"||!/^[1-9][0-9]{0,19}$/.test(data.telegram_id)))||
        (data.scroll_mode!=="columns"&&data.scroll_mode!=="page")||
        !data.expected||typeof data.expected!=="object"||Array.isArray(data.expected)))
        return respond({error:"Проверьте данные профиля и обновите карточку."},400);
      const params=read?{p_token:token,p_user:data.user_id}:
        {p_token:token,p_user:data.user_id,p_expected_revision:revision,p_expected:data.expected,p_login:data.login,p_name:data.name,
        p_telegram:data.telegram,p_telegram_id:data.telegram_id,p_scroll_mode:data.scroll_mode};
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001") return respond({error:"Данные сотрудника изменились. Обновите карточку.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="23505") return respond({error:"Такой логин уже существует.",code:"EMPLOYEE_LOGIN_DUPLICATE"},422);
      if(error?.code==="PGRST202"||error?.code==="42883") return respond({error:"Редактирование профиля ещё не подключено.",code:"EMPLOYEE_PROFILE_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // Owner-approved Preview lifecycle. The SQL RPC checks the bound owner,
    // revision and target state. Never log inputs or return credentials.
    if (op === "crm_employee_create" || op === "crm_employee_active_set") {
      const revision=data.configuration_revision;
      if(typeof revision!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(revision)||BigInt(revision)>9223372036854775807n)
        return respond({error:"Обновите настройки сотрудников.",code:"INVALID_REVISION"},400);
      const create=op==="crm_employee_create";
      if(create && (typeof data.login!=="string"||!/^[a-z][a-z0-9_.-]{2,39}$/.test(data.login.trim().toLowerCase())||
        typeof data.name!=="string"||data.name.trim().length<2||data.name.trim().length>160||
        typeof data.password!=="string"||data.password.length<12||data.password.length>256))
        return respond({error:"Проверьте логин, имя и требования к паролю."},422);
      if(!create&&(!isUuid(data.user_id)||typeof data.active!=="boolean"))
        return respond({error:"Некорректный сотрудник или состояние учётной записи."},422);
      const response=create
        ?await admin.rpc("local_crm_employee_create",{p_token:token,p_expected_revision:revision,p_login:data.login.trim().toLowerCase(),p_name:data.name.trim(),p_password:data.password})
        :await admin.rpc("local_crm_employee_active_set",{p_token:token,p_expected_revision:revision,p_user:data.user_id,p_active:data.active});
      const {data:result,error}=response;
      if(error){
        if(error.code==="23505"&&create)return respond({error:"Такой логин уже существует.",code:"EMPLOYEE_LOGIN_DUPLICATE"},422);
        if(error.code==="40001")return respond({error:"Настройки изменились. Обновите карточку.",code:"CONFIGURATION_CONFLICT"},409);
        if(error.code==="55000"&&!create)return respond({error:"Для активации нужна активная бизнес-роль и отсутствие блокировки входа.",code:"EMPLOYEE_ACTIVATION_BLOCKED"},409);
        if(error.code==="28000")return respond({error:"Сессия истекла."},401);
        if(error.code==="42501")return respond({error:"Операция доступна только системному владельцу для незащищённой учётной записи."},403);
        if(error.code==="22023")return respond({error:"Проверьте параметры операции."},422);
        if(error.code==="PGRST202"||error.code==="42883")return respond({error:"Серверный обработчик сотрудников недоступен.",code:"EMPLOYEE_LIFECYCLE_NOT_AVAILABLE"},503);
        return respond({error:"Не удалось подтвердить операцию. Обновите список сотрудников перед повтором."},500);
      }
      // Whitelist the receipt rather than forwarding arbitrary RPC content.
      if(typeof result?.configuration_revision!=="string"||(create?!isUuid(result?.id):typeof result?.changed!=="boolean"))
        return respond({error:"Операция не подтверждена. Обновите список сотрудников."},502);
      return respond({data:create?{id:result.id,configuration_revision:result.configuration_revision}:{changed:result.changed,configuration_revision:result.configuration_revision}});
    }
    if (op === "crm_org_get" || op === "crm_org_unit_save" || op === "crm_org_membership_set" || op === "crm_employee_role_set") {
      const revision = data.configuration_revision;
      const isRead = op === "crm_org_get";
      const kind = data.kind;
      const nullableUuid = (v: unknown) => v === null || isUuid(v);
      if (!isRead && (typeof revision !== "string" || !/^(0|[1-9][0-9]{0,18})$/.test(revision) ||
        BigInt(revision)>9223372036854775807n))
        return respond({error:"Некорректная версия настроек."},400);
      if (op === "crm_org_unit_save" && ((kind!=="department" && kind!=="team") ||
        !nullableUuid(data.unit_id) || !nullableUuid(data.department_id) ||
        typeof data.name!=="string" || data.name.trim().length<2 || data.name.trim().length>120))
        return respond({error:"Некорректное подразделение или команда."},400);
      if (op === "crm_org_membership_set" && ((kind!=="department" && kind!=="team") ||
        !isUuid(data.unit_id) || !isUuid(data.user_id) || typeof data.active!=="boolean"))
        return respond({error:"Некорректное членство сотрудника."},400);
      if (op === "crm_employee_role_set" && (!isUuid(data.user_id) ||
        (data.role!==null && (typeof data.role!=="string" || !/^[a-z][a-z0-9_]{2,39}$/.test(data.role)))))
        return respond({error:"Некорректная роль сотрудника."},400);
      const rpcName = isRead ? "local_crm_org_get" : op==="crm_org_unit_save" ? "local_crm_org_unit_save" :
        op==="crm_org_membership_set" ? "local_crm_org_membership_set" : "local_crm_employee_role_set";
      const params = isRead ? {p_token:token} : op==="crm_org_unit_save" ?
        {p_token:token,p_expected_revision:revision,p_kind:kind,p_unit:data.unit_id,p_department:data.department_id,p_name:data.name} :
        op==="crm_org_membership_set" ?
        {p_token:token,p_expected_revision:revision,p_kind:kind,p_unit:data.unit_id,p_user:data.user_id,p_active:data.active} :
        {p_token:token,p_expected_revision:revision,p_user:data.user_id,p_role:data.role};
      const {data:result,error}=await admin.rpc(rpcName,params);
      if (error?.code==="40001") return respond({error:"Настройки изменились. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      if (error?.code==="23505") return respond({error:"Такое название уже существует.",code:"DUPLICATE_UNIT"},422);
      if (op==="crm_employee_role_set"&&error?.code==="55000") return respond({error:"Сначала отключите сотрудника, затем снимите бизнес-роль.",code:"EMPLOYEE_ROLE_REMOVAL_BLOCKED"},409);
      if (error?.code==="PGRST202" || error?.code==="42883") return respond({error:"Организационная структура ещё не подключена.",code:"E5_NOT_AVAILABLE"},503);
      return error ? safeRpcResponse(error) : respond({data:result});
    }
    // E5 module availability and E6 bounded read-only analytics.
    if (op === "crm_module_availability_get" || op === "crm_module_admin_get" || op === "crm_module_admin_set") {
      const revision=data.configuration_revision;
      if(op==="crm_module_admin_set"&&(typeof revision!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(revision)||BigInt(revision)>9223372036854775807n||data.module_key!=="canonical_analytics"||typeof data.enabled!=="boolean"))
        return respond({error:"Некорректная настройка модуля."},400);
      const rpcName=op==="crm_module_availability_get"?"local_crm_module_availability_get":op==="crm_module_admin_get"?"local_crm_module_admin_get":"local_crm_module_admin_set";
      const params=op==="crm_module_admin_set"?{p_token:token,p_expected_revision:revision,p_key:data.module_key,p_enabled:data.enabled}:{p_token:token};
      const {data:result,error}=await admin.rpc(rpcName,params);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Управление модулями ещё не подключено.",code:"E5_NOT_AVAILABLE"},503);
      if(error?.code==="40001")return respond({error:"Настройки изменились. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      return error?safeRpcResponse(error):respond({data:result});
    }
    const analyticsResponse=await handleAnalyticsRoute(op,data,token,(name,params)=>admin.rpc(name,params));
    if(analyticsResponse)return analyticsResponse;
    // E5 system presentation settings. Fixed RPCs; no dynamic method names.
    if (op === "crm_system_settings_get" || op === "crm_system_settings_admin_get" || op === "crm_system_settings_save") {
      const revision=data.configuration_revision;
      if(op==="crm_system_settings_save"&&(typeof revision!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(revision)||BigInt(revision)>9223372036854775807n||
        !data.settings||typeof data.settings!=="object"||Array.isArray(data.settings)||JSON.stringify(data.settings).length>4096))
        return respond({error:"Некорректные системные настройки."},400);
      const rpcName=op==="crm_system_settings_get"?"local_crm_system_settings_get":op==="crm_system_settings_admin_get"?"local_crm_system_settings_admin_get":"local_crm_system_settings_save";
      const params=op==="crm_system_settings_save"?{p_token:token,p_expected_revision:revision,p_settings:data.settings}:{p_token:token};
      const {data:result,error}=await admin.rpc(rpcName,params);
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Системные настройки ещё не подключены.",code:"E5_NOT_AVAILABLE"},503);
      if(error?.code==="40001")return respond({error:"Настройки изменились. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // E5 read-only administrative audit. Bound owner is checked in SQL.
    if (op === "crm_admin_audit_list") {
      const cursor=data.before_revision;
      if (cursor!==null && (typeof cursor!=="string" || !/^[1-9][0-9]{0,18}$/.test(cursor) || BigInt(cursor)>9223372036854775807n))
        return respond({error:"Некорректная страница журнала."},400);
      const {data:result,error}=await admin.rpc("local_crm_admin_audit_list",{p_token:token,p_before_revision:cursor,p_limit:50});
      if(error?.code==="PGRST202"||error?.code==="42883")
        return respond({error:"Журнал настроек ещё не подключён.",code:"E5_NOT_AVAILABLE"},503);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if(op==="crm_board_acl_detail_get"||op==="crm_board_acl_detail_save"){
      const revision=data.configuration_revision;
      const write=op==="crm_board_acl_detail_save";
      const validRevision=typeof revision==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(revision)&&BigInt(revision)<=9223372036854775807n;
      if(!isUuid(data.board_id)||!isUuid(data.profile_id)||(data.version_id!==null&&!isUuid(data.version_id))||
       (write&&(!validRevision||!isUuid(data.version_id)||!Array.isArray(data.stage_rules)||!Array.isArray(data.fields)||!Array.isArray(data.transitions)||
       data.stage_rules.length>10000||data.fields.length>10000||data.transitions.length>4000||JSON.stringify([data.stage_rules,data.fields,data.transitions]).length>524288)))
        return respond({error:"Некорректные правила версии процесса."},400);
      const params=write?{p_token:token,p_expected_revision:revision,p_board:data.board_id,p_profile:data.profile_id,p_version:data.version_id,p_stage_rules:data.stage_rules,p_fields:data.fields,p_transitions:data.transitions}:
        {p_token:token,p_board:data.board_id,p_profile:data.profile_id,p_version:data.version_id};
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Настройки изменились. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // Explicit board context for request detail/actions. All checks repeated in the same SQL transaction.
    if(op==="crm_request_in_board"){
      const a=data.args;
      const action=data.action;
      const decimal=(v:unknown)=>typeof v==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(v)&&BigInt(v)<=9223372036854775807n;
      const writes=["edit_description","fields_set","participant_set","responsibles_set","transition","handoff_many","approval_set"];
      const actions=["detail","fields","history","participants","wip_audit",...writes];
      const idArray=(v:unknown)=>Array.isArray(v)&&v.length<=100&&v.every(isUuid)&&new Set(v.map(x=>x.toLowerCase())).size===v.length;
      const reason=(v:unknown)=>v===null||(typeof v==="string"&&v.trim().length>=1&&v.trim().length<=1000&&v.length<=4000);
      const validPatch=(v:unknown)=>{
        if(!v||typeof v!=="object"||Array.isArray(v)||JSON.stringify(v).length>524288)return false;
        const entries=Object.entries(v);
        return entries.length>=1&&entries.length<=100&&entries.every(([k,x])=>/^[a-z][a-z0-9_]{0,62}$/.test(k)&&(x===null||typeof x==="boolean"||(typeof x==="string"&&x.length<=10000)));
      };
      if(!isUuid(data.board_id)||!isUuid(data.request_id)||typeof action!=="string"||!actions.includes(action)||
         !a||typeof a!=="object"||Array.isArray(a)||JSON.stringify(a).length>1048576||
         (writes.includes(action)&&!decimal(a.revision))||
         (["history","participants","wip_audit"].includes(action)&&(!Number.isInteger(a.limit)||a.limit<1||a.limit>100))||
         (["history","wip_audit"].includes(action)&&a.before!==null&&(!decimal(a.before)||a.before==="0"))||
         (action==="participants"&&(!Number.isInteger(a.offset)||a.offset<0||a.offset>1000000||(a.to_stage_id!=null&&!isUuid(a.to_stage_id))))||
         (action==="edit_description"&&(typeof a.description!=="string"||a.description.length>20000))||
         (action==="fields_set"&&!validPatch(a.patch))||
         (action==="participant_set"&&(!isUuid(a.user_id)||typeof a.active!=="boolean"))||
         (action==="responsibles_set"&&(!idArray(a.employee_ids)||!reason(a.wip_reason)))||
         (["transition","handoff_many","approval_set"].includes(action)&&!isUuid(a.to_stage_id))||
         (["transition","handoff_many"].includes(action)&&typeof a.confirmed!=="boolean")||
         (action==="handoff_many"&&(!idArray(a.next_responsible_ids)||!reason(a.wip_reason)))||
         (action==="approval_set"&&typeof a.approved!=="boolean"))
        return respond({error:"Некорректный контекст или параметры заявки."},400);
      const args=(action==="responsibles_set"||action==="handoff_many")&&typeof a.wip_reason==="string"?{...a,wip_reason:a.wip_reason.trim()}:a;
      const {data:result,error}=await admin.rpc("local_crm_request_in_board",{p_token:token,p_board:data.board_id,p_request:data.request_id,p_action:action,p_args:args});
      if(error?.code==="40001")return respond({error:"Заявка или разрешения изменились. Обновите карточку.",code:"REQUEST_CONFLICT"},409);
      if(error?.code==="55000")return respond({error:"Операция недоступна на текущем этапе.",code:"REQUEST_STATE_CONFLICT"},409);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // Board-specific creation options, filtered before pagination.
    if(["crm_board_request_create_options","crm_board_request_create_field_options","crm_board_request_create_responsible_options"].includes(op)){
      const list=op==="crm_board_request_create_options";
      const fields=op==="crm_board_request_create_field_options";
      const nullableUuid=(v:unknown)=>v===null||isUuid(v);
      if(!isUuid(data.board_id)||(!list&&(!isUuid(data.process_id)||!nullableUuid(data.department_id)||!nullableUuid(data.team_id)))||
        (!fields&&(!Number.isInteger(data.limit)||data.limit<1||data.limit>100||!Number.isInteger(data.offset)||data.offset<0||data.offset>1000000)))
        return respond({error:"Некорректные параметры создания заявки на доске."},400);
      const params={p_token:token,p_board:data.board_id,...(!list?{p_process:data.process_id,p_department:data.department_id,p_team:data.team_id}:{}),...(!fields?{p_limit:data.limit,p_offset:data.offset}:{})};
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="55000")return respond({error:"Процесс или доска изменились. Обновите форму.",code:"BOARD_CREATE_CONTEXT_CONFLICT"},409);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if(op==="crm_board_acl_template_copy"){
      const revision=data.configuration_revision;
      if(!isUuid(data.board_id)||!isUuid(data.source_id)||typeof data.name!=="string"||data.name.trim().length<2||data.name.length>80||
        typeof revision!=="string"||!/^(0|[1-9][0-9]{0,18})$/.test(revision)||BigInt(revision)>9223372036854775807n)
        return respond({error:"Некорректные параметры копирования."},400);
      const {data:result,error}=await admin.rpc("local_crm_board_acl_template_copy",{p_token:token,p_expected_revision:revision,p_board:data.board_id,p_source:data.source_id,p_name:data.name});
      if(error?.code==="40001")return respond({error:"Настройки изменились. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="23505")return respond({error:"Шаблон с таким названием уже существует."},409);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // Personal ACL configuration is owner-checked and audited in SQL.
    if (["crm_global_override_get","crm_global_override_set","crm_board_acl_get","crm_board_acl_profile_save"].includes(op)) {
      const revision=data.configuration_revision;
      const isWrite=op==="crm_global_override_set"||op==="crm_board_acl_profile_save";
      const validRevision=typeof revision==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(revision)&&BigInt(revision)<=9223372036854775807n;
      const global=op==="crm_global_override_get"||op==="crm_global_override_set";
      const nullableUuid=(v:unknown)=>v===null||isUuid(v);
      if ((isWrite&&!validRevision)||(global?!isUuid(data.user_id):!isUuid(data.board_id)))
        return respond({error:"Некорректные параметры доступа."},400);
      if(op==="crm_global_override_set"&&(typeof data.key!=="string"||data.key.length>100||(data.allowed!==null&&typeof data.allowed!=="boolean")))
        return respond({error:"Некорректное персональное разрешение."},400);
      if(op==="crm_board_acl_profile_save"&&(!nullableUuid(data.profile_id)||!nullableUuid(data.employee_id)||!nullableUuid(data.template_id)||
        !["member","template"].includes(data.kind)||(data.name!==null&&(typeof data.name!=="string"||data.name.length>80))||
        typeof data.active!=="boolean"||!Array.isArray(data.rules)||data.rules.length>55||JSON.stringify(data.rules).length>16000))
        return respond({error:"Некорректные настройки участника или шаблона."},400);
      const params=op==="crm_global_override_get"?{p_token:token,p_user:data.user_id}:
        op==="crm_global_override_set"?{p_token:token,p_expected_revision:revision,p_user:data.user_id,p_key:data.key,p_allowed:data.allowed}:
        op==="crm_board_acl_get"?{p_token:token,p_board:data.board_id}:
        {p_token:token,p_expected_revision:revision,p_board:data.board_id,p_profile:data.profile_id,p_kind:data.kind,p_name:data.name,p_employee:data.employee_id,p_template:data.template_id,p_active:data.active,p_rules:data.rules};
      const {data:result,error}=await admin.rpc("local_"+op,params);
      if(error?.code==="40001")return respond({error:"Настройки изменились. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="23505")return respond({error:"Такой участник или шаблон уже существует."},409);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if (op === "crm_role_admin_get" || op === "crm_role_grant_set" || op === "crm_role_rename") {
      const revision = data.configuration_revision;
      const isRead = op === "crm_role_admin_get";
      if (!isRead && (typeof revision !== "string" || !/^(0|[1-9][0-9]{0,18})$/.test(revision) ||
        BigInt(revision)>9223372036854775807n || typeof data.role !== "string" ||
        !/^[a-z][a-z0-9_]{2,39}$/.test(data.role)))
        return respond({error:"Некорректная роль или версия настроек."},400);
      if (op === "crm_role_rename" && (typeof data.name !== "string" || data.name.trim().length<2 || data.name.trim().length>80))
        return respond({error:"Введите название роли от 2 до 80 символов."},400);
      if (op === "crm_role_grant_set" && (typeof data.key !== "string" ||
        !Array.isArray(data.scopes) || !(data.scopes.length===0||(data.scopes.length===1&&data.scopes[0]==="all")) ||
        !Array.isArray(data.processes) || data.processes.length!==0))
        return respond({error:"Роли содержат только глобальные разрешения. Области заявок настраиваются в Canvas."},400);
      const rpcName = isRead ? "local_crm_role_admin_get" : op === "crm_role_rename" ? "local_crm_role_rename" : "local_crm_role_grant_set";
      const params = isRead ? {p_token:token} : op === "crm_role_rename" ?
        {p_token:token,p_expected_revision:revision,p_role:data.role,p_name:data.name} :
        {p_token:token,p_expected_revision:revision,p_role:data.role,p_key:data.key,p_scopes:data.scopes,p_processes:data.processes};
      const {data:result,error}=await admin.rpc(rpcName,params);
      if (error?.code === "PGRST202" || error?.code === "42883")
        return respond({error:"Администрирование ролей ещё не подключено.",code:"E1_NOT_AVAILABLE"},503);
      if (error?.code === "23505" && op === "crm_role_rename")
        return respond({error:"Роль с таким названием уже существует.",code:"ROLE_NAME_DUPLICATE"},422);
      if (error?.code === "40001")
        return respond({error:"Настройки изменились. Обновите данные.",code:"CONFIGURATION_CONFLICT"},409);
      return error ? safeRpcResponse(error) : respond({data:result});
    }
    if (op === "crm_role_create") {
      const revision = data.configuration_revision;
      if (typeof revision !== "string" || !/^(0|[1-9][0-9]{0,18})$/.test(revision) ||
        BigInt(revision)>9223372036854775807n || typeof data.name !== "string" ||
        data.name.trim().length<2 || data.name.trim().length>80)
        return respond({error:"Введите название роли от 2 до 80 символов."},400);
      const {data:result,error}=await admin.rpc("local_crm_role_create",{
        p_token:token,p_expected_revision:revision,p_name:data.name,
      });
      if (error?.code === "23505")
        return respond({error:"Роль с таким названием уже существует.",code:"ROLE_NAME_DUPLICATE"},422);
      if (error?.code === "PGRST202" || error?.code === "42883")
        return respond({error:"Создание ролей ещё не подключено.",code:"E1_NOT_AVAILABLE"},503);
      return error ? safeRpcResponse(error) : respond({data:result});
    }
    // Change only role access; published workflow topology and conditions stay immutable.
    if (op === "crm_process_editor_list") {
      const limit = data.limit;
      const offset = data.offset;
      if (!Number.isInteger(limit) || limit < 1 || limit > 100 ||
        !Number.isInteger(offset) || offset < 0 || offset > 1000000)
        return respond({error:"Некорректная страница процессов"},400);
      const {data:result,error}=await admin.rpc("local_crm_process_editor_list",{
        p_token:token,p_limit:limit,p_offset:offset,
      });
      if (error?.code === "PGRST202" || error?.code === "42883")
        return respond({error:"Конструктор процессов ещё не подключён",code:"E2_NOT_AVAILABLE"},503);
      return error ? safeRpcResponse(error) : respond({data:result});
    }
    if (op === "crm_process_editor_get" || op === "crm_process_draft_save" || op === "crm_process_publish") {
      const rpcName = op === "crm_process_editor_get" ? "local_crm_process_editor_get" :
        op === "crm_process_draft_save" ? "local_crm_process_draft_save" : "local_crm_publish_process";
      const revision = data.configuration_revision;
      const validRevision = typeof revision === "string" && /^(0|[1-9][0-9]{0,18})$/.test(revision) &&
        BigInt(revision) <= 9223372036854775807n;
      const nullableUuid = (v: unknown) => v === null || isUuid(v);
      if (op === "crm_process_editor_get" || op === "crm_process_publish") {
        if (!isUuid(data.version_id) || (op === "crm_process_publish" && !validRevision))
          return respond({error:"Некорректная версия процесса"},400);
      } else if (!validRevision || !nullableUuid(data.process_id) || !nullableUuid(data.version_id) ||
        (data.name !== null && typeof data.name !== "string") ||
        !data.graph || typeof data.graph !== "object" || Array.isArray(data.graph) ||
        JSON.stringify(data.graph).length > 524288) {
        return respond({error:"Некорректная конфигурация процесса"},400);
      }
      const params = op === "crm_process_editor_get" ? {p_token:token,p_version:data.version_id} :
        op === "crm_process_publish" ? {p_token:token,p_version:data.version_id,p_expected_revision:revision} :
        {p_token:token,p_expected_revision:revision,p_process:data.process_id,p_version:data.version_id,
          p_name:data.name,p_graph:data.graph};
      const {data:result,error}=await admin.rpc(rpcName,params);
      if (error?.code === "PGRST202" || error?.code === "42883")
        return respond({error:"Конструктор процессов ещё не подключён",code:"E2_NOT_AVAILABLE"},503);
      if (error?.code === "55000")
        return respond({error:"Версия процесса недоступна для изменения. Обновите редактор.",code:"PROCESS_VERSION_UNAVAILABLE"},409);
      if (error?.code === "22023" && error.message === "Invalid process graph")
        return respond({error:"Проверьте начальный и конечные этапы, а также достижимость всех этапов.",code:"INVALID_PROCESS_GRAPH"},422);
      if (error) return safeRpcResponse(error);
      // PostgreSQL bigint can exceed JS safe integer range; never expose the
      // numeric publish result as a revision. The editor must reload snapshot.
      return respond({data:op === "crm_process_publish" ? {published:true,reload_required:true} : result});
    }
    if (op === "e_task_summary") {
      if (!isUuid(data.task_id)) return respond({error:"Некорректная заявка"},400);
      const {data:summary,error}=await admin.rpc("local_e1_task_summary",{
        p_token:token,p_task:data.task_id,
      });
      if (error?.code === "PGRST202" || error?.code === "42883")
        return respond({error:"Новая модель доступа ещё не подключена",code:"E1_NOT_AVAILABLE"},503);
      return error ? safeRpcResponse(error) : respond({data:summary});
    }
    if (op==="stylist_library_list" || op==="stylist_library_attach" || op==="stylist_storage_list" || op==="stylist_storage_mkdir")
      return handleStylistLibrary(admin,token,op,data,respond);
    if (["board_list","board_create","board_requests","board_publish","board_add_request","board_move"].includes(op)) {
      const {data: result,error} = await admin.rpc("local_board_action", {p_token:token,p_action:op,p_data:data});
      if (error?.code === "P0001" && /^[А-ЯЁ]/u.test(error.message))
        return respond({error:error.message},400);
      if (error?.code === "23514" || error?.code === "23502")
        return respond({error:"Проверьте название воронки или заявки."},400);
      return error ? safeRpcResponse(error) : respond({data:result});
    }
    if (op === "product_list") {
      const { data: products, error } = await admin.rpc("local_catalog_product_list", { p_token: token });
      return error ? safeRpcResponse(error) : respond({ data: products });
    }
    if (op === "category_suggest") {
      const { data: categories, error } = await admin.rpc("local_category_suggestions", {
        p_token: token, p_query: data.query,
      });
      return error ? safeRpcResponse(error) : respond({ data: categories });
    }
    if (op === "product_delete") {
      const { error } = await admin.rpc("local_delete_product", { p_token: token, p_id: data.id, p_version: data.updated_at });
      if (error?.code === "23503") return respond({error:"Товар используется в заявке. Можно сделать его неактивным."},409);
      if (error?.code === "40001") return respond({error:"Товар изменён или удалён. Обновите список."},409);
      return error ? safeRpcResponse(error) : respond({data:true});
    }
    if (op === "product_create" || op === "product_update") {
      const { data: id, error } = await admin.rpc(op === "product_create" ? "local_create_product" : "local_update_product", {
        ...(op === "product_update" ? {p_id:data.id, p_version:data.updated_at, p_active:data.active} : {}),
        p_token: token, p_article: data.article, p_category: data.category, p_url: data.product_url,
      });
      if (error?.code === "23503") return respond({ error: "Выберите категорию из справочника." }, 400);
      if (error?.code === "40001") return respond({error:"Товар изменён или удалён. Обновите список."},409);
      if (error?.code === "23505") return respond({ error: "Товар с таким артикулом уже существует." }, 409);
      if (error?.code === "22023") return respond({ error: "Проверьте артикул, категорию и ссылку на товар." }, 400);
      if (error) return safeRpcResponse(error);
      return respond({ data: id });
    }
    if (op === "product_suggest") {
      const query:unknown=data.query;
      if (typeof query !== "string" || query.length > 100 ||
          Array.from(query).some(char=>{const code=char.charCodeAt(0);return code<=31||code===127;}))
        return respond({error:"Некорректный поисковый запрос"},400);
      const {data:products,error:catalogError}=await admin.rpc("local_product_suggestions",{
        p_token:token,p_query:query,
      });
      if(catalogError)return safeRpcResponse(catalogError);
      return respond({data:products??[]});
    }
    if (op === "account_security_list" || op === "account_security_unlock") {
      const { data: result, error } = await admin.rpc("local_account_security", {
        p_token: token,
        p_action: op === "account_security_list" ? "list" : "unlock",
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

    if (op === "change_password") {
      // The database authorizes and locks this mutation atomically. No role-name
      // shortcut and no separate stale permission preflight.
      if(typeof data.old_password!=="string"||data.old_password.length<1||data.old_password.length>256||
        typeof data.new_password!=="string"||data.new_password.length<10||data.new_password.length>256)
        return respond({error:"Проверьте текущий и новый пароль."},422);
      const {data:result,error}=await admin.rpc("local_gateway",{
        p_token:token,p_op:"change_password",p_data:{old_password:data.old_password,new_password:data.new_password},
      });
      if(error?.code==="40001")return respond({error:"Состояние аккаунта изменилось. Обновите профиль.",code:"CONFIGURATION_CONFLICT"},409);
      if(error?.code==="P0001")return respond({error:"Не удалось изменить пароль. Проверьте текущий пароль."},422);
      return error?safeRpcResponse(error):respond({data:result});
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
    // Canonical operations must have explicit handlers above. Never send an
    // unknown canonical name through the legacy SQL dispatcher.
    if(op.startsWith("crm_"))return respond({error:"Операция CRM не поддерживается текущей версией сервера.",code:"CRM_OPERATION_UNSUPPORTED"},404);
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
