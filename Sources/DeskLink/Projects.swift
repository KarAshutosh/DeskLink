import DeskLinkCore
import Foundation

/// Where a project terminal stands right now.
enum TerminalStatus: Equatable {
    case running(attached: Bool, claude: Bool)
    /// The session is gone (reboot, or closed) but its output was saved.
    case ended(saved: Date?, claude: Bool)
    /// No session and nothing saved: opening it starts a fresh shell in its folder.
    case notStarted
    case offline
    case unknown
}

extension AppModel {
    var projects: [Project] { config.projects }

    func project(_ id: UUID) -> Project? { config.projects.first { $0.id == id } }

    @discardableResult
    func addProject(name: String) -> UUID {
        let p = Project(name: name.trimmingCharacters(in: .whitespaces))
        mutateProjects { $0.append(p) }
        sidebar = .project(p.id)
        return p.id
    }

    func renameProject(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        mutateProjects { ps in if let i = ps.firstIndex(where: { $0.id == id }) { ps[i].name = n } }
    }

    /// Removes the project. With `endSessions`, its screen sessions are ended too (and their saved
    /// output deleted); otherwise they keep running and stay in each desktop's Sessions tab.
    func deleteProject(_ id: UUID, endSessions: Bool) async {
        guard let p = project(id) else { return }
        if endSessions { for t in p.terminals { _ = await controller(t.desktopID)?.killSession(t.sessionName) } }
        mutateProjects { $0.removeAll { $0.id == id } }
        if sidebar == .project(id) { sidebar = .overview }
    }

    /// Session names already used on a desktop, by projects or by running/ended sessions.
    func takenSessionNames(on desktopID: UUID) -> Set<String> {
        var s = Set(config.projects.flatMap(\.terminals).filter { $0.desktopID == desktopID }.map(\.sessionName))
        s.formUnion(controller(desktopID)?.sessions.map(\.name) ?? [])
        return s
    }

    /// Adds a terminal. `existingSession` adopts a session that's already on the desktop; otherwise a
    /// new screen session is started in `directory` (typing `command` into it, if given).
    func addTerminal(to projectID: UUID, name: String, desktopID: UUID, directory: String, command: String?,
                     existingSession: String?) async -> String? {
        guard let p = project(projectID) else { return "That project no longer exists." }
        guard let c = controller(desktopID) else { return "That desktop no longer exists." }
        let dir = directory.trimmingCharacters(in: .whitespaces).isEmpty ? "~" : directory.trimmingCharacters(in: .whitespaces)
        let label = name.trimmingCharacters(in: .whitespaces)
        let session: String
        if let e = existingSession {
            session = e
        } else {
            guard c.state.isConnected else { return "Connect to \(desktop(desktopID)?.label ?? "the desktop") first." }
            session = Project.sessionName(project: p.name, terminal: label.isEmpty ? "terminal" : label,
                                          taken: takenSessionNames(on: desktopID))
            if let err = await c.newSession(name: session, directory: dir, command: command) { return err }
        }
        let t = ProjectTerminal(name: label.isEmpty ? session : label, desktopID: desktopID, directory: dir, sessionName: session)
        mutateProjects { ps in if let i = ps.firstIndex(where: { $0.id == projectID }) { ps[i].terminals.append(t) } }
        return nil
    }

    func updateTerminal(_ projectID: UUID, _ terminalID: UUID, _ change: (inout ProjectTerminal) -> Void) {
        mutateProjects { ps in
            guard let i = ps.firstIndex(where: { $0.id == projectID }),
                  let j = ps[i].terminals.firstIndex(where: { $0.id == terminalID }) else { return }
            change(&ps[i].terminals[j])
        }
    }

    func removeTerminal(_ projectID: UUID, _ terminalID: UUID, endSession: Bool) async {
        guard let t = project(projectID)?.terminals.first(where: { $0.id == terminalID }) else { return }
        if endSession { _ = await controller(t.desktopID)?.killSession(t.sessionName) }
        mutateProjects { ps in
            if let i = ps.firstIndex(where: { $0.id == projectID }) { ps[i].terminals.removeAll { $0.id == terminalID } }
        }
    }

    /// Renames a screen session and keeps any project terminal that uses it pointing at it.
    func renameSession(on desktopID: UUID, from old: String, to new: String) async -> String? {
        guard let c = controller(desktopID) else { return "That desktop no longer exists." }
        if let err = await c.renameSession(old, to: new) { return err }
        mutateProjects { ps in
            for i in ps.indices {
                for j in ps[i].terminals.indices where ps[i].terminals[j].desktopID == desktopID && ps[i].terminals[j].sessionName == old {
                    ps[i].terminals[j].sessionName = new
                }
            }
        }
        return nil
    }

    func status(_ t: ProjectTerminal) -> TerminalStatus {
        guard let c = controller(t.desktopID) else { return .unknown }
        guard c.state.isConnected else { return .offline }
        guard c.screenReady == true else { return .unknown }
        if let s = c.sessions.first(where: { $0.name == t.sessionName }) {
            return s.running ? .running(attached: s.attached, claude: s.claude) : .ended(saved: s.date, claude: s.claude)
        }
        return .notStarted
    }

    /// Opens the terminal in its own Terminal window, exactly where it was.
    func open(_ t: ProjectTerminal, in project: Project) {
        guard let c = controller(t.desktopID) else { return }
        let label = desktop(t.desktopID)?.label ?? ""
        c.attach(session: t.sessionName, directory: t.directory, title: "\(project.name) · \(t.name) — \(label)")
    }

    func openAll(_ project: Project) {
        for t in project.terminals { open(t, in: project) }
    }
}
