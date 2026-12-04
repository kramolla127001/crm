import {describe,expect,it} from "vitest";
import {requiresTaskVersion} from "@/lib/task-action-version";

describe("Optimistic version guards for task actions",()=>{
  it.each(["route_styling","update_testing_notes","update","deadline","change_status","edit_dates"] as const)(
    "includes expected_version in %s requests",action=>{
      expect(requiresTaskVersion(action)).toBe(true);
    },
  );

  it.each(["claim","claim_stylist","set_stylist","submit_ai","finish_stylist"] as const)(
    "does not impose a new version constraint on %s",action=>{
      expect(requiresTaskVersion(action)).toBe(false);
    },
  );
});
