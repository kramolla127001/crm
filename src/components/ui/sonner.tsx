import { Toaster as Sonner } from "sonner";

/**
 * Sonner remains the visual renderer; the application-wide FIFO queue is in lib/toast.
 * The toaster sits above every modal layer and keeps pointer events even while a
 * Radix dialog disables them on <body>. Dialog/Sheet/Popover ignore clicks inside it.
 */
export function Toaster() {
  return (
    <Sonner
      className="toaster group pointer-events-auto !z-[2147483640]"
      richColors
      position="top-right"
      expand
      visibleToasts={3}
      closeButton
      toastOptions={{
        closeButtonAriaLabel: "Закрыть уведомление",
        classNames: {
          toast:
            "group toast pointer-events-auto pr-10 group-[.toaster]:bg-background group-[.toaster]:text-foreground group-[.toaster]:border-border group-[.toaster]:shadow-lg",
          // Sonner positions the cross at the top-left corner via transform; place it inside, on the right.
          closeButton:"pointer-events-auto !left-auto !right-2 !top-1/2 !-translate-y-1/2 ![transform:translateY(-50%)] !size-6 cursor-pointer",
          description: "group-[.toast]:text-muted-foreground",
          actionButton: "group-[.toast]:bg-primary group-[.toast]:text-primary-foreground",
          cancelButton: "group-[.toast]:bg-muted group-[.toast]:text-muted-foreground",
        },
      }}
    />
  );
}
