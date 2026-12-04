/**
 * Notifications are rendered by Sonner outside every Radix layer. A click on a
 * toast (or its close button) is therefore an "outside" interaction for an open
 * modal, popover or sheet. Without this guard, closing a notification would also
 * close the task card, the create dialog or the nested action dialog.
 */
export const TOASTER_SELECTOR = "[data-sonner-toaster], [data-sonner-toast]";

export function isToastTarget(target: EventTarget | null | undefined): boolean {
  return typeof Element !== "undefined" && target instanceof Element && !!target.closest(TOASTER_SELECTOR);
}

type OutsideEvent = { target: EventTarget | null; detail?: { originalEvent?: Event }; preventDefault: () => void };

/** Compose with a component's own handler; never dismiss a layer for toast interactions. */
export function keepOpenOnToastInteraction<E extends OutsideEvent>(handler?: (event: E) => void) {
  return (event: E) => {
    const original = event.detail?.originalEvent?.target ?? event.target;
    if (isToastTarget(original) || isToastTarget(event.target)) {
      event.preventDefault();
      return;
    }
    handler?.(event);
  };
}
