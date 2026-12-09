import { createFileRoute, redirect } from "@tanstack/react-router";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { PageHeader, LoadingState, ErrorState } from "@/components/common";
import { BoardEditor } from "@/components/boards/board-editor";
import { useMe } from "@/hooks/use-auth";
import { gateway } from "@/lib/local-client";
import { colors,listBoards,listRequests,type Board } from "@/lib/api/boards";
import { toast } from "@/lib/toast";

export const Route=createFileRoute("/_app/boards")({beforeLoad:()=>{throw redirect({to:"/canonical-boards",replace:true});},component:BoardsPage});
function BoardsPage(){
  const me=useMe();
  return me.role==="superuser"?<Workspace/>:<p>Доступ к пилотным доскам есть у суперпользователя.</p>;
}
function Workspace(){
  const cache=useQueryClient();
  const boards=useQuery({queryKey:["boards"],queryFn:listBoards});
  const [selected,select]=useState("");
  const [editing,setEditing]=useState(false);
  const [adding,setAdding]=useState(false);
  const [name,setName]=useState("");
  const [title,setTitle]=useState("");
  const [busy,setBusy]=useState(false);
  const board=boards.data?.find(b=>b.id===selected)??boards.data?.[0];
  const requests=useQuery({queryKey:["board-requests",board?.id],enabled:!!board,queryFn:()=>listRequests(board!.id)});
  async function run(work:()=>Promise<void>){
    if(busy)return;
    setBusy(true);
    try { await work(); }
    catch(error){toast.error(error instanceof Error?error.message:"Не удалось сохранить изменения");}
    finally {setBusy(false);}
  }
  const reload=()=>cache.invalidateQueries({queryKey:["boards"]});
  const reloadRequests=()=>cache.invalidateQueries({queryKey:["board-requests",board?.id]});
  if(boards.isPending)return <LoadingState/>;
  if(boards.error)return <ErrorState error={boards.error} onRetry={()=>boards.refetch()}/>;
  return <div className="space-y-5">
    <PageHeader title="Воронки и доски" actions={<Button disabled={busy||editing} onClick={()=>setAdding(!adding)}>{adding?"Отмена":"Создать воронку"}</Button>}/>
    {adding&&<form className="flex max-w-xl gap-2" onSubmit={e=>{e.preventDefault();void run(async()=>{
      const next=await gateway<Board>("board_create",{name:name.trim()});
      await reload();select(next.id);setAdding(false);setName("");setTitle("");
    });}}><Input aria-label="Название новой воронки" placeholder="Название воронки" required maxLength={100} value={name} onChange={e=>setName(e.target.value)}/>
      <Button disabled={busy||!name.trim()}>Создать</Button></form>}
    {board&&<>
      <div className="flex flex-wrap items-center gap-3">
        <select aria-label="Воронка" disabled={busy||editing} className="rounded-md border bg-card px-3 py-2" value={board.id}
          onChange={e=>{select(e.target.value);setTitle("");}}>
          {boards.data?.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select>
        {!editing&&<Button variant="outline" disabled={adding||busy} onClick={()=>setEditing(true)}>Настроить этапы</Button>}
      </div>
      {editing?<BoardEditor key={board.id} board={board} busy={busy} cancel={()=>setEditing(false)} publish={(name,stages,revision)=>run(async()=>{
        await gateway("board_publish",{board_id:board.id,name,stages,revision});
        await reload();setEditing(false);toast.success("Настройки опубликованы");
      })}/>:<>
        <form className="flex max-w-xl gap-2" onSubmit={e=>{e.preventDefault();void run(async()=>{
          await gateway("board_add_request",{board_id:board.id,title:title.trim()});setTitle("");await reloadRequests();
        });}}><Input required maxLength={200} aria-label="Название заявки" placeholder="Название заявки" value={title} onChange={e=>setTitle(e.target.value)}/>
          <Button disabled={busy||!title.trim()}>Добавить заявку</Button></form>
        {requests.isPending?<LoadingState/>:requests.error?<ErrorState error={requests.error} onRetry={()=>requests.refetch()}/>:<div className="flex items-start gap-3 overflow-x-auto pb-3">
          {board.stages.map(stage=>{
            const rows=requests.data.filter(r=>r.stage_id===stage.id);
            return <section key={stage.id} className="w-64 shrink-0 space-y-3 rounded-lg border border-t-4 bg-column p-3" style={{borderTopColor:colors[stage.color].value}}>
              <h2 className="flex items-center justify-between gap-2 font-semibold">{stage.name}<span className="text-sm text-muted-foreground">{rows.length}</span></h2>
              {rows.map(r=><article key={r.id} className="space-y-3 rounded-md border bg-card p-3">
                <p className="break-words text-sm font-medium">{r.title}</p>
                {stage.next.length>0&&<select aria-label={`Перевести заявку «${r.title}»`} value="" disabled={busy} className="w-full rounded-md border bg-background p-1.5 text-sm"
                  onChange={e=>{const dest=e.target.value;void run(async()=>{
                    try {await gateway("board_move",{board_id:board.id,id:r.id,version:r.version,stage_id:dest});}
                    finally {await reloadRequests();}
                  });}}><option value="" disabled>Перевести на этап…</option>
                  {board.stages.filter(s=>stage.next.includes(s.id)).map(s=><option key={s.id} value={s.id}>{s.name}</option>)}</select>}
              </article>)}
            </section>;
          })}
        </div>}
      </>}
    </>}
  </div>;
}
