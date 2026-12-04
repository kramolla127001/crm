/** Canonical UUID syntax for CRM draft and file identifiers.
 * Keep both upload and deletion endpoints on one validator.
 */
export const isUuid=(value:unknown):value is string=>
 typeof value==="string" &&
 /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
