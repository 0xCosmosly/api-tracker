import Foundation
import AppKit
import SwiftUI

// MARK: - Changelog Entry Model

public struct ChangelogEntry: Identifiable, Equatable {
    public let id: String
    public let version: String
    public let releaseDate: String
    public let title: String
    public let summary: String
    public let highlights: [String]
    public let notes: String
    public let releaseURL: URL?

    public init(
        version: String,
        releaseDate: String,
        title: String,
        summary: String,
        highlights: [String],
        notes: String,
        releaseURL: URL? = nil
    ) {
        self.id = version
        self.version = version
        self.releaseDate = releaseDate
        self.title = title
        self.summary = summary
        self.highlights = highlights
        self.notes = notes
        self.releaseURL = releaseURL ?? URL(string: "https://github.com/0xCosmosly/api-tracker/releases/tag/v\(version)")
    }

    public func isCurrent(currentVersion: String) -> Bool {
        let clean1 = version.hasPrefix("v") ? String(version.dropFirst()) : version
        let clean2 = currentVersion.hasPrefix("v") ? String(currentVersion.dropFirst()) : currentVersion
        return clean1 == clean2
    }

    public func isNewer(currentVersion: String) -> Bool {
        AppUpdater.isVersion(version, newerThan: currentVersion)
    }

    public func isPrevious(currentVersion: String) -> Bool {
        !isCurrent(currentVersion: currentVersion) && !isNewer(currentVersion: currentVersion)
    }
}

// MARK: - Changelog Manager

@MainActor
public final class ChangelogManager: ObservableObject {
    public static let shared = ChangelogManager()

    @Published public var entries: [ChangelogEntry] = []
    @Published public var selectedVersion: String = ""
    @Published public var isFetchingRemote: Bool = false
    @Published public var remoteError: String? = nil

    public var selectedEntry: ChangelogEntry? {
        entries.first(where: { $0.version == selectedVersion }) ?? entries.first
    }

    public init() {
        self.entries = Self.builtInEntries()
        let current = AppUpdater.shared.currentVersion
        // Default selection to current installed version, or first entry
        if entries.contains(where: { $0.isCurrent(currentVersion: current) }) {
            self.selectedVersion = current
        } else {
            self.selectedVersion = entries.first?.version ?? "0.1.3"
        }
    }

    public func select(version: String) {
        if entries.contains(where: { $0.version == version }) {
            self.selectedVersion = version
        }
    }

    public func refreshFromRemote() async {
        guard !isFetchingRemote else { return }
        isFetchingRemote = true
        remoteError = nil
        defer { isFetchingRemote = false }

        guard let apiURL = URL(string: "https://api.github.com/repos/0xCosmosly/api-tracker/releases?per_page=20") else { return }
        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        req.setValue("APITracker-Changelog/\(AppUpdater.shared.currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 8

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return }
            guard let jsonArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }

            var remoteEntries: [ChangelogEntry] = []
            let dateFormatter = ISO8601DateFormatter()
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .none

            for item in jsonArray {
                guard let tagName = item["tag_name"] as? String else { continue }
                let ver = tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
                let title = item["name"] as? String ?? "API Tracker \(tagName)"
                let rawBody = item["body"] as? String ?? ""
                let htmlUrl = (item["html_url"] as? String).flatMap { URL(string: $0) }

                var dateStr = "Recent"
                if let publishedAt = item["published_at"] as? String, let d = dateFormatter.date(from: publishedAt) {
                    dateStr = displayFormatter.string(from: d)
                }

                // Extract summary
                let lines = rawBody.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let summaryLine = lines.first(where: {
                    !$0.hasPrefix("#") && !$0.hasPrefix("-") && !$0.hasPrefix("•") && !$0.hasPrefix("*")
                        && !$0.hasPrefix("_") && !$0.hasPrefix("**Full changelog")
                })
                let summary = summaryLine?.replacingOccurrences(of: "**", with: "") ?? "Release updates and improvements."

                // Extract highlights
                var highlights: [String] = []
                for line in lines {
                    if line.hasPrefix("• ") || line.hasPrefix("- ") || line.hasPrefix("* ") {
                        let text = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                        if !text.isEmpty && highlights.count < 4 {
                            highlights.append(text)
                        }
                    }
                }

                remoteEntries.append(ChangelogEntry(
                    version: ver,
                    releaseDate: dateStr,
                    title: title,
                    summary: summary,
                    highlights: highlights,
                    notes: rawBody,
                    releaseURL: htmlUrl
                ))
            }

