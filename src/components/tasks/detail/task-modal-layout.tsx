import type { ReactNode } from "react";

/** The activity dock belongs only to the left content column.
 * The right details/editing rail stays full-height beneath the modal header.
 */
export function TaskModalLayout({
 children, activityDock, rail,
}:{
 children:ReactNode;
 activityDock?:ReactNode;
 rail?:ReactNode;
}) {
 return <div className="relative flex min-h-0 flex-1 overflow-hidden">
  <div data-task-primary-column className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden">
   <main data-task-scroll-container
    className="min-h-0 min-w-0 flex-1 overflow-y-auto overscroll-contain px-4 py-6 sm:px-6 sm:py-8">
    <div className="w-full min-w-0">{children}</div>
   </main>
   {activityDock&&<div role="region" aria-label="Нижнее меню заявки"
    className="z-10 shrink-0 border-t border-border/80 bg-background px-4 py-2 sm:px-6">
    {activityDock}
   </div>}
  </div>
  {rail}
 </div>;
}
