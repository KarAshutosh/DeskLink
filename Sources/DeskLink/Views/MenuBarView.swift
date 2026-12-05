import DeskLinkCore
import SwiftUI

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FavouritePluginsSection()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Desktops").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(model.desktops) { d in
                            if let c = model.controller(d.id) { MenuDesktopRow(desktop: d, controller: c) }
                        }
                        if model.desktops.isEmpty {
                            Text("No desktops yet.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: 560)
            Divider()
            footer
        }
        .frame(width: 380)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                .font(.title3).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("DeskLink").font(.headline)
                Text("\(model.connectedCount) of \(model.desktops.count) connected · \(model.sessionCount) sessions · \(model.activeForwardCount) ports")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.controllers.values.contains(where: { $0.state == .idle || $0.state.isAuthOrError }) {
                Button("Connect All") { model.connectAll() }.controlSize(.small)
            }
        }
        .padding(12)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button {
                model.sidebar = .overview
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            } label: { Label("Open DeskLink", systemImage: "macwindow") }
            Button {
                openWindow(id: "files")
                NSApp.activate(ignoringOtherApps: true)
            } label: { Label("Files", systemImage: "folder") }
            Spacer()
            Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
}

struct MenuDesktopRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let desktop: Desktop
    let controller: DesktopController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusDot(state: controller.state)
                VStack(alignment: .leading, spacing: 0) {
                    Text(desktop.label).font(.callout.weight(.medium)).lineLimit(1)
                    Text(model.summary(desktop)).font(.caption2)
                        .foregroundStyle(controller.state.isAuthOrError ? Color.red : Color.secondary).lineLimit(1)
                }
                Spacer()
                if case .authError = controller.state {
                    Button("Log In…") { QuickActions.tryLogin(host: desktop.host) }.controlSize(.small)
                }
                Group {
                    Button { controller.openShell() } label: { Image(systemName: "terminal") }
                        .help("Open a shell in Terminal")
                    BrowseFilesButton(location: .desktop(desktop.id), iconOnly: true)
                    Button {
                        if controller.state == .idle || controller.state.isAuthOrError { controller.connect() }
                        else { controller.disconnect() }
                    } label: {
                        Image(systemName: controller.state == .idle || controller.state.isAuthOrError ? "bolt.horizontal" : "bolt.horizontal.fill")
                    }
                    .help(controller.state == .idle || controller.state.isAuthOrError ? "Connect" : "Disconnect")
                    Button {
                        model.sidebar = .desktop(desktop.id)
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                    } label: { Image(systemName: "chevron.right") }
                        .help("Details")
                }
                .buttonStyle(.borderless)
            }
            if !desktop.forwards.isEmpty || Mounts.sshfsPath != nil {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(desktop.forwards) { f in
                        Toggle(isOn: Binding(get: { f.enabled },
                                             set: { model.setForward(desktop.id, forwardID: f.id, enabled: $0) })) {
                            HStack(spacing: 6) {
                                ForwardStatusDot(active: controller.activeForwards.contains(f.id), error: controller.forwardErrors[f.id])
                                Text(f.summary).font(.caption.monospaced())
                                if !f.label.isEmpty { Text(f.label).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        }
                        .toggleStyle(.switch).controlSize(.mini)
                    }
                    if Mounts.sshfsPath != nil {
                        Toggle(isOn: Binding(get: { controller.mounted }, set: { model.setMount(desktop.id, $0) })) {
                            Label("Finder mount", systemImage: "externaldrive").font(.caption)
                        }
                        .toggleStyle(.switch).controlSize(.mini).disabled(controller.busy)
                    }
                }
                .padding(.leading, 23)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
    }
}
