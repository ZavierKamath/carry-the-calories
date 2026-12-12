import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace

import capacity


class GuardTests(unittest.TestCase):
    def test_free_only(self):
        self.assertTrue(capacity.eligible(["FREE_TRIAL"], 2, 12, 200))
        for args in [
            ([], 2, 12, 200),
            (["PAY_AS_YOU_GO"], 2, 12, 200),
            (["FREE_TRIAL"], 0, 12, 200),
            (["FREE_TRIAL"], 2, 0, 200),
            (["FREE_TRIAL"], 2, 12, 49),
        ]:
            self.assertFalse(capacity.eligible(*args))

    def test_uncertain_launch_cannot_switch_domain_or_token(self):
        class TestCompute:
            def __init__(self):
                self.attempts = []

            def launch_instance(self, details, opc_retry_token):
                self.attempts.append((details.availability_domain, opc_retry_token))
                if len(self.attempts) == 1:
                    raise TimeoutError()
                return SimpleNamespace(data=SimpleNamespace(id="vm1"))

        client = TestCompute()
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "carry_key.pub").write_text("ssh-ed25519 test")
            options = {
                "ads": ["a", "b"],
                "compartment": "carry",
                "image": "ubuntu",
                "subnet": "subnet",
            }
            with self.assertRaises(TimeoutError):
                capacity.launch(client, options, root)
            self.assertEqual(capacity.launch(client, options, root), "vm1")
            self.assertEqual(client.attempts[0], client.attempts[1])
            self.assertEqual(capacity.launch(client, options, root), "vm1")
            self.assertEqual(len(client.attempts), 2)
