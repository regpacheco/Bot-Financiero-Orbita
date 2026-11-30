"""Request a structured PAPER proposal from a local Ollama instance."""

import json
from urllib.request import Request, urlopen

ACTIONS = ("Comprar", "Mantener", "Vender")


def validate_proposal(value, forecast, has_position):
    if not isinstance(value, dict):
        raise ValueError("Ollama debe devolver un objeto JSON")
    if (value.get("symbol") != forecast["symbol"]
            or type(value.get("candle_open_ms")) is not int
            or value["candle_open_ms"] != forecast["candle_open_ms"]):
        raise ValueError("La propuesta corresponde a otro par o vela")
    action = value.get("action")
    if action not in ACTIONS or (action == "Vender" and not has_position):
        raise ValueError("Acción PAPER incompatible con la posición")
    reason = value.get("reason")
    if not isinstance(reason, str) or not 1 <= len(reason.strip()) <= 240:
        raise ValueError("Motivo de la propuesta inválido")
    return {"action": action, "symbol": value["symbol"],
            "candle_open_ms": value["candle_open_ms"], "reason": reason.strip()}


def propose(model, forecast, has_position):
    allowed = ["Mantener"]
    if has_position:
        allowed.append("Vender")
    elif forecast["forecast"] > forecast.get("entry_threshold", 0):
        allowed.append("Comprar")
    schema = {
        "type": "object", "additionalProperties": False,
        "required": ["action", "symbol", "candle_open_ms", "reason"],
        "properties": {
            "action": {"type": "string", "enum": allowed},
            "symbol": {"type": "string", "enum": [forecast["symbol"]]},
            "candle_open_ms": {"type": "integer", "enum": [forecast["candle_open_ms"]]},
            "reason": {"type": "string", "maxLength": 240}
        }
    }
    payload = {
        "model": model, "stream": False, "format": schema,
        "options": {"temperature": 0},
        "messages": [
            {"role": "system", "content": (
                "Propón una acción para una simulación Spot PAPER. Usa solo datos suministrados. "
                "Vender requiere una posición existente. Conserva exactamente el símbolo y fecha. "
                "Usa solo las acciones indicadas. Explica el motivo en una frase de máximo 20 palabras. Devuelve JSON."
            )},
            {"role": "user", "content": json.dumps({k: forecast[k] for k in ("symbol", "candle_open_ms", "forecast", "distance_sma20", "volatility20") if k in forecast} | {"has_position": has_position, "allowed_actions": allowed})}
        ]
    }
    request = Request("http://127.0.0.1:11434/api/chat", data=json.dumps(payload).encode(),
                      headers={"Content-Type": "application/json"})
    with urlopen(request, timeout=30) as response:
        message = json.load(response)["message"]["content"]
    proposal = validate_proposal(json.loads(message), forecast, has_position)
    if proposal["action"] not in allowed:
        raise ValueError("El pronóstico o la posición vetan la acción propuesta")
    return proposal
