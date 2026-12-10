#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SIGNING_ID="${SIGNING_ID:-com.appcoda.swiftui-preview-cli}"
INSTALL=0
UNIVERSAL=0

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --universal) UNIVERSAL=1 ;;
    -h|--help)
      echo "Usage: scripts/build-local.sh [--universal] [--install]"
      echo "  Env: SIGN_IDENTITY='Apple Development: ...'  SIGNING_ID='com.appcoda.swiftui-preview-cli'"
      exit 0
      ;;
  esac
done

# Auto-pick Developer ID Application first, else Apple Development
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep -m1 'Developer ID Application:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
fi
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep -m1 'Apple Development:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
fi
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  echo "Error: No valid macOS code signing identity found in Keychain." >&2
  echo "Run: security find-identity -v -p codesigning" >&2
  exit 1
fi

cd "$ROOT"
mkdir -p "$ROOT/dist"
OUT_BIN="$ROOT/dist/swiftui-preview-cli"

if [[ "$UNIVERSAL" == "1" ]]; then
  echo "Building universal release binary (arm64 + x86_64)..."
  swift build -c release --arch arm64 --arch x86_64
  BUILT_BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/swiftui-preview-cli"
else
  echo "Building native release binary..."
  swift build -c release
  BUILT_BIN="$(swift build -c release --show-bin-path)/swiftui-preview-cli"
fi

cp -f "$BUILT_BIN" "$OUT_BIN"
chmod +x "$OUT_BIN"

echo "Signing with: $SIGN_IDENTITY (identifier: $SIGNING_ID)"
codesign \
  --force \
  --options runtime \
  --identifier "$SIGNING_ID" \
  --sign "$SIGN_IDENTITY" \
  "$OUT_BIN"

codesign --verify --strict --verbose=2 "$OUT_BIN"
echo "Signed binary ready: $OUT_BIN"

if [[ "$INSTALL" == "1" ]]; then
  DEST_DIR="${INSTALL_DIR:-$HOME/.local/bin}"
  mkdir -p "$DEST_DIR"
  cp -f "$OUT_BIN" "$DEST_DIR/swiftui-preview-cli"
  echo "Installed to: $DEST_DIR/swiftui-preview-cli"
fi
