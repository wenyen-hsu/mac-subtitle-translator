"""Recompute the latency table from the two numeric sections of a phone report."""

import csv
from math import ceil
from pathlib import Path
from statistics import median


def read_rows(name):
    with Path(__file__).with_name(name).open(encoding="utf-8") as file:
        return [{key: int(value) for key, value in row.items()} for row in csv.DictReader(file)]


def stats(values):
    return f"{median(values):g} / {sorted(values)[ceil(len(values) * 0.95) - 1]}"


def main():
    finals = read_rows("finals.csv")
    samples = read_rows("readings.csv")
    assert samples[-1]["finals"] == len(finals)
    print("Thermal transitions (elapsed ms, level)")
    previous = None
    for row in samples:
        if row["thermal"] != previous:
            previous = row["thermal"]
            print(row["elapsed_ms"], previous)
    print("Battery change (percentage points)", samples[-1]["battery_pct"] - samples[0]["battery_pct"])
    print("Minutes | Count | Recognition | After recognition | Total (median / P95 in ms)")
    for label, start, end in [("0–10", 0, 600000), ("10–20", 600000, 1200000),
                              ("20–end", 1200000, float("inf")), ("All", 0, float("inf"))]:
        rows = [r for r in finals if start <= r["elapsed_ms"] < end]
        if rows:
            recognition = [r["recognition_ms"] for r in rows]
            total = [r["translation_total_ms"] for r in rows]
            after = [t - r for t, r in zip(total, recognition)]
            print(label, len(rows), stats(recognition), stats(after), stats(total), sep=" | ")
    print("Slowest four finals (elapsed ms, total ms)")
    for row in sorted(finals, key=lambda r: r["translation_total_ms"], reverse=True)[:4]:
        print(row["elapsed_ms"], row["translation_total_ms"])


if __name__ == "__main__":
    main()
