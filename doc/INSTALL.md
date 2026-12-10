# Installing the `swiftui-preview` Skill

Render any SwiftUI `#Preview` directly to PNG from your AI coding agent (Claude Code, Cursor, Codex, Orca, or Antigravity) — without opening the Xcode GUI or manually booting a Simulator.

This guide assumes you are starting fresh with **no AppCoda skills installed yet**. Setup takes about 2–3 minutes and only needs to be done once.

---

## Prerequisites

- **macOS 27+** with **Xcode 27.2+** installed (`xcode-select -p` points to Xcode)
- **Homebrew** installed ([brew.sh](https://brew.sh))
- Your downloaded **`swiftui-preview.zip`** skill package (unzipped into `~/Downloads/swiftui-preview/`)

---

## Step 1 — Install the Signed CLI

Install the Apple-notarized `swiftui-preview-cli` binary via Homebrew:

```bash
brew install appcoda/tap/swiftui-preview-cli
```

Verify the installation:

```bash
swiftui-preview-cli --version
```

> **Why install the CLI?** Xcode 27.2's headless MCP server only allows **permanent (`--always`) approval** for code-signed binaries. Installing `swiftui-preview-cli` eliminates Xcode's `"Not code signed"` warning and 24-hour expiration — and future `brew upgrade` updates keep your approval automatically.

---

## Step 2 — Install the `swiftui-preview` Skill

Unzip `swiftui-preview.zip` (e.g. to `~/Downloads/swiftui-preview/`), then pick **either** method below:

### Option A — Ask your AI agent to install it (easiest)
Open Claude Code, Cursor, Codex, or Orca and paste:

> Install the skill folder at `~/Downloads/swiftui-preview` into `~/.agents/skills/swiftui-preview` (and if I use Cursor, also symlink `~/.cursor/skills/swiftui-preview` to `~/.agents/skills/swiftui-preview`).

### Option B — 1-line Terminal install

For **Claude Code, Codex, Orca, Antigravity, and other shared-skill agents**:

```bash
mkdir -p ~/.agents/skills && cp -R ~/Downloads/swiftui-preview ~/.agents/skills/
```

If you also use **Cursor**, add the Cursor symlink:

```bash
mkdir -p ~/.cursor/skills && ln -sfn ~/.agents/skills/swiftui-preview ~/.cursor/skills/swiftui-preview
```

Start a **new chat session** in your agent so it picks up the newly installed `swiftui-preview` skill.

---

## Step 3 — One-Time Xcode Headless Setup

Enable Xcode's headless MCP server and grant permanent access to your Xcode projects folder once in Terminal:

```bash
# 1. Enable headless Xcode MCP mode
sudo xcrun mcp-server enable

# 2. Permanently allow your Projects folder (replace with your actual folder)
sudo xcrun mcp-server allow-folder ~/Documents/Projects --always
```

### One-Time Permanent Agent Approval
The very first time your agent renders a preview, Xcode will pause and ask you to approve `swiftui-preview-cli`. Your agent will print the exact approval command with your request ID, for example:

```bash
sudo xcrun mcp-server approve <AGENT_ID> --always
```

Run that command once in Terminal (or click **Always Allow** if Xcode shows a dialog). Because `swiftui-preview-cli` is signed with Hardened Runtime, this approval is **permanent** and never expires after 24 hours.

You can check your approval status anytime with:

```bash
swiftui-preview-cli status
```

---

## Sample Prompts & Real Results

Once installed, just ask your AI agent in plain English inside any SwiftUI project.

### 1. Light & Dark Mode Comparison (iPhone 18 Pro)
**Prompt:**
> *"Preview `RootView.swift` on iPhone 18 Pro in both Light Mode and Dark Mode and check for contrast or spacing issues."*

| Light Appearance | Dark Appearance |
| :---: | :---: |
| <img src="images/iphone-18-pro-light.png" alt="iPhone 18 Pro Light Mode preview" width="280" /> | <img src="images/iphone-18-pro-dark.png" alt="iPhone 18 Pro Dark Mode preview" width="280" /> |

---

### 2. iPhone Duo Outer (Folded) & Inner (Unfolded) Layouts
**Prompt:**
> *"Render `RootView.swift` on iPhone Duo for both the Outer and Inner displays and check how the layout adapts when unfolded."*

| iPhone Duo · Outer Display | iPhone Duo · Inner Display |
| :---: | :---: |
| <img src="images/iphone-duo-outer.png" alt="iPhone Duo Outer display preview" width="320" /> | <img src="images/iphone-duo-inner.png" alt="iPhone Duo Inner display preview" width="330" /> |

---

### 3. More Prompts You Can Try

- **Accessibility & Dynamic Type:**
  > *"Preview `BeanDetailView` on iPhone 18 Pro at `AX 3` Dynamic Type and Increased Contrast. Fix any truncated labels or clipped buttons and re-preview."*
- **Localization QA:**
  > *"Render `WelcomeView` on iPhone 18 Pro in English (`en`), Japanese (`ja`), and Traditional Chinese (`zh-Hant`) and verify nothing overflows."*
- **Interactive / Async Views:**
  > *"Render `JournalView` in interactive mode with a 2-second delay so `.task` finishes loading, then show me the screenshot."*
- **Design-to-Code Loop:**
  > *"Build the new settings card in `SettingsView.swift`, render a preview on iPhone 18 Pro in Dark Mode, visually inspect it, and polish any spacing issues before replying."*

---

## Updating Later

To update `swiftui-preview-cli` whenever a new version is released:

```bash
brew upgrade swiftui-preview-cli
```

Your permanent Xcode `--always` approval stays intact across upgrades — no need to re-approve.

---

## Troubleshooting

- **First render takes 30–60 seconds:** Cold-booting a Simulator runtime (especially `iPhone Duo`) takes up to a minute on the first call; subsequent renders on a warm runtime take ~2–8 seconds. If the very first call times out, simply retry once.
- **Permission prompt keeps reappearing:** Confirm `which swiftui-preview-cli` prints `/opt/homebrew/bin/swiftui-preview-cli` (or `/usr/local/bin/swiftui-preview-cli` on Intel Macs) and `swiftui-preview-cli status` shows `signed YZP52RND5S com.appcoda.swiftui-preview-cli` (no expiration date). Also make sure you ran `allow-folder` with `--always`.
- **Agent doesn't see the skill:** Open a **new** chat session after copying the folder into `~/.agents/skills/swiftui-preview/` (and `~/.cursor/skills/swiftui-preview/` for Cursor).

---

## Works Great With (Optional AppCoda iOS Release Skills)

`swiftui-preview` works completely standalone with no other skill dependencies. When you are ready to turn your rendered previews into polished marketing shots or App Store Connect uploads, it pairs seamlessly with:

1. **`ios-device-frame`** — Wraps any `swiftui-preview` PNG (or Simulator screenshot) in native Xcode iPhone 18 Pro, iPhone Duo (Outer & Inner), or iPad bezels with Studio-Enhanced metallic finishes or raw Vector bezels, plus transparent or smart auto-paired backgrounds.
2. **`app-store-screenshots`** — Builds complete, localized, App Store Connect–compliant 24-bit RGB screenshot sets (`iPhone 6.9"`, `6.3"`, `iPhone Duo`, `iPad 13"`) with editorial themes, clean `9:41` status bars, and QA contact sheets.

<p align="center">
  <img src="images/companion-device-frame.jpg" alt="Example output combining swiftui-preview with ios-device-frame" width="680" />
</p>
