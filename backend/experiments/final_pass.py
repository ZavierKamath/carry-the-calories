"""Export final transcripts for bench.py or score the recorded Terra passes."""

import argparse
import json
from statistics import median, quantiles

from hybrid import load, score, sessions
from score_streams import ROOT, equivalent


def cases():
    transcripts = json.loads((ROOT / "final_audio.json").read_text())
    for name, _, expected in json.loads((ROOT / "final_challenges.json").read_text()):
        yield "new/" + name, transcripts[name], expected
    for fixture in ("replay", "ryan", "spoken"):
        for name, text, expected in json.loads((ROOT / f"{fixture}.json").read_text()):
            if name.startswith(("human/", "split/")) or (
                fixture == "spoken" and not name.endswith("/final")
            ):
                continue
            yield name, text, expected
    for name, samples in sessions():
        _, expected, text = samples[-1]
        yield "long/" + name, text, expected


def report(effort):
    path = ROOT / "results" / f"final-terra-{effort}.jsonl"
    records = {r["case"]: r for r in map(json.loads, path.read_text().splitlines())}
    runs = {model: load(model) for model in ("luna", "terra", "anchored")}
    for session, samples in sessions():
        runs["terra"][f"{session}/{len(samples)}"] = records[f"long/{session}"]
    hybrid = score("parallel-anchor", runs)
    failed = []
    for name, _, expected in cases():
        result = records[name]
        if "error" in result or not equivalent(result["rows"], expected):
            failed.append(name)
    times = [r["seconds"] for r in records.values() if "seconds" in r]
    return times, failed, hybrid["usd"] * 300 / hybrid["sessions"]


def summarize(effort):
    names = [effort]
    if effort in ("low", "high"):
        names.extend([effort + "-2", effort + "-3"])
    trials = [report(name) for name in names]
    times = [t for durations, _, _ in trials for t in durations]
    misses = [failed for _, failed, _ in trials]
    total = len(list(cases())) * len(trials)
    return {
        "effort": effort,
        "correct": total - sum(map(len, misses)),
        "total": total,
        "median_s": round(median(times), 2),
        "p90_s": round(quantiles(times, n=10, method="inclusive")[8], 2),
        "usd_per_300": round(sum(cost for _, _, cost in trials) / len(trials), 3),
        "misses_by_run": misses,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--export", action="store_true")
    if parser.parse_args().export:
        print(json.dumps(list(cases())))
    else:
        for effort in ["none", "low", "medium", "high"]:
            print(json.dumps(summarize(effort)))
