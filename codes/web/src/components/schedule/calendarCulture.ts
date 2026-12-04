import solarTerms from "@/data/solar-terms.json";

const solarTermByDate = solarTerms as Record<string, string>;

const lunarDateFormatter = new Intl.DateTimeFormat("zh-CN-u-ca-chinese", {
  month: "short",
  day: "numeric",
});

function parseLocalDateKey(dateKey: string): Date {
  const [y, m, d] = dateKey.split("-").map(Number);
  return new Date(y, m - 1, d);
}

function lunarDayName(day: number) {
  const digits = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"];
  if (day <= 10) return `初${digits[day - 1]}`;
  if (day < 20) return `十${digits[day - 11]}`;
  if (day === 20) return "二十";
  if (day < 30) return `廿${digits[day - 21]}`;
  return "三十";
}

/** Lunar month + day label (e.g. 正月初一 → 正月, else 初二). */
export function lunarDateLabel(dateKey: string): string {
  const parts = lunarDateFormatter.formatToParts(parseLocalDateKey(dateKey));
  const month = parts.find((part) => part.type === "month")?.value ?? "";
  const day = Number(parts.find((part) => part.type === "day")?.value);
  if (!Number.isFinite(day) || day <= 0) return month;
  if (day === 1) return month || lunarDayName(1);
  return lunarDayName(day);
}

export function solarTermLabel(dateKey: string): string | null {
  return solarTermByDate[dateKey] ?? null;
}

/**
 * Secondary calendar label under the Gregorian day number.
 * Solar term wins; otherwise lunar. Returns null when the preference is off.
 */
export function calendarSecondaryLabel(
  dateKey: string,
  showLunarCalendar: boolean,
): string | null {
  if (!showLunarCalendar) return null;
  return solarTermLabel(dateKey) ?? lunarDateLabel(dateKey);
}
