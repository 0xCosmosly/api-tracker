import AppKit
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

func providerAccentColor(_ id: String) -> Color {
    switch id {
    case "vertex", "aistudio":
        return Color(red: 26/255.0, green: 115/255.0, blue: 232/255.0) // Google Blue #1A73E8
    case "fireworks":
        return Color(red: 212/255.0, green: 100/255.0, blue: 0/255.0)   // Deep Orange #D46400
    case "crowbot":
        return Color(red: 13/255.0, green: 115/255.0, blue: 60/255.0)  // Deep Emerald #0D733C
    case "cerebras":
        return Color(red: 220/255.0, green: 50/255.0, blue: 30/255.0)  // Cerebras Red-Orange #DC321E
    case "refuseless":
        return Color(red: 200/255.0, green: 16/255.0, blue: 46/255.0)  // Crimson Red #C8102E
    case "venice":
        return Color(red: 123/255.0, green: 31/255.0, blue: 162/255.0) // Venice Purple #7B1FA2
    case "lutheos":
        return Color(red: 173/255.0, green: 79/255.0, blue: 44/255.0)  // Lutheos Terracotta #AD4F2C
    case "unaligned":
        return Color(red: 229/255.0, green: 50/255.0, blue: 45/255.0) // Unaligned Signal Red #E5322D
    case "yeta":
        return Color(red: 202/255.0, green: 138/255.0, blue: 4/255.0) // Yeta Amber #CA8A04
    case "heimdallm":
        return Color(red: 183/255.0, green: 23/255.0, blue: 31/255.0) // Heimdall Crimson #B7171F
    case "openrouter":
        return Color(red: 99/255.0, green: 102/255.0, blue: 241/255.0) // OpenRouter Indigo #6366F1
    case "deepseek":
        return Color(red: 77/255.0, green: 107/255.0, blue: 254/255.0) // DeepSeek Blue #4D6BFE
    case "xai":
        return Color(red: 100/255.0, green: 116/255.0, blue: 139/255.0) // xAI Slate #64748B
    case "fal":
        return Color(red: 124/255.0, green: 58/255.0, blue: 237/255.0) // fal Purple #7C3AED
    case "moonshot":
        return Color(red: 32/255.0, green: 93/255.0, blue: 235/255.0) // Kimi Blue #205DEB
    case "together":
        return Color(red: 252/255.0, green: 76/255.0, blue: 2/255.0) // Together Orange #FC4C02
    case "siliconflow":
        return Color(red: 110/255.0, green: 41/255.0, blue: 245/255.0) // SiliconFlow Purple #6E29F5
    default:
        return Paper.accent
    }
}

func percentageColor(for percent: Double) -> Color {
    if percent >= 80 {
        return Color(nsColor: percentageGreenNSColor)
    } else if percent >= 20 {
        return Color(NSColor.secondaryLabelColor)
    } else if percent >= 10 {
        return Color(nsColor: percentageYellowNSColor)
    } else {
        return Color(nsColor: percentageRedNSColor)
    }
}

// MARK: - Paper Design System Components

struct PaperProviderBadge: View {
    let id: String
    let name: String
    var size: CGFloat = 24
    var cornerRadius: CGFloat = 6

    var monogram: String {
        let words = name.split(separator: " ")
        if words.count >= 2 {
            return (String(words[0].prefix(1)) + String(words[1].prefix(1))).uppercased()
        } else {
            return String(name.prefix(2)).uppercased()
        }
    }

    var accent: Color {
        providerAccentColor(id)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color.white)
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(Paper.tileStroke, lineWidth: 0.8)

            if ProviderIcon.hasMask(for: id) {
                Image(nsImage: ProviderIcon.image(id))
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(accent)
                    .frame(width: size * 0.65, height: size * 0.65)
            } else {
                Text(monogram)
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: size, height: size)
    }
}

// Adapted from CodexBar's MIT-licensed MenuCardView.swift layout:
// 340pt width, 20pt horizontal inset, headline/subheadline header,
// 4pt header lines, 12pt columns, 6pt metric spacing, and a 7pt progress bar.
struct BalanceCardContent: View {
    let balance: Balance
    var status: String? = nil

    var displayStatus: String {
        if let status, !status.isEmpty {
            return status
                .replacingOccurrences(of: "Connected · refreshes every 5 minutes", with: "Connected · refreshes every 5 min")
                .replacingOccurrences(of: "Connected · refreshes every 5m", with: "Connected · refreshes every 5 min")
                .replacingOccurrences(of: "refreshes every 5 minutes", with: "refreshes every 5 min")
                .replacingOccurrences(of: "refreshes every 5m", with: "refreshes every 5 min")
        }
        return balance.live ? "Connected · refreshes every 5 min" : "Not connected"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(alignment: .center, spacing: 10) {
                PaperProviderBadge(id: balance.id, name: balance.name, size: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(balance.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(balance.live ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(displayStatus)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if balance.baseline > 0 {
                    let tint = percentageColor(for: balance.percent)
                    Text(balance.percentageLabel)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(tint.opacity(balance.percent >= 80 || balance.percent < 20 ? 0.14 : 0.08)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            Divider()

            // Metric Hero
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(balance.money)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)
                    if balance.baseline > 0 {
                        Text("of \(balance.baseline.formatted(.currency(code: "USD")))")
                            .font(.system(size: 13.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                    }
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule().fill(providerAccentColor(balance.id))
                            .frame(width: proxy.size.width * min(max(balance.percent / 100, 0), 1))
                    }
                }
                .frame(height: 7)

                if let pacing = balance.pacingMessage {
                    Text(pacing)
                        .font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 16)

            Divider()

            // Footer
            HStack(alignment: .center, spacing: 6) {
                Text("Last checked: \(relativeTimeString(for: balance.updated))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                if !balance.account.isEmpty {
                    Text(balance.account)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(0)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .frame(width: 365, alignment: .leading)
    }
}

struct OverviewCardContent: View {
    @ObservedObject var app: APITrackerApp

    var connectedCount: Int {
        app.activeBalances.filter { app.isConnected($0.id) }.count
    }

    var totalUsdRemaining: Double {
        app.activeBalances.reduce(0.0) { $0 + $1.remaining }
    }

    var totalBaseline: Double {
        app.activeBalances.reduce(0.0) { $0 + $1.baseline }
    }

    var totalPercent: Double {
        guard totalBaseline > 0 else { return 0 }
        return (totalUsdRemaining / totalBaseline) * 100
    }

    var totalSummaryText: String {
        totalUsdRemaining.formatted(.currency(code: "USD"))
    }

    var aggregatePercentText: String {
        guard totalBaseline > 0 else { return "—" }
        if totalPercent > 0 && totalPercent < 1 { return "<1%" }
        return "\(Int(floor(totalPercent)))%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Hero Header
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(totalSummaryText)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)
                    Text("remaining")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.secondary)
                    Spacer()
                    if totalBaseline > 0 {
                        let tint = percentageColor(for: totalPercent)
                        Text(aggregatePercentText)
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(tint.opacity(totalPercent >= 80 || totalPercent < 20 ? 0.14 : 0.08)))
                    }
                }
                HStack {
                    Text("\(connectedCount) of \(app.activeBalances.count) connected · All active providers")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            Divider()

            // Provider Rows
            VStack(alignment: .leading, spacing: 8) {
                ForEach(app.activeBalances, id: \.id) { balance in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center, spacing: 8) {
                            PaperProviderBadge(id: balance.id, name: balance.name, size: 22)

                            Text(balance.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.primary)

                            Spacer()

                            Text(balance.money)
                                .font(.system(size: 13.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(Color.primary)

                            let tint = percentageColor(for: balance.percent)
                            Text(balance.percentageLabel)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(tint)
                                .frame(minWidth: 34, alignment: .trailing)
                        }

                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule().fill(providerAccentColor(balance.id))
                                    .frame(width: proxy.size.width * min(max(balance.percent / 100, 0), 1))
                            }
                        }
                        .frame(height: 5.5)

                        let subtitleText: String = {
                            if let pacing = balance.pacingMessage {
                                return pacing
                            } else if balance.baseline > 0 {
                                return "\(balance.money) of \(balance.baseline.formatted(.currency(code: "USD")))"
                            } else if balance.live {
                                return "Connected · refreshes every 5 min"
                            } else {
                                return "Not connected"
                            }
                        }()

                        Text(subtitleText)
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.03)))
                }
            }
            .padding(.horizontal, 16)

            Divider()

            // Balance refresh footer. It sits above the iCloud row so its
            // "refreshes every 5 min" cannot be mistaken for sync cadence.
            HStack(alignment: .center) {
                Text("Last checked: \(relativeTimeString(for: app.lastRefresh ?? .distantPast))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondary)
                Spacer()
                Text("Balances refresh every 5 min")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondary)
            }
            .padding(.horizontal, 16)

            Divider()

            // iCloud sync status — mirrors the Settings toggle so the popover
            // shows whether this Mac is syncing without opening Settings.
            ICloudSyncStatusRow(app: app)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
        .frame(width: 365, alignment: .leading)
    }
}

