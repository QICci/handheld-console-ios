import SwiftUI

@main
struct HandheldConsoleApp: App {
    @State private var model = AppModel()
    @State private var store = DeviceStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(store)
                .onOpenURL { url in
                    model.handleDeepLink(url)
                }
        }
    }
}
