import SwiftUI

/// Everything Marquee knows: what's in Radarr and Sonarr, and what they're busy fetching.
@MainActor
@Observable
final class Library {
    static let shared = Library()

    /// Runs on Ruddarr's bundled preview data instead of a real server (`-demo` launch argument).
    static let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")

    let radarr = RadarrInstance()
    let sonarr = SonarrInstance()

    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var error: API.Error?

    private var connected: [Instance] = []

    var hasMovies: Bool { !radarr.isVoid }
    var hasSeries: Bool { !sonarr.isVoid }
    var isConfigured: Bool { hasMovies || hasSeries }

    var movieInstance: Instance? { connected.first { $0.type == .radarr } }
    var seriesInstance: Instance? { connected.first { $0.type == .sonarr } }

    /// Points the library at the saved instances. Cheap to call repeatedly.
    func connect() {
        let settings = AppSettings.shared

        let movies = Self.isDemo ? .radarrDummy : settings.radarrInstances.first
        let series = Self.isDemo ? .sonarrDummy : settings.sonarrInstances.first

        let target = [movies, series].compactMap { $0 }
        let previous = (movies: movieInstance, series: seriesInstance)

        if target != connected {
            connected = target
        }

        if movies?.configuration != previous.movies?.configuration {
            radarr.switchTo(movies ?? .radarrVoid)
            hasLoaded = false
        }

        if series?.configuration != previous.series?.configuration {
            sonarr.switchTo(series ?? .sonarrVoid)
            hasLoaded = false
        }

        if Queue.shared.instances != target {
            Queue.shared.instances = target
        }
    }

    /// Checks a server answers as what it should be, fills in its folders and quality profiles,
    /// and saves it, replacing any server of the same type.
    @discardableResult
    func saveServer(_ type: InstanceType, url: String, alternateURL: String = "", apiKey: String) async throws -> Instance {
        var instance = AppSettings.shared.instances.first { $0.type == type } ?? Instance()
        instance.type = type
        instance.label = type.rawValue
        instance.url = url
        instance.alternateURL = alternateURL
        instance.apiKey = apiKey

        let status = try await dependencies.api.instance.status(instance)

        guard Self.isDemo || status.appName.caseInsensitiveCompare(type.rawValue) == .orderedSame else {
            throw AppError(String(localized: "That address belongs to \(status.appName), not \(type.rawValue)."))
        }

        instance.name = status.instanceName
        instance.version = status.version
        instance.rootFolders = try await dependencies.api.instance.rootFolders(instance)
        instance.qualityProfiles = try await dependencies.api.instance.qualityProfiles(instance)

        AppSettings.shared.saveInstance(instance)
        connect()

        return instance
    }

    func refresh() async {
        connect()

        guard isConfigured, !isLoading else { return }

        isLoading = true

        async let movies = hasMovies ? radarr.movies.fetch() : true
        async let series = hasSeries ? sonarr.series.fetch() : true
        async let queue: Void = Queue.shared.fetchTasks()

        _ = await (movies, series, queue)

        error = radarr.movies.error ?? sonarr.series.error

        async let movieMetadata = radarr.fetchMetadata()
        async let seriesMetadata = sonarr.fetchMetadata()

        for instance in await [movieMetadata, seriesMetadata].compactMap({ $0 }) where !Self.isDemo {
            AppSettings.shared.saveInstanceMetadata(instance)
        }

        hasLoaded = true
        isLoading = false
    }

    /// The copy of `title` that lives in the library, when there is one.
    func current(_ title: Title) -> Title {
        switch title {
        case .movie(let movie):
            radarr.movies.byTmdbId(movie.tmdbId).map { .movie($0) } ?? title
        case .series(let series):
            sonarr.series.byTvdbId(series.tvdbId).map { .series($0) } ?? title
        }
    }
}

// MARK: Status