public let kCardWidth: CGFloat = 365.0

/// Single source of truth for iCloud sync presentation. `state` lags
/// `isEnabled` right after the toggle flips, so both are folded into one answer
/// here; the Overview row and the Sync tab both read this, which keeps their
/// headline, badge, tint, and row checks from ever disagreeing.
@MainActor
enum SyncStatusPresentation: Equatable {
    case off, unavailable, failed, syncing, idle

    init(_ sync: ICloudSync) {
        guard sync.isEnabled else { self = .off; return }
        switch sync.state {
        case .disabled: self = .off
        case .unavailable: self = .unavailable
        case .failed: self = .failed
        case .syncing: self = .syncing
        case .idle: self = .idle
        }
    }

    var headline: String {
        switch self {
        case .off: return "Sync is off"
        case .unavailable: return "iCloud unavailable"
        case .failed: return "Sync error"
        case .syncing: return "Syncing…"
        case .idle: return "Up to date"
        }
    }

    var badge: String {
        switch self {
        case .off: return "Off"
        case .unavailable: return "Unavailable"
        case .failed: return "Error"
        case .syncing: return "Syncing…"
        case .idle: return "Active"
        }
    }

    var tint: Color {
        switch self {
        case .off: return .secondary
        case .unavailable: return .orange
        case .failed: return .red
        case .syncing: return Paper.accent
        case .idle: return .green
        }
    }

    /// True only when sync is actually running, so per-item checks stay honest.
    var isLive: Bool { self == .idle || self == .syncing }
}

/// Compact iCloud sync line for the Overview card. Mirrors the Settings toggle
/// so the popover answers "is this Mac syncing?" without opening Settings.
struct ICloudSyncStatusRow: View {
    @ObservedObject var app: APITrackerApp
    @ObservedObject private var icloud = ICloudSync.shared

    private var status: SyncStatusPresentation { SyncStatusPresentation(icloud) }

    private var detail: String {
        switch status {
        case .off: return "Turn on in Settings"
        case .unavailable: return icloud.statusMessage
        case .failed: return icloud.lastError ?? "The last sync failed"
        case .syncing: return "Syncing with iCloud…"
        case .idle:
            if let date = icloud.lastSyncDate { return "Last synced \(relativeTimeString(for: date))" }
            return icloud.statusMessage
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "icloud")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(status.tint)

            VStack(alignment: .leading, spacing: 1) {
                Text("iCloud Sync")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.primary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(status.badge)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(status.tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(status.tint.opacity(0.12)))
        }
    }
}

/// Full iCloud sync detail tab, shown to the right of Overview while sync is on.
struct SyncCardContent: View {
    @ObservedObject var app: APITrackerApp
    @ObservedObject private var icloud = ICloudSync.shared

    private var status: SyncStatusPresentation { SyncStatusPresentation(icloud) }

    private var tint: Color { status.tint }

    private var headline: String { status.headline }

    private var subtitle: String {
        switch status {
        case .off:
            return "Turn on Sync with iCloud in Settings to keep providers, baselines, and the widget current across your Macs."
        case .failed:
            return icloud.lastError ?? "The last sync failed."
        case .unavailable:
            return icloud.statusMessage
        case .syncing:
            return "Syncing with iCloud…"
        case .idle:
            if let date = icloud.lastSyncDate { return "Last synced \(relativeTimeString(for: date))" }
            return icloud.statusMessage
        }
    }

    /// Absolute timestamp of the last sync that carried a real config change,
    /// followed by relative time elapsed, e.g. "Nov 13, 2026 at 10:52 AM (2 hours ago)".
    private var lastSyncAbsolute: String {
        guard let date = icloud.lastChangeDate ?? icloud.lastSyncDate else { return "Not yet synced" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let absString = formatter.string(from: date)
        let relative = SyncChangeLog.relativeTimeString(from: date)
        return "\(absString) (\(relative))"
    }

    /// What the most recent major change actually moved. Each phrase names a
    /// real difference; AFM may rephrase but cannot drop the specifics.
    private var changeDescription: String {
        if case .syncing = status { return "Sync in progress…" }
        guard status.isLive else { return "Nothing is syncing while this is off." }
        if let error = icloud.lastError { return error }
        guard icloud.lastChangeDate != nil, !icloud.lastChangeSummary.isEmpty else {
            return "No configuration changes yet."
        }
        // Prefer the on-device model's rephrasing when it has landed; the
        // deterministic sentence is always there as the immediate fallback.
        if let narrative = icloud.lastChangeNarrative, !narrative.isEmpty {
            return narrative
        }
        return SyncChangeLog.sentence(icloud.lastChangeSummary)
    }

    /// Which machine produced the synced state, from the cloud manifest.
    private var sourceDevice: String? {
        guard let url = ICloudSync.shared.manifestURL,
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(ICloudManifest.self, from: data) else { return nil }
        return manifest.deviceName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Hero
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "icloud")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(headline)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.primary)
                    Spacer()
                    Text(status.badge)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(tint.opacity(0.12)))
                }
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            Divider()

            // What syncs: the provider set and the iPhone widget.
            VStack(alignment: .leading, spacing: 8) {
                syncRow(icon: "square.stack.3d.up", title: "Providers & Models",
                        detail: "\(app.activeBalances.count) active \(app.activeBalances.count == 1 ? "provider" : "providers")", on: status.isLive)
                if app.isScriptableSyncEnabled {
                    syncRow(icon: "app.badge", title: "Scriptable Widget",
                            detail: "iPhone Home Screen", on: status.isLive)
                }
            }
            .padding(.horizontal, 16)

            Divider()

            // Last sync: header + absolute time + a description pinned to a
            // static two-line box. A fixed height (instead of .fixedSize with
            // unbounded vertical growth) keeps the card the same size whether
            // the text is one short sentence or a long change list, so the
            // menu never bounces when the description or AFM narrative changes.
            VStack(alignment: .leading, spacing: 3) {
                Text(sourceDevice.map { "Last Synced - \($0)" } ?? "Last Synced")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.secondary)
                    .textCase(.uppercase)
                    .tracking(0.6)
                Text(lastSyncAbsolute)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.primary)
                Text(changeDescription)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .frame(height: 32, alignment: .topLeading)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .frame(width: 365, alignment: .leading)
    }

    @ViewBuilder
    private func syncRow(icon: String, title: String, detail: String, on: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(on ? Paper.accent : Color.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.primary)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
            }

            Spacer()

            Image(systemName: on ? "checkmark.circle.fill" : "minus.circle")
                .font(.system(size: 12))
                .foregroundStyle(on ? Color.green : Color.secondary.opacity(0.6))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.03)))
    }
}

