/**
 * Fail-closed checks before any object reaches private Storage.
 * The MIME header is untrusted: these signatures/dimensions must match it.
 * The sanitizer then strips metadata and validates container structure.
 * It does not decode or re-encode image pixels.
 */
const MAX_BYTES=15*1024*1024;
const MAX_DIMENSION=10000;
const MAX_PIXELS=24000000;
const allowed=["image/jpeg","image/png","image/webp","image/gif"] as const;
export type AllowedImageMime=typeof allowed[number];
export class InvalidImageError extends Error {}
function fail(message:string):never{throw new InvalidImageError(message)}
const ascii=(b:Uint8Array,p:number,n:number)=>String.fromCharCode(...b.subarray(p,p+n));
const u16le=(b:Uint8Array,p:number)=>b[p]!|b[p+1]!<<8;
const u24le=(b:Uint8Array,p:number)=>b[p]!|(b[p+1]!<<8)|(b[p+2]!<<16);
const u32le=(b:Uint8Array,p:number)=>((b[p]!|(b[p+1]!<<8)|(b[p+2]!<<16)|(b[p+3]!<<24))>>>0);
const u32be=(b:Uint8Array,p:number)=>((b[p]!<<24)|(b[p+1]!<<16)|(b[p+2]!<<8)|b[p+3]!)>>>0;
function checkSize(w:number,h:number){
 if(!Number.isInteger(w)||!Number.isInteger(h)||w<1||h<1||
    w>MAX_DIMENSION||h>MAX_DIMENSION||w*h>MAX_PIXELS)fail("Недопустимое разрешение фотографии");
}
export function inspectImageBytes(bytes:Uint8Array,claimed:string):{
 mime:AllowedImageMime;width:number;height:number;
}{
 if(bytes.length<16 || bytes.length>MAX_BYTES) fail("Размер фотографии должен быть от 16 байт до 15 МБ");
 if(!allowed.includes(claimed as AllowedImageMime))fail("Неподдерживаемый формат изображения");
 let mime:AllowedImageMime, width=0, height=0;
 if(bytes[0]===0x89 && ascii(bytes,1,3)==="PNG" &&
    bytes[4]===13&&bytes[5]===10&&bytes[6]===26&&bytes[7]===10){
  mime="image/png";
  if(bytes.length<45||u32be(bytes,8)!==13||ascii(bytes,12,4)!=="IHDR")
   fail("Повреждён PNG");
  width=u32be(bytes,16);height=u32be(bytes,20);
  if(bytes[26]!==0||bytes[27]!==0||bytes[28]!==0)fail("Неверный PNG");
 }else if(bytes[0]===0xff&&bytes[1]===0xd8&&bytes[2]===0xff){
  mime="image/jpeg";
  if(bytes[bytes.length-2]!==0xff||bytes[bytes.length-1]!==0xd9)fail("Некорректный конец JPEG");
  // Parse segment boundaries until the first scan; no pixel decoder runs here.
  let p=2;
  while(p+4<bytes.length){
   if(bytes[p]!==0xff)fail("Неверная структура JPEG");
   while(bytes[p]===0xff)p++;
   const marker=bytes[p++]!;
   if(marker===0xda)break;
   if(marker===0xd8||marker===0x01||(marker>=0xd0&&marker<=0xd7))continue;
   if(p+2>bytes.length)fail("Повреждён JPEG");
   const length=bytes[p]!<<8|bytes[p+1]!;
   if(length<2||p+length>bytes.length)fail("Повреждён сегмент JPEG");
   if((marker>=0xc0&&marker<=0xcf)&&![0xc4,0xc8,0xcc].includes(marker)){
    if(length<7)fail("Некорректные размеры JPEG");
    height=bytes[p+3]!<<8|bytes[p+4]!;
    width=bytes[p+5]!<<8|bytes[p+6]!;
   }
   p+=length;
  }
 }else if(ascii(bytes,0,4)==="RIFF"&&ascii(bytes,8,4)==="WEBP"){
  mime="image/webp";
  if(u32le(bytes,4)!==bytes.length-8)fail("Некорректный размер WebP");
  const tag=ascii(bytes,12,4);
  if(tag==="VP8X"&&bytes.length>=30){
   width=u24le(bytes,24)+1;height=u24le(bytes,27)+1;
  }else if(tag==="VP8L"&&bytes.length>=25&&bytes[20]===0x2f){
   width=1+(((bytes[22]!&0x3f)<<8)|bytes[21]!);
   height=1+(((bytes[24]!&0x0f)<<10)|(bytes[23]!<<2)|((bytes[22]!&0xc0)>>6));
  }else if(tag==="VP8 "&&bytes.length>=30 &&
    bytes[23]===0x9d&&bytes[24]===0x01&&bytes[25]===0x2a){
   width=u16le(bytes,26)&0x3fff;height=u16le(bytes,28)&0x3fff;
  }else fail("Неподдерживаемый или повреждённый WebP");
 }else if((ascii(bytes,0,6)==="GIF87a"||ascii(bytes,0,6)==="GIF89a")){
  mime="image/gif";
  if(bytes[bytes.length-1]!==0x3b)fail("Некорректный конец GIF");
  width=u16le(bytes,6);height=u16le(bytes,8);
 }else fail("Файл не является JPEG, PNG, WebP или GIF");
 if(mime!==claimed)fail("Фактический формат файла не соответствует заявленному");
 checkSize(width,height);
 return {mime,width,height};
}
