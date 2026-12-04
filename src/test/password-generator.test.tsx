// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {useState} from "react";
import {generateSecurePassword} from "@/lib/password-generator";
import {PasswordGeneratorField} from "@/components/admin/password-generator-field";
import {toast} from "@/lib/toast";

vi.mock("@/lib/toast",()=>({toast:{success:vi.fn(),error:vi.fn()}}));
afterEach(()=>{cleanup();vi.clearAllMocks();vi.unstubAllGlobals();});

describe("cryptographically secure staff password generator",()=>{
 it("generates valid 20-character credentials including all character classes",()=>{
  const passwords=Array.from({length:64},()=>generateSecurePassword());
  for(const password of passwords){
   expect(password).toHaveLength(20);
   expect(password).toMatch(/[a-z]/);
   expect(password).toMatch(/[A-Z]/);
   expect(password).toMatch(/[0-9]/);
   expect(password).toMatch(/[!@#$%*_-]/);
  }
  expect(new Set(passwords).size).toBeGreaterThan(60);
 });
 it("honours password length rules and never uses an insecure RNG fallback",()=>{
  expect(generateSecurePassword(10)).toHaveLength(10);
  expect(generateSecurePassword(256)).toHaveLength(256);
  expect(()=>generateSecurePassword(9)).toThrow();
  expect(()=>generateSecurePassword(257)).toThrow();
  vi.stubGlobal("crypto",undefined);
  expect(()=>generateSecurePassword()).toThrow("Нет безопасного генератора");
 });
});

function Form({label="Пароль от 10 символов"}:{label?:string}){
 const [value,setValue]=useState("");
 return <PasswordGeneratorField label={label} value={value} onChange={setValue}/>;
}
describe("shared staff creation and password reset field",()=>{
 it.each(["Пароль от 10 символов","Новый пароль сотрудника"])(
  "generates and reveals a password for %s, supporting manual edits",(label)=>{
   render(<Form label={label}/>);
   const input=screen.getByLabelText(label) as HTMLInputElement;
   expect(input).toHaveAttribute("type","password");
   fireEvent.click(screen.getByRole("button",{name:"Сгенерировать пароль"}));
   expect(input.value).toHaveLength(20);
   expect(input).toHaveAttribute("type","text");
   expect(screen.getByText(/Сгенерирован надёжный пароль/)).toBeInTheDocument();
   fireEvent.click(screen.getByRole("button",{name:"Скрыть пароль"}));
   expect(input).toHaveAttribute("type","password");
   fireEvent.change(input,{target:{value:"my-manual-password-123"}});
   expect(input.value).toBe("my-manual-password-123");
   expect(screen.queryByText(/Сгенерирован надёжный пароль/)).not.toBeInTheDocument();
  }
 );
 it("copies only after an explicit click, without putting the password in a toast",async()=>{
  const writeText=vi.fn().mockResolvedValue(undefined);
  vi.stubGlobal("navigator",{clipboard:{writeText}});
  render(<Form/>);
  fireEvent.click(screen.getByRole("button",{name:"Сгенерировать пароль"}));
  const input=screen.getByLabelText("Пароль от 10 символов") as HTMLInputElement;
  expect(writeText).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button",{name:"Скопировать пароль"}));
  await waitFor(()=>expect(writeText).toHaveBeenCalledWith(input.value));
  expect(toast.success).toHaveBeenCalledWith("Пароль скопирован");
 });
 it("disables all actions while an account operation is saving",()=>{
  render(<PasswordGeneratorField label="Новый пароль сотрудника" value="secretpassword"
   onChange={vi.fn()} disabled/>);
  expect(screen.getByRole("button",{name:"Сгенерировать пароль"})).toBeDisabled();
  expect(screen.getByRole("button",{name:"Скопировать пароль"})).toBeDisabled();
  expect(screen.getByRole("button",{name:"Показать пароль"})).toBeDisabled();
 });
});
