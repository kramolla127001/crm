// @vitest-environment jsdom
import { afterEach,describe,expect,it } from "vitest";
import { cleanup,render,screen } from "@testing-library/react";
import { StylistConclusionsPanel,writtenStylistConclusions } from "@/components/tasks/detail/stylist-conclusions";
import type { Profile,StylistConclusion } from "@/lib/types";
afterEach(cleanup);
const entry=(id:string,comment:string,date:string):StylistConclusion=>({
 id,comment,actor_id:"a",created_at:date,cycle:"2",
});
const author:Profile={id:"a",full_name:"Анна Сидорова",role:"stylist",telegram:null,active:true};
describe("Stylist conclusions in the Styling tab",()=>{
 it("treats a missing or empty optional conclusion as absent",()=>{
  expect(writtenStylistConclusions([entry("1"," ","2026-11-17T11:00:00Z")])).toEqual([]);
  render(<StylistConclusionsPanel items={[]} profiles={new Map()}/>);
  expect(screen.getByText("Заключение не предоставлено.")).toBeInTheDocument();
 });
 it("displays text, author, date and cycle",()=>{
  render(<StylistConclusionsPanel items={[entry("1","Фотографии подходят","2026-11-17T10:29:00Z")]} profiles={new Map([["a",author]])}/>);
  expect(screen.getByText("Фотографии подходят")).toBeInTheDocument();
  expect(screen.getByText("Анна Сидорова")).toBeInTheDocument();
  expect(screen.getByText("Цикл №2")).toBeInTheDocument();
  expect(screen.getByText(/17 нояб/)).toBeInTheDocument();
 });
 it("retains previous conclusions, displaying newest first",()=>{
  const items=[entry("old","Первое заключение","2026-11-16T08:00:00Z"),entry("empty","","2026-11-17T11:00:00Z"),entry("new","Второе заключение","2026-11-17T10:00:00Z")];
  expect(writtenStylistConclusions(items).map(x=>x.id)).toEqual(["new","old"]);
  render(<StylistConclusionsPanel items={items} profiles={new Map()}/>);
  const list=screen.getAllByRole("article");
  expect(list).toHaveLength(2);
  expect(list[0]).toHaveTextContent("Второе заключение");
  expect(list[1]).toHaveTextContent("Первое заключение");
 });
});
