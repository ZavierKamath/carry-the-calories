"""Isolated OpenRouter experiment. No access to Carry or the diary database."""

import argparse
import json
import os
import random
import re
import subprocess
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed

from final_pass import cases
from hybrid import sessions
from score_streams import ROOT

SRC = ROOT.parent / "src"
EXTRACT = (SRC / "extract.txt").read_text()
INTERPRET = (SRC / "interpret.txt").read_text()
AI = (SRC / "ai.rs").read_text()
NUTRITION = json.loads(re.search(r'const NUTRITION: &str = (".*");', AI)[1])
LUNA = "openai/gpt-6-luna"
TERRA = "openai/gpt-6.1-terra"
# Deliberately leave all historical resolution until Finish.
PREVIEW = EXTRACT.replace(
    "[food,amount,unit]", "[food,amount,unit,kcal,protein_g]"
).replace(
    "Never estimate calories.",
    "Include provisional kcal and grams of protein for that amount as two numbers. "
    "If it is an unknown amount assume one typical serving for nutrition only. "
    "If the request needs diary history, a saved recipe, a usual order, or is a question "
    "or an edit of a saved log, return an empty list instead of guessing. "
    "Corrections to foods in this transcript are not edits of a saved log.",
)
CATALOG = [
    [i, name, "", f"2026-11-{25 - i:02}T17:00:00Z"]
    for i, name in enumerate(
        [
            "buffalo chicken",
            "overnight oats",
            "turkey chili",
            "buffalo chicken",
            "beef stew",
            "greek chicken wraps",
            "breakfast burrito",
            "protein pancakes",
        ],
        1,
    )
]
HISTORY = {
    "yesterday_breakfast": [
        ["a", "two eggs"],
        ["b", "one banana"],
        ["c", "one slice toast"],
    ],
    "logs_today": [
        ["d", "coffee", "8am"],
        ["e", "coffee", "2pm"],
        ["f", "chicken breast 150 g", "3pm"],
    ],
    "last_saved_log": "f",
    "usuals": [["u", "Chipotle bowl with sour cream"]],
    "batches": [
        [1, "buffalo chicken", "750 g original", "200 g eaten", "100 g given away"],
        [2, "overnight oats", "unknown remaining"],
    ],
}
# A second diary with IDs and foods not used in the action examples.
CHALLENGE_HISTORY = {
    "yesterday_breakfast": [["p3", "bagel"], ["p7", "butter"], ["p8", "black coffee"]],
    "logs_today": [
        ["r2", "latte", "7am"],
        ["r6", "yogurt 200 g", "10am"],
        ["r8", "latte", "2pm"],
        ["r1", "salmon 150 g", "6pm"],
    ],
    "last_saved_log": "r1",
    "usuals": [["w7", "Subway turkey sandwich"], ["w4", "homemade bean burrito"]],
    "batches": [
        [1, "buffalo chicken", "unknown remaining"],
        [3, "turkey chili", "1200 g original", "300 g eaten"],
        [4, "buffalo chicken", "750 g original", "500 g eaten"],
    ],
}
GATE = (
    INTERPRET
    + """
If any part requires a saved diary entry, yesterday's meal, a usual order, an amount LEFT in a batch, a question, undo, a past date or editing saved data, return only {"items":[{"kind":"history"}]}. Corrections within this recording and ordinary portions with known quantities still use the normal rules."""
)
PLAN = (
    INTERPRET
    + """
Use the following extra actions for saved data. Only use supplied IDs. Never infer missing diary data. Do not treat corrections within this recording as edits to saved entries. For unknown or ambiguous references output only {"kind":"clarify"}. For an utterance with no request return an empty list.
- {"kind":"copy","id":"a","factor":1} per entry reused, including usual orders. Skip excluded items. Apply scaling via factor. Never edit the source.
- {"kind":"resize","id":"f","grams":200}, {"kind":"delete","id":"d"}, {"kind":"move","id":"d","day":"yesterday"} to change an existing log. Bare follow-up corrections target the last saved item unless ambiguous.
- {"kind":"remaining","index":1,"factor":1} for consuming the remaining batch, only if remaining is known. factor is the share of the remainder. Do not do the math.
- {"kind":"query","day":"today"} for diary nutrition totals, or {"kind":"undo"} for reversing the last save. Never log hypothetical food.
"""
)


def compact(obj):
    return json.dumps(obj, separators=(",", ":"), sort_keys=True)


def request(model, effort, prompt, text, key):
    payload = {
        "model": model,
        "reasoning": {"effort": effort},
        "max_tokens": 1800,
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": prompt},
            {"role": "user", "content": text},
        ],
    }
    req = urllib.request.Request(
        "https://openrouter.ai/api/v1/chat/completions",
        compact(payload).encode(),
        {"Content-Type": "application/json", "Authorization": "Bearer " + key},
    )
    start = time.monotonic()
    record = {"model": model}
    try:
        with urllib.request.urlopen(req, timeout=18) as response:
            data = json.load(response)
        usage = data["usage"]
        record.update(
            cost=usage["cost"],
            tokens=[usage["prompt_tokens"], usage["completion_tokens"]],
        )
        items = json.loads(data["choices"][0]["message"]["content"])["items"]
        if not isinstance(items, list):
            raise TypeError("not a list")
        record["items"] = items
    except (OSError, ValueError, TypeError, KeyError, IndexError) as e:
        record["error"] = getattr(e, "code", type(e).__name__)
    record["seconds"] = round(time.monotonic() - start, 4)
    return record