extension Library {
    /// Whether a popular title is already in the library with something to watch.
    func isDownloaded(_ suggestion: Suggestion) -> Bool {
        switch suggestion.kind {
        case .movie:
            radarr.movies.byTmdbId(suggestion.id)?.isDownloaded ?? false
        case .series:
            sonarr.series.items.contains { $0.tmdbId == suggestion.id && $0.episodeFileCount > 0 }
        }
    }

    func status(of title: Title) -> TitleStatus {
        switch current(title) {
        case .movie(let movie): status(of: movie)
        case .series(let series): status(of: series)
        }
    }

    private func status(of movie: Movie) -> TitleStatus {
        guard movie.exists else { return .available }

        let tasks = Queue.shared.active.filter { $0.movieId == movie.id && $0.instanceId == radarr.id }

        if let status = downloadStatus(tasks) { return status }
        if movie.isDownloaded { return .ready(next: nil) }
        if !movie.monitored { return .available }

        if movie.isWaiting || !movie.isAvailable {
            return .comingSoon([movie.digitalRelease, movie.physicalRelease].compactMap { $0 }.min())
        }

        return .looking
    }

    private func status(of series: Series) -> TitleStatus {
        guard series.exists else { return .available }

        let tasks = Queue.shared.active.filter { $0.seriesId == series.id && $0.instanceId == sonarr.id }

        if let status = downloadStatus(tasks) { return status }

        let have = series.episodeFileCount
        let total = series.episodeCount

        if !series.monitored && have == 0 { return .available }
        if series.isWaiting { return .comingSoon(series.firstAired) }
        if total > 0 && have >= total { return .ready(next: series.nextAiring) }
        if have > 0 { return .partlyReady(have: have, total: total, next: series.nextAiring) }

        return .looking
    }

    private func downloadStatus(_ tasks: [QueueItem]) -> TitleStatus? {
        guard let worst = tasks.map(\.queueStatus).max() else { return nil }

        switch worst {
        case .failed, .importBlocked, .warning:
            let troubled = tasks.filter(\.hasIssue)
            return .stuck(problem: (troubled.isEmpty ? tasks : troubled).first?.problemDescription)
        case .importing, .importPending:
            return .finishing
        case .queued, .paused, .unknown:
            return .queued
        case .downloading:
            let size = tasks.reduce(0) { $0 + Double($1.size) }
            let left = tasks.reduce(0) { $0 + Double($1.sizeleft ?? $1.size) }
            let progress = size > 0 ? min(max((size - left) / size, 0), 1) : 0

            return .downloading(progress: progress, finishes: tasks.compactMap(\.estimatedCompletionTime).max())
        }
    }
}

// MARK: Shelves

extension Library {
    private var titles: [Title] {
        radarr.movies.items.map { .movie($0) } + sonarr.series.items.map { .series($0) }
    }

    /// Being fetched right now.
    var onItsWay: [Title] {
        let active = Queue.shared.active
        let movieIds = Set(active.filter { $0.instanceId == radarr.id }.compactMap(\.movieId))
        let seriesIds = Set(active.filter { $0.instanceId == sonarr.id }.compactMap(\.seriesId))

        return radarr.movies.items.filter { movieIds.contains($0.id) }.map { .movie($0) }
            + sonarr.series.items.filter { seriesIds.contains($0.id) }.map { .series($0) }
    }

    /// Asked for, not released yet. Soonest first, unknown dates last.
    var comingSoon: [Title] {
        let waiting: [(Date, Title)] = titles.compactMap {
            guard case .comingSoon(let date) = status(of: $0) else { return nil }
            return (date ?? .distantFuture, $0)
        }

        return Array(waiting.sorted { $0.0 < $1.0 }.map(\.1).prefix(20))
    }

    /// Asked for recently, released, but no copy found yet.
    var stillLooking: [Title] {
        let cutoff = Date.now.addingTimeInterval(-90 * 86_400)

        let movies: [(Date, Title)] = radarr.movies.items.filter { $0.added > cutoff }.map { ($0.added, .movie($0)) }
        let series: [(Date, Title)] = sonarr.series.items.filter { $0.added > cutoff }.map { ($0.added, .series($0)) }

        return shelf((movies + series).sorted { $0.0 > $1.0 }.map(\.1)) { $0 == .looking }
    }

