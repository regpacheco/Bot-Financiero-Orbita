#!/bin/sh
set -eu

raiz=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$raiz"

if [ "$(uname -s)" != Darwin ]; then
    printf '%s\n' 'Este lanzador se ejecuta en macOS.' >&2
    exit 1
fi

if [ "$(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]; then
    arquitectura=arm64
else
    arquitectura=$(uname -m)
fi

xcode='/Applications/Xcode.app/Contents/Developer'
if [ -z "${DEVELOPER_DIR:-}" ] && [ -x "$xcode/usr/bin/xcodebuild" ]; then
    DEVELOPER_DIR="$xcode"
    export DEVELOPER_DIR
fi

if ! /usr/bin/xcrun --sdk macosx --find swift >/dev/null 2>&1; then
    printf '%s\n' 'Abre Xcode una vez para que termine su configuración y vuelve a ejecutar este lanzador.' >&2
    exit 1
fi

printf 'Compilando Órbita para %s en modo Release…\n' "$arquitectura"
/usr/bin/xcrun --sdk macosx swift build --package-path "$raiz" -c release --arch "$arquitectura"
bin=$(/usr/bin/xcrun --sdk macosx swift build --package-path "$raiz" -c release --arch "$arquitectura" --show-bin-path)

destino="$raiz/.build/OrbitaMac"
mkdir -p "$destino"
temporal=$(mktemp -d "$destino/preparar.XXXXXXXX")
trap 'rm -rf -- "$temporal"' EXIT
trap 'exit 1' HUP INT TERM
app="$temporal/Órbita.app"
mkdir -p "$app/Contents/MacOS"
install -m 755 "$bin/OrbitaMac" "$app/Contents/MacOS/OrbitaMac"
install -m 644 "$raiz/Info.plist" "$app/Contents/Info.plist"
/usr/bin/xattr -cr "$app"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"
final="$destino/Órbita.app"
if [ -e "$final" ]; then
    mv "$final" "$temporal/anterior.app"
fi
if ! mv "$app" "$final"; then
    if [ -e "$temporal/anterior.app" ]; then mv "$temporal/anterior.app" "$final"; fi
    exit 1
fi
printf 'Aplicación compilada: %s\n' "$final"
if [ "${1:-}" != "--solo-compilar" ]; then
    /usr/bin/open "$final"
fi
