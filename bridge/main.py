import asyncio
import fcntl
import hmac
import json
import logging
import os
import re
import sqlite3
import threading
import time
import uuid
from dataclasses import dataclass
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from academic_model import AcademicModel
from ollama_proposal import propose
from config import Config
from dense_market import forecast as dense_forecast
from executor import PaperExecutor
from mexc_client import MexcClient, MexcError
from sms_alerts import SmsAlerts
from account_read import credentials, validate_route
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, urlsplit
from urllib.request import Request, urlopen
from risk import RiskBlocked, buy_size, daily_stop, exit_reason, validate_signal

LOG = logging.getLogger("orbita")
D = Decimal


@dataclass(frozen=True)
class Signal:
    id: str
    symbol: str
    action: str
    confidence: Decimal
    price: Decimal
    timestamp: float
    paper_quantity: Decimal | None = None

    @classmethod
    def parse(cls, body):
        if not isinstance(body, dict):
            raise ValueError("Se requiere un objeto JSON")
        identifier, symbol, action = (body[key] for key in ("id", "symbol", "action"))
        values = [D(str(body[key])) for key in ("confidence", "price", "timestamp")]
        if (not isinstance(identifier, str) or not re.fullmatch(r"[A-Za-z0-9:._-]{1,128}", identifier)
                or not isinstance(symbol, str) or not isinstance(action, str)
                or action not in {"BUY", "SELL", "HOLD"}
                or not all(value.is_finite() for value in values)
                or not 0 <= values[0] <= 1 or values[1] <= 0 or not 0 < values[2] < 10**11):
            raise ValueError("Señal inválida")
        quantity = body.get("paper_quantity")
        if quantity is not None:
            quantity = D(str(quantity))
            if not quantity.is_finite() or not 0 < quantity <= D("1e18"):
                raise ValueError("Cantidad PAPER inválida")
        return cls(identifier, symbol, action, values[0], values[1], float(values[2]), quantity)


