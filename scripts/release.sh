#!/usr/bin/env bash
set -euo pipefail

# Universal build -> Developer ID sign -> Apple notarization -> GitHub Release tarball -> Homebrew formula
# Usage:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   NOTARY_PROFILE="notary-profile" \
#   GITHUB_REPO="your-org/swiftui-preview-cli" \
#   ./scripts/release.sh v1.0.0 [--publish]

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${1:-}"
PUBLISH=0
if [[ "${2:-}" == "--publish" ]]; then PUBLISH=1; fi

if [[ -z "$TAG" ]]; then
  echo "Usage: ./scripts/release.sh v1.0.0 [--publish]" >&2
  exit 1
fi

VERSION="${TAG#v}"
SIGNING_ID="${SIGNING_ID:-com.appcoda.swiftui-preview-cli}"
GITHUB_REPO="${GITHUB_REPO:-appcoda/swiftui-preview-cli}"
NOTARY_PROFILE="${NOTARY_PROFILE:-notary-appcoda}"

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep -m1 'Developer ID Application:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
fi
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  echo "Error: Developer ID Application certificate not found in Keychain." >&2
  echo "Install one in Xcode -> Settings -> Accounts -> Manage Certificates, or pass SIGN_IDENTITY='Developer ID Application: ...'" >&2
  exit 1
fi

cd "$ROOT"
DIST="$ROOT/dist"
rm -rf "$DIST"
mkdir -p "$DIST"

echo "[1/5] Building universal binary (arm64 + x86_64)..."
swift build -c release --arch arm64 --arch x86_64
BIN="$DIST/swiftui-preview-cli"
BUILT_BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/swiftui-preview-cli"
cp -f "$BUILT_BIN" "$BIN"
chmod +x "$BIN"
lipo -info "$BIN"

echo "[2/5] Signing with Developer ID Application + Hardened Runtime + Timestamp..."
codesign \
  --force \
  --options runtime \
  --timestamp \
  --identifier "$SIGNING_ID" \
  --sign "$SIGN_IDENTITY" \
  "$BIN"
codesign --verify --strict --verbose=2 "$BIN"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "[3/5] Submitting to Apple Notary Service (profile: $NOTARY_PROFILE)..."
  NOTARY_ZIP="$DIST/swiftui-preview-cli-notary.zip"
  ditto -c -k --keepParent "$BIN" "$NOTARY_ZIP"
  xcrun notarytool submit "$NOTARY_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  rm -f "$NOTARY_ZIP"
  echo "Notarization succeeded!"
else
  echo "[3/5] Skipping notarization (set NOTARY_PROFILE to enable)."
  echo "      One-time setup: xcrun notarytool store-credentials notary-profile --apple-id <id> --team-id <team> --password <app-specific-password>"
fi

echo "[4/5] Packaging release archive & checksum..."
TARBALL_NAME="swiftui-preview-cli-${TAG}-macos-universal.tar.gz"
TARBALL="$DIST/$TARBALL_NAME"
tar -C "$DIST" -czf "$TARBALL" swiftui-preview-cli
SHA256="$(shasum -a 256 "$TARBALL" | awk '{print $1}')"
echo "$SHA256  $TARBALL_NAME" > "$DIST/${TARBALL_NAME}.sha256"

echo "[5/5] Generating Homebrew Formula..."
TARBALL_URL="https://github.com/${GITHUB_REPO}/releases/download/${TAG}/${TARBALL_NAME}"
sed \
  -e "s|__VERSION__|${VERSION}|g" \
  -e "s|__URL__|${TARBALL_URL}|g" \
  -e "s|__SHA256__|${SHA256}|g" \
  -e "s|__HOMEPAGE__|https://github.com/${GITHUB_REPO}|g" \
  "$ROOT/Formula/swiftui-preview-cli.rb.template" > "$DIST/swiftui-preview-cli.rb"

echo ""
echo "Release artifacts ready in $DIST:"
echo "  Tarball:  $TARBALL"
echo "  SHA256:   $SHA256"
echo "  Formula:  $DIST/swiftui-preview-cli.rb"

if [[ "$PUBLISH" == "1" ]]; then
  gh release create "$TAG" "$TARBALL" "$DIST/${TARBALL_NAME}.sha256" \
    --repo "$GITHUB_REPO" \
    --title "swiftui-preview-cli $TAG" \
    --notes "Signed universal macOS binary (arm64 + x86_64) for headless Xcode 27.2+ SwiftUI previews."
else
  echo ""
  echo "Next steps to publish:"
  echo "  1) gh release create $TAG '$TARBALL' '$DIST/${TARBALL_NAME}.sha256' --repo '$GITHUB_REPO' --title 'swiftui-preview-cli $TAG'"
  echo "  2) Copy $DIST/swiftui-preview-cli.rb into your homebrew-tap repo's Formula/ folder and push."
fi
