import DeskLinkCore
import SwiftUI

struct ForwardsTab: View {
    @Environment(AppModel.self) private var model
    let desktop: Desktop
    let controller: DesktopController
    @State private var showAdd = false
    @State private var addPreset: (ForwardDirection, Int, Int)?
    @State private var detected: [ListeningPort] = []
    @State private var detectError: String?
    @State private var detecting = false
    @State private var detectedOnce = false

    var body: some View {
        HSplitView {
            forwardsList.frame(minWidth: 440)
            detectPane.frame(minWidth: 260, idealWidth: 300, maxWidth: 380)
        }
        .sheet(isPresented: $showAdd) {
            AddForwardSheet(desktopID: desktop.id, preset: addPreset)
        }
    }

    private var forwardsList: some View {
        VStack(spacing: 0) {
            if desktop.forwards.isEmpty {
                ContentUnavailableView {
                    Label("No port forwards", systemImage: "arrow.left.arrow.right")
                } description: {
                    Text("Reach a port on \(desktop.label) from your Mac, or the other way round. Everything binds to 127.0.0.1 only.")
                } actions: {
                    Button { addPreset = nil; showAdd = true } label: { Label("Add Forward", systemImage: "plus") }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(desktop.forwards) { f in row(f) }
                    }
                    .padding(14)
                }
            }
            Divider()
            HStack {
                Button { addPreset = nil; showAdd = true } label: { Label("Add Forward", systemImage: "plus") }
                Spacer()
                Label("Loopback only (127.0.0.1)", systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
    }

    private func row(_ f: PortForward) -> some View {
        let active = controller.activeForwards.contains(f.id)
        let err = controller.forwardErrors[f.id]
        return HStack(spacing: 12) {
            ForwardStatusDot(active: active, error: err)
            HStack(spacing: 6) {
                endpoint(f.direction == .desktopToMac ? desktop.label : "Mac",
                         f.direction == .desktopToMac ? f.desktopPort : f.macPort,
                         icon: f.direction == .desktopToMac ? "desktopcomputer" : "laptopcomputer")
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                endpoint(f.direction == .desktopToMac ? "Mac" : desktop.label,
                         f.direction == .desktopToMac ? f.macPort : f.desktopPort,
                         icon: f.direction == .desktopToMac ? "laptopcomputer" : "desktopcomputer")
            }
            VStack(alignment: .leading, spacing: 2) {
                if !f.label.isEmpty { Text(f.label).font(.callout.weight(.medium)) }
                if let err { Text(err).font(.caption).foregroundStyle(.red).lineLimit(2) }
                else { Text(active ? "Active" : (f.enabled ? "Waiting for connection" : "Off")).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if f.direction == .desktopToMac, active {
                Button("Open") {
                    if let url = URL(string: "http://localhost:\(f.macPort)/") { NSWorkspace.shared.open(url) }
                }
                .controlSize(.small)
                .help("Open http://localhost:\(f.macPort) in your browser")
            }
            Toggle("", isOn: Binding(get: { f.enabled }, set: { model.setForward(desktop.id, forwardID: f.id, enabled: $0) }))
                .toggleStyle(.switch).labelsHidden()
            Menu {
                Button("Copy localhost URL") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("http://localhost:\(f.direction == .desktopToMac ? f.macPort : f.desktopPort)/", forType: .string)
                }
                Divider()
                Button("Delete", role: .destructive) { model.removeForward(desktop.id, forwardID: f.id) }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(12)
        .cardBackground(highlighted: active)
    }

    private func endpoint(_ name: String, _ port: Int, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption)
            Text(name).font(.caption).lineLimit(1)
            Text(":\(port)").font(.callout.monospaced().weight(.semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
    }

    private var detectPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listening on desktop").font(.headline)
                    Text("Click Forward to reach one from your Mac.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { detect() } label: {
                    if detecting { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(!controller.state.isConnected || detecting)
                .help("Scan listening ports")
            }
            if let e = detectError { Text(e).font(.caption).foregroundStyle(.red) }
            if detected.isEmpty {
                Spacer()
                Text(controller.state.isConnected ? (detectedOnce ? "Nothing listening." : "Scanning…") : "Connect to scan ports.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer()
            } else {
                List(detected) { p in
                    HStack {
                        Text(":\(p.port)").font(.body.monospaced().weight(.medium))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(p.process ?? "—").font(.caption)
                            Text(p.isLoopback ? "localhost only" : "all interfaces").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if desktop.forwards.contains(where: { $0.direction == .desktopToMac && $0.desktopPort == p.port }) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Already forwarded")
                        } else {
                            Button("Forward") {
                                let mac = Validate.macPort(p.port) ? p.port : 10000 + p.port
                                addPreset = (.desktopToMac, mac, p.port)
                                showAdd = true
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .padding(14)
        .task(id: controller.state.isConnected) { if controller.state.isConnected && !detectedOnce { detect() } }
    }

    private func detect() {
        detecting = true
        Task {
            switch await controller.detectPorts() {
            case let .success(ports): detected = ports; detectError = nil
            case let .failure(e): detectError = e.message
            }
            detecting = false
            detectedOnce = true
        }
    }
}

struct AddForwardSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let desktopID: UUID
    @State private var direction: ForwardDirection = .desktopToMac
    @State private var macPort = ""
    @State private var desktopPort = ""
    @State private var label = ""

    init(desktopID: UUID, preset: (ForwardDirection, Int, Int)?) {
        self.desktopID = desktopID
        if let (dir, mac, dsk) = preset {
            _direction = State(initialValue: dir)
            _macPort = State(initialValue: String(mac))
            _desktopPort = State(initialValue: String(dsk))
        }
    }

    /// One forward per port in the list; for a single port the Mac port can differ.
    private struct Planned: Identifiable { var id: Int { desktop }; let desktop: Int; let mac: Int; let problem: String? }

    private var plan: Result<[Planned], PortListError> {
        PortList.parse(desktopPort).map { ports in
            let single = ports.count == 1
            var macTaken = Set<Int>()
            return ports.map { dp in
                let mp = single ? (Int(macPort) ?? dp) : dp
                var problem = model.validateForward(desktopID, direction: direction, macPort: mp, desktopPort: dp)
                if problem == nil, macTaken.contains(mp) { problem = "Mac port \(mp) is listed twice." }
                macTaken.insert(mp)
                return Planned(desktop: dp, mac: mp, problem: problem)
            }
        }
    }

    var body: some View {
        let plan = desktopPort.isEmpty ? nil : self.plan
        let planned = (try? plan?.get()) ?? []
        let single = planned.count <= 1
        let good = planned.filter { $0.problem == nil }
        Form {
            Picker("Direction", selection: $direction) {
                ForEach(ForwardDirection.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(direction == .desktopToMac
                 ? "Something listening on the desktop becomes reachable at localhost on your Mac (ssh -L)."
                 : "Something listening on your Mac becomes reachable at localhost on the desktop (ssh -R).")
                .font(.caption).foregroundStyle(.secondary)
            TextField("Desktop ports", text: $desktopPort, prompt: Text("8080   or   3000, 5173, 8080-8085"))
                .onChange(of: desktopPort) { _, new in
                    if macPort.isEmpty, let p = Int(new), Validate.macPort(p) { macPort = new }
                }
            if single {
                TextField("Mac port", text: $macPort)
            } else {
                LabeledContent("Mac ports") { Text("same as the desktop ports").foregroundStyle(.secondary) }
            }
            TextField("Label (optional)", text: $label, prompt: Text("web UI"))
            if case let .failure(e)? = plan {
                Text(e.message).foregroundStyle(.red).font(.callout)
            } else if single, let p = planned.first?.problem {
                Text(p).foregroundStyle(.red).font(.callout)
            } else if !single {
                Section("\(good.count) of \(planned.count) forwards will be added") {
                    ForEach(planned) { f in
                        HStack(spacing: 8) {
                            Image(systemName: f.problem == nil ? "checkmark.circle.fill" : "minus.circle")
                                .foregroundStyle(f.problem == nil ? Color.green : Color.secondary)
                            Text(direction == .desktopToMac ? "desktop :\(f.desktop) → Mac :\(f.mac)" : "Mac :\(f.mac) → desktop :\(f.desktop)")
                                .font(.body.monospaced())
                            Spacer()
                            if let p = f.problem { Text(p).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .frame(maxHeight: 620)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(good.count > 1 ? "Add \(good.count)" : "Add") {
                    let name = label.trimmingCharacters(in: .whitespaces)
                    for f in good {
                        model.addForward(desktopID, PortForward(direction: direction, macPort: f.mac, desktopPort: f.desktop, label: name))
                    }
                    dismiss()
                }
                .disabled(good.isEmpty)
            }
        }
    }
}
