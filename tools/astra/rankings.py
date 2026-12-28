#!/usr/bin/env python3
"""Builds the table behind the lift rankings from the public results of OpenPowerlifting.

Usage: python3 -I tools/astra/rankings.py openpowerlifting-latest.zip Atlas/EnginesV2/Strength/LiftRankings.json

The data is in the public domain: https://www.openpowerlifting.org/data. Download the CSV yourself. The app never asks their server.
Only counts per group leave this script. No name goes into the file.
"""
import csv, io, json, re, sys, zipfile

SINCE = "2014"
LEAST = 200
AGES = [(18, 19), (20, 23), (24, 29), (30, 39), (40, 49), (50, 59), (60, 69), (70, 99)]
CLASSES = {"male": [30, 52, 56, 60, 67.5, 75, 82.5, 90, 100, 110, 125, 140, 300], "female": [30, 44, 48, 52, 56, 60, 67.5, 75, 82.5, 90, 100, 300]}
SHARES = [1, 2, 3, 5, 7.5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 92.5, 95, 97, 98, 99]
LIFTS = {"squat": "Best3SquatKg", "bench": "Best3BenchKg", "deadlift": "Best3DeadliftKg"}


def read(path):
    """The heaviest lift of each person in each group."""
    archive = zipfile.ZipFile(path)
    name = next(n for n in archive.namelist() if n.endswith(".csv"))
    date = re.search(r"\d{4}-\d{2}-\d{2}", name).group()
    best = {}
    with archive.open(name) as raw:
        rows = csv.reader(io.TextIOWrapper(raw, "utf-8"))
        at = {column: index for index, column in enumerate(next(rows))}
        person, sex, gear, age, weight, day = (at[c] for c in ("Name", "Sex", "Equipment", "Age", "BodyweightKg", "Date"))
        lifts = [(lift, at[column]) for lift, column in LIFTS.items()]
        for row in rows:
            if row[gear] != "Raw" or row[sex] not in "MF" or not row[sex] or row[day] < SINCE or not row[age] or not row[weight]:
                continue
            years, kg, who = int(float(row[age])), float(row[weight]), "male" if row[sex] == "M" else "female"
            band = next((b for b in AGES if b[0] <= years <= b[1]), None)
            edges = CLASSES[who]
            size = next(((lo, hi) for lo, hi in zip(edges, edges[1:]) if lo < kg <= hi), None)
            if band is None or size is None:
                continue
            for lift, column in lifts:
                # A failed attempt is written as a negative number.
                if row[column] and (value := float(row[column])) > 0:
                    group = best.setdefault((who, band, size, lift), {})
                    if value > group.get(row[person], 0):
                        group[row[person]] = value
    return date, best


def table(date, best):
    groups = []
    for (sex, ages, size, lift), people in sorted(best.items()):
        if len(people) < LEAST:
            continue
        values = sorted(people.values())
        # The value at a share is the lightest lift that is ahead of that share of the group.
        marks = [round(values[min(len(values) - 1, int(share / 100 * len(values)))], 1) for share in SHARES]
        groups.append({"sex": sex, "ages": list(ages), "weight": list(size), "lift": lift, "people": len(people), "kg": marks})
    return {"asOf": date, "since": SINCE, "source": "OpenPowerlifting, raw lifts, best result of each person", "shares": SHARES, "groups": groups}


if __name__ == "__main__":
    date, best = read(sys.argv[1])
    result = table(date, best)
    with open(sys.argv[2], "w") as file:
        json.dump(result, file, separators=(",", ":"))
        file.write("\n")
    left_out = sum(1 for people in best.values() if len(people) < LEAST)
    print(f"{date}: {len(result['groups'])} groups, {left_out} left out with fewer than {LEAST} people")
    group = best[("male", (20, 23), (82.5, 90), "bench")]
    weight = 205 * 0.45359237
    print(f"Check: 205 lb is ahead of {sum(1 for v in group.values() if v < weight) / len(group):.1%} of {len(group)} men, 20 to 23, 82.5 to 90 kg")
