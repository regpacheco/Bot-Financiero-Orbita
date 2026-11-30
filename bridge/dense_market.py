"""Dense BTCUSDT classifier and exact forward-pass trace."""
import json
import math
from pathlib import Path

from academic_model import DAY_MS

WINDOW = 90
THRESHOLD = .005
INPUTS = ("Cierre", "Volumen", "SMA 20", "RSI 14", "MACD", "Volatilidad 20")
CLASSES = ("Comprar", "Mantener", "Vender")
MODEL = Path(__file__).resolve().parents[1] / "practica" / "modelo-denso-btc.json"


def features(rows):
    window = rows[-WINDOW:]
    dates = [int(r[0]) for r in window]
    if len(dates) != WINDOW or any(b-a != DAY_MS for a,b in zip(dates,dates[1:])):
        raise ValueError("Historial diario insuficiente o discontinuo")
    closes = [float(r[4]) for r in window]
    volume = float(window[-1][5])
    if any(not math.isfinite(x) or x <= 0 for x in closes) or not math.isfinite(volume) or volume < 0:
        raise ValueError("Cierre o volumen inválido")
    changes = [b-a for a,b in zip(closes,closes[1:])]
    gain = sum(max(x,0) for x in changes[:14])/14
    loss = sum(max(-x,0) for x in changes[:14])/14
    for x in changes[14:]:
        gain = (13*gain+max(x,0))/14
        loss = (13*loss+max(-x,0))/14
    rsi = 100 - 100/(1+gain/loss) if loss else (100 if gain else 50)
    def ema(n):
        value=closes[0]
        for x in closes[1:]:
            value += (x-value)*2/(n+1)
        return value
    from statistics import stdev
    returns = [b/a-1 for a,b in zip(closes[-21:-1],closes[-20:])]
    return [closes[-1],volume,sum(closes[-20:])/20,rsi,ema(12)-ema(26),stdev(returns)]


def forecast(rows, now_ms, path=MODEL, *, symbol="BTCUSDT"):
    day = now_ms//DAY_MS*DAY_MS
    closed = sorted((r for r in rows if int(r[0])<day), key=lambda r:int(r[0]))
    raw = features(closed)
    if int(closed[-1][0])!=day-DAY_MS:
        raise ValueError("La última vela cerrada todavía no está disponible")
    model = json.loads(path.read_text())
    states = [[(x-m)/s for x,m,s in zip(raw,model["mean"],model["scale"])]]
    for index,(weights,bias) in enumerate(zip(model["weights"],model["biases"])):
        values = [sum(a*w for a,w in zip(states[-1],row))+b for row,b in zip(weights,bias)]
        if index<2:
            values = [max(0,x) for x in values]
        else:
            exp = [math.exp(x-max(values)) for x in values]
            values = [x/sum(exp) for x in exp]
        states.append(values)
    return dict(inputs=INPUTS, classes=CLASSES, raw=raw, states=states, weights=model["weights"],
                biases=model["biases"], epochs=model["epochs"], validation=model["validation"],
                candle_open_ms=int(closed[-1][0]), symbol=symbol)
