# Puente Órbita → MEXC Spot

Órbita conserva el modelo Swift. Usa velas diarias de MEXC Spot y las cotizaciones actuales para evaluar el pronóstico de retorno y decidir aperturas y cierres PAPER. Python recibe esas decisiones y aplica controles de admisión y riesgo para su cartera virtual. El ejemplo parte de BTCUSDT y el timeframe del modelo sigue siendo diario. Cambiar el intervalo de las velas que puede pedir Python no cambia el modelo Swift.

Se usa HTTP JSON sobre loopback con un token local. Es sencillo de probar, el servidor confirma cada señal y el mismo identificador permite reintentar la entrega. WebSocket se utiliza para las cotizaciones de MEXC.

```text
App/PuenteSenales.swift     Cliente Swift (Foundation, CryptoKit, OSLog)
App/OrbitaApp.swift        Integración con el ciclo del bot PAPER
bridge/
  config.py                Variables de entorno
  main.py                  HTTP local, estrategia compartida y monitor
  mexc_client.py            REST firmado y WebSocket de mercado
  executor.py               Ejecutor PAPER y registro SQLite
  risk.py                   Reglas de riesgo
  requirements.txt         Dependencias opcionales de WebSocket
  tests/test_bridge.py      Pruebas locales sin claves ni órdenes reales
```

## Ver el puente en Órbita

En Mac, abre **Abrir Órbita PAPER.command** después de compilar la app con **Abrir Orbita.command**. Si ya tienes Órbita abierta, ciérrala primero para que el lanzador pueda iniciar una sesión PAPER nueva. En **Operaciones → Cartera PAPER → Seguimiento del puente** puedes ver el saldo virtual, las posiciones y las últimas operaciones. El lanzador usa Python 3.11 o posterior y guarda el registro en `bridge/orbita-paper.sqlite3`.

## Instalar y ejecutar PAPER

Desde la raíz del proyecto, con Python 3.11 o posterior y Swift 5.9 o posterior:

```sh
cd bridge
python3.11 -m venv .venv
source .venv/bin/activate
export BRIDGE_TOKEN="$(openssl rand -hex 32)"
export TRADING_MODE=paper SYMBOLS=BTCUSDT
python main.py
```

PAPER funciona por REST con la biblioteca estándar. Para recibir ticks por WebSocket, instala las dependencias y genera los módulos de los esquemas oficiales desde `bridge/` antes de arrancar:

```sh
python -m pip install -r requirements.txt
git clone https://github.com/mexcdevelop/websocket-proto.git proto/source
mkdir -p proto/generated
python -m grpc_tools.protoc -I proto/source --python_out=proto/generated proto/source/*.proto
export PYTHONPATH="$PWD/proto/generated"
```

En otra terminal, exporta el **mismo** `BRIDGE_TOKEN` y, si lo cambiaste, `BRIDGE_PORT`. Compila y ejecuta Órbita desde esa terminal para que herede el entorno. Cierra cualquier instancia que ya esté abierta.

```sh
swift build -c release
"$(swift build -c release --show-bin-path)/OrbitaMac"
```

Activa las cotizaciones de MEXC y el bot PAPER. El cliente publica compras y ventas nuevas del ciclo automático para esa fuente. Python opera únicamente los pares de `SYMBOLS`. Las señales no llevan una probabilidad calibrada del modelo. El valor `confidence: 1` indica que Swift confirmó la decisión de su estrategia. El servidor acepta HOLD, aunque Órbita solo publica movimientos. El precio de referencia viaja en el mensaje para contexto. La ejecución y el riesgo usan cotizaciones del cliente MEXC. No actives el otro puente de Safari ni el bot Spot nativo si quieres aislar esta prueba.

Prueba manual con el servidor en PAPER:

```sh
curl --fail-with-body http://127.0.0.1:8765/signals \
  -H "Authorization: Bearer $BRIDGE_TOKEN" -H 'Content-Type: application/json' \
  --data "{\"id\":\"paper-prueba-$(date +%s)\",\"symbol\":\"BTCUSDT\",\"action\":\"BUY\",\"confidence\":1,\"price\":100,\"timestamp\":$(date +%s)}"
curl --fail-with-body http://127.0.0.1:8765/health -H "Authorization: Bearer $BRIDGE_TOKEN"
```

Usa otro ID y `SELL` para cerrar la posición simulada. El balance, los llenados y el P&L realizado se guardan en la base del ejecutor. La cartera nativa de Órbita y el libro Python llevan sus propios saldos. PAPER simula con el mercado Spot real y no depende de la cuenta web MEXC Demo.

## Configuración

