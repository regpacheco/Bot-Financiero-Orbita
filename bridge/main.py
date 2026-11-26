import asyncio
import fcntl
import hmac
import json
import logging
import re
import sqlite3
import threading
import time
import uuid
from dataclasses import dataclass
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from config import Config
from executor import PaperExecutor
from mexc_client import MexcClient, MexcError
from sms_alerts import SmsAlerts
from account_read import credentials, validate_route
from urllib.parse import urlsplit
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

        def read_json(self):
            size = int(self.headers.get("Content-Length", "0"))
            if not 1 <= size <= 4096:
                raise ValueError("Tamaño inválido")
            self.connection.settimeout(5)
            return json.loads(self.rfile.read(size))

        def do_POST(self):
            if self.path not in {"/signals", "/sms/config"}:
                return self.reply(404, {"error": "Ruta inválida"})
            if not self.authorized():
                return self.reply(401, {"error": "Credencial local inválida"})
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
                    if payload.get("enabled") is False:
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
