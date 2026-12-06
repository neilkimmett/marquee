import SwiftUI

enum AppTab: Hashable {
    case home
    case find
    case setup
}

/// Where a poster leads.
enum Route: Hashable {
    case title(Title)
    case suggestion(Suggestion)
}

/// Launch arguments that jump straight to a screen, for checking layouts in the simulator:
/// `-screen find -query dune`, `-screen setup -plexLink 1`, `-title "Jury Duty"`.
enum DebugLaunch {
    static var tab: AppTab {
        switch string("screen") {
        case "find": .find
        case "setup": .setup
        default: .home
        }
    }

    static var query: String { string("query") ?? "" }
    static var title: String? { string("title") }
    static var startsPlexLink: Bool { string("plexLink") != nil }

    private static func string(_ key: String) -> String? {
        #if DEBUG
            UserDefaults.standard.string(forKey: key)
        #else
            nil
        #endif
    }
}

struct RootView: View {
    @Environment(Library.self) private var library

    @State private var tab: AppTab = DebugLaunch.tab

    private let settings = AppSettings.shared

    var body: some View {
        Group {
            if library.isConfigured {
                tabs
            } else {
                SetupView(isWelcome: true)
            }
        }
        .task(id: settings.instances.map(\.configuration)) {
            await library.refresh()
        }
    }

    var tabs: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                HomeView { tab = .find }
            }

            Tab("Find", systemImage: "magnifyingglass", value: AppTab.find, role: .search) {
                FindView()
            }

            Tab("Setup", systemImage: "gearshape.fill", value: AppTab.setup) {
                SetupView(isWelcome: false)
            }
        }
    }
}
