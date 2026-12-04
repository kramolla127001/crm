import type { ReactNode } from "react";
import { PanelRightClose, PanelRightOpen, X } from "lucide-react";
import { Dialog, DialogClose, DialogContent, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { TaskModalLayout } from "./task-modal-layout";

// The request card opens as a large modal over the task list (the parent
// /tasks layout stays mounted). Closing returns to the list with its search kept.
export function TaskModal({onClose,title,children,activityDock,details,detailsOpen=false,onDetailsToggle,editor,onEditorClose}:{
 onClose:()=>void;title:string;children:ReactNode;activityDock?:ReactNode;
 details?:ReactNode;detailsOpen?:boolean;onDetailsToggle?:()=>void;editor?:ReactNode;onEditorClose?:()=>void;
}){
 const railVisible=!!editor||(!!details&&detailsOpen);
 return <Dialog open onOpenChange={o=>{if(!o)onClose()}}>
  <DialogContent hideCloseButton aria-describedby={undefined}
   onEscapeKeyDown={e=>{if(editor){e.preventDefault();onEditorClose?.()}}}
   className="flex h-[100dvh] max-h-[100dvh] w-full max-w-none flex-col gap-0 overflow-hidden p-0 sm:h-[94dvh] sm:max-h-[94dvh] sm:w-[95vw] sm:max-w-[1500px] sm:rounded-xl">
   <DialogHeader className="flex shrink-0 flex-row items-center gap-3 space-y-0 border-b px-4 py-3 text-left sm:px-6">
    <DialogTitle className="mr-auto min-w-0 flex-1 truncate text-xs font-medium leading-5 text-muted-foreground sm:text-sm" title={title}>
     {title}
    </DialogTitle>
    {details&&<Button type="button" variant="ghost" size="sm" aria-controls="task-details-rail"
     aria-expanded={railVisible} aria-label={railVisible&&!editor?"Скрыть сведения":"Показать сведения"}
     onClick={editor?onEditorClose:onDetailsToggle}>
     {railVisible&&!editor?<PanelRightClose className="size-4"/>:<PanelRightOpen className="size-4"/>}
     <span className="hidden sm:inline">Сведения</span>
    </Button>}
    <DialogClose asChild><Button variant="outline" size="icon" aria-label="Закрыть карточку заявки" className="size-8 shrink-0">
     <X className="size-4" aria-hidden="true"/>
    </Button></DialogClose>
   </DialogHeader>
   <TaskModalLayout activityDock={activityDock}
    rail={railVisible?<aside id="task-details-rail"
     aria-label={editor?"Редактирование сведений":"Сведения заявки"}
     className="absolute inset-y-0 right-0 z-20 flex w-full min-h-0 flex-col overflow-y-auto border-l bg-background shadow-xl sm:w-[340px] md:relative md:shrink-0 md:shadow-none lg:w-[370px]"
    >{editor??details}</aside>:null}>
    {children}
   </TaskModalLayout>
  </DialogContent>
 </Dialog>;
}
