// @vitest-environment jsdom
import {afterEach,describe,expect,it} from "vitest";
import {cleanup,render,screen} from "@testing-library/react";
import {TaskModalLayout} from "@/components/tasks/detail/task-modal-layout";

afterEach(cleanup);

describe("Task modal full-height sidebar and bottom activity dock",()=>{
 it("keeps the dock inside the left content column, not under the details rail",()=>{
  render(<TaskModalLayout
    activityDock={<nav aria-label="История, Комментарии, Логи">Меню активности</nav>}
    rail={<aside aria-label="Сведения заявки">Сведения</aside>}>
    <section>Этапы заявки</section>
   </TaskModalLayout>);
  const main=screen.getByRole("main");
  const dock=screen.getByRole("region",{name:"Нижнее меню заявки"});
  const rail=screen.getByRole("complementary",{name:"Сведения заявки"});
  const primary=main.parentElement;
  expect(primary).toHaveAttribute("data-task-primary-column");
  expect(primary).toContainElement(main);
  expect(primary).toContainElement(dock);
  expect(primary).not.toContainElement(rail);
  expect(primary?.parentElement).toContainElement(rail);
  expect(primary?.className).toContain("flex-col");
  expect(dock.className).toContain("shrink-0");
  expect(main.className).toContain("overflow-y-auto");
  expect(main.className).toContain("flex-1");
 });
 it("leaves the details rail beside the entire left column, including its dock",()=>{
  render(<TaskModalLayout activityDock={<p>История</p>}
   rail={<aside aria-label="Редактирование сведений">Редактирование</aside>}>
   <p>Содержимое заявки</p>
  </TaskModalLayout>);
  const primary=screen.getByRole("main").parentElement!;
  const dock=screen.getByRole("region",{name:"Нижнее меню заявки"});
  const rail=screen.getByRole("complementary",{name:"Редактирование сведений"});
  expect(primary.nextElementSibling).toBe(rail);
  expect(primary.lastElementChild).toBe(dock);
 });
 it("still shows the main scrollable content without a dock or rail",()=>{
  render(<TaskModalLayout><p>Заявка загружается</p></TaskModalLayout>);
  expect(screen.getByRole("main")).toHaveTextContent("Заявка загружается");
  expect(screen.queryByRole("region",{name:"Нижнее меню заявки"})).not.toBeInTheDocument();
  expect(screen.queryByRole("complementary")).not.toBeInTheDocument();
 });
});
