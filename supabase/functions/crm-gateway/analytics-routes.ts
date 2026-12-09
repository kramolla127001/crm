import {respond} from "./http.ts";
import {isUuid} from "./uuid-validation.ts";
import {safeRpcResponse} from "./rpc-errors.ts";

type RpcError={code?:string;message?:string;details?:string};
export type AnalyticsRpc=(name:string,params:Record<string,unknown>)=>PromiseLike<{data:unknown;error:RpcError|null}>;
const operations=new Set(["crm_analytics_library_list","crm_analytics_audience_options","crm_analytics_library_save","crm_analytics_library_archive","crm_analytics_library_run","crm_analytics_library_drilldown","crm_reports_list","crm_report_save","crm_report_archive_set","crm_report_processes","crm_report_run","crm_report_drilldown","crm_analytics_catalog","crm_analytics_overview","crm_analytics_flow"]);

// Fixed analytics RPC mapping. SQL owns authorization; never take an actor,
// token, scope, SQL function name or permission from the request payload.
export async function handleAnalyticsRoute(op:unknown,payload:unknown,token:string,rpc:AnalyticsRpc):Promise<Response|null>{
 if(typeof op!=="string"||!operations.has(op))return null;
 if(!/^[0-9a-f]{64}$/i.test(token))return respond({error:"Необходим вход"},401);
 if(!payload||typeof payload!=="object"||Array.isArray(payload))return respond({error:"Некорректные параметры аналитики."},400);
 const data=payload as Record<string,unknown>;
    // E6 analytics library: explicit fixed endpoints and publication authorization in SQL.
    if (op === "crm_analytics_library_list" || op === "crm_analytics_audience_options" || op === "crm_analytics_library_save" || op === "crm_analytics_library_archive" || op === "crm_analytics_library_run" || op === "crm_analytics_library_drilldown") {
      const validRevision=(v:unknown)=>typeof v==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(v)&&BigInt(v)<=9223372036854775807n;
      const validKind=data.kind==="report"||data.kind==="dashboard";
      const object=(v:unknown,max:number)=>!!v&&typeof v==="object"&&!Array.isArray(v)&&JSON.stringify(v).length<=max;
      if ((op==="crm_analytics_library_list"&&data.after!==null&&!isUuid(data.after))||
          (op==="crm_analytics_audience_options"&&!validKind)||
          (op==="crm_analytics_library_save"&&(!validKind||typeof data.name!=="string"||data.name.length>120||!object(data.definition,65536)||!object(data.audience,16384)||!((data.id===null&&data.revision===null)||(isUuid(data.id)&&validRevision(data.revision)))))||
          (op==="crm_analytics_library_archive"&&(!isUuid(data.id)||!validRevision(data.revision)||typeof data.archived!=="boolean"))||
          (op==="crm_analytics_library_drilldown"&&(typeof data.from!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(data.from)||typeof data.until!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(data.until)||typeof data.timezone!=="string"||data.timezone.length>128||typeof data.metric!=="string"||data.metric.length>64||!object(data.bucket,1024)||(data.after!==null&&!isUuid(data.after)&&!validRevision(data.after))))||
          ((op==="crm_analytics_library_run"||op==="crm_analytics_library_drilldown")&&(!isUuid(data.id)||!validRevision(data.revision)||(data.filters!==undefined&&!object(data.filters,1024))||(data.tile!==null&&(typeof data.tile!=="string"||!/^[A-Za-z0-9_-]{1,64}$/.test(data.tile))))))
        return respond({error:"Некорректная конфигурация библиотеки аналитики."},400);
      const rpcName=op==="crm_analytics_library_list"?"local_crm_analytics_library_list":op==="crm_analytics_audience_options"?"local_crm_analytics_audience_options":op==="crm_analytics_library_save"?"local_crm_analytics_library_save":op==="crm_analytics_library_archive"?"local_crm_analytics_library_archive":op==="crm_analytics_library_drilldown"?"local_crm_analytics_library_drilldown":"local_crm_analytics_library_run";
      const params=op==="crm_analytics_library_list"?{p_token:token,p_after:data.after}:op==="crm_analytics_audience_options"?{p_token:token,p_kind:data.kind}:
       op==="crm_analytics_library_save"?{p_token:token,p_id:data.id,p_revision:data.revision,p_kind:data.kind,p_name:data.name,p_definition:data.definition,p_audience:data.audience}:
       op==="crm_analytics_library_archive"?{p_token:token,p_id:data.id,p_revision:data.revision,p_archived:data.archived}:op==="crm_analytics_library_drilldown"?{p_token:token,p_id:data.id,p_revision:data.revision,p_tile:data.tile,p_filters:data.filters??null,p_from:data.from,p_until:data.until,p_zone:data.timezone,p_metric:data.metric,p_bucket:data.bucket,p_after:data.after}:{p_token:token,p_id:data.id,p_revision:data.revision,p_tile:data.tile,...(data.filters===undefined?{}:{p_filters:data.filters})};
      const {data:result,error}=await rpc(rpcName,params);
      if(error?.code==="PGRST202"||error?.code==="42883"||error?.code==="55000")return respond({error:"Библиотека аналитики ещё не подключена полностью.",code:"E6_NOT_AVAILABLE"},503);
      if(error?.code==="40001"||error?.code==="23505")return respond({error:"Конфигурация изменилась или название уже используется. Обновите список.",code:"REPORT_CONFLICT"},409);
      if(error?.code==="22023"||error?.code==="22008"||error?.code==="22007")return respond({error:"Проверьте параметры, аудиторию или лимит библиотеки.",code:"REPORT_INVALID"},422);
      return error?safeRpcResponse(error):respond({data:result});
    }
    // E6 personal report definitions; fixed RPC mapping, server owns actor/scope.
    if (op === "crm_reports_list" || op === "crm_report_save" || op === "crm_report_archive_set" || op === "crm_report_processes" || op === "crm_report_run" || op === "crm_report_drilldown") {
      const revision=data.revision;
      const validRevision=(v:unknown)=>typeof v==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(v)&&BigInt(v)<=9223372036854775807n;
      const validConfig=!!data.config&&typeof data.config==="object"&&!Array.isArray(data.config)&&JSON.stringify(data.config).length<=8192;
      if ((op==="crm_report_run"&&!validConfig)||
          (op==="crm_report_drilldown"&&(!validConfig||typeof data.timezone!=="string"||data.timezone.length>128||typeof data.metric!=="string"||data.metric.length>64||!data.bucket||typeof data.bucket!=="object"||Array.isArray(data.bucket)||JSON.stringify(data.bucket).length>1024||(data.after!==null&&!isUuid(data.after)&&!validRevision(data.after))))||
          (op==="crm_report_save"&&(!validConfig||typeof data.name!=="string"||data.name.length>120||!((data.report_id===null&&revision===null)||(isUuid(data.report_id)&&validRevision(revision)))))||
          (op==="crm_report_archive_set"&&(!isUuid(data.report_id)||!validRevision(revision)||typeof data.archived!=="boolean"))||
          (op==="crm_report_processes"&&data.after!==null&&!isUuid(data.after)))
        return respond({error:"Некорректная конфигурация отчёта."},400);
      const rpcName=op==="crm_reports_list"?"local_crm_reports_list":op==="crm_report_save"?"local_crm_report_save":op==="crm_report_archive_set"?"local_crm_report_archive_set":op==="crm_report_processes"?"local_crm_report_processes":op==="crm_report_drilldown"?"local_crm_report_drilldown":"local_crm_report_run";
      const params=op==="crm_report_save"?{p_token:token,p_report:data.report_id,p_revision:revision,p_name:data.name,p_config:data.config}:
        op==="crm_report_archive_set"?{p_token:token,p_report:data.report_id,p_revision:revision,p_archived:data.archived}:
        op==="crm_report_processes"?{p_token:token,p_after:data.after}:op==="crm_report_run"?{p_token:token,p_config:data.config}:op==="crm_report_drilldown"?{p_token:token,p_config:data.config,p_zone:data.timezone,p_metric:data.metric,p_bucket:data.bucket,p_after:data.after}:{p_token:token};
      const {data:result,error}=await rpc(rpcName,params);
      if(error?.code==="PGRST202"||error?.code==="42883"||error?.code==="55000")return respond({error:"Конструктор отчётов ещё не подключён полностью.",code:"E6_NOT_AVAILABLE"},503);
      if(error?.code==="40001"||error?.code==="23505")return respond({error:"Отчёт изменился или название уже используется. Обновите список.",code:"REPORT_CONFLICT"},409);
      if(error?.code==="22023"||error?.code==="22008"||error?.code==="22007")return respond({error:"Проверьте параметры, период или лимит отчётов.",code:"REPORT_INVALID"},422);
      return error?safeRpcResponse(error):respond({data:result});
    }
    if (op === "crm_analytics_catalog" || op === "crm_analytics_overview" || op === "crm_analytics_flow") {
      const validDate=(v:unknown)=>typeof v==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(v);
      if(op!=="crm_analytics_catalog"&&(!validDate(data.from)||!validDate(data.until)||(data.process_id!==null&&!isUuid(data.process_id))))
        return respond({error:"Некорректный период или процесс."},400);
      const {data:result,error}=await rpc(op==="crm_analytics_catalog"?"local_crm_analytics_catalog":op==="crm_analytics_flow"?"local_crm_analytics_flow":"local_crm_analytics_overview",
        op==="crm_analytics_catalog"?{p_token:token}:{p_token:token,p_from:data.from,p_until:data.until,p_process:data.process_id});
      if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Универсальная аналитика ещё не подключена.",code:"E6_NOT_AVAILABLE"},503);
      if(error?.code==="22023"||error?.code==="22008"||error?.code==="22007")return respond({error:"Уточните период или выберите меньше этапов."},422);
      return error?safeRpcResponse(error):respond({data:result});
    }
 // A recognized operation must never fall back to the legacy router.
 return respond({error:"Неизвестная операция аналитики."},400);
}
