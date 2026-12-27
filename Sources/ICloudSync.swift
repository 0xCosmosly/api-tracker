import Foundation
import AppKit

struct ICloudSettings: Codable, Equatable {
    var sortMode: String?
    var mergeIcons: Bool?
    var mergedProvider: String?
    var removedProviders: [String]?
    var scriptableSyncEnabled: Bool?
    var lastModified: Date
    var deviceName: String

    /// Config fields that represent real, cross-device settings. Volatile
    /// view state (`mergedProvider`, `lastModified`, `deviceName`) is excluded
    /// so switching tabs or the passage of time never counts as a change.
    var configFingerprint: String {
        [
            sortMode.map { "sort=\($0)" },
            mergeIcons.map { "merge=\($0)" },
            removedProviders.map { "removed=\($0.sorted().joined(separator: ","))" },
            scriptableSyncEnabled.map { "script=\($0)" }
        ].compactMap { $0 }.sorted().joined(separator: "|")
    }

    init(
        sortMode: String? = nil,
        mergeIcons: Bool? = nil,
        mergedProvider: String? = nil,
        removedProviders: [String]? = nil,
        scriptableSyncEnabled: Bool? = nil,
        lastModified: Date = Date(),
        deviceName: String = Host.current().localizedName ?? "Mac"
    ) {
        self.sortMode = sortMode
        self.mergeIcons = mergeIcons
        self.mergedProvider = mergedProvider
        self.removedProviders = removedProviders
        self.scriptableSyncEnabled = scriptableSyncEnabled
        self.lastModified = lastModified
        self.deviceName = deviceName
    }
}

struct ICloudManifest: Codable, Equatable {
    var version: Int
    var lastModified: Date
    var deviceId: String
    var deviceName: String
    var providerCount: Int
    var appBuildTimestamp: Double?

    init(version: Int = 1, lastModified: Date = Date(), deviceId: String, deviceName: String, providerCount: Int, appBuildTimestamp: Double? = nil) {
        self.version = version
        self.lastModified = lastModified
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.providerCount = providerCount
        self.appBuildTimestamp = appBuildTimestamp
    }
}

public enum CloudSyncPhase: String, Equatable, Codable, Sendable {
    case pulling = "pulling"
    case pushing = "pushing"
    case full = "syncing"
}

public enum CloudSyncState: Equatable, Sendable {
    case unavailable(reason: String)
    case disabled
    case idle(lastSync: Date?)
    case syncing(phase: CloudSyncPhase)
    case failed(error: String, lastSync: Date?)

    public var telemetryName: String {
        switch self {
        case .unavailable: return "unavailable"
        case .disabled: return "disabled"
        case .idle: return "idle"
        case .syncing: return "syncing"
        case .failed: return "failed"
        }
    }

    public var statusBadge: String {
        switch self {
        case .unavailable: return "Unavailable"
        case .disabled: return "Off"
        case .syncing: return "Syncing…"
        case .idle, .failed: return "Active"
        }
    }
}

@MainActor
final class ICloudSync: ObservableObject {
    public enum ICloudAccessKind: String, Sendable {
        case folder = "Folder Access"
        case system = "System iCloud"
        case blocked = "Action Required"
        case unavailable = "iCloud Drive Disabled"
    }

    static let iCloudBookmarkKey = "ICloudFolderBookmark"
    static let iCloudPathKey = "ICloudFolderPath"

    func rememberICloudFolder(_ url: URL) throws {
        let bookmark = try ProfileBookmark.create(url)
        UserDefaults.standard.set(bookmark, forKey: Self.iCloudBookmarkKey)
        UserDefaults.standard.set(url.path, forKey: Self.iCloudPathKey)
        _ = checkAvailability()
        updateStatusMessage()
    }

