import { useEffect, useRef, useState } from "react";
import { Ellipsis, Flag, FlagOff, Loader2, Trash2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import {
 DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import {
 AlertDialog, AlertDialogCancel, AlertDialogContent, AlertDialogDescription,
 AlertDialogFooter, AlertDialogHeader, AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { CommandDialog } from "@/components/tasks/detail/command-dialog";
import { hasPermission } from "@/lib/permissions";
import { toast } from "@/lib/toast";
import { taskErrorMessage } from "@/lib/task-errors";
import type { Profile, Task } from "@/lib/types";

/** Action menu stays outside the task Link; no accidental opening or dragging. */
export function TaskCardMenu({
 task, me, disabled = false, deleting = false, onDelete, onFlag, onConfirmOpenChange,
}: {
 task: Task;
 me: Profile;
 disabled?: boolean;
 deleting?: boolean;
 onDelete: (task: Task) => Promise<void>;
 /** A non-empty reason sets the marker; null removes it. */
 onFlag?: ((task: Task, reason: string | null) => Promise<void>) | undefined;
 /** Lock Kanban while a modal is open or a marker is being removed. */
 onConfirmOpenChange?: (open: boolean) => void;
}) {
 const [confirmOpen, setConfirmOpen] = useState(false);
 const [flagOpen, setFlagOpen] = useState(false);
 const [busy, setBusy] = useState(false);
 const canDelete = hasPermission(me, "tasks.delete");
 const canFlag = !!onFlag && hasPermission(me, "tasks.flag");
 const notifyRef = useRef(onConfirmOpenChange);
 const lockedRef = useRef(false);
 notifyRef.current = onConfirmOpenChange;
 const notifyLock = (open: boolean) => {
  lockedRef.current = open;
  onConfirmOpenChange?.(open);
 };
 const updateConfirmOpen = (open:boolean) => {
  setConfirmOpen(open);
  notifyLock(open);
 };
 const updateFlagOpen = (open:boolean) => {
  setFlagOpen(open);
  notifyLock(open);
 };
 // Only this menu may release its lock. A different card unmounting must not
 // unlock Kanban while another card's confirmation is visible.
 useEffect(()=>()=>{if(lockedRef.current)notifyRef.current?.(false);},[]);

 const confirmDelete = async () => {
  if(!canDelete || busy || deleting)return;
  setBusy(true);
  try {
   await onDelete(task);
   updateConfirmOpen(false);
  } catch {
   // The parent handles API errors. Keep this confirmation available to retry.
  } finally {
   setBusy(false);
  }
 };

 const removeFlag = async () => {
  if(!canFlag || !task.is_flagged || busy || !onFlag)return;
  setBusy(true);
  notifyLock(true);
  try {
   await onFlag(task,null);
  } catch(error) {
   toast.error(taskErrorMessage(task.number,
    error instanceof Error ? error.message : "Не удалось снять отметку"));
  } finally {
   notifyLock(false);
   setBusy(false);
  }
 };

 return <>
  <DropdownMenu>
   <DropdownMenuTrigger asChild>
    <button type="button" draggable={false}
     disabled={disabled || busy}
     aria-label={"Действия с заявкой №" + task.number}
     title="Действия с заявкой"
     className="flex size-7 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
     onDragStart={event=>{event.preventDefault();event.stopPropagation();}}>
     <Ellipsis className="size-4" aria-hidden="true"/>
    </button>
   </DropdownMenuTrigger>
   <DropdownMenuContent side="right" align="start" sideOffset={8}
    collisionPadding={8} className="min-w-44">
    {canFlag && (
     <DropdownMenuItem disabled={disabled || busy}
      onSelect={()=>{if(task.is_flagged)void removeFlag();else updateFlagOpen(true);}}>
      {task.is_flagged
       ? <FlagOff className="size-4" aria-hidden="true"/>
       : <Flag className="size-4" aria-hidden="true"/>}
      {task.is_flagged ? "Снять отметку" : "Отметить задачу"}
     </DropdownMenuItem>
    )}
    <DropdownMenuItem disabled={!canDelete || disabled}
     onSelect={()=>updateConfirmOpen(true)}
     className="text-destructive focus:text-destructive">
     <Trash2 className="size-4" aria-hidden="true"/>
     Удалить заявку
    </DropdownMenuItem>
   </DropdownMenuContent>
  </DropdownMenu>

  {canFlag && <CommandDialog open={flagOpen} onOpenChange={updateFlagOpen}
   title={"Отметить задачу №" + task.number}

   taskNumber={task.number} submitLabel="Отметить задачу"
   fields={[{
    name:"reason",label:"Причина отметки",type:"textarea",required:true,
    placeholder:"Напишите, почему необходимо отметить задачу…",
    hint:"До 500 символов",
   }]}
   onSubmit={async values=>{
    const reason=String(values["reason"]??"").trim();
    if(!reason || reason.length>500)
     throw new Error("Причина отметки должна содержать от 1 до 500 символов");
    if(!canFlag || !onFlag)throw new Error("Нет прав на отметку заявки");
    await onFlag(task,reason);
   }}/>}
  <AlertDialog open={confirmOpen} onOpenChange={open=>{if(!busy&&!deleting)updateConfirmOpen(open);}}>
   <AlertDialogContent>
    <AlertDialogHeader>
     <AlertDialogTitle>Удалить заявку №{task.number} навсегда?</AlertDialogTitle>
     <AlertDialogDescription>
      Заявка будет удалена безвозвратно вместе с фотографиями, их версиями, комментариями, проверками и историей.
Отменить действие нельзя.
     </AlertDialogDescription>
    </AlertDialogHeader>
    <AlertDialogFooter>
     <AlertDialogCancel disabled={busy||deleting}>Отмена</AlertDialogCancel>
     <Button type="button" variant="destructive" disabled={busy||deleting||!canDelete}
      onClick={()=>{void confirmDelete();}}>
      {(busy||deleting)&&<Loader2 className="size-4 animate-spin" aria-hidden="true"/>}
      Удалить навсегда
     </Button>
    </AlertDialogFooter>
   </AlertDialogContent>
  </AlertDialog>
 </>;
}
