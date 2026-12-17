#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
if [ -z "${SDK:-}" ]; then
    if [ -d "$DEVELOPER_DIR/SDKs/MacOSX26.5.sdk" ]; then
        SDK="$DEVELOPER_DIR/SDKs/MacOSX26.5.sdk"
    else
        SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
        if [ -z "$SDK" ] || [ ! -d "$SDK" ]; then
            SDK="$DEVELOPER_DIR/SDKs/MacOSX.sdk"
        fi
    fi
fi
mkdir -p .cache/checks
# Tests must never touch the real credential vault, balance file, or Keychain.
TEST_STATE="$(mktemp -d /tmp/apitracker-check.XXXXXX)"
trap 'rm -rf "$TEST_STATE"' EXIT
export APITRACKER_VAULT_DIR="$TEST_STATE/vault"
export APITRACKER_DATA_DIR="$TEST_STATE/data"
export APITRACKER_ICLOUD_DIR="$TEST_STATE/icloud"
# The Scriptable folder is iCloud-synced to the phone widget; test snapshots
# written there blanked rows on the real widget.
export APITRACKER_SCRIPTABLE_DIR="$TEST_STATE/scriptable"
mkdir -p "$APITRACKER_VAULT_DIR" "$APITRACKER_DATA_DIR" "$APITRACKER_ICLOUD_DIR" "$APITRACKER_SCRIPTABLE_DIR"
swiftc -sdk "$SDK" -target "arm64-apple-macosx13.0" -parse-as-library -module-cache-path "$PWD/.cache/modules" Sources/BrandMark.swift Sources/Balance.swift Sources/Provider.swift Sources/Credentials.swift Sources/GoogleWebClientKeys.swift Sources/SessionHTTP.swift Sources/UnalignedProvider.swift Sources/YetaProvider.swift Sources/HeimdallmProvider.swift Sources/APIKeyProviderSupport.swift Sources/OpenRouterProvider.swift Sources/DeepSeekProvider.swift Sources/XAIProvider.swift Sources/FALProvider.swift Sources/MoonshotProvider.swift Sources/TogetherProvider.swift Sources/SiliconFlowProvider.swift Sources/GoogleProvider.swift Sources/CrowbotProvider.swift Sources/AppUpdater.swift Sources/Changelog.swift Sources/DesignSystem.swift Sources/CodexBarPacing.swift Sources/SyncChangeLog.swift Sources/AFMSummarizer.swift Sources/ProviderIconExport.swift Tests/Checks.swift -o .cache/checks/APITrackerChecks
.cache/checks/APITrackerChecks
plutil -lint Resources/Info.plist
UI_SOURCES=()
for source in Sources/*.swift; do
    if [[ "$source" != "Sources/Main.swift" ]]; then UI_SOURCES+=("$source"); fi
done
swiftc -sdk "$SDK" -target "arm64-apple-macosx13.0" -parse-as-library -module-cache-path "$PWD/.cache/modules" "${UI_SOURCES[@]}" Tests/UIInteractionChecks.swift -o .cache/checks/UIInteractionChecks
.cache/checks/UIInteractionChecks --diagnostics "$PWD/.cache/checks/interface.json"
