"""Offline comparison of the GPT runs, including revisable drafts."""

import json
from pathlib import Path
from statistics import median

from bench import matches, normalized
from draft import Draft

ROOT = Path(__file__).parent


def canonical(rows):
    # UI row order and adjective placement don't change the quantity consumed.
    out = []
    for name, qty, unit in normalized(rows):
        name = " ".join(reversed(name.split(", ")))
        out.append(["oat" if name == "oats" else name, qty, unit])
    return sorted(out, key=lambda row: (row[0], row[1] or 0, row[2] or ""))


def equivalent(rows, expected):
    return matches(canonical(rows), canonical(expected))


def score(model):
    runs = {}
    for prefix in ["", "spoken-"]:
        path = ROOT / "results" / f"{prefix}{model}.jsonl"
        for line in path.read_text().splitlines():
            record = json.loads(line)
            runs[record["case"]] = record
    finals, partials = [], []
    drafts = {}
    visible = wrong = 0
    for fixture in ["replay", "ryan", "spoken"]:
        for key, _, expected in json.loads((ROOT / f"{fixture}.json").read_text()):
            if key.startswith(("human/", "split/")):
                continue
            rows = runs[key]["rows"]
            is_final = fixture != "spoken" or key.endswith("/final")
            if fixture == "spoken":
                session, revision = key.split("/")
                draft = drafts.setdefault(session, Draft())
                draft.receive(100 if is_final else int(revision), rows, final=is_final)
                if not is_final and draft.stable:
                    visible += 1
                    wrong += not equivalent(draft.stable, expected[: len(draft.stable)])
            group = finals if is_final else partials
            group.append(equivalent(rows, expected))
    return {
        "model": model,
        "final": sum(finals),
        "total": len(finals),
        "partial": sum(partials),
        "prefixes": len(partials),
        "visible": visible,
        "wrong": wrong,
        "median_s": median(r["seconds"] for r in runs.values()),
        "calls": len(runs),
        "cost_usd": round(sum(r["cost"] for r in runs.values()), 6),
    }


if __name__ == "__main__":
    for model in ["gpt-6-luna", "gpt-6-luna-low", "gpt-6.1-terra", "gpt-6.2-sol"]:
        print(json.dumps(score(model)))
