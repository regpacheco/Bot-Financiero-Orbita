import asyncio
import hashlib
import hmac
import json
import random
import time
from decimal import Decimal
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, Request, build_opener

REST = "https://api.mexc.com"
WS = "wss://wbs-api.mexc.com/ws"


class MexcError(RuntimeError):
    def __init__(self, status, code=None):
        super().__init__(f"MEXC HTTP {status}, código {code}")
        self.status = status
        self.code = code


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def sign(secret, params):
    query = urlencode(params)
    digest = hmac.new(secret.encode(), query.encode(), hashlib.sha256).hexdigest()
    return query + "&signature=" + digest


class MexcClient:
    def __init__(self, key="", secret=""):
        self.key, self.secret = key, secret
        self.opener = build_opener(NoRedirect())

    def request(self, path, params=(), private=False):
        attempts = 4
        for attempt in range(attempts):
            headers = {}
            query = urlencode(params)
            if private:
                if not self.key or not self.secret:
                    raise ValueError("La consulta privada requiere credenciales MEXC")
                headers["X-MEXC-APIKEY"] = self.key
                query = sign(self.secret, [*params, ("recvWindow", 5000), ("timestamp", time.time_ns() // 1_000_000)])
            request = Request(REST + "/api/v3/" + path + ("?" + query if query else ""),
                              headers=headers, method="GET")
            delay = 0
            try:
                with self.opener.open(request, timeout=8) as response:
                    data = json.load(response, parse_float=Decimal)
                if isinstance(data, dict) and data.get("code", 0) not in (0, "0", 200, "200"):
                    raise MexcError(200, data["code"])
                return data
            except HTTPError as error:
                try:
                    code = json.loads(error.read(8192)).get("code")
                except (ValueError, AttributeError):
                    code = None
                failure = MexcError(error.code, code)
                if error.code not in (418, 429, 500, 502, 503, 504):
                    raise failure from None
                try:
                    delay = float(error.headers.get("Retry-After", 0))
                except ValueError:
                    pass
            except (URLError, TimeoutError, OSError):
                failure = MexcError("red")
            if attempt + 1 == attempts or delay > 30:
                raise failure from None
            time.sleep(max(delay, 0.4 * 2 ** attempt + random.uniform(0, 0.2)))

    def price(self, symbol):
        return Decimal(self.request("ticker/price", [("symbol", symbol)])["price"])

    def prices(self):
        return {item["symbol"]: Decimal(item["price"]) for item in self.request("ticker/price")}

    def candles(self, symbol, interval="1d", limit=100):
        return self.request("klines", [("symbol", symbol), ("interval", interval), ("limit", limit)])

    def depth(self, symbol, limit=100):
        return self.request("depth", [("symbol", symbol), ("limit", limit)])

    def rules(self, symbol):
        return self.request("exchangeInfo", [("symbol", symbol)])["symbols"][0]

    def balances(self):
        rows = self.request("account", private=True)["balances"]
        return {row["asset"]: Decimal(row["free"]) for row in rows}

    def order(self, symbol, client_id):
        return self.request("order", [("symbol", symbol), ("origClientOrderId", client_id)], private=True)

    def trades(self, symbol, order_id):
        return self.request("myTrades", [("symbol", symbol), ("orderId", order_id), ("limit", 1000)], private=True)

    async def ticks(self, symbols):
        from websockets.asyncio.client import connect
        from websockets.exceptions import WebSocketException
        from PushDataV3ApiWrapper_pb2 import PushDataV3ApiWrapper
        from google.protobuf.message import DecodeError

        backoff = 1
        while True:
            try:
                async with connect(WS, open_timeout=8, ping_interval=15, max_size=2**20) as ws:
                    channels = [f"spot@public.aggre.deals.v3.api.pb@100ms@{s}" for s in symbols]
                    await ws.send(json.dumps({"method": "SUBSCRIPTION", "params": channels}))
                    while True:
                        try:
                            raw = await asyncio.wait_for(ws.recv(), timeout=15)
                        except asyncio.TimeoutError:
                            await ws.send('{"method":"PING"}')
                            raw = await asyncio.wait_for(ws.recv(), timeout=15)
                        if isinstance(raw, bytes):
                            message = PushDataV3ApiWrapper.FromString(raw)
                            for trade in message.publicAggreDeals.deals:
                                yield message.symbol, Decimal(trade.price)
                            backoff = 1
                        elif json.loads(raw).get("code", 0) not in (0, "0"):
                            raise ValueError("Suscripción WebSocket rechazada")
            except (OSError, TimeoutError, WebSocketException, DecodeError, ValueError):
                await asyncio.sleep(backoff + random.random())
                backoff = min(backoff * 2, 30)
