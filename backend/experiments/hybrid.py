"""Replay recorded API calls on the clock of each growing audio clip."""

import json
from statistics import median

from score_streams import ROOT, equivalent


def route(policy, revision, count):
    if policy == "luna":
        return "luna"
    if policy == "terra" or revision == count:
        return "terra"
    if policy in ("third", "anchored") and revision % 3 == 0:
        return "terra"
    if policy in ("anchored", "parallel-anchor") and revision > 3 and revision % 3:
        return "anchored"
    return "luna"


def simulate(snapshots, responses, background=None):
    """Seconds with the complete intended draft visible, before stop."""
    events = [(t, 0, i) for i, (t, _) in enumerate(snapshots)]
    sources = {1: responses, 2: background or {}}
    for i, (timestamp, _) in enumerate(snapshots[:-1]):
        for priority, source in sources.items():
            if priority == 2 and i not in source:
                continue
            reply = source[i]
            if "error" not in reply and timestamp + reply["seconds"] < snapshots[-1][0]:
                events.append((timestamp + reply["seconds"], priority, i))
    last = snapshots[0][0]
    shown = (-1, 0)
    target = 0
    correct = 0
    for t, priority, i in sorted(events):
        revision, model = shown
        if model and equivalent(sources[model][revision]["rows"], snapshots[target][1]):
            correct += t - last
        last = t
        if priority:
            shown = max(shown, (i, priority))
        else:
            target = i
    return correct


def sessions():
    scripts = json.loads((ROOT / "long_sessions.json").read_text())
    clips = json.loads((ROOT / "long_audio.json").read_text())
    for session, samples in clips.items():
        steps = scripts[session.split("-")[1]]
        assert len(steps) == len(samples)
        expected = []
        snapshots = []
        for (_, add, *remove), (timestamp, text) in zip(steps, samples):
            expected = [
                r for i, r in enumerate(expected) if not remove or i not in remove[0]
            ] + add
            snapshots.append((timestamp, expected, text))
        yield session, snapshots


def load(model):
    path = ROOT / "results" / f"long-{model}.jsonl"
    return {r["case"]: r for r in map(json.loads, path.read_text().splitlines())}


def anchored_cases():
    # Feed Luna the previous Terra snapshot, not the gold label or future audio.
    terra = load("terra")
    for session, samples in sessions():
        for i, (_, expected, text) in enumerate(samples, 1):
            if route("anchored", i, len(samples)) != "anchored":
                continue
            checkpoint = i - i % 3
            previous = terra[f"{session}/{checkpoint}"]["rows"]
            prompt = (
                "Update the reference draft using the complete new transcript. "
                "Preserve earlier entries unless revised or removed. Do not count "
                "the same words twice. The reference may be wrong.\n"
                + json.dumps(
                    {
                        "previous_transcript": samples[checkpoint - 1][2],
                        "reference_draft": previous,
                        "new_transcript": text,
                    }
                )
            )
            yield [f"{session}/{i}", prompt, expected]


def score(policy, runs):
    correct = duration = cost = 0
    final, live, times, stop = [], [], [], []
    for session, samples in sessions():
        replies = []
        background = {}
        for i, (timestamp, expected, _) in enumerate(samples, 1):
            model = route(policy, i, len(samples))
            if model == "anchored":
                checkpoint = i - i % 3
                if (
                    samples[checkpoint - 1][0]
                    + runs["terra"][f"{session}/{checkpoint}"]["seconds"]
                    > timestamp
                ):
                    model = "luna"
            reply = runs[model][f"{session}/{i}"]
            replies.append(reply)
            cost += reply.get("cost", 0)
            complete = i == len(samples)
            latency = reply.get("seconds")
            if (
                policy in ("parallel", "parallel-anchor")
                and not complete
                and i % 3 == 0
            ):
                check = runs["terra"][f"{session}/{i}"]
                background[i - 1] = check
                cost += check["cost"]
                latency = (
                    min(latency, check["seconds"]) if latency else check["seconds"]
                )
                reply = check
            (final if complete else live).append(
                "rows" in reply and equivalent(reply["rows"], expected)
            )
            if latency is not None:
                (stop if complete else times).append(latency)
        correct += simulate([(t, rows) for t, rows, _ in samples], replies, background)
        duration += samples[-1][0] - samples[0][0]
    return {
        "policy": policy,
        "live": sum(live),
        "drafts": len(live),
        "correct_time_pct": round(correct / duration * 100, 1),
        "median_update": median(times),
        "median_stop": median(stop),
        "final": sum(final),
        "sessions": len(final),
        "usd": round(cost, 6),
    }


if __name__ == "__main__":
    runs = {model: load(model) for model in ["luna", "terra", "anchored"]}
    for policy in [
        "luna",
        "final",
        "third",
        "anchored",
        "parallel",
        "parallel-anchor",
        "terra",
    ]:
        print(json.dumps(score(policy, runs)))