@MainActor final class SyncCard: NSView {
    init(app: APITrackerApp) {
        let host = VibrantHost(rootView: SyncCardContent(app: app))
        super.init(frame: NSRect(x: 0, y: 0, width: kCardWidth, height: 240))
        host.frame = bounds
        addSubview(host)
        let height = ceil(host.fittingSize.height)
        frame.size.height = height
        frame.size.width = kCardWidth
        host.frame = bounds; host.autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor final class OverviewCard: NSView {
    init(app: APITrackerApp) {
        let host = VibrantHost(rootView: OverviewCardContent(app: app))
        super.init(frame: NSRect(x: 0, y: 0, width: kCardWidth, height: 185))
        host.frame = bounds
        addSubview(host)
        let height = ceil(host.fittingSize.height)
        frame.size.height = height
        frame.size.width = kCardWidth
        host.frame = bounds; host.autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }
    override var allowsVibrancy: Bool { true }
}

@MainActor final class VibrantHost<Content: View>: NSHostingView<Content> {
    override var allowsVibrancy: Bool { true }
}

@MainActor final class BalanceCard: NSView {
    init(_ balance: Balance, status: String? = nil) {
        let host = VibrantHost(rootView: BalanceCardContent(balance: balance, status: status))
        super.init(frame: NSRect(x: 0, y: 0, width: kCardWidth, height: 185))
        host.frame = bounds
        addSubview(host)
        let height = ceil(host.fittingSize.height)
        frame.size.height = height
        frame.size.width = kCardWidth
        host.frame = bounds; host.autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }
    override var allowsVibrancy: Bool { true }
}

struct ProviderDropDelegate: DropDelegate {
    let item: Balance
    let app: APITrackerApp
    @Binding var draggedItem: Balance?

    func dropEntered(info: DropInfo) {
        guard let draggedItem, draggedItem.id != item.id,
              let from = app.balances.firstIndex(where: { $0.id == draggedItem.id }),
              let to = app.balances.firstIndex(where: { $0.id == item.id }),
              from != to else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            app.moveProvider(from: from, to: to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedItem = nil
        return true
    }
}

struct ManageProvidersSheet: View {
    @ObservedObject var app: APITrackerApp
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    var filteredProviders: [Balance] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ordered = Balance.sortedByPopularity(Balance.initial)
        if query.isEmpty { return ordered }
        return ordered.filter { p in
            p.name.lowercased().contains(query) ||
            p.id.lowercased().contains(query) ||
            providerSubtitle(for: p.id).lowercased().contains(query)
        }
    }

    var allSelected: Bool {
        !app.balances.isEmpty && Balance.initial.allSatisfy { initB in app.balances.contains(where: { $0.id == initB.id }) }
    }

    var allFilteredSelected: Bool {
        let targets = filteredProviders
        guard !targets.isEmpty else { return false }
        return targets.allSatisfy { p in app.balances.contains(where: { $0.id == p.id }) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Select Providers to Add")
                        .font(.headline)
                        .fontWeight(.semibold)
                    Text("Choose which natively supported providers to monitor in API Tracker.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                Button(allFilteredSelected ? "Deselect All" : "Select All") {
                    toggleSelectAll()
                }
                .buttonStyle(PaperWhiteButtonStyle())
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.secondary)
                    .font(.system(size: 13))
                TextField("Search providers…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.secondary)
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(NSColor.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            )

            Divider().opacity(0.6)

            ScrollView(.vertical, showsIndicators: false) {
                if filteredProviders.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 22))
                            .foregroundStyle(Color.secondary)
                        Text("No providers match \"\(searchText)\"")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    VStack(spacing: 8) {
                        ForEach(filteredProviders, id: \.id) { provider in
                            let isSelected = app.balances.contains(where: { $0.id == provider.id })
                            Button {
                                if isSelected {
                                    app.removeProvider(id: provider.id)
                                } else {
                                    app.addProvider(provider)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 16))
                                        .foregroundStyle(isSelected ? Paper.accent : Color.secondary)

                                    PaperProviderBadge(id: provider.id, name: provider.name, size: 24)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(provider.name)
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(Color.primary)
                                        Text(providerSubtitle(for: provider.id))
                                            .font(.subheadline)
                                            .foregroundStyle(Color.secondary)
                                    }
                                    Spacer()

                                    if isSelected {
                                        Text("Selected")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(Paper.accent)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Paper.accent.opacity(0.12)))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(isSelected ? Paper.accent.opacity(0.06) : Color.primary.opacity(0.025))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(isSelected ? Paper.accent.opacity(0.25) : Color.primary.opacity(0.06), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Divider().opacity(0.6)

            HStack {
                Text("\(app.balances.filter { b in Balance.initial.contains(where: { $0.id == b.id }) }.count) of \(Balance.initial.count) native providers selected")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(PaperProminentButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 480, height: 480)
    }

    private func toggleSelectAll() {
        let targets = filteredProviders
        if allFilteredSelected {
            for provider in targets {
                app.removeProvider(id: provider.id)
            }
        } else {
            for provider in targets {
                if !app.balances.contains(where: { $0.id == provider.id }) {
                    app.addProvider(provider)
                }
            }
        }
    }

    private func providerSubtitle(for id: String) -> String {
        switch id {
        case "vertex": return "Google Cloud Vertex AI & Billing Credits"
        case "fireworks": return "Fireworks AI Serverless Inference Balance"
        case "cerebras": return "Cerebras Inference Platform Credits"
        case "aistudio": return "Google AI Studio Developer Quota"
        case "crowbot": return "Crowbot Chat & API Credits"
        case "refuseless": return "Refuseless Balance"
        case "lutheos": return "Lutheos Private Inference Balance"
        case "unaligned": return "Unaligned Prepaid API Balance (API key)"
        case "yeta": return "Yeta Prepaid Gateway Credit"
        case "heimdallm": return "Heimdallm AI Platform Credits"
        case "openrouter": return "OpenRouter Account Credits (API key)"
        case "deepseek": return "DeepSeek Platform API Balance (API key)"
        case "xai": return "xAI Developer Platform Prepaid Balance (Management key)"
        case "fal": return "fal Account Credits (API key)"
        case "moonshot": return "Kimi / Moonshot Open Platform Balance (API key)"
        case "together": return "Together AI Console Credit Balance (browser session)"
        case "siliconflow": return "SiliconFlow International Balance (API key)"
        default: return "API Balance & Credit Monitor"
        }
    }
}


/// One provider row in Settings. Extracted from SettingsPane so the SwiftUI type
/// checker can handle it and so the row's behavior is testable in isolation.
struct ProviderSettingsRow: View {
    @ObservedObject var app: APITrackerApp
    let index: Int
    let balance: Balance
    @Binding var draggedBalance: Balance?
    @State private var apiKeyDraft = ""
    @State private var workspaceIDDraft = ""

    private var isFirst: Bool { index == 0 }
    private var isLast: Bool { index >= app.balances.count - 1 }

    private var statusDot: Color {
        if !balance.isEnabled { return Color.secondary.opacity(0.4) }
        if app.inFlight.contains(balance.id) { return Color.orange }
        if let state = app.providerConnectionStates[balance.id] {
            switch state {
            case .connecting:
                return Color.orange
            case .connected:
                return Color.green
            case .degraded:
                return Color.yellow
            case .disconnected(.sessionExpired, _):
                return Color.red
            case .disconnected, .paused:
                return Color.secondary.opacity(0.4)
            case .rejected:
                return Color.red
            }
        }
        if app.isConnected(balance.id) { return Color.green }
        return Color.secondary.opacity(0.4)
    }

    private var statusText: Color {
        if !balance.isEnabled { return Color.secondary.opacity(0.6) }
        if app.inFlight.contains(balance.id) { return Color.orange }
        if let state = app.providerConnectionStates[balance.id] {
            switch state {
            case .connecting:
                return Color.orange
            case .connected:
                return Color.secondary
            case .degraded:
                return Color.orange
            case .disconnected(.sessionExpired, _):
                return Color.red
            case .disconnected:
                return Color.secondary.opacity(0.8)
            case .paused:
                return Color.secondary.opacity(0.6)
            case .rejected:
                return Color.red
            }
        }
        if app.isConnected(balance.id) { return Color.secondary }
        return Color.secondary.opacity(0.8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                reorderHandle
                PaperProviderBadge(id: balance.id, name: balance.name, size: 28)
                nameAndStatus
                Spacer()
                enabledToggle
                baselineButton
                connectButton
                removeButton
            }
            if balance.isCustomDynamicProvider {
                apiKeyField
            } else if balance.isNativeAPIKeyProvider {
                providerAPIKeyField
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.025)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.06), lineWidth: 1))
        .onDrag {
            draggedBalance = balance
            return NSItemProvider(object: balance.id as NSString)
        }
        .onDrop(of: [UTType.text], delegate: ProviderDropDelegate(item: balance, app: app, draggedItem: $draggedBalance))
    }

    /// Drag affordance plus explicit arrows, so ordering never depends on hitting
    /// a small drag target.
    private var reorderHandle: some View {
        VStack(spacing: 0) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.secondary)
            HStack(spacing: 2) {
                Button {
                    app.moveProviderUp(index: index)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(isFirst ? Color.secondary.opacity(0.3) : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(isFirst)
                .help("Move \(balance.name) up")

                Button {
                    app.moveProviderDown(index: index)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(isLast ? Color.secondary.opacity(0.3) : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(isLast)
                .help("Move \(balance.name) down")
            }
        }
        .frame(width: 20, height: 26)
        .contentShape(Rectangle())
        .help("Drag or use the arrows to reorder \(balance.name)")
        .onDrag {
            draggedBalance = balance
            return NSItemProvider(object: balance.id as NSString)
        }
    }

    private var nameAndStatus: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(balance.name)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Color.primary)
                if !balance.isEnabled {
                    Text("Paused")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
            }
            HStack(spacing: 5) {
                Circle().fill(statusDot).frame(width: 6, height: 6)
                Text(app.providerStatus[balance.id] ?? "Not connected")
                    .font(.system(size: 12))
                    .foregroundStyle(statusText)
                    .lineLimit(2)
            }
        }
    }

