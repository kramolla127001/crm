import type { ReactNode } from "react";
import { Button } from "@/components/ui/button";

/** Consistent handoff controls for stylist, creator, designer and testing stages.
 * Only stage-completion actions use this accent; destructive review decisions
 * and other controls retain their existing colors.
 */
export function StageHandoffButton({children,disabled=false,onClick}:{
 children:ReactNode;
 disabled?:boolean;
 onClick:()=>void;
}) {
 return <Button type="button" size="sm"
  className="border border-primary bg-primary text-primary-foreground shadow-sm hover:border-accent-hover hover:bg-accent-hover active:border-accent-active active:bg-accent-active focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:opacity-50"
  disabled={disabled} onClick={onClick}>{children}</Button>;
}
