// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { TaskTestingNotes } from "@/components/tasks/detail/task-testing-notes";
import { availableActions } from "@/lib/permissions";
import type { Profile, Task, TaskStatus } from "@/lib/types";

afterEach(cleanup);

const tester=(permissions:string[],id="owner"):Profile=>({
 id,role:"sales_manager",active:true,full_name:"Менеджер",
 telegram:null,permissions,
});
const task=(status:TaskStatus):Task=>({
 id:"task-1",number:10,status,created_by:"owner",
 creator_id:null,stylist_id:null,designer_id:null,version:2,
 testing_notes:"",category_id:"cat",priority:"Medium",
} as Task);

describe("Testing stage text entry",()=>{
 it("allows writing testing notes without any photo attachment",async()=>{
  const onSave=vi.fn(async(_notes:string)=>undefined);
  render(<TaskTestingNotes notes="" canEdit onSave={onSave}/>);
  const input=screen.getByRole("textbox",{name:"Текст тестирования"});
  expect(screen.getByRole("button",{name:"Сохранить текст"})).toBeDisabled();
  fireEvent.change(input,{target:{value:"  Качество выросло на основном кадре  "}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить текст"}));
  await waitFor(()=>expect(onSave).toHaveBeenCalledWith("Качество выросло на основном кадре"));
 });

 it("renders saved text after testing without editing controls",()=>{
  render(<TaskTestingNotes notes={"Итог первого теста\\nРезультат подтверждён"} canEdit={false} onSave={vi.fn()}/>);
  expect(screen.getByText(/Итог первого теста/)).toHaveTextContent("Результат подтверждён");
  expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Сохранить текст"})).not.toBeInTheDocument();
 });

 it("does not show an empty read-only note",()=>{
  render(<TaskTestingNotes notes="" canEdit={false} onSave={vi.fn()}/>);
  expect(screen.queryByRole("region",{name:"Текст тестирования"})).not.toBeInTheDocument();
 });

 it("retains unsaved draft after server rejection",async()=>{
  const onSave=vi.fn(async()=>{throw new Error("Version conflict");});
  render(<TaskTestingNotes notes="Исходный текст" canEdit onSave={onSave}/>);
  const field=screen.getByRole("textbox",{name:"Текст тестирования"});
  fireEvent.change(field,{target:{value:"Новый текст"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить текст"}));
  await waitFor(()=>expect(onSave).toHaveBeenCalledTimes(1));
  await waitFor(()=>expect(screen.getByRole("button",{name:"Сохранить текст"})).toBeEnabled());
  expect(field).toHaveValue("Новый текст");
 });

 it("does not let users submit while another mutation is pending",()=>{
  render(<TaskTestingNotes notes="" canEdit busy onSave={vi.fn()}/>);
  expect(screen.getByRole("textbox",{name:"Текст тестирования"})).toBeDisabled();
  expect(screen.getByRole("button",{name:"Сохранить текст"})).toBeDisabled();
 });
});

describe("Testing text permissions follow testing, not stage comments",()=>{
 it("allows the assigned tester to write without comments.write",()=>{
  expect(availableActions(task("testing"),tester(["files.upload_test"])))
   .toContain("update_testing_notes");
  expect(availableActions(task("testing"),tester(["testing.finish"])))
   .toContain("update_testing_notes");
 });

 it("blocks other users, completed tasks and accounts without testing rights",()=>{
  const owner=tester(["files.upload_test"]);
  expect(availableActions(task("testing"),tester(["files.upload_test"],"someone-else")))
   .not.toContain("update_testing_notes");
  expect(availableActions(task("completed"),owner)).not.toContain("update_testing_notes");
  expect(availableActions(task("ready"),owner)).not.toContain("update_testing_notes");
  expect(availableActions(task("testing"),tester(["comments.write"])))
   .not.toContain("update_testing_notes");
 });
});
