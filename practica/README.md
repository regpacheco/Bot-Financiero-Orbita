# Práctica de Deep Learning para Finanzas

Abre `Orbita_DL_Finanzas.ipynb` en Google Colab, selecciona un entorno con GPU NVIDIA T4 y sube `velas_btcusdt_originales.json` al directorio de trabajo. El notebook usa esa copia si está disponible y puede consultar MEXC si el archivo falta. Guarda las salidas del notebook y descarga `evidencia_btcusdt/` antes de cerrar el entorno.

La copia incluida contiene 1,700 velas diarias consecutivas de BTCUSDT Spot, del 2 de abril de 2022 al 26 de noviembre de 2026, ambas fechas UTC. Los primeros seis campos de cada registro corresponden a apertura de la vela en milisegundos UTC, precio de apertura, máximo, mínimo, cierre y volumen en BTC. Los precios se expresan en USDT. El notebook conserva la respuesta original y genera los datos procesados.

El notebook prepara referencias de retorno cero y regresión lineal, entrena un MLP y una LSTM, compara indicadores y filtros, reserva la prueba temporal y exporta el modelo, el escalador, las predicciones y la simulación académica. El entrenamiento profundo exige una T4 detectada por PyTorch y ejecuta una operación de comprobación en ese dispositivo.

## Estado de la evidencia

La descarga y continuidad del historial se verificaron contra MEXC. Se comprobó la sintaxis de las celdas. El entrenamiento real en T4, los resultados y la vinculación del modelo entrenado con Órbita quedan pendientes. El notebook conserva los supuestos académicos de la práctica de 100,000 USDT y 0.10% por lado.

El agente final tiene sus propios criterios, incluidos Ollama local, interfaz React, una cartera PAPER de 50,000 USDT con comisión académica de 0% y las pruebas de decisión y recuperación.

## Pronóstico en el puente de Órbita

Para vincular la exportación del notebook, guarda juntos `modelo.pt` y `contrato_modelo.json`. Instala PyTorch 2.6 o posterior en el entorno Python del puente y arranca el puente con `ACADEMIC_MODEL_DIR` apuntando a esa carpeta. El contrato debe corresponder a una exportación MLP o LSTM del notebook de Órbita.

La ruta local autenticada `GET /academic/forecast` usa el token existente del puente. Lee las últimas velas diarias de MEXC, descarta la vela abierta y devuelve el pronóstico, el par y la fecha objetivo. Esta ruta es de consulta. El campo `forecast` expresa el retorno como fracción, de modo que 0.01 equivale a 1%.

Con Ollama activo en el puerto local 11434, configura `OLLAMA_MODEL` con el nombre del modelo instalado. La ruta autenticada `GET /academic/proposal` devuelve el pronóstico y una propuesta estructurada. Comprueba el símbolo, la fecha de vela y la posición disponible. Es una consulta y no modifica la cartera.

### Reentrenar el capítulo 9 desde macOS

Para una corrida local reproducible, el entorno Python del puente necesita TensorFlow, pandas, scikit-learn e IPython, además de las dependencias del puente. Desde el proyecto ejecuta `bridge/.venv/bin/python practica/entrenar_capitulo9_local.py`. El script usa las celdas de datos y calibración del capítulo 9, ajusta el modelo para validación sin abrir la prueba reservada y verifica que la exportación reproduce un pronóstico del notebook. El lanzador PAPER recoge automáticamente el modelo de `bridge/.runtime/modelo-capitulo9`. Este reentrenamiento local es independiente de la evidencia de T4 guardada en el notebook de Colab.

### Perfil PAPER académico en la app

Con Ollama local activo, inicia `ORBITA_ACADEMIC_PAPER=1 ORBITA_BRAIN_ON_LAUNCH=1 /bin/sh 'Abrir Órbita PAPER.command'`. Operaciones → Cartera PAPER muestra la LSTM, el botón **Ejecutar ciclo PAPER** y la cartera del mismo puente. El perfil usa una base independiente, 50,000 USDT de saldo inicial, comisión simulada de 0%, el libro público y el deslizamiento configurado. Las señales del bot nativo quedan fuera de esta cartera. El ciclo manual registra como máximo una decisión por vela diaria de BTCUSDT y aplica los límites del puente.

**Iniciar** habilita el ciclo diario. El puente espera hasta dos minutos después del cambio de día UTC y deduplica por fecha de vela. **Pausar** suspende la ejecución automática y **Detener** bloquea también el botón de ciclo manual hasta reiniciar el ciclo. El control se conserva en la cartera. Durante la pausa o detención se mantienen las posiciones existentes.

El replay se ejecuta con `bridge/.venv/bin/python practica/replay_agente.py evidencia/replay-agente-20-velas.json` mientras Ollama esté activo. Usa las primeras 20 velas de la reserva del agente, una cartera independiente por estrategia y la apertura de la vela objetivo para simular. Cobra 5 pb de deslizamiento por lado y 0% de comisión, con 25 USDT por entrada. El valor final incluye posiciones abiertas marcadas al último cierre. El replay compara las tres decisiones bajo esos supuestos y no reproduce el libro histórico ni la totalidad de los controles del puente.

### Diagnóstico académico en Operaciones

**Ver pronóstico** muestra los veinte rendimientos diarios que recibe la LSTM del capítulo 9 y el tamaño de la entrada para una inferencia. El bloque de validación lee el CSV de la misma exportación y comprueba que su número de épocas coincida con el contrato. La comparación con retorno cero usa el mismo periodo. Si el modelo pierde contra la referencia, el gráfico lo indica. El error de validación por sí solo no identifica sesgo o varianza. Para ese diagnóstico se necesitan curvas de entrenamiento y validación comparables, y resultados por semilla.

Seguimiento del protocolo: el replay académico cuenta con veinte decisiones comparables y el ciclo automático se puede controlar desde Operaciones → Cartera PAPER. Siguen pendientes la interfaz React/TypeScript, el protocolo completo de nueve fallos y la evaluación final reservada. Antes de sustituir la LSTM conviene comparar nuevas arquitecturas en validación con las mismas fechas, conservar la prueba final y verificar resultados después de costos.
