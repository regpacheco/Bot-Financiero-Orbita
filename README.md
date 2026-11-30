# Órbita PAPER

App de macOS para observar MEXC Spot y probar una estrategia de cripto con saldo virtual. El cliente de MEXC del proyecto solo consulta datos.

## Versión y avances

Versión de entrega **v1.2.3** (30 de noviembre de 2026). La primera base con evidencia del proyecto está en el commit `c425e73`. Los hitos de esa base se agrupan por capacidad porque el historial anterior a ese commit no está disponible en Git.

| Hito | Avance |
| --- | --- |
| Mercado | Ingesta de MEXC Spot, OHLCV, cotización por segundo cuando el proveedor responde y gráficos por par |
| Operaciones PAPER | Cartera virtual, compras y ventas, costos simulados, PnL abierto y realizado |
| Modelo y riesgo | Votos de cuatro agentes, calibración, ATR, Kelly, límites y veto determinista |
| Integración | Puente local HTTP, libro Spot, auditoría SQLite y alertas SMS opcionales |
| v1.0.0 | Entrega ejecutiva, demo trazada, reserva prospectiva sellada y repositorio Git portable |
| v1.1.0 | Consola con cotizaciones, velas, volumen y niveles PAPER, Laboratorio con filtros por jornada, y Cerebro con todos los pares y un laboratorio Iris independiente |
| v1.2.0 | LSTM Keras BTCUSDT integrada al puente académico y visible en Cerebro, 1,015 épocas, tensor y activaciones 20 × 32, Ollama local, ciclo PAPER diario, replay de 20 velas, nueve pruebas de fallo, y DASHUSDT retirado de las listas predeterminadas. |
| v1.2.1 | Red densa experimental BTC/USDT de 6 → 16 → 8 → 3, con activaciones y pesos reales en una vista 3D. |
| v1.2.2 | Red neuronal multipar con probabilidades visibles para el universo del bot y detalle 3D por activo. |
| v1.2.3 | Cerebro dedicado a la red multipar. Todas las unidades intermedias tienen etiqueta y valor. El ciclo académico se consulta en Operaciones. |

### Red neuronal experimental

Cerebro lista las probabilidades de todos los pares con velas válidas y permite seleccionar su inferencia 3D. Los pesos se entrenaron con BTC/USDT y se reutilizan para los demás pares como inferencia experimental. El detalle muestra las seis entradas de mercado, dos capas ReLU y las probabilidades Softmax para Comprar, Mantener y Vender. Los 248 enlaces representan pesos aprendidos. La rotación y los pulsos muestran el recorrido de la inferencia. Se ajustó con 1,000 épocas de Adam y entropía cruzada, con escalado ajustado solo en entrenamiento. Las etiquetas usan el retorno de la próxima vela y un umbral de ±0.5%. La validación cronológica dio 34.64% de exactitud frente a 39.11% de la clase mayoritaria del entrenamiento. Se conserva como experimento visual y el ciclo PAPER académico sigue usando la LSTM. No se abrió la prueba reservada.

Regenera el artefacto con `bridge/.venv/bin/python practica/entrenar_red_densa.py` en un entorno con NumPy.

## Recorrido de evaluación

1. **Mercado** muestra precios reales de MEXC Spot, hora de consulta, variación y gráficos. La cotización puede permanecer igual entre consultas.
2. **Bot** muestra la fuente del modelo, la señal y el motivo cuando una regla veta una entrada. Espera a que el encabezado muestre **MEXC Spot** tras iniciar.
3. **Operaciones → Cartera PAPER** muestra compras y ventas simuladas, cantidades, saldo, resultado abierto y resultado realizado. **Laboratorio** muestra el backtest, su curva de capital, la caída máxima y el historial filtrable por fecha UTC, par y resultado.
4. **Seguimiento del puente** muestra la cartera virtual de Python. Su efectivo e historial son independientes de la cartera Swift.
5. En el [registro de la demo](evidencia/demo-paper-10-min.json), la compra de BTCUSDT fue de **24.9750 USDT** antes de comisión y la venta de **24.9546 USDT**. Las comisiones sumaron **0.0499 USDT**, el **PnL realizado fue −0.0704 USDT** y el saldo final **9,999.9296 USDT**, con cero posiciones. Son resultados simulados con señales de prueba y cotizaciones públicas.


## Código y reproducción

El repositorio se puede entregar como bundle Git. Con el archivo de entrega, `git clone Orbita-v1.2.3.bundle Orbita` recupera el historial y `git checkout v1.2.3` selecciona la versión actual de entrega. El bundle excluye las bases locales, configuraciones privadas, tokens y compilaciones.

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

## Práctica de Deep Learning para Finanzas

