"use client";

import { calendarSecondaryLabel } from "./calendarCulture";

type Props = {
  dateKey: string;
  dayNumber: number;
  showLunarCalendar: boolean;
  /** When false, mute the day number (out-of-month cells). */
  emphasizeDay?: boolean;
};

/** Gregorian day (large) with optional lunar/jieqi caption underneath. */
export function CalendarDateStack({
  dateKey,
  dayNumber,
  showLunarCalendar,
  emphasizeDay = true,
}: Props) {
  const secondary = calendarSecondaryLabel(dateKey, showLunarCalendar);
  return (
    <div className="flex min-w-0 flex-col items-center justify-center gap-0 py-0.5">
      <span
        className={[
          "text-[14px] font-semibold leading-4 tabular-nums",
          emphasizeDay ? "text-text-primary" : "text-neutral-muted",
        ].join(" ")}
      >
        {dayNumber}
      </span>
      {secondary ? (
        <span className="max-w-full truncate text-[10px] leading-3 text-neutral-muted">{secondary}</span>
      ) : null}
    </div>
  );
}
