# Changelog

All notable changes to **API Tracker** are documented in this file.

## [Unreleased]

### Fixed
- **Self-refreshing iPhone widget:** The Scriptable widget now fetches its snapshot from the Mac's optional network feed on each background refresh instead of waiting for fresh iCloud files, so it stays current without opening the Scriptable app. The feed address is baked into the installed widget script and refreshed whenever it changes. A subtle ↻ control refreshes the widget in place on iOS 17+ when a manual refresh is wanted.

## [0.1.1] - 2026-12-17

### Fixed
- **Menu bar responsiveness:** Fixed an iCloud sync loop that could make API Tracker spin at 100% CPU. Folder checks no longer write probe files into the synced folder.

### Changed
- **Onboarding iCloud step:** Onboarding now checks iCloud Sync availability first, right after Welcome, and asks you to enable it when available.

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
- **Single-page Settings:** General, iCloud Sync, Providers, browser session, and custom providers appear together in one scrollable window, with no tab bar. Select Providers lists popular providers first, and Sort Providers lives inside Monitored Providers.
- **Folder access on macOS 27.3:** Browser sessions and iCloud Drive now use folder-scoped access chosen with the system folder picker. Full Disk Access is no longer needed or offered.
- **Onboarding:** Selected providers move to the top of the list, newest first. Start at Login is on by default.
- **Connect All status:** The button only spins while Connect All is running. It shows **All Connected** with a checkmark once every active provider is connected.
