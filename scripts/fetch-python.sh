#!/usr/bin/env bash
# Prépare le Python embarqué de BetterCoding dans Vendor/python (non versionné).
#
#   ./scripts/fetch-python.sh          → télécharge si besoin, installe numpy + matplotlib + plotly + jedi-language-server + pytest + ruff
#   ./scripts/fetch-python.sh --force  → refait tout
#
# Source : CPython autonome et relogeable de python-build-standalone (Astral),
# version et empreinte SHA-256 figées ci-dessous. build-app.sh copie ensuite
# Vendor/python dans BetterCoding.app/Contents/Resources/python.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

PY_VERSION="3.13.18"
PY_RELEASE="20261210"
PY_ARCHIVE="cpython-${PY_VERSION}+${PY_RELEASE}-aarch64-apple-darwin-install_only_stripped.tar.gz"
PY_SHA256="8c4a13c2e1f8cd5baad0c25c9a0d8a68b916805d0aa1078a62861d32ec0058f1"
PY_URL="https://github.com/astral-sh/python-build-standalone/releases/download/${PY_RELEASE}/${PY_ARCHIVE//+/%2B}"
# Paquets fournis d'office : graphiques de l'aperçu Python (matplotlib, plotly), serveur de langage (LSP),
# lanceur de tests (onglet Tests), vérification et mise en forme du code (ruff).
PACKAGES=(numpy matplotlib plotly jedi-language-server pytest ruff)

VENDOR="$ROOT/Vendor"
DOWNLOADS="$VENDOR/downloads"
TARGET="$VENDOR/python"
STAMP="$TARGET/.bettercoding-${PY_VERSION}-${PY_RELEASE}"

if [[ "${1:-}" == "--force" ]]; then rm -rf "$TARGET"; fi
if [[ -f "$STAMP" ]]; then
  # Installation existante : ajoute seulement les paquets qui manquent.
  if [[ ! -x "$TARGET/bin/jedi-language-server" ]]; then
    echo "📦 Ajout de jedi-language-server…"
    "$TARGET/bin/python3" -m pip install --disable-pip-version-check --no-warn-script-location \
      --only-binary=:all: jedi-language-server
  fi
  if [[ ! -x "$TARGET/bin/pytest" ]]; then
    echo "📦 Ajout de pytest…"
    "$TARGET/bin/python3" -m pip install --disable-pip-version-check --no-warn-script-location \
      --only-binary=:all: pytest
  fi
  if [[ ! -x "$TARGET/bin/ruff" ]]; then
    echo "📦 Ajout de ruff…"
    "$TARGET/bin/python3" -m pip install --disable-pip-version-check --no-warn-script-location \
      --only-binary=:all: ruff
  fi
  if [[ ! -f "$TARGET/lib/python3.13/site-packages/plotly/package_data/plotly.min.js" ]]; then
    echo "📦 Ajout de plotly…"
    "$TARGET/bin/python3" -m pip install --disable-pip-version-check --no-warn-script-location \
      --only-binary=:all: plotly
  fi
  echo "✅ Python ${PY_VERSION} déjà prêt dans $TARGET"
  exit 0
fi

mkdir -p "$DOWNLOADS"
ARCHIVE="$DOWNLOADS/$PY_ARCHIVE"
if [[ ! -f "$ARCHIVE" ]] || ! echo "$PY_SHA256  $ARCHIVE" | shasum -a 256 -c --status; then
  echo "⬇️  Téléchargement de Python ${PY_VERSION} (~23 Mo)…"
  curl -fL --retry 3 -o "$ARCHIVE.part" "$PY_URL"
  mv "$ARCHIVE.part" "$ARCHIVE"
fi
echo "$PY_SHA256  $ARCHIVE" | shasum -a 256 -c --status || {
  echo "❌ Empreinte SHA-256 inattendue pour $ARCHIVE : fichier supprimé, relance le script." >&2
  rm -f "$ARCHIVE"
  exit 1
}

rm -rf "$TARGET" "$VENDOR/python.tmp"
mkdir -p "$VENDOR/python.tmp"
tar -xzf "$ARCHIVE" -C "$VENDOR/python.tmp"   # contient un dossier « python/ »
PY="$VENDOR/python.tmp/python/bin/python3"

echo "📦 Installation de ${PACKAGES[*]}…"
"$PY" -m pip install --disable-pip-version-check --no-warn-script-location \
  --only-binary=:all: "${PACKAGES[@]}"

# Allège : tests de la bibliothèque standard, IDLE, Tk (pas d'affichage Tk dans l'app).
SITE="$VENDOR/python.tmp/python/lib/python${PY_VERSION%.*}"
rm -rf "$SITE/test" "$SITE/idlelib" "$SITE/turtledemo" "$SITE/lib2to3/tests"
find "$VENDOR/python.tmp/python" -type d -name "tests" -path "*site-packages/numpy/*" -prune -exec rm -rf {} +

# Bytecode précompilé : démarrage plus rapide (l'exécuteur n'écrit jamais de .pyc).
"$PY" -m compileall -q -j 0 "$SITE" >/dev/null || true

mv "$VENDOR/python.tmp/python" "$TARGET"
rm -rf "$VENDOR/python.tmp"
touch "$STAMP"
du -sh "$TARGET"
echo "✅ Python ${PY_VERSION} prêt dans $TARGET"
