import json
import os
import threading
import time
import unittest
from dataclasses import replace
from decimal import Decimal as D
from http.server import ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.request import Request, urlopen
from unittest.mock import patch

from config import Config
from executor import PaperExecutor
from main import Bridge, Signal, handler
from mexc_client import sign
from risk import RiskBlocked, buy_size, daily_stop, exit_reason, validate_signal


class Market:
    def price(self, symbol):
        return D("100")


class CryptoTests(unittest.TestCase):
    def test_hmac(self):
        params = [("symbol", "BTCUSDT"), ("recvWindow", 5000), ("timestamp", 1700000000000)]
        self.assertEqual(sign("test-secret", params),
                         "symbol=BTCUSDT&recvWindow=5000&timestamp=1700000000000&signature="
                         "a4b2c9e8390e9bd856583c2eb47a5df7db1255895ee0bace0ae23f1d3eae1927")

    def test_risk(self):
        config = Config(stop_loss=D(".05"), take_profit=D(".10"))
        self.assertEqual(buy_size(config, D(15), D(90)), D(10))
        with self.assertRaises(RiskBlocked):
            buy_size(config, D(50), D(100))
        self.assertTrue(daily_stop(D(75), D(100), D(25)))
        self.assertEqual(exit_reason(D(95), D(100), config), "stop-loss")
        self.assertEqual(exit_reason(D(110), D(100), config), "take-profit")
        stale = Signal("x", "BTCUSDT", "BUY", D(1), D(100), 60)
        with self.assertRaises(RiskBlocked):
            validate_signal(stale, config, now=100)


