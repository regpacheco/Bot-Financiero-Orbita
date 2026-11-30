"""Inference contract for the model exported by the Órbita Colab notebook."""

import csv
import json
import math
import statistics
from pathlib import Path

DAY_MS = 86_400_000
LAGS = [f"r{i}" for i in range(19, -1, -1)]


def closed_features(rows, now_ms):
    """Return the latest closed candle and only information available at its close."""
    day = now_ms // DAY_MS * DAY_MS
    closed = sorted((row for row in rows if int(row[0]) < day), key=lambda row: int(row[0]))
    window = closed[-21:]
    if [int(row[0]) for row in window] != list(range(day - 21 * DAY_MS, day, DAY_MS)):
        raise ValueError("Faltan velas diarias cerradas o existen fechas duplicadas")
    closes = [float(row[4]) for row in window]
    if any(not math.isfinite(price) or price <= 0 for price in closes):
        raise ValueError("MEXC devolvió un cierre no válido")
    returns = [current / previous - 1 for previous, current in zip(closes, closes[1:])]
    distance = closes[-1] / statistics.mean(closes[-20:]) - 1
    return int(window[-1][0]), returns, distance, statistics.stdev(returns)


class AcademicModel:
    def __init__(self, directory):
        directory = Path(directory)
        self.validation = None
        self.trace = None
        report = directory / "errores_VA.csv"
        if report.is_file():
            with report.open(newline="") as stream:
                rows = list(csv.DictReader(stream))
            if len(rows) == 1 and rows[0]["bloque"] == "VA":
                row = rows[0]
                self.validation = {
                    "start": row["eval_desde"], "end": row["eval_hasta"],
                    "samples": int(row["n_eval"]), "training_samples": int(row["n_TR"]),
                    "mae": float(row["MAE"]), "rmse": float(row["RMSE"]),
                    "zero_rmse": float(row["RMSE_cero"]), "epochs": int(row["epocas"]),
                }
                if not all(math.isfinite(self.validation[key]) for key in ("mae", "rmse", "zero_rmse")):
                    raise ValueError("Métricas de validación no finitas")
        self.contract = json.loads((directory / "contrato_modelo.json").read_text())
        c = self.contract
        variables = c["variables"]
        indicators = c["indicadores"]
        expected = LAGS + (["distancia", "volatilidad"] if indicators else [])
        if (variables != expected or c["frecuencia"] != "1d UTC"
                or c["arquitectura"] not in ("MLP", "LSTM")
                or not isinstance(c["ancho"], int) or not 1 <= c["ancho"] <= 512):
            raise ValueError("Contrato de modelo incompatible")
        if c.get("formato") == "keras":
            if indicators or c["arquitectura"] != "LSTM":
                raise ValueError("Se esperaba la LSTM del capítulo 9")
            import numpy as np
            from tensorflow import keras

            mean, scale = c["escala_media"], c["escala_desviacion"]
            if (len(mean) != 20 or len(scale) != 20
                    or any(not math.isfinite(x) for x in mean + scale)
                    or any(x <= 0 for x in scale) or c["factor_objetivo"] != 1):
                raise ValueError("Escalador por rezago inválido")
            network = keras.models.load_model(directory / "modelo.keras", compile=False, safe_mode=True)
            if network.input_shape != (None, 20, 1) or network.output_shape != (None, 1):
                raise ValueError("Dimensiones incompatibles con el capítulo 9")

            def inputs(returns):
                scaled = (np.asarray(returns) - mean) / scale
                return scaled.astype("float32").reshape(1, 20, 1)

            def predict(returns, distance, volatility):
                return float(network(inputs(returns), training=False).numpy().item())

            if (len(network.layers) == 2 and isinstance(network.layers[0], keras.layers.LSTM)
                    and isinstance(network.layers[1], keras.layers.Dense)
                    and not network.layers[0].go_backwards and not network.layers[0].stateful
                    and not network.layers[0].return_state):
                recurrent, output = network.layers

                def trace(returns, forecast):
                    config = {**recurrent.get_config(), "return_sequences": True}
                    sequence = keras.layers.LSTM.from_config(config)
                    sequence.build((None, 20, 1))
                    sequence.set_weights(recurrent.get_weights())
                    states = sequence(inputs(returns), training=False)
                    reproduced = float(output(states[:, -1, :]).numpy().item())
                    values = states.numpy()[0]
                    if not np.isfinite(values).all() or not math.isclose(
                            reproduced, forecast, rel_tol=1e-5, abs_tol=1e-7):
                        raise ValueError("La traza LSTM no reproduce el pronóstico")
                    return values.tolist()

                self.trace = trace

            self.predict = predict
            return

        import torch
        from torch import nn

        self.extra = indicators
        n = 3 if indicators else 1
        mean, scale = c["escala_media"], c["escala_desviacion"]
        if (len(mean) != n or len(scale) != n
                or any(not math.isfinite(x) for x in mean + scale)
                or any(x <= 0 for x in scale)
                or not math.isfinite(c["factor_objetivo"]) or c["factor_objetivo"] <= 0):
            raise ValueError("Escalador o escala objetivo inválidos")

        class Network(nn.Module):
            def __init__(self):
                super().__init__()
                if c["arquitectura"] == "LSTM":
                    self.capa = nn.LSTM(n, c["ancho"], batch_first=True)
                    self.salida = nn.Linear(c["ancho"], 1)
                else:
                    self.capa = nn.Sequential(nn.Flatten(), nn.Linear(20 * n, c["ancho"]),
                                              nn.SiLU(), nn.Linear(c["ancho"], 1))

            def forward(self, inputs):
                if c["arquitectura"] == "LSTM":
                    return self.salida(self.capa(inputs)[0][:, -1])
                return self.capa(inputs)

        self.torch = torch
        self.network = Network()
        self.network.load_state_dict(torch.load(directory / "modelo.pt", map_location="cpu", weights_only=True))
        self.network.eval()
        self.mean = torch.tensor(mean, dtype=torch.float32)
        self.scale = torch.tensor(scale, dtype=torch.float32)

        self.predict = self.predict_torch

    def predict_torch(self, returns, distance, volatility):
        features = [[r, distance, volatility] if self.extra else [r] for r in returns]
        inputs = self.torch.tensor([features], dtype=self.torch.float32)
        with self.torch.inference_mode():
            return self.network((inputs - self.mean) / self.scale).item() / self.contract["factor_objetivo"]

    def forecast(self, rows, now_ms, *, include_trace=False):
        date, returns, distance, volatility = closed_features(rows, now_ms)
        value = self.predict(returns, distance, volatility)
        if not math.isfinite(value):
            raise ValueError("El modelo produjo un pronóstico no válido")
        return {"symbol": self.contract["par"], "candle_open_ms": date,
                "target_open_ms": date + DAY_MS, "forecast": value,
                "distance_sma20": distance, "volatility20": volatility,
                "architecture": self.contract["arquitectura"],
                "training_epochs": self.contract.get("epocas_entrenadas"),
                "training_source": self.contract.get("origen"),
                "entry_threshold": self.contract.get("umbral", 0),
                "input_returns": returns,
                "hidden_states": self.trace(returns, value) if include_trace and self.trace else None,
                "validation": self.validation if self.validation and
                self.validation["epochs"] == self.contract.get("epocas_entrenadas") else None}
