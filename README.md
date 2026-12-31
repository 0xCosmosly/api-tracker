# ⚡️ API Tracker

macOS menu bar app that tracks live AI credit balances, token burn rate, and runway across AI inference providers.

<img src="docs/images/popovers_showcase.png" width="800" alt="API Tracker menu bar menus open over a macOS desktop showing the Overview with four provider balances and the OpenRouter detail view">

## What it does

- **Live menu bar balances:** Shows remaining USD credits and percentage gauges for every supported provider listed below.
- **Burn rate and runway:** Estimates tokens per day and how many days of credit remain.
- **No browser tabs left open:** Reads your signed-in browser session locally (Brave, Chrome, Arc, Edge, Vivaldi, or Chromium) and keeps tokens in macOS Keychain.
- **API-key providers:** OpenRouter, DeepSeek, xAI, fal, Kimi / Moonshot, Together AI, and SiliconFlow use Keychain-stored API keys that stay local to each Mac. OpenRouter organizations need a Management key, xAI needs a Management key plus a Team ID, and fal needs billing read access.
- **Console-only cases:** Together AI reads your signed-in billing console because its API/CLI don't return a balance. SiliconFlow's balance endpoint is currently retired (HTTP 410) and Cerebras does not expose a balance or spend API, so the app points you to their consoles instead of showing an invented balance.
- **Custom providers (alpha):** Adds unsupported providers with Apple's on-device Foundation Models (AFM) by URL, cURL, or JSON.
- **Multi-Mac sync and iPhone widget:** Keeps providers, baselines, browser sessions, and the Scriptable iPhone widget current through your private iCloud Drive.
- **Balance icons for Paseo:** Exports provider SVGs and a manifest next to its local data for the API Tracker Usage plugin.

## Supported providers

- Vertex AI
- Fireworks
- Cerebras (console only — no balance API)
- Google AI Studio
- Venice AI
- Refuseless
- Lutheos
- Unaligned
- Crowbot
- Yeta
- Heimdallm
- OpenRouter
- DeepSeek
- xAI
- fal
- Kimi / Moonshot
- Together AI
- SiliconFlow

**Add a currently unsupported provider (alpha):** In **Settings → Providers**, use **Add Custom / Unsupported Provider (Apple Local AI)** and enter the provider's URL. The alpha process uses Apple's on-device Foundation Models (AFM) to detect the balance endpoint. You can also paste a cURL command or JSON response directly, review the detected settings, and add the provider.

## Who it's for

Developers on Apple Silicon Macs who use several AI inference providers and want one clean view of remaining credits.

## Install

1. Download **`APITracker-app.zip`** from the latest release on GitHub.
2. Unzip the file and drag **API Tracker.app** into **`/Applications`**.
3. Open **API Tracker** from Applications or Spotlight.

To build from source on an Apple Silicon Mac:

```bash
./build.command
```

## How to use

1. Complete the short setup tour to pick your providers and choose your browser folder when asked.
2. Turn on **Sync with iCloud** in the setup tour or **Settings → iCloud Sync** to keep balances and the widget current across Macs.
3. Click any menu bar icon (or the merged gauge) to view balances, burn rate, and provider tabs.
4. Add or reorder providers in **Settings → Providers**.

## Requirements

- Apple Silicon Mac (M1 or later) running **macOS 13.0 (Ventura)** or newer
- For browser session import: Brave, Chrome, Arc, Edge, Vivaldi, or Chromium
- For multi-Mac sync: iCloud Drive enabled in System Settings

## FAQ

**Do I need to paste API keys for every provider?**
No. API Tracker reads your active browser session on your Mac, or you can paste a key manually.

**Does anything leave my Mac?**
Only requests to official provider APIs and data inside your own private iCloud Drive folder. API keys stay in each Mac's Keychain. There is zero telemetry.

**What happens if a browser session expires?**
The provider shows "Connect in Settings". Sign back in through your browser and click **Connect** or **Refresh**.

**How is API Tracker different from Harness Sync?**
Harness Sync syncs coding agent configs and credentials across Macs. API Tracker tracks AI provider balances in the menu bar.

## For AI agents

- **What this is:** Native Swift 6 macOS menu bar app (`AppKit` + `SwiftUI`) for AI credit tracking and the Scriptable iPhone widget.
- **Build and install:** `./build.command` (set `SKIP_INSTALL=1` to build without replacing `/Applications/API Tracker.app`)
- **Test (sandboxed):** `./check.command` (uses temp `APITRACKER_*` dirs and runs UI checks; run it on the test server)
- **Entry point:** `Sources/Main.swift` and `Sources/App.swift` (`APITrackerApp`)
- **Main files:** `Sources/ICloudSync.swift` (provider state, vault, and widget sync), `Sources/MenuUI.swift` (Paper UI and Settings), `Sources/BrandMark.swift`, `AGENTS.md` (architecture and invariants)
- **Don't change:** `balances.json` schema, `Resources/<id>-mask.png` naming, or bundle ID `app.apitracker.APITracker` (`AGENTS.md` — other tools and saved data depend on them).

## License

MIT — see [LICENSE](LICENSE). Menu styling and provider symbols follow [CodexBar](https://github.com/steipete/CodexBar) (MIT).
