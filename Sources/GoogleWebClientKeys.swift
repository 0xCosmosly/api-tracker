import Foundation

/// Runtime storage and overrides for Google's public web-client identifiers.
///
/// No API-key-shaped literals are committed in this repository. Both keys are
/// discovered at runtime from Google's own signed-in web pages
/// (`console.cloud.google.com` and `aistudio.google.com`), cached in
/// `UserDefaults`, and can also be overridden explicitly via those same keys
/// without rebuilding the app.
enum GoogleWebClientKeys {
    static let cloudConsoleDefaultsKey = "GoogleConsumerKey"
    static let aiStudioDefaultsKey = "GoogleAIStudioKey"

    static func resolvedCloudConsole() -> String {
        UserDefaults.standard.string(forKey: cloudConsoleDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func resolvedAIStudio() -> String {
        UserDefaults.standard.string(forKey: aiStudioDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func saveCloudConsole(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: cloudConsoleDefaultsKey)
    }

    static func saveAIStudio(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: aiStudioDefaultsKey)
    }
}
