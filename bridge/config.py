import os
import re
from dataclasses import dataclass, field
from decimal import Decimal
from pathlib import Path


@dataclass(frozen=True)
class Config:
    mode: str = "paper"
    symbols: tuple = ("BTCUSDT",)
    port: int = 8765
    token: str = field(default="", repr=False)
    api_key: str = field(default="", repr=False)
    api_secret: str = field(default="", repr=False)
    database: Path = Path("orbita-paper.sqlite3")
    kill_file: Path = Path("STOP")
    initial_cash: Decimal = Decimal("10000")
    max_order: Decimal = Decimal("25")
    max_exposure: Decimal = Decimal("100")
    daily_loss: Decimal = Decimal("25")
    fee_bps: Decimal = Decimal("10")
    slippage_bps: Decimal = Decimal("5")
    stop_loss: Decimal = Decimal("0")
    take_profit: Decimal = Decimal("0")
    max_age: int = 30
    use_book: bool = False
    fee_override: bool = False

    @classmethod
    def from_env(cls):
        mode = os.getenv("TRADING_MODE", "paper")
        if mode != "paper":
            raise ValueError("Órbita solo admite TRADING_MODE=paper")
        symbols = tuple(dict.fromkeys(s.strip() for s in os.getenv("SYMBOLS", "BTCUSDT").upper().split(",")))
        if not all(re.fullmatch(r"[A-Z0-9]{1,30}USDT", s) for s in symbols) or len(symbols) > 30:
            raise ValueError("Configura de 1 a 30 pares Spot con cotización en USDT")
        token = os.getenv("BRIDGE_TOKEN", "")
        if len(token) < 24 or not token.isascii() or any(c.isspace() for c in token):
            raise ValueError("BRIDGE_TOKEN requiere al menos 24 caracteres ASCII sin espacios")
        values = dict(mode=mode, symbols=symbols, token=token,
                      port=int(os.getenv("BRIDGE_PORT", "8765")),
                      max_age=int(os.getenv("MAX_SIGNAL_AGE", "30")),
                      database=Path(os.getenv("BRIDGE_DB", f"orbita-{mode}.sqlite3")),
                      kill_file=Path(os.getenv("KILL_FILE", "STOP")))
        libro = os.getenv("PAPER_USE_BOOK", "0")
        if libro not in {"0", "1"}:
            raise ValueError("PAPER_USE_BOOK debe ser 0 o 1")
        values["use_book"] = libro == "1"
        values["fee_override"] = os.getenv("PAPER_FEE_OVERRIDE") == "1"
        for name in ("initial_cash", "max_order", "max_exposure", "daily_loss", "fee_bps",
                     "slippage_bps", "stop_loss", "take_profit"):
            default = getattr(cls, name)
            value = Decimal(os.getenv(name.upper(), str(default)))
            if not value.is_finite() or value < 0:
                raise ValueError(f"{name.upper()} debe ser finito y no negativo")
            values[name] = value
        if (not 1 <= values["port"] <= 65535 or values["max_age"] <= 0
                or min(values[k] for k in ("initial_cash", "max_order", "max_exposure", "daily_loss")) <= 0
                or max(values["fee_bps"], values["slippage_bps"]) >= 10_000
                or values["stop_loss"] >= 1):
            raise ValueError("Configuración de riesgo fuera de rango")
        return cls(**values)
