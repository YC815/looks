import SwiftUI

@main
struct LooksApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            if ProcessInfo.processInfo.arguments.contains("-gallery") {
                ComponentGallery()
            } else {
                RootView()
                    .environment(model)
            }
        }
        #if os(macOS)
        .defaultSize(width: 1360, height: 860)
        .commands { LooksCommands(model: model) }
        #endif
    }
}
