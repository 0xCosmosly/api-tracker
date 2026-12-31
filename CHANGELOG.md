# Changelog

All notable changes to **API Tracker** are documented in this file.

## [0.1.3] - 2026-12-30

### Changed
- **Google web client keys:** Removes the two public Google web client keys from the repository source. Cloud Console and AI Studio now discover their client keys at runtime from Google's signed-in pages and cache them in `UserDefaults` (`GoogleConsumerKey` and `GoogleAIStudioKey`), with explicit override support preserved.

### Fixed
- **Secret audit:** Rejects any Google API-key-shaped literal anywhere in the working tree, including test fixtures.

## [0.1.2] - 2026-12-30

### Changed
- **Cerebras status:** Shows console guidance instead of a hardcoded $5.00 balance because Cerebras does not expose a balance or spend API.
- **Quota window order:** Orders subscription quota windows from shortest to longest.
- **Brand mark:** Simplifies the brand mark to a clean arch.
- **Custom API key entry:** Uses a masked secure field with an explicit Save Key action.
- **Widget feed logging:** Marks loopback feed request and User-Agent details as private in system logs and restricts responses to GET `/`, `/snapshot`, and `/snapshot.json`.

### Fixed
- **Scriptable iPhone widget:** Adds optional in-place refresh on iOS 17+ with a wider header tap target, keeps balances visible when a feed snapshot is empty, and makes the minimal atomic iCloud container snapshot opt-in.
- **Updater verification:** Checks the unzip exit status, verifies the downloaded app bundle signature before installing, and compares semver prerelease versions accurately.
- **Provider & session safety:** Restricts custom provider URLs to HTTPS, fixes Unaligned account-mismatch checks, handles boolean JSON values safely in Yeta, and adds bounds checking on popover tab interactions.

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
