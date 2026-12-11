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
# llama.cpp (modèles locaux) : le framework part dans Contents/Frameworks et
# l'exécutable apprend à l'y chercher.
if [[ -d "$BIN/llama.framework" ]]; then
  mkdir -p "$APP/Contents/Frameworks"
  ditto "$BIN/llama.framework" "$APP/Contents/Frameworks/llama.framework"
  if ! otool -l "$APP/Contents/MacOS/BetterCoding" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/BetterCoding"
  fi
  codesign --force --sign - "$APP/Contents/Frameworks/llama.framework"
else
  echo "⚠️  llama.framework introuvable dans $BIN : les modèles locaux ne marcheront pas." >&2
fi
# Déclare les langues au niveau de l'app pour que macOS active la traduction anglaise.
mkdir -p "$APP/Contents/Resources/fr.lproj" "$APP/Contents/Resources/en.lproj"

# Python embarqué (préparé par scripts/fetch-python.sh). Sans lui, l'app se rabat
# sur le Python du Mac.
if [[ -x "$ROOT/Vendor/python/bin/python3" ]]; then
  ditto "$ROOT/Vendor/python" "$APP/Contents/Resources/python"
  rm -f "$APP/Contents/Resources/python/.bettercoding-"*
  # Chaque binaire (exécutables, .dylib, .so) est signé avant l'app elle-même.
  find "$APP/Contents/Resources/python" -type f \( -perm -u+x -o -name "*.so" -o -name "*.dylib" \) -print0 |
    while IFS= read -r -d '' file; do
      if file -b "$file" | grep -q "Mach-O"; then
        codesign --force --sign - "$file" 2>/dev/null
      fi
    done
else
  echo "⚠️  Python embarqué absent : lance ./scripts/fetch-python.sh (l'app utilisera le Python du Mac)." >&2
fi

codesign --force --deep --sign - "$APP"
echo "✅ $APP"

if [[ "${2:-}" == "run" ]]; then
  pkill -x BetterCoding 2>/dev/null || true
  open "$APP"
fi
