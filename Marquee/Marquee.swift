import SwiftUI

@main
struct Marquee: App {
    @Environment(\.scenePhase) private var scenePhase

    @State private var library = Library.shared

    init() {
        if Library.isDemo {
            dependencies.api = .mock
        }

        InstancesStore.shared.start()

        Task {
            await NetworkMonitor.shared.start()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .tint(.marquee)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }

            Task {
                await library.refresh()
            }
        }
    }
}
