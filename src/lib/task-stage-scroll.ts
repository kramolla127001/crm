/** Scroll the request modal, never the task list behind it. */
export function scrollToTaskModalElement(element:HTMLElement|null|undefined,behavior:ScrollBehavior="smooth"):boolean {
 if(!element)return false;
 const container=element.closest<HTMLElement>("[data-task-scroll-container]");
 if(!container)return false;
 const top=Math.max(0,element.getBoundingClientRect().top-container.getBoundingClientRect().top+container.scrollTop-16);
 const reducedMotion=typeof window.matchMedia==="function"&&window.matchMedia("(prefers-reduced-motion: reduce)").matches;
 if(typeof container.scrollTo==="function")container.scrollTo({top,behavior:reducedMotion?"auto":behavior});
 else container.scrollTop=top;
 return true;
}