    private var enabledToggle: some View {
        Toggle(isOn: Binding(
            get: { balance.isEnabled },
            set: { app.setProviderEnabled($0, id: balance.id) }
        )) {
            Text("Enabled")
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .labelsHidden()
        .fixedSize()
        .help(balance.isEnabled
              ? "Pause \(balance.name). It keeps its settings and saved key but stops refreshing and leaves the menu bar."
              : "Resume \(balance.name).")
    }

    private var baselineButton: some View {
        Button("100%: \(balance.baseline.formatted(.currency(code: "USD")))") {
            app.setBaseline(for: index)
        }
        .buttonStyle(PaperPillButtonStyle(tintColor: Paper.accent))
        .fixedSize(horizontal: true, vertical: false)
        .help("Click to edit the 100% baseline reference for \(balance.name)")
    }

    @ViewBuilder
    private var connectButton: some View {
        if app.isConnected(balance.id) {
            Button("Disconnect") { app.disconnect(balance.id) }
                .buttonStyle(PaperPillButtonStyle(tintColor: .red))
                .disabled(app.inFlight.contains(balance.id))
                .fixedSize(horizontal: true, vertical: false)
        } else {
            Button("Connect") { app.connect(balance.id) }
                .buttonStyle(PaperWhiteButtonStyle())
                .disabled(app.inFlight.contains(balance.id) || !balance.isEnabled)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var removeButton: some View {
        Button {
            app.removeProvider(id: balance.id)
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 13))
                .foregroundStyle(Color.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Remove \(balance.name)")
    }

    private var apiKeyField: some View {
        HStack(spacing: 8) {
            Image(systemName: "key.fill")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            TextField("Admin API Key (Bearer token)", text: Binding(
                get: { balance.dynamicAuthHeader ?? "" },
                set: { app.setAuthHeader($0, for: balance.id) }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12.5, design: .monospaced))

            Button("Paste Key") {
                if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                    app.setAuthHeader(clip, for: balance.id)
                }
            }
            .buttonStyle(PaperWhiteButtonStyle())
        }
        .padding(.leading, 38)
        .padding(.top, 2)
    }

    private var providerAPIKeyField: some View {
        let info = APIKeyProviderRegistry.info(for: balance.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                SecureField(app.hasStoredCredential(balance.id)
                            ? "API key saved — paste a new key to replace"
                            : "\(info?.displayName ?? balance.name) API key (\(info?.keyPlaceholder ?? "…"))", text: $apiKeyDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .onSubmit { saveProviderKeyDraft() }

                Button("Paste Key") {
                    if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                        app.setProviderAPIKey(clip, for: balance.id)
                    }
                }
                .buttonStyle(PaperWhiteButtonStyle())

                Button("Save Key") { saveProviderKeyDraft() }
                    .buttonStyle(PaperWhiteButtonStyle())
                    .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || app.inFlight.contains(balance.id))
            }
            if let help = info?.settingsHelp {
                Text(help)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let label = info?.workspaceIDLabel {
                HStack(spacing: 8) {
                    Image(systemName: "person.2.fill")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                    TextField(workspaceIDPlaceholder(label: label), text: $workspaceIDDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .onSubmit { saveProviderWorkspaceDraft() }
                    Button("Save \(label)") { saveProviderWorkspaceDraft() }
                        .buttonStyle(PaperWhiteButtonStyle())
                        .disabled(workspaceIDDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || app.inFlight.contains(balance.id))
                }
                if let help = info?.workspaceIDHelp {
                    Text(help)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.leading, 38)
        .padding(.top, 2)
    }

    private func workspaceIDPlaceholder(label: String) -> String {
        let info = APIKeyProviderRegistry.info(for: balance.id)
        if balance.id == XAIProvider.providerID, XAIProvider.isValidTeamID(balance.account) {
            return "\(label) saved — paste a new \(label) to replace"
        }
        return info?.workspaceIDPlaceholder ?? "Paste \(label)"
    }

    private func saveProviderKeyDraft() {
        let key = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        app.setProviderAPIKey(key, for: balance.id)
        apiKeyDraft = ""
    }

    private func saveProviderWorkspaceDraft() {
        let value = workspaceIDDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if app.setProviderWorkspaceID(value, for: balance.id) {
            workspaceIDDraft = ""
        }
    }
}

struct OnboardingView: View {
    @ObservedObject var app: APITrackerApp
    let onFinish: () -> Void
    @State private var step = 0
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var searchText = ""

    var filteredProviders: [Balance] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ordered = Balance.sortedByPopularity(Balance.initial)
        if query.isEmpty { return ordered }
        return ordered.filter { p in
            p.name.lowercased().contains(query) ||
            p.id.lowercased().contains(query) ||
            providerSubtitle(for: p.id).lowercased().contains(query)
        }
    }

    var allSelected: Bool {
        !app.balances.isEmpty && Balance.initial.allSatisfy { initB in app.balances.contains(where: { $0.id == initB.id }) }
    }

    var allFilteredSelected: Bool {
        let targets = filteredProviders
        guard !targets.isEmpty else { return false }
        return targets.allSatisfy { p in app.balances.contains(where: { $0.id == p.id }) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: BrandMark.appIconImage(size: 44))
                    .resizable()
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to API Tracker")
                        .font(.title2)
                        .fontWeight(.bold)
                    Text("Live API credit balances right in your menu bar.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                if step == 0 {
                    welcomeStep
                } else if step == 1 {
                    providersStep
                } else if step == 2 {
                    braveStep
                } else if step == 3 {
                    icloudStep
                } else {
                    preferencesStep
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            HStack {
                if step > 0 {
                    Button("Back") {
                        withAnimation(.easeInOut(duration: 0.2)) { step -= 1 }
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                }
                Spacer()
                if step < 4 {
                    Button("Continue") {
                        withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
                    }
                    .buttonStyle(PaperProminentButtonStyle())
                } else {
                    Button("Finish Setup") {
                        if login && SMAppService.mainApp.status != .enabled {
                            app.toggleLogin()
                        }
                        onFinish()
                    }
                    .buttonStyle(PaperProminentButtonStyle())
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 22)
            .background(Color(NSColor.windowBackgroundColor))
        }
        .frame(width: 540, height: 580)
    }

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Track Your Usage, Automatically")
                .font(.title3)
                .fontWeight(.bold)

            VStack(alignment: .leading, spacing: 14) {
                featureRow(icon: "chart.bar.xaxis", title: "Live Credit Gauges", description: "Monitor remaining balance and automatic 100% baseline usage across Vertex AI, Fireworks, Cerebras, Google AI Studio, Refuseless, Lutheos, Unaligned, Crowbot, and Heimdallm.")
                featureRow(icon: "shield.checkered", title: "Zero API Key Hassle", description: "API Tracker securely reads authenticated sessions from \(app.browserName) Browser directly on your device. No credentials ever leave your Mac.")
                featureRow(icon: "menubar.rectangle", title: "Flexible Menu Bar Display", description: "View all providers in a single compact merged gauge or separate icons for each provider.")
                featureRow(icon: "lock.shield", title: "100% Private & Local", description: "Zero telemetry or external servers. All credentials stay strictly in your local macOS Keychain.")
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)

            Text("Setup takes under a minute. Next, choose which providers you want to monitor.")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
        }
    }

    private var providersStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Select Providers to Monitor")
                        .font(.title3)
                        .fontWeight(.bold)
                    Text("Choose which natively supported providers to track in API Tracker.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                Button(allFilteredSelected ? "Deselect All" : "Select All") {
                    toggleSelectAll()
                }
                .buttonStyle(PaperWhiteButtonStyle())
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.secondary)
                    .font(.system(size: 13))
                TextField("Search providers…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.secondary)
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(NSColor.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            )

            ScrollView(.vertical, showsIndicators: true) {
                if filteredProviders.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 24))
                            .foregroundStyle(Color.secondary)
                        Text("No providers match \"\(searchText)\"")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    VStack(spacing: 8) {
                        ForEach(filteredProviders, id: \.id) { provider in
                            let isSelected = app.balances.contains(where: { $0.id == provider.id })
                            Button {
                                if isSelected {
                                    app.removeProvider(id: provider.id)
                                } else {
                                    app.addProvider(provider)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 16))
                                        .foregroundStyle(isSelected ? Paper.accent : Color.secondary)

                                    PaperProviderBadge(id: provider.id, name: provider.name, size: 28)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(provider.name)
                                            .font(.system(size: 14.5, weight: .semibold))
                                            .foregroundStyle(Color.primary)
                                        Text(providerSubtitle(for: provider.id))
                                            .font(.system(size: 12))
                                            .foregroundStyle(Color.secondary)
                                    }
                                    Spacer()

                                    if isSelected {
                                        Text("Selected")
                                            .font(.system(size: 11.5, weight: .bold))
                                            .foregroundStyle(Paper.accent)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(Paper.accent.opacity(0.12)))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(isSelected ? Paper.accent.opacity(0.06) : Color.primary.opacity(0.025))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(isSelected ? Paper.accent.opacity(0.25) : Color.primary.opacity(0.06), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.trailing, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                Text("\(app.balances.filter { b in Balance.initial.contains(where: { $0.id == b.id }) }.count) of \(Balance.initial.count) native providers selected")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                Spacer()
                Text("Custom endpoints can be added in Settings")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var braveStepPermissionNotice: some View {
        if app.isBraveAccessBlocked {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.orange)
                    Text("\(app.browserName) session access requires macOS permission.")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                }
                Text("Grant Full Disk Access or choose Folder Access Only for instant access.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                HStack(spacing: 8) {
                    Button(app.braveAccessKind == .fullDisk ? "Full Disk Access Granted ✓" : "Grant Full Disk Access") {
                        app.openFullDiskAccessSettings()
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                    .disabled(app.braveAccessKind == .fullDisk)

                    Button(app.braveAccessKind == .folder ? "Folder Access Active ✓" : "Folder Access Only") {
                        app.chooseBraveProfile()
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                    .disabled(app.braveAccessKind == .folder)

                    Divider()
                        .frame(height: 16)
                        .padding(.horizontal, 4)

                    Button("Relaunch API Tracker") {
                        app.relaunchApp()
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange.opacity(0.25), lineWidth: 1))
        }
    }

    private var braveStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect Your \(app.browserName) Browser")
                .font(.headline)
            Text("Select your \(app.browserName) profile and connect your active provider sessions in one click.")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(app.browserName) Profile")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Text(app.braveProfileStatus)
                            .font(.subheadline)
                            .foregroundStyle(app.isBraveAccessBlocked ? Color.orange : Color.secondary)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { app.selectedBraveProfileID },
                        set: { app.selectBraveProfile(id: $0) }
                    )) {
                        ForEach(app.availableBraveProfiles) { profile in
                            Text(profile.displayName).tag(profile.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 180)
                }

                braveStepPermissionNotice

                Divider().opacity(0.6)

                HStack {
                    Button {
                        app.connectAll()
                    } label: {
                        HStack(spacing: 6) {
                            if !app.inFlight.isEmpty {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text("Connect All from \(app.browserName)")
                        }
                    }
                    .buttonStyle(PaperProminentButtonStyle())
                    .disabled(!app.inFlight.isEmpty)

                    Spacer()

                    let connectedCount = app.balances.filter { app.isConnected($0.id) }.count
                    Text("\(connectedCount) of \(app.balances.count) connected")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 6) {
                    ForEach(app.balances, id: \.id) { balance in
                        HStack(spacing: 10) {
                            PaperProviderBadge(id: balance.id, name: balance.name, size: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(balance.name)
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                if !app.isConnected(balance.id),
                                   let status = app.providerStatus[balance.id],
                                   !status.isEmpty,
                                   status != "Connect in Settings" && status != "Not connected" && status != "Connecting…" {
                                    Text(status.contains("No signed-in") ? "Not signed in in \(app.browserName)" : status)
                                        .font(.subheadline)
                                        .foregroundStyle(Color.orange)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if app.inFlight.contains(balance.id) {
                                ProgressView().controlSize(.small)
                                Text("Connecting…")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.secondary)
                            } else if app.isConnected(balance.id) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.green)
                                Text(balance.baseline > 0 ? "100%: \(balance.baseline.formatted(.currency(code: "USD")))" : "Connected")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.secondary)
                            } else {
                                Button("Connect") {
                                    app.connect(balance.id)
                                }
                                .buttonStyle(PaperWhiteButtonStyle())
                                .controlSize(.small)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.025)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.06), lineWidth: 1))
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }


    private var icloudStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sync with iCloud Drive")
                    .font(.title3)
                    .fontWeight(.bold)
                Text("Keep your providers, baselines, browser sessions, and the iPhone widget synchronized privately across your Macs.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                icloudPermissionBanner

                Divider().opacity(0.6)

                Toggle("Enable iCloud Sync", isOn: Binding(
                    get: { app.iCloudSyncEnabled },
                    set: { app.setICloudSyncEnabled($0) }
                ))
                .font(.headline)

                if app.iCloudSyncEnabled {
                    Text("Your monitored providers and baselines stay up to date on every Mac you sign in to.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var icloudPermissionBanner: some View {
        let kind = app.iCloudAccessKind
        if kind == .fullDisk || kind == .folder || kind == .system {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.green)
                VStack(alignment: .leading, spacing: 1) {
                    Text("iCloud Drive Access Active")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Text(kind == .fullDisk ? "Full Disk Access granted" : (kind == .folder ? "Folder access granted" : "System iCloud Drive ready"))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                Button("Folder Access…") {
                    app.chooseICloudFolder()
                }
                .buttonStyle(PaperWhiteButtonStyle())
                .controlSize(.small)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.green.opacity(0.2), lineWidth: 1))
        } else if kind == .blocked {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.orange)
                    Text("iCloud Drive access requires macOS permission.")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                }
                Text("Grant Folder Access to your iCloud Drive folder for instant access, or grant Full Disk Access in macOS System Settings.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                HStack(spacing: 8) {
                    Button("Grant Folder Access") {
                        app.chooseICloudFolder()
                    }
                    .buttonStyle(PaperProminentButtonStyle())
                    .controlSize(.small)

                    Button("Open iCloud Settings") {
                        app.openICloudSettings()
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                    .controlSize(.small)

                    Button("Full Disk Access") {
                        app.openFullDiskAccessSettings()
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                    .controlSize(.small)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange.opacity(0.25), lineWidth: 1))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "icloud.slash")
                        .foregroundStyle(Color.orange)
                    Text("iCloud Drive is not enabled in macOS.")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                }
                Text("Turn on iCloud Drive in macOS System Settings, or choose a local folder to use for sync.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                HStack(spacing: 8) {
                    Button("Open iCloud Settings") {
                        app.openICloudSettings()
                    }
                    .buttonStyle(PaperProminentButtonStyle())
                    .controlSize(.small)

                    Button("Choose Folder…") {
                        app.chooseICloudFolder()
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                    .controlSize(.small)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange.opacity(0.25), lineWidth: 1))
        }
    }

    private var preferencesStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Configure Preferences")
                .font(.headline)

            VStack(alignment: .leading, spacing: 12) {
                Toggle("Start at Login", isOn: Binding(get: { login }, set: { _ in
                    app.toggleLogin(); login = SMAppService.mainApp.status == .enabled
                }))
                .font(.subheadline)

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Merge provider icons into a single menu bar item", isOn: Binding(get: { app.mergeIcons }, set: { app.setMergeIcons($0) }))
                        .font(.subheadline)
                    Text("Keeps your menu bar clean by displaying one compact status icon.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Sync with iCloud", isOn: Binding(
                        get: { app.iCloudSyncEnabled },
                        set: { app.setICloudSyncEnabled($0) }
                    ))
                    .font(.subheadline)
                    Text("Configured in the previous step: keeps providers, baselines, sessions, and the iPhone widget up to date across all your Macs.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Sort Providers")
                            .font(.subheadline)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { app.sortMode },
                            set: { app.setSortMode($0) }
                        )) {
                            ForEach(ProviderSortMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 240)
                    }
                    Text("Total Amount is selected by default to highlight your highest-balance providers.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.06), lineWidth: 1))

            Text("You can change these options anytime from Settings in the menu bar.")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
        }
    }

    private func toggleSelectAll() {
        let targets = filteredProviders
        if allFilteredSelected {
            for provider in targets {
                app.removeProvider(id: provider.id)
            }
        } else {
            for provider in targets {
                if !app.balances.contains(where: { $0.id == provider.id }) {
                    app.addProvider(provider)
                }
            }
        }
    }

    private func providerSubtitle(for id: String) -> String {
        switch id {
        case "vertex": return "Google Cloud Vertex AI & Billing Credits"
        case "fireworks": return "Fireworks AI Serverless Inference Balance"
        case "cerebras": return "Cerebras Inference Platform Credits"
        case "aistudio": return "Google AI Studio Developer Quota"
        case "crowbot": return "Crowbot Chat & API Credits"
        case "refuseless": return "Refuseless Balance"
        case "lutheos": return "Lutheos Private Inference Balance"
        case "unaligned": return "Unaligned Prepaid API Balance (API key)"
        case "yeta": return "Yeta Prepaid Gateway Credit"
        case "heimdallm": return "Heimdallm AI Platform Credits"
        case "openrouter": return "OpenRouter Account Credits (API key)"
        case "deepseek": return "DeepSeek Platform API Balance (API key)"
        case "xai": return "xAI Developer Platform Prepaid Balance (Management key)"
        case "fal": return "fal Account Credits (API key)"
        case "moonshot": return "Kimi / Moonshot Open Platform Balance (API key)"
        case "together": return "Together AI Console Credit Balance (browser session)"
        case "siliconflow": return "SiliconFlow International Balance (API key)"
        default: return "API Balance & Credit Monitor"
        }
    }

    private func featureRow(icon: String, title: String, description: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Paper.accent)
                .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body)
                    .fontWeight(.semibold)
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

