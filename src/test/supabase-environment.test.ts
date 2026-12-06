import { afterEach, describe, expect, it, vi } from "vitest";

describe("Supabase environment isolation", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.resetModules();
  });

  it("uses only the explicitly configured environment", async () => {
    vi.stubEnv("VITE_SUPABASE_URL", "https://isolated-test.invalid");
    vi.stubEnv("VITE_SUPABASE_PUBLISHABLE_KEY", "isolated-test-key");
    vi.resetModules();
    const config = await import("@/lib/supabase");
    expect(config.SUPABASE_URL).toBe("https://isolated-test.invalid");
    expect(config.SUPABASE_PUBLISHABLE_KEY).toBe("isolated-test-key");
  });

  it.each([
    "VITE_SUPABASE_URL",
    "VITE_SUPABASE_PUBLISHABLE_KEY",
  ])("rejects missing %s instead of falling back", async (name) => {
    vi.stubEnv(name, undefined);
    vi.resetModules();
    await expect(import("@/lib/supabase")).rejects.toThrow(name);
  });

  it.each([
    "VITE_SUPABASE_URL",
    "VITE_SUPABASE_PUBLISHABLE_KEY",
  ])("rejects blank %s instead of falling back", async (name) => {
    vi.stubEnv(name, "  ");
    vi.resetModules();
    await expect(import("@/lib/supabase")).rejects.toThrow(name);
  });
});