La carpeta [practica/](practica/README.md) incluye el notebook de Colab y 1,700 velas diarias de BTCUSDT verificadas. El capítulo 8 aporta evidencia T4 independiente. El puente académico ya usa la LSTM Keras del capítulo 9 reentrenada localmente con 1,015 épocas. La paridad de inferencia está comprobada y sigue pendiente la evaluación final reservada.

## Perfil académico y evidencia para la entrega

Abre **Órbita para Mac → Abrir Órbita PAPER.command** para iniciar directamente en Cerebro con el perfil académico. Mantén la estructura del proyecto tras descomprimir. El paquete para Apple Silicon incluye la app y el modelo Keras. Para otra Mac instala Python 3.11+, las dependencias del puente y TensorFlow. Ollama con un modelo local es necesario para proponer decisiones, y el pronóstico se puede consultar por separado. La [guía de práctica](practica/README.md) detalla el arranque.

| Cartera | Capital inicial | Límites |
| --- | ---: | --- |
| Swift nativa | 10,000 USDT en la configuración base | Presupuesto nominal de 250 USDT, sujeto a sus reglas de riesgo |
| Puente general | 10,000 USDT | 25 USDT por orden, 100 de exposición y 25 de pérdida diaria como valores predeterminados |
| Puente académico | 50,000 USDT | 25 USDT por orden, 100 de exposición y 25 de pérdida diaria. Comisión simulada 0% |

