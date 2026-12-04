import type { Values } from "@/components/tasks/detail/command-dialog";

/** Completing testing is a direct action without any additional input dialog.
 * Stage notes may already be saved separately; the server remains authoritative.
 */

export function testingCompletionPayload(values: Values) {
  return {
    used_main: values["used_main"] === true,
    notes: typeof values["notes"] === "string" ? values["notes"].trim() : "",
  };
}
