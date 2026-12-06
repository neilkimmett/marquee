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

        // rejoin Tailscale before the first refresh can fail without it
        Task {
            await Tailnet.shared.resume()
            await Library.shared.refresh()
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
                await Tailnet.shared.reconnect()
                await library.refresh()
            }
        }
    }
}
