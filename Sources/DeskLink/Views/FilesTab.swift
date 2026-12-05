import DeskLinkCore
import SwiftUI

/// Optional SSHFS mount of the desktop's home folder in the real Finder.
struct FilesTab: View {
    @Environment(AppModel.self) private var model
    let desktop: Desktop
    let controller: DesktopController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: controller.mounted ? "externaldrive.fill.badge.checkmark" : "externaldrive")
                        .font(.system(size: 28))
                        .foregroundStyle(controller.mounted ? Color.green : Color.secondary)
                        .frame(width: 52, height: 52)
                        .background(RoundedRectangle(cornerRadius: 12).fill((controller.mounted ? Color.green : Color.secondary).opacity(0.12)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Finder mount").font(.headline)
                        Text("\(desktop.host):~  →  \(Mounts.mountPoint(label: desktop.label))")
                            .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    if controller.busy { ProgressView().controlSize(.small) }
                    Toggle("", isOn: Binding(get: { controller.mounted }, set: { model.setMount(desktop.id, $0) }))
                        .toggleStyle(.switch).labelsHidden()
                        .disabled(Mounts.sshfsPath == nil || controller.busy)
                }
                .padding(14)
                .cardBackground(highlighted: controller.mounted)

                HStack {
                    Button { Mounts.reveal(label: desktop.label) } label: { Label("Show in Finder", systemImage: "folder") }
                        .disabled(!controller.mounted)
                    Button { Task { await controller.refreshMount(label: desktop.label) } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    Spacer()
                    BrowseFilesButton(location: .desktop(desktop.id), label: "Use the Files window instead")
                }
                if let e = controller.mountError {
                    Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout).textSelection(.enabled)
                }

                if Mounts.sshfsPath == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("sshfs isn't installed", systemImage: "info.circle").font(.headline)
                        Text("Mounting in the real Finder needs FUSE-T and its sshfs build. Check they're approved for your laptop (Self Service or IT) before installing, e.g.:")
                        Text("brew install macos-fuse-t/homebrew-cask/fuse-t-sshfs")
                            .font(.callout.monospaced()).textSelection(.enabled)
                            .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                        Text("Restart DeskLink after installing. Until then, the Files window works without any extra software.")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .padding(14)
                    .cardBackground()
                }

                Text("A Finder mount suits browsing and editing. For builds and big trees, run the work in a screen session on the desktop, because every file access goes over the network.")
                    .font(.caption).foregroundStyle(.secondary)

                PeersSection(desktop: desktop, controller: controller)
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .task { await controller.refreshMount(label: desktop.label) }
    }
}

/// Other desktops as seen from this one, routed through the Mac (see PeerManager).
struct PeersSection: View {
    @Environment(AppModel.self) private var model
    let desktop: Desktop
    let controller: DesktopController

    var body: some View {
        let peers = model.peers!
        let others = model.desktops.filter { $0.id != desktop.id }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Other desktops, from \(desktop.label)").font(.headline)
                    Text("Routed through this Mac while DeskLink runs. Desktops never connect to each other directly.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { peers.enabled }, set: { peers.enabled = $0 }))
                    .toggleStyle(.switch).labelsHidden()
                    .help("Link desktops through this Mac")
            }
            if !peers.enabled {
                Text("Linking is off.").font(.callout).foregroundStyle(.secondary)
            } else if others.isEmpty {
                Text("Add another desktop to link it here.").font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(others) { o in row(o, peers: peers) }
            }
        }
        .padding(14)
        .cardBackground()
    }

    @ViewBuilder
    private func row(_ o: Desktop, peers: PeerManager) -> some View {
        let alias = peers.alias(o)
        let status = controller.peerStatus[alias] ?? controller.peerStatus["all"]
        let connected = model.controller(o.id)?.state.isConnected == true
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(status == "mounted" || status == "ssh" ? Color.green : (status == nil ? Color.gray.opacity(0.4) : Color.orange))
                .frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(alias).font(.callout.monospaced().weight(.medium))
                switch status {
                case "mounted":
                    command("cp ~/desktops/\(alias)/path/to/file .")
                    command("scp \(alias):path/to/file .")
                case "ssh":
                    command("scp \(alias):path/to/file .")
                    Text("ssh/scp only: rclone or FUSE isn't available on this desktop (installing them needs passwordless sudo).").font(.caption).foregroundStyle(.secondary)
                case nil:
                    Text(connected && controller.state.isConnected ? "Linking…" : "Both desktops need to be connected.")
                        .font(.caption).foregroundStyle(.secondary)
                case let e?:
                    Text(e).font(.caption).foregroundStyle(.orange).lineLimit(3).textSelection(.enabled)
                }
            }
        }
    }

    private func command(_ text: String) -> some View {
        HStack(spacing: 6) {
            Text(text).font(.caption.monospaced()).textSelection(.enabled)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(.borderless).font(.caption).help("Copy")
        }
    }
}
