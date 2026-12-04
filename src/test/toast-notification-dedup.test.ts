import { afterEach, describe, expect, it, vi } from "vitest";
const mock=vi.hoisted(()=>({
 error:vi.fn(),success:vi.fn(),warning:vi.fn(),dismiss:vi.fn(),
}));
vi.mock("sonner",()=>({toast:mock}));
import { toast, resetToastQueueForTests } from "@/lib/toast";

afterEach(()=>{resetToastQueueForTests();vi.clearAllMocks();vi.useRealTimers();});
describe("Shared notification queue",()=>{
 it("shows a single notification when a form and mutation report the same error",()=>{
  vi.useFakeTimers();
  toast.error("Недостаточно прав");
  toast.error("Недостаточно прав");
  expect(mock.error).toHaveBeenCalledTimes(1);
  expect(mock.error).toHaveBeenCalledWith("Недостаточно прав",expect.objectContaining({
   id:expect.stringContaining("crm-notification-"),
  }));
  toast.error("Ошибка проверки");
  expect(mock.error).toHaveBeenCalledTimes(2);
  vi.advanceTimersByTime(5100);
  expect(mock.dismiss).toHaveBeenCalled();
  toast.error("Недостаточно прав");
  expect(mock.error).toHaveBeenCalledTimes(3);
 });
});

describe("Dismissible notifications over dialogs",()=>{
 it("closes on Sonner cross and immediately makes room for the next queued item",()=>{
  vi.useFakeTimers();
  const firstId=toast.error("one");toast.error("two");toast.error("three");toast.error("four");
  expect(mock.error).toHaveBeenCalledTimes(3);
  const firstOptions=mock.error.mock.calls[0]?.[1] as {onDismiss:()=>void;closeButton:boolean};
  expect(firstOptions.closeButton).toBe(true);
  firstOptions.onDismiss(); // User clicking the notification close button
  expect(mock.dismiss).toHaveBeenCalledWith(firstId);
  expect(mock.error).toHaveBeenCalledTimes(4);
  expect(mock.error.mock.calls[3]?.[0]).toBe("four");
  toast.error("one"); // A duplicate from an overlapping dialog must not reappear.
  expect(mock.error).toHaveBeenCalledTimes(4);
 });
 it("expires on its own after five seconds, even without Sonner auto-duration",()=>{
  vi.useFakeTimers();
  toast.warning("server rejected");
  expect(mock.warning).toHaveBeenCalledOnce();
  vi.advanceTimersByTime(5001);
  expect(mock.dismiss).toHaveBeenCalledOnce();
 });
});