def label(row):
    name, qty, unit = row[:3]
    if qty is None:
        return name + " · ~1 serving"
    for val, symbol in [(0.333, "⅓"), (0.5, "½"), (0.25, "¼")]:
        if abs(qty - val) < 0.005:
            break
    else:
        symbol = f"{qty:g}"
    return name + " · " + symbol + ("" if unit in (None, "each") else " " + unit)


def ticks(samples):
    # The available transcripts are cumulative at phrase boundaries, not Apple Speech events.
    last = -1
    tick = 1.5
    while tick < samples[-1][0]:
        idx = max((i for i, s in enumerate(samples) if s[0] <= tick), default=-1)
        if idx > last:
            yield tick, idx
            last = idx
        tick += 1.5


def live(name, samples, arm, key):
    result = []
    checks = []
    for seq, (tick, idx) in enumerate(ticks(samples), 1):
        ready = [r for r in checks if r["at"] + r["seconds"] <= tick and "items" in r]
        text = samples[idx][2]
        for check in [False, True] if seq % 3 == 0 else [False]:
            content = text
            if not check and ready:
                ref = ", ".join(map(label, ready[-1]["items"]))
                content = compact(
                    {"previous_draft": ref, "complete_new_transcript": text}
                )
            row = request(
                TERRA if check else LUNA,
                "none",
                PREVIEW if arm == "inline" else EXTRACT,
                content,
                key,
            )
            row.update(at=tick, sample=idx, check=check)
            if check:
                checks.append(row)
            result.append(row)
    return {"case": name, "arm": arm, "calls": result}


def challenge(name, text, arm, key):
    return final(name, text, arm, key, CHALLENGE_HISTORY)


def final(name, text, arm, key, history=HISTORY):
    body = {"catalog": CATALOG, "recipe_mode": False, "transcript": text}
    if arm == "context":
        body["history"] = history
    prompt = {"current": INTERPRET, "gate": GATE, "context": PLAN}[arm]
    first = request(TERRA, "low", prompt, compact(body), key)
    result = [first]
    steps = first.get("items", [])
    if arm == "gate" and steps == [{"kind": "history"}]:
        body["history"] = history
        result.append(request(TERRA, "low", PLAN, compact(body), key))
        steps = result[-1].get("items", [])
    foods = [
        [s.get("name"), s.get("amount"), s.get("unit")]
        for s in steps
        if isinstance(s, dict) and s.get("kind") == "food"
    ]
    if foods:
        result.append(request(TERRA, "none", NUTRITION, compact(foods), key))
    return {"case": name, "arm": arm, "calls": result}


def jobs(group):
    if group in ("live", "repeat"):
        for name, samples in sessions():
            for arm in ("current", "inline"):
                yield live, name, samples, arm
    elif group == "heavy":
        for name, samples in sessions():
            for _, idx in ticks(samples):
                yield final, f"{name}/{idx}", samples[idx][2], "context"
    elif group in ("ordinary", "control"):
        for name, text, _ in cases():
            for arm in (
                ("current",) if group == "control" else ("current", "gate", "context")
            ):
                yield final, name, text, arm
    elif group == "challenge":
        for name, text, _ in json.loads((ROOT / "voice_challenges.json").read_text()):
            yield challenge, name, text, "gate"
    elif group == "history":
        for name, text, _ in json.loads((ROOT / "voice_cases.json").read_text()):
            for arm in ("current", "gate", "context"):
                yield final, name, text, arm
            yield preview_only, name, text, "inline"


def preview_only(name, text, arm, key):
    return {
        "case": name,
        "arm": arm,
        "calls": [request(LUNA, "none", PREVIEW, text, key)],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "group",
        choices=[
            "live",
            "repeat",
            "ordinary",
            "control",
            "history",
            "heavy",
            "challenge",
        ],
    )
    parser.add_argument("--keyring", action="store_true")
    parser.add_argument(
        "--run",
        action="store_true",
        required=True,
        help="Make billed OpenRouter requests",
    )
    args = parser.parse_args()
    key = (
        subprocess.check_output(
            [
                "secret-tool",
                "lookup",
                "service",
                "openrouter",
                "project",
                "carry-the-calories",
            ],
            text=True,
        ).strip()
        if args.keyring
        else os.environ["OPENROUTER_API_KEY"].strip()
    )
    runs = list(jobs(args.group))
    if args.group != "control":
        random.Random(11).shuffle(runs)
    with ThreadPoolExecutor(4) as pool:
        futures = [
            pool.submit(fn, name, data, arm, key) for fn, name, data, arm in runs
        ]
        for f in as_completed(futures):
            print(compact(f.result()), flush=True)


if __name__ == "__main__":
    main()