class PaperTests(unittest.TestCase):
    def setUp(self):
        self.folder = TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        root = Path(self.folder.name)
        self.config = Config(database=root / "paper.db", kill_file=root / "STOP", token="a" * 32)
        self.execution = PaperExecutor(self.config, Market())
        self.addCleanup(self.execution.db.close)
        self.bridge = Bridge(self.config, self.execution)

    def signal(self, identifier, action):
        return Signal(identifier, "BTCUSDT", action, D(1), D(100), time.time())

    def test_fill_duplicate_and_pnl(self):
        buy = self.signal("buy", "BUY")
        self.assertEqual(self.bridge.submit(buy), "filled")
        self.assertEqual(self.bridge.submit(buy), "filled")
        self.assertEqual(self.execution.cash(), D(9975))
        qty = self.execution.positions()["BTCUSDT"][0]
        self.assertLess(qty, D(".25"))
        self.assertEqual(self.bridge.submit(self.signal("sell", "SELL")), "filled")
        self.assertEqual(self.execution.positions(), {})
        self.assertLess(self.execution.cash(), D(10000))
        pnl = self.execution.db.execute("SELECT pnl FROM signals WHERE id='sell'").fetchone()[0]
        self.assertEqual(D(pnl).quantize(D(".000001")), (self.execution.cash() - D(10000)).quantize(D(".000001")))

    def test_kill_switch_blocks_orders(self):
        self.config.kill_file.touch()
        with self.assertRaises(RiskBlocked):
            self.bridge.submit(self.signal("buy", "BUY"))

    def test_http_paper_round_trip(self):
        with ThreadingHTTPServer(("127.0.0.1", 0), handler(self.bridge)) as server:
            worker = threading.Thread(target=server.serve_forever)
            worker.start()
            try:
                for side in ("BUY", "SELL"):
                    payload = json.dumps(dict(id=side, symbol="BTCUSDT", action=side,
                                              confidence=1, price=100, timestamp=time.time())).encode()
                    request = Request(f"http://127.0.0.1:{server.server_port}/signals", data=payload,
                                      headers={"Authorization": "Bearer " + self.config.token})
                    with urlopen(request, timeout=3) as response:
                        self.assertEqual(json.load(response)["status"], "filled")
                self.assertEqual(self.execution.positions(), {})
            finally:
                server.shutdown()
                worker.join()

    def test_live_block_is_unconditional(self):
        for modo in ("live", "real"):
            with patch.dict(os.environ, {"TRADING_MODE": modo, "CONFIRM_LIVE": "yes"}):
                with self.assertRaisesRegex(ValueError, "solo admite"):
                    Config.from_env()

    def test_paper_block_and_dedup_survive_restart(self):
        stale = Signal("expired", "BTCUSDT", "BUY", D(1), D(100), time.time() - 120)
        with self.assertRaisesRegex(RiskBlocked, "vencida"):
            self.bridge.submit(stale)
        resumed = PaperExecutor(self.config, Market())
        self.addCleanup(resumed.db.close)
        next_bridge = Bridge(self.config, resumed)
        renewed = self.signal("expired", "BUY")
        with self.assertRaisesRegex(RiskBlocked, "vencida"):
            next_bridge.submit(renewed)
        self.assertEqual(resumed.cash(), self.config.initial_cash)
        self.assertEqual(resumed.recent()[0]["status"], "blocked")
        self.assertIsNotNone(resumed.recent()[0]["recorded_at"])
        self.assertEqual(len(resumed.recent()), 1)

    def test_paper_valuation_marks_position_after_fill(self):
        self.bridge.submit(self.signal("sample", "BUY"))
        _, valuation = self.bridge.paper_valuation
        self.assertGreater(D(valuation["exposure"]), D(0))
        self.assertEqual(D(valuation["equity"]), self.execution.cash() + D(valuation["exposure"]))
        self.assertLess(D(valuation["open_pnl"]), D(0))
        self.bridge.submit(self.signal("sale", "SELL"))
        self.assertEqual(D(self.bridge.paper_valuation[1]["exposure"]), D(0))

    def test_sms_sends_only_new_native_paper_signals(self):
        from sms_alerts import SmsAlerts
        sent = []
        settings = Path(self.folder.name) / "sms.json"
        def transport(config, body):
            sent.append(body)
        sms = SmsAlerts(self.bridge, path=settings, sender=transport)
        sms.configure(dict(account_sid="AC" + "1" * 32, auth_token="2" * 32,
                           sender="+15555550100", recipient="+525555550100"))
        self.assertEqual(settings.stat().st_mode & 0o777, 0o600)
        no_quantity = self.signal("manual", "BUY")
        fresh = replace(self.signal("orbita", "BUY"), paper_quantity=D("0.01"))
        outdated = replace(fresh, id="old", timestamp=time.time() - 150)
        for signal in (no_quantity, fresh, fresh, outdated):
            sms.enqueue(signal)
        sms.deliver_one()
        sms.deliver_one()
        self.assertEqual(len(sent), 1)
        self.assertIn("COMPRA BTCUSDT", sent[0])
        self.assertIn("https://www.mexc.com/exchange/BTC_USDT", sent[0])
        self.assertEqual(sms.status()["last"], "accepted")
        sell = replace(self.signal("other", "SELL"), paper_quantity=D("0.01"))
        sms.enqueue(sell)
        sms.disable()
        sms.deliver_one()
        self.assertEqual(sms.status(), {"enabled": False, "last": "canceled"})
        self.assertEqual(len(sent), 1)

    def test_sms_test_uses_queue_without_creating_an_order(self):
        from sms_alerts import SmsAlerts
        sent = []
        settings = Path(self.folder.name) / "sms.json"
        sms = SmsAlerts(self.bridge, path=settings, sender=lambda config, body: sent.append(body))
        with self.assertRaises(ValueError):
            sms.enqueue_test()
        sms.configure(dict(account_sid="AC" + "1" * 32, auth_token="2" * 32,
                           sender="+15555550100", recipient="+525555550100"))
        sms.enqueue_test()
        with self.assertRaises(ValueError):
            sms.enqueue_test()
        sms.deliver_one()
        self.assertEqual(len(sent), 1)
        self.assertIn("prueba de alertas SMS", sent[0])
        self.assertEqual(sms.status()["last"], "accepted")
        self.assertEqual(sms.db.execute("SELECT COUNT(*) FROM signals").fetchone()[0], 0)

    def test_sms_does_not_resend_an_uncertain_delivery(self):
        from sms_alerts import SmsAlerts
        sent = []
        settings = Path(self.folder.name) / "sms.json"
        def timeout(config, body):
            sent.append(body)
            raise TimeoutError()
        sms = SmsAlerts(self.bridge, path=settings, sender=timeout)
        sms.configure(dict(account_sid="AC" + "1" * 32, auth_token="2" * 32,
                           sender="+15555550100", recipient="+525555550100"))
        signal = replace(self.signal("sale", "SELL"), paper_quantity=D("0.01"))
        sms.enqueue(signal)
        sms.deliver_one()
        resumed = SmsAlerts(self.bridge, path=settings, sender=timeout)
        resumed.enqueue(signal)
        resumed.deliver_one()
        self.assertEqual(len(sent), 1)
        self.assertIn("VENTA BTCUSDT", sent[0])
        self.assertEqual(resumed.status()["last"], "uncertain")

    def test_paper_audit_chain_is_exportable_and_append_only(self):
        import sqlite3
        from paper_audit import rows
        self.bridge.submit(self.signal("buy", "BUY"))
        self.bridge.submit(self.signal("sell", "SELL"))
        audit = list(rows(self.execution.db))
        self.assertEqual([r["data"]["action"] for r in audit], ["BUY", "SELL"])
        self.assertEqual(audit[1]["previous"], audit[0]["digest"])
        with self.assertRaises(sqlite3.IntegrityError):
            self.execution.db.execute("UPDATE paper_audit SET payload='{}' WHERE sequence=1")

    def test_account_gateway_rejects_order_routes_and_signature_override(self):
        from account_read import validate_route
        self.assertEqual(validate_route("allOrders", "symbol=BTCUSDT&limit=25"),
                         [("symbol", "BTCUSDT"), ("limit", "25")])
        for route, query in (("order", "symbol=BTCUSDT"), ("account", "signature=override"),
                             ("allOrders", "symbol=BTCUSDT&symbol=ETHUSDT")):
            with self.assertRaises(ValueError):
                validate_route(route, query)

    def test_book_ioc_partial_rounds_and_cancels_remainder(self):
        from paper_book import simulate
        rules = {"status": "1", "quoteAsset": "USDT", "baseAssetPrecision": 2,
                 "takerCommission": "0.001", "baseSizePrecision": "0.01",
                 "quoteAmountPrecisionMarket": "1"}
        book = {"bids": [["99.9", "0.05"]], "asks": [["100", "0.051"], ["102", "100"]]}
        buy = simulate(book, rules, "BUY", D(25), D(100), D(5))
        self.assertEqual(buy.quantity, D("0.05"))
        self.assertLess(buy.quote + buy.fee, D(25))
        self.assertTrue(buy.partial)
        sell = simulate(book, rules, "SELL", D("0.25"), D(100), D(5))
        self.assertEqual(sell.quantity, D("0.05"))
        self.assertTrue(sell.partial)
        with self.assertRaisesRegex(RiskBlocked, "Liquidez"):
            simulate(book, rules, "BUY", D("0.10"), D(100), D(5))
