export function libraryPathIsValid(input: unknown, allowEmpty = false): input is string {
 if (typeof input !== "string" || input.length > 500 ||
     (!allowEmpty && input.length === 0) || input.startsWith("/") ||
     input.endsWith("/") || input.includes("\\") || Array.from(input).some(char=>{const code=char.charCodeAt(0);return code<=31||code===127;}))
  return false;
 return input === "" || input.split("/").every(segment =>
   segment.length > 0 && segment !== "." && segment !== "..");
}
export function libraryFolderNameIsValid(input:unknown):input is string {
 return typeof input==="string" && input.length>=1 && input.length<=100 &&
  input.trim()===input && input!=="." && input!==".." &&
  !input.startsWith(".") && !input.endsWith(".") &&
  !input.includes("/") && !input.includes("\\") && !Array.from(input).some(char=>{const code=char.charCodeAt(0);return code<=31||code===127;});
}
export function libraryFileNameIsValid(input:unknown):input is string {
 return typeof input==="string"&&input.length>=1&&input.length<=180&&
  input.trim()===input&&!input.startsWith(".")&&
  !input.includes("/")&&!input.includes("\\")&&!Array.from(input).some(char=>{const code=char.charCodeAt(0);return code<=31||code===127;});
}
