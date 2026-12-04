// node --experimental-strip-types --no-warnings src/components/schedule/calendarCulture.test.mts
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";

const root = join(dirname(fileURLToPath(import.meta.url)), "../../..");
const solarTerms = JSON.parse(
  readFileSync(join(root, "src/data/solar-terms.json"), "utf8"),
) as Record<string, string>;

function solarTermLabel(dateKey: string): string | null {
  return solarTerms[dateKey] ?? null;
}

test("shared solar-term anchors", () => {
  assert.equal(solarTermLabel("2024-02-04"), "立春");
  assert.equal(solarTermLabel("2025-02-03"), "立春");
  assert.equal(solarTermLabel("2026-02-04"), "立春");
  assert.equal(solarTermLabel("2024-12-21"), "冬至");
  assert.equal(solarTermLabel("2026-12-22"), "冬至");
  assert.equal(solarTermLabel("2024-06-15"), null);
});

test("calendarSecondaryLabel prefers solar term and respects toggle", () => {
  function calendarSecondaryLabel(dateKey: string, show: boolean, lunar: string): string | null {
    if (!show) return null;
    return solarTermLabel(dateKey) ?? lunar;
  }
  assert.equal(calendarSecondaryLabel("2026-02-04", true, "十六"), "立春");
  assert.equal(calendarSecondaryLabel("2026-02-05", true, "十七"), "十七");
  assert.equal(calendarSecondaryLabel("2026-02-04", false, "十六"), null);
});
