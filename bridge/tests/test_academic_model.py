import unittest

from academic_model import DAY_MS, closed_features


class ClosedFeaturesTests(unittest.TestCase):
    def setUp(self):
        self.now = 100 * DAY_MS
        self.rows = [[d * DAY_MS, 0, 0, 0, d] for d in range(79, 101)]

    def test_ignores_open_candle_and_uses_twenty_returns(self):
        date, returns, distance, volatility = closed_features(self.rows, self.now)
        self.assertEqual(date, 99 * DAY_MS)
        self.assertEqual(len(returns), 20)
        self.assertAlmostEqual(returns[-1], 99 / 98 - 1)
        self.assertAlmostEqual(distance, 99 / 89.5 - 1)
        self.assertGreater(volatility, 0)

    def test_rejects_missing_or_duplicated_closed_candles(self):
        for rows in (self.rows[:-2], self.rows + [self.rows[-2]]):
            with self.assertRaises(ValueError):
                closed_features(rows, self.now)
