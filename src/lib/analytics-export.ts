import type {ReportConfig,ReportMetric,ReportResult} from "./api/analytics-reports";

// Fixed schema, long-format records. Only selected, projected aggregate measures.
// Decimal strings stay strings; absent measurements remain distinct from zero.
const dimensions=["day","process_id","process_name","version_id","version_no","stage_id","stage_name","terminal","group_id","group_name","department_name","time_mode","board_id","column_id","configuration_from"] as const;
const fields:Record<ReportMetric,readonly string[]>={
 created:["value"],open_now:["value"],terminal_now:["value"],transitions:["value"],terminal_entries:["value"],
 created_by_day:["count"],stage_distribution:["count"],by_process:["created","open_now","terminal_now"],by_department:["created","open_now","terminal_now"],by_team:["created","open_now","terminal_now"],
 outcomes:["success","failure","cancelled","other","unclassified"],
 duration_by_mode:["terminals","lead_measured","cycle_measured","lead_mean_seconds","lead_median_seconds","cycle_mean_seconds","cycle_median_seconds"],
 stage_visits:["visits","measured_visits","total_seconds","mean_seconds","median_seconds"],process_sla:["measured","breached"],stage_sla:["measured","breached"]
};
export type ExportSource={config:ReportConfig;result:ReportResult};
export type ExportFormat="csv"|"xlsx";
export type ExportCell=string|null;
export const exportHeaders=["mode","from_inclusive","until_exclusive","timezone","calculated_at","filter_process_id","excluded_incomplete_requests","metric",...dimensions,"group_unassigned","measure","value","measurement_missing"] as const;
const MAX_ROWS=10000,MAX_BYTES=16*1024*1024;
function scalar(v:unknown):ExportCell{
 if(v===null||v===undefined)return null;
 if(typeof v==="string")return v;
 if(typeof v==="boolean")return String(v);
 if(typeof v==="number"&&Number.isSafeInteger(v))return String(v);
 throw new Error("Некорректное значение отчёта.");
}
export function reportExportRows({config,result}:ExportSource):ExportCell[][]{
 if(!Array.isArray(config.metrics)||config.metrics.length===0||config.metrics.length>15||new Set(config.metrics).size!==config.metrics.length)throw Error("Некорректный состав отчёта.");
 const rows:ExportCell[][]=[[...exportHeaders]];
 const prefix=[config.mode,result.from,result.until,result.timezone,result.as_of,config.process_id,result.excluded_incomplete_requests];
 function add(metric:ReportMetric,row:Record<string,unknown>,measure:string,value:unknown){
  if(rows.length>=MAX_ROWS)throw Error("Сузьте параметры отчёта перед экспортом.");
  const v=scalar(value);
  // Only numeric aggregate values, never arbitrary text or unexpected properties.
  if(v!==null&&!/^(?:0|[1-9]\d*)(?:\.\d+)?$/.test(v))throw Error("Некорректный показатель отчёта.");
  rows.push([...prefix,metric,...dimensions.map(d=>scalar(row[d])),metric.startsWith("by_")?String(row["group_id"]===null):null,measure,v,String(v===null)]);
 }
 for(const metric of config.metrics){
  if(!Object.hasOwn(fields,metric))throw Error("Неизвестный показатель.");
  const value=result.metrics[metric],keys=fields[metric];
  if(typeof value==="string"&&keys[0]==="value"){add(metric,{},"value",value);continue;}
  if(metric==="outcomes"&&value&&typeof value==="object"&&!Array.isArray(value)){
   for(const k of keys){if(!Object.hasOwn(value,k))throw Error("Неполный результат.");add(metric,{},k,value[k]);}continue;
  }
  if(!Array.isArray(value)||keys[0]==="value")throw Error("Неполный результат отчёта.");
  // Keep a selected empty metric explicitly represented, without inventing a zero.
  if(value.length===0){add(metric,{},"no_rows",null);continue;}
  for(const row of value){for(const k of keys){if(!Object.hasOwn(row,k))throw Error("Неполный результат.");add(metric,row,k,row[k]);}}
 }
 return rows;
}
// Protect text starting with formula syntax, including invisible/space prefixes.
// CSV imports can still coerce numbers; XLSX explicitly stores text for exactness.
export function csvCell(value:ExportCell):string{
 let s=value??"";
 const first=s.charCodeAt(0);
 let prefix=0;
 for(const ch of s){
  const c=ch.charCodeAt(0);
  if(!(/\s/u.test(ch)||c<32||(c>=127&&c<=159)||(c>=0x200b&&c<=0x200f)||(c>=0x202a&&c<=0x202e)||(c>=0x2060&&c<=0x206f)||c===0xfeff))break;
  prefix+=ch.length;
 }
 const next=s.charAt(prefix);
 if((next!==""&&"=+-@＝＋－＠".includes(next))||first===9||first===10||first===13)s="'"+s;
 return '"'+s.replaceAll('"','""')+'"';
}
const encoder=new TextEncoder();
function bounded(bytes:Uint8Array):Uint8Array{
 if(bytes.byteLength>MAX_BYTES)throw Error("Файл слишком большой. Сузьте параметры отчёта.");
 return bytes;
}
export function exportCsv(rows:ExportCell[][]):Uint8Array{
 return bounded(encoder.encode("\ufeff"+rows.map(row=>row.map(csvCell).join(",")).join("\r\n")+"\r\n"));
}
// Minimal, dependency-free OOXML package. All cells are inline strings, no
// formulas, links, macros or external relationships. Uncompressed ZIP entries
// avoid dependency changes and are bounded by the export byte limit.
function xmlText(value:string):string{
 // Replace characters forbidden by XML 1.0; preserve literal OOXML escape tokens.
 return value.replace(/_x[0-9a-f]{4}_/gi,m=>"_x005F_"+m.slice(1))
  .split("").map(ch=>{const c=ch.charCodeAt(0);return c<=8||c===11||c===12||(c>=14&&c<=31)||c===0xfffe||c===0xffff?"\ufffd":ch;}).join("")
  .replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/\r/g,"&#13;");
}
const xml='<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
function colName(n:number){let s="";for(n++;n;n=Math.floor((n-1)/26))s=String.fromCharCode(65+(n-1)%26)+s;return s;}
function crc32(bytes:Uint8Array){let c=0xffffffff;for(const b of bytes){c^=b;for(let i=0;i<8;i++)c=(c>>>1)^((c&1)?0xedb88320:0);}return (c^0xffffffff)>>>0;}
function zipStored(files:Record<string,string>):Uint8Array{
 const chunks:Uint8Array[]=[],central:Uint8Array[]=[];let offset=0,centralSize=0;
 for(const [name,content] of Object.entries(files)){
  const n=encoder.encode(name),data=bounded(encoder.encode(content)),crc=crc32(data);
  const local=new Uint8Array(30+n.length),l=new DataView(local.buffer);
  l.setUint32(0,0x04034b50,true);l.setUint16(4,20,true);l.setUint16(12,33,true);l.setUint32(14,crc,true);l.setUint32(18,data.length,true);l.setUint32(22,data.length,true);l.setUint16(26,n.length,true);local.set(n,30);
  const dir=new Uint8Array(46+n.length),d=new DataView(dir.buffer);
  d.setUint32(0,0x02014b50,true);d.setUint16(4,20,true);d.setUint16(6,20,true);d.setUint16(14,33,true);d.setUint32(16,crc,true);d.setUint32(20,data.length,true);d.setUint32(24,data.length,true);d.setUint16(28,n.length,true);d.setUint32(42,offset,true);dir.set(n,46);
  chunks.push(local,data);central.push(dir);offset+=local.length+data.length;centralSize+=dir.length;
  if(offset+centralSize+22>MAX_BYTES)throw Error("Файл слишком большой. Сузьте параметры отчёта.");
 }
 const end=new Uint8Array(22),e=new DataView(end.buffer);e.setUint32(0,0x06054b50,true);e.setUint16(8,central.length,true);e.setUint16(10,central.length,true);e.setUint32(12,centralSize,true);e.setUint32(16,offset,true);
 const result=new Uint8Array(offset+centralSize+22);let p=0;for(const c of [...chunks,...central,end]){result.set(c,p);p+=c.length;}return result;
}
export function exportXlsx(rows:ExportCell[][]):Uint8Array{
 const sheet=xml+'<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'+
 rows.map((row,i)=>'<row r="'+(i+1)+'">'+row.map((v,j)=>v===null?"":'<c r="'+colName(j)+(i+1)+'" t="inlineStr"><is><t xml:space="preserve">'+xmlText(v)+'</t></is></c>').join("")+'</row>').join("")+
 '</sheetData></worksheet>';
 return zipStored({
 "[Content_Types].xml":xml+'<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
 "_rels/.rels":xml+'<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
 "xl/workbook.xml":xml+'<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Report" sheetId="1" r:id="rId1"/></sheets></workbook>',
 "xl/_rels/workbook.xml.rels":xml+'<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
 "xl/worksheets/sheet1.xml":sheet
 });
}
export function downloadReport(source:ExportSource,format:ExportFormat){
 const rows=reportExportRows(source),bytes=format==="csv"?exportCsv(rows):exportXlsx(rows);
 const blob=new Blob([new Uint8Array(bytes)],{type:format==="csv"?"text/csv;charset=utf-8":"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"});
 const url=URL.createObjectURL(blob),a=document.createElement("a");
 a.href=url;a.download="crm-report-"+source.result.from+"-"+source.result.until+"."+format;
 try{document.body.appendChild(a);a.click();}finally{a.remove();window.setTimeout(()=>URL.revokeObjectURL(url),1000);}
}
