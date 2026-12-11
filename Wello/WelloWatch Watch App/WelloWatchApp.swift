import SwiftUI

@main
struct WelloWatchApp: App {
    @State private var store = WatchStore()

    var body: some Scene {
        WindowGroup {
            NavigationStack { WatchMainView() }
                .environment(store)
        }
    }
}
