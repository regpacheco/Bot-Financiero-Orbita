import hashlib
import sqlite3
from abc import ABC, abstractmethod
from dataclasses import dataclass
from decimal import Decimal

from risk import RiskBlocked
import paper_audit
from paper_book import simulate

D = Decimal


@dataclass(frozen=True)
class Fill:
    quantity: Decimal
    quote: Decimal
    fee: Decimal
    asset_fee: Decimal = D(0)


class Executor(ABC):
    def __init__(self, config, client):
        self.config, self.client = config, client
        self.db = sqlite3.connect(config.database, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.execute("PRAGMA journal_mode=WAL")
        self.db.execute("PRAGMA synchronous=FULL")
        self.db.executescript("""
          CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS positions (symbol TEXT PRIMARY KEY, qty TEXT, cost TEXT);
          CREATE TABLE IF NOT EXISTS signals (
            id TEXT PRIMARY KEY, symbol TEXT, action TEXT, client_id TEXT UNIQUE,
            status TEXT, qty TEXT, quote TEXT, fee TEXT, pnl TEXT);
        """)
        with self.db:
            self.db.execute("INSERT OR IGNORE INTO settings VALUES ('mode', ?)", (config.mode,))
            if self.setting("mode") != config.mode:
                raise ValueError("La base pertenece a otro modo de ejecución")
            self.db.execute("INSERT OR IGNORE INTO settings VALUES ('cash', ?)", (str(config.initial_cash),))

    def setting(self, key):
        item = self.db.execute("SELECT value FROM settings WHERE key=?", (key,)).fetchone()
        return item[0] if item else None

    def set_setting(self, key, value):
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO settings VALUES (?,?)", (key, str(value)))

    def positions(self):
        return {r["symbol"]: (D(r["qty"]), D(r["cost"])) for r in self.db.execute("SELECT * FROM positions")}

    def duplicate(self, identifier, symbol, action):
        row = self.db.execute("SELECT * FROM signals WHERE id=?", (identifier,)).fetchone()
        if row and (row["symbol"], row["action"]) != (symbol, action):
            raise RiskBlocked("ID de señal reutilizado con otro contenido")
        return row["status"] if row else None

    def pending(self):
        return list(self.db.execute("SELECT * FROM signals WHERE status='pending'"))

    def intent(self, identifier, symbol, side):
        client_id = "orb" + hashlib.sha256(identifier.encode()).hexdigest()[:24]
        self.db.execute("INSERT INTO signals (id,symbol,action,client_id,status) VALUES (?,?,?,?,'pending')",
                        (identifier, symbol, side, client_id))
        return client_id

    def apply(self, identifier, symbol, side, fill, status=None):
        qty, cost = self.positions().get(symbol, (D(0), D(0)))
        pnl = D(0)
        if min(fill.quantity, fill.quote, fill.fee, fill.asset_fee) < 0:
            raise ValueError("Llenado inválido")
        if side == "BUY":
            new_qty, new_cost = qty + fill.quantity - fill.asset_fee, cost + fill.quote + fill.fee
            cash_delta = -fill.quote - fill.fee
        else:
            removed = fill.quantity + fill.asset_fee
            if removed > qty or qty <= 0:
                raise ValueError("El llenado supera la posición registrada")
            basis = cost * removed / qty
            new_qty, new_cost = qty - removed, cost - basis
            cash_delta = fill.quote - fill.fee
            pnl = cash_delta - basis
        if new_qty < 0 or (new_qty == 0 and new_cost > 0):
            raise ValueError("Posición resultante inválida")
        if new_qty > 0:
            self.db.execute("INSERT OR REPLACE INTO positions VALUES (?,?,?)",
                            (symbol, str(new_qty), str(new_cost)))
        else:
            self.db.execute("DELETE FROM positions WHERE symbol=?", (symbol,))
        if self.config.mode == "paper":
            virtual_cash = D(self.setting("cash")) + cash_delta
            if virtual_cash < 0:
                raise RiskBlocked("Saldo virtual insuficiente")
            self.db.execute("UPDATE settings SET value=? WHERE key='cash'", (str(virtual_cash),))
        status = status or ("filled" if fill.quantity else "unfilled")
        self.db.execute("UPDATE signals SET status=?,qty=?,quote=?,fee=?,pnl=? WHERE id=?",
                        (status, str(fill.quantity), str(fill.quote), str(fill.fee), str(pnl), identifier))
        return status

    @abstractmethod
    def cash(self): ...

    @abstractmethod
    def execute(self, identifier, symbol, side, size, price): ...

    def reconcile(self):
        return

    def cancel_open(self):
        return


class PaperExecutor(Executor):
    def __init__(self, config, client):
        super().__init__(config, client)
        paper_audit.initialize(self.db)
        with self.db:
            self.db.execute("""CREATE TABLE IF NOT EXISTS paper_decisions (
                id TEXT PRIMARY KEY REFERENCES signals(id),
                recorded_at TEXT NOT NULL,
                reason TEXT
            )""")

    def record_decision(self, identifier, reason=None):
        inserted = self.db.execute(
            "INSERT OR IGNORE INTO paper_decisions VALUES (?,strftime('%Y-%m-%dT%H:%M:%SZ','now'),?)",
            (identifier, reason),
        )
        if inserted.rowcount:
            event = self.db.execute("""
                SELECT s.*,d.recorded_at,d.reason FROM signals s JOIN paper_decisions d ON d.id=s.id
                WHERE s.id=?
            """, (identifier,)).fetchone()
            paper_audit.append(self.db, dict(event))

    def record_block(self, signal, reason):
        if self.duplicate(signal.id, signal.symbol, signal.action):
            return
        with self.db:
            self.intent(signal.id, signal.symbol, signal.action)
            self.db.execute("UPDATE signals SET status='blocked' WHERE id=?", (signal.id,))
            self.record_decision(signal.id, reason)

    def block_reason(self, identifier):
        row = self.db.execute("SELECT reason FROM paper_decisions WHERE id=?", (identifier,)).fetchone()
        return row["reason"] if row else None

    def recent(self):
        return [dict(row) for row in self.db.execute("""
            SELECT s.id,s.symbol,s.action,s.status,s.qty,s.quote,s.fee,s.pnl,d.recorded_at,d.reason
            FROM signals s LEFT JOIN paper_decisions d ON d.id=s.id
            ORDER BY s.rowid DESC LIMIT 25
        """)]

    def cash(self):
        return D(self.setting("cash"))

    def execute(self, identifier, symbol, side, size, price):
        existing = self.duplicate(identifier, symbol, side)
        if existing:
            return existing
        if size <= 0 or price <= 0:
            raise RiskBlocked("Cantidad o precio inválido")
        if self.config.use_book:
            return self.execute_book(identifier, symbol, side, size, price)
        fee_rate = self.config.fee_bps / D(10000)
        slippage = self.config.slippage_bps / D(10000)
        if side == "BUY":
            execution_price = price * (1 + slippage)
            quote = size / (1 + fee_rate)
            # La diferencia conserva el débito exacto con aritmética Decimal.
            fill = Fill(quote / execution_price, quote, size - quote)
        else:
            quote = size * price * (1 - slippage)
            fill = Fill(size, quote, quote * fee_rate)
        with self.db:
            self.intent(identifier, symbol, side)
            status = self.apply(identifier, symbol, side, fill)
            self.record_decision(identifier)
            return status

    def execute_book(self, identifier, symbol, side, size, price):
        rules = self.client.rules(symbol)
        book = self.client.depth(symbol)
        fee = self.config.fee_bps / D(10000) if self.config.fee_override else None
        order = simulate(book, rules, side, size, price, self.config.slippage_bps, fee_override=fee)
        difference = (order.average_price / price - 1) * (1 if side == "BUY" else -1) * 10000
        detail = (f"Libro PAPER: spread {order.spread_bps:.2f} pb; diferencia contra referencia {difference:.2f} pb. "
                  + ("Remanente cancelado (IOC)." if order.partial else "Llenado completo."))
        with self.db:
            self.intent(identifier, symbol, side)
            status = self.apply(identifier, symbol, side, Fill(order.quantity, order.quote, order.fee),
                                "partial" if order.partial else "filled")
            self.record_decision(identifier, detail)
            return status
