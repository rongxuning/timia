"""Anchor checks for the shared solar-term generator."""

from __future__ import annotations

import json
from pathlib import Path

from solar_terms import ANCHORS, check_anchors, default_json_path, solar_term_map


def test_anchors_live_compute() -> None:
    check_anchors()


def test_committed_json_matches_anchors() -> None:
    path = default_json_path()
    assert path.is_file(), f"missing {path}; run solar_terms.py"
    data = json.loads(path.read_text(encoding="utf-8"))
    for date_key, name in ANCHORS.items():
        assert data.get(date_key) == name


def test_year_span_and_count() -> None:
    data = solar_term_map(1900, 1900)
    assert len(data) == 24
    assert all(k.startswith("1900-") for k in data)


def test_json_sorted_and_complete_range() -> None:
    path = default_json_path()
    text = path.read_text(encoding="utf-8")
    data = json.loads(text)
    assert min(data)[:4] == "1900"
    assert max(data)[:4] == "2100"
    assert len(data) == 24 * (2100 - 1900 + 1)