public enum AFMWorkflowState: Equatable {
    case idle
    case analyzing(source: String)
    case draftReady(AFMDetectedDraft)
    case succeeded(message: String)
    case failed(error: String)

    public var isAnalyzing: Bool {
        if case .analyzing = self { return true }
        return false
    }
}

enum SettingsSectionTab: String, CaseIterable, Identifiable {
    case general = "general"
    case icloud = "icloud"
    case providers = "providers"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .icloud: return "iCloud Sync"
        case .providers: return "Providers"
        }
    }
}

struct SettingsPane: View {
    @ObservedObject var app: APITrackerApp
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var icloud = ICloudSync.shared
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var draggedBalance: Balance?
    @State private var showAFMPanel = true
    @State private var showManageProvidersSheet = false
    @State private var selectedSettingsTab: SettingsSectionTab = .general
    @State private var providerURLInput = ""
    @State private var afmSuccessMessage: String? = nil
    @State private var afmInput = ""
    @State private var isAnalyzingAFM = false
    @State private var afmError: String? = nil
    @State private var afmDraft: AFMDetectedDraft? = nil
    @State private var showRawInput = false

    var allNativeSelected: Bool {
        Balance.initial.allSatisfy { initB in app.balances.contains(where: { $0.id == initB.id }) }
    }

