// Independent Node 22+ test entrypoint. Uses real Web Response and Headers.
// Native Deno tests remain the authoritative CI runtime gate.
import {test} from "node:test";
globalThis.Deno={test};
await import("../docs/e6/analytics-gateway.deno.test.ts");
