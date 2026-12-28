import unittest
from unittest.mock import patch
import subprocess
from previous import previous, published


class ReleaseTests(unittest.TestCase):
    def test_excludes_future_current_and_unrelated_tags(self):
        tags = ["v1.1.8", "v1.1.10", "v1.1.11", "v2.0.0", "v1.1.10-rc.1", "other-1.1.9"]
        self.assertEqual(previous(tags, "1.1.11", "v"), "1.1.10")
        self.assertEqual(previous(tags, "1.1.11", "other-"), "1.1.9")
        with self.assertRaises(ValueError):
            previous(tags, "1.1.8", "v")

    @patch("previous.time.sleep")
    @patch("previous.subprocess.check_output")
    def test_retries_are_bounded(self, fetch, sleep):
        failure = subprocess.TimeoutExpired("gh", 90)
        fetch.side_effect = [failure, failure, "v1.2.3\n"]
        self.assertEqual(published(), ["v1.2.3"])
        self.assertEqual(sleep.call_count, 2)
        fetch.side_effect = failure
        with self.assertRaises(subprocess.TimeoutExpired):
            published()
        self.assertEqual(fetch.call_count, 6)
