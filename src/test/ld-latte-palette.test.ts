import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const css = readFileSync(join(process.cwd(), "src", "styles.css"), "utf8");
const rootCode = readFileSync(join(process.cwd(), "src", "routes", "__root.tsx"), "utf8");
function scope(selector: "root" | "dark") {
  const pattern = selector === "root" ? /:root\s*\{([\s\S]*?)\}/ : /\.dark\s*\{([\s\S]*?)\}/;
  const block = css.match(pattern)?.[1];
  if (!block) throw new Error("Missing LD LATTE theme block: " + selector);
  return block;
}
const light = {
  background:"#EEECE0",foreground:"#171717",
  card:"#FFFEFA","card-foreground":"#171717",
  popover:"#FFFEFA","popover-foreground":"#171717",
  secondary:"#F5F1E9","secondary-foreground":"#5A554B",
  muted:"#F7F3EB","muted-foreground":"#666056","text-secondary":"#5A554B",
  border:"#D8D1C5","border-subtle":"#E6DFD3",input:"#CFC5B6",
  sidebar:"#F5F1E9","sidebar-foreground":"#171717",
  "sidebar-border":"#D8D1C5",
  primary:"#4F0005","primary-foreground":"#EEECE0",
  "primary-hover":"#6B1018","primary-active":"#270100",
  "accent-hover":"#6B1018","accent-active":"#270100",
  accent:"#F3E5E0","accent-border":"#D5B6AB",
  destructive:"#B3363E","destructive-foreground":"#FFFFFF",
  "accent-foreground":"#4F0005",
  success:"#287A55",warning:"#946200",info:"#3568A8",danger:"#B3363E",
};
const dark = {
  background:"#171717",foreground:"#EEECE0",
  card:"#252020","card-foreground":"#EEECE0",
  popover:"#292323","popover-foreground":"#EEECE0",
  secondary:"#302929","secondary-foreground":"#CFC4B9",
  muted:"#242020","muted-foreground":"#B8AEA4","text-secondary":"#CFC4B9",
  border:"#55453D","border-subtle":"#3C322D",input:"#66544B",
  sidebar:"#1C1A19","sidebar-foreground":"#EEECE0",
  "sidebar-border":"#55453D",
  primary:"#9F8151","primary-foreground":"#171717",
  "primary-hover":"#C2A674","primary-active":"#8E7247",
  "accent-hover":"#C2A674","accent-active":"#8E7247",
  accent:"#3A2F26","accent-border":"#715B40",
  destructive:"#ED7B81","destructive-foreground":"#171717",
  "accent-foreground":"#EEECE0",
  success:"#6FC69A",warning:"#F2C14E",info:"#82B4E8",danger:"#ED7B81",
};

describe("Official LD LATTE palette", () => {
  it.each([
    ["light",light],
    ["dark",dark],
  ] as const)("uses the exact design values in %s mode", (theme,values) => {
    const declarations = scope(theme === "light" ? "root" : "dark");
    for (const [name,color] of Object.entries(values))
      expect(declarations, name).toContain(`--${name}: ${color};`);
  });
  it("uses the exact translucent top bar in both themes", () => {
    expect(scope("root")).toContain("--topbar: rgba(238,236,224,0.94);");
    expect(scope("dark")).toContain("--topbar: rgba(23,23,23,0.94);");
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