| Variable | Valor inicial | Uso |
| --- | --- | --- |
| TRADING_MODE | paper | Único modo permitido |
| BRIDGE_TOKEN | requerido | Token compartido de al menos 24 caracteres |
| BRIDGE_PORT | 8765 | Puerto local |
| SYMBOLS | BTCUSDT | Pares USDT, separados por comas |
| BRIDGE_DB | orbita-paper.sqlite3 | Libro SQLite del ejecutor |
| INITIAL_CASH | 10000 | Saldo virtual inicial |
| MAX_ORDER / MAX_EXPOSURE | 25 / 100 | Tope por compra y exposición total de entradas en USDT |
| DAILY_LOSS | 25 | Pérdida máxima de patrimonio del bot desde su primera observación del día UTC |
| FEE_BPS / SLIPPAGE_BPS | 10 / 5 | Costos simulados PAPER |
| STOP_LOSS / TAKE_PROFIT | 0 / 0 | Fracciones sobre el costo unitario, 0 desactiva |
| MAX_SIGNAL_AGE | 30 | Antigüedad máxima en segundos |
| PAPER_USE_BOOK | 0 en CLI, 1 en el lanzador | Simula IOC contra profundidad, con mínimo y precisión públicos |
| KILL_FILE | STOP | Si existe, bloquea señales y activa la cancelación de órdenes abiertas registradas por Python |

El tope por compra no impide liquidar posiciones propias. Las posiciones de mercado pueden cambiar de valor después de la entrada. Stop-loss y take-profit se evalúan por consulta periódica del proceso, sin garantía de precio ni de ejecución durante una desconexión. `touch STOP` detiene la ejecución de nuevas señales; el monitor intenta cancelar las órdenes propias aún abiertas y reconciliar los llenados. Mantén el proceso activo mientras verifica la cancelación en MEXC. Borrar STOP y reiniciar permite recuperar el servicio. El límite diario persiste durante el día UTC y requiere reinicio para reanudar una vez transcurrido.

La entrega Swift reintenta durante un intervalo breve con identificadores estables. El puente deduplica señales en SQLite. El cliente MEXC solo lee datos y el proceso rechaza arrancar en modo real.

### Rutas HTTP locales

| Método y ruta | Función |
| --- | --- |
| GET `/health` | Saldo virtual, posiciones, valoración, últimas decisiones y estado de SMS |
| POST `/signals` | Recibe una señal JSON, comprueba vigencia y aplica controles PAPER |
| POST `/sms/config` | Configura o desactiva las alertas opcionales |

Las rutas requieren el token local. Exporta y verifica la cadena de auditoría PAPER con `python paper_audit.py orbita-paper.sqlite3`. Los registros anteriores a la migración están disponibles en el historial SQLite original.

## Verificación

```sh
python -m unittest discover -s tests -v
```

Referencias oficiales de MEXC para datos y consultas:

- [URL REST, firma y ventanas de tiempo](https://www.mexc.com/api-docs/spot-v3/introduction)
- [Libro Spot público](https://www.mexc.com/api-docs/spot-v3/market-data-endpoints/order-book)
- [Reglas de símbolos en Exchange Information](https://www.mexc.com/api-docs/spot-v3/market-data-endpoints/exchange-information)
- [Consulta de órdenes](https://www.mexc.com/api-docs/spot-v3/spot-account-trade/query-order)
- [Historial de llenados](https://www.mexc.com/api-docs/spot-v3/spot-account-trade/account-trade-list)
- [Migración WebSocket Spot a Protobuf](https://www.mexc.com/announcements/article/mexc-v3-websocket-service-replacement-announcement-17827791522393)
- [Esquemas Protobuf oficiales](https://github.com/mexcdevelop/websocket-proto)

## Alertas SMS de compras y ventas PAPER

En **Operaciones → Cartera PAPER → Seguimiento del puente → Configurar alertas SMS**,
introduce el número receptor en formato internacional, un número de Twilio habilitado
para SMS y el Account SID y Auth Token de tu cuenta de Twilio. El puente guarda
los datos del proveedor con permisos 0600 en
`~/Library/Application Support/Orbita/sms.json`. Desactivar las alertas elimina
ese archivo y cancela los avisos en cola que aún no se hayan enviado.

Los avisos se generan con las nuevas operaciones automáticas de la cartera nativa
MEXC PAPER y se envían mientras Órbita y el puente están abiertos. Cada mensaje
incluye el par, el precio, las unidades simuladas y un enlace al mercado de MEXC.
Al activar la configuración no se manda un mensaje de prueba ni se reenvía el
historial. El estado «aceptado» significa que Twilio aceptó la solicitud.
La entrega al teléfono depende del proveedor y del operador. Los mensajes pueden
tener costo y una cuenta de prueba de Twilio requiere verificar el destinatario.
Consulta la [documentación oficial de Twilio](https://www.twilio.com/docs/messaging/api/message-resource).


## Cuenta Spot en modo consulta

El servidor acepta `MEXC_READ_API_KEY` y `MEXC_READ_API_SECRET` como variables
de entorno, o en un archivo privado `~/Library/Application Support/Orbita/mexc-read.env`
con permisos 0600. Usa una clave sin permiso de Trade, transferencias ni retiros.
La app solo habla con el servidor de loopback y ofrece rutas de consulta con lista permitida.
La cuenta es opcional. El mercado público y la simulación PAPER funcionan sin claves.
