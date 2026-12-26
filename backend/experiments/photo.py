"""Where should the photo call run? Billed. Images are fetched by ID, never committed.

python -B photo.py ARM [ARM...] --keyring --images DIR > /tmp/photo.jsonl
python -B photo.py --score results/photo.jsonl
"""

import argparse
import base64
import concurrent.futures
import json
import os
import re
import statistics
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).parent
SRC = ROOT.parent / "src"
LUNA, TERRA = "openai/gpt-6-luna", "openai/gpt-6.1-terra"
RULES = (SRC / "interpret.txt").read_text() + (SRC / "voice/gate.txt").read_text()
PHOTO = (SRC / "photo.txt").read_text()
NOTES = "\nYou cannot see the photos. photos holds notes another model wrote about each one: its foods with estimated grams, or label digits. Treat those notes as what the photo shows."
NUTRITION = json.loads(
    re.search(r'NUTRITION: &str = (".*");', (SRC / "ai.rs").read_text())[1]
)
# look: model/effort of an eager call made at the shutter. final: the call after Finish.
ARMS = {
    "words": {"final": (TERRA, "low")},
    "final-none": {"final": (TERRA, "none"), "image": True},
    "final-low": {"final": (TERRA, "low"), "image": True},
    "final-medium": {"final": (TERRA, "medium"), "image": True},
    "luna-none": {"look": (LUNA, "none"), "final": (TERRA, "low")},
    "luna-low": {"look": (LUNA, "low"), "final": (TERRA, "low")},
    "terra-none": {"look": (TERRA, "none"), "final": (TERRA, "low")},
    "terra-low": {"look": (TERRA, "low"), "final": (TERRA, "low")},
    "terra-medium": {"look": (TERRA, "medium"), "final": (TERRA, "low")},
    "both": {"look": (TERRA, "low"), "final": (TERRA, "low"), "image": True},
}


def call(model, effort, system, text, images=()):
    content = [{"type": "text", "text": text}] if images else text
    for i, data in enumerate(images):
        content += [
            {"type": "text", "text": f"photo {i + 1}:"},
            {"type": "image_url", "image_url": {"url": data}},
        ]
    body = {
        "model": model,
        "reasoning": {"effort": effort},
        "max_tokens": 5000 if effort == "medium" else 2400,
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": system},
            {"role": "user", "content": content},
        ],
    }
    request = urllib.request.Request(
        "https://openrouter.ai/api/v1/chat/completions",
        json.dumps(body).encode(),
        {
            "Content-Type": "application/json",
            "Authorization": "Bearer " + os.environ["OPENROUTER_API_KEY"].strip(),
        },
    )
    start = time.monotonic()
    with urllib.request.urlopen(request, timeout=60) as r:
        reply = json.load(r)
    seconds = time.monotonic() - start
    answer = json.loads(reply["choices"][0]["message"]["content"])
    # A look may answer with one bare label object instead of a list.
    items = answer["items"] if "items" in answer or "label" not in answer else [answer]
    return items, seconds, reply["usage"].get("cost") or 0


def picture(folder, key, edge):
    source = folder / (key + (".png" if len(key) == 10 else ".jpg"))
    data = subprocess.check_output(
        ["magick", source, "-auto-orient", "-resize", f"{edge}x{edge}>", "-strip"]
        + ["-quality", "80", "jpg:-"]
    )
    return "data:image/jpeg;base64," + base64.b64encode(data).decode()


def nutrition(foods):
    """Mirror ai::labeled: supplied totals win, everything else gets one estimate call."""
    rows, missing = [], []
    for f in foods:
        amount = f.get("amount")
        kcal, protein = f.get("calories"), f.get("protein")
        if f.get("calories_each") is not None:
            kcal = f["calories_each"] * amount
        if f.get("protein_each") is not None:
            protein = f["protein_each"] * amount
        rows.append([f["name"], amount, f.get("unit"), kcal, protein, bool(f.get("seen"))])
        if kcal is None or protein is None:
            missing.append(rows[-1])
    if not missing:
        return rows, 0, 0
    items, seconds, cost = call(
        TERRA, "none", NUTRITION, json.dumps([r[:3] for r in missing])
    )
    if len(items) != len(missing):
        raise ValueError("Nutrition rows do not line up")
    for row, guess in zip(missing, items):
        row[3] = guess[0] if row[3] is None else row[3]
        row[4] = guess[1] if row[4] is None else row[4]
    return rows, seconds, cost