class Bridge:
    def __init__(self, config, executor):
        self.config, self.executor = config, executor
        self.market = executor.client
        self.lock = threading.RLock()
        self.tick_lock = threading.Lock()
        self.ticks = {}
        self.stop_reason = ""
        self.paper_valuation = None
        self.sms = None

    def academic_schedule(self):
        last_day = None
        while True:
            time.sleep(10)
            with self.lock:
                running = self.executor.setting("academic_schedule") == "running"
                stopped = self.stopped()
            now = datetime.now(timezone.utc)
            if not running or stopped or last_day == now.date() or (now.hour == 0 and now.minute < 2):
                continue
            request = Request(f"http://127.0.0.1:{self.config.port}/academic/cycle", method="POST",
                              headers={"Authorization": "Bearer " + self.config.token,
                                       "X-Orbita-Academic-Scheduled": "1"})
            try:
                with urlopen(request, timeout=60):
                    last_day = now.date()
            except HTTPError as error:
                if error.code == 409:
                    with self.lock:
                        if self.executor.setting("academic_schedule") == "running":
                            last_day = now.date()
                else:
                    LOG.warning("Ciclo académico programado no disponible (HTTP %s)", error.code)
                    time.sleep(50)
            except (URLError, TimeoutError):
                LOG.warning("Ciclo académico programado: puente sin respuesta")
                time.sleep(50)

    def stopped(self):
        return bool(self.stop_reason or self.config.kill_file.exists())

    def prices(self, symbols):
        now = time.monotonic()
        with self.tick_lock:
            fresh = {s: price for s, (ts, price) in self.ticks.items()
                     if s in symbols and now - ts < 3}
        missing = set(symbols) - fresh.keys()
        if len(missing) > 1:
            market = self.market.prices()
            fresh.update({symbol: market[symbol] for symbol in missing})
        else:
            fresh.update({symbol: self.market.price(symbol) for symbol in missing})
        if any(not price.is_finite() or price <= 0 for price in fresh.values()):
            raise RuntimeError("Cotización inválida")
        return fresh

    def risk_snapshot(self, symbols=()):
        positions = self.executor.positions()
        prices = self.prices(set(positions) | set(symbols))
        exposure = sum((qty * prices[s] for s, (qty, _) in positions.items()), D(0))
        cash = self.executor.cash()
        day = datetime.now(timezone.utc).date().isoformat()
        key = "day-" + day
        equity = cash + exposure
        if self.config.mode == "paper":
            self.update_paper_valuation(positions, prices, cash)
        baseline = self.executor.setting(key)
        if baseline is None:
            baseline = str(equity)
            self.executor.set_setting(key, baseline)
        latch = self.executor.setting("loss_latch")
        if latch == day or daily_stop(equity, D(baseline), self.config.daily_loss):
            self.executor.set_setting("loss_latch", day)
            self.stop_reason = "Límite de pérdida diaria"
            raise RiskBlocked(self.stop_reason)
        return positions, prices, cash, exposure

    def update_paper_valuation(self, positions, prices, cash):
        exposure = sum((qty * prices[s] for s, (qty, _) in positions.items()), D(0))
        cost = sum((basis for _, basis in positions.values()), D(0))
        self.paper_valuation = (time.monotonic(), {
            "equity": str(cash + exposure), "exposure": str(exposure), "open_pnl": str(exposure - cost),
        })

    def submit(self, signal):
        if self.config.mode != "paper":
            return self.execute_signal(signal)
        with self.lock:
            existing = self.executor.duplicate(signal.id, signal.symbol, signal.action)
            if existing == "blocked":
                raise RiskBlocked(self.executor.block_reason(signal.id) or "Señal bloqueada")
            try:
                return self.execute_signal(signal)
            except RiskBlocked as error:
                self.executor.record_block(signal, str(error))
                raise

    def execute_signal(self, signal):
        with self.lock:
            existing = self.executor.duplicate(signal.id, signal.symbol, signal.action)
            if existing:
                return existing
            validate_signal(signal, self.config)
            if self.stopped():
                raise RiskBlocked("Bot detenido")
            self.executor.reconcile()
            if self.executor.pending():
                raise RiskBlocked("Hay una orden pendiente de reconciliar")
            positions, prices, cash, exposure = self.risk_snapshot([signal.symbol])
            validate_signal(signal, self.config)
            quantity = positions.get(signal.symbol, (D(0), D(0)))[0]
            if signal.action == "HOLD" or (signal.action == "SELL" and quantity == 0) or (signal.action == "BUY" and quantity > 0):
                self.ignore(signal)
                return "ignored"
            size = quantity
            if signal.action == "BUY":
                slip = self.config.slippage_bps / D(10000)
                fee = self.config.fee_bps / D(10000)
                size = buy_size(self.config, cash, exposure)
                if self.config.mode == "live":
                    size /= 1 + max(slip, fee)
            if self.stopped():
                raise RiskBlocked("Bot detenido")
            result = self.executor.execute(signal.id, signal.symbol, signal.action, size, prices[signal.symbol])
            if self.config.mode == "paper":
                self.update_paper_valuation(self.executor.positions(), prices, self.executor.cash())
            return result

    def ignore(self, signal):
        with self.executor.db:
            self.executor.intent(signal.id, signal.symbol, signal.action)
            self.executor.db.execute("UPDATE signals SET status='ignored' WHERE id=?", (signal.id,))
            if self.config.mode == "paper":
                reason = {"BUY": "Ya hay una posición para este par",
                          "SELL": "El puente no tiene una posición para cerrar",
                          "HOLD": "La estrategia indicó mantener"}
                self.executor.record_decision(signal.id, reason[signal.action])

    def monitor(self):
        while True:
            try:
                with self.lock:
                    if self.stopped():
                        self.stop_reason = self.stop_reason or "Kill switch"
                        if self.executor.pending():
                            self.executor.cancel_open()
                    else:
                        self.executor.reconcile()
                        if not self.executor.pending():
                            positions, prices, _, _ = self.risk_snapshot()
                            for symbol, (quantity, cost) in positions.items():
                                if self.stopped():
                                    break
                                reason = exit_reason(prices[symbol], cost / quantity, self.config)
                                if reason:
                                    status = self.executor.execute(f"{reason}:{uuid.uuid4().hex}", symbol,
                                                                   "SELL", quantity, prices[symbol])
                                    if self.config.mode == "paper":
                                        self.update_paper_valuation(self.executor.positions(), prices, self.executor.cash())
                                    if status == "pending":
                                        break
            except (MexcError, ValueError, RuntimeError, KeyError, InvalidOperation):
                LOG.warning("El monitor no pudo completar una consulta o una orden; reintentará la reconciliación")
            time.sleep(5 if self.config.mode == "paper" else 10)

    async def stream(self):
        try:
            async for symbol, price in self.market.ticks(self.config.symbols):
                if symbol in self.config.symbols and price.is_finite() and price > 0:
                    with self.tick_lock:
                        self.ticks[symbol] = (time.monotonic(), price)
        except ImportError:
            LOG.info("WebSocket sin dependencias o esquemas; usando cotizaciones REST")


