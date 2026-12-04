import { useState } from "react";
import { CalendarDays, ChevronDown, ChevronLeft, ChevronRight } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";

const MONTHS = [
  "Январь", "Февраль", "Март", "Апрель",
  "Май", "Июнь", "Июль", "Август",
  "Сентябрь", "Октябрь", "Ноябрь", "Декабрь",
] as const;

function currentMonth(): string {
  const today = new Date();
  return `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, "0")}`;
}

interface MonthPickerProps {
  value: string;
  onChange: (nextMonth: string) => void;
}

export function MonthPicker({ value, onChange }: MonthPickerProps) {
  const [year, setYear] = useState(() => Number(value.slice(0, 4)));
  const [open, setOpen] = useState(false);
  const selectedYear = Number(value.slice(0, 4));
  const selectedMonth = Number(value.slice(5, 7)) - 1;
  const today = currentMonth();

  const chooseMonth = (monthIndex: number, yearToSelect = year) => {
    onChange(`${yearToSelect}-${String(monthIndex + 1).padStart(2, "0")}`);
    setOpen(false);
  };

  return (
    <Popover
      open={open}
      onOpenChange={(nextOpen) => {
        if (nextOpen) setYear(selectedYear);
        setOpen(nextOpen);
      }}
    >
      <PopoverTrigger asChild>
        <Button type="button" variant="outline" className="justify-between gap-3 font-medium" aria-label="Выбрать месяц отчёта">
          <CalendarDays aria-hidden="true" className="size-4 text-muted-foreground" />
          <span>{MONTHS[selectedMonth]} {selectedYear}</span>
          <ChevronDown aria-hidden="true" className="size-4 text-muted-foreground" />
        </Button>
      </PopoverTrigger>
      <PopoverContent align="end" className="w-[min(20rem,calc(100vw-2rem))] space-y-3 p-3">
        <div className="flex items-center justify-between">
          <Button
            type="button"
            variant="ghost"
            size="icon"
            aria-label="Предыдущий год"
            onClick={() => setYear((previous) => previous - 1)}
          >
            <ChevronLeft aria-hidden="true" />
          </Button>
          <span className="text-base font-semibold" aria-live="polite">{year}</span>
          <Button
            type="button"
            variant="ghost"
            size="icon"
            aria-label="Следующий год"
            onClick={() => setYear((previous) => previous + 1)}
          >
            <ChevronRight aria-hidden="true" />
          </Button>
        </div>

        <div className="grid grid-cols-3 gap-1" role="group" aria-label={`Месяц отчёта, ${year} год`}>
          {MONTHS.map((month, index) => {
            const isSelected = year === selectedYear && index === selectedMonth;
            return (
              <Button
                key={month}
                type="button"
                size="sm"
                variant={isSelected ? "default" : "ghost"}
                className="h-10 px-1 text-xs sm:text-sm"
                aria-pressed={isSelected}
                onClick={() => chooseMonth(index)}
              >
                {month}
              </Button>
            );
          })}
        </div>
        <div className="border-t pt-2">
          <Button
            type="button"
            variant="secondary"
            className="w-full"
            size="sm"
            onClick={() => {
              const now = new Date();
              chooseMonth(now.getMonth(), now.getFullYear());
            }}
            disabled={value === today}
          >
            Текущий месяц
          </Button>
        </div>
      </PopoverContent>
    </Popover>
  );
}

export function getInitialAnalyticsMonth(): string {
  return currentMonth();
}
