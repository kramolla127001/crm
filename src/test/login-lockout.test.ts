import {describe,expect,it} from "vitest";
import {loginNotice} from "@/lib/login-lockout";

describe("Progressive account lockout notices",()=>{
 it("explains source throttling without claiming the employee account is locked",()=>{
  const notice=loginNotice({message:"Too many attempts",code:"LOGIN_RATE_LIMITED",
   details:{retry_after:123}});
  expect(notice.title).toBe("Слишком много попыток входа");
  expect(notice.message).toContain("3 мин");
  expect(notice.message).toContain("не блокируется");
  expect(notice.locked).toBe(false);
 });
 it("explains remaining attempts before the first lock",()=>{
  const notice=loginNotice({message:"Неверный логин или пароль.",code:"INVALID_CREDENTIALS",
   details:{failed_logins:3,remaining_attempts:1}});
  expect(notice.title).toBe("Неверный логин или пароль");
  expect(notice.message).toContain("осталось 1 попытка");
  expect(notice.message).toBe("До блокировки на 1 час осталось 1 попытка.");
  expect(notice.locked).toBe(false);
 });
 it("shows a local unlock timestamp after the fourth failed attempt",()=>{
  const notice=loginNotice({message:"",code:"ACCOUNT_LOCKED_TEMP",
   details:{failed_logins:4,locked_until:"2026-11-24T18:00:00+00:00"}});
  expect(notice.title).toBe("Вход временно заблокирован");
  expect(notice.message).toContain("4 неудачных попыток");
  expect(notice.message).toContain("Повторите вход после");
  expect(notice.message).toContain("суперпользователю или техническому специалисту");
  expect(notice.locked).toBe(true);
 });
 it("identifies the longer fifth-attempt lock",()=>{
  const notice=loginNotice({message:"",code:"ACCOUNT_LOCKED_TEMP",
   details:{failed_logins:5,locked_until:"2026-11-24T18:00:00Z"}});
  expect(notice.message).toContain("5 неудачных попыток");
  expect(notice.locked).toBe(true);
 });
 it("explains the permanent lock and required technician assistance",()=>{
  const notice=loginNotice({message:"",code:"ACCOUNT_LOCKED_PERMANENT",
   details:{failed_logins:6,permanent:true}});
  expect(notice.title).toContain("бессрочно");
  expect(notice.message).toContain("суперпользователю или техническому специалисту");
  expect(notice.locked).toBe(true);
 });
 it("preserves an ordinary server error",()=>{
  const notice=loginNotice({message:"Сервер временно недоступен"});
  expect(notice.message).toBe("Сервер временно недоступен");
 });
});
