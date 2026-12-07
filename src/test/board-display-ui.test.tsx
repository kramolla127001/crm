// @vitest-environment jsdom
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {BoardDisplaySettings} from "@/components/boards/board-display-settings";
import {gateway} from "@/lib/local-client";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const mock=vi.mocked(gateway);
const revision="9007199254740993";
const refresh=vi.fn(async()=>{});
beforeEach(()=>{mock.mockReset();refresh.mockClear();});
afterEach(cleanup);
describe("board presentation settings",()=>{
 it("saves only selected optional fields and refreshes",async()=>{
  mock.mockResolvedValue({card_fields:["stage_name"],configuration_revision:"9007199254740994"} as never);
  render(<BoardDisplaySettings boardId="board" display={{card_fields:["number","stage_name"],configuration_revision:revision}} disabled={false} onRefresh={refresh}/>);
  fireEvent.click(screen.getByText("Поля карточек"));
  const button=screen.getByRole("button",{name:"Сохранить поля"});expect(button).toBeDisabled();
  fireEvent.click(screen.getByRole("checkbox",{name:"Номер заявки"}));
  expect(button).toBeEnabled();fireEvent.click(button);
  await waitFor(()=>expect(refresh).toHaveBeenCalledTimes(1));
  expect(mock).toHaveBeenCalledWith("crm_board_display_set",{board_id:"board",configuration_revision:revision,card_fields:["stage_name"]});
 });
 it("does not allow viewers to save",()=>{
  render(<BoardDisplaySettings boardId="board" display={{card_fields:["number"]}} disabled={false} onRefresh={refresh}/>);
  fireEvent.click(screen.getByText("Поля карточек"));
  expect(screen.getByRole("checkbox",{name:"Номер заявки"})).toBeDisabled();
  expect(screen.getByRole("button",{name:"Сохранить поля"})).toBeDisabled();
  expect(mock).not.toHaveBeenCalled();
 });
 it("prevents repeat mutation after uncertain error",async()=>{
  mock.mockRejectedValue(new Error("Network uncertainty"));
  render(<BoardDisplaySettings boardId="board" display={{card_fields:["number"],configuration_revision:revision}} disabled={false} onRefresh={refresh}/>);
  fireEvent.click(screen.getByText("Поля карточек"));
  fireEvent.click(screen.getByRole("checkbox",{name:"Номер заявки"}));
  const button=screen.getByRole("button",{name:"Сохранить поля"});fireEvent.click(button);
  await screen.findByText("Network uncertainty");expect(button).toBeDisabled();
  fireEvent.click(button);expect(mock).toHaveBeenCalledTimes(1);
  fireEvent.click(screen.getByRole("button",{name:"Обновить настройки"}));expect(refresh).toHaveBeenCalledTimes(1);
 });
});