            if !remoteEntries.isEmpty {
                // Built-in entries win when both exist: they keep the original
                // release date and a written summary. GitHub dates can be newer
                // than the release (renumbered releases were re-published).
                let builtIns = Self.builtInEntries()
                var merged = builtIns.map { builtIn -> ChangelogEntry in
                    guard let remote = remoteEntries.first(where: { $0.version == builtIn.version }) else { return builtIn }
                    return ChangelogEntry(
                        version: builtIn.version,
                        releaseDate: builtIn.releaseDate,
                        title: builtIn.title,
                        summary: builtIn.summary,
                        highlights: builtIn.highlights,
                        notes: builtIn.notes,
                        releaseURL: remote.releaseURL ?? builtIn.releaseURL
                    )
                }
                for remote in remoteEntries where !merged.contains(where: { $0.version == remote.version }) {
                    merged.append(remote)
                }
                merged.sort { AppUpdater.isVersion($0.version, newerThan: $1.version) }
                self.entries = merged
            }
        } catch {
            self.remoteError = error.localizedDescription
        }
    }

    // MARK: - Built-in Offline Changelog Data

    public static func builtInEntries() -> [ChangelogEntry] {
        return [
            ChangelogEntry(
                version: "0.1.3",
                releaseDate: "December 30, 2026",
                title: "API Tracker 0.1.3 — Runtime Google Client Key Discovery",
                summary: "Removes both hardcoded Google web client keys from the source code and discovers them at runtime from Google's signed-in web pages.",
                highlights: [
                    "Removes both hardcoded Google web client keys from Sources/GoogleWebClientKeys.swift",
                    "Discovers Cloud Console and AI Studio client keys at runtime and caches them in UserDefaults",
                    "Tightens the secret audit to reject any Google API-key-shaped literal in the working tree"
                ],
                notes: """
# API Tracker 0.1.3

## Changed

- **Google web client keys:** Removes the two public Google web client keys from the repository source. Cloud Console and AI Studio now discover their client keys at runtime from Google's signed-in pages and cache them in `UserDefaults` (`GoogleConsumerKey` and `GoogleAIStudioKey`), with explicit override support preserved.

## Fixed

- **Secret audit:** Rejects any Google API-key-shaped literal anywhere in the working tree, including test fixtures.
""",
                releaseURL: nil
            ),
            ChangelogEntry(
                version: "0.1.2",
                releaseDate: "December 30, 2026",
                title: "API Tracker 0.1.2 — Widget Refresh, Security Hardening & Accuracy Fixes",
                summary: "Improves Scriptable iPhone widget refresh reliability, hardens update and credential checks, and removes the fabricated Cerebras balance.",
                highlights: [
                    "Scriptable widget refreshes in place with a wider tap target and opt-in minimal iCloud snapshot",
                    "Stops reporting a hardcoded $5.00 balance for Cerebras and points to its console instead",
                    "Hardens auto-update verification, semver comparison, custom API key entry, and session handling"
                ],
                notes: """
# API Tracker 0.1.2

## Changed

- **Cerebras status:** Shows console guidance instead of a hardcoded $5.00 balance because Cerebras does not expose a balance or spend API.
- **Quota window order:** Orders subscription quota windows from shortest to longest.
- **Brand mark:** Simplifies the brand mark to a clean arch.
- **Custom API key entry:** Uses a masked secure field with an explicit Save Key action.

## Fixed

- **Scriptable iPhone widget:** Adds optional in-place refresh with a wider header tap target, keeps balances visible across fallbacks, and makes the minimal atomic iCloud snapshot opt-in.
- **Updater & security hardening:** Verifies downloaded app bundle signatures and unzip exit status, compares semver prereleases accurately, restricts custom provider URLs to HTTPS, allows only GET snapshot paths on the loopback widget feed, and fixes account-pinning and bounds checks.
""",
                releaseURL: nil
            ),
            ChangelogEntry(
                version: "0.1.1",
                releaseDate: "December 17, 2026",
                title: "API Tracker 0.1.1 — Responsive Menu Bar & iCloud Onboarding",
                summary: "Fixes a rare iCloud sync loop that could stall the menu bar and makes iCloud setup the first onboarding step.",
                highlights: [
                    "Removes the iCloud loop that could make API Tracker spin at 100% CPU",
                    "Checks iCloud Sync availability first during onboarding",
                    "Asks you to enable iCloud Sync when it is available"
                ],
                notes: """
# API Tracker 0.1.1

## Fixed

- **Menu bar responsiveness:** Removed an iCloud sync loop that could make API Tracker spin at 100% CPU.

## Changed

- **Onboarding iCloud step:** Checks iCloud Sync availability first and asks you to turn it on when available.
""",
                releaseURL: nil
            ),
            ChangelogEntry(
                version: "0.1.0",
                releaseDate: "December 17, 2026",
                title: "API Tracker 0.1.0 — Balance Tracking in Its Own App",
                summary: "API Tracker is the new home for live AI credit balances, burn rate, runway, and the iPhone Scriptable widget.",
                highlights: [
                    "Tracks live credits for web-session and API-key providers in the menu bar",
                    "Keeps providers, baselines, browser sessions, and the widget in sync via iCloud",
                    "Adds custom providers from a URL with Apple's on-device model"
                ],
                notes: """
# API Tracker 0.1.0

API Tracker continues the balance tracking features that previously lived inside Harness Sync.

## Highlights

- **Live menu bar balances:** Remaining USD credits and percentage gauges for 18 providers.
- **Burn rate and runway:** Token pacing and time remaining before credit runs out.
- **Browser sessions and API keys:** Reads signed-in browser sessions locally or stores API keys in macOS Keychain.
- **Custom providers:** Paste a provider URL to detect its balance endpoint with Apple's on-device model.
- **iCloud sync and iPhone widget:** Keeps providers, baselines, sessions, and the Scriptable widget current across your Macs.
""",
                releaseURL: nil
            )
        ]
    }
}