    private func shelf(_ titles: [Title], where matches: (TitleStatus) -> Bool) -> [Title] {
        var shelf: [Title] = []

        for title in titles where matches(status(of: title)) {
            shelf.append(title)
            if shelf.count == 20 { break }
        }

        return shelf
    }
}

// MARK: Asking for things

extension Library {
    enum RequestError: LocalizedError {
        case notSetUp(String)
        case failed(String, detail: String?)

        var errorDescription: String? {
            switch self {
            case .notSetUp(let message), .failed(let message, _): message
            }
        }

        var detail: String? {
            switch self {
            case .notSetUp: nil
            case .failed(_, let detail): detail
            }
        }
    }

    /// Asks Radarr or Sonarr to get `title`, with the defaults picked in Setup.
    func request(_ title: Title, scope: SeriesScope = .everything) async throws {
        switch current(title) {
        case .movie(let movie): try await request(movie)
        case .series(let series): try await request(series, scope)
        }
    }

    /// Asks for another search for something that's already wanted.
    func lookAgain(for title: Title) async throws {
        switch current(title) {
        case .movie(let movie):
            guard await radarr.movies.command(.search([movie.id])) else { throw failure(radarr.movies.error) }
        case .series(let series):
            guard await sonarr.series.command(.seriesSearch(series.id)) else { throw failure(sonarr.series.error) }
        }
    }

    /// Whether `title` was asked for but there's nothing of it to watch yet, so it can be taken back.
    func canRemove(_ title: Title) -> Bool {
        switch current(title) {
        case .movie(let movie): movie.exists && !movie.isDownloaded
        case .series(let series): series.exists && series.episodeFileCount == 0
        }
    }

    /// Takes back something asked for by mistake: cancels its downloads and removes it from Radarr or
    /// Sonarr. Only for things with nothing downloaded yet, so no files are touched.
    func remove(_ title: Title) async throws {
        guard canRemove(title) else { return }

        let target = current(title)

        let (instance, tasks): (Instance?, [QueueItem]) = switch target {
        case .movie(let movie):
            (movieInstance, Queue.shared.active.filter { $0.movieId == movie.id && $0.instanceId == radarr.id })
        case .series(let series):
            (seriesInstance, Queue.shared.active.filter { $0.seriesId == series.id && $0.instanceId == sonarr.id })
        }

        if let instance {
            for task in tasks {
                _ = try await dependencies.api.instance.deleteQueueTask(task.id, true, false, false, instance)
                Queue.shared.markDeleted(task)
            }
        }

        switch target {
        case .movie(let movie):
            guard await radarr.movies.delete(movie, addExclusion: false, deleteFiles: true) else { throw failure(radarr.movies.error) }
        case .series(let series):
            guard await sonarr.series.delete(series, addExclusion: false, deleteFiles: true) else { throw failure(sonarr.series.error) }
        }

        await Queue.shared.fetchTasks()
    }

    private func request(_ movie: Movie) async throws {
        var movie = movie

        if movie.exists {
            movie.monitored = true

            guard await radarr.movies.update(movie) else { throw failure(radarr.movies.error) }
            guard await radarr.movies.command(.search([movie.id])) else { throw failure(radarr.movies.error) }

            _ = await radarr.movies.get(movie)
            return
        }

        let defaults = RequestDefaults.movies

        guard
            let profile = radarr.qualityProfiles.first(where: { $0.id == defaults.qualityProfile }) ?? radarr.qualityProfiles.first,
            let folder = folder(defaults.rootFolder, in: radarr.rootFolders)
        else {
            throw RequestError.notSetUp(String(localized: "Movies aren't fully set up yet. Open Setup and connect Radarr again."))
        }

        movie.monitored = true
        movie.qualityProfileId = profile.id
        movie.rootFolderPath = folder
        movie.minimumAvailability = .released
        movie.addOptions = MovieAddOptions(monitor: .movieOnly, searchForMovie: true)

        guard await radarr.movies.add(movie) else { throw failure(radarr.movies.error) }
    }

