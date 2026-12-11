#!/usr/bin/env bash
# Construit BetterCoding.app à partir du paquet Swift, puis le signe localement.
#   ./scripts/build-app.sh            → debug
#   ./scripts/build-app.sh release    → release
#   ./scripts/build-app.sh debug run  → construit puis lance
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"
cd "$ROOT"
# Si Xcode est installé mais pas encore utilisable (licence non acceptée), on se
# replie sur les Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" ]] && ! swift --version >/dev/null 2>&1; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi

if [[ "${DEVELOPER_DIR:-$(xcode-select -p)}" == *CommandLineTools* ]]; then
  echo "⚠️  Xcode n'est pas le dossier développeur actif : les macros SwiftUI (@State…) seront introuvables." >&2
  echo "    Lance : sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
fi

swift build -c "$CONFIG" --product BetterCoding
BIN="$(swift build -c "$CONFIG" --show-bin-path)"
APP="$ROOT/build/BetterCoding.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/BetterCoding" "$APP/Contents/MacOS/"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Support/AppIcon.icns" "$APP/Contents/Resources/"
# Bundles de ressources des modules (traductions…).
find "$BIN" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP/Contents/Resources/" \;
# Déclare les langues au niveau de l'app pour que macOS active la traduction anglaise.
mkdir -p "$APP/Contents/Resources/fr.lproj" "$APP/Contents/Resources/en.lproj"

codesign --force --deep --sign - "$APP"
echo "✅ $APP"

if [[ "${2:-}" == "run" ]]; then
  pkill -x BetterCoding 2>/dev/null || true
  open "$APP"
fi
