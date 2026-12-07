import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const css = readFileSync(join(process.cwd(), "src", "styles.css"), "utf8");
const rootCode = readFileSync(join(process.cwd(), "src", "routes", "__root.tsx"), "utf8");
function scope(selector: "root" | "dark") {
  const pattern = selector === "root" ? /:root\s*\{([\s\S]*?)\}/ : /\.dark\s*\{([\s\S]*?)\}/;
  const block = css.match(pattern)?.[1];
  if (!block) throw new Error("Missing CRM theme block: " + selector);
  return block;
}
// Explicit reference values from design commit c5523c5, not derived from runtime CSS.
const light = {
  background:"#EDF2F6",foreground:"#172632",
  card:"#FAFCFD","card-foreground":"#172632",
  popover:"#FAFCFD","popover-foreground":"#172632",
  secondary:"#E4ECF2","secondary-foreground":"#445B6C",
  muted:"#EAF0F5","muted-foreground":"#4E6475","text-secondary":"#445B6C",
  border:"#C6D3DD","border-subtle":"#D7E1E9",input:"#94A9B9",
  sidebar:"#E4ECF2","sidebar-foreground":"#172632",
  "sidebar-border":"#C6D3DD",
  primary:"#3B5871","primary-foreground":"#EDF2F6",
  "primary-hover":"#304A62","primary-active":"#263D52",
  "accent-hover":"#304A62","accent-active":"#263D52",
  accent:"#DCE7EF","accent-border":"#9BB1C2",
  destructive:"#765568","destructive-foreground":"#FFFFFF",
  "accent-foreground":"#3B5871",
  success:"#376667",warning:"#655B78",info:"#3A6080",danger:"#765568",
};
const dark = {
  background:"#15232F",foreground:"#EDF2F6",
  card:"#1F303F","card-foreground":"#EDF2F6",
  popover:"#263949","popover-foreground":"#EDF2F6",
  secondary:"#293D4E","secondary-foreground":"#C2D3E0",
  muted:"#243544","muted-foreground":"#ABBFCE","text-secondary":"#C2D3E0",
  border:"#435868","border-subtle":"#324656",input:"#607788",
  sidebar:"#192936","sidebar-foreground":"#EDF2F6",
  "sidebar-border":"#435868",
  primary:"#A1BBCE","primary-foreground":"#172632",
  "primary-hover":"#B9CFDF","primary-active":"#8DAABF",
  "accent-hover":"#B9CFDF","accent-active":"#8DAABF",
  accent:"#314858","accent-border":"#566F83",
  destructive:"#D4B2C4","destructive-foreground":"#172632",
  "accent-foreground":"#EDF2F6",
  success:"#96C3C1",warning:"#BEB4D2",info:"#A4C3DD",danger:"#D4B2C4",
};

describe("Approved muted-blue CRM palette", () => {
  it.each([
    ["light",light],
    ["dark",dark],
  ] as const)("uses the exact design values in %s mode", (theme,values) => {
    const declarations = scope(theme === "light" ? "root" : "dark");
    for (const [name,color] of Object.entries(values))
      expect(declarations, name).toContain(`--${name}: ${color};`);
  });
  it("uses the exact translucent top bar in both themes", () => {
    expect(scope("root")).toContain("--topbar: rgba(237,242,246,0.94);");
    expect(scope("dark")).toContain("--topbar: rgba(17,31,43,0.94);");
    expect(css).toContain("--color-topbar: var(--topbar);");
  });
  it("routes semantic component colors through one pair of CSS theme blocks", () => {
    expect(css.match(/^\.dark\s*\{/gm)).toHaveLength(1);
    expect(css).not.toContain("oklch(");
    for(const semantic of ["primary","primary-foreground","secondary","muted",
     "card","popover","border","border-subtle","text-secondary","input",
     "sidebar","success","warning","info","danger","tone-success","tone-warn",
     "tone-info","tone-danger","accent-hover","accent-active","accent-border"]) {
      expect(css,semantic).toContain(`--color-${semantic}: var(--${semantic});`);
    }
  });
  it("executes saved-theme initialization in head before stylesheet links", () => {
    const script = rootCode.indexOf("<script dangerouslySetInnerHTML={{ __html: themeInitScript }}");
    const headContent = rootCode.indexOf("<HeadContent />");
    expect(script).toBeGreaterThan(0);
    expect(headContent).toBeGreaterThan(script);
  });
});
