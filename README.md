# Órbita PAPER

App de macOS para observar MEXC Spot y probar una estrategia de cripto con saldo virtual. El cliente de MEXC del proyecto solo consulta datos. El puente rechaza cualquier modo de ejecución distinto de PAPER.

## Versión y avances

Versión de entrega **v1.1.0**. La primera base con evidencia del proyecto está en el commit `c425e73`. Los hitos de esa base se agrupan por capacidad porque el historial anterior a ese commit no está disponible en Git.

| Hito | Avance |
| --- | --- |
| Mercado | Ingesta de MEXC Spot, OHLCV, cotización por segundo cuando el proveedor responde y gráficos por par |
| Operaciones PAPER | Cartera virtual, compras y ventas, costos simulados, PnL abierto y realizado |
| Modelo y riesgo | Votos de cuatro agentes, calibración, ATR, Kelly, límites y veto determinista |
| Integración | Puente local HTTP, libro Spot, auditoría SQLite y alertas SMS opcionales |
| v1.0.0 | Entrega ejecutiva, demo trazada, reserva prospectiva sellada y repositorio Git portable |
| v1.1.0 | Consola con cotizaciones, velas, volumen y niveles PAPER, Laboratorio con filtros por jornada, y Cerebro con todos los pares y un laboratorio Iris independiente |

## Recorrido de evaluación

1. **Mercado** muestra precios reales de MEXC Spot, hora de consulta, variación y gráficos. La cotización puede permanecer igual entre consultas.
2. **Bot** muestra la fuente del modelo, la señal y el motivo cuando una regla veta una entrada. Espera a que el encabezado muestre **MEXC Spot** tras iniciar.
3. **Operaciones → Cartera PAPER** muestra compras y ventas simuladas, cantidades, saldo, resultado abierto y resultado realizado. **Laboratorio** muestra el backtest, su curva de capital, la caída máxima y el historial filtrable por fecha UTC, par y resultado.
4. **Seguimiento del puente** muestra la cartera virtual de Python. Su efectivo e historial son independientes de la cartera Swift.
5. En el [registro de la demo](evidencia/demo-paper-10-min.json), la compra de BTCUSDT fue de **24.9750 USDT** antes de comisión y la venta de **24.9546 USDT**. Las comisiones sumaron **0.0499 USDT**, el **PnL realizado fue −0.0704 USDT** y el saldo final **9,999.9296 USDT**, con cero posiciones. Son resultados simulados con señales de prueba y cotizaciones públicas.

