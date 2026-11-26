"""Consultas MEXC firmadas, restringidas a rutas de lectura."""
import os
from pathlib import Path
from urllib.parse import parse_qs

ROUTES = {
    "account": set(),
    "allOrders": {"symbol", "startTime", "endTime", "limit"},
    "myTrades": {"symbol", "startTime", "endTime", "limit"},
    "capital/deposit/hisrec": {"startTime", "endTime", "limit"},
    "capital/withdraw/history": {"startTime", "endTime", "limit"},
    "capital/transfer": {"fromAccountType", "toAccountType", "startTime", "endTime", "page", "size"},
}
KEYS = {"MEXC_READ_API_KEY", "MEXC_READ_API_SECRET"}


def credentials():
    path = Path.home() / "Library/Application Support/Orbita/mexc-read.env"
    values = {}
    if path.is_file() and path.stat().st_mode & 0o077 == 0:
        for line in path.read_text().splitlines():
            name, _, value = line.partition("=")
            if name in KEYS:
                values[name] = value.strip()
    return tuple(os.getenv(name, values.get(name, "")) for name in ("MEXC_READ_API_KEY", "MEXC_READ_API_SECRET"))


def validate_route(route, query):
    if route not in ROUTES:
        raise ValueError("Consulta MEXC fuera de las rutas de solo lectura")
    values = parse_qs(query, strict_parsing=True, max_num_fields=10)
    if set(values) - ROUTES[route] or any(len(items) != 1 or len(items[0]) > 64 for items in values.values()):
        raise ValueError("Parámetros de consulta MEXC inválidos")
    return [(name, items[0]) for name, items in values.items()]
