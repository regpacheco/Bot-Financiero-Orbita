import time
from decimal import Decimal


class RiskBlocked(ValueError):
    pass


def validate_signal(signal, config, now=None):
    now = time.time() if now is None else now
    if signal.symbol not in config.symbols:
        raise RiskBlocked("Par fuera de la lista permitida")
    if not -2 <= now - signal.timestamp <= config.max_age:
        raise RiskBlocked("Señal vencida o reloj fuera de sincronía")


def buy_size(config, cash, exposure):
    size = min(config.max_order, config.max_exposure - exposure, cash)
    if size <= 0:
        raise RiskBlocked("Sin saldo o cupo de exposición")
    return size


def daily_stop(equity, baseline, limit):
    return baseline - equity >= limit


def exit_reason(price, entry, config):
    change = price / entry - Decimal(1)
    if config.stop_loss and change <= -config.stop_loss:
        return "stop-loss"
    if config.take_profit and change >= config.take_profit:
        return "take-profit"
    return None
