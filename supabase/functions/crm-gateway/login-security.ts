/** Stable keyed hashes for login audit and target-login rate limiting.
 * No client-supplied network headers or external challenge providers are used.
 */
export async function hmacLookup(secret:string,input:string):Promise<string> {
 const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),
  {name:"HMAC",hash:"SHA-256"},false,["sign"]);
 const bytes=await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(input));
 return Array.from(new Uint8Array(bytes),byte=>byte.toString(16).padStart(2,"0")).join("");
}
