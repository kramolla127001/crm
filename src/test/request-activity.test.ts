import {describe,it,expect,vi} from "vitest";
import {listParticipants,setParticipant,listRequestHistory,eventLabel} from "@/lib/api/requests";
import {gateway} from "@/lib/local-client";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
describe("request participants and history",()=>{
 it("uses explicit scoped operations and string revisions",async()=>{
  const revision="9007199254740993";
  await listParticipants("q",50);
  expect(gateway).toHaveBeenLastCalledWith("crm_request_participants",{request_id:"q",limit:50,offset:50});
  await setParticipant("q",revision,"u",false);
  expect(gateway).toHaveBeenLastCalledWith("crm_request_participant_set",{request_id:"q",revision,user_id:"u",active:false});
  await listRequestHistory("q",revision);
  expect(gateway).toHaveBeenLastCalledWith("crm_request_history",{request_id:"q",limit:50,before:revision});
 });
 it("labels participant and lifecycle events",()=>{
  expect(eventLabel("request.participant.added")).toBe("Участник назначен");
  expect(eventLabel("request.participant.removed")).toBe("Участник исключён");
  expect(eventLabel("request.transitioned")).toBe("Этап изменён");
 });
});