def handler(bridge):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, code, data):
            body = json.dumps(data, default=float).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def authorized(self):
            expected = ("Bearer " + bridge.config.token).encode("ascii")
            provided = self.headers.get("Authorization", "").encode("utf-8")
            return hmac.compare_digest(provided, expected)

        def do_GET(self):
            destino = urlsplit(self.path)
            if destino.path == "/academic/dense":
                if not self.authorized():
                    return self.reply(401, {"error": "Credencial local inválida"})
                try:
                    symbol = parse_qs(destino.query).get("symbol", ["BTCUSDT"])
                    if len(symbol) != 1 or not re.fullmatch(r"[A-Z0-9]{1,30}USDT", symbol[0]):
                        return self.reply(400, {"error": "Par USDT inválido."})
                    rows = MexcClient().candles(symbol[0], limit=95)
                    return self.reply(200, dense_forecast(rows, int(time.time() * 1000), symbol=symbol[0]))
                except (OSError, ValueError, TypeError, IndexError, KeyError, MexcError):
                    return self.reply(503, {"error": "No se pudo cargar el modelo denso o las velas cerradas de MEXC."})
            if destino.path in ("/academic/forecast", "/academic/proposal"):
                if not self.authorized():
                    return self.reply(401, {"error": "Credencial local inválida"})
                return self.academic(destino.path)
            if destino.path.startswith("/mexc-read/"):
                if not self.authorized():
                    return self.reply(401, {"error": "Credencial local inválida"})
                try:
                    ruta = destino.path.removeprefix("/mexc-read/")
                    parametros = validate_route(ruta, destino.query)
                    key, secret = credentials()
                    if not key or not secret:
                        return self.reply(412, {"error": "Configura una clave de solo lectura en el servidor PAPER."})
                    datos = MexcClient(key, secret).request(ruta, parametros, private=True)
                    return self.reply(200, datos)
                except ValueError as error:
                    return self.reply(400, {"error": str(error)})
                except MexcError as error:
                    return self.reply(502, {"error": str(error)})
                except (OSError, RuntimeError):
                    return self.reply(503, {"error": "No se pudo consultar la cuenta MEXC."})
            if self.path != "/health":
                return self.reply(404, {"error": "Ruta inválida"})
            if not self.authorized():
                return self.reply(401, {"error": "Credencial local inválida"})
            with bridge.lock:
                result = {"mode": bridge.config.mode, "stopped": bridge.stopped(),
                          "reason": bridge.stop_reason, "pending": len(bridge.executor.pending()),
                          "academic_schedule": bridge.executor.setting("academic_schedule") or "paused",
                          "positions": {s: {"quantity": str(q), "cost": str(c)}
                                        for s, (q, c) in bridge.executor.positions().items()}}
                if bridge.config.mode == "paper":
                    result["cash"] = str(bridge.executor.cash())
                    if bridge.sms is not None:
                        result["sms"] = bridge.sms.status()
                    result["recent"] = bridge.executor.recent()
                    valuation = bridge.paper_valuation
                    if valuation and time.monotonic() - valuation[0] <= 20:
                        result["valuation"] = valuation[1]
                else:
                    result["recent"] = [dict(row) for row in bridge.executor.db.execute(
                        "SELECT id,symbol,action,status,qty,quote,fee,pnl FROM signals ORDER BY rowid DESC LIMIT 25"
                    )]
            self.reply(200, result)

        def academic(self, route):
            directory = os.getenv("ACADEMIC_MODEL_DIR")
            if not directory:
                return self.reply(412, {"error": "Falta configurar la exportación del modelo de Colab."})
            try:
                model = AcademicModel(directory)
                rows = MexcClient().candles(model.contract["par"], limit=22)
                forecast = model.forecast(rows, int(time.time() * 1000),
                                          include_trace=route != "/academic/cycle")
            except (OSError, ImportError, RuntimeError, ValueError, TypeError, KeyError, IndexError, MexcError):
                return self.reply(503, {"error": "Pronóstico académico no disponible. Revisa la exportación, TensorFlow y las velas MEXC."})
            if route == "/academic/forecast":
                return self.reply(200, forecast)
            local_model = os.getenv("OLLAMA_MODEL")
            if not local_model:
                return self.reply(412, {"error": "Falta configurar el modelo local de Ollama."})
            symbol = forecast["symbol"]
            identifier = f"academic:{symbol}:{forecast['candle_open_ms']}"
            run = route == "/academic/cycle"
            scheduled = self.headers.get("X-Orbita-Academic-Scheduled") == "1"
            with bridge.lock:
                if run and (bridge.stopped() or bridge.executor.setting("academic_schedule") == "stopped"):
                    return self.reply(409, {"error": "Bot PAPER detenido."})
                existing = bridge.executor.db.execute("SELECT action, status FROM signals WHERE id=?", (identifier,)).fetchone() if run else None
                if existing:
                    return self.reply(200, {"id": identifier, "action": existing[0], "status": existing[1], "duplicate": True})
                quantity, _ = bridge.executor.positions().get(symbol, (0, 0))
            try:
                proposal = propose(local_model, forecast, quantity > 0)
            except (OSError, ValueError, TypeError, KeyError):
                return self.reply(503, {"error": "Ollama no respondió con una propuesta PAPER válida."})
            result = {"forecast": forecast, "proposal": proposal}
            if not run:
                return self.reply(200, result)
            try:
                with bridge.lock:
                    mode = bridge.executor.setting("academic_schedule")
                    if mode == "stopped" or (scheduled and mode != "running"):
                        raise RiskBlocked("El ciclo académico está pausado o detenido.")
                    now = time.time()
                    if int(now * 1000) // 86400000 * 86400000 != forecast["target_open_ms"]:
                        raise RiskBlocked("La vela cambió durante la decisión.")
                    existing = bridge.executor.db.execute("SELECT action, status FROM signals WHERE id=?", (identifier,)).fetchone()
                    if existing:
                        return self.reply(200, {"id": identifier, "action": existing[0], "status": existing[1], "duplicate": True})
                    price = bridge.prices([symbol])[symbol]
                    action = {"Comprar": "BUY", "Mantener": "HOLD", "Vender": "SELL"}[proposal["action"]]
                    signal = Signal(identifier, symbol, action, D(0), price, time.time())
                    status = bridge.submit(signal)
            except RiskBlocked as error:
                return self.reply(409, {**result, "id": identifier, "error": str(error)})
            except (OSError, RuntimeError, ValueError, KeyError, MexcError, sqlite3.Error):
                return self.reply(503, {"error": "No se pudo completar el ciclo PAPER. Consulta el historial antes de reintentar."})
            self.reply(200, {**result, "id": identifier, "status": status, "duplicate": False})

        def read_json(self):
            size = int(self.headers.get("Content-Length", "0"))
            if not 1 <= size <= 4096:
                raise ValueError("Tamaño inválido")
            self.connection.settimeout(5)
            return json.loads(self.rfile.read(size))

        def do_POST(self):
            if self.path not in {"/signals", "/sms/config", "/academic/cycle", "/academic/control"}:
                return self.reply(404, {"error": "Ruta inválida"})
            if not self.authorized():
                return self.reply(401, {"error": "Credencial local inválida"})
            if self.path == "/academic/control":
                if os.getenv("ORBITA_ACADEMIC_PAPER") != "1":
                    return self.reply(403, {"error": "Perfil académico requerido."})
                try:
                    action = self.read_json()["action"]
                    mode = {"start": "running", "pause": "paused", "stop": "stopped"}[action]
                except (OSError, ValueError, TypeError, KeyError):
                    return self.reply(400, {"error": "Acción de control inválida."})
                with bridge.lock:
                    bridge.executor.set_setting("academic_schedule", mode)
                return self.reply(200, {"academic_schedule": mode})
            if self.path == "/academic/cycle":
                if bridge.config.mode != "paper" or os.getenv("ORBITA_ACADEMIC_PAPER") != "1":
                    return self.reply(403, {"error": "Abre el perfil PAPER académico para ejecutar el ciclo."})
                return self.academic(self.path)
            if self.path == "/signals" and os.getenv("ORBITA_ACADEMIC_PAPER") == "1":
                return self.reply(403, {"error": "El perfil académico procesa señales de la LSTM y Ollama."})
            if self.path == "/sms/config":
                return self.configure_sms()
            try:
                signal = Signal.parse(self.read_json())
            except (ValueError, KeyError, TypeError, InvalidOperation, OSError):
                return self.reply(400, {"error": "Señal inválida"})
            if bridge.sms is not None:
                try:
                    with bridge.lock:
                        bridge.sms.enqueue(signal)
                except sqlite3.Error:
                    LOG.warning("No se pudo guardar la alerta SMS PAPER")
            try:
                result = bridge.submit(signal)
            except RiskBlocked as error:
                return self.reply(409, {"error": str(error)})
            except Exception:
                LOG.error("No se completó la ejecución; consulta /health y revisa las órdenes pendientes")
                return self.reply(503, {"error": "Ejecución o reconciliación pendiente"})
            self.reply(202 if result == "pending" else 200, {"status": result, "id": signal.id})

        def configure_sms(self):
            if bridge.sms is None:
                return self.reply(404, {"error": "SMS disponible solo en PAPER"})
            try:
                payload = self.read_json()
                if not isinstance(payload, dict):
                    raise ValueError("Configuración SMS inválida")
                with bridge.lock:
                    if payload.get("test") is True:
                        bridge.sms.enqueue_test()
                    elif payload.get("enabled") is False:
                        bridge.sms.disable()
                    else:
                        bridge.sms.configure(payload)
                    result = bridge.sms.status()
            except ValueError as error:
                return self.reply(400, {"error": str(error)})
            except (OSError, sqlite3.Error):
                return self.reply(503, {"error": "No se pudo guardar la configuración de alertas"})
            self.reply(200, result)

    return Handler


