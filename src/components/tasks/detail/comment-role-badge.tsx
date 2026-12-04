import { ROLE_LABELS } from "@/lib/labels";
import type { Profile } from "@/lib/types";

/** Current author role beside the name, shared by both comment views. */
export function CommentRoleBadge({ person, roleNames }: {
  person?: Profile | null;
  roleNames?:ReadonlyMap<string,string> | undefined;
}) {
  if (!person?.role) return null;
  const roleName = roleNames?.get(person.role)?.trim() || ROLE_LABELS[person.role] || person.role;
  return <span aria-label={`Роль: ${roleName}`}
    className="inline-flex max-w-full shrink-0 items-center rounded-md border border-border/70 bg-muted/40 px-1.5 py-0.5 text-[10px] font-medium leading-tight text-muted-foreground">
    {roleName}
  </span>;
}
