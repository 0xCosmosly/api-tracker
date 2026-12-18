# 🤖 Agent Guide & Architecture Specification

> Architecture invariants, build/test protocols, security constraints, and extension patterns for **API Tracker** (local project `API Tracker`, repository `0xCosmosly/api-tracker`).

---

## 🏛️ System Architecture Overview

**API Tracker** is a native macOS menu bar app written in **Swift 6** for **Apple Silicon (arm64)** on **macOS 13.0+**.

It tracks prepaid credit balances, promotional grants, token burn velocity, and runway across AI inference platforms:

```
[Browser SQLite Cookies] ──> [BraveSessionImporter / Credentials.swift]
                                      │
                                      ▼ (AES Decryption via OS Keychain)
                            [SessionHTTP Client]
                                      │
                     ┌────────────────┴────────────────┐
                     ▼                                 ▼
         [Official Provider APIs]           [On-Device AFM Extractor]
         (Google, Fireworks, Cerebras,     (URL / cURL / JSON heuristics)
          Refuseless, Lutheos, Venice)
                     │                                 │
                     └────────────────┬────────────────┘
                                      ▼
                             [Reading Validation]
                                      │
                                      ▼
                         [APITrackerApp State & Balances]
                                      │
       ┌──────────────────────────────┼──────────────────────────────┐
       ▼                              ▼                              ▼
[NSStatusItem Gauges]        [Popover Detail Cards]        [ICloud Sync Engine]
(Percentage / Currency)     (Runway, burn pacing, tabs)   (balances, settings, vault, widget)
                                                                     │
                                                                     ▼
                                                          [Scriptable iPhone Widget]
                                                       (CodexBar quotas + live gauges)
```

Harness Sync is a separate app. It handles syncing coding agent configs; it does not live in this folder.

---

## 🔒 Crucial Invariants

### 1. Zero Secrets in Version Control
- Never commit real API keys, bearer tokens, passwords, personal email addresses, or unredacted JSON diagnostic dumps.
- Unit and integration tests use anonymized fixtures (`user@example.com`, `user@refuseless.com`, `user@lutheos.com`).
- Personal machine paths must never be hardcoded; use `FileManager.default.homeDirectoryForCurrentUser`.
- Verified by `secretAuditChecks()` in `check.command`.

### 2. Non-Interactive Keychain Access
- Background refresh tasks must never trigger macOS interactive Keychain dialogs.
- Wrap Keychain loads in `KeychainVault.access(interactive: false)` and enforce `LAContext.interactionNotAllowed = true`.
- Expired or missing sessions mark `providerStatus[id] = "Connect in Settings"` instead of prompting.
- Native API-key provider credentials stay local to each Mac; never upload them to the iCloud session vault or restore them on pull.

### 3. Stable Status Item Handles (Thaw / Bartender / Ice Compatibility)
- Never remove and recreate `NSStatusItem` instances on routine refreshes or sort changes.
- `configureStatusItems()` reconciles by identity; identical identities must only update button titles in place.
- Recreating status items breaks accessibility window anchors third-party menu bar managers rely on.

### 4. Baseline Ingestion Directionality & Verified Cycle References
- In `App.swift` (`apply(_ r: Reading)`), verified references (`ref > 0`) from providers with full deposit ledgers represent the top-up cycle baseline and set `balances[i].baseline = max(ref, r.remaining)`.
- A new top-up resets the cycle baseline to the new cycle total instead of keeping lifetime cumulative deposits.
- Guard tier-inference fallbacks (such as Lutheos) from replacing a larger verified baseline.
- Missing references (`ref == nil` or `ref <= 0`) must never downgrade or reset a baseline.

### 5. iCloud Push/Pull Safety & Privacy
- Provider state lives in its own iCloud folder (`API Tracker`), with `balances.json`, `settings.json`, `manifest.json`, `vault/`, and `api_tracker_snapshot.json`.
- API-key vault files are local-only secrets: push removes stale cloud copies and pull never imports them.
- Browser session `.dat` files travel through the vault; keep the longer-lived session and never overwrite a newer one.
- Volatile view state (`mergedProvider`, timestamps, device name) must not alter the configuration fingerprint.
- Balance settings travel in `settings.json` between Macs; Harness Sync owns its own separate sync files.

