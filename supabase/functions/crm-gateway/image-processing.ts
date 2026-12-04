import { inspectImageBytes, InvalidImageError } from "./image-validation.ts";
const MAX_BYTES=15*1024*1024;
const u32be=(b:Uint8Array,p:number)=>((b[p]!<<24)|(b[p+1]!<<16)|(b[p+2]!<<8)|b[p+3]!)>>>0;
const str=(b:Uint8Array,p:number,n:number)=>String.fromCharCode(...b.subarray(p,p+n));
function join(parts:Uint8Array[]):Uint8Array{
 const total=parts.reduce((n,b)=>n+b.length,0),out=new Uint8Array(total);
 let pos=0;for(const part of parts){out.set(part,pos);pos+=part.length}return out;
}
function bad(message:string):never{throw new InvalidImageError(message)}
function cleanJpeg(b:Uint8Array):Uint8Array{
 const pieces:Uint8Array[]=[b.subarray(0,2)];let p=2,scan=false;
 while(p+4<=b.length){
  if(b[p]!==0xff)bad("Повреждён JPEG");
  const start=p;while(b[p]===0xff)p++;
  const marker=b[p++]!;
  if(marker===0xda){pieces.push(b.subarray(start));scan=true;break;}
  if(marker===0xd9){pieces.push(b.subarray(start));scan=true;break;}
  if(marker===0xd8||marker===0x01||(marker>=0xd0&&marker<=0xd7)){
   pieces.push(b.subarray(start,p));continue;
  }
  if(p+2>b.length)bad("Повреждён JPEG");
  const length=(b[p]!<<8)|b[p+1]!;
  if(length<2||p+length>b.length)bad("Повреждён сегмент JPEG");
  const end=p+length;
  // Strip all application metadata (EXIF/XMP/ICC), COM and opaque segments.
  if((marker<0xe0||marker>0xef)&&marker!==0xfe)pieces.push(b.subarray(start,end));
  p=end;
 }
 if(!scan)bad("Повреждён JPEG");
 return join(pieces);
}
const CRC_TABLE=Uint32Array.from({length:256},(_,i)=>{
 let c=i;
 for(let k=0;k<8;k++)c=(c&1)?(c>>>1)^0xedb88320:(c>>>1);
 return c>>>0;
});
function crc(bytes:Uint8Array,from:number,to:number):number{
 let result=0xffffffff;
 for(let i=from;i<to;i++)result=CRC_TABLE[(result^bytes[i]!)&255]!^(result>>>8);
 return (result^0xffffffff)>>>0;
}
function cleanPng(b:Uint8Array):Uint8Array{
 const parts=[b.subarray(0,8)];let p=8,ended=false,seenIdat=false,seenIhdr=false;
 const keep=new Set(["IHDR","PLTE","IDAT","IEND","tRNS","sRGB","gAMA","cHRM"]);
 while(p+12<=b.length){
  const len=u32be(b,p);if(len>b.length-p-12)bad("Повреждён PNG");
  const name=str(b,p+4,4),end=p+len+12;
  if(u32be(b,end-4)!==crc(b,p+4,end-4))bad("Ошибка контрольной суммы PNG");
  if(!seenIhdr&&name!=="IHDR")bad("Неверный PNG");
  if(name==="IHDR")seenIhdr=true;
  if(name==="IDAT")seenIdat=true;
  if(keep.has(name))parts.push(b.subarray(p,end));
  else if(name[0]===name[0]?.toUpperCase())bad("Неизвестный обязательный PNG-блок");
  p=end;
  if(name==="IEND"){ended=true;break;}
 }
 if(!ended||!seenIdat||p!==b.length)bad("Повреждён конец PNG");
 return join(parts);
}
function cleanWebp(b:Uint8Array):Uint8Array{
 const output=[b.subarray(0,12)];let p=12,first=true;
 while(p+8<=b.length){
  const size=(b[p+4]!|(b[p+5]!<<8)|(b[p+6]!<<16)|(b[p+7]!<<24))>>>0;
  const payloadSize=size+8+(size%2);if(payloadSize>b.length-p)bad("Повреждён WebP");
  const type=str(b,p,4);const end=p+payloadSize;
  if(first && !["VP8 ","VP8L","VP8X"].includes(type))bad("Неподдерживаемый WebP");
  if(!["EXIF","XMP ","ICCP"].includes(type)){
   const part=b.slice(p,end);
   if(type==="VP8X")part[8]=part[8]! & ~(0x20|0x08|0x04);
   output.push(part);
  }
  p=end;first=false;
 }
 if(p!==b.length)bad("Повреждён WebP");
 const result=join(output),size=result.length-8;
 result[4]=size&255;result[5]=(size>>>8)&255;
 result[6]=(size>>>16)&255;result[7]=(size>>>24)&255;
 return result;
}
function cleanGif(b:Uint8Array):Uint8Array{
 // GIF block parsing guards against truncated frames or hidden trailing data.
 let p=13;
 const packed=b[10]!;
 if(packed&0x80)p+=3*(1<<((packed&7)+1));
 if(p>=b.length)bad("Повреждён GIF");
 const parts=[b.subarray(0,p)];
 let ended=false,frames=0;
 const subBlocks=()=>{
  while(p<b.length){
   const size=b[p++]!;
   if(size===0)return;
   if(p+size>b.length)bad("Повреждён GIF");
   p+=size;
  }
  bad("Повреждён GIF");
 };
 while(p<b.length){
  const start=p,flag=b[p++]!;
  if(flag===0x3b){parts.push(b.subarray(start,p));ended=true;break;}
  if(flag===0x2c){
   if(p+9>b.length)bad("Повреждён GIF");
   const palette=b[p+8]!;
   p+=9;
   if(palette&0x80)p+=3*(1<<((palette&7)+1));
   if(p>=b.length)bad("Повреждён GIF");
   p++;subBlocks();
   frames++;if(frames>100)bad("Слишком много кадров GIF");
   parts.push(b.subarray(start,p));
  }else if(flag===0x21){
   if(p>=b.length)bad("Повреждён GIF");
   const label=b[p++]!;
   const preserve=label===0xf9 ||
    (label===0xff&&b[p]===11&&str(b,p+1,11)==="NETSCAPE2.0");
   subBlocks();
   // Keep frame timing and standard animation loop, remove other extensions.
   if(preserve)parts.push(b.subarray(start,p));
  }else bad("Повреждён GIF");
 }
 if(!ended||p!==b.length||frames===0)bad("Повреждён GIF");
 return join(parts);
}
/**
 * This runtime does not bundle ImageMagick WASM assets, so never claim pixels
 * were decoded/re-encoded here. Validate real signatures, dimensions and
 * container structure, remove EXIF/XMP/comments and reject trailing content.
 */
export async function sanitizeUploadedImage(file:File):Promise<Blob>{
 const content=new Uint8Array(await file.arrayBuffer());
 const info=inspectImageBytes(content,file.type);
 const clean=info.mime==="image/png"?cleanPng(content):
  info.mime==="image/jpeg"?cleanJpeg(content):
  info.mime==="image/webp"?cleanWebp(content):cleanGif(content);
 if(clean.length<16||clean.length>MAX_BYTES)bad("Недопустимый размер фотографии");
 inspectImageBytes(clean,info.mime);
 return new Blob([clean as BlobPart],{type:info.mime});
}