    func resolvedICloudFolder() -> (url: URL?, accessing: Bool) {
        if let bookmark = UserDefaults.standard.data(forKey: Self.iCloudBookmarkKey) {
            var stale = false
            if let url = try? ProfileBookmark.resolve(bookmark, stale: &stale) {
                let accessing = url.startAccessingSecurityScopedResource()
                return (url, accessing)
            }
        }
        if let path = UserDefaults.standard.string(forKey: Self.iCloudPathKey) {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) {
                return (url, false)
            }
        }
        return (nil, false)
    }

    /// Checks whether `directory` can be used for sync without creating or
    /// modifying anything inside it. Writing a probe file here used to trip
    /// the iCloud folder file monitor, which ran another sync, wrote another
    /// probe, and spun forever at 100% CPU.
    static func directoryIsUsable(_ directory: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: directory.path, isDirectory: &isDir) {
            guard isDir.boolValue, fm.isWritableFile(atPath: directory.path) else { return false }
            return (try? fm.contentsOfDirectory(atPath: directory.path)) != nil
        }
        let parent = directory.deletingLastPathComponent()
        guard fm.fileExists(atPath: parent.path, isDirectory: &isDir), isDir.boolValue,
              fm.isWritableFile(atPath: parent.path) else { return false }
        return (try? fm.contentsOfDirectory(atPath: parent.path)) != nil
    }

    func accessKind() -> ICloudAccessKind {
        if ProcessInfo.processInfo.environment["APITRACKER_ICLOUD_DIR"] != nil {
            return .system
        }
        let (customFolder, accessing) = resolvedICloudFolder()
        if let customFolder {
            defer { if accessing { customFolder.stopAccessingSecurityScopedResource() } }
            let destination = customFolder.lastPathComponent == "API Tracker"
                ? customFolder
                : customFolder.appendingPathComponent("API Tracker", isDirectory: true)
            return Self.directoryIsUsable(destination) ? .folder : .blocked
        }
        if !checkAvailability() {
            return .unavailable
        }
        guard let base = baseDirectoryURL else {
            return .unavailable
        }
        let parent = base.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parent.path) {
            return .unavailable
        }
        return Self.directoryIsUsable(base) ? .system : .blocked
    }

    static let shared = ICloudSync()

    static let enabledKey = "ICloudSyncEnabled"
    static let scriptableEnabledKey = "ICloudSyncScriptableEnabled"
    static let lastSyncKey = "ICloudSyncLastDate"
    static let settingsFingerprintKey = "APITrackerSettingsFingerprint"
    static let lastChangeDateKey = "ICloudSyncLastChangeDate"
    static let lastChangeSummaryKey = "ICloudSyncLastChangeSummary"
    static let lastChangeNarrativeKey = "ICloudSyncLastChangeNarrative"
    static let lastChangeNarrativeSourceKey = "ICloudSyncLastChangeNarrativeSource"
    static let deviceIdKey = "APITrackerDeviceUUID"

    @Published public private(set) var state: CloudSyncState = .disabled
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var isAvailable: Bool = false
    @Published var isEnabled: Bool = false
    @Published var isScriptableSyncEnabled: Bool = true
    @Published private(set) var lastSyncDate: Date? = nil
    @Published private(set) var statusMessage: String = "Disabled"
    @Published private(set) var lastError: String? = nil
    /// Human-readable summary of what the most recent sync moved, for the Sync
    /// card. Empty when the last cycle found nothing to transfer.
    @Published private(set) var lastChangeSummary: [String] = []
    /// Optional on-device-model rephrasing of `lastChangeSummary`. Nil until
    /// the model returns, and nil forever on machines without one — the card
    /// always has the deterministic sentence to fall back on.
    @Published private(set) var lastChangeNarrative: String? = nil
    /// Timestamp of the last sync that carried a major, specific change.
    /// Balance-only refreshes move data silently and do not advance this, so
    /// the card's "Last Synced" section stays stable between real changes.
    @Published private(set) var lastChangeDate: Date? = nil

    public func transition(to newState: CloudSyncState) {
        self.state = newState
        switch newState {
        case .unavailable(let reason):
            self.isAvailable = false
            self.isSyncing = false
            self.statusMessage = reason
        case .disabled:
            self.isSyncing = false
            self.statusMessage = "iCloud Sync is turned off"
        case .idle(let date):
            self.isSyncing = false
            self.lastSyncDate = date
            self.lastError = nil
            if let date {
                self.statusMessage = "Last synced \(relativeTimeString(for: date))"
            } else {
                self.statusMessage = "Ready to sync"
            }
        case .syncing:
            self.isSyncing = true
            self.statusMessage = "Syncing with iCloud…"
        case .failed(let error, let lastDate):
            self.isSyncing = false
            self.lastError = error
            self.lastSyncDate = lastDate
            self.statusMessage = "Sync error: \(error)"
        }
    }

    public var telemetryRepresentation: [String: Any] {
        var dict: [String: Any] = [
            "state": state.telemetryName,
            "isEnabled": isEnabled,
            "isAvailable": isAvailable,
            "isSyncing": isSyncing,
            "statusBadge": statusBadge,
            "statusMessage": statusMessage
        ]
        if let lastSyncDate { dict["lastSync"] = lastSyncDate.timeIntervalSince1970 }
        if let lastError { dict["lastError"] = lastError }
        return dict
    }

    private weak var app: APITrackerApp?
    private var pushDebounceTask: Task<Void, Never>?
    private var monitorSource: DispatchSourceFileSystemObject?
    private var monitorFD: Int32 = -1
    private var codexBarMonitorSource: DispatchSourceFileSystemObject?
    private var codexBarMonitorFD: Int32 = -1
    private var isPerformingSync: Bool = false
    private var lastPushedDate: Date = .distantPast
    private var lastKnownT3Mtimes: [String: Date] = [:]

    var deviceId: String {
        if let id = UserDefaults.standard.string(forKey: Self.deviceIdKey) {
            return id
        }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: Self.deviceIdKey)
        return fresh
    }

    var deviceName: String {
        Host.current().localizedName ?? "Mac"
    }

    var statusBadge: String {
        state.statusBadge
    }

    var baseDirectoryURL: URL? {
        if let custom = ProcessInfo.processInfo.environment["APITRACKER_ICLOUD_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let (customFolder, _) = resolvedICloudFolder()
        if let customFolder {
            let last = customFolder.lastPathComponent
            if last == "API Tracker" {
                return customFolder
            }
            return customFolder.appendingPathComponent("API Tracker", isDirectory: true)
        }
        if let ubiquity = FileManager.default.url(forUbiquityContainerIdentifier: nil) {
            return ubiquity.appendingPathComponent("Documents/API Tracker", isDirectory: true)
        }
        let cloudDocsRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return cloudDocsRoot.appendingPathComponent("API Tracker", isDirectory: true)
    }

    var balancesURL: URL? {
        baseDirectoryURL?.appendingPathComponent("balances.json")
    }

    var settingsURL: URL? {
        baseDirectoryURL?.appendingPathComponent("settings.json")
    }

    var manifestURL: URL? {
        baseDirectoryURL?.appendingPathComponent("manifest.json")
    }

    var vaultDirectoryURL: URL? {
        baseDirectoryURL?.appendingPathComponent("vault", isDirectory: true)
    }

    var scriptableDocumentsDirectoryURL: URL? {
        if let custom = ProcessInfo.processInfo.environment["APITRACKER_SCRIPTABLE_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let scriptableDocs = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/iCloud~dk~simonbs~Scriptable/Documents", isDirectory: true)
        return FileManager.default.fileExists(atPath: scriptableDocs.path) ? scriptableDocs : nil
    }

    var scriptableSnapshotURL: URL? {
        if let custom = ProcessInfo.processInfo.environment["APITRACKER_SCRIPTABLE_FILE"], !custom.isEmpty {
            return URL(fileURLWithPath: custom)
        }
        if let dir = scriptableDocumentsDirectoryURL {
            return dir.appendingPathComponent("api_tracker_snapshot.json")
        }
        return nil
    }

    var scriptableScriptURL: URL? {
        if let dir = scriptableDocumentsDirectoryURL {
            return dir.appendingPathComponent("API Tracker.js")
        }
        return nil
    }

    init() {
        self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        if UserDefaults.standard.object(forKey: Self.scriptableEnabledKey) == nil {
            self.isScriptableSyncEnabled = true
        } else {
            self.isScriptableSyncEnabled = UserDefaults.standard.bool(forKey: Self.scriptableEnabledKey)
        }
        if let ts = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date {
            self.lastSyncDate = ts
        }
        self.lastChangeDate = UserDefaults.standard.object(forKey: Self.lastChangeDateKey) as? Date
        let savedSummary = (UserDefaults.standard.stringArray(forKey: Self.lastChangeSummaryKey) ?? [])
            .filter { SyncChangeLog.isMajor($0) }
        self.lastChangeSummary = savedSummary
        if let narrative = UserDefaults.standard.string(forKey: Self.lastChangeNarrativeKey) {
            let source = UserDefaults.standard.string(forKey: Self.lastChangeNarrativeSourceKey) ?? ""
            if SyncChangeLog.isValidNarrative(narrative, source: source) && !savedSummary.isEmpty {
                self.lastChangeNarrative = narrative
            } else {
                UserDefaults.standard.removeObject(forKey: Self.lastChangeNarrativeKey)
                self.lastChangeNarrative = nil
            }
        }
        _ = checkAvailability()
        updateStatusMessage()
    }

    /// Loopback HTTP copy of the widget snapshot (off unless configured).
    lazy var widgetFeed = WidgetFeed { [weak self] in
        guard let self else { return [] }
        return [self.scriptableSnapshotURL, self.baseDirectoryURL?.appendingPathComponent("api_tracker_snapshot.json")].compactMap { $0 }
    }

    func attach(app: APITrackerApp) {
        self.app = app
        _ = checkAvailability()
        widgetFeed.start()
        if isEnabled {
            startMonitoring()
            Task { await syncNow() }
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled {
            _ = checkAvailability()
            startMonitoring()
            Task { await syncNow() }
        } else {
            stopMonitoring()
            updateStatusMessage()
        }
    }

    func recordLocalSettingsEdit() {
        UserDefaults.standard.set(Date(), forKey: "APITrackerSettingsModified")
    }

    func setScriptableSyncEnabled(_ enabled: Bool) {
        guard isScriptableSyncEnabled != enabled else { return }
        isScriptableSyncEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.scriptableEnabledKey)
        recordLocalSettingsEdit()
        if enabled && isEnabled {
            installScriptableTemplateIfNeeded()
            Task { @MainActor [weak self] in
                _ = await self?.pushLocalState()
            }
        }
    }

    /// The snapshot carries per-minute timestamps, so a plain byte compare
    /// rewrote it every sync pass. Each rewrite makes iCloud on the phone
    /// replace its copy, and a background widget that reads mid-replace gets
    /// nothing. Rewrite only when the shown data changes, or every 10 minutes
    /// so other Macs still see this one as recent.
    static func scriptableSnapshotNeedsWrite(existing: Data?, new: Data) -> Bool {
        guard let existing, existing != new else { return existing == nil }
        guard let old = try? JSONSerialization.jsonObject(with: existing) as? [String: Any],
              let fresh = try? JSONSerialization.jsonObject(with: new) as? [String: Any] else { return true }
        func stripped(_ snap: [String: Any]) -> [String: Any] {
            var s = snap
            s.removeValue(forKey: "balancesUpdatedAt")
            if var cb = s["codexbar"] as? [String: Any] {
                cb.removeValue(forKey: "writtenAt")
                cb.removeValue(forKey: "userActiveAt")
                s["codexbar"] = cb
            }
            return s
        }
        if !NSDictionary(dictionary: stripped(old)).isEqual(to: stripped(fresh)) { return true }
        let oldWritten = (old["codexbar"] as? [String: Any])?["writtenAt"] as? Double ?? 0
        let newWritten = (fresh["codexbar"] as? [String: Any])?["writtenAt"] as? Double ?? 0
        return newWritten - oldWritten >= 10 * 60
    }

    func installScriptableTemplateIfNeeded() {
        guard let dir = scriptableDocumentsDirectoryURL else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scriptPath = dir.appendingPathComponent("API Tracker.js")
        let existing = try? String(contentsOf: scriptPath, encoding: .utf8)
        let template = ScriptableWidgetTemplate.scriptSource(
            feedURL: WidgetFeed.publicURL,
            publicFeedURL: WidgetFeed.publicFeedURL
        )
        // Refresh whenever the installed copy diverges from the embedded
        // template, so JS fixes reach devices that already have the script.
        // User edits to the Scriptable copy are overwritten; the template is
        // app-owned and regenerated on every install.
        //
        // The write is in place (no temp-file rename): Scriptable registers
        // widgets by file presence, and an atomic rename in the iCloud-synced
        // Documents directory transiently removes the destination while iCloud
        // propagates the change — Scriptable intermittently lost track of the
        // script. An in-place write keeps the file present at all times; a
        // concurrent reader can hit a partial write, but the widget's loader
        // falls back to the iCloud Drive copy in that case.
        if existing != template {
            try? template.write(to: scriptPath, atomically: false, encoding: .utf8)
        }
    }

    func readCodexBarSnapshot() -> [String: Any]? {
        let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.steipete.codexbar").isEmpty
        guard isRunning else { return nil }

        let home = FileManager.default.homeDirectoryForCurrentUser
        let engineStateURL = home.appendingPathComponent("Library/Application Support/com.steipete.codexbar/sync/engine-state.json")
        guard FileManager.default.fileExists(atPath: engineStateURL.path),
              let data = try? Data(contentsOf: engineStateURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fleet = json["fleetSnapshots"] as? [String: [String: Any]] else {
            return nil
        }

        CFPreferencesAppSynchronize("com.steipete.codexbar" as CFString)
        let selectedProvider = (CFPreferencesCopyAppValue("selectedMenuProvider" as CFString, "com.steipete.codexbar" as CFString) as? String) ?? "antigravity"
        let showUsed = (CFPreferencesCopyAppValue("usageBarsShowUsed" as CFString, "com.steipete.codexbar" as CFString) as? Bool) ?? false
        let metricPrefs = CFPreferencesCopyAppValue("menuBarMetricPreferences" as CFString, "com.steipete.codexbar" as CFString) as? [String: Any]

        let providerLabels = Self.codexBarProviderDisplayLabels(fleet: fleet)
        let enabledProviders = Self.codexBarEnabledProviderIDs()
        let isProviderEnabled: (String) -> Bool = { provider in
            guard let enabledProviders else { return true }
            return enabledProviders.contains(provider.lowercased())
        }
        var candidate: [String: Any]? = nil
        var candidateFetched: Double = 0

        for (_, snap) in fleet {
            guard let provider = snap["provider"] as? String, isProviderEnabled(provider) else { continue }
            let fetched = snap["fetchedAt"] as? Double ?? 0
            if provider.lowercased() == selectedProvider.lowercased() {
                if fetched >= candidateFetched {
                    candidate = snap
                    candidateFetched = fetched
                }
            }
        }

        if candidate == nil {
            for (_, snap) in fleet {
                guard let provider = snap["provider"] as? String, isProviderEnabled(provider) else { continue }
                let fetched = snap["fetchedAt"] as? Double ?? 0
                if fetched >= candidateFetched {
                    candidate = snap
                    candidateFetched = fetched
                }
            }
        }

        guard let snap = candidate else { return nil }

        let providerID = (snap["provider"] as? String ?? selectedProvider).lowercased()
        let usage = snap["usage"] as? [String: Any] ?? [:]
        let extraWindows = usage["extraRateWindows"] as? [[String: Any]] ?? []

        // Mirror the metric CodexBar's menu bar actually shows for this
        // provider. CodexBar defaults store a per-provider preference
        // (`menuBarMetricPreferences`, e.g. mistral = monthlyPlan); without it
        // the provider's `primary` window is shown. For Mistral the primary
        // window is the $15 usage limit, so a widget that ignores the
        // preference would show an "empty" 0% gauge while the menu bar shows
        // the Monthly Plan (Vibe) usage the user selected.
        let metricPref = metricPrefs?[providerID] as? String
        var displayWindow = usage["primary"] as? [String: Any]
        if metricPref == "monthlyPlan" {
            if let monthly = extraWindows.first(where: { ($0["id"] as? String)?.contains("monthly-plan") == true }),
               let win = monthly["window"] as? [String: Any] {
                displayWindow = win
            }
        }

        let usedPercent = displayWindow?["usedPercent"] as? Double ?? 0.0
        let remainingPercent = max(0.0, min(100.0, 100.0 - usedPercent))
        let displayPercent = Int(round(showUsed ? usedPercent : remainingPercent))
        let resetDesc = displayWindow?["resetDescription"] as? String

        var subDetails = [String]()
        for w in extraWindows {
            let title = w["title"] as? String ?? ""
            if let win = w["window"] as? [String: Any],
               let pct = win["usedPercent"] as? Double {
                let displayPct = Int(round(showUsed ? pct : max(0.0, 100.0 - pct)))
                subDetails.append("\(title): \(displayPct)%")
            }
        }

        // Token pacing, mirroring API Tracker's own cards: tokens per day plus a
        // spend-based runway. Dollar summaries are unreliable across CodexBar
        // providers (not all models publish pricing), so the widget prefers
        // this pacing line over the dollar reset description when available.
        let pacing = CodexBarPacing.pacing(usage: usage, displayWindow: displayWindow)

        let (displayName, badge) = codexbarProviderMeta(
            for: providerID,
            displayLabel: providerLabels[providerID]
        )

        var dict: [String: Any] = [
            "provider": providerID,
            "name": displayName,
            "badge": badge,
            "usedPercent": (usedPercent * 10).rounded() / 10,
            "remainingPercent": (remainingPercent * 10).rounded() / 10,
            "displayPercent": displayPercent,
            "displayMode": showUsed ? "used" : "remaining",
            "updatedAt": candidateFetched
        ]
        if let pacing {
            dict["pacing"] = pacing
        } else if let resetDesc = resetDesc, !resetDesc.isEmpty {
            dict["resetDescription"] = resetDesc
        }
        if !subDetails.isEmpty {
            dict["subDetails"] = subDetails.joined(separator: " · ")
        }
        if let iconB64 = renderIconBase64(for: providerID, codexBar: true) {
            dict["iconBase64"] = iconB64
        }
        return dict
    }

    /// Every provider CodexBar tracks, each with all of its limits, for the
    /// widget's per-provider rows. CodexBar syncs every Mac's readings into
    /// `fleetSnapshots`, so the newest reading per provider wins, whichever Mac
    /// took it. Readings older than 7 days are dropped.
    func readCodexBarProviders(now: Date = Date()) -> [[String: Any]]? {
        let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.steipete.codexbar").isEmpty
        guard isRunning else { return nil }
        let engineStateURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.steipete.codexbar/sync/engine-state.json")
        guard let data = try? Data(contentsOf: engineStateURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fleet = json["fleetSnapshots"] as? [String: [String: Any]] else { return nil }
        CFPreferencesAppSynchronize("com.steipete.codexbar" as CFString)
        let showUsed = (CFPreferencesCopyAppValue("usageBarsShowUsed" as CFString, "com.steipete.codexbar" as CFString) as? Bool) ?? false
        let enabledProviders = Self.codexBarEnabledProviderIDs()
        return Self.codexBarProviderEntries(
            fleet: fleet,
            showUsed: showUsed,
            now: now.timeIntervalSinceReferenceDate,
            enabledProviders: enabledProviders
        ) { id in
            self.renderIconBase64(for: id, codexBar: true)
        }
    }

    /// CodexBar keeps disabled providers' old fleet snapshots around so
    /// re-enabling one restores history, but the widget must only show
    /// providers currently enabled in CodexBar's config. Supports both the
    /// current `~/.config/codexbar/config.json` and the older `~/.codexbar/`
    /// location; returns nil when no readable config exists.
    static func codexBarEnabledProviderIDs(configURLs: [URL]? = nil) -> Set<String>? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let urls = configURLs ?? [
            home.appendingPathComponent(".config/codexbar/config.json"),
            home.appendingPathComponent(".codexbar/config.json")
        ]
        var best: (modified: Date, ids: Set<String>)?
        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let providers = object["providers"] as? [[String: Any]] else { continue }
            var ids = Set<String>()
            for provider in providers {
                guard let id = (provider["id"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased(), !id.isEmpty else { continue }
                if (provider["enabled"] as? Bool) == true { ids.insert(id) }
            }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            if best == nil || modified > best!.modified {
                best = (modified, ids)
            }
        }
        return best?.ids
    }

    /// Pure transform behind `readCodexBarProviders`, kept separate for tests.
    static func codexBarProviderEntries(fleet: [String: [String: Any]], showUsed: Bool, now: Double,
                                        enabledProviders: Set<String>? = nil,
                                        icon: (String) -> String? = { _ in nil }) -> [[String: Any]] {
        var latest: [String: [String: Any]] = [:]
        for (_, snap) in fleet {
            guard let provider = (snap["provider"] as? String)?.lowercased(), !provider.isEmpty else { continue }
            if let enabledProviders, !enabledProviders.contains(provider) { continue }
            let fetched = snap["fetchedAt"] as? Double ?? 0
            guard now - fetched < 7 * 86_400 else { continue }
            if fetched >= (latest[provider]?["fetchedAt"] as? Double ?? -1) { latest[provider] = snap }
        }
        func windowLabel(_ window: [String: Any], fallback: String) -> String {
            switch Int((window["windowMinutes"] as? NSNumber)?.doubleValue ?? 0) {
            case 300: return "5h"
            case 1440: return "Day"
            case 10080: return "Week"
            case 43200, 44640, 40320: return "Month"
            default: return fallback
            }
        }
        func shortTitle(_ title: String) -> String {
            // Quotas read by their window alone, whichever model they name:
            // "Gemini 5-hour" is "5h", "Gemini weekly" is "Week".
            let lower = title.lowercased()
            if lower.hasSuffix("5-hour") { return "5h" }
            if lower.hasSuffix("weekly") || lower.hasSuffix("week") { return "Week" }
            if lower.hasSuffix("monthly") || lower.hasSuffix("month") { return "Month" }
            return title.replacingOccurrences(of: "5-hour", with: "5h")
                .replacingOccurrences(of: "weekly", with: "week")
                .replacingOccurrences(of: "Weekly", with: "Week")
                .replacingOccurrences(of: "monthly", with: "month")
                .replacingOccurrences(of: "Monthly", with: "Month")
        }
        func windowSortMinutes(_ minutes: Int, label: String) -> Int {
            if minutes > 0 { return minutes }
            switch label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "5h": return 300
            case "day": return 1440
            case "week": return 10080
            case "month": return 43200
            default: return Int.max
            }
        }
        let order = ["claude", "codex", "antigravity", "cursor", "copilot", "mistral"]
        let providerLabels = Self.codexBarProviderDisplayLabels(fleet: fleet)
        var entries: [[String: Any]] = []
        for provider in latest.keys.sorted(by: { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }) {
            guard let snap = latest[provider] else { continue }
            let usage = snap["usage"] as? [String: Any] ?? [:]
            var limits: [(sortKey: Int, order: Int, payload: [String: Any])] = []
            var keys: [String] = []
            // `replacesLabel`: a named extra window that repeats a generic one
            // (Antigravity's primary is its tightest quota) is merged into it,
            // keeping the more descriptive name.
            func add(_ window: [String: Any]?, label: String, replacesLabel: Bool = false) {
                guard let window, let used = window["usedPercent"] as? Double else { return }
                let minutes = Int((window["windowMinutes"] as? NSNumber)?.doubleValue ?? 0)
                let key = "\(minutes)|\((window["resetsAt"] as? NSNumber)?.doubleValue ?? 0)|\(used)"
                if let existing = keys.firstIndex(of: key) {
                    if replacesLabel {
                        limits[existing].payload["label"] = label
                        limits[existing].sortKey = windowSortMinutes(minutes, label: label)
                    }
                    return
                }
                var limit: [String: Any] = [
                    "label": label,
                    "usedPercent": (used * 10).rounded() / 10,
                    "remainingPercent": (max(0, min(100, 100 - used)) * 10).rounded() / 10
                ]
                if let resetsAt = (window["resetsAt"] as? NSNumber)?.doubleValue, resetsAt > 0 { limit["resetsAt"] = resetsAt }
                if let reset = window["resetDescription"] as? String, !reset.isEmpty { limit["resetDescription"] = reset }
                keys.append(key)
                limits.append((sortKey: windowSortMinutes(minutes, label: label), order: limits.count, payload: limit))
            }
            for (slot, fallback) in [("primary", "Limit"), ("secondary", "Limit 2"), ("tertiary", "Limit 3")] {
                if let window = usage[slot] as? [String: Any] { add(window, label: windowLabel(window, fallback: fallback)) }
            }
            for extra in usage["extraRateWindows"] as? [[String: Any]] ?? [] {
                add(extra["window"] as? [String: Any], label: shortTitle(extra["title"] as? String ?? "Limit"), replacesLabel: true)
            }
            guard !limits.isEmpty else { continue }
            // Keep all subscriptions in ascending window order (5h · Day · Week · Month),
            // matching OpenCode Go even when a provider puts its tightest window in `primary`.
            let orderedLimits = limits
                .sorted { ($0.sortKey, $0.order) < ($1.sortKey, $1.order) }
                .map(\.payload)
            let meta = Self.codexBarProviderMeta(
                for: provider,
                displayLabel: providerLabels[provider]
            )
            var entry: [String: Any] = [
                "provider": provider,
                "name": meta.0,
                "badge": meta.1,
                "displayMode": showUsed ? "used" : "remaining",
                "limits": orderedLimits,
                "updatedAt": snap["fetchedAt"] as? Double ?? 0
            ]
            if let iconB64 = icon(provider) { entry["iconBase64"] = iconB64 }
            entries.append(entry)
        }
        return entries
    }

    /// Maps provider IDs to CodexBar's provider title. Fleet snapshots carry
    /// one entry per account: the default account's `displayLabel` is the
    /// provider name ("OpenCode Go"), while other accounts carry an email or
    /// account label. Prefer default-account labels and ignore account-like
    /// values so the widget never replaces a provider title with an email.
    static func codexBarProviderDisplayLabels(fleet: [String: [String: Any]]) -> [String: String] {
        var labels: [String: String] = [:]
        for (_, snap) in fleet {
            guard let provider = (snap["provider"] as? String)?.lowercased(), !provider.isEmpty,
                  let raw = snap["displayLabel"] as? String else { continue }
            let label = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, !label.contains("@") else { continue }
            let isDefault = (snap["accountKey"] as? String) == "default"
            if isDefault || labels[provider] == nil {
                labels[provider] = label
            }
        }
        return labels
    }

    /// CodexBar exports its own provider title in each fleet snapshot
    /// (`displayLabel`, e.g. "OpenCode Go"). Prefer that so providers added by
    /// future CodexBar releases show up with their real name without a
    /// API Tracker update; the switch is only a fallback for old snapshots.
    static func codexBarProviderMeta(for id: String, displayLabel: String? = nil) -> (String, String) {
        let lowerID = id.lowercased()
        let trimmed = displayLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = trimmed.contains("@") ? "" : trimmed
        let name: String
        if !label.isEmpty {
            name = label
        } else {
            switch lowerID {
            case "antigravity": name = "Antigravity"
            case "codex": name = "Codex"
            case "cursor": name = "Cursor"
            case "copilot": name = "GitHub Copilot"
            case "mistral": name = "Mistral"
            case "claude": name = "Claude"
            case "opencodego": name = "OpenCode Go"
            default: name = lowerID.capitalized
            }
        }
        let badge: String
        switch lowerID {
        case "antigravity": badge = "🌌"
        case "codex": badge = "✳️"
        case "cursor": badge = "⚡️"
        case "copilot": badge = "🐙"
        case "mistral": badge = "🌪️"
        case "claude": badge = "🧡"
        default: badge = "🤖"
        }
        return (name, badge)
    }

    private func codexbarProviderMeta(for id: String, displayLabel: String? = nil) -> (String, String) {
        Self.codexBarProviderMeta(for: id, displayLabel: displayLabel)
    }

    func renderIconBase64(for provider: String, codexBar: Bool = false) -> String? {
        var baseImage: NSImage? = nil
        if codexBar {
            let svgURL = URL(fileURLWithPath: "/Applications/CodexBar.app/Contents/Resources/ProviderIcon-\(provider).svg")
            if let data = try? Data(contentsOf: svgURL) {
                baseImage = NSImage(data: data)
            }
        }
        if baseImage == nil {
            baseImage = ProviderIcon.image(provider)
        }
        guard let image = baseImage else { return nil }

        let targetSize: CGFloat = 36
        let size = NSSize(width: targetSize, height: targetSize)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(targetSize),
            pixelsHigh: Int(targetSize),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        bitmap.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(origin: .zero, size: size))

        let pad: CGFloat = 3
        let drawRect = CGRect(x: pad, y: pad, width: targetSize - pad * 2, height: targetSize - pad * 2)
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)

        context.cgContext.setBlendMode(.sourceIn)
        context.cgContext.setFillColor(NSColor.white.cgColor)
        context.cgContext.fill(CGRect(origin: .zero, size: size))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = bitmap.representation(using: .png, properties: [:]) else { return nil }
        return pngData.base64EncodedString()
    }

    /// Decide the CodexBar provider rows written into the widget snapshot.
    /// A non-nil `current` is authoritative even when empty: disabling every
    /// CodexBar provider must clear the widget instead of reviving stale rows.
    /// Only a missing current reading (for example, CodexBar not running) may
    /// reuse previous rows for up to six hours.
    static func codexBarWidgetProviders(current: [[String: Any]]?, previous: [[String: Any]]?,
                                        now: Double, isEnabled: ([String: Any]) -> Bool) -> [[String: Any]] {
        if let current { return current }
        if let previous,
           let newest = previous.compactMap({ $0["updatedAt"] as? Double }).max(),
           now - newest < 6 * 3600 {
            return previous.filter(isEnabled)
        }
        return []
    }

    func generateScriptablePayload(balances: [Balance], activeBalances: [Balance] = [], existingSnapshot: Data? = nil) -> Data? {
        var payload: [String: Any] = [:]
        var serializedBalances: [[String: Any]] = []
        for b in balances {
            var item: [String: Any] = [
                "id": b.id,
                "name": b.name,
                "baseline": b.baseline,
                "remaining": b.remaining,
                "live": b.live,
                "account": b.account
            ]
            if let r = b.runwayDays {
                item["runwayDays"] = r
                if let h = b.runwayHours { item["runwayHours"] = h }
            } else if b.id == "overview",
                      let earliest = activeBalances
                        .filter({ $0.runwayDays != nil })
                        .min(by: { ($0.runwayHours ?? Double($0.runwayDays!) * 24) < ($1.runwayHours ?? Double($1.runwayDays!) * 24) }) {
                // The aggregate has no pacing of its own; show when the first
                // provider is projected to run out.
                item["runwayDays"] = earliest.runwayDays
                if let h = earliest.runwayHours { item["runwayHours"] = h }
            }
            if let t = b.tokensPerDay {
                item["tokensPerDay"] = t
            }
            if let iconB64 = renderIconBase64(for: b.id, codexBar: false) {
                item["iconBase64"] = iconB64
            }
            serializedBalances.append(item)
        }
        let now = Date().timeIntervalSinceReferenceDate
        let oldPayload = existingSnapshot
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let oldCodexBar = oldPayload?["codexbar"] as? [String: Any]

        // An empty list (balances not loaded yet, a sync merge in flight, or
        // another Mac mid-update) would blank the widget's API Tracker row.
        // Keep the previous non-empty list for up to 6 hours instead.
        if serializedBalances.isEmpty,
           let oldBalances = oldPayload?["balances"] as? [[String: Any]], !oldBalances.isEmpty,
           let oldAt = oldPayload?["balancesUpdatedAt"] as? Double, now - oldAt < 6 * 3600 {
            payload["balances"] = oldBalances
            payload["balancesUpdatedAt"] = oldAt
        } else {
            payload["balances"] = serializedBalances
            if !serializedBalances.isEmpty {
                payload["balancesUpdatedAt"] = (now / 60).rounded(.down) * 60
            }
        }

        let enabledCodexBarProviders = Self.codexBarEnabledProviderIDs()
        let isCodexBarProviderEnabled: ([String: Any]) -> Bool = { entry in
            guard let enabledCodexBarProviders else { return true }
            guard let provider = entry["provider"] as? String else { return false }
            return enabledCodexBarProviders.contains(provider.lowercased())
        }

        // Every enabled CodexBar provider with each of its limits, for per-provider rows.
        // Always write an array (even empty) so the widget can distinguish an
        // authoritative "no enabled providers" from an older snapshot that simply
        // predates this field.
        payload["codexbarProviders"] = Self.codexBarWidgetProviders(
            current: readCodexBarProviders(),
            previous: oldPayload?["codexbarProviders"] as? [[String: Any]],
            now: now,
            isEnabled: isCodexBarProviderEnabled
        )

        if var codexbar = readCodexBarSnapshot() {
            // Several Macs can run CodexBar with different menu bar providers and
            // all write this one iCloud-synced snapshot. Mirror the Mac the user
            // is actually using: tag each entry with its device and the time of
            // that Mac's last keyboard/mouse input, and yield to another Mac's
            // recent entry when that Mac was used more recently than this one.
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            let userActiveAt = ((now - idle) / 60).rounded(.down) * 60
            codexbar["sourceDevice"] = deviceId
            codexbar["userActiveAt"] = userActiveAt
            codexbar["writtenAt"] = (now / 60).rounded(.down) * 60
            if let old = oldCodexBar,
               isCodexBarProviderEnabled(old),
               let oldDevice = old["sourceDevice"] as? String, oldDevice != deviceId,
               let oldActiveAt = old["userActiveAt"] as? Double, oldActiveAt > userActiveAt,
               let oldWrittenAt = old["writtenAt"] as? Double, now - oldWrittenAt < 15 * 60 {
                payload["codexbar"] = old
            } else {
                payload["codexbar"] = codexbar
            }
        } else if let old = oldCodexBar,
                  isCodexBarProviderEnabled(old),
                  let updatedAt = old["updatedAt"] as? Double,
                  // updatedAt is seconds since the Apple reference date. Keep the last
                  // good CodexBar entry (possibly written by another Mac, or while
                  // CodexBar was restarting) instead of making the widget row vanish.
                  now - updatedAt < 6 * 3600 {
            payload["codexbar"] = old
        }

        // Where the widget can fetch fresh data over the network. Read from
        // the snapshot on the phone and remembered there.
        if let feedURL = WidgetFeed.publicURL {
            payload["feedURL"] = feedURL
        } else if let oldFeed = oldPayload?["feedURL"] as? String {
            payload["feedURL"] = oldFeed
        }

        return try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }

    func checkAvailability() -> Bool {
        if ProcessInfo.processInfo.environment["APITRACKER_ICLOUD_DIR"] != nil {
            isAvailable = true
            return true
        }
        let (customFolder, accessing) = resolvedICloudFolder()
        defer { if accessing { customFolder?.stopAccessingSecurityScopedResource() } }
        if let customFolder {
            let destination = customFolder.lastPathComponent == "API Tracker"
                ? customFolder
                : customFolder.appendingPathComponent("API Tracker", isDirectory: true)
            let usable = Self.directoryIsUsable(destination)
            isAvailable = usable
            return usable
        }
        if FileManager.default.url(forUbiquityContainerIdentifier: nil) != nil {
            isAvailable = true
            return true
        }
        let cloudDocsRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        let available = FileManager.default.fileExists(atPath: cloudDocsRoot.path)
        isAvailable = available
        return available
    }

    func updateStatusMessage() {
        if !isAvailable {
            transition(to: .unavailable(reason: "iCloud Drive is not available on this Mac"))
        } else if !isEnabled {
            transition(to: .disabled)
        } else if isPerformingSync {
            transition(to: .syncing(phase: .full))
        } else if let date = lastSyncDate {
            transition(to: .idle(lastSync: date))
        } else {
            transition(to: .idle(lastSync: nil))
        }
    }

    func schedulePush() {
        guard isEnabled, !isPerformingSync else { return }
        pushDebounceTask?.cancel()
        pushDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            guard let self = self, self.isEnabled, !self.isPerformingSync else { return }
            self.isPerformingSync = true
            self.transition(to: .syncing(phase: .pushing))
            defer {
                self.isPerformingSync = false
                self.updateStatusMessage()
            }
            await self.pushLocalState()
        }
    }

    func syncNow() async {
        guard !isPerformingSync else { return }
        isPerformingSync = true
        transition(to: .syncing(phase: .full))
        defer {
            isPerformingSync = false
            updateStatusMessage()
        }

        guard checkAvailability() else {
            transition(to: .unavailable(reason: "iCloud Drive is not available on this Mac"))
            return
        }

        _ = await pullAndMerge()
        _ = await pushLocalState()
        // pushLocalState owns both timestamps now. A no-op cycle changes
        // nothing; a routine balance tick advances only the status badge.
    }

    @discardableResult
    func pullAndMerge() async -> Bool {
        guard let base = baseDirectoryURL, let app = app else { return false }
        guard checkAvailability() else { return false }
        guard FileManager.default.fileExists(atPath: base.path) else { return false }

        var didChangeLocally = false

        // 0. Check for remote build update push
        if let manifestURL = manifestURL,
           let data = try? Data(contentsOf: manifestURL),
           let remoteManifest = try? JSONDecoder().decode(ICloudManifest.self, from: data),
           remoteManifest.deviceId != self.deviceId,
           let remoteBuild = remoteManifest.appBuildTimestamp {
            let lastInstall = (UserDefaults.standard.object(forKey: "APITrackerLastUpdateInstallTime") as? Date) ?? .distantPast
            let localTS = max(AppUpdater.localBuildDate.timeIntervalSince1970, lastInstall.timeIntervalSince1970)
            if remoteBuild > localTS + 60 {
                Task { @MainActor in
                    await AppUpdater.shared.checkForUpdates(manual: false, forceSilentInstall: true)
                }
            }
        }

        // 1. Pull settings
        if let settingsURL = settingsURL,
           let data = try? Data(contentsOf: settingsURL),
           let remoteSettings = try? JSONDecoder().decode(ICloudSettings.self, from: data) {

            let localSettingsTS = (UserDefaults.standard.object(forKey: "APITrackerSettingsModified") as? Date) ?? .distantPast
            if remoteSettings.lastModified > localSettingsTS {
                if let remoteRemoved = remoteSettings.removedProviders {
                    let localRemoved = UserDefaults.standard.stringArray(forKey: "RemovedProviders") ?? []
                    let activeIDs = Set(app.balances.map(\.id))
                    let combined = Array(Set(localRemoved).union(remoteRemoved)).filter { !activeIDs.contains($0) }
                    if combined.sorted() != localRemoved.sorted() {
                        UserDefaults.standard.set(combined, forKey: "RemovedProviders")
                    }
                }
                if let modeStr = remoteSettings.sortMode, let mode = ProviderSortMode(rawValue: modeStr), mode != app.sortMode {
                    app.sortMode = mode
                    UserDefaults.standard.set(mode.rawValue, forKey: "ProviderSortMode")
                    didChangeLocally = true
                }
                if let merge = remoteSettings.mergeIcons, merge != app.mergeIcons {
                    app.mergeIcons = merge
                    UserDefaults.standard.set(merge, forKey: "MergeProviderIcons")
                    app.configureStatusItems()
                    didChangeLocally = true
                }
                if let merged = remoteSettings.mergedProvider, merged != app.mergedProvider {
                    app.mergedProvider = merged
                    UserDefaults.standard.set(merged, forKey: "MergedProvider")
                    didChangeLocally = true
                }
                if let remoteScriptable = remoteSettings.scriptableSyncEnabled, remoteScriptable != isScriptableSyncEnabled {
                    isScriptableSyncEnabled = remoteScriptable
                    UserDefaults.standard.set(remoteScriptable, forKey: Self.scriptableEnabledKey)
                    didChangeLocally = true
                }
                UserDefaults.standard.set(remoteSettings.lastModified, forKey: "APITrackerSettingsModified")
                UserDefaults.standard.set(remoteSettings.configFingerprint, forKey: Self.settingsFingerprintKey)
            }
        }

        // 2. Pull balances
        if let balancesURL = balancesURL,
           let data = try? Data(contentsOf: balancesURL),
           let remoteBalances = try? JSONDecoder().decode([Balance].self, from: data) {

            var current = app.balances
            let removedSet = Set(UserDefaults.standard.stringArray(forKey: "RemovedProviders") ?? [])

            for remote in remoteBalances {
                if let localIdx = current.firstIndex(where: { $0.id == remote.id }) {
                    // A prepaid balance reference cannot be thousands of times the
                    // remaining balance. An early Unaligned build stored its
                    // micro-dollar balance as the reference, and re-adopting that
                    // from the cloud would undo the local repair on every pull.
                    let implausibleUnaligned = remote.id == "unaligned" && remote.baseline > 1_000 && remote.remaining < 1_000
                        && remote.baseline > remote.remaining * 1_000
                    // An earlier build or an un-updated client spuriously inflated Heimdallm's
                    // baseline to $10.00+ on credit hold releases. If a remote sync pushes an
                    // inflated baseline while remaining is <= $5.00, reject it.
                    let implausibleHeimdallm = remote.id == "heimdallm" && (
                        remote.baseline >= 10.0 && remote.remaining <= 5.0
                    )
                    let implausibleBaseline = implausibleUnaligned || implausibleHeimdallm
                    // The remembered cycle total travels with the balance. A
                    // remote cycleBaseline means the remote device saw the
                    // deposit while it was still inside the ledger window —
                    // adopt it regardless of snapshot age, but never let a
                    // remote without one erase a local memory.
                    if let remoteCycle = remote.cycleBaseline, remoteCycle > 0,
                       current[localIdx].cycleBaseline != remoteCycle {
                        current[localIdx].cycleBaseline = remoteCycle
                        current[localIdx].baseline = max(remoteCycle, current[localIdx].remaining)
                        didChangeLocally = true
                    }
                    // Baselines encode the current top-up cycle. A remote copy is
                    // only advisory: adopt it when local is uninitialised, or when
                    // the remote snapshot is strictly newer AND still consistent
                    // with the local snapshot it would replace (same cycle). A
                    // newer remote balance alone must never rewrite the baseline,
                    // and an older or same-cycle remote must never clobber a
                    // fresher local baseline — that is exactly how a stale device
                    // pinned a previous cycle's total over a fresh top-up.
                    if remote.baseline > 0 && remote.baseline != current[localIdx].baseline && !implausibleBaseline {
                        let localUninitialised = current[localIdx].baseline <= 0
                        let remoteNewer = remote.updated > current[localIdx].updated
                        // Same-cycle consistency: the remote baseline must still
                        // cover the local remaining (a previous cycle's smaller
                        // total would not) and represent a real top-up change
                        // (at least a minimum deposit delta), not float noise.
                        let sameCycle = remote.baseline >= current[localIdx].remaining
                            && abs(remote.baseline - current[localIdx].baseline) >= 3.0
                        if localUninitialised || (remoteNewer && sameCycle) {
                            current[localIdx].baseline = max(remote.baseline, current[localIdx].remaining)
                            didChangeLocally = true
                        }
                    }
                    if let remoteDisabled = remote.disabled {
                        if current[localIdx].disabled != remoteDisabled {
                            current[localIdx].disabled = remoteDisabled
                            didChangeLocally = true
                        }
                    } else if remote.live || remote.remaining > 0 {
                        if current[localIdx].disabled == true {
                            current[localIdx].disabled = false
                            didChangeLocally = true
                        }
                    }
                    if remote.dynamicEndpoint != nil {
                        if current[localIdx].dynamicEndpoint != remote.dynamicEndpoint ||
                           current[localIdx].dynamicJsonPath != remote.dynamicJsonPath ||
                           current[localIdx].dynamicCookieDomain != remote.dynamicCookieDomain {
                            current[localIdx].dynamicEndpoint = remote.dynamicEndpoint
                            current[localIdx].dynamicJsonPath = remote.dynamicJsonPath
                            current[localIdx].dynamicCookieDomain = remote.dynamicCookieDomain
                            didChangeLocally = true
                        }
                    }
                    if let auth = remote.dynamicAuthHeader, !auth.isEmpty, current[localIdx].dynamicAuthHeader != auth {
                        current[localIdx].dynamicAuthHeader = auth
                        current[localIdx].live = true
                        app.providerStatus[remote.id] = "Connected · refreshes every 5 min"
                        didChangeLocally = true
                    }
                    if remote.updated > current[localIdx].updated {
                        current[localIdx].remaining = remote.remaining
                        current[localIdx].updated = remote.updated
                        current[localIdx].account = remote.account
                        current[localIdx].expires = remote.expires
                        current[localIdx].live = remote.live || current[localIdx].live
                        if let t = remote.tokensPerDay { current[localIdx].tokensPerDay = t }
                        if let r = remote.runwayDays {
                            current[localIdx].runwayDays = r
                            current[localIdx].runwayHours = remote.runwayHours
                        }
                        didChangeLocally = true
                    }
                } else if !removedSet.contains(remote.id) {
                    current.append(remote)
                    if app.isConnected(remote.id) || (remote.dynamicAuthHeader != nil && !remote.dynamicAuthHeader!.isEmpty) {
                        app.providerStatus[remote.id] = "Connected · refreshes every 5 min"
                    } else {
                        app.providerStatus[remote.id] = "Connect in Settings"
                    }
                    didChangeLocally = true
                }
            }

            if didChangeLocally {
                app.balances = current
                app.save()
                app.applySorting()
                app.reapplyOrder()
                app.updateTitles()
            }
        }

        // 3. Pull vault sessions
        if let cloudVault = vaultDirectoryURL, FileManager.default.fileExists(atPath: cloudVault.path) {
            let localVault = KeychainVault.vaultDir
            if let files = try? FileManager.default.contentsOfDirectory(atPath: cloudVault.path) {
                for file in files where file.hasSuffix(".dat") && !file.contains("brave_safe_storage_key") {
                    let remoteFile = cloudVault.appendingPathComponent(file)
                    let localFile = localVault.appendingPathComponent(file)
                    let provider = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
                    // Native API-key providers keep keys local to this Mac. Never
                    // import a key from iCloud or resurrect one after disconnect.
                    if APIKeyProviderRegistry.isAPIKeyProvider(provider) { continue }

                    let shouldCopy: Bool
                    let remoteExpiry = (try? Data(contentsOf: remoteFile)).flatMap { SessionFreshness.authExpiry(data: $0) }
                    let localExpiry = (try? Data(contentsOf: localFile)).flatMap { SessionFreshness.authExpiry(data: $0) }
                    if !FileManager.default.fileExists(atPath: localFile.path) {
                        shouldCopy = true
                    } else if let remoteExpiry, let localExpiry, remoteExpiry != localExpiry {
                        // A session that stays signed in longer wins, whichever was written last.
                        shouldCopy = remoteExpiry > localExpiry
                    } else if let remoteAttrs = try? FileManager.default.attributesOfItem(atPath: remoteFile.path),
                              let localAttrs = try? FileManager.default.attributesOfItem(atPath: localFile.path),
                              let remoteDate = remoteAttrs[.modificationDate] as? Date,
                              let localDate = localAttrs[.modificationDate] as? Date,
                              remoteDate > localDate {
                        shouldCopy = true
                    } else {
                        shouldCopy = false
                    }

                    if shouldCopy, let data = try? Data(contentsOf: remoteFile), !data.isEmpty {
                        try? FileManager.default.createDirectory(at: localVault, withIntermediateDirectories: true)
                        try? data.write(to: localFile, options: .atomic)
                        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: localFile.path)
                        try? KeychainVault.save(data, account: provider, interactive: false)
                        if app.balances.contains(where: { $0.id == provider }) {
                            app.providerStatus[provider] = "Connected · refreshes every 5 min"
                        }
                    }
                }
            }
        }

        if didChangeLocally {
            let now = Date()
            lastSyncDate = now
            UserDefaults.standard.set(now, forKey: Self.lastSyncKey)
        }

        return didChangeLocally
    }

    @discardableResult
    func pushLocalState() async -> Bool {
        guard isEnabled, let base = baseDirectoryURL, let app = app else { return false }
        guard checkAvailability() else { return false }

        var didTransferAny = false
        var changed: [String] = []

        do {
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)

            // 1. Write balances.json and optional Scriptable snapshot
            if let balancesURL = balancesURL {
                let data = try JSONEncoder().encode(app.balances)
                let existing = try? Data(contentsOf: balancesURL)
                if existing != data {
                    // Diff against what the cloud held so the Sync card can name
                    // the actual change ("Added Mistral provider") rather than a
                    // generic category.
                    if let existing,
                       let previous = try? JSONDecoder().decode([Balance].self, from: existing) {
                        changed.append(contentsOf: SyncChangeLog.providerChanges(old: previous, new: app.balances))
                    } else {
                        changed.append("Uploaded \(app.balances.count) providers")
                    }
                    try data.write(to: balancesURL, options: .atomic)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: balancesURL.path)
                    didTransferAny = true
                }
                if isScriptableSyncEnabled {
                    installScriptableTemplateIfNeeded()
                    let containerSnapshotURL = base.appendingPathComponent("api_tracker_snapshot.json")
                    let previousSnapshot = scriptableSnapshotURL.flatMap { try? Data(contentsOf: $0) }
                        ?? (try? Data(contentsOf: containerSnapshotURL))
                    if let scriptableData = generateScriptablePayload(balances: app.activeBalances, activeBalances: app.activeBalances, existingSnapshot: previousSnapshot) {
                        if let scriptableURL = scriptableSnapshotURL {
                            let existingScriptable = try? Data(contentsOf: scriptableURL)
                            if Self.scriptableSnapshotNeedsWrite(existing: existingScriptable, new: scriptableData) {
                                // In place, not atomic: a temp-file rename in the
                                // iCloud-synced Scriptable directory transiently
                                // removes the snapshot mid-sync, making the widget
                                // lose its data file. The loader falls back to the
                                // iCloud Drive copy on a partial read.
                                try? scriptableData.write(to: scriptableURL, options: [])
                            }
                        }
                        let existingContainer = try? Data(contentsOf: containerSnapshotURL)
                        if existingContainer != scriptableData {
                            try? scriptableData.write(to: containerSnapshotURL, options: .atomic)
                            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: containerSnapshotURL.path)
                            // Widget housekeeping: the snapshot changes on
                            // every balance tick. Propagate it silently; it is
                            // not a config change worth describing or rephrasing.
                            didTransferAny = true
                        }
                    }
                }
            }

            // 2. Write settings.json
            if let settingsURL = settingsURL {
                var localSettingsTS = (UserDefaults.standard.object(forKey: "APITrackerSettingsModified") as? Date) ?? Date()
                var settings = ICloudSettings(
                    sortMode: app.sortMode.rawValue,
                    mergeIcons: app.mergeIcons,
                    mergedProvider: app.mergedProvider,
                    removedProviders: UserDefaults.standard.stringArray(forKey: "RemovedProviders") ?? [],
                    scriptableSyncEnabled: isScriptableSyncEnabled,
                    lastModified: localSettingsTS,
                    deviceName: deviceName
                )
                // A setting changed here since the last push or adoption: give
                // it a fresh timestamp so it wins over the other Mac's copy.
                let lastFingerprint = UserDefaults.standard.string(forKey: Self.settingsFingerprintKey)
                if let lastFingerprint, lastFingerprint != settings.configFingerprint {
                    localSettingsTS = Date()
                    settings.lastModified = localSettingsTS
                    UserDefaults.standard.set(localSettingsTS, forKey: "APITrackerSettingsModified")
                }
                UserDefaults.standard.set(settings.configFingerprint, forKey: Self.settingsFingerprintKey)
                let data = try JSONEncoder().encode(settings)
                let existing = try? Data(contentsOf: settingsURL)
                let remoteSettings = existing.flatMap { try? JSONDecoder().decode(ICloudSettings.self, from: $0) }
                // Only config fields matter. A tab switch changes mergedProvider
                // and lastModified, both of which are volatile view state and
                // must NOT be treated as a sync event or re-trigger AFM.
                let configChanged = remoteSettings.map { $0.configFingerprint != settings.configFingerprint } ?? true
                let shouldWrite: Bool
                if let remoteSettings {
                    shouldWrite = localSettingsTS >= remoteSettings.lastModified && existing != data
                } else {
                    shouldWrite = existing != data
                }
                if shouldWrite {
                    try data.write(to: settingsURL, options: .atomic)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settingsURL.path)
                    didTransferAny = true
                    if configChanged {
                        let new = settings, old = remoteSettings
                        var specifics: [String] = []
                        if old?.sortMode != new.sortMode { specifics.append("sort order") }
                        if old?.mergeIcons != new.mergeIcons { specifics.append("menu bar icon merging") }
                        if old?.removedProviders != new.removedProviders { specifics.append("provider selection") }
                        if old?.scriptableSyncEnabled != new.scriptableSyncEnabled { specifics.append("widget sync") }
                        changed.append(specifics.isEmpty
                            ? "Updated sync preferences"
                            : "Updated \(specifics.joined(separator: ", "))")
                    }
                    // A mere tab switch: no `changed` entry, so it is routine.
                }
            }

            // 3. Write vault sessions
            if let cloudVault = vaultDirectoryURL {
                try FileManager.default.createDirectory(at: cloudVault, withIntermediateDirectories: true)
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cloudVault.path)

                // API keys are local-only secrets. Remove copies that an earlier
                // build may have uploaded to the shared vault.
                if let cloudFiles = try? FileManager.default.contentsOfDirectory(atPath: cloudVault.path) {
                    for file in cloudFiles where file.hasSuffix(".dat") {
                        let provider = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
                        if APIKeyProviderRegistry.isAPIKeyProvider(provider) {
                            try? FileManager.default.removeItem(at: cloudVault.appendingPathComponent(file))
                            didTransferAny = true
                        }
                    }
                }

                let localVault = KeychainVault.vaultDir
                if let files = try? FileManager.default.contentsOfDirectory(atPath: localVault.path) {
                    for file in files where file.hasSuffix(".dat") && !file.contains("brave_safe_storage_key") {
                        let provider = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
                        if APIKeyProviderRegistry.isAPIKeyProvider(provider) { continue }
                        let localFile = localVault.appendingPathComponent(file)
                        let cloudFile = cloudVault.appendingPathComponent(file)
                        if let data = try? Data(contentsOf: localFile), !data.isEmpty {
                            let cloudData = try? Data(contentsOf: cloudFile)
                            // Never replace a longer-lived session in iCloud with a staler local one.
                            let localIsStaler = SessionFreshness.isStaler(SessionFreshness.authExpiry(data: data),
                                                                          than: cloudData.flatMap { SessionFreshness.authExpiry(data: $0) })
                            if cloudData != data && !localIsStaler {
                                try? data.write(to: cloudFile, options: .atomic)
                                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cloudFile.path)
                                didTransferAny = true
                                // Sessions sync quietly in the background; not worth mentioning in the change description.
                            }
                        }
                    }
                }
            }

            // 7. Write manifest.json. Only rewrite it when its content actually
            // changed: an unconditional write on every balance tick wakes the
            // other Mac's monitor, which pulls, pushes, and wakes us back —
            // an endless low-value sync loop between devices.
            let pushTime = Date()
            lastPushedDate = pushTime
            if let manifestURL = manifestURL {
                let manifest = ICloudManifest(
                    version: 1,
                    lastModified: pushTime,
                    deviceId: deviceId,
                    deviceName: deviceName,
                    providerCount: app.balances.count,
                    appBuildTimestamp: AppUpdater.localBuildDate.timeIntervalSince1970
                )
                let data = try JSONEncoder().encode(manifest)
                // Comparing to the on-disk manifest: lastModified is set to
                // pushTime, so it always differs. Compare the stable fields
                // instead, and only write when one of them changed.
                let existing = try? Data(contentsOf: manifestURL)
                var stableFieldsMatch = false
                if let existing,
                   let previous = try? JSONDecoder().decode(ICloudManifest.self, from: existing) {
                    stableFieldsMatch = previous.deviceId == manifest.deviceId
                        && previous.deviceName == manifest.deviceName
                        && previous.providerCount == manifest.providerCount
                        && previous.appBuildTimestamp == manifest.appBuildTimestamp
                }
                if !stableFieldsMatch {
                    try data.write(to: manifestURL, options: .atomic)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifestURL.path)
                }
            }

            if didTransferAny {
                // Any transfer refreshes the status badge, but only a major,
                // specific change counts as a sync "event" for the card.
                lastSyncDate = pushTime
                UserDefaults.standard.set(lastSyncDate, forKey: Self.lastSyncKey)
            }
            if didTransferAny && SyncChangeLog.containsMajor(changed) {
                let deterministic = SyncChangeLog.sentence(changed)
                // Only treat this as a NEW event when the change set actually
                // differs from the last one described. Re-pushing the same
                // config must not regenerate the description or bump the date.
                let cachedSource = UserDefaults.standard.string(forKey: Self.lastChangeNarrativeSourceKey)
                let isNewChange = cachedSource != deterministic
                if isNewChange {
                    lastChangeDate = pushTime
                    lastChangeSummary = changed
                    UserDefaults.standard.set(pushTime, forKey: Self.lastChangeDateKey)
                    UserDefaults.standard.set(changed, forKey: Self.lastChangeSummaryKey)
                    UserDefaults.standard.set(deterministic, forKey: Self.lastChangeNarrativeSourceKey)
                    // Clear the old narrative; the deterministic sentence shows
                    // immediately and the model's rephrase may replace it once.
                    lastChangeNarrative = nil
                    UserDefaults.standard.removeObject(forKey: Self.lastChangeNarrativeKey)
                    Task { @MainActor [weak self] in
                        let narrative = await AFMSummarizer.rephrase(deterministic)
                        if narrative != deterministic,
                           SyncChangeLog.isValidNarrative(narrative, source: deterministic) {
                            self?.lastChangeNarrative = narrative
                            UserDefaults.standard.set(narrative, forKey: Self.lastChangeNarrativeKey)
                        }
                    }
                }
            }
            updateStatusMessage()
            lastError = nil
            return didTransferAny
        } catch {
            transition(to: .failed(error: error.localizedDescription, lastSync: lastSyncDate))
            return false
        }
    }

    func startMonitoring() {
        stopMonitoring()
        startCodexBarMonitoring()
        guard let base = baseDirectoryURL else { return }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let fd = open(base.path, O_EVTONLY)
        guard fd >= 0 else { return }
        monitorFD = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .link, .rename],
            queue: DispatchQueue.global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.isEnabled, !self.isPerformingSync else { return }
                guard let manifestURL = self.manifestURL,
                      let data = try? Data(contentsOf: manifestURL),
                      let remoteManifest = try? JSONDecoder().decode(ICloudManifest.self, from: data) else {
                    return
                }
                guard remoteManifest.deviceId != self.deviceId else { return }

                if let remoteBuild = remoteManifest.appBuildTimestamp {
                    let lastInstall = (UserDefaults.standard.object(forKey: "APITrackerLastUpdateInstallTime") as? Date) ?? .distantPast
                    let localTS = max(AppUpdater.localBuildDate.timeIntervalSince1970, lastInstall.timeIntervalSince1970)
                    if remoteBuild > localTS + 60 {
                        Task { @MainActor in
                            await AppUpdater.shared.checkForUpdates(manual: false, forceSilentInstall: true)
                        }
                    }
                }
                await self.pullAndMerge()
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        monitorSource = source
        source.resume()
    }

    func stopMonitoring() {
        stopCodexBarMonitoring()
        if let source = monitorSource {
            source.cancel()
            monitorSource = nil
        }
        if monitorFD >= 0 {
            close(monitorFD)
            monitorFD = -1
        }
    }

    func startCodexBarMonitoring() {
        stopCodexBarMonitoring()
        guard isEnabled else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let syncDir = home.appendingPathComponent("Library/Application Support/com.steipete.codexbar/sync")
        guard FileManager.default.fileExists(atPath: syncDir.path) else { return }

        let fd = open(syncDir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        codexBarMonitorFD = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename, .delete],
            queue: DispatchQueue.global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.isEnabled, !self.isPerformingSync else { return }
                self.schedulePush()
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        codexBarMonitorSource = source
        source.resume()
    }

    func stopCodexBarMonitoring() {
        if let source = codexBarMonitorSource {
            source.cancel()
            codexBarMonitorSource = nil
        }
        if codexBarMonitorFD >= 0 {
            close(codexBarMonitorFD)
            codexBarMonitorFD = -1
        }
    }
}
