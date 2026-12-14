"""Offline scoring of the main mic experiment. All dollars are reported API usage."""

import json
from collections import Counter
from statistics import median, quantiles

from score_streams import equivalent
from voice_replay import ROOT, cases, compact, jobs, sessions, ticks


def load(group):
    rows = (ROOT / "results" / f"voice-{group}.jsonl").read_text().splitlines()
    records = {}
    for line in rows:
        row = json.loads(line)
        records.setdefault(row["arm"], {})[row["case"]] = row["calls"]
    expected = {(a, n) for _, n, _, a in jobs(group)}
    if len(rows) != len(expected) or expected != {
        (a, n) for a in records for n in records[a]
    }:
        raise ValueError(f"Incomplete or duplicate {group} results")
    return records


def cost(calls):
    return sum(c.get("cost", 0) for c in calls)


def timing(seconds):
    return [
        round(median(seconds), 3),
        round(quantiles(seconds, n=10, method="inclusive")[8], 3),
    ]


def normalize(rows):
    units = {
        "gram": "g",
        "grams": "g",
        "tablespoon": "tbsp",
        "teaspoon": "tsp",
        "ounce": "oz",
    }
    return [[n.lower(), q, units.get(u, u)] for n, q, u in rows]


def actions(calls):
    return calls[int(calls[0].get("items") == [{"kind": "history"}])].get("items")


def match_ordinary(calls, expected):
    steps = actions(calls)
    if steps is None or any(s["kind"] != "food" for s in steps):
        return False
    if not steps:
        return not expected
    rows = [[s["name"], s.get("amount"), s.get("unit")] for s in steps]
    nutrients = calls[-1].get("items", [])
    return (
        len(nutrients) == len(rows)
        and all(valid(r, 3) for r in nutrients)
        and equivalent(normalize(rows), expected)
    )


def valid(values, length):
    return len(values) == length and all(
        type(x) in (int, float) and 0 <= x <= 100000 for x in values
    )


def match_plan(calls, expected):
    actual = actions(calls)
    return actual is not None and sorted(actual, key=compact) == sorted(
        expected, key=compact
    )


def visible(calls, finish):
    """Replay the phone's revision ordering. A check can replace the same revision."""
    latest = (-1, False)
    for c in sorted(calls, key=lambda c: c["at"] + c["seconds"]):
        order = (c["at"], c["check"])
        completed = c["at"] + c["seconds"]
        if completed < finish and order > latest and "items" in c:
            latest = order
            yield completed, c


def swings(runs):
    compared = changed = missing = shown = 0
    for name, samples in sessions():
        previous = {}
        for _, c in visible(runs[name], samples[-1][0]):
            current = {}
            if c["items"]:
                shown += 1
                missing += not all(valid(r[3:], 2) for r in c["items"])
            for row in c["items"]:
                if not valid(row[3:], 2):
                    continue
                key = tuple(row[:3])
                current[key] = row[3:]
                if key in previous:
                    kcal, protein = previous[key]
                    compared += 1
                    changed += abs(kcal - row[3]) >= 25 or abs(protein - row[4]) >= 3
            previous = current
    return {
        "nonempty": shown,
        "missing": missing,
        "repeated_items": compared,
        "swings": changed,
    }


def heavy_live(runs):
    # For the deliberately expensive arm the whole analysis must finish before display.
    result = {}
    for name, samples in sessions():
        result[name] = []
        for at, idx in ticks(samples):
            calls = runs[f"{name}/{idx}"]
            row = {
                "seconds": sum(c["seconds"] for c in calls),
                "cost": cost(calls),
                "at": at,
                "sample": idx,
                "check": False,
            }
            steps = actions(calls)
            if steps == []:
                row["items"] = []
            elif steps and all(s["kind"] == "food" for s in steps) and len(calls) == 2:
                foods = normalize(
                    [[s["name"], s.get("amount"), s.get("unit")] for s in steps]
                )
                nutrition = calls[-1].get("items", [])
                if len(nutrition) == len(foods):
                    row["items"] = [food + n[:2] for food, n in zip(foods, nutrition)]
            result[name].append(row)
    return result


