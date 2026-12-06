import { Button } from "@/components/ui/button";
import { CheckCircle2, Clock3 } from "lucide-react";

/** Single decision rendered in the AI gallery header, not in the stylist block. */
export function TaskAiReviewDecisionButton({
 canApprove, canReject, selectedCount, imageCount, busy=false, approveLabel="Утвердить", reworkLabel, onDecision,
}:{
 canApprove:boolean;
 canReject:boolean;
 selectedCount:number;
 imageCount:number;
 busy?:boolean;
 approveLabel?:string;
 reworkLabel?:string|undefined;
 onDecision:(decision:"approve_ai"|"reject_ai")=>void;
}) {
 const decision=selectedCount>0?"reject_ai":"approve_ai";
 const allowed=decision==="approve_ai"?canApprove:canReject;
 if(!allowed)return null;
 return <Button type="button" size="sm"
  variant={decision==="reject_ai"?"destructive":"default"}
  disabled={busy||imageCount===0}
  onClick={()=>onDecision(decision)}>
  {decision==="reject_ai"?(reworkLabel??`Отправить на доработку (${selectedCount})`):approveLabel}
 </Button>;
}

/** The design review uses the same approve-all / reject-selected decision model.
 * The design review is independent of stylist confirmation. */
export function TaskDesignReviewDecisionButton({
 canApprove,canReject,selectedCount,imageCount,busy=false,onDecision,
}:{
 canApprove:boolean;canReject:boolean;selectedCount:number;imageCount:number;
 busy?:boolean;onDecision:(decision:"approve_design"|"reject_design")=>void;
}) {
 return <TaskAiReviewDecisionButton canApprove={canApprove} canReject={canReject}
  selectedCount={selectedCount} imageCount={imageCount} busy={busy}
  onDecision={action=>onDecision(action==="approve_ai"?"approve_design":"reject_design")}/>;
}

/** Informational current-cycle status, separate from the confirmation action.
 * Never display a pending photo set as confirmed. */
export function TaskStylistReviewBadge({verified}:{verified:boolean}) {
 const label=verified?"Подтверждено стилистом":"Не проверено стилистом";
 return <span role="status" aria-label={label}
  title={verified
   ?"Стилист подтвердил все фотографии креатора текущего цикла"
   :"Стилист ещё не подтвердил фотографии креатора текущего цикла"}
  className={`inline-flex items-center gap-1 whitespace-nowrap rounded-md border px-2 py-1 text-[11px] font-medium ${
   verified
    ?"border-tone-success/35 bg-tone-success/10 text-tone-success"
    :"border-tone-warn/35 bg-tone-warn/10 text-tone-warn"
  }`}>
  {verified
   ?<CheckCircle2 className="size-3.5" aria-hidden="true"/>
   :<Clock3 className="size-3.5" aria-hidden="true"/>}
  {label}
 </span>;
}

/** A stylist confirms the complete photo set, never selects or rejects photos. */
export function TaskStylistApprovalButton({
 canVerifyStyle,verified,imageCount,busy=false,onApprove,
}:{
 canVerifyStyle:boolean;verified:boolean;imageCount:number;busy?:boolean;onApprove:()=>void;
}) {
 if(!canVerifyStyle||verified)return null;
 return <Button type="button" size="sm" variant="default"
  disabled={busy||imageCount===0}
  title="Подтвердить фотографии креатора как стилист"
  onClick={()=>onApprove()}>
  Подтвердить (стилист)
 </Button>;
}

/** Independent stylist confirmation and management photo decisions. */
export function TaskAiReviewGalleryActions({
 canVerifyStyle,verified,canApprove,canReject,
 selectedCount,imageCount,busy=false,splitReviewRoles=false,
 onApproveStylist,onDecision,
}:{
 canVerifyStyle:boolean;verified:boolean;canApprove:boolean;canReject:boolean;
 selectedCount:number;imageCount:number;busy?:boolean;splitReviewRoles?:boolean;
 onApproveStylist:()=>void;
 onDecision:(decision:"approve_ai"|"reject_ai")=>void;
}) {
 if(!canVerifyStyle&&!canApprove&&!canReject)return null;
 return <div className="flex flex-wrap items-center justify-end gap-2">
  <TaskStylistApprovalButton canVerifyStyle={canVerifyStyle}
   verified={verified} imageCount={imageCount} busy={busy} onApprove={onApproveStylist}/>
  <TaskAiReviewDecisionButton canApprove={canApprove} canReject={canReject}
   selectedCount={selectedCount} imageCount={imageCount} busy={busy}
   approveLabel="Утвердить (руководитель)"
   reworkLabel={splitReviewRoles?`Отправить на доработку: ${selectedCount} (руководитель)`:undefined}
   onDecision={onDecision}/>
 </div>;
}
