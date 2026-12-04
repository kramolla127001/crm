import { useEffect, useRef, useState, type FormEvent } from "react";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";

export const MAX_TESTING_NOTES_LENGTH = 5000;

/** Text for the testing stage, persisted independently from screenshot uploads. */
export function TaskTestingNotes({
 notes, canEdit, busy=false, onSave,
}:{
 notes:string;
 canEdit:boolean;
 busy?:boolean;
 onSave:(notes:string)=>Promise<void>;
}) {
 const [draft,setDraft]=useState(notes);
 const [saving,setSaving]=useState(false);
 const lastSynced=useRef(notes);
 useEffect(()=>{
  // Refresh from the server without erasing a draft the user is currently editing.
  setDraft(current=>current===lastSynced.current?notes:current);
  lastSynced.current=notes;
 },[notes]);

 if(!canEdit&&!notes.trim())return null;
 const cleaned=draft.trim();
 const changed=cleaned!==notes.trim();
 const disabled=busy||saving;
 const submit=async(event:FormEvent<HTMLFormElement>)=>{
  event.preventDefault();
  if(!changed||disabled||cleaned.length>MAX_TESTING_NOTES_LENGTH)return;
  setSaving(true);
  try {
   await onSave(cleaned);
  } catch {
   // The task mutation shows the server error; preserve the unsaved draft.
  } finally {
   setSaving(false);
  }
 };

 return <section aria-label="Текст тестирования" className="rounded-xl border border-border/80 bg-card/80 p-4">
  <h3 className="text-sm font-semibold">Текст тестирования</h3>
  {canEdit
   ? <form onSubmit={event=>{void submit(event)}} className="mt-3 space-y-3">
     <Textarea aria-label="Текст тестирования"
      value={draft} onChange={event=>setDraft(event.target.value)}
      placeholder="Добавьте результаты тестирования, наблюдения или комментарий к скриншотам…"
      rows={4} maxLength={MAX_TESTING_NOTES_LENGTH}
      disabled={disabled}/>
     <div className="flex flex-wrap items-center justify-between gap-2">
      <p className="text-xs text-muted-foreground">
       {draft.length}/{MAX_TESTING_NOTES_LENGTH} символов
      </p>
      <Button type="submit" size="sm" disabled={!changed||disabled}>
       {saving?"Сохраняем…":"Сохранить текст"}
      </Button>
     </div>
    </form>
   : <p className="mt-2 whitespace-pre-wrap break-words text-sm text-foreground">{notes}</p>}
 </section>;
}
