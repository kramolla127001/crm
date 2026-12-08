import { QueryClient } from "@tanstack/react-query";
import { createRouter, rootRouteId } from "@tanstack/react-router";
import { describe, expect, it } from "vitest";

import { routeTree } from "@/routeTree.gen";

// Match routes without running loaders or rendering: loaders may need a server or
// network the test run lacks, and jsdom never loads the stylesheets React waits on.
describe("App routing", () => {
  it("matches a page for / instead of falling back to not found", () => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });

    const matches = router.matchRoutes("/");

    expect(matches.at(-1)?.routeId).not.toBe(rootRouteId);
  });
  it("matches the canonical settings and request workspaces", () => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });
    for (const route of ["settings", "requests", "processes", "roles", "organization", "admin-audit", "system-settings", "canonical-analytics"]) {
      expect(router.matchRoutes("/"+route).at(-1)?.routeId).toBe("/_app/"+route);
    }
  });
  it("matches the canonical board route separately from legacy boards", () => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });
    expect(router.matchRoutes("/canonical-boards").at(-1)?.routeId).toBe("/_app/canonical-boards");
    expect(router.matchRoutes("/boards").at(-1)?.routeId).toBe("/_app/boards");
  });
});
