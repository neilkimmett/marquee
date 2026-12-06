import SwiftUI

/// The one screen: what's on its way, plus search and ideas for what to ask for next.
struct HomeView: View {
    @Environment(Library.self) private var library

    @State private var path: [Route] = []

    @State private var query = DebugLaunch.query
    @State private var results: [Title] = []
    @State private var searched = ""
    @State private var failure: String?

    private let discovery = Discovery.shared

    /// As many columns as fit: on the TV the grid keyboard can take the left of the screen.
    private let columns = [
        GridItem(.adaptive(minimum: PosterCard.width, maximum: Device.isTV ? PosterCard.width : .infinity),
                 spacing: sized(tv: 44, phone: 12), alignment: .top),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: sized(tv: 50, phone: 28)) {
                    if needle.isEmpty {
                        header

                        if !library.hasLoaded {
                            loading
                        } else {
                            shelves
                        }

                        suggestions
                    } else {
                        matches
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollClipDisabled()
            .refreshable { await library.refresh() }
            .searchable(text: $query, prompt: Text("Find a movie or TV show"))
            .navigationDestination(for: Route.self) {
                TitleScreen(route: $0)
            }
        }
        .task {
            await keepFresh()
        }
        .task(id: needle) {
            await search()
        }
        .task {
            await discovery.fetch(.movies)
            await discovery.fetch(.series)
        }
        .onChange(of: library.hasLoaded) {
            guard let name = DebugLaunch.title, path.isEmpty else { return }

            let titles: [Title] = library.radarr.movies.items.map { .movie($0) } + library.sonarr.series.items.map { .series($0) }

            if let title = titles.first(where: { $0.name == name }) {
                path = [.title(title)]
            }
        }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(greeting)
                .font(.largeTitle.weight(.bold))

            Text(summary)
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .phoneMargins()
    }

    var loading: some View {
        VStack(spacing: 24) {
            if library.error == nil {
                ProgressView()
                Text("Checking what's on the way…")
                    .foregroundStyle(.secondary)
            } else {
                Label("Can't reach the server right now", systemImage: "wifi.exclamationmark")
                    .font(.title3)
                Text("Marquee will keep trying. If it stays like this, the server may be off.")
                    .foregroundStyle(.secondary)
                TechnicalDetail(library.error.map(technicalDetail))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, sized(tv: 80, phone: 40))
        .phoneMargins()
    }

    @ViewBuilder
    var shelves: some View {
        let onItsWay = library.onItsWay
        let soon = library.comingSoon
        let looking = library.stillLooking

        if !onItsWay.isEmpty {
            Shelf(heading: String(localized: "On its way")) {
                ForEach(onItsWay) { DownloadCard(title: $0, status: library.status(of: $0)) }
            }
        }

        if !soon.isEmpty {
            Shelf(heading: String(localized: "Coming soon")) {
                ForEach(soon) { card($0) }
            }
        }

        if !looking.isEmpty {
            Shelf(heading: String(localized: "Still looking")) {
                ForEach(looking) { card($0) }
            }
        }
    }

    /// Ideas for what to ask for next.
    @ViewBuilder
    var suggestions: some View {
        if library.hasMovies, !discovery.movies.isEmpty {
            Shelf(heading: String(localized: "Popular movies")) {
                ForEach(discovery.movies.map(Suggestion.init)) { PosterCard($0, downloaded: library.isDownloaded($0)) }
            }
        }

        if library.hasSeries, !discovery.series.isEmpty {
            Shelf(heading: String(localized: "Popular TV shows")) {
                ForEach(discovery.series.map(Suggestion.init)) { PosterCard($0, downloaded: library.isDownloaded($0)) }
            }
        }
    }

    @ViewBuilder
    var matches: some View {
        if let failure {
            ContentUnavailableView {
                Label("Search isn't working right now", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Try again in a moment.")
                TechnicalDetail(failure)
            }
        } else if searched != needle {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, sized(tv: 120, phone: 60))
        } else if results.isEmpty {
            ContentUnavailableView(
                "Nothing called \u{201C}\(needle)\u{201D}",
                systemImage: "magnifyingglass",
                description: Text("Check the spelling, or try fewer words.")
            )
        } else {
            LazyVGrid(columns: columns, spacing: sized(tv: 50, phone: 20)) {
                ForEach(results) { title in
                    PosterCard(title, caption: caption(title), status: library.status(of: title))
                }
            }
            .padding(.vertical, sized(tv: 30, phone: 12))
            .phoneMargins()
        }
    }

    var needle: String {
        query.trimmed()
    }

    func caption(_ title: Title) -> String {
        let status = library.status(of: title)

        if status != .available { return status.caption }

        return title.year > 0 ? "\(title.kind) · \(String(title.year))" : title.kind
    }

    func search() async {
        let needle = needle

        guard !needle.isEmpty else {
            results = []
            searched = ""
            failure = nil
            return
        }

        // wait for a pause in typing
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }

        do {
            let found = try await library.search(needle)
            guard !Task.isCancelled else { return }

            results = found
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            results = []
            failure = technicalDetail(error)
        }

        searched = needle
    }

    func card(_ title: Title) -> some View {
        let status = library.status(of: title)

        return PosterCard(title, caption: status.caption, status: status)
    }

    var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: String(localized: "Good morning")
        case 12..<18: String(localized: "Good afternoon")
        default: String(localized: "Good evening")
        }
    }

    var summary: String {
        guard library.hasLoaded else { return String(localized: "One moment") }

        let count = library.onItsWay.count

        return switch count {
        case 0: String(localized: "Nothing is downloading right now.")
        case 1: String(localized: "One thing is on its way.")
        default: String(localized: "\(count) things are on their way.")
        }
    }

    /// The queue refreshes itself every few seconds, the library is slower moving.
    func keepFresh() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            await library.refresh()
        }
    }
}

/// A wide card for something that's downloading, with its progress.
struct DownloadCard: View {
    let title: Title
    let status: TitleStatus

    var body: some View {
        NavigationLink(value: Route.title(title)) {
            HStack(spacing: sized(tv: 28, phone: 12)) {
                PosterImage(url: title.poster, name: title.name)
                    .frame(width: sized(tv: 120, phone: 64), height: sized(tv: 180, phone: 96))

                VStack(alignment: .leading, spacing: sized(tv: 12, phone: 6)) {
                    Text(title.name)
                        .font(.headline)
                        .lineLimit(2)

                    Label(status.headline, systemImage: status.symbol)
                        .font(.callout)
                        .foregroundStyle(status.tint)

                    if case .downloading(let progress, _) = status {
                        ProgressView(value: progress)
                            .tint(.marquee)
                    }

                    if let problem = status.problem {
                        Text(problem)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(2)
                    } else {
                        Text(status.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(sized(tv: 24, phone: 12))
            .frame(width: sized(tv: 640, phone: 300), height: sized(tv: 228, phone: 120))
        }
        .cardButtonStyle()
    }
}