    var providersCardTitle: String {
        let paused = app.balances.count - app.activeBalances.count
        if paused > 0 {
            return "Monitored Providers (\(app.activeBalances.count) active, \(paused) paused)"
        }
        return "Monitored Providers (\(app.balances.count))"
    }

    private var settingsTabBar: some View {
        HStack(spacing: 4) {
            ForEach(SettingsSectionTab.allCases) { tab in
                let selected = selectedSettingsTab == tab
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { selectedSettingsTab = tab }
                } label: {
                    Text(tab.title)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(selected ? Paper.accent : Color.clear)
                )
                .accessibilityIdentifier("settings-tab-\(tab.rawValue)")
                .accessibilityLabel(tab.title)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
            // MARK: - Header
            HStack(alignment: .center) {
                HStack(spacing: 10) {
                    Image(nsImage: BrandMark.appIconImage(size: 32)).resizable().frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("API Tracker").font(.title3).fontWeight(.bold).foregroundStyle(Color.primary).lineLimit(1)
                        let versionStr = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? updater.currentVersion
                        Text("v\(versionStr)")
                            .font(.subheadline).foregroundStyle(Color.secondary)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                Spacer()
                Button {
                    app.showChangelog()
                } label: {
                    Label("Changelog…", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(PaperWhiteButtonStyle())

                Button {
                    app.showOnboarding()
                } label: {
                    Label("Welcome Tour…", systemImage: "sparkles")
                }
                .buttonStyle(PaperWhiteButtonStyle())

                Button {
                    Task { await updater.checkForUpdates(manual: true) }
                } label: {
                    HStack(spacing: 6) {
                        if updater.isChecking {
                            ProgressView().controlSize(.small)
                            Text("Checking…")
                        } else {
                            Image(systemName: updater.updateAvailable ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath")
                            Text(updater.updateAvailable ? "Update Available!" : "Check for Updates…")
                        }
                    }
                    .frame(minWidth: 140)
                }
                .buttonStyle(PaperWhiteButtonStyle())
                .disabled(updater.isChecking || updater.isInstalling)
            }

            if updater.updateAvailable, let ver = updater.latestVersion {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.title3)
                        .foregroundStyle(Paper.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        let bannerTitle = updater.isSemverNewerAvailable ? "API Tracker v\(ver) is available!" : "Refreshed build of API Tracker v\(ver) is available!"
                        Text(bannerTitle)
                            .font(.headline)
                            .fontWeight(.bold)
                        Text(updater.statusMessage)
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer()
                    Button("View Release Notes & Install…") {
                        updater.showUpdateWindow()
                    }
                    .buttonStyle(PaperProminentButtonStyle())
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Paper.accent.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Paper.accent.opacity(0.25), lineWidth: 1))
            }

            settingsTabBar

            if selectedSettingsTab == .general {
            // MARK: - General Preferences Card
            VStack(alignment: .leading, spacing: 14) {
                Text("General Preferences")
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(Color.primary)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Start at Login", isOn: Binding(get: { login }, set: { _ in
                        app.toggleLogin(); login = SMAppService.mainApp.status == .enabled
                    }))
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    Text("Launch API Tracker automatically whenever you log into your Mac.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }

                Divider().opacity(0.6)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Merge provider icons", isOn: Binding(get: { app.mergeIcons }, set: { app.setMergeIcons($0) }))
                        .font(.body)
                        .foregroundStyle(Color.primary)
                    Text("Use one menu-bar item and switch providers inside its menu.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
            } else if selectedSettingsTab == .icloud {

            // MARK: - iCloud Sync Card
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "icloud.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Paper.accent)
                    Text("iCloud Sync")
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(Color.primary)
                    Spacer()
                    // Permission badge
                    icloudPermissionBadge
                    if !icloud.isAvailable {
                        HStack(spacing: 4) {
                            Circle().fill(Color.orange).frame(width: 6, height: 6)
                            Text("Unavailable")
                                .font(.system(size: 11.5, weight: .bold))
                        }
                        .foregroundStyle(Color.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.orange.opacity(0.12)))
                    } else if icloud.isEnabled {
                        HStack(spacing: 4) {
                            if icloud.isSyncing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Circle().fill(Color.green).frame(width: 6, height: 6)
                            }
                            Text(icloud.isSyncing ? "Syncing…" : "Active")
                                .font(.system(size: 11.5, weight: .bold))
                        }
                        .foregroundStyle(Color.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.green.opacity(0.12)))
                    } else {
                        Text("Off")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.secondary.opacity(0.12)))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Sync with iCloud", isOn: Binding(
                        get: { icloud.isEnabled },
                        set: { app.setICloudSyncEnabled($0) }
                    ))
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    .disabled(!icloud.isAvailable)

                    Text("Keep your providers, custom endpoints, baseline targets, and sessions synchronized across all your Macs via iCloud Drive.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }

                icloudPermissionActions

                if icloud.isEnabled {
                    Divider().opacity(0.6)

                    scriptableSection

                    Divider().opacity(0.6)

                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(icloud.statusMessage)
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        Button {
                            app.syncICloudNow()
                        } label: {
                            HStack(spacing: 5) {
                                if icloud.isSyncing {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                                Text("Sync Now")
                            }
                        }
                        .buttonStyle(PaperWhiteButtonStyle())
                        .disabled(icloud.isSyncing || !icloud.isAvailable)
                    }
                }

                if !icloud.isAvailable {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.orange)
                        Text("iCloud Drive is not available. Turn on iCloud Drive in macOS System Settings to synchronize across devices.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.10)))
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
            } else {

            browserSessionCard

            // MARK: - Providers Card
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(providersCardTitle)
                            .font(.title3)
                            .fontWeight(.bold)
                            .foregroundStyle(Color.primary)
                        Text("Drag a row or use ▲▼ to reorder this list and the popover tabs. Menu bar icon placement is managed by your menu bar app (Thaw, Bartender, Ice). Switch a provider off to pause it without deleting its settings. 100% baseline updates automatically from payments.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer()

                    Button(allNativeSelected ? "Deselect All" : "Select All") {
                        if allNativeSelected {
                            for b in Balance.initial { app.removeProvider(id: b.id) }
                        } else {
                            for b in Balance.initial {
                                if !app.balances.contains(where: { $0.id == b.id }) {
                                    app.addProvider(b)
                                }
                            }
                        }
                    }
                    .buttonStyle(PaperWhiteButtonStyle())

                    Button {
                        showManageProvidersSheet = true
                    } label: {
                        Label("Select Providers…", systemImage: "checklist")
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                }

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sort Providers")
                            .font(.body)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.primary)
                        Text("Rearrange providers manually or sort them automatically across menus.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { app.sortMode },
                        set: { app.setSortMode($0) }
                    )) {
                        ForEach(ProviderSortMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 150)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.025)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.06), lineWidth: 1))

                // MARK: - Providers List
                VStack(alignment: .leading, spacing: 8) {
                    if app.balances.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "tray")
                                .font(.system(size: 32))
                                .foregroundStyle(Color.secondary)
                            Text("No providers added yet.")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                            Button("Select Providers to Add…") {
                                showManageProvidersSheet = true
                            }
                            .buttonStyle(PaperProminentButtonStyle())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    } else {
                        ForEach(Array(app.balances.enumerated()), id: \.element.id) { index, balance in
                            ProviderSettingsRow(app: app, index: index, balance: balance, draggedBalance: $draggedBalance)
                        }
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)

            // MARK: - AFM / Custom Provider Card
            VStack(alignment: .leading, spacing: 10) {
                DisclosureGroup(isExpanded: $showAFMPanel) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center, spacing: 6) {
                            Text("Use Apple's local AI model to add an unsupported provider.")
                                .font(.subheadline)
                                .foregroundStyle(Color.primary)

                            Text("alpha")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.18))
                                .foregroundStyle(Color.blue)
                                .clipShape(Capsule())
                        }

                        HStack(spacing: 8) {
                            TextField("Provider URL (e.g. https://venice.ai/settings/api)", text: $providerURLInput)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit {
                                    runAutoAdd()
                                }

                            Button {
                                runAutoAdd()
                            } label: {
                                if isAnalyzingAFM {
                                    ProgressView().controlSize(.small)
                                    Text("Detecting…")
                                } else {
                                    Label("Add and open", systemImage: "arrow.up.right.square")
                                }
                            }
                            .buttonStyle(PaperProminentButtonStyle())
                            .disabled(providerURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAnalyzingAFM)
                        }

                        if let success = afmSuccessMessage {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
                                Text(success).font(.subheadline).foregroundStyle(Color.primary)
                            }
                            .padding(8)
                            .background(Color.green.opacity(0.12))
                            .cornerRadius(6)
                        }

                        if let error = afmError {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.red)
                                Text(error).font(.subheadline).foregroundStyle(Color.red)
                            }
                            .padding(6)
                        }

                        DisclosureGroup("Advanced: Paste cURL or JSON response directly", isExpanded: $showRawInput) {
                            VStack(alignment: .leading, spacing: 8) {
                                TextEditor(text: $afmInput)
                                    .font(.system(.subheadline, design: .monospaced))
                                    .frame(height: 50)
                                    .padding(4)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25), lineWidth: 1))

                                Button("Analyze with AFM") {
                                    runRawInputAdd()
                                }
                                .buttonStyle(PaperProminentButtonStyle())
                                .disabled(afmInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAnalyzingAFM)

                                if afmDraft != nil {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("Detected Configuration")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(Color.primary)

                                        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                                            GridRow {
                                                Text("Name:").font(.subheadline).foregroundStyle(Color.primary)
                                                TextField("Provider Name", text: Binding(
                                                    get: { afmDraft?.name ?? "" },
                                                    set: { afmDraft?.name = $0 }
                                                ))
                                                .textFieldStyle(.roundedBorder)
                                            }
                                            GridRow {
                                                Text("Endpoint:").font(.subheadline).foregroundStyle(Color.primary)
                                                TextField("Endpoint URL", text: Binding(
                                                    get: { afmDraft?.endpoint ?? "" },
                                                    set: { afmDraft?.endpoint = $0 }
                                                ))
                                                .textFieldStyle(.roundedBorder)
                                            }
                                            GridRow {
                                                Text("JSON Key:").font(.subheadline).foregroundStyle(Color.primary)
                                                TextField("JSON Path", text: Binding(
                                                    get: { afmDraft?.jsonPath ?? "" },
                                                    set: { afmDraft?.jsonPath = $0 }
                                                ))
                                                .textFieldStyle(.roundedBorder)
                                            }
                                            GridRow {
                                                Text("Balance:").font(.subheadline).foregroundStyle(Color.primary)
                                                HStack {
                                                    TextField("Detected Balance", value: Binding(
                                                        get: { afmDraft?.detectedBalance ?? 0 },
                                                        set: { afmDraft?.detectedBalance = $0 }
                                                    ), format: .number)
                                                    .textFieldStyle(.roundedBorder)
                                                    .frame(width: 80)
                                                    Text("100% Baseline:").font(.subheadline).foregroundStyle(Color.primary)
                                                    TextField("100% Baseline", value: Binding(
                                                        get: { afmDraft?.baseline ?? 0 },
                                                        set: { afmDraft?.baseline = $0 }
                                                    ), format: .number)
                                                    .textFieldStyle(.roundedBorder)
                                                    .frame(width: 80)
                                                }
                                            }
                                            GridRow {
                                                Text("API Key:").font(.subheadline).foregroundStyle(Color.primary)
                                                TextField("Bearer Token / Key (optional)", text: Binding(
                                                    get: { afmDraft?.authHeader ?? "" },
                                                    set: { afmDraft?.authHeader = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                                                ))
                                                .textFieldStyle(.roundedBorder)
                                            }
                                        }

                                        HStack {
                                            Button("Save & Add to API Tracker") {
                                                if let finalDraft = afmDraft {
                                                    app.addCustomProvider(finalDraft)
                                                    withAnimation {
                                                        showRawInput = false
                                                        afmInput = ""
                                                        afmDraft = nil
                                                    }
                                                }
                                            }
                                            .buttonStyle(PaperProminentButtonStyle())
                                        }
                                        .padding(.top, 4)
                                    }
                                    .padding(10)
                                    .background(Color.primary.opacity(0.04))
                                    .cornerRadius(8)
                                }
                            }
                            .padding(.top, 4)
                        }
                        .font(.subheadline)
                        .foregroundStyle(Color.primary)
                    }
                    .padding(.top, 4)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.subheadline)
                            .foregroundStyle(Paper.accent)
                        Text("Add Custom / Unsupported Provider (Apple Local AI)")
                            .font(.subheadline)
                            .fontWeight(.medium)
                    }
                    .foregroundStyle(Color.primary)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)

            Divider().opacity(0.6)

            HStack {
                Text("100% reference is automatic from your last payment or grant. Click reference to customize.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                Spacer()
            }
            }
            }
            .padding(20)
        }
        .background(Color(NSColor.windowBackgroundColor))
        .frame(minWidth: 560, maxWidth: .infinity, minHeight: 620, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $showManageProvidersSheet) {
            ManageProvidersSheet(app: app)
        }
        .onAppear {
            app.refreshBraveProfiles()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            app.refreshBraveProfiles()
        }
    }

    @ViewBuilder
    private var scriptableSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Sync with iPhone (Scriptable Widget)", isOn: Binding(
                get: { app.isScriptableSyncEnabled },
                set: { app.setScriptableSyncEnabled($0) }
            ))
            .font(.body)
            .foregroundStyle(Color.primary)

            Text("Mirrors your live AI quota and balance snapshots to iCloud for the Scriptable iPhone widget.")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)

            if app.isScriptableSyncEnabled {
                VStack(alignment: .leading, spacing: 6) {
                    Text("iPhone Setup Instructions:")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.primary)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("1. Install the free Scriptable app from the App Store on your iPhone.")
                        Text("2. Open Scriptable on your iPhone — API Tracker will already appear in your scripts via iCloud.")
                        Text("3. Add a Scriptable widget to your iPhone Home Screen (Small, Medium, or Large).")
                        Text("4. Long press the widget, choose Edit Widget, and pick API Tracker as the script.")
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondary)

                    if let dir = icloud.scriptableDocumentsDirectoryURL {
                        Button("Reveal Script in Finder") {
                            NSWorkspace.shared.selectFile(dir.appendingPathComponent("API Tracker.js").path, inFileViewerRootedAtPath: dir.path)
                        }
                        .buttonStyle(PaperWhiteButtonStyle())
                        .padding(.top, 2)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.025)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.06), lineWidth: 1))
                .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var icloudPermissionBadge: some View {
        let kind = app.iCloudAccessKind
        if kind == .fullDisk {
            HStack(spacing: 5) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Text("Full Disk Access")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.green)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.green.opacity(0.12)))
        } else if kind == .folder {
            HStack(spacing: 5) {
                Circle().fill(Color.blue).frame(width: 6, height: 6)
                Text("Folder Access")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.blue)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.blue.opacity(0.12)))
        } else if kind == .system {
            HStack(spacing: 5) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Text("System iCloud")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.green)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.green.opacity(0.12)))
        } else if kind == .blocked {
            HStack(spacing: 5) {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                Text("Action Required")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.orange)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.orange.opacity(0.12)))
        } else {
            HStack(spacing: 5) {
                Circle().fill(Color.secondary).frame(width: 6, height: 6)
                Text("Disabled")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
        }
    }

    @ViewBuilder
    private var icloudPermissionActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if app.isICloudAccessBlocked {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.orange)
                    Text("iCloud Drive access requires macOS permission.")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                }
                Text("Grant Folder Access to your iCloud Drive folder for instant, permanent access, or grant Full Disk Access in macOS System Settings.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }

            HStack(spacing: 8) {
                Button(app.iCloudAccessKind == .fullDisk ? "Full Disk Access ✓" : "Grant Full Disk Access") {
                    app.openFullDiskAccessSettings()
                }
                .buttonStyle(PaperWhiteButtonStyle())
                .disabled(app.iCloudAccessKind == .fullDisk)

                Button(app.iCloudAccessKind == .folder ? "Folder Access ✓" : "Folder Access Only") {
                    app.chooseICloudFolder()
                }
                .buttonStyle(PaperWhiteButtonStyle())
                .disabled(app.iCloudAccessKind == .folder)

                Button("Open iCloud Settings") {
                    app.openICloudSettings()
                }
                .buttonStyle(PaperWhiteButtonStyle())

                Spacer()

                Button("Check Access") {
                    app.refreshICloudAccess()
                }
                .buttonStyle(PaperWhiteButtonStyle())
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(app.isICloudAccessBlocked ? Color.orange.opacity(0.10) : Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(app.isICloudAccessBlocked ? Color.orange.opacity(0.25) : Color.primary.opacity(0.06), lineWidth: 1))
    }

    @ViewBuilder
    private var browserAccessBadge: some View {
        if app.isBraveAccessBlocked {
            HStack(spacing: 5) {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                Text("Action Required")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.orange)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.orange.opacity(0.12)))
        } else if app.braveAccessKind == .fullDisk {
            HStack(spacing: 5) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Text("Full Disk Access")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.green)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.green.opacity(0.12)))
        } else {
            HStack(spacing: 5) {
                Circle().fill(Color.blue).frame(width: 6, height: 6)
                Text("Folder Access")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.blue)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.blue.opacity(0.12)))
        }
    }

    @ViewBuilder
    private var browserBlockedWarning: some View {
        if app.isBraveAccessBlocked {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.orange)
                    Text("\(app.browserName) session access requires macOS permission.")
                        .font(.headline)
                        .fontWeight(.semibold)
                }
                Text("If you already turned Full Disk Access ON in macOS System Settings, click Relaunch API Tracker to apply. You can also use Folder Access Only for instant, permanent access without System Settings.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                HStack(spacing: 8) {
                    Button(app.braveAccessKind == .fullDisk ? "Full Disk Access Granted ✓" : "Grant Full Disk Access") {
                        app.openFullDiskAccessSettings()
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                    .disabled(app.braveAccessKind == .fullDisk)

                    Button(app.braveAccessKind == .folder ? "Folder Access Active ✓" : "Folder Access Only") {
                        app.chooseBraveProfile()
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                    .disabled(app.braveAccessKind == .folder)

                    Divider()
                        .frame(height: 16)
                        .padding(.horizontal, 4)

                    Button("Relaunch API Tracker") {
                        app.relaunchApp()
                    }
                    .buttonStyle(PaperWhiteButtonStyle())
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange.opacity(0.25), lineWidth: 1))
        }
    }

    @ViewBuilder
    private var browserSessionActions: some View {
        let allConnected = !app.inFlight.isEmpty || app.activeBalances.allSatisfy { app.isConnected($0.id) }
        HStack(spacing: 8) {
            Button(app.braveAccessKind == .fullDisk ? "Full Disk Access ✓" : "Grant Full Disk Access") {
                app.openFullDiskAccessSettings()
            }
            .buttonStyle(PaperWhiteButtonStyle())
            .disabled(app.braveAccessKind == .fullDisk)

            Button(app.braveAccessKind == .folder ? "Folder Access ✓" : "Folder Access Only") {
                app.chooseBraveProfile()
            }
            .buttonStyle(PaperWhiteButtonStyle())
            .disabled(app.braveAccessKind == .folder)

            Button("Relaunch") {
                app.relaunchApp()
            }
            .buttonStyle(PaperWhiteButtonStyle())

            Spacer()

            Button {
                app.connectAll()
            } label: {
                HStack(spacing: 5) {
                    if !app.inFlight.isEmpty {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text("Connect All")
                }
            }
            .buttonStyle(PaperProminentButtonStyle())
            .disabled(allConnected)
        }
    }

    @ViewBuilder
    private var browserSessionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "globe")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Paper.accent)
                Text("\(app.browserName) Browser Session")
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(Color.primary)
                Spacer()
                browserAccessBadge
            }

            browserBlockedWarning

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Active Profile")
                        .font(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.primary)
                    Text(app.braveProfileStatus)
                        .font(.subheadline)
                        .foregroundStyle(app.isBraveAccessBlocked ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Picker("", selection: Binding(
                    get: { app.selectedBraveProfileID },
                    set: { app.selectBraveProfile(id: $0) }
                )) {
                    ForEach(app.availableBraveProfiles) { profile in
                        Text(profile.displayName).tag(profile.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 180)
            }

            Divider().opacity(0.6)

            browserSessionActions
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
    }

    private func setAFMState(_ newState: AFMWorkflowState) {
        switch newState {
        case .idle:
            self.isAnalyzingAFM = false
            self.afmError = nil
            self.afmSuccessMessage = nil
            self.afmDraft = nil
        case .analyzing:
            self.isAnalyzingAFM = true
            self.afmError = nil
            self.afmSuccessMessage = nil
        case .draftReady(let draft):
            self.isAnalyzingAFM = false
            self.afmDraft = draft
            self.afmError = nil
            self.afmSuccessMessage = nil
        case .succeeded(let msg):
            self.isAnalyzingAFM = false
            self.afmSuccessMessage = msg
            self.afmError = nil
            self.afmDraft = nil
        case .failed(let err):
            self.isAnalyzingAFM = false
            self.afmError = err
            self.afmSuccessMessage = nil
            self.afmDraft = nil
        }
    }

    private func runAutoAdd() {
        let input = providerURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        guard AFMProviderExtractor.normalizedProviderURL(input) != nil else {
            setAFMState(.failed(error: "Enter a valid provider URL, for example https://venice.ai/settings/api."))
            return
        }
        setAFMState(.analyzing(source: input))

        Task {
            let clipboard = NSPasteboard.general.string(forType: .string)
            let (draft, dashboardURL, _) = await AFMProviderExtractor.autoAddProvider(
                url: input,
                clipboardText: clipboard,
                openBrowser: true
            )
            await MainActor.run {
                app.addCustomProvider(draft)
                setAFMState(.succeeded(message: "Added \(draft.name)! Opened dashboard (\(dashboardURL)) in browser."))
                self.providerURLInput = ""
            }
        }
    }

    private func runRawInputAdd() {
        let input = afmInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        setAFMState(.analyzing(source: "rawInput"))
        Task {
            do {
                let draft = try AFMProviderExtractor.extract(from: input)
                await MainActor.run {
                    setAFMState(.draftReady(draft))
                }
            } catch {
                await MainActor.run {
                    setAFMState(.failed(error: error.localizedDescription))
                }
            }
        }
    }
}