[Presentación ejecutiva](https://chatgpt.com/space/page_7fa86603b9d48191bfd03d4ab6133fde)

## Código y reproducción

El repositorio se puede entregar como bundle Git. Con el archivo de entrega, `git clone Orbita-v1.1.0.bundle Orbita` recupera el historial y `git checkout v1.1.0` selecciona la versión actual de entrega. El bundle excluye las bases locales, configuraciones privadas, tokens y compilaciones.

| Ruta | Contenido |
| --- | --- |
| `App/` | SwiftUI, modelo, coordinador, riesgo, gráficos y cartera |
| `bridge/` | API local, conexión MEXC, simulación, auditoría y pruebas |
| `evidencia/` | Registro de demo, modelo sellado y sumas SHA-256 |
| `.github/workflows/ci.yml` | Compilación y pruebas para CI |
| `pruebas-paper.command` | Verificación Swift y evaluación temporal |

## Arranque

En macOS 14 o posterior, con Xcode y Python 3.11 o posterior:

```sh
/bin/sh 'Abrir Órbita PAPER.command'
```

Cierra cualquier instancia anterior antes de ejecutar el comando. El lanzador compila la app si todavía no existe. El lanzador genera el token local, inicia Python con la app y abre Operaciones. Las cotizaciones públicas y la simulación no requieren claves. Configura el entorno con [.env.example](.env.example) si ejecutas el puente a mano. [Rutas, configuración y alertas](bridge/README.md).

## Arquitectura

```mermaid
flowchart LR
  M["MEXC Spot · datos públicos"] -->|"REST: OHLCV y cotizaciones"| S["Órbita · SwiftUI, modelo y cartera PAPER"]
  M -->|"WebSocket Protobuf; respaldo REST"| B["Puente Python · riesgo y ejecución PAPER"]
  S -->|"HTTP local + token: señales JSON"| B
  B --> DB[("SQLite · llenados y auditoría SHA-256")]
  B -->|"HTTP local: estado"| S
  B -.->|"SMS opcional"| T["Twilio"]
```

```mermaid
flowchart LR
  V["Vela diaria cerrada"] --> F["22 rasgos históricos"]
  F --> P["Pronóstico de retorno"]
  P --> R["Reglas deterministas de entrada y riesgo"]
  Q["Cotización Spot vigente"] --> R
  R -->|"veto"| H["Mantener / registrar motivo"]
  R -->|"permitido"| E["Simular compra o venta"]
  E --> L["Cartera e historial PAPER"]
```

## Estrategia y riesgo

La tesis es que los rezagos de retorno, la distancia a SMA20 y la volatilidad pueden anticipar el retorno de la siguiente vela. No se ha demostrado que la hipótesis produzca una ventaja persistente. La estrategia toma posiciones largas porque el mercado Spot que usa Órbita no permite abrir cortos al contado.

- Entrada con pronóstico sobre el umbral, cotización vigente, efectivo suficiente, cupo y veto de riesgo superado. El llenado se modela a mercado.
- Plan previo de salida con stop a 1.5 × ATR14, acotado a 1–4%, objetivo de 2.5 veces esa distancia y máximo de cinco días. Con velas antiguas sin OHLC, usa stop del 2% y objetivo del 4%. Prioridad por stop, objetivo, tiempo y reemplazo por señal. El precio efectivo puede diferir del disparador.
- Tamaño limitado por el menor de 250 USDT y 0.5% del capital estimado dividido por la pérdida fraccional al stop. Con 30 cierres válidos, usa medio Kelly con la cota inferior Wilson del acierto, acotado por esos mismos topes. Una estimación no positiva veta nuevas entradas.
- Costos supuestos por lado de 10 puntos básicos de comisión taker, 2 de medio spread y 5 de deslizamiento. Son supuestos del backtest y de la cartera nativa. El puente PAPER usa el libro público, su spread y las comisiones taker publicadas, con una reserva de deslizamiento adicional. Su ejecución IOC virtual cancela el remanente cuando hay un llenado parcial y registra la desviación contra el precio de referencia. **Resumen** muestra el acierto de equilibrio y la relación neta de recompensa y riesgo.
- La cartera nativa bloquea entradas por pérdida diaria de 2%, caída intradía de 3%, cuatro cierres negativos consecutivos o bloqueo manual. El bloqueo permite salidas y requiere rearme explícito.
- Backtest y cartera nativa llaman al mismo motor de reglas. El backtest evalúa SL y TP con aperturas diarias. La app los evalúa con las cotizaciones consultadas. La diferencia en frecuencia puede cambiar las ejecuciones y queda por cuantificar.

## Modelo y evidencia

El modelo es una red de regresión con capa Swish. Se comparan RMSE frente a retorno cero y regresión lineal. Los rasgos y su normalización se calculan con datos pasados dentro del corte temporal. La calibración sigmoide se ajusta en validación y reporta Brier y frecuencia observada en prueba. Hay una purga de dos jornadas entre cortes. El reporte admite un walk-forward exploratorio con tres ventanas expansivas y pruebas disjuntas. El periodo final prospectivo está reservado y el modelo quedó congelado.

En **Laboratorio → Evaluación de la estrategia PAPER** se pueden consultar acierto con Wilson, expectativa, profit factor, caída máxima, Sharpe anualizado y comparaciones con comprar y mantener, selección aleatoria determinista y SMA20. Las referencias son exploratorias. La comparabilidad no cubre diferencias de rotación y exposición.

### Medición de referencia con velas públicas

El 26 de noviembre de 2026, una ejecución de `pruebas-paper.command --mexc` procesó 39 pares con 240 velas por par. RMSE de la red: 4.186%, retorno cero: 4.122%, regresión lineal: 4.325%. En la comparación exploratoria neta, coordinación intradía −3.63%, comprar y mantener −29.60%, azar −3.29% y SMA20 −4.27%. Brier combinado: 0.2415. En los tres cortes walk-forward, el RMSE de la red fue 2.942%, 5.918% y 4.186%, frente a 2.915%, 5.851% y 4.122% de la referencia cero. El modelo no demostró superioridad sobre las referencias.

Cuatro agentes producen votos de retorno: red neuronal, analista lineal, SMA20 y sentimiento por amplitud entre los pares (un proxy de mercado a partir de velas cerradas, sin noticias ni redes). Los pesos se calculan a partir del promedio de retorno neto de entradas en validación, con 20 observaciones neutras de regularización y un piso de 10% por agente. La coordinación se usa en el backtest y en PAPER. La revisión adaptativa sigue evaluando los pronósticos resueltos en una rama experimental separada. El riesgo conserva el veto sobre el resultado. En **Operaciones → Evidencia de la señal** aparecen votaciones, pesos y desempeño de validación. Los agentes no tienen permisos de ejecución ni dependen de texto externo.

## Prueba prospectiva sellada

El [modelo congelado](evidencia/modelo-paper-congelado.json), su [SHA-256](evidencia/modelo-paper-congelado.json.sha256) y el [manifiesto del código](evidencia/codigo-congelado.sha256) fijan red, escala, analista lineal, calibración, pesos, universo y reglas. Se reservan las velas diarias UTC del 26 de noviembre al 9 de diciembre de 2026. La última cierra el 10 de diciembre a las 00:00 UTC, equivalente al 9 de diciembre a las 18:00 en Ciudad de México. Cuando estén cerradas, ejecuta la evaluación desde la etiqueta **v1.0.0**, que conserva el código sellado. Usa una carpeta independiente para mantener disponible la versión actual:

```sh
git worktree add --detach ../Orbita-reserva v1.0.0
cd ../Orbita-reserva
/bin/sh pruebas-paper.command --mexc --evaluar-reserva evidencia/modelo-paper-congelado.json evidencia/resultado-prospectivo.json
```

La prueba verifica los hashes del modelo y del código, exige la ventana completa y protege el resultado contra sobrescritura. El resultado prospectivo está pendiente hasta el cierre de la ventana.

## Evidencia por criterio

| Criterio | Evidencia disponible | Verificación pendiente |
| --- | --- | --- |
| App | Mercado SwiftUI, gateway HTTP autenticado, WebSocket público con reconexión y respaldo REST, auditoría exportable y workflow de CI | Ejecutar el workflow en un remoto al que se publique el repositorio |
| Financiero | OHLCV diario, cuatro indicadores, métricas netas, ATR14, medio Kelly con Wilson y bloqueo manual con rearme | Contrastar los supuestos de costos y riesgo con una muestra PAPER longitudinal |
| Aprendizaje | Red Swish, regresión lineal, referencia cero, tres cortes walk-forward, Brier y reserva sellada | Observar la prueba final. Los datos previos no demuestran superioridad estadística |
| Decisión con IA | Votos de cuatro roles, pesos ajustados en validación, probabilidad calibrada, acuerdo técnico y veto determinista | Evaluar la estabilidad de pesos con observaciones PAPER futuras |
| Trading | Long Spot justificado, plan de salida con prioridades, entradas con caducidad en el puente y simulación IOC con precisión y llenados parciales | Cuantificar la diferencia entre snapshots de libro y el backtest diario durante más sesiones |

## Pruebas y demostración

```sh
/bin/sh pruebas-paper.command
/bin/sh pruebas-paper.command --mexc --walk-forward
cd bridge && python3 -m unittest discover -s tests -v
```

La primera prueba usa datos sintéticos. La variante MEXC descarga velas públicas sin claves. El workflow de CI compila y ejecuta las pruebas. Para la demostración, abre **Mercado**, confirma que cambia la hora de cotización, sigue una señal en **Bot** y verifica la operación y su salida en **Operaciones**. La demo de la rúbrica usa una cartera aislada, una señal de compra y otra de venta identificadas como prueba y una sesión continua de datos públicos. Se ejecuta con `python3 bridge/demo_rubrica.py evidencia/demo-paper-10-min.json`.

El [registro de la demo de diez minutos](evidencia/demo-paper-10-min.json) contiene 110 cotizaciones públicas, 0 errores de consulta y la cadena verificada de una compra y un cierre PAPER. La señal fue inyectada para demostrar el flujo sin esperar una oportunidad del modelo.

El auditor del puente exporta JSON Lines y verifica la cadena SHA-256. El workflow está preparado para GitHub Actions. La entrega incluye un bundle Git y el proyecto carece de un remoto configurado. La verificación local se registra en [la evidencia de entrega](evidencia/verificacion-v1.1.0.md). El encadenamiento detecta modificaciones; la publicación de un ancla externa queda pendiente. Las señales y decisiones anteriores a esa migración permanecen en su historial original.
