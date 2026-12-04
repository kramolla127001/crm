// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ThemeSync, resolveTheme, themeInitScript, useTheme } from "@/hooks/use-theme";

function ThemeProbe() {
  const { theme, preference, setPreference, toggle } = useTheme();
  return <>
    <output data-testid="resolved-theme">{theme}</output>
    <output data-testid="theme-preference">{preference}</output>
    <button type="button" onClick={() => setPreference("light")}>Светлая</button>
    <button type="button" onClick={() => setPreference("dark")}>Тёмная</button>
    <button type="button" onClick={toggle}>Переключить</button>
  </>;
}

const themeValue = () => screen.getByTestId("resolved-theme").textContent;
const preferenceValue = () => screen.getByTestId("theme-preference").textContent;

beforeEach(() => {
  window.localStorage.clear();
  document.documentElement.classList.remove("dark");
  document.documentElement.style.colorScheme = "";
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  window.localStorage.clear();
  document.documentElement.classList.remove("dark");
  document.documentElement.style.colorScheme = "";
});

describe("LD LATTE Light/Dark theme preferences", () => {
  it("supports exactly two explicit themes", () => {
    expect(resolveTheme("light")).toBe("light");
    expect(resolveTheme("dark")).toBe("dark");
    render(<><ThemeSync/><ThemeProbe/></>);
    expect(preferenceValue()).toBe("light");
    expect(screen.queryByRole("button", { name: "Системная" })).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Тёмная" }));
    expect(preferenceValue()).toBe("dark");
    expect(document.documentElement).toHaveClass("dark");
    expect(document.documentElement.style.colorScheme).toBe("dark");
    fireEvent.click(screen.getByRole("button", { name: "Светлая" }));
    expect(themeValue()).toBe("light");
    expect(document.documentElement).not.toHaveClass("dark");
  });

  it("keeps the explicit setting after a reload and ignores OS color scheme", () => {
    const mediaQuery = vi.fn(() => ({ matches: true }));
    Object.defineProperty(window, "matchMedia", {
      configurable:true, writable:true, value:mediaQuery,
    });
    window.localStorage.setItem("tm-theme", "light");
    render(<><ThemeSync/><ThemeProbe/></>);
    expect(themeValue()).toBe("light");
    expect(mediaQuery).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Переключить" }));
    expect(window.localStorage.getItem("tm-theme")).toBe("dark");
    expect(themeValue()).toBe("dark");
    cleanup();
    render(<><ThemeSync/><ThemeProbe/></>);
    expect(themeValue()).toBe("dark");
    expect(preferenceValue()).toBe("dark");
  });

  it("updates the app when another browser tab changes the theme", () => {
    render(<><ThemeSync/><ThemeProbe/></>);
    window.localStorage.setItem("tm-theme", "dark");
    act(() => window.dispatchEvent(new StorageEvent("storage", {
      key: "tm-theme", newValue: "dark",
    })));
    expect(themeValue()).toBe("dark");
    expect(preferenceValue()).toBe("dark");
  });

  it("initializes the saved theme synchronously before CSS/app rendering", () => {
    expect(themeInitScript).toContain("localStorage.getItem('tm-theme')");
    expect(themeInitScript).not.toContain("prefers-color-scheme");
    // Run precisely the inline script the root document puts first in <head>.
    const boot = new Function("localStorage", "document", themeInitScript);
    window.localStorage.setItem("tm-theme", "dark");
    boot(window.localStorage, document);
    expect(document.documentElement).toHaveClass("dark");
    expect(document.documentElement.style.colorScheme).toBe("dark");
    window.localStorage.setItem("tm-theme", "light");
    boot(window.localStorage, document);
    expect(document.documentElement).not.toHaveClass("dark");
    expect(document.documentElement.style.colorScheme).toBe("light");
    window.localStorage.setItem("tm-theme", "system");
    boot(window.localStorage, document);
    expect(document.documentElement).not.toHaveClass("dark");
  });
});
