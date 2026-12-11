#!/usr/bin/env bash
# Lance les tests unitaires. Avec les seuls Command Line Tools, le plugin des
# macros Swift Testing (@Test, #expect) doit être indiqué explicitement.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
if [[ -x "$ROOT/Vendor/python/bin/python3" ]]; then
  export BC_PYTHON="$ROOT/Vendor/python/bin/python3"
fi
# Si Xcode est installé mais pas encore utilisable (licence non acceptée), on se
# replie sur les Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" ]] && ! swift --version >/dev/null 2>&1; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
PLUGINS="${DEVELOPER_DIR:-$(xcode-select -p)}/usr/lib/swift/host/plugins/testing"
EXTRA=()
if [[ -d "$PLUGINS" ]]; then EXTRA=(-Xswiftc -plugin-path -Xswiftc "$PLUGINS"); fi
swift test "${EXTRA[@]}" "$@"
