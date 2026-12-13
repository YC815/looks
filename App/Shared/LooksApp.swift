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
    }
}
