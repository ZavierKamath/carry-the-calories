import unittest

from hybrid import route, simulate


class HybridTest(unittest.TestCase):
    def test_schedule(self):
        self.assertEqual(
            [route("third", i, 7) for i in range(1, 8)],
            ["luna", "luna", "terra", "luna", "luna", "terra", "terra"],
        )

    def test_background_terra_can_correct_luna_but_cannot_rewind(self):
        rice = [["rice", 1, "cup"]]
        egg = [["egg", 1, "each"]]
        snapshots = [(0, rice), (2, egg), (4, egg)]
        responses = [
            {"rows": [], "seconds": 0.5},
            {"rows": egg, "seconds": 0.5},
            {"rows": egg, "seconds": 1},
        ]
        self.assertEqual(
            simulate(snapshots, responses, {0: {"rows": rice, "seconds": 1}}), 2.5
        )
        self.assertEqual(
            simulate(snapshots, responses, {0: {"rows": rice, "seconds": 3}}), 1.5
        )

    def test_late_response_never_overwrites_newer_rows(self):
        first = [["rice", 1, "cup"]]
        second = [["egg", 1, "each"]]
        snapshots = [(0, first), (1, second), (3, second)]
        responses = [
            {"rows": first, "seconds": 2},
            {"rows": second, "seconds": 0.5},
            {"rows": second, "seconds": 1},
        ]
        # First response is stale at t=2. Correct from t=1.5 until stop at t=3.
        self.assertEqual(simulate(snapshots, responses), 1.5)
