import { Search, X } from "lucide-react";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";
import { Switch } from "@/components/ui/switch";
import { Label } from "@/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { PRIORITY_LABELS } from "@/lib/labels";
import { MAIN_STATUS_LABELS } from "@/lib/workflow-columns";
import { PRIORITIES, MAIN_STATUSES, type Category, type Profile, type MainStatus } from "@/lib/types";
import type { TaskFilters } from "@/lib/filters";
import { personName } from "@/lib/format";

const ALL = "__all";

function FilterSelect({
  value,
  onChange,
  placeholder,
  options,
}: {
  value?: string | undefined;
  onChange: (v: string | undefined) => void;
  placeholder: string;
  options: { value: string; label: string }[];
}) {
  return (
    <Select value={value ?? ALL} onValueChange={(v) => onChange(v === ALL ? undefined : v)}>
      <SelectTrigger className="h-8 w-full text-xs sm:w-40">
        <SelectValue placeholder={placeholder} />
      </SelectTrigger>
      <SelectContent>
        <SelectItem value={ALL}>{placeholder}</SelectItem>
        {options.map((o) => (
          <SelectItem key={o.value} value={o.value}>
            {o.label}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  );
}

export function TaskFiltersBar({
  filters,
  onChange,
  categories,
  profiles,
  showStatus,
  statusOptions,
}: {
  filters: TaskFilters;
  onChange: (patch: Partial<TaskFilters>) => void;
  categories: Category[];
  profiles: Profile[];
  showStatus: boolean;
  statusOptions?: readonly MainStatus[] | undefined;
}) {
  const initiators = profiles.filter((p) => ["sales_manager", "sales_head", "production_head"].includes(p.role));
  const executors = profiles.filter((p) => ["creator", "stylist", "designer"].includes(p.role));
  const hasAny =
    filters.number || filters.ld || filters.category || filters.status || filters.initiator ||
    filters.executor || filters.priority || filters.deadline || filters.showClosed;

  return (
    <div className="flex min-w-0 flex-col gap-2">
      <div className="flex flex-wrap items-center gap-2">
      <div className="relative w-full sm:w-28">
        <Search className="pointer-events-none absolute left-2 top-2 size-4 text-muted-foreground" />
        <Input
          className="h-8 pl-7 text-xs"
          placeholder="№"
          inputMode="numeric"
          value={filters.number ?? ""}
          onChange={(e) => onChange({ number: e.target.value || undefined })}
        />
      </div>
      <Input
        className="h-8 w-full text-xs sm:w-36"
        placeholder="Артикул"
        value={filters.ld ?? ""}
        onChange={(e) => onChange({ ld: e.target.value || undefined })}
      />
      <FilterSelect
        placeholder="Все категории"
        value={filters.category}
        onChange={(v) => onChange({ category: v })}
        options={categories.map((c) => ({ value: c.id, label: c.name }))}
      />
      {showStatus && (
        <FilterSelect
          placeholder="Все статусы"
          value={filters.status}
          onChange={(v) => onChange({ status: v as TaskFilters["status"] })}
          options={(statusOptions ?? MAIN_STATUSES).map((s) => ({ value: s, label: MAIN_STATUS_LABELS[s] }))}
        />
      )}
      <FilterSelect
        placeholder="Любой инициатор"
        value={filters.initiator}
        onChange={(v) => onChange({ initiator: v })}
        options={initiators.map((p) => ({ value: p.id, label: personName(p) }))}
      />
      <FilterSelect
        placeholder="Любой исполнитель"
        value={filters.executor}
        onChange={(v) => onChange({ executor: v })}
        options={executors.map((p) => ({ value: p.id, label: personName(p) }))}
      />
      <FilterSelect
        placeholder="Любой приоритет"
        value={filters.priority}
        onChange={(v) => onChange({ priority: v as TaskFilters["priority"] })}
        options={PRIORITIES.map((p) => ({ value: p, label: PRIORITY_LABELS[p] }))}
      />
      <FilterSelect
        placeholder="Любой дедлайн"
        value={filters.deadline}
        onChange={(v) => onChange({ deadline: v as TaskFilters["deadline"] })}
        options={[
          { value: "overdue", label: "Просрочено" },
          { value: "today", label: "До конца дня" },
          { value: "week", label: "В течение 7 дней" },
          { value: "none", label: "Без дедлайна" },
        ]}
      />
      </div>
      {/* Keep the actions row at a constant height with or without Reset. */}
      <div className="flex h-8 min-w-0 items-center gap-3">
        <div className="flex h-8 shrink-0 items-center gap-2 px-1">
          <Switch id="closed" checked={!!filters.showClosed} onCheckedChange={(v) => onChange({ showClosed: v || undefined })} />
          <Label htmlFor="closed" className="text-xs text-muted-foreground">Закрытые</Label>
        </div>
      {hasAny && (
        <Button
          variant="ghost"
          size="sm"
          className="h-8 shrink-0 text-xs"
          onClick={() =>
            onChange({
              number: undefined, ld: undefined, category: undefined, status: undefined,
              initiator: undefined, executor: undefined, priority: undefined, deadline: undefined,
              showClosed: undefined,
            })
          }
        >
          <X /> Сбросить
        </Button>
      )}
      </div>
    </div>
  );
}
