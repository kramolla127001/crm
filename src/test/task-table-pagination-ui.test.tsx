// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,within} from "@testing-library/react";
import type {MouseEventHandler,ReactNode} from "react";
import {TaskTable} from "@/components/tasks/task-table";
import type {Profile,Task} from "@/lib/types";

vi.mock("@tanstack/react-router",()=>({
 useNavigate:()=>vi.fn(),
 Link:({children,onClick,"aria-label":ariaLabel}:{
  children:ReactNode;
  onClick?:MouseEventHandler<HTMLAnchorElement>;
  "aria-label"?:string;
 })=><a href="/tasks/example" aria-label={ariaLabel} onClick={onClick}>{children}</a>,
}));
afterEach(()=>{cleanup();vi.clearAllMocks();});

const me:Profile={
 id:"admin",full_name:"Администратор",telegram:null,role:"superuser",
 active:true,permissions:["tasks.view_all"],
};
const tasks:Task[]=Array.from({length:47},(_,i)=>{
 const n=i+1;
 return {
  id:`task-${n}`,number:n,created_at:"2026-11-24T10:00:00Z",
  status:"in_progress",priority:"Medium",ld_article:`LD-${n}`,
  deadline_at:null,creator:null,created_by:"other",
 } as unknown as Task;
});
const tableRows=()=>within(screen.getByRole("table")).getAllByRole("row");
const currentPage=(n:number)=>expect(screen.getByRole("button",{name:`Страница ${n}`}))
 .toHaveAttribute("aria-current","page");
const go=(name:string)=>fireEvent.click(screen.getByRole("button",{name}));

describe("Task table fixed pagination footer",()=>{
 it("counts all accessible requests on the left and shows 20 sorted rows per page",()=>{
  render(<TaskTable tasks={tasks} me={me} totalCount={52}/>);
  expect(screen.getByRole("contentinfo",{name:"Пагинация таблицы заявок"}))
   .toHaveTextContent("Всего заявок: 52");
  expect(screen.getByText("По фильтрам:")).toHaveTextContent("По фильтрам:");
  expect(screen.getByText("Показано: 1–20 из 47")).toBeInTheDocument();
  expect(tableRows()).toHaveLength(21);
  expect(screen.getByRole("link",{name:"Открыть заявку №47, артикул LD-47"}))
   .toBeInTheDocument();
  expect(screen.queryByRole("link",{name:"Открыть заявку №27, артикул LD-27"}))
   .not.toBeInTheDocument();
  currentPage(1);
  expect(screen.getByRole("button",{name:"Предыдущая страница"})).toBeDisabled();
  expect(screen.getByRole("button",{name:"Следующая страница"})).toBeEnabled();
  const footer=screen.getByRole("contentinfo",{name:"Пагинация таблицы заявок"});
  // The shared Table UI component adds its own horizontal-scroll wrapper.
  const scroll=screen.getByRole("table").parentElement?.parentElement;
  expect(footer).not.toBe(scroll);
  expect(footer.previousElementSibling).toBe(scroll);
  expect(scroll).toHaveAttribute("data-task-table-scroll");
  // Three-column layout centers pagination against the entire footer width,
  // rather than the space left over after the count labels.
  expect(footer).toHaveClass("grid");
  expect(footer.className).toContain("sm:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)]");
  const navigation=within(footer).getByRole("navigation",{name:"Страницы таблицы заявок"});
  expect(navigation).toHaveClass("justify-self-center");
  expect(navigation).toHaveClass("sm:col-start-2");
  expect(within(navigation).getByRole("button",{name:"Страница 1"})).toHaveAttribute("aria-current","page");
 });
 it("navigates with arrows and numbered buttons, disabling unavailable directions",()=>{
  render(<TaskTable tasks={tasks} me={me}/>);
  go("Следующая страница");
  currentPage(2);
  expect(screen.getByText("Показано: 21–40 из 47")).toBeInTheDocument();
  expect(screen.getByRole("link",{name:"Открыть заявку №27, артикул LD-27"}))
   .toBeInTheDocument();
  go("Страница 3");
  currentPage(3);
  expect(tableRows()).toHaveLength(8);
  expect(screen.getByText("Показано: 41–47 из 47")).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Следующая страница"})).toBeDisabled();
  go("Предыдущая страница");
  currentPage(2);
 });
 it("keeps the selected page during rerenders and resets when filters change",()=>{
  const view=render(<TaskTable tasks={tasks} me={me} filterKey="all" totalCount={47}/>);
  go("Страница 3");
  currentPage(3);
  view.rerender(<TaskTable tasks={[...tasks]} me={me} filterKey="all" totalCount={47}/>);
  currentPage(3);
  view.rerender(<TaskTable tasks={tasks.slice(0,26)} me={me}
   filterKey="priority=High" totalCount={47}/>);
  currentPage(1);
  expect(tableRows()).toHaveLength(21);
  expect(screen.getByText("Показано: 1–20 из 26")).toBeInTheDocument();
 });
 it("clamps when live updates remove the final page and resets after sorting",()=>{
  const view=render(<TaskTable tasks={tasks} me={me} filterKey="all"/>);
  go("Страница 3");
  view.rerender(<TaskTable tasks={tasks.slice(0,23)} me={me} filterKey="all"/>);
  currentPage(2);
  expect(screen.getByText("Показано: 21–23 из 23")).toBeInTheDocument();
  go("Страница 1");
  go("Страница 2");
  fireEvent.click(screen.getByRole("button",{name:/№/}));
  currentPage(1);
  expect(screen.getByRole("link",{name:"Открыть заявку №1, артикул LD-1"}))
   .toBeInTheDocument();
 });
 it("still renders a footer with a zero-result filter and disabled arrows",()=>{
  render(<TaskTable tasks={[]} me={me} totalCount={47}/>);
  expect(screen.getByText("По выбранным фильтрам заявки не найдены.")).toBeInTheDocument();
  expect(screen.getByText("Показано: 0–0 из 0")).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Предыдущая страница"})).toBeDisabled();
  expect(screen.getByRole("button",{name:"Следующая страница"})).toBeDisabled();
 });
});
