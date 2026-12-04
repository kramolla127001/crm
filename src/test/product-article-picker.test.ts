// @vitest-environment jsdom
import {createElement,createRef} from "react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {ProductArticlePicker,sanitizeProductArticle} from "@/components/tasks/product-article-picker";

const mocks=vi.hoisted(()=>({suggest:vi.fn()}));
vi.mock("@/lib/api",()=>({searchCatalogProducts:mocks.suggest}));
afterEach(()=>{cleanup();mocks.suggest.mockReset();});

describe("catalog article filtering",()=>{
 it("preserves Cyrillic, Latin, numbers and article punctuation",()=>{
  expect(sanitizeProductArticle("  АБ-123_45/1.X")).toBe("АБ-123_45/1.X");
 });
 it("removes unsupported symbols without removing valid input",()=>{
  expect(sanitizeProductArticle("LD#42🔥!@")).toBe("LD42");
  expect(sanitizeProductArticle(" A   B ")).toBe("A B ");
 });
 it("limits long articles",()=>{
  expect(sanitizeProductArticle("A".repeat(110))).toHaveLength(100);
 });
});

describe("catalog article suggestions",()=>{
 const products=Array.from({length:16},(_,index)=>({
  id:"product-"+index,article:"LD-"+String(index).padStart(3,"0"),
  product_url:"https://example.com/"+index,category:"Dress",
 }));
 it("opens on focus with an empty article and shows every returned catalog product",async()=>{
  mocks.suggest.mockResolvedValue(products);
  const onSelect=vi.fn();
  render(createElement(ProductArticlePicker,{
   value:"",selected:null,onChange:vi.fn(),onSelect,
   inputRef:createRef<HTMLInputElement>(),
  }));
  const input=screen.getByRole("combobox");
  expect(screen.queryByRole("listbox")).not.toBeInTheDocument();
  fireEvent.focus(input);
  expect(input).toHaveAttribute("aria-expanded","true");
  await waitFor(()=>expect(mocks.suggest).toHaveBeenCalledWith(""));
  const options=await screen.findAllByRole("option");
  expect(options).toHaveLength(products.length);
  fireEvent.click(options.at(-1)!);
  expect(onSelect).toHaveBeenCalledWith(products.at(-1));
  expect(screen.queryByRole("listbox")).not.toBeInTheDocument();
 });
 it("reopens suggestions when the selected article is clicked again",async()=>{
  mocks.suggest.mockResolvedValue([products[0]]);
  render(createElement(ProductArticlePicker,{
   value:products[0]!.article,selected:products[0]!,onChange:vi.fn(),
   onSelect:vi.fn(),inputRef:createRef<HTMLInputElement>(),
  }));
  fireEvent.click(screen.getByRole("combobox"));
  await waitFor(()=>expect(mocks.suggest).toHaveBeenCalledWith(products[0]!.article));
  expect(await screen.findAllByRole("option")).toHaveLength(1);
 });
 it("shows a useful message when the catalog has no active products",async()=>{
  mocks.suggest.mockResolvedValue([]);
  render(createElement(ProductArticlePicker,{
   value:"",selected:null,onChange:vi.fn(),onSelect:vi.fn(),
   inputRef:createRef<HTMLInputElement>(),
  }));
  fireEvent.focus(screen.getByRole("combobox"));
  expect(await screen.findByText("В каталоге нет доступных товаров")).toBeInTheDocument();
  expect(screen.queryByRole("option")).not.toBeInTheDocument();
 });
 it("filters suggestions after typing and reopens by clicking after Escape",async()=>{
  mocks.suggest.mockImplementation(async(query:string)=>
   query?[products[1]]:products);
  const props={
   value:"",selected:null,onChange:vi.fn(),onSelect:vi.fn(),
   inputRef:createRef<HTMLInputElement>(),
  };
  const view=render(createElement(ProductArticlePicker,props));
  const input=screen.getByRole("combobox");
  fireEvent.focus(input);
  await screen.findAllByRole("option");
  fireEvent.keyDown(input,{key:"Escape"});
  expect(screen.queryByRole("listbox")).not.toBeInTheDocument();
  fireEvent.click(input);
  expect(screen.getByRole("listbox")).toBeInTheDocument();
  view.rerender(createElement(ProductArticlePicker,{...props,value:"LD-001"}));
  await waitFor(()=>expect(mocks.suggest).toHaveBeenLastCalledWith("LD-001"));
  await waitFor(()=>expect(screen.getAllByRole("option")).toHaveLength(1));
 });
});
