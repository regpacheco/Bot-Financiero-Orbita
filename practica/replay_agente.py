"""Replay de velas diarias cerradas, con carteras históricas independientes."""
import argparse
import json
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "bridge"))
from academic_model import AcademicModel, DAY_MS
from ollama_proposal import propose

CAPITAL = 50_000
ORDER = 25
SLIPPAGE = 0.0005


class Portfolio:
    def __init__(self):
        self.cash = CAPITAL
        self.quantity = 0.0
        self.trades = []
        self.equity = [CAPITAL]

    def step(self, action, opening, closing, day):
        executed = None
        if action == "Comprar" and self.quantity == 0:
            price = opening * (1 + SLIPPAGE)
            self.quantity = ORDER / price
            self.cash -= ORDER
            executed = {"fecha": day, "accion": action, "precio": price, "pnl": None}
        elif action == "Vender" and self.quantity > 0:
            price = opening * (1 - SLIPPAGE)
            proceeds = self.quantity * price
            self.cash += proceeds
            self.quantity = 0.0
            executed = {"fecha": day, "accion": action, "precio": price, "pnl": proceeds - ORDER}
        if executed:
            self.trades.append(executed)
        self.equity.append(self.cash + self.quantity * closing)
        return executed

    def summary(self):
        peak = CAPITAL
        drawdown = 0.0
        for value in self.equity:
            peak = max(peak, value)
            drawdown = max(drawdown, 1 - value / peak)
        closed = [trade["pnl"] for trade in self.trades if trade["pnl"] is not None]
        return {"patrimonio": self.equity[-1], "rendimiento_neto": self.equity[-1] / CAPITAL - 1,
                "drawdown": drawdown, "operaciones": len(self.trades), "cierres": len(closed),
                "win_rate": sum(value > 0 for value in closed) / len(closed) if closed else None,
                "pnl_realizado": sum(closed)}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("salida", type=Path)
    parser.add_argument("--modelo-ollama", default="qwen2.5:1.5b")
    args = parser.parse_args()
    if args.salida.exists():
        parser.error("El informe ya existe. Usa otra ruta para conservarlo.")
    model = AcademicModel(ROOT / "bridge/.runtime/modelo-capitulo9")
    source = ROOT / "practica/velas_btcusdt_originales.json"
    rows = sorted(json.loads(source.read_text()), key=lambda row: row[0])
    start = int(datetime(2026, 8, 8, tzinfo=timezone.utc).timestamp() * 1000)
    first = next(i for i, row in enumerate(rows) if row[0] == start)
    window = rows[first:first + 20]
    if [row[0] for row in window] != [start + i * DAY_MS for i in range(20)]:
        raise ValueError("Se requieren 20 velas consecutivas de la reserva del agente")
    portfolios = {key: Portfolio() for key in ("lstm", "ollama", "pasiva")}
    records = []
    for i, row in enumerate(window, start=first):
        day = datetime.fromtimestamp(row[0] / 1000, timezone.utc).date().isoformat()
        forecast = model.forecast(rows[i - 21:i], row[0])
        threshold = forecast["entry_threshold"]
        simple = "Comprar" if forecast["forecast"] > threshold else "Vender"
        t = time.perf_counter()
        proposal = None
        rejection = None
        try:
            position = portfolios["ollama"].quantity > 0
            proposal = propose(args.modelo_ollama, forecast, position)
        except (OSError, ValueError, KeyError, TypeError) as error:
            rejection = f"{type(error).__name__}: {error}"
        latency = time.perf_counter() - t
        actions = {"lstm": simple, "ollama": proposal["action"] if proposal else "Mantener",
                   "pasiva": "Comprar" if i == first else "Mantener"}
        opening, closing = float(row[1]), float(row[4])
        trades = {key: portfolio.step(actions[key], opening, closing, day)
                  for key, portfolio in portfolios.items()}
        records.append({"fecha_ejecucion": day, "pronostico": forecast, "apertura": opening,
                        "cierre": closing, "acciones": actions, "propuesta": proposal,
                        "rechazo": rejection, "latencia_ollama_s": latency, "ejecuciones": trades,
                        "patrimonio": {key: portfolio.equity[-1] for key, portfolio in portfolios.items()}})
        print(day, actions["ollama"], rejection or "", flush=True)
    result = {"modo": "replay", "capital_inicial": CAPITAL, "comision": 0,
              "deslizamiento_por_lado": SLIPPAGE, "exposicion_por_entrada": ORDER,
              "posiciones_abiertas_valoradas_al_cierre": True, "modelo_ollama": args.modelo_ollama,
              "ciclos_validos": sum(record["propuesta"] is not None for record in records),
              "rechazos": sum(record["rechazo"] is not None for record in records),
              "metricas": {key: portfolio.summary() for key, portfolio in portfolios.items()},
              "ciclos": records}
    with args.salida.open("x") as stream:
        json.dump(result, stream, ensure_ascii=False, indent=2)
        stream.write("\n")
    print(json.dumps({key: result[key] for key in ("ciclos_validos", "rechazos", "metricas")}, indent=2))


if __name__ == "__main__":
    main()
