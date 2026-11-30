"""Entrega de alertas PAPER a través de Twilio, fuera del ciclo de órdenes."""
import base64
import json
import os
import re
import sqlite3
import tempfile
import time
from dataclasses import asdict, dataclass
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, build_opener

from mexc_client import NoRedirect

MAX_WAIT_SECONDS = 120
PHONE = re.compile(r"\+[1-9][0-9]{7,14}")


@dataclass(frozen=True, repr=False)
class SmsConfig:
    account_sid: str
    auth_token: str
    sender: str
    recipient: str

    @classmethod
    def parse(cls, data):
        if not isinstance(data, dict):
            raise ValueError("Configuración SMS inválida")
        values = [data.get(key) for key in ("account_sid", "auth_token", "sender", "recipient")]
        if not all(isinstance(item, str) for item in values):
            raise ValueError("Faltan datos de Twilio y el teléfono")
        sid, token, sender, recipient = (item.strip() for item in values)
        if (not re.fullmatch(r"AC[0-9a-fA-F]{32}", sid)
                or not re.fullmatch(r"[0-9a-fA-F]{32}", token)
                or not PHONE.fullmatch(sender) or not PHONE.fullmatch(recipient)):
            raise ValueError("Revisa el Account SID, el Auth Token y los dos teléfonos en formato +código de país")
        return cls(sid, token, sender, recipient)


def sms_body(signal):
    action = "COMPRA" if signal.action == "BUY" else "VENTA"
    asset = signal.symbol[:-4]
    return (f"Orbita PAPER: {action} {signal.symbol}. Ref: {signal.price:.9g} USDT. "
            f"Unidades simuladas: {signal.paper_quantity:.8g} {asset}. "
            f"https://www.mexc.com/exchange/{asset}_USDT")


def send_twilio(config, body):
    url = f"https://api.twilio.com/2010-04-01/Accounts/{config.account_sid}/Messages.json"
    credentials = base64.b64encode(f"{config.account_sid}:{config.auth_token}".encode()).decode("ascii")
    payload = urlencode({"From": config.sender, "To": config.recipient, "Body": body}).encode()
    request = Request(url, data=payload, headers={
        "Authorization": "Basic " + credentials,
        "Content-Type": "application/x-www-form-urlencoded",
    }, method="POST")
    with build_opener(NoRedirect()).open(request, timeout=10) as response:
        result = json.load(response)
    if not isinstance(result.get("sid"), str) or result.get("status") in {"failed", "undelivered", "canceled"}:
        raise RuntimeError("Twilio no aceptó el SMS")


class SmsAlerts:
    def __init__(self, bridge, path=None, sender=send_twilio):
        self.bridge = bridge
        self.path = path or Path.home() / "Library/Application Support/Orbita/sms.json"
        self.sender = sender
        self.config = self.load()
        self.db = bridge.executor.db
        with self.db:
            self.db.execute("""CREATE TABLE IF NOT EXISTS paper_sms (
                signal_id TEXT PRIMARY KEY, created REAL NOT NULL, body TEXT NOT NULL, status TEXT NOT NULL
            )""")
            # Si el proceso se cerró durante el POST, la entrega es incierta.
            self.db.execute("UPDATE paper_sms SET status='uncertain' WHERE status='sending'")

    def load(self):
        try:
            return SmsConfig.parse(json.loads(self.path.read_text()))
        except (OSError, ValueError, TypeError):
            return None

    def configure(self, payload):
        config = SmsConfig.parse(payload)
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(mode="w", dir=self.path.parent, delete=False) as output:
            name = output.name
            try:
                json.dump(asdict(config), output)
                output.flush()
                os.fsync(output.fileno())
                os.replace(name, self.path)
            finally:
                Path(name).unlink(missing_ok=True)
        self.config = config
        with self.db:
            self.db.execute("UPDATE paper_sms SET status='canceled' WHERE status='queued'")

    def disable(self):
        self.path.unlink(missing_ok=True)
        self.config = None
        with self.db:
            self.db.execute("UPDATE paper_sms SET status='canceled' WHERE status='queued'")

    def enqueue(self, signal):
        if (self.config is None or signal.action not in {"BUY", "SELL"} or signal.paper_quantity is None
                or not re.fullmatch(r"[A-Z0-9]{1,30}USDT", signal.symbol)
                or not -2 <= time.time() - signal.timestamp <= self.bridge.config.max_age):
            return
        with self.db:
            self.db.execute("INSERT OR IGNORE INTO paper_sms VALUES (?,?,?,'queued')",
                            (signal.id, signal.timestamp, sms_body(signal)))

    def enqueue_test(self):
        if self.config is None:
            raise ValueError("Activa y guarda las alertas antes de probar el SMS")
        now = time.time()
        with self.db:
            recent = self.db.execute(
                "SELECT 1 FROM paper_sms WHERE signal_id LIKE 'test:%' AND created > ?",
                (now - 30,),
            ).fetchone()
            if recent:
                raise ValueError("Ya solicitaste un SMS de prueba en los últimos 30 segundos")
            self.db.execute("INSERT INTO paper_sms VALUES (?,?,?,'queued')",
                            (f"test:{time.time_ns()}", now,
                             "Orbita PAPER: prueba de alertas SMS. No se ha creado ninguna orden."))

    def status(self):
        ultimo = self.db.execute(
            "SELECT status FROM paper_sms ORDER BY rowid DESC LIMIT 1"
        ).fetchone()
        return {"enabled": self.config is not None, "last": ultimo[0] if ultimo else None}

    def deliver_one(self):
        with self.bridge.lock:
            config = self.config
            if config is None:
                return
            with self.db:
                self.db.execute("UPDATE paper_sms SET status='expired' WHERE status='queued' AND created < ?",
                                (time.time() - MAX_WAIT_SECONDS,))
                alert = self.db.execute(
                    "SELECT signal_id,body FROM paper_sms WHERE status='queued' ORDER BY rowid LIMIT 1"
                ).fetchone()
                if alert is None:
                    return
                self.db.execute("UPDATE paper_sms SET status='sending' WHERE signal_id=?", (alert["signal_id"],))
        status = "accepted"
        try:
            self.sender(config, alert["body"])
        except (OSError, ValueError, RuntimeError):
            status = "uncertain"
        with self.bridge.lock, self.db:
            self.db.execute("UPDATE paper_sms SET status=? WHERE signal_id=?", (status, alert["signal_id"]))

    def run(self):
        while True:
            try:
                self.deliver_one()
            except sqlite3.Error:
                # Un fallo de almacenamiento nunca bloquea el hilo de órdenes.
                pass
            time.sleep(2)
