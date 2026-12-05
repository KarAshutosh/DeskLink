import AppKit
import SwiftUI

@main
struct DeskLinkApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("DeskLink", id: "main") {
            MainView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1180, height: 760)

        Window("DeskLink Files", id: "files") {
            FilesWindow()
                .environment(model)
                .frame(minWidth: 820, minHeight: 480)
        }
        .defaultSize(width: 1180, height: 720)

        MenuBarExtra {
            MenuBarView().environment(model)
        } label: {
            Image(systemName: menuIcon)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuIcon: String {
        let states = model.controllers.values.map(\.state)
        if states.contains(where: { if case .authError = $0 { return true }; return false }) {
            return "exclamationmark.triangle"
        }
        return states.contains(.connected) ? "point.3.filled.connected.trianglepath.dotted"
                                           : "point.3.connected.trianglepath.dotted"
    }
}
