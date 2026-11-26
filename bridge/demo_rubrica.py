"""Demo reproducible PAPER con cotizaciones públicas y una señal identificada como prueba."""
import argparse
import json
import time
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path
from tempfile import TemporaryDirectory

from config import Config
from executor import PaperExecutor
from main import Bridge, Signal
from mexc_client import MexcClient, MexcError
from paper_audit import rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--seconds", type=int, default=600)
    args = parser.parse_args()
    if args.seconds < 10:
        parser.error("mínimo de 10 segundos")
    clock = time.monotonic
    started = clock()

    def stamp():
        return datetime.now(timezone.utc).isoformat()

    def signal(identifier, action, price):
        return Signal("demo-rubrica-" + identifier, "BTCUSDT", action,
                      Decimal(1), price, time.time())

    with TemporaryDirectory(prefix="orbita-demo-") as folder:
        root = Path(folder)
        config = Config(database=root / "demo.sqlite3", kill_file=root / "STOP")
        client = MexcClient()
        executor = PaperExecutor(config, client)
        bridge = Bridge(config, executor)
        initial = stamp()
        prices = []
        errors = 0
        opened = closed = False
        print(f"Demo PAPER iniciada a las {initial}", flush=True)
        while clock() - started < args.seconds:
            try:
                price = client.price("BTCUSDT")
                if not price.is_finite() or price <= 0:
                    raise ValueError("Precio no válido")
                prices.append({"timestamp": stamp(), "price": str(price)})
                if not opened:
                    assert bridge.submit(signal("buy", "BUY", price)) == "filled"
                    opened = True
                elif not closed and clock() - started >= args.seconds / 2:
                    assert bridge.submit(signal("sell", "SELL", price)) == "filled"
                    closed = True
            except (MexcError, ValueError):
                errors += 1
            time.sleep(max(0, min(5, args.seconds - (clock() - started))))
        audit = list(rows(executor.db))
        if not (opened and closed and len(audit) == 2 and not executor.positions()):
            raise SystemExit("No se completó el ciclo de demostración")
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps({
            "mode": "paper", "source": "MEXC Spot REST public",
            "signal": "señal de demostración inyectada, no pronóstico de la red",
            "start_utc": initial, "end_utc": stamp(), "elapsed_seconds": clock() - started,
            "prices": prices, "failed_public_queries": errors, "audit": audit,
            "initial_cash": str(config.initial_cash), "final_cash": str(executor.cash()),
            "open_positions": executor.positions(),
        }, ensure_ascii=False, indent=2) + "\n")
        print(f"Demo verificada: {len(prices)} cotizaciones públicas, {len(audit)} eventos encadenados", flush=True)


if __name__ == "__main__":
    main()