def live_stats(arm, runs):
    first, latency, responses = [], [], []
    passed = missed = full = nonempty = 0
    for name, samples in sessions():
        calls = runs[name]
        finish = samples[-1][0]
        ready = [
            t
            for t, c in visible(calls, finish)
            if c["items"]
            and (arm == "current" or all(valid(r[3:], 2) for r in c["items"]))
        ]
        for at in sorted({c["at"] for c in calls}):
            replies = [c for c in calls if c["at"] == at and "items" in c]
            if not replies:
                missed += 1
                continue
            fast = min(replies, key=lambda c: c["seconds"])
            latency.append(fast["seconds"])
            if not any(c["at"] == at for _, c in visible(calls, finish)):
                missed += 1
                continue
            rows = fast["items"]
            passed += equivalent([r[:3] for r in rows], samples[fast["sample"]][1])
            if rows:
                nonempty += 1
                complete = arm == "current" or all(valid(r[3:], 2) for r in rows)
                if complete:
                    full += 1

            responses.append(rows)
        if ready:
            first.append(min(ready))
    return {
        "first_s": timing(first),
        "clips_with_preview": len(first),
        "update_s": timing(latency),
        "late_or_failed": missed,
        "visible_updates": len(responses),
        "exact_food": passed,
        "nonempty": nonempty,
        "complete": full,
        "usd_300": round(sum(map(cost, runs.values())) * 300 / len(runs), 4),
    }


def final_stats(runs, expected, match):
    wrong = [n for n, exp in expected.items() if not match(runs[n], exp)]
    return {
        "n": len(expected),
        "passed": len(expected) - len(wrong),
        "misses": wrong,
        "routed": sum(
            c[0].get("items") == [{"kind": "history"}] for c in runs.values()
        ),
        "elapsed_s": timing([sum(c["seconds"] for c in cs) for cs in runs.values()]),
        "usd_300": round(sum(map(cost, runs.values())) * 300 / len(runs), 4),
    }


def nutrition_delta(baseline, other):
    calories, protein = [], []
    for name, _, expected in cases():
        if not expected:
            continue
        left, right = baseline[name], other[name]
        if not all(
            actions(cs)
            and all(s["kind"] == "food" for s in actions(cs))
            and len(cs[-1].get("items", [])) == len(actions(cs))
            and all(valid(r, 3) for r in cs[-1]["items"])
            for cs in (left, right)
        ):
            continue
        for i, output in enumerate((calories, protein)):
            a, b = [sum(r[i] for r in cs[-1]["items"]) for cs in (left, right)]
            output.append(abs(a - b))
    return {
        "n": len(calories),
        "absolute_kcal": timing(calories),
        "absolute_protein_g": timing(protein),
    }


def combined(ordinary, live):
    for arm in ("current", "gate", "context"):
        final = ordinary[arm]
        for preview in ("current", "inline"):
            full_costs = [
                cost(calls) + cost(final["long/" + name])
                for name, calls in live[preview].items()
            ]
            print(
                preview,
                arm,
                "USD/300 long",
                round(sum(full_costs) * 300 / len(full_costs), 4),
            )


def report():
    total = 0
    for group in [
        "live",
        "repeat",
        "heavy",
        "ordinary",
        "control",
        "history",
        "challenge",
    ]:
        records = load(group)
        all_calls = [c for runs in records.values() for cs in runs.values() for c in cs]
        total += cost(all_calls)
        print(
            group,
            len(all_calls),
            "calls",
            Counter(c["error"] for c in all_calls if "error" in c),
        )
        for arm, runs in records.items():
            if group in ("live", "repeat"):
                result = live_stats(arm, runs)
                if arm == "inline":
                    print("nutrition consistency", swings(runs))
            elif group == "heavy":
                result = live_stats(arm, heavy_live(runs))
            elif group in ("ordinary", "control"):
                result = final_stats(
                    runs, {n: exp for n, _, exp in cases()}, match_ordinary
                )
                if arm != "current" or group == "control":
                    print(
                        "delta vs current",
                        nutrition_delta(load("ordinary")["current"], runs),
                    )
            elif arm == "inline":
                result = {
                    "nonempty_or_failed": [
                        n for n, cs in runs.items() if cs[0].get("items") != []
                    ]
                }
            else:
                fixture = (
                    "voice_cases.json"
                    if group == "history"
                    else "voice_challenges.json"
                )
                expected = {
                    n: exp for n, _, exp in json.loads((ROOT / fixture).read_text())
                }
                result = final_stats(runs, expected, match_plan)
            print(arm, json.dumps(result))
    for arm in ("current", "inline"):
        waits = [
            min(c["seconds"] for c in calls if c["at"] == at and "items" in c)
            for group in ("live", "repeat")
            for calls in load(group)[arm].values()
            for at in {c["at"] for c in calls if "items" in c}
        ]
        print(
            arm,
            "pooled update seconds",
            timing(waits),
            "within 1.5s",
            sum(s <= 1.5 for s in waits),
            "of",
            len(waits),
        )
    ordinary = load("ordinary")
    combined(ordinary, load("live"))
    heavy = heavy_live(load("heavy")["context"])
    print(
        "heavy context USD/300 long",
        round(
            300
            * sum(
                cost(cs) + cost(ordinary["context"]["long/" + n])
                for n, cs in heavy.items()
            )
            / len(heavy),
            4,
        ),
    )
    print("Total reported USD", round(total, 6))


if __name__ == "__main__":
    report()
