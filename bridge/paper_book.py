"""Simulación IOC de libro Spot. Solo usa cotizaciones públicas."""
from dataclasses import dataclass
from decimal import Decimal, ROUND_DOWN

from risk import RiskBlocked

D = Decimal


@dataclass(frozen=True)
class BookFill:
    quantity: Decimal
    quote: Decimal
    fee: Decimal
    partial: bool
    average_price: Decimal
    spread_bps: Decimal


def simulate(book, rules, side, size, reference, slippage_bps, fee_override=None):
    if str(rules.get("status", "")) != "1" or rules.get("quoteAsset") != "USDT":
        raise RiskBlocked("Par suspendido o incompatible con PAPER")
    precision = int(rules["baseAssetPrecision"])
    if not 0 <= precision <= 18:
        raise RiskBlocked("Precisión de volumen no válida")
    step = D(1).scaleb(-precision)
    fee_rate = D(str(rules["takerCommission"])) if fee_override is None else fee_override
    if not 0 <= fee_rate < 1:
        raise RiskBlocked("Comisión taker pública no válida")
    bids = [(D(p), D(q)) for p, q in book["bids"] if D(p) > 0 and D(q) > 0]
    asks = [(D(p), D(q)) for p, q in book["asks"] if D(p) > 0 and D(q) > 0]
    if not bids or not asks or min(p for p, _ in asks) < max(p for p, _ in bids):
        raise RiskBlocked("Libro vacío o inconsistente")
    bid, ask = max(p for p, _ in bids), min(p for p, _ in asks)
    spread = (ask - bid) / ((ask + bid) / 2) * 10000
    compra = side == "BUY"
    niveles = sorted(asks if compra else bids, reverse=not compra)
    slip = slippage_bps / D(10000)
    margen = D("0.005")
    quantity = quote = D(0)
    for price, available in niveles:
        execution = price * (1 + slip if compra else 1 - slip)
        if compra and execution > reference * (1 + margen):
            break
        if not compra and execution < reference * (1 - margen):
            break
        remaining = (size - quote * (1 + fee_rate)) / (execution * (1 + fee_rate)) if compra else size - quantity
        taken = min(remaining, available).quantize(step, rounding=ROUND_DOWN)
        if remaining < step:
            break
        if taken <= 0:
            continue
        quantity += taken
        quote += taken * execution
    minimum = D(str(rules.get("quoteAmountPrecisionMarket") or rules.get("quoteAmountPrecision") or 0))
    base_min = D(str(rules.get("baseSizePrecision") or 0))
    if quantity <= 0 or quantity < base_min or quote < minimum:
        raise RiskBlocked("Liquidez insuficiente dentro del límite de precio y mínimo del par")
    fee = quote * fee_rate
    partial = quantity + step <= size if not compra else quote + fee + ask * step * (1 + slip) * (1 + fee_rate) <= size
    return BookFill(quantity, quote, fee, partial, quote / quantity, spread)
