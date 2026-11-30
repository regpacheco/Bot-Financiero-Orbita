import json
import tempfile
import threading
import time
import unittest
from contextlib import ExitStack, contextmanager
from decimal import Decimal
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from unittest.mock import patch

from academic_model import AcademicModel, DAY_MS
from config import Config
from executor import PaperExecutor
from main import Bridge, handler
from mexc_client import MexcError
from ollama_proposal import validate_proposal


class AcademicCycleTests(unittest.TestCase):
    def setUp(self):
        directory = self.enterContext(tempfile.TemporaryDirectory())
        path = Path(directory)
        self.config = Config(database=path / "academic.sqlite3", kill_file=path / "STOP",
                             token="test-token-for-local-tests", initial_cash=Decimal("50000"),
                             fee_bps=Decimal(0), symbols=("BTCUSDT",))
        self.day = int(time.time() * 1000) // DAY_MS * DAY_MS
        self.candles = [[self.day - i * DAY_MS, 100, 100, 100, 100] for i in range(21, 0, -1)]
        self.model = AcademicModel.__new__(AcademicModel)
        self.model.contract = {"par": "BTCUSDT", "arquitectura": "LSTM"}
        self.model.validation = self.model.trace = None
        self.model.predict = lambda *_: 0.01
        self.enterContext(patch.dict("os.environ", {"ORBITA_ACADEMIC_PAPER": "1",
            "ACADEMIC_MODEL_DIR": "unused-fixture", "OLLAMA_MODEL": "fixture"}))
        self.enterContext(patch("main.AcademicModel", return_value=self.model))
        self.market = self.enterContext(patch("main.MexcClient")).return_value
        self.market.candles.return_value = self.candles
        self.market.price.return_value = Decimal(100)
        self.propose = self.enterContext(patch("main.propose", side_effect=self.buy))

    @staticmethod
    def buy(_, forecast, position):
        return validate_proposal({**forecast, "action": "Comprar", "reason": "Dato de prueba"},
                                 forecast, position)

    @contextmanager
    def running(self):
        executor = PaperExecutor(self.config, self.market)
        with ExitStack() as stack:
            stack.callback(executor.db.close)
            server = stack.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), handler(Bridge(self.config, executor))))
            thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.02})
            thread.start()
            stack.callback(thread.join)
            stack.callback(server.shutdown)
            yield server.server_port, executor

    def post(self, port, path="/academic/cycle", token=None, data=None, scheduled=False):
        headers = {"Authorization": "Bearer " + (self.config.token if token is None else token)}
        if scheduled:
            headers["X-Orbita-Academic-Scheduled"] = "1"
        body = json.dumps(data).encode() if data is not None else None
        req = Request(f"http://127.0.0.1:{port}{path}", method="POST", headers=headers, data=body)
        try:
            with urlopen(req, timeout=3) as res:
                return res.status, json.load(res)
        except HTTPError as error:
            with error:
                return error.code, json.load(error)

    def assert_safe(self, code, cash=Decimal("50000")):
        with self.running() as (port, executor):
            self.assertEqual(self.post(port)[0], code)
            self.assertEqual(executor.cash(), cash)
            self.assertFalse(executor.positions())
            self.assertFalse(executor.pending())

    def test_mexc_timeout_or_rate_limit(self):
        for error in (TimeoutError(), MexcError(429)):
            with self.subTest(error=type(error).__name__):
                self.market.candles.side_effect = error
                self.assert_safe(503)
        self.propose.assert_not_called()

    def test_stale_candle(self):
        self.market.candles.return_value = self.candles[:-1]
        self.assert_safe(503)
        self.propose.assert_not_called()

    def test_ollama_offline(self):
        self.propose.side_effect = ConnectionRefusedError()
        self.assert_safe(503)

    def test_ollama_invalid_json(self):
        self.propose.side_effect = lambda *_: json.loads("{invalid")
        self.assert_safe(503)

    def test_invalid_token(self):
        with self.running() as (port, executor):
            self.assertEqual(self.post(port, token="incorrecto")[0], 401)
            self.assertFalse(executor.recent())
        self.market.candles.assert_not_called()

    def test_insufficient_cash(self):
        with self.running() as (_, executor):
            executor.set_setting("cash", 0)
        self.assert_safe(409, cash=Decimal(0))

    def test_duplicate_candle(self):
        with self.running() as (port, executor):
            status, data = self.post(port)
            self.assertEqual((status, data["status"]), (200, "filled"))
            cash = executor.cash()
            self.assertTrue(self.post(port)[1]["duplicate"])
            self.assertEqual(executor.cash(), cash)
            self.assertEqual(len(executor.recent()), 1)
        self.propose.assert_called_once()

    def test_restart_after_daily_close_preserves_position_and_decision(self):
        with self.running() as (port, executor):
            self.assertEqual(self.post(port, "/academic/control", data={"action": "start"})[0], 200)
            status, data = self.post(port, scheduled=True)
            self.assertEqual((status, data["status"]), (200, "filled"))
            before = (executor.cash(), executor.positions())
        with self.running() as (port, executor):
            self.assertEqual(executor.setting("academic_schedule"), "running")
            self.assertTrue(self.post(port, scheduled=True)[1]["duplicate"])
            self.assertEqual((executor.cash(), executor.positions()), before)
            self.assertEqual(len(executor.recent()), 1)

    def test_stop_button_blocks_manual_and_scheduled_cycles(self):
        with self.running() as (port, executor):
            self.assertEqual(self.post(port, "/academic/control", data={"action": "stop"})[1],
                             {"academic_schedule": "stopped"})
            self.assertEqual(self.post(port)[0], 409)
            self.assertEqual(self.post(port, scheduled=True)[0], 409)
            self.assertFalse(executor.recent())
        self.propose.assert_not_called()
