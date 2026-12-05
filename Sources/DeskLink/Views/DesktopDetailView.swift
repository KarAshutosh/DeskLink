import DeskLinkCore
import SwiftUI

struct DesktopDetailView: View {
    enum Section: String, CaseIterable, Identifiable {
        case sessions = "Sessions", ports = "Ports", mount = "Mount"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .sessions: return "terminal"
            case .ports: return "arrow.left.arrow.right"
            case .mount: return "externaldrive"
            }
        }
    }

    @Environment(AppModel.self) private var model
    let desktop: Desktop
    let controller: DesktopController
    var onRemove: () -> Void
    @State private var section: Section = .sessions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
            banner
            Picker("", selection: $section) {
                ForEach(Section.allCases) { s in
                    Label(title(s), systemImage: s.icon).tag(s)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 420)
            .padding(.horizontal, 20).padding(.bottom, 12)
            Divider()
            Group {
                switch section {
                case .sessions: SessionsTab(desktop: desktop, controller: controller)
                case .ports: ForwardsTab(desktop: desktop, controller: controller)
                case .mount: FilesTab(desktop: desktop, controller: controller)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(desktop.label)
    }

    private func title(_ s: Section) -> String {
        switch s {
        case .sessions: return controller.runningSessions.isEmpty ? "Sessions" : "Sessions (\(controller.runningSessions.count))"
        case .ports: return desktop.forwards.isEmpty ? "Ports" : "Ports (\(controller.activeForwards.count)/\(desktop.forwards.count))"
        case .mount: return "Mount"
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 26))
                .foregroundStyle(controller.state == .idle ? Color.secondary : controller.state.color)
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: 12).fill(controller.state.color.opacity(0.12)))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(desktop.label).font(.title2.weight(.semibold))
                    StatePill(state: controller.state)
                }
                HStack(spacing: 6) {
                    Text(desktop.host).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Spacer()
            Button { controller.openShell() } label: { Label("Terminal", systemImage: "terminal") }
                .help("Open a shell on this desktop in Terminal")
            BrowseFilesButton(location: .desktop(desktop.id))
            if controller.state == .idle || controller.state.isAuthOrError {
                Button { controller.connect() } label: { Label("Connect", systemImage: "bolt.horizontal") }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("k")
            } else {
                Button { controller.disconnect() } label: { Label("Disconnect", systemImage: "bolt.horizontal.circle") }
            }
            Menu {
                Toggle("Connect at Launch", isOn: Binding(
                    get: { desktop.autoConnect }, set: { model.setAutoConnect(desktop.id, $0) }))
                Button("Copy Hostname") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(desktop.host, forType: .string)
                }
                Divider()
                Button("Remove Desktop…", role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .controlSize(.large)
    }

    @ViewBuilder
    private var banner: some View {
        switch controller.state {
        case let .authError(msg):
            Banner(icon: "key.slash", color: .red, title: "SSH login failed",
                   detail: msg) {
                Button("Log In…") { QuickActions.tryLogin(host: desktop.host) }
                Button("Retry") { controller.connect() }
            }
        case let .retrying(reason, at):
            Banner(icon: "arrow.triangle.2.circlepath", color: .orange,
                   title: "Reconnecting \(at.formatted(.relative(presentation: .named)))", detail: reason) {
                Button("Retry Now") { controller.connect() }
            }
        case let .error(msg):
            Banner(icon: "exclamationmark.triangle", color: .red, title: "Couldn't connect", detail: msg) {
                Button("Retry") { controller.connect() }
            }
        default:
            EmptyView()
        }
    }
}

struct Banner<Actions: View>: View {
    let icon: String
    let color: Color
    let title: String
    var detail: String = ""
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
                }
            }
            Spacer()
            HStack { actions }.controlSize(.small)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.3)))
        .padding(.horizontal, 20).padding(.bottom, 12)
    }
}
