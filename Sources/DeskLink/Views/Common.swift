import AppKit
import DeskLinkCore
import SwiftUI

// MARK: Connection state presentation

extension DesktopController.ConnState {
    var color: Color {
        switch self {
        case .connected: return .green
        case .connecting, .retrying: return .orange
        case .authError, .error: return .red
        case .idle: return .gray
        }
    }

    var shortText: String {
        switch self {
        case .idle: return "Offline"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .retrying: return "Reconnecting"
        case .authError: return "Login failed"
        case .error: return "Error"
        }
    }

    var isAuthOrError: Bool {
        switch self {
        case .authError, .error: return true
        default: return false
        }
    }
}

struct StatusDot: View {
    let state: DesktopController.ConnState
    var size: CGFloat = 9

    var body: some View {
        ZStack {
            if state == .connected {
                Circle().fill(state.color.opacity(0.25)).frame(width: size + 6, height: size + 6)
            }
            Circle().fill(state == .idle ? Color.gray.opacity(0.45) : state.color).frame(width: size, height: size)
        }
        .frame(width: size + 6, height: size + 6)
        .help(Self.describe(state))
    }

    static func describe(_ state: DesktopController.ConnState) -> String {
        switch state {
        case .idle: return "Not connected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case let .retrying(reason, at):
            return "Retrying \(at.formatted(.relative(presentation: .named))) — \(reason)"
        case let .authError(msg): return msg
        case let .error(msg): return msg
        }
    }
}

struct StatePill: View {
    let state: DesktopController.ConnState

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(state == .idle ? Color.gray.opacity(0.6) : state.color).frame(width: 7, height: 7)
            Text(state.shortText)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill((state == .idle ? Color.gray : state.color).opacity(0.14)))
        .foregroundStyle(state == .idle ? Color.secondary : state.color)
        .help(StatusDot.describe(state))
    }
}

struct ForwardStatusDot: View {
    let active: Bool
    let error: String?

    var body: some View {
        Circle()
            .fill(error != nil ? Color.red : (active ? Color.green : Color.gray.opacity(0.4)))
            .frame(width: 8, height: 8)
            .help(error ?? (active ? "Active" : "Inactive"))
    }
}

// MARK: Small building blocks

struct Badge: View {
    let text: String
    var icon: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon) }
            Text(text).lineLimit(1)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(tint.opacity(0.12)))
    }
}

struct Chip: View {
    let text: String
    var icon: String?
    var active = false

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.caption2) }
            Text(text).lineLimit(1)
        }
        .font(.caption.monospaced())
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(active ? Color.green.opacity(0.14) : Color.secondary.opacity(0.1)))
        .foregroundStyle(active ? Color.green : Color.primary)
    }
}

struct StatTile: View {
    let icon: String
    let value: String
    let label: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.14)))
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .cardBackground()
    }
}

struct CardBackground: ViewModifier {
    var highlighted = false

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(highlighted ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: highlighted ? 1.5 : 1))
            .shadow(color: .black.opacity(0.04), radius: 2, y: 1)
    }
}

extension View {
    func cardBackground(highlighted: Bool = false) -> some View { modifier(CardBackground(highlighted: highlighted)) }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.title3.weight(.semibold))
            if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            Spacer()
        }
    }
}

/// Wraps children onto new lines, like chips in a tag field.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxWidth { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}

// MARK: Shared actions

enum QuickActions {
    /// Runs a plain `ssh` login in Terminal, where it can ask for a key passphrase or confirm a new host key.
    /// Coming back to DeskLink retries desktops whose login failed.
    static func tryLogin(host: String) {
        let done = shellQuote("echo; echo \"Logged in to $(hostname). Close this window; DeskLink reconnects when you switch back.\"")
        TerminalLauncher.openLocal(command: "ssh \(shellQuote(host)) \(done)", shell: "zsh", tag: "ssh-login", env: [:])
    }
}

/// Opens the Files window with a new tab on the given location (Files stays its own window).
struct BrowseFilesButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    let location: FSLocation
    var label = "Files"
    var iconOnly = false

    var body: some View {
        Button {
            app.files.newTab(place: Place(location: location, path: ""))
            openWindow(id: "files")
            NSApp.activate(ignoringOtherApps: true)
        } label: {
            if iconOnly { Image(systemName: "folder") } else { Label(label, systemImage: "folder") }
        }
        .help("Browse in the Files window")
    }
}
