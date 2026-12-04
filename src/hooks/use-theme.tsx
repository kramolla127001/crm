import { useCallback, useEffect, useState } from "react";

/** LD LATTE supports exactly two explicit themes: Light and Dark. */
export type Theme = "light" | "dark";
export type ThemePreference = Theme;

const KEY = "tm-theme";
const CHANGE_EVENT = "tm-theme-change";
let ephemeralPreference: Theme | null = null;

export function resolveTheme(preference: Theme): Theme {
  return preference;
}

function readPreference(): Theme {
  if (ephemeralPreference !== null) return ephemeralPreference;
  if (typeof window === "undefined") return "light";
  try {
    return window.localStorage.getItem(KEY) === "dark" ? "dark" : "light";
  } catch {
    return "light";
  }
}

function applyTheme(): Theme {
  const theme = readPreference();
  document.documentElement.classList.toggle("dark", theme === "dark");
  document.documentElement.style.colorScheme = theme;
  window.dispatchEvent(new Event(CHANGE_EVENT));
  return theme;
}

/**
 * Synchronous, render-blocking initialization in <head>, before app CSS.
 * A missing, obsolete "system" or invalid value resolves to Light.
 */
export const themeInitScript = `(function(){
  var theme='light';
  try{theme=localStorage.getItem('${KEY}')==='dark'?'dark':'light'}catch(e){}
  document.documentElement.classList.toggle('dark',theme==='dark');
  document.documentElement.style.colorScheme=theme;
})();`;

export function ThemeSync() {
  useEffect(() => {
    const onStorageChange = (event: StorageEvent) => {
      if (event.key === KEY || event.key === null) applyTheme();
    };
    applyTheme();
    window.addEventListener("storage", onStorageChange);
    return () => window.removeEventListener("storage", onStorageChange);
  }, []);
  return null;
}

export function useTheme() {
  const [theme, setTheme] = useState<Theme>(() =>
    typeof document === "undefined" ? "light" :
      document.documentElement.classList.contains("dark") ? "dark" : "light",
  );
  const [preference, setStoredPreference] = useState<ThemePreference>(readPreference);

  useEffect(() => {
    const sync = () => {
      setTheme(document.documentElement.classList.contains("dark") ? "dark" : "light");
      setStoredPreference(readPreference());
    };
    window.addEventListener(CHANGE_EVENT, sync);
    sync();
    return () => window.removeEventListener(CHANGE_EVENT, sync);
  }, []);

  const setPreference = useCallback((next: ThemePreference) => {
    try {
      window.localStorage.setItem(KEY, next);
      ephemeralPreference = null;
    } catch {
      ephemeralPreference = next;
    }
    applyTheme();
  }, []);

  const toggle = useCallback(() => {
    setPreference(document.documentElement.classList.contains("dark") ? "light" : "dark");
  }, [setPreference]);

  return { theme, preference, setPreference, toggle };
}
