import json
import unittest
from pathlib import Path
from draft import Draft


class Replay(unittest.TestCase):
    def test_prefixes(self):
        root = Path(__file__).parent
        results = {
            r["case"]: r["rows"]
            for r in map(
                json.loads,
                (root / "results/refined.jsonl").read_text().splitlines(),
            )
        }
        scenarios = json.loads((root / "partial.json").read_text())
        for name in ["fruit", "late", "undo", "revise", "compound"]:
            draft = Draft()
            for key, _, expected in scenarios:
                if key.startswith("partial/" + name + "-"):
                    draft.receive(int(key.split("-")[-1]), results[key])
                    # No erroneous quantities should be shown as stable.
                    self.assertEqual(draft.stable, expected[: len(draft.stable)])
            if name == "fruit":
                self.assertEqual(
                    draft.stable, [["apple", 100, "g"], ["banana", 200, "g"]]
                )
            final = results["piper/" + name]
            draft.receive(10, final, final=True)
            self.assertEqual(draft.stable, final)
            draft.receive(8, [["stale", 1, "each"]])
            self.assertEqual(draft.stable, final)

    def test_retract(self):
        draft = Draft()
        rice = [["rice", 1, "cup"]]
        draft.receive(1, rice)
        self.assertEqual(draft.stable, [])
        draft.receive(2, rice)
        self.assertEqual(draft.stable, rice)
        draft.receive(1, [])
        self.assertEqual(draft.stable, rice)
        draft.receive(3, [])
        self.assertEqual(draft.stable, [])
