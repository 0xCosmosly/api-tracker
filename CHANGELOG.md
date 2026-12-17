# Changelog

All notable changes to **API Tracker** are documented in this file.

## [0.1.0] - 2026-12-17

### Added
- **First release of API Tracker:** Live AI credit balances, burn rate, and runway in the macOS menu bar.
- **Providers:** Vertex AI, Fireworks, Cerebras, Google AI Studio, Venice AI, Refuseless, Lutheos, Unaligned, Crowbot, Yeta, Heimdallm, OpenRouter, DeepSeek, xAI, fal, Kimi / Moonshot, Together AI, and SiliconFlow.
- **Browser and API-key access:** Reads signed-in browser sessions locally or stores API keys in macOS Keychain.
- **Custom providers:** Paste a provider URL and use Apple's on-device model to detect its balance endpoint, or paste cURL/JSON directly.
- **iCloud sync and iPhone widget:** Keeps providers, baselines, browser sessions, and the Scriptable widget current across Macs.
- **Paseo icon export:** Exports provider SVGs and `manifest.json` for the renamed **API Tracker Usage** plugin.

### Changed
- **Split from Harness Sync:** Live provider balance tracking moved out of Harness Sync into its own app with bundle ID `app.apitracker.APITracker` and its own data folder at `~/Library/Application Support/APITracker`.
- **Tabbed settings:** Settings is organized into **General**, **iCloud Sync**, and **Providers** tabs. Select Providers lists popular providers first, and Sort Providers lives inside Monitored Providers.
