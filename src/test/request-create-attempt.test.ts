import {describe,it,expect} from "vitest";
import {prepareCreateAttempt,completeCreateAttempt,discardCreateAttempt,readCreateAttempt} from "@/lib/request-create-attempt";
import type {CreateOption} from "@/lib/api/requests";
const option:CreateOption={process_id:"p",process_name:"P",department_id:null,department_name:null,team_id:null,team_name:null};
const id="12345678-1234-4234-8234-123456789abc";
const id2="12345678-1234-4234-8234-123456789abd";
const digest=async(value:string)=>value==="[\"p\",null,null,\"Title\",\"Text\"]"?"digest-a":"digest-b";
function fixture(){
 const data=new Map<string,string>();
 const storage={getItem:(key:string)=>data.get(key)??null,setItem:(key:string,value:string)=>{data.set(key,value);},removeItem:(key:string)=>{data.delete(key);}};
 return {data,storage};
}
describe("request creation attempt",()=>{
 it("reuses the pending key for equal normalized input",async()=>{
  const {storage,data}=fixture();
  expect(await prepareCreateAttempt(storage,"u",option," Title ","Text",digest,()=>id)).toBe(id);
  expect(await prepareCreateAttempt(storage,"u",option,"Title","Text",digest,()=>id2)).toBe(id);
  expect([...data.values()].join(" ")).not.toContain("Text");
 });
 it("rejects changed input until explicit discard",async()=>{
  const {storage}=fixture();
  await prepareCreateAttempt(storage,"u",option,"Title","Text",digest,()=>id);
  await expect(prepareCreateAttempt(storage,"u",option,"Different","Text",digest,()=>id2)).rejects.toThrow("незавершённая");
  discardCreateAttempt(storage,"u");
  expect(await prepareCreateAttempt(storage,"u",option,"Different","Text",digest,()=>id2)).toBe(id2);
 });
 it("binds explicit override reason to the operation without retaining its text",async()=>{
  const {storage,data}=fixture();
  const identity=async(value:string)=>value.includes("wip_override")?value.includes("Reason A")?"override-a":"override-b":"ordinary";
  expect(await prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id," Reason A ")).toBe(id);
  expect(await prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id2,"Reason A")).toBe(id);
  await expect(prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id2,"Reason B")).rejects.toThrow("незавершённая");
  await expect(prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id2)).rejects.toThrow("незавершённая");
  expect([...data.values()].join(" ")).not.toContain("Reason A");
 });
 it("binds the normalized responsible set to the pending operation",async()=>{
  const {storage,data}=fixture(),identity=async(v:string)=>v;
  expect(await prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id,null,[id,id2])).toBe(id);
  expect(await prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id2,null,[id2,id])).toBe(id);
  await expect(prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id2,null,[id])).rejects.toThrow("незавершённая");
  await expect(prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id2,null,[id,id])).rejects.toThrow("Некорректный");
  expect(data.size).toBe(1);
 });
 it("binds exact initial values and the published version to the pending key",async()=>{
  const {storage}=fixture(),identity=async(v:string)=>v;
  const initial={version_id:id,values:{reviewed:false,budget:"0"}};
  expect(await prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id,null,[],initial)).toBe(id);
  expect(await prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id2,null,[],{version_id:id,values:{budget:"0",reviewed:false}})).toBe(id);
  await expect(prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id2,null,[],{...initial,version_id:id2})).rejects.toThrow("незавершённая");
  await expect(prepareCreateAttempt(storage,"u",option,"Title","Text",identity,()=>id2,null,[],{...initial,values:{reviewed:true,budget:"0"}})).rejects.toThrow("незавершённая");
 });
 it("isolates accounts and clears only a confirmed matching attempt",async()=>{
  const {storage}=fixture();
  await prepareCreateAttempt(storage,"u",option,"Title","Text",digest,()=>id);
  await prepareCreateAttempt(storage,"v",option,"Title","Text",digest,()=>id2);
  completeCreateAttempt(storage,"u",id2);
  expect(readCreateAttempt(storage,"u")?.operation_id).toBe(id);
  completeCreateAttempt(storage,"u",id);
  expect(readCreateAttempt(storage,"u")).toBeNull();
  expect(readCreateAttempt(storage,"v")?.operation_id).toBe(id2);
 });
});
