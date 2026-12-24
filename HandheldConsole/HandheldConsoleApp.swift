import SwiftUI

@main
struct HandheldConsoleApp: App {
    @State private var model = AppModel()
    @State private var store = DeviceStore()
    @State private var session = SessionStore()
    @State private var snippets = SnippetsStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(store)
                .environment(session)
                .environment(snippets)
                .onOpenURL { url in
                    model.handleDeepLink(url)
                }
        }
    }
}
