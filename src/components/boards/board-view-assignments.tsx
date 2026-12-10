import {useRef,useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {getBoardViewAssignments,setBoardViewAssignment,type BoardViewAssignment,type BoardAssignmentTarget} from "@/lib/api/canonical-boards";
type Scope="employee"|"team"|"role";
export function BoardViewAssignments({userId,boardId,disabled}:{userId:string;boardId:string;disabled:boolean}){
 const query=useQuery({queryKey:["canonical-board-view-assignments",userId,boardId],queryFn:()=>getBoardViewAssignments(boardId),retry:false,staleTime:0,gcTime:0});
 const [scope,setScope]=useState<Scope>("employee");
 const [target,setTarget]=useState("");
 const [view,setView]=useState("");
 const [priority,setPriority]=useState("100");
 const [busy,setBusy]=useState(false);
 const [uncertain,setUncertain]=useState(false);
 const [message,setMessage]=useState("");
 const running=useRef(false);
 const data=query.data;
 const locked=disabled||busy||uncertain||query.isFetching||query.isError||!data;
 const options=scope==="employee"?data?.employees:scope==="team"?data?.teams:data?.roles;
 const targetOf=(s:Scope,id:string):BoardAssignmentTarget=>({employee_id:s==="employee"?id:null,team_id:s==="team"?id:null,role_slug:s==="role"?id:null});
 function edit(row:BoardViewAssignment){setScope(row.employee_id?"employee":row.team_id?"team":"role");setTarget(row.employee_id??row.team_id??row.role_slug??"");setView(row.view_id);setPriority(String(row.priority));}
 async function save(row?:BoardViewAssignment){
  if(locked||running.current||!data)return;
  const n=Number(priority);
  if(!row&&(!options?.some(x=>x.id===target)||!data.views.some(x=>x.id===view)||!priority.trim()||!Number.isInteger(n)||n<0||n>10000))return;
  if(row&&!window.confirm("Удалить назначение? Представление и заявки сохранятся."))return;
  running.current=true;setBusy(true);setMessage("");
  try{
   const recipient=row?{employee_id:row.employee_id,team_id:row.team_id,role_slug:row.role_slug}:targetOf(scope,target);
   await setBoardViewAssignment(boardId,{...recipient,configuration_revision:data.configuration_revision,view_id:row?null:view,priority:row?row.priority:n});
   const result=await query.refetch();if(result.isError)throw result.error;
   setMessage(row?"Назначение удалено.":"Назначение сохранено.");
  }catch(e){setUncertain(true);setMessage(e instanceof Error?e.message:"Не удалось сохранить назначение.");}
  finally{running.current=false;setBusy(false);}
 }
 return <details className="rounded-md border p-3"><summary className="cursor-pointer font-medium">Назначения представлений</summary>
 <p className="my-2 text-sm text-muted-foreground">Личный вид имеет приоритет над назначениями сотруднику, команде и роли. Меньшее число приоритета выигрывает среди команд. Назначение не предоставляет доступ к доске.</p>
 {query.isError&&<p role="alert" className="text-sm text-destructive">Не удалось загрузить назначения.</p>}
 {query.isPending&&<p>Загрузка назначений...</p>}
 <fieldset disabled={locked} className="flex flex-wrap items-end gap-2">
 <label className="text-sm">Получатель<select className="block rounded border bg-background p-2" value={scope} onChange={e=>{setScope(e.target.value as Scope);setTarget("");}}><option value="employee">Сотрудник</option><option value="team">Команда</option><option value="role">Роль</option></select></label>
 <label className="text-sm">Кому<select className="block rounded border bg-background p-2" value={target} onChange={e=>setTarget(e.target.value)}><option value="">Выберите</option>{options?.map(x=><option key={x.id} value={x.id}>{x.name}</option>)}</select></label>
 <label className="text-sm">Представление<select className="block rounded border bg-background p-2" value={view} onChange={e=>setView(e.target.value)}><option value="">Выберите</option>{data?.views.map(x=><option key={x.id} value={x.id}>{x.name}</option>)}</select></label>
 <label className="text-sm">Приоритет<input className="block w-24 rounded border bg-background p-2" type="number" min={0} max={10000} step={1} value={priority} onChange={e=>setPriority(e.target.value)}/></label>
 <Button type="button" disabled={locked||!target||!view||!priority.trim()||!Number.isInteger(Number(priority))||Number(priority)<0||Number(priority)>10000} onClick={()=>void save()}>Сохранить назначение</Button>
 </fieldset>
 {data?.items.map(row=>{const list=row.employee_id?data.employees:row.team_id?data.teams:data.roles;const id=row.employee_id??row.team_id??row.role_slug;return <div key={row.id} className="mt-2 flex flex-wrap items-center gap-2 rounded border p-2 text-sm"><span className="flex-1">{row.employee_id?"Сотрудник":row.team_id?"Команда":"Роль"}: {list.find(x=>x.id===id)?.name??id} — {data.views.find(x=>x.id===row.view_id)?.name??"Архивное представление"} · {row.priority}</span><Button type="button" size="sm" variant="outline" disabled={locked} onClick={()=>edit(row)}>Изменить</Button><Button type="button" size="sm" variant="outline" disabled={locked} onClick={()=>void save(row)}>Удалить</Button></div>})}
 {message&&<p role="status" className="my-2 text-sm">{message}</p>}
 <Button type="button" variant="outline" size="sm" disabled={disabled||busy} onClick={()=>void query.refetch().then(r=>{if(r.isSuccess){setUncertain(false);setMessage("");}})}>Обновить назначения</Button>
 </details>;
}
