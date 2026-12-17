import AppKit
import SwiftUI

// MARK: - Paper Design System
//
// Shared with the other 0xCosmosly menu bar apps (Monitor Control Sync, Spelling Helper):
// white cards with a hairline border, 7pt-radius controls, system blue as the single accent,
// semantic green/orange pills (0xCosmosly Paper Design System).

enum Paper {
    static let accent = Color(nsColor: .systemBlue)
    static let success = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let hairline = Color.primary.opacity(0.08)
    static let tileStroke = Color(red: 209 / 255, green: 209 / 255, blue: 214 / 255)
}

struct PaperCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Paper.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
    }
}

struct PaperWhiteButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isEnabled ? Color.primary : Color(NSColor.secondaryLabelColor))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color(NSColor.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(Color.primary.opacity(isEnabled ? 0.15 : 0.10), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.75 : 1.0)
            .contentShape(Rectangle())
    }
}

struct PaperPillButtonStyle: ButtonStyle {
    var tintColor: Color = Paper.accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(tintColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(tintColor.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(tintColor.opacity(0.24), lineWidth: 0.5)
            )
            .opacity(configuration.isPressed ? 0.75 : 1.0)
            .contentShape(Rectangle())
    }
}

struct PaperProminentButtonStyle: ButtonStyle {
    var tintColor: Color = Paper.accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isEnabled ? Color.white : Color(NSColor.secondaryLabelColor))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isEnabled ? tintColor : Color(NSColor.separatorColor).opacity(0.35))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isEnabled ? Color.clear : Color.primary.opacity(0.12), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.8 : 1.0)
            .contentShape(Rectangle())
    }
}