def main():
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    config = Config.from_env()
    config.database.parent.mkdir(parents=True, exist_ok=True)
    with open(str(config.database) + ".lock", "a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit("Otro proceso ya usa esta base") from None
        client = MexcClient(config.api_key, config.api_secret)
        bridge = Bridge(config, PaperExecutor(config, client))
        if config.mode == "paper":
            try:
                bridge.sms = SmsAlerts(bridge)
            except sqlite3.Error:
                LOG.warning("Las alertas SMS no pudieron inicializarse")
        with ThreadingHTTPServer(("127.0.0.1", config.port), handler(bridge)) as server:
            threading.Thread(target=bridge.monitor, daemon=True).start()
            if os.getenv("ORBITA_ACADEMIC_PAPER") == "1":
                threading.Thread(target=bridge.academic_schedule, daemon=True).start()
            if bridge.sms is not None:
                threading.Thread(target=bridge.sms.run, daemon=True).start()
            threading.Thread(target=lambda: asyncio.run(bridge.stream()), daemon=True).start()
            LOG.info("Puente %s escuchando en 127.0.0.1:%d", config.mode, config.port)
            try:
                server.serve_forever()
            except KeyboardInterrupt:
                if bridge.stopped():
                    with bridge.lock:
                        bridge.executor.cancel_open()


if __name__ == "__main__":
    try:
        main()
    except (ValueError, InvalidOperation) as error:
        raise SystemExit(f"Configuración inválida: {error}") from None
