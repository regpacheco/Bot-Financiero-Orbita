import unittest

from ollama_proposal import validate_proposal


class ProposalTests(unittest.TestCase):
    def test_accepts_valid_proposal(self):
        forecast = {"symbol": "BTCUSDT", "candle_open_ms": 42}
        value = {**forecast, "action": "Mantener", "reason": " Pronóstico bajo. "}
        result = validate_proposal(value, forecast, False)
        self.assertEqual(result["reason"], "Pronóstico bajo.")

    def test_rejects_wrong_candle_symbol_and_unavailable_sell(self):
        forecast = {"symbol": "BTCUSDT", "candle_open_ms": 42}
        value = {**forecast, "action": "Mantener", "reason": "Pronóstico bajo."}
        for change in ({"symbol": "ETHUSDT"}, {"candle_open_ms": 41}, {"action": "Vender"}):
            with self.assertRaises(ValueError):
                validate_proposal({**value, **change}, forecast, False)
