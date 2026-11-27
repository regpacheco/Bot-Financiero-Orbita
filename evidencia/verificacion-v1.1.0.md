# Verificación de Órbita PAPER v1.1.0

**27 de noviembre de 2026 · Ciudad de México**

## Compilación y pruebas

| Prueba | Resultado |
| --- | --- |
| Compilación Swift para macOS | Correcta |
| Reglas Swift con datos sintéticos | Compatibilidad con cartera anterior, tamaño, SL/TP, veto y rearme, indicadores, métricas y calibración |
| Puente local con Python 3.12 | 13 pruebas aprobadas, incluida la prueba HTTP en localhost |
| Walk-forward con velas públicas de MEXC Spot | 39 pares con 240 velas por par |
| Integridad de la reserva | Modelo y nueve archivos verificados por SHA-256 desde la etiqueta v1.0.0 |

## Validación temporal actualizada

| Corte de prueba UTC | RMSE de la red | RMSE de retorno cero | Brier |
| --- | ---: | ---: | ---: |
| 16–29 jul 2026 | 2.930% | 2.905% | 0.2485 |
| 5–27 sep 2026 | 6.527% | 6.641% | 0.2618 |
| 26 oct–26 nov 2026 | 4.190% | 4.130% | 0.2392 |

En el último corte, el RMSE de la regresión lineal fue 4.337%. La estrategia intradía obtuvo −3.683% neto simulado, frente a −3.624% de selección aleatoria, −3.856% de SMA20 y −27.990% de comprar y mantener. Las referencias son exploratorias y pueden tener exposición y rotación distintas.

La red tuvo menor RMSE que retorno cero en uno de tres cortes. El resultado neto tampoco superó la selección aleatoria en el último corte. La superioridad fuera de muestra después de costos sigue sin demostrarse.

## Demo y revisión

El [registro de 10 minutos](demo-paper-10-min.json) conserva 110 consultas de precios públicos, una compra y un cierre PAPER con señales de prueba, un PnL realizado de −0.0704 USDT y cero posiciones al cierre. En la app se puede recorrer **Bot → Mercado → Laboratorio → Operaciones** para revisar datos, decisiones, simulación y cartera.

La reserva prospectiva permanece sellada en v1.0.0. La última vela cierra el 10 de diciembre a las 00:00 UTC, el 9 de diciembre a las 18:00 en Ciudad de México. La evaluación debe usar el código y modelo verificados, sin volver a ajustar parámetros. El flujo de GitHub Actions está en el repositorio, con ejecución remota pendiente.
