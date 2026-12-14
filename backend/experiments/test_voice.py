import unittest

from voice_replay import ticks
from voice_score import match_ordinary, match_plan, visible


class VoiceTests(unittest.TestCase):
    def test_only_changed_pre_finish_snapshots(self):
        samples = [
            (0.5, [], "one"),
            (1.4, [], "one egg"),
            (4.5, [], "one egg and milk"),
        ]
        self.assertEqual(list(ticks(samples)), [(1.5, 1)])

    def test_late_drafts_cannot_overwrite_new_ones_or_finish(self):
        def reply(at, seconds, check=False):
            return {"at": at, "seconds": seconds, "check": check, "items": []}

        calls = [reply(1.5, 3), reply(3, 0.1), reply(3, 0.3, True), reply(4.5, 0.5)]
        self.assertEqual([c for _, c in visible(calls, 5)], calls[1:3])

    def test_target_matters_even_when_amount_matches(self):
        expected = [{"kind": "resize", "id": "f", "grams": 200}]
        calls = [{"items": [{"kind": "history"}]}, {"items": expected}]
        self.assertTrue(match_plan(calls, expected))
        self.assertFalse(match_plan(calls, [dict(expected[0], id="a")]))

    def test_failed_nutrition_and_extra_actions_are_not_matches(self):
        food = {"kind": "food", "name": "yogurt", "amount": 100, "unit": "gram"}
        expected = [["yogurt", 100, "g"]]
        calls = [{"items": [food]}, {"items": [[80, 6, 100]]}]
        self.assertTrue(match_ordinary(calls, expected))
        self.assertFalse(match_ordinary(calls[:1] + [{"error": "provider"}], expected))
        calls[0]["items"].append({"kind": "delete", "id": "d"})
        self.assertFalse(match_ordinary(calls, expected))