// MARK: - Changelog Window View

@MainActor
public struct ChangelogView: View {
    @ObservedObject var changelog = ChangelogManager.shared
    @ObservedObject var updater = AppUpdater.shared
    @State private var filter: ChangelogFilter = .all

    public enum ChangelogFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case current = "Current"
        case previous = "Previous"
        public var id: String { rawValue }
    }

    public init() {}

    private var filteredEntries: [ChangelogEntry] {
        let currentVer = updater.currentVersion
        switch filter {
        case .all:
            return changelog.entries
        case .current:
            return changelog.entries.filter { $0.isCurrent(currentVersion: currentVer) }
        case .previous:
            return changelog.entries.filter { $0.isPrevious(currentVersion: currentVer) }
        }
    }

    public var body: some View {
        HStack(spacing: 0) {
            // MARK: - Left Sidebar: Version List
            VStack(spacing: 0) {
                // App Header in Sidebar
                HStack(spacing: 10) {
                    Image(nsImage: BrandMark.appIconImage(size: 32))
                        .resizable()
                        .frame(width: 32, height: 32)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("API Tracker")
                            .font(.title3)
                            .fontWeight(.bold)
                            .foregroundStyle(Color.primary)

                        HStack(spacing: 4) {
                            Text("Installed:")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                            Text("v\(updater.currentVersion)")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.primary)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 12)

                // Filter Segmented Control
                Picker("", selection: $filter) {
                    ForEach(ChangelogFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)

                Divider()

                // Versions List
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredEntries) { entry in
                            VersionRowView(
                                entry: entry,
                                isSelected: changelog.selectedVersion == entry.version,
                                currentVersion: updater.currentVersion
                            ) {
                                changelog.select(version: entry.version)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                }

                Divider()

                // Sidebar Footer: Check for Updates
                HStack {
                    Button {
                        Task {
                            await updater.checkForUpdates(manual: true)
                            await changelog.refreshFromRemote()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if updater.isChecking || changelog.isFetchingRemote {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.subheadline)
                            }
                            Text(updater.isChecking ? "Checking…" : "Check for Updates")
                                .font(.subheadline)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.secondary)
                    .disabled(updater.isChecking)

                    Spacer()

                    if let err = changelog.remoteError {
                        Image(systemName: "exclamationmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(Color.orange)
                            .help(err)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(NSColor.windowBackgroundColor).opacity(0.5))
            }
            .frame(width: 275)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.5))

            Divider()

            // MARK: - Right Detail: Selected Release Notes
            VStack(spacing: 0) {
                if let entry = changelog.selectedEntry {
                    // Release Detail Header
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text("v\(entry.version)")
                                        .font(.title)
                                        .fontWeight(.bold)
                                        .foregroundStyle(Color.primary)

                                    // Version Status Badges
                                    if entry.isCurrent(currentVersion: updater.currentVersion) {
                                        Text("Current Version")
                                            .font(.system(size: 12, weight: .bold))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3.5)
                                            .background(Color.green.opacity(0.18))
                                            .foregroundStyle(Color.green)
                                            .clipShape(Capsule())
                                    } else if entry.isNewer(currentVersion: updater.currentVersion) {
                                        Text("Update Available")
                                            .font(.system(size: 12, weight: .bold))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3.5)
                                            .background(Color.orange.opacity(0.18))
                                            .foregroundStyle(Color.orange)
                                            .clipShape(Capsule())
                                    } else {
                                        Text("Previous Version")
                                            .font(.system(size: 12, weight: .medium))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3.5)
                                            .background(Color.secondary.opacity(0.15))
                                            .foregroundStyle(Color.secondary)
                                            .clipShape(Capsule())
                                    }
                                }

                                Text(entry.title)
                                    .font(.headline)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Color.primary)

                                Text("Released \(entry.releaseDate)")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.secondary)
                            }

                            Spacer()

                            // Action buttons
                            HStack(spacing: 8) {
                                if let url = entry.releaseURL {
                                    Button {
                                        NSWorkspace.shared.open(url)
                                    } label: {
                                        Label("GitHub", systemImage: "arrow.up.right.square")
                                    }
                                    .buttonStyle(PaperWhiteButtonStyle())
                                }

                                if entry.isNewer(currentVersion: updater.currentVersion) {
                                    Button("Install Update…") {
                                        updater.showUpdateWindow()
                                    }
                                    .buttonStyle(PaperProminentButtonStyle())
                                }
                            }
                        }

                        // Highlights preview box if present
                        if !entry.highlights.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Key Highlights:")
                                    .font(.subheadline)
                                    .fontWeight(.bold)
                                    .foregroundStyle(Color.primary)

                                ForEach(entry.highlights, id: \.self) { highlight in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("✓")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(Paper.accent)
                                        Text(highlight)
                                            .font(.system(size: 13.5))
                                            .foregroundStyle(Color.primary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                        }
                    }
                    .padding(20)

                    Divider()

                    // Scrollable Rich Release Notes
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            RichReleaseNotesView(markdown: entry.notes)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                        .padding(20)
                    }
                    .background(Color(NSColor.textBackgroundColor))
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 36))
                            .foregroundStyle(Color.secondary)
                        Text("No release selected")
                            .font(.headline)
                            .foregroundStyle(Color.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 740, minHeight: 560)
        .background(Color(NSColor.windowBackgroundColor))
        .task {
            // Asynchronously check remote for any freshly published GitHub releases
            await changelog.refreshFromRemote()
        }
    }
}

// MARK: - Version Row View in Sidebar

private struct VersionRowView: View {
    let entry: ChangelogEntry
    let isSelected: Bool
    let currentVersion: String
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("v\(entry.version)")
                        .font(.system(size: 14, weight: isSelected ? .bold : .semibold))
                        .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.9))

                    Spacer()

                    if entry.isCurrent(currentVersion: currentVersion) {
                        Text("Current")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color.green.opacity(0.20))
                            .foregroundStyle(Color.green)
                            .clipShape(Capsule())
                    } else if entry.isNewer(currentVersion: currentVersion) {
                        Text("Update")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color.orange.opacity(0.20))
                            .foregroundStyle(Color.orange)
                            .clipShape(Capsule())
                    } else {
                        Text("Previous")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.secondary.opacity(0.12))
                            .foregroundStyle(Color.secondary)
                            .clipShape(Capsule())
                    }
                }

                Text(entry.releaseDate)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondary)

                Text(entry.summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondary)
                    .lineSpacing(1.5)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Paper.accent.opacity(0.12) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Paper.accent.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