### 6. Scriptable Widget & CodexBar Quotas
- The snapshot carries per-provider balances, runway, tokens/day, icons, and CodexBar quota rows.
- Disabled CodexBar providers clear immediately; stale previous rows may only be reused for up to six hours when no current reading exists.
- Snapshot rewrites are skipped when unchanged except for a periodic freshness refresh, and writes stay in place in the Scriptable Documents folder.
- The widget template is app-owned and refreshed when its embedded script differs.

### 7. On-Device Foundation Model (AFM) for Custom Providers
- `AFMProviderExtractor.swift` uses on-device heuristics/Foundation Models to detect custom provider endpoints.
- Provider URLs are normalized with `AFMProviderExtractor.normalizedProviderURL(_:)`; reject non-HTTP(S) or empty input.
- `AFMSummarizer.swift` is used only for sync change narrative rephrasing with a 2,500 ms ceiling and deterministic fallback.

### 8. Settings & Onboarding Geometry
- Settings window is 660×720 default (min 620×600), scrollable single column showing **General**, **iCloud Sync**, **Providers**, browser session, and custom provider sections together (no tab bar).
- Onboarding window is 540×580.
- Onboarding checks iCloud Sync availability first (after the welcome screen) and asks the user to enable it when available. Provider selections move to the top of the list, newest first, and Start at Login defaults to on.
- Select Providers lists use `Balance.sortedByPopularity(_:)`; Sort Providers lives inside Monitored Providers.

### 9. Apple Silicon Only
- Native **Apple Silicon (arm64)** execution only; target `arm64-apple-macosx13.0`.

### 10. Plugin & Widget Contracts
External integrations (including the Paseo **API Tracker Usage** plugin) read API Tracker's local output:
- **Local Data Directory:** `~/Library/Application Support/APITracker` (override `APITRACKER_DATA_DIR`).
- **Balances File:** `balances.json` — top-level JSON array of objects. Required fields: `id` (`String`, lowercase `[a-z0-9._-]+`), `name`, `baseline` (`Double`), `remaining` (`Double` USD), `updated` (`Date`). Optional: `account`, `expires`, `live`, `tokensPerDay`, `runwayDays`, `runwayHours`, `cycleBaseline`, `disabled`, dynamic endpoint/auth fields.
- **Provider Mask Icons:** `Resources/<id>-mask.png` (alpha-transparent monochrome PNG matched to `Balance.id`); these feed the app's menu bar icons and are the source for the exported SVGs.
- **Exported Provider Icons:** `ProviderIconExport` copies `<id>.svg` and `icons/manifest.json` (`[{ id, name, icon }]`) next to `balances.json` on launch. The API Tracker Usage plugin consumes both.
- **Scriptable Widget:** Installs `API Tracker.js` into the Scriptable Documents folder and writes `api_tracker_snapshot.json` there and in the API Tracker iCloud folder.

---

## 🛠️ Build, Test & Release Protocols

### Sandboxed Test Suite (`./check.command`)
Run verification on **Ray's Server**, not locally when it includes UI checks:
```sh
./check.command
```
- Uses temporary `APITRACKER_*` directories (`APITRACKER_DATA_DIR`, `APITRACKER_VAULT_DIR`, `APITRACKER_ICLOUD_DIR`, `APITRACKER_SCRIPTABLE_DIR`) so real data and Keychain items are never touched.
- Runs unit checks plus AppKit/SwiftUI UI interaction checks and writes diagnostics.
- All suites must exit `0` before any commit.

### Apple Silicon Build & Packaging (`./build.command`)
```sh
SKIP_INSTALL=1 ./build.command   # build and package without touching /Applications
./build.command                  # build, package, and install to /Applications/API Tracker.app
```
- Compiles with Swift 6 for arm64 macOS 13.0, generates the app icon from `BrandMark`, signs ad-hoc with identifier `app.apitracker.APITracker`, and produces `APITracker-app.zip`.
- Do not run the installing build on a computer where the user asked to keep the installed app untouched.

