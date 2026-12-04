# Shared calendar culture data

## Solar terms（节气）

- **Logic:** `solar_terms.py` — only place that computes 24 solar terms.
- **Data:** `solar-terms.json` — `YYYY-MM-DD` → Chinese term name, Asia/Shanghai civil day, years **1900–2100**.
- **Consumers:** Web and iOS copy/bundle this JSON and look it up. Do not reimplement Meeus math on clients.

### Regenerate

```bash
python3 codes/shared/calendar/solar_terms.py
python3 codes/shared/calendar/solar_terms.py --check
```

After regenerating, sync identical copies to:

- `codes/web/src/data/solar-terms.json`
- `codes/mobile/ios/Timia/Resources/solar-terms.json`

```bash
cp codes/shared/calendar/solar-terms.json codes/web/src/data/solar-terms.json
cp codes/shared/calendar/solar-terms.json codes/mobile/ios/Timia/Resources/solar-terms.json
```

### Label priority (clients)

1. If the date is a solar term → show term name only.
2. Else show lunar day (初一 → month name).
3. Honor account `show_lunar_calendar` (default on).
