import os
import Foundation

// Marquee compiles Ruddarr's models and networking as-is. The pieces of the iOS app those
// files reach for, but that have no place on the TV, are replaced here with the smallest
// stand-ins that keep the shared code compiling.

/// The shared code reads the app name and App Group from `Ruddarr`.
enum Ruddarr {
    static let name: String = "Marquee"
    static let group = "group.com.neilkimmett.marquee"
}

let dependencies: Dependencies = .live

struct Dependencies: Sendable {
    static var live: Self { .init(api: .live) }
    static var mock: Self { .init(api: .mock) }

    private let apiLock: OSAllocatedUnfairLock<API>

    var store: UserDefaults { .live }
    var cloudkit: CloudKit { .mock }

    var api: API {
        get { apiLock.withLock { $0 } }
        nonmutating set { apiLock.withLock { $0 = newValue } }
    }

    init(api: API) {
        self.apiLock = OSAllocatedUnfairLock(initialState: api)
    }

    enum CloudKit: Sendable {
        case live
        case mock
    }
}

/// Marquee has no deeplinks, the models only ask for their URLs.
enum QuickActions {
    enum Deeplink {
        case openMovie(_ id: Movie.ID, _ instance: String)
        case openSeries(_ id: Series.ID, _ instance: String)
        case openSeason(_ id: Series.ID, _ season: Season.ID, _ instance: String)
        case openEpisode(_ id: Series.ID, _ season: Season.ID, _ episode: Int, _ instance: String)

        var url: URL? { nil }
    }
}

/// Spotlight indexing is unavailable on tvOS.
struct Spotlight {
    init(_ instanceId: Instance.ID) { }

    func index<M: Media>(_ entities: [M], delay: Duration? = nil) { }
    func deleteInstanceIndex() async { }
}

// `AppSettings` persists a handful of iOS display preferences that Marquee never reads.

enum Theme: String { case factory }
enum Appearance: String { case automatic }
enum GridStyle: String { case posters }
enum AppIcon: String { case factory }
enum TabItem: String { case movies }

enum Notifications {
    static let url: String = "https://notify.ruddarr.com"
}

enum NoInternet {
    static let Title = String(localized: "No Internet Connection")
    static let Description = String(localized: "Please check your internet connection and try again.")
}

// Marquee leaves Sentry out entirely: the shared Ruddarr files skip `import Sentry` when built
// with the MARQUEE flag, and their breadcrumbs are printed in debug builds instead.

enum SentryLevel {
    case debug, info, warning, error, fatal
}

func leaveBreadcrumb(
    _ level: SentryLevel,
    category: String,
    message: String?,
    data: [String: Any] = [:]
) {
#if DEBUG
    guard level != .debug else { return }
    print("#\(category): \(message ?? "") \(data.isEmpty ? "" : String(describing: data))")
#endif
}

func setSentryContext(for key: String, _ value: [String: Any]) { }

func reportDecodingFailure(_ error: DecodingError, url: URL, body: Data) { }

struct CalendarSheetContext { }

/// Marquee registers no push webhooks, so there is never one to clean up.
struct InstanceWebhook {
    init(_ instance: Instance) { }

    func delete() async { }
}
