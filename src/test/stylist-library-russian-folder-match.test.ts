import {describe,expect,it} from "vitest";
import {
 folderForRussianCategory,normalizeRussianFolderName,
} from "../../supabase/functions/crm-gateway/stylist-library-category";

const folders=[
 {path:"Dress",name:"Платье",storage_name:"Dress"},
 {path:"Jeans",name:"Джинсы",storage_name:"Jeans"},
 {path:"Shorts",name:"Шорты",storage_name:"Shorts"},
 {path:"Skirt",name:"Юбка",storage_name:"Skirt"},
];

describe("Category to folder matching uses only Russian labels",()=>{
 it("opens the original storage path when Russian category equals folder name",()=>{
  expect(folderForRussianCategory("Платье",folders)).toBe("Dress");
  expect(folderForRussianCategory("Джинсы",folders)).toBe("Jeans");
  expect(folderForRussianCategory("Шорты",folders)).toBe("Shorts");
  expect(folderForRussianCategory("Юбка",folders)).toBe("Skirt");
 });
 it("never matches by English Storage path",()=>{
  expect(folderForRussianCategory("Dress",folders)).toBeNull();
  expect(folderForRussianCategory("Jeans",folders)).toBeNull();
  expect(folderForRussianCategory("nonexistent",folders)).toBeNull();
 });
 it("uses case, Unicode normalization and whitespace-insensitive Russian comparison",()=>{
  expect(normalizeRussianFolderName("  ПЛАТЬЕ  ")).toBe("платье");
  expect(folderForRussianCategory("  платье ",folders)).toBe("Dress");
  expect(folderForRussianCategory("ДЖИНСЫ",folders)).toBe("Jeans");
  expect(folderForRussianCategory("ШОРТЫ",folders)).toBe("Shorts");
  expect(folderForRussianCategory("юБкА",folders)).toBe("Skirt");
 });
 it("never guesses when multiple folders have the same Russian label",()=>{
  expect(folderForRussianCategory("Платье",[
   {name:"Платье",path:"Dress"},{name:"Платье",path:"Dresses"},
  ])).toBeNull();
  expect(folderForRussianCategory("платье",[
   {name:"Платье",path:"Dress"},{name:"ПЛАТЬЕ",path:"Dresses"},
  ])).toBeNull();
 });
 it("uses exact Russian matching ahead of any other spelling variant",()=>{
  expect(folderForRussianCategory("Платье",[
   {name:"Платье",path:"Dress"},{name:"платье",path:"Dresses"},
  ])).toBe("Dress");
 });
 it("returns root when the category is absent or only an English import label",()=>{
  expect(folderForRussianCategory(null,folders)).toBeNull();
  expect(folderForRussianCategory("",folders)).toBeNull();
  expect(folderForRussianCategory(" ",folders)).toBeNull();
 });
});
