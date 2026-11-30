# Verificación de fallos del ciclo PAPER académico

Ejecutada el 28 de noviembre de 2026. Pasaron las 27 pruebas de Python, incluidas las nueve pruebas del ciclo académico. Se usaron HTTP local, SQLite y el ejecutor PAPER reales. Las respuestas de MEXC, Ollama y el valor pronosticado se controlaron en la prueba. La revisión de velas cerradas usó el preprocesamiento real del modelo.

| Escenario | Resultado |
| --- | --- |
| MEXC sin respuesta o con límite HTTP 429 | HTTP 503 en ambos casos. Sin posición ni orden pendiente. |
| Vela atrasada | HTTP 503 antes de consultar Ollama. Cartera intacta. |
| Ollama detenido | HTTP 503. Cartera intacta. |
| JSON inválido de Ollama | HTTP 503. Cartera intacta. |
| Token inválido | HTTP 401 antes de solicitar datos. Sin registro de operación. |
| Saldo insuficiente | HTTP 409. Saldo cero y sin posición. |
| Vela duplicada | Se devuelve la decisión previa. Sin segundo llenado ni cambio de saldo. |
| Reinicio | Una segunda instancia abre la misma base y conserva el estado del control, la posición, el saldo y la decisión. La solicitud programada repetida se deduplica. |
| Detención | El control establece el estado detenido. HTTP 409 en la ejecución manual y programada. |

La prueba de reinicio simula una solicitud programada con velas de prueba. Falta observar que el planificador dispare por sí solo tras un cierre diario real con MEXC y que recupere el estado tras reiniciar la instancia operativa. Los tests no usan la reserva ni la cartera del usuario.

Desde bridge, ejecuta `python -m unittest discover -s tests -v`.
