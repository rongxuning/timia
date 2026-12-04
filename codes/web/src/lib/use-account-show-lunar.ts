"use client";

import { useCurrentMe } from "@/lib/use-current-me";

/** Account preference; missing/legacy cache defaults to on. */
export function useAccountShowLunarCalendar(): boolean {
  const me = useCurrentMe();
  return me?.show_lunar_calendar !== false;
}