def run(arm, case, group, folder, edge):
    key, ids, text, stated, kcal, protein = case
    plan = ARMS[arm]
    out = {"arm": arm, "case": key, "group": group, "edge": edge, "truth": [kcal, protein]}
    try:
        data = {
            "catalog": [], "recipe_mode": False, "transcript": text,
            "today": "2026-12-25", "selected_day": "2026-12-25",
        }  # fmt: skip
        photos = [] if arm == "words" else [picture(folder, i, edge) for i in ids]
        looks, cost = [], 0
        if "look" in plan:
            system = (SRC / "look.txt").read_text()
            for p in photos:
                notes, seconds, c = call(*plan["look"], system, "photo", [p])
                looks.append(round(seconds, 2))
                cost += c
                data.setdefault("photos", []).append(notes)
            out["notes"] = data["photos"]
        system = RULES
        if arm == "words":
            data["transcript"] = re.sub(r" ?\[photo \d\]", "", text)
        else:
            system += PHOTO + ("" if plan.get("image") else NOTES)
        foods, final, c = call(
            *plan["final"], system, json.dumps(data), photos if plan.get("image") else ()
        )
        cost += c
        bad = [f for f in foods if f.get("kind") != "food"]
        if bad or not foods:
            raise ValueError("not a meal: " + json.dumps(foods)[:300])
        rows, tail, c = nutrition(foods)
        said = [r[1] for r in rows if not r[5]]
        out |= {
            "look_s": looks, "final_s": round(final, 2), "nutrition_s": round(tail, 2),
            "cost": round(cost + c, 6), "rows": rows,
            "total": [round(sum(r[i] for r in rows), 1) for i in (3, 4)],
            "kept": all(any(a == s for a in said) for s in stated),
        }  # fmt: skip
    except (OSError, ValueError, TypeError, KeyError, IndexError) as e:
        out["error"] = f"{type(e).__name__}: {e}"
    print(json.dumps(out), flush=True)


def score(paths):
    rows = [json.loads(line) for p in paths for line in p.read_text().splitlines()]
    mid = statistics.median
    print("arm            group   n fail | kcal err med  p90  bias | prot err g | spoken kept | after Finish med  p90 | look | $/meal")
    for arm in dict.fromkeys(r["arm"] for r in rows):
        for group in ("plates", "labels", "mixed"):
            these = [r for r in rows if r["arm"] == arm and r["group"] == group]
            good = [r for r in these if "error" not in r]
            if len(good) < 2:
                continue
            off = [100 * (r["total"][0] - r["truth"][0]) / r["truth"][0] for r in good]
            wait = [r["final_s"] + r["nutrition_s"] for r in good]
            looks = [s for r in good for s in r["look_s"]]
            p90 = lambda v: statistics.quantiles(v, n=10, method="inclusive")[8]
            print(
                f"{arm:14} {group:7}{len(these):3}{len(these) - len(good):4}  |"
                f"{mid(map(abs, off)):8.1f}% {p90([abs(o) for o in off]):5.1f}% {mid(off):+5.1f} |"
                f"{mid(abs(r['total'][1] - r['truth'][1]) for r in good):8.1f}   |"
                f"{sum(r['kept'] for r in good):6}/{len(good):<4} |"
                f"{mid(wait):9.2f}s {p90(wait):5.2f}s  |"
                f"{mid(looks) if looks else 0:5.2f}|"
                f" {sum(r['cost'] for r in good) / len(good):.4f}"
            )


def main():
    p = argparse.ArgumentParser()
    p.add_argument("arms", nargs="*")
    p.add_argument("--images", type=Path)
    p.add_argument("--edge", type=int, default=1024)
    p.add_argument("--groups", default="plates,labels,mixed")
    p.add_argument("--keyring", action="store_true")
    p.add_argument("--score", type=Path, nargs="+")
    a = p.parse_args()
    if a.score:
        return score(a.score)
    if a.keyring:
        os.environ["OPENROUTER_API_KEY"] = subprocess.check_output(
            "secret-tool lookup service openrouter project carry-the-calories".split(),
            text=True,
        )
    cases = json.loads((ROOT / "photo_cases.json").read_text())
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        for arm in a.arms:
            for group in a.groups.split(","):
                for case in cases[group]:
                    pool.submit(run, arm, case, group, a.images, a.edge)


if __name__ == "__main__":
    sys.exit(main())