    private func request(_ series: Series, _ scope: SeriesScope) async throws {
        var series = series

        if series.exists {
            series.monitored = true

            guard await sonarr.series.update(series) else { throw failure(sonarr.series.error) }
            guard await sonarr.series.command(.seriesSearch(series.id)) else { throw failure(sonarr.series.error) }

            _ = await sonarr.series.get(series, silent: true)
            return
        }

        let defaults = RequestDefaults.series

        guard
            let profile = sonarr.qualityProfiles.first(where: { $0.id == defaults.qualityProfile }) ?? sonarr.qualityProfiles.first,
            let folder = folder(defaults.rootFolder, in: sonarr.rootFolders)
        else {
            throw RequestError.notSetUp(String(localized: "TV shows aren't fully set up yet. Open Setup and connect Sonarr again."))
        }

        series.monitored = true
        series.qualityProfileId = profile.id
        series.rootFolderPath = folder
        series.seasonFolder = true
        series.addOptions = SeriesAddOptions(
            monitor: scope == .everything ? .all : .lastSeason,
            searchForMissingEpisodes: true,
            searchForCutoffUnmetEpisodes: false
        )

        guard await sonarr.series.add(series) else { throw failure(sonarr.series.error) }
    }

    private func folder(_ preferred: String, in folders: [InstanceRootFolder]) -> String? {
        let paths = folders.filter(\.accessible).compactMap { $0.path?.untrailingSlashIt }

        return paths.first { $0 == preferred.untrailingSlashIt } ?? paths.first
    }

    private func failure(_ error: API.Error?) -> RequestError {
        .failed(String(localized: "Something went wrong. Try again in a moment."), detail: error.map(technicalDetail))
    }
}

// MARK: Finding things

extension Library {
    /// Movies and shows matching `query`, best matches of each interleaved.
    func search(_ query: String) async throws -> [Title] {
        async let movies: [Movie] = movieInstance.asyncMap { try await dependencies.api.radarr.lookup($0, query) } ?? []
        async let series: [Series] = seriesInstance.asyncMap { try await dependencies.api.sonarr.lookup($0, query) } ?? []

        var movieTitles: [Title] = []
        var seriesTitles: [Title] = []
        var failure: (any Error)?

        do { movieTitles = try await movies.map { .movie($0) } } catch { failure = error }
        do { seriesTitles = try await series.map { .series($0) } } catch { failure = error }

        try Task.checkCancellation()

        if movieTitles.isEmpty, seriesTitles.isEmpty, let failure { throw failure }

        var merged: [Title] = []

        for index in 0..<max(movieTitles.count, seriesTitles.count) {
            if index < movieTitles.count { merged.append(movieTitles[index]) }
            if index < seriesTitles.count { merged.append(seriesTitles[index]) }
        }

        // posterless results are nearly always obscure or junk entries
        return merged.filter { $0.poster != nil } + merged.filter { $0.poster == nil }
    }

    /// Turns a suggestion from the popular lists into a full title.
    func resolve(_ suggestion: Suggestion) async throws -> Title? {
        switch suggestion.kind {
        case .movie: try await radarr.lookup.fetch(tmdb: suggestion.id).map { .movie($0) }
        case .series: try await sonarr.lookup.fetch(tmdb: suggestion.id).map { .series($0) }
        }
    }
}

/// A popular title Marquee can suggest before anything is typed.
struct Suggestion: Identifiable, Hashable {
    let id: Int
    let kind: DiscoveryItem.ItemType
    let name: String
    let poster: String

    init(_ item: DiscoveryItem) {
        id = item.id
        kind = item.type
        name = item.title
        poster = item.poster_path
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async throws -> T) async rethrows -> T? {
        guard let self else { return nil }
        return try await transform(self)
    }
}