- **Datos reales:** el bot y Mercado consultan MEXC Spot. Comprueba que la interfaz muestre la fuente y la última hora de actualización. El [registro de demostración](evidencia/demo-paper-10-min.json) conserva 110 cotizaciones públicas y sus fechas.
- **Operaciones y PnL:** en el perfil general, abre **Operaciones → Cartera PAPER**. En el académico, el modelo LSTM, los controles del ciclo y la cartera del puente están en **Operaciones → Cartera PAPER**. El registro de demostración muestra una compra y un cierre con PnL realizado de −0.0704 USDT. El [replay académico](evidencia/replay-agente-20-velas.json) conserva compras y cierres simulados en 20 velas históricas, con +2.02 USDT de PnL realizado para LSTM con Ollama bajo sus supuestos.
- **Pronóstico verificable:** el contrato BTCUSDT usa 20 retornos diarios cronológicos y escalado por rezago. La validación local registró 3.77% RMSE frente a 2.38% de retorno cero. El puente reproduce el modelo exportado. Esas métricas no acreditan ventaja predictiva.
- **Pruebas:** [27 pruebas Python aprobadas y nueve escenarios académicos](evidencia/fallos-paper-academico.md). La batería Swift sintética pasó en la auditoría del ZIP. La [ejecución de CI](https://github.com/regpacheco/Bot-Financiero-Orbita/actions) se puede consultar en GitHub. React/TypeScript y la evaluación reservada siguen pendientes.
- **Cierre observado:** el planificador registró una compra PAPER en el cierre diario real. El reinicio operativo completo para la misma vela sigue pendiente. [Evidencia del cierre](evidencia/cierre-diario-mexc-2026-11-29.json).

## Prueba prospectiva sellada

El [modelo congelado](evidencia/modelo-paper-congelado.json), su [SHA-256](evidencia/modelo-paper-congelado.json.sha256) y el [manifiesto del código](evidencia/codigo-congelado.sha256) fijan red, escala, analista lineal, calibración, pesos, universo y reglas. Se reservan las velas diarias UTC del 26 de noviembre al 9 de diciembre de 2026. La última cierra el 10 de diciembre a las 00:00 UTC, equivalente al 9 de diciembre a las 18:00 en Ciudad de México. Cuando estén cerradas, ejecuta la evaluación desde la etiqueta **v1.0.0**, que conserva el código sellado. Usa una carpeta independiente para mantener disponible la versión actual:

```sh
git worktree add --detach ../Orbita-reserva v1.0.0
cd ../Orbita-reserva
/bin/sh pruebas-paper.command --mexc --evaluar-reserva evidencia/modelo-paper-congelado.json evidencia/resultado-prospectivo.json
```

La prueba verifica los hashes del modelo y del código, exige la ventana completa y protege el resultado contra sobrescritura. El resultado prospectivo está pendiente hasta el cierre de la ventana.

## Autoevaluación con la rúbrica

La rúbrica de **Proyecto de App de Trading con IA** del 26 de noviembre de 2026 se usa como guía de evaluación. Sus cinco criterios sirven para revisar qué tiene una app fintech, qué evidencia respalda cada función, qué queda fuera del alcance y qué riesgos permanecen. El alcance puede cubrir solo parte de los indicadores. Cada exclusión debe justificarse.

La rúbrica pondera cinco criterios sobre 100 puntos y define cuatro niveles, desde insuficiente hasta excelente. Para calcular una calificación habría que valorar cada indicador con su evidencia y aplicar el peso correspondiente. Esta tabla documenta el alcance de Órbita y deja la calificación al evaluador. La rúbrica asigna el nivel mínimo en los criterios financieros y de trading a un sistema que carezca de control de riesgo o pueda enviar órdenes reales. Órbita opera exclusivamente en PAPER y aplica controles antes de simular una orden.

| Criterio | Implementación y evidencia | Alcance, justificación y riesgos |
| --- | --- | --- |
| **App: FrontEnd y BackEnd (20)** | SwiftUI en macOS, puente HTTP autenticado y MEXC Spot como fuente externa. Mercado incluye velas, indicadores y estados de carga y error. Los diagramas de Arquitectura describen REST y WebSocket, con respaldo REST. | La entrega usa una app nativa para macOS. El panel web React/TypeScript quedó fuera de esta versión. La latencia, las cuotas de la API y la caída de una dependencia pueden retrasar o impedir una consulta. |
| **Consideraciones financieras (25)** | Cartera virtual con efectivo, posiciones, PnL, costos y límites. La estrategia Swift usa ATR14 y dimensionamiento acotado. El puente aplica límites independientes. [Demo con compra y cierre](evidencia/demo-paper-10-min.json). | Los costos, la liquidez y el deslizamiento son supuestos de simulación. El PnL observado depende del periodo y del tamaño. La medición de estabilidad con una muestra PAPER más larga sigue pendiente. |
| **Aprendizaje y predicciones (20)** | Red Swift, LSTM académica y red neuronal multipar experimental visible en 3D. Hay cortes temporales y comparaciones con referencias. La LSTM obtuvo 3.77% RMSE frente a 2.38% del pronóstico cero. | La prueba final sigue reservada. Los pesos de la red multipar se entrenaron con BTC/USDT, por lo que generalizar a otros pares es experimental. La evidencia actual no acredita superioridad de los modelos. |
| **IA como cerebro de operaciones (15)** | El ciclo académico combina LSTM, Ollama local, validación estructurada y veto determinista. [Replay de 20 velas](evidencia/replay-agente-20-velas.json) y [nueve escenarios de fallo](evidencia/fallos-paper-academico.md). | Ollama puede fallar o devolver respuestas inválidas. El puente valida la propuesta y limita su alcance. Se observó una compra programada en un cierre real. Falta comprobar el reinicio operativo de esa misma vela. |
| **Trading: Entry, Long y Short (20)** | Entradas y salidas Long Spot simuladas, tamaño de orden, deduplicación, simulación de libro y registro de ejecución. [Evidencia de cierre diario](evidencia/cierre-diario-mexc-2026-11-29.json). | Las posiciones en corto, el margen y las órdenes reales quedaron fuera para mantener el alcance en Spot PAPER y evitar exposición con fondos reales. Un llenado simulado depende del libro visible y puede diferir de una ejecución efectiva. |

## Alertas por SMS

En **Operaciones → Cartera PAPER → Seguimiento del puente**, abre **Configurar alertas SMS**. Introduce el número de destino y el remitente de Twilio en formato internacional, el Account SID y el Auth Token. Activa las alertas y vuelve a abrir el panel para usar **Enviar SMS de prueba**. La prueba usa la misma cola de alertas que las compras y ventas del bot. El puente indica si Twilio aceptó el envío. Confirma la recepción en el teléfono.

La configuración se guarda localmente fuera del repositorio. Necesitas un remitente habilitado para SMS y una cuenta que permita mensajes personalizados hacia el país de destino.

## Pruebas y demostración

```sh
/bin/sh pruebas-paper.command
/bin/sh pruebas-paper.command --mexc --walk-forward
cd bridge && python3 -m unittest discover -s tests -v
```

La primera prueba usa datos sintéticos. La variante MEXC descarga velas públicas sin claves. El workflow de CI compila y ejecuta las pruebas. Para la demostración, abre **Mercado**, confirma que cambia la hora de cotización, sigue una señal en **Bot** y verifica la operación y su salida en **Operaciones**. La demo de la rúbrica usa una cartera aislada, una señal de compra y otra de venta identificadas como prueba y una sesión continua de datos públicos. Se ejecuta con `python3 bridge/demo_rubrica.py evidencia/demo-paper-10-min.json`.

El [registro de la demo de diez minutos](evidencia/demo-paper-10-min.json) contiene 110 cotizaciones públicas, 0 errores de consulta y la cadena verificada de una compra y un cierre PAPER. La señal fue inyectada para demostrar el flujo sin esperar una oportunidad del modelo.

El auditor del puente exporta JSON Lines y verifica la cadena SHA-256. El workflow está preparado para GitHub Actions. La entrega incluye un bundle Git y el proyecto está publicado en GitHub. La verificación local se registra en [la evidencia de entrega](evidencia/verificacion-v1.1.0.md). El encadenamiento detecta modificaciones; la publicación de un ancla externa queda pendiente. Las señales y decisiones anteriores a esa migración permanecen en su historial original.
