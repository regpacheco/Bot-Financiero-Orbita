#!/bin/sh
set -eu

raiz=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$raiz"
python_bundled="$HOME/.cache/codex-runtimes/codex-primary-runtime/dependencies/python/bin/python3"
if [ -x "$raiz/bridge/.venv/bin/python" ]; then
    python="$raiz/bridge/.venv/bin/python"
elif command -v python3.12 >/dev/null 2>&1; then
    python=$(command -v python3.12)
elif command -v python3.11 >/dev/null 2>&1; then
    python=$(command -v python3.11)
elif [ -x "$python_bundled" ]; then
    python="$python_bundled"
else
    python=$(command -v python3)
fi
"$python" -c 'import sys; sys.exit(sys.version_info < (3, 11))' || {
    echo 'Órbita PAPER requiere Python 3.11 o posterior.' >&2
    exit 1
}

estado="$raiz/bridge/.runtime"
umask 077
mkdir -p "$estado"
# El archivo se crea una vez y se comparte entre el proceso Python y Órbita.
if [ ! -s "$estado/token" ]; then
    /usr/bin/openssl rand -hex 32 > "$estado/token"
fi
export BRIDGE_TOKEN
BRIDGE_TOKEN=$(cat "$estado/token")
export TRADING_MODE=paper
export PAPER_USE_BOOK=1
export BRIDGE_PORT=${BRIDGE_PORT:-8765}
export SYMBOLS=${SYMBOLS:-BTCUSDT,ETHUSDT,SOLUSDT,XRPUSDT,BNBUSDT,DOGEUSDT,ADAUSDT,TRXUSDT,AVAXUSDT,LINKUSDT,DOTUSDT,BCHUSDT,LTCUSDT,NEARUSDT,UNIUSDT,ATOMUSDT,ETCUSDT,XLMUSDT,HBARUSDT,DASHUSDT,QNTUSDT,FETUSDT,TIAUSDT,ARBUSDT,OPUSDT,AAVEUSDT,LDOUSDT,ALGOUSDT,VETUSDT,PEPEUSDT}
export BRIDGE_DB="$raiz/bridge/orbita-paper.sqlite3"
export KILL_FILE="$raiz/bridge/STOP"
unset CONFIRM_LIVE MEXC_API_KEY MEXC_API_SECRET
if [ "${1:-}" = "--solo-servidor" ]; then
    exec "$python" "$raiz/bridge/main.py"
fi

app="$raiz/.build/OrbitaMac/Órbita.app"
if [ ! -x "$app/Contents/MacOS/OrbitaMac" ]; then
    /bin/sh "$raiz/Abrir Orbita.command" --solo-compilar
fi
/usr/bin/open --env "ORBITA_PAPER_LAUNCHER=$raiz/Abrir Órbita PAPER.command" --env "ORBITA_PANEL_PAPER=1" --env "BRIDGE_TOKEN=$BRIDGE_TOKEN" --env "BRIDGE_PORT=$BRIDGE_PORT" "$app"
