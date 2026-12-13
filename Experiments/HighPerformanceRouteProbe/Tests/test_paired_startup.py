import unittest

from paired_startup import SCENARIOS, summarize


class PairedStartupTests(unittest.TestCase):
    @staticmethod
    def pairs(count=20):
        # The baseline decreases as the added delay increases. Subtracting
        # separate percentiles would produce a different result.
        return [[name, "automatic" if i % 2 else "standard", str(5000 - i * 100), "4900", "yes"]
                for name in SCENARIOS for i in range(count)]

    def test_paired_percentiles_and_minimum_coverage(self):
        for group in summarize(self.pairs()).values():
            self.assertEqual(group["medianAddedMS"], 850)
            self.assertEqual(group["p95AddedMS"], 1700)
            self.assertTrue(group["meetsTimingAndRecoveryTarget"])
        for group in summarize(self.pairs(19)).values():
            self.assertFalse(group["meetsTimingAndRecoveryTarget"])
        untested = summarize(self.pairs()[:20])["udp_unavailable"]
        self.assertIsNone(untested["p95AddedMS"])
        self.assertFalse(untested["meetsTimingAndRecoveryTarget"])

    def test_inclusive_two_second_boundary_fails(self):
        rows = self.pairs()
        for row in rows[-2:]:
            row[3] = str(int(row[2]) + 2000)
        report = summarize(rows)["udp_unavailable"]
        self.assertEqual(report["p95AddedMS"], 2000)
        self.assertFalse(report["meetsTimingAndRecoveryTarget"])

    def test_failed_pair_does_not_disappear(self):
        rows = self.pairs(21)
        rows[0][2] = "failed"
        rows[1][3] = "failed"
        group = summarize(rows)["unsupported"]
        self.assertEqual(group["pairs"], 21)
        self.assertEqual(group["complete"], 19)
        self.assertEqual(group["standardFailures"], 1)
        self.assertEqual(group["automaticFailures"], 1)
        self.assertFalse(group["meetsTimingAndRecoveryTarget"])

    def test_order_and_restoration_are_independent(self):
        for index, value in ((1, "automatic"), (4, "no"), (4, "unknown")):
            rows = self.pairs()
            rows[0][index] = value
            report = summarize(rows)
            self.assertFalse(report["unsupported"]["meetsTimingAndRecoveryTarget"])
            self.assertTrue(report["udp_unavailable"]["meetsTimingAndRecoveryTarget"])

    def test_reject_invalid_measurements(self):
        for value in ("", "0", "-1", "1e3", "inf"):
            rows = self.pairs()
            rows[0][3] = value
            with self.assertRaises(ValueError):
                summarize(rows)
