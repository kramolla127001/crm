import { toast as sonnerToast } from "sonner";

// Show at most three toasts simultaneously. Additional notifications wait, rather
// than pushing an older notification out of view. Every visible toast expires
// DISPLAY_MS after it appeared; the queue owns the timers so expiry and manual
// closing (cross button or swipe) always stay in sync with Sonner.
type Level = "success" | "error" | "warning";
type QueuedToast = { id: string; level: Level; message: string };
type VisibleToast = QueuedToast & { shownAt: number };
export const MAX_VISIBLE = 3;
export const DISPLAY_MS = 5000;
/** An identical message reported again right after the user closed it is a duplicate report. */
export const CLOSED_SUPPRESS_MS = 1500;

const pending: QueuedToast[] = [];
const visible: VisibleToast[] = [];
const recentlyClosed = new Map<string, number>();
let timer: ReturnType<typeof setTimeout> | undefined;
let sequence = 0;

const keyOf = (level: Level, message: string) => `${level}\u0000${message}`;

function scheduleExpiry() {
  if (timer) clearTimeout(timer);
  timer = undefined;
  if (!visible.length) return;
  const next = visible.reduce((oldest, item) => item.shownAt < oldest.shownAt ? item : oldest);
  timer = setTimeout(() => {
    // Dismiss explicitly so the order never depends on Sonner's own timers.
    dismiss(next.id, false);
  }, Math.max(0, next.shownAt + DISPLAY_MS - Date.now()));
}

/** Remove a toast from the queue and from Sonner. Safe to call repeatedly for one id. */
function dismiss(id: string, byUser: boolean) {
  const queuedIndex = pending.findIndex(item => item.id === id);
  if (queuedIndex >= 0) pending.splice(queuedIndex, 1);
  const index = visible.findIndex(item => item.id === id);
  if (index < 0) return;
  const [item] = visible.splice(index, 1);
  if (byUser && item) recentlyClosed.set(keyOf(item.level, item.message), Date.now());
  sonnerToast.dismiss(id);
  showPending();
}

function showPending() {
  while (visible.length < MAX_VISIBLE && pending.length > 0) {
    const next = pending.shift()!;
    visible.push({ ...next, shownAt: Date.now() });
    sonnerToast[next.level](next.message, {
      id: next.id,
      duration: Infinity,
      closeButton: true,
      dismissible: true,
      // Sonner calls onDismiss for the cross button, swipe, and our own dismiss();
      // the queue ignores the echo of its own dismissal.
      onDismiss: () => dismiss(next.id, true),
    });
  }
  scheduleExpiry();
}

function enqueue(level: Level, message: string) {
  // A mutation hook and its form can both report the same rejection.
  // Keep one notification for an identical message while it is visible/queued.
  const duplicate = visible.find(item => item.level === level && item.message === message)
    ?? pending.find(item => item.level === level && item.message === message);
  if (duplicate) return duplicate.id;
  const key = keyOf(level, message);
  const closedAt = recentlyClosed.get(key);
  if (closedAt !== undefined) {
    if (Date.now() - closedAt < CLOSED_SUPPRESS_MS) return null;
    recentlyClosed.delete(key);
  }
  const id = `crm-notification-${++sequence}`;
  pending.push({ id, level, message });
  showPending();
  return id;
}

/** Use this instead of importing toast directly from sonner throughout the CRM. */
export const toast = {
  success: (message: string) => enqueue("success", message),
  error: (message: string) => enqueue("error", message),
  warning: (message: string) => enqueue("warning", message),
  /** Programmatic close; behaves exactly like the user clicking the cross. */
  dismiss: (id: string) => dismiss(id, true),
};

/** Test helper: forget queued/visible notifications between isolated test cases. */
export function resetToastQueueForTests() {
  if (timer) clearTimeout(timer);
  timer = undefined;
  pending.splice(0);
  visible.splice(0);
  recentlyClosed.clear();
}
