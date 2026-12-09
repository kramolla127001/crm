// Vercel serializes its configuration to compact JSON before build.
// Accept ONLY the exact pinned bytes or the one lossless compact representation.
import {createHash} from "node:crypto";
const blob=bytes=>createHash("sha1").update("blob "+bytes.length+"\0").update(bytes).digest("hex");
export function verifyVercelConfig(bytes,expected,allowNormalized=false){
 if(!/^[a-f0-9]{40}$/.test(expected))return false;
 if(blob(bytes)===expected)return true;
 if(!allowNormalized)return false;
 try{
  const value=JSON.parse(bytes.toString("utf8"));
  if(!value||typeof value!=="object"||Array.isArray(value))return false;
  const compact=Buffer.from(JSON.stringify(value)+"\n");
  const original=Buffer.from(JSON.stringify(value,null,2)+"\n");
  return bytes.equals(compact)&&blob(original)===expected;
 }catch{return false;}
}
