# swiftui-preview-cli

A lightweight, open-source, code-signed macOS CLI that renders SwiftUI `#Preview` snapshots headlessly via Xcode 27.2+'s native MCP bridge (`xcrun mcp-server` + `xcrun mcpbridge`).

## Why a Code-Signed Binary?

Xcode 27.2's headless MCP server only grants **permanent (`--always`) trust** to code-signed binaries with Hardened Runtime — unsigned Python/shell scripts expire every 24 hours and trigger a `"Not code signed"` warning.

Because `swiftui-preview-cli` is signed with a stable `TeamIdentifier` + `SigningIdentifier` (`com.appcoda.swiftui-preview-cli`):
- You approve it **once** (`sudo xcrun mcp-server approve <ID> --always`), and it never expires.
- Future upgrades (`brew upgrade swiftui-preview-cli`) keep your existing approval automatically without re-prompting.
- Zero Python or third-party dependencies — pure Apple `Foundation` (~300 KB).
- Fully open-source (~420 lines in `Sources/SwiftUIPreviewCLI/main.swift`) so you can audit every line before granting Xcode access.

## Usage

Flag-compatible with `render_preview.py`:

```bash
# Check Xcode headless MCP status
swiftui-preview-cli status

# List schemes & run destinations
swiftui-preview-cli info --project /path/to/App.xcodeproj

# Render a SwiftUI #Preview to PNG
swiftui-preview-cli render \
  --project /path/to/App.xcodeproj \
  --file App/Views/RootView.swift \
  --device 'iPhone 18 Pro' \
  --variant 'Color Scheme=Dark Appearance' \
  --out /tmp/preview.png
```

## Install (macOS + Xcode 27.2+)

```bash
brew install appcoda/tap/swiftui-preview-cli
```

To upgrade later (keeps your existing Xcode `--always` approval intact):
```bash
brew upgrade swiftui-preview-cli
```

Looking for the full step-by-step setup guide with sample prompts and output screenshots for the `swiftui-preview` skill? See **[doc/INSTALL.md](doc/INSTALL.md)**.

## Build Locally (With Your Own Apple Certificate)

```bash
./scripts/build-local.sh --install
```

## Release & Homebrew Tap Distribution

```bash
./scripts/release.sh v1.0.0 --publish
```
