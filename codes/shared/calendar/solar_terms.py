#!/usr/bin/env python3
"""Sole solar-term calculator for Timia (1900–2100).

Emits ``solar-terms.json``: ``{"YYYY-MM-DD": "立春", ...}`` using Asia/Shanghai
civil dates. Web and iOS must consume that file; do not reimplement this math
on clients.

Usage:
  python3 codes/shared/calendar/solar_terms.py
  python3 codes/shared/calendar/solar_terms.py --check
"""

from __future__ import annotations

import argparse
import json
import math
from datetime import datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

SH = ZoneInfo("Asia/Shanghai")
YEAR_START = 1900
YEAR_END = 2100

# Apparent ecliptic longitude (deg) → simplified Chinese name.
# Order is calendar-year order (小寒 … 冬至).
SOLAR_TERMS: list[tuple[float, str]] = [
    (285.0, "小寒"),
    (300.0, "大寒"),
    (315.0, "立春"),
    (330.0, "雨水"),
    (345.0, "惊蛰"),
    (0.0, "春分"),
    (15.0, "清明"),
    (30.0, "谷雨"),
    (45.0, "立夏"),
    (60.0, "小满"),
    (75.0, "芒种"),
    (90.0, "夏至"),
    (105.0, "小暑"),
    (120.0, "大暑"),
    (135.0, "立秋"),
    (150.0, "处暑"),
    (165.0, "白露"),
    (180.0, "秋分"),
    (195.0, "寒露"),
    (210.0, "霜降"),
    (225.0, "立冬"),
    (240.0, "小雪"),
    (255.0, "大雪"),
    (270.0, "冬至"),
]

# Rough (month, day) seeds in Asia/Shanghai for Newton iteration.
_GUESSES: dict[float, tuple[int, int]] = {
    285.0: (1, 5),
    300.0: (1, 20),
    315.0: (2, 4),
    330.0: (2, 19),
    345.0: (3, 5),
    0.0: (3, 20),
    15.0: (4, 4),
    30.0: (4, 20),
    45.0: (5, 5),
    60.0: (5, 21),
    75.0: (6, 5),
    90.0: (6, 21),
    105.0: (7, 7),
    120.0: (7, 22),
    135.0: (8, 7),
    150.0: (8, 23),
    165.0: (9, 7),
    180.0: (9, 23),
    195.0: (10, 8),
    210.0: (10, 23),
    225.0: (11, 7),
    240.0: (11, 22),
    255.0: (12, 7),
    270.0: (12, 21),
}

# Mean solar longitude rate (deg / day).
_RATE = 0.985647352

# Known Asia/Shanghai civil dates (anchors for --check / tests).
ANCHORS: dict[str, str] = {
    "2024-02-04": "立春",
    "2025-02-03": "立春",
    "2026-02-04": "立春",
    "2024-12-21": "冬至",
    "2025-12-21": "冬至",
    "2026-12-22": "冬至",
    "2024-01-06": "小寒",
    "2024-06-21": "夏至",
}


def apparent_solar_longitude(jd: float) -> float:
    """Apparent geocentric solar longitude in degrees (Meeus ch. 25 approx)."""
    t = (jd - 2451545.0) / 36525.0
    l0 = (280.46646 + 36000.76983 * t + 0.0003032 * t * t) % 360.0
    m = math.radians((357.52911 + 35999.05029 * t - 0.0001537 * t * t) % 360.0)
    c = (
        (1.914602 - 0.004817 * t - 0.000014 * t * t) * math.sin(m)
        + (0.019993 - 0.000101 * t) * math.sin(2 * m)
        + 0.000289 * math.sin(3 * m)
    )
    true_long = l0 + c
    omega = math.radians(125.04 - 1934.136 * t)
    return (true_long - 0.00569 - 0.00478 * math.sin(omega)) % 360.0


def _lon_delta(lon: float, target: float) -> float:
    return (lon - target + 180.0) % 360.0 - 180.0


def julian_day(dt: datetime) -> float:
    utc = dt.astimezone(timezone.utc)
    y, m, d = utc.year, utc.month, utc.day
    hour = (
        utc.hour
        + utc.minute / 60.0
        + utc.second / 3600.0
        + utc.microsecond / 3_600_000_000.0
    )
    if m <= 2:
        y -= 1
        m += 12
    a = y // 100
    b = 2 - a + a // 4
    jd0 = int(365.25 * (y + 4716)) + int(30.6001 * (m + 1)) + d + b - 1524.5
    return jd0 + hour / 24.0


def datetime_from_jd(jd: float) -> datetime:
    z = int(jd + 0.5)
    f = jd + 0.5 - z
    if z < 2299161:
        a = z
    else:
        alpha = int((z - 1867216.25) / 36524.25)
        a = z + 1 + alpha - alpha // 4
    b = a + 1524
    c = int((b - 122.1) / 365.25)
    d = int(365.25 * c)
    e = int((b - d) / 30.6001)
    day = b - d - int(30.6001 * e) + f
    month = e - 1 if e < 14 else e - 13
    year = c - 4716 if month > 2 else c - 4715
    day_i = int(day)
    frac = day - day_i
    seconds = frac * 86400.0
    sec_i = int(seconds)
    micro = int(round((seconds - sec_i) * 1_000_000))
    if micro >= 1_000_000:
        micro -= 1_000_000
        sec_i += 1
    base = datetime(year, month, day_i, tzinfo=timezone.utc)
    return base + timedelta(seconds=sec_i, microseconds=micro)


def find_term_instant(year: int, target_longitude: float) -> datetime:
    month, day = _GUESSES[target_longitude]
    guess = datetime(year, month, day, 12, 0, tzinfo=SH)
    jd = julian_day(guess)
    for _ in range(20):
        lon = apparent_solar_longitude(jd)
        jd -= _lon_delta(lon, target_longitude) / _RATE
    return datetime_from_jd(jd)


def solar_term_map(
    year_start: int = YEAR_START, year_end: int = YEAR_END
) -> dict[str, str]:
    """Map Asia/Shanghai ``YYYY-MM-DD`` → term name for inclusive year range."""
    out: dict[str, str] = {}
    for year in range(year_start, year_end + 1):
        for longitude, name in SOLAR_TERMS:
            instant = find_term_instant(year, longitude).astimezone(SH)
            if instant.year != year:
                continue
            key = instant.strftime("%Y-%m-%d")
            # One civil day should not host two terms; last write would be a bug.
            if key in out and out[key] != name:
                raise RuntimeError(f"conflicting terms on {key}: {out[key]} vs {name}")
            out[key] = name
    return out


def default_json_path() -> Path:
    return Path(__file__).resolve().parent / "solar-terms.json"


def write_json(path: Path | None = None) -> Path:
    path = path or default_json_path()
    data = solar_term_map()
    path.write_text(
        json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    return path


def check_anchors(data: dict[str, str] | None = None) -> None:
    data = data if data is not None else solar_term_map(2024, 2026)
    for date_key, name in ANCHORS.items():
        got = data.get(date_key)
        if got != name:
            raise AssertionError(f"{date_key}: expected {name!r}, got {got!r}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify known anchors without writing JSON",
    )
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        default=None,
        help="Output path (default: solar-terms.json next to this script)",
    )
    args = parser.parse_args()
    if args.check:
        check_anchors()
        print("anchors ok")
        return
    path = write_json(args.output)
    check_anchors(json.loads(path.read_text(encoding="utf-8")))
    print(f"wrote {path} ({YEAR_START}–{YEAR_END})")


if __name__ == "__main__":
    main()
