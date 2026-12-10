#!/usr/bin/env bash
# Build, sign and install OpenDente into /Applications (GUI only; the helper is
# restarted separately: Settings > Restart Helper, or the sudo line printed at the end).
# Usage: OPENDENTE_IDENTITY=<40-char SHA-1> scripts/release-local.sh --build <N> [--dry-run]
set -euo pipefail

TEAM="${OPENDENTE_TEAM:-8N8C242NG4}"
IDENTITY="${OPENDENTE_IDENTITY:?set OPENDENTE_IDENTITY to the Apple Development certificate SHA-1}"
TARGET=/Applications/OpenDente.app
STAGE=/Applications/.OpenDente-stage.app
DERIVED=/tmp/od-build
BACKUPS="$HOME/OpenDente-backups"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="" DRY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --build) BUILD="$2"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[[ "$BUILD" =~ ^[0-9]+$ ]] || { echo "--build <N> must be a number" >&2; exit 2; }

cd "$ROOT"
[ -z "$(git status --porcelain)" ] || { echo "working tree is dirty; commit first" >&2; exit 1; }
[[ "$IDENTITY" =~ ^[0-9A-Fa-f]{40}$ ]] || { echo "OPENDENTE_IDENTITY must be a 40-char SHA-1" >&2; exit 1; }

[ -d "$TARGET" ] || { echo "$TARGET is not installed; this script only replaces an existing install" >&2; exit 1; }
OLD="$(defaults read "$TARGET/Contents/Info" CFBundleVersion 2>/dev/null || echo 0)"
[ "$BUILD" -gt "$OLD" ] || { echo "build $BUILD must be greater than installed build $OLD" >&2; exit 1; }

echo "plan: build $BUILD (installed: $OLD) -> quit app -> swap $TARGET -> backup to $BACKUPS/OpenDente-build$OLD.app -> reopen"
[ "$DRY" -eq 0 ] || { echo "dry run: nothing built or changed"; exit 0; }

rm -rf "$DERIVED"
xcodebuild build -project OpenDente.xcodeproj -scheme OpenDente -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DERIVED" \
  DEVELOPMENT_TEAM="$TEAM" CURRENT_PROJECT_VERSION="$BUILD" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" >/tmp/od-build.log 2>&1 \
  || { tail -20 /tmp/od-build.log >&2; exit 1; }
SRC="$DERIVED/Build/Products/Release/OpenDente.app"
codesign --verify --deep --strict "$SRC"

osascript -e 'tell application "OpenDente" to quit' >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6 7 8; do pgrep -f 'MacOS/OpenDente' >/dev/null || break; sleep 1; done
! pgrep -f 'MacOS/OpenDente' >/dev/null || { echo "OpenDente did not quit" >&2; exit 1; }

rm -rf "$STAGE"
ditto "$SRC" "$STAGE"
codesign --verify --deep --strict "$STAGE"
# Atomic exchange (renameatx_np) so /Applications/OpenDente.app is never missing.
PYTHONDONTWRITEBYTECODE=1 python3 - "$STAGE" "$TARGET" <<'EOF'
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("il", "scripts/install-local.py")
module = importlib.util.module_from_spec(spec)
sys.modules["il"] = module  # dataclasses need the module registered
spec.loader.exec_module(module)
module.MacSystem().swap(Path(sys.argv[1]), Path(sys.argv[2]))
EOF
mkdir -p "$BACKUPS"
rm -rf "$BACKUPS/OpenDente-build$OLD.app"
mv "$STAGE" "$BACKUPS/OpenDente-build$OLD.app"
open "$TARGET"

echo "installed build $BUILD; previous app: $BACKUPS/OpenDente-build$OLD.app"
echo "helper: restart it from OpenDente > Settings > Restart Helper, or run:"
echo "  sudo launchctl kickstart -k system/com.opendente.helper"