### Commit & Repository
- Commit author: `0xCosmosly <254995568+0xCosmosly@users.noreply.github.com>`.
- Conventional Commits (`feat:`, `fix:`, `docs:`, `refactor:`, `chore:`); no AI attribution.
- Repository: `https://github.com/0xCosmosly/api-tracker.git`.

---

## 🧩 Adding a New Provider

1. **Model Definition (`Sources/Balance.swift`)**: add the default entry to `Balance.initial` with unique lowercase id, display name, endpoint defaults, account.
2. **Client Implementation (`Sources/SessionHTTP.swift` or a provider file)**: conform to `BalanceProvider`, return a validated `Reading`.
3. **Brand Artwork (`Resources/` & `BrandMark` accents)**: add `Resources/newprovider-mask.png` and `Resources/newprovider.svg`; add accent color in `providerAccentNSColor`/`providerAccentColor` when needed.
4. **Unit Tests (`Tests/Checks.swift`)**: add fixture tests for parsing, validation, baseline behavior, and error mapping.

---

## 📂 Source Code Map

| File | Purpose |
| :--- | :--- |
| `Sources/Main.swift` | Single-instance coordinator and NSApplication bootstrap. |
| `Sources/App.swift` | `APITrackerApp`: status items, provider tabs, popovers, balance store, refresh, windows. |
| `Sources/Balance.swift` | `Balance` model, provider defaults, popularity order, pacing, validation. |
| `Sources/Provider.swift` | `BalanceProvider` protocol, connection state, readings, dynamic providers. |
| `Sources/Credentials.swift` | Browser discovery, Keychain vault, SQLite cookie decryption, bookmarks. |
| `Sources/SessionHTTP.swift` | Authenticated HTTP client and cookie-session provider fetchers. |
| `Sources/GoogleProvider.swift`, `CrowbotProvider.swift`, `UnalignedProvider.swift`, `YetaProvider.swift`, `HeimdallmProvider.swift`, `OpenRouterProvider.swift`, `DeepSeekProvider.swift`, `XAIProvider.swift`, `FALProvider.swift`, `MoonshotProvider.swift`, `TogetherProvider.swift`, `SiliconFlowProvider.swift` | Provider-specific balance clients and parsers. |
| `Sources/APIKeyProviderSupport.swift` | Local API-key registry, validation, baseline logic, workspace IDs. |
| `Sources/AFMProviderExtractor.swift` | On-device custom-provider detection from URL, cURL, or JSON. |
| `Sources/AFMSummarizer.swift` | On-device sync narrative rephrasing with timeout and deterministic fallback. |
| `Sources/ICloudSync.swift` | iCloud sync for balances, settings, vault sessions, and widget snapshots. |
| `Sources/SyncChangeLog.swift` | Provider change descriptions and relative time helpers. |
| `Sources/CodexBarPacing.swift` | Spend-based runway and token pacing for widget rows. |
| `Sources/WidgetFeed.swift` | Optional loopback HTTP snapshot feed for the Scriptable widget. |
| `Sources/ScriptableWidgetTemplate.swift` | Embedded Scriptable iPhone widget source. |
| `Sources/ProviderIconExport.swift` | Exports provider SVGs + manifest next to local balances data. |
| `Sources/ProviderMarkGeometry.swift` | Vector fallback geometry for provider masks. |
| `Sources/ProviderTabsView.swift` | Popover tab switcher, fallback menu card composition, tab hit targets. |
| `Sources/MenuUI.swift` | Settings pane, onboarding, custom-provider UI, Paper UI components. |
| `Sources/BrandMark.swift` | API Tracker gauge-and-star brand mark and app icon drawing. |
| `Sources/DesignSystem.swift` | Shared Paper design system. |
| `Sources/Changelog.swift` | Offline-first changelog viewer. |
| `Sources/AppUpdater.swift` | Self-updater targeting GitHub Releases. |
| `Sources/GoogleWebClientKeys.swift` | Public Google web client keys. |

---

## 🔍 Keywords

macOS menu bar app, AI credit balances, token burn runway, provider billing, browser session import, macOS Keychain, iCloud sync, Scriptable iPhone widget, OpenRouter, DeepSeek, xAI, fal, Moonshot, Together AI, SiliconFlow, Vertex AI, Google AI Studio, Fireworks, Cerebras, Refuseless, Lutheos.
