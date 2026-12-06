import SwiftUI

struct FindView: View {
    @Environment(Library.self) private var library

    @State private var query = DebugLaunch.query
    @State private var results: [Title] = []
    @State private var searched = ""
    @State private var failure: String?

    private let discovery = Discovery.shared

    private let columns = Device.isTV
        ? Array(repeating: GridItem(.fixed(PosterCard.width), spacing: 44, alignment: .top), count: 6)
        : [GridItem(.adaptive(minimum: PosterCard.width), spacing: 12, alignment: .top)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if needle.isEmpty {
                    suggestions
                } else {
                    matches
                }
            }
            .scrollClipDisabled()
            .searchable(text: $query, prompt: Text("Movies and TV shows"))
            .navigationDestination(for: Route.self) {
                TitleScreen(route: $0)
            }
        }
        .task(id: needle) {
            await search()
        }
        .task {
            await discovery.fetch(.movies)
            await discovery.fetch(.series)
        }
    }

    var needle: String {
        query.trimmed()
    }

    @ViewBuilder
    var suggestions: some View {
        VStack(alignment: .leading, spacing: sized(tv: 50, phone: 28)) {
            if library.hasMovies, !discovery.movies.isEmpty {
                Shelf(heading: String(localized: "Popular movies")) {
                    ForEach(discovery.movies.map(Suggestion.init)) { PosterCard($0) }
                }
            }

            if library.hasSeries, !discovery.series.isEmpty {
                Shelf(heading: String(localized: "Popular TV shows")) {
                    ForEach(discovery.series.map(Suggestion.init)) { PosterCard($0) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                .padding(.top, 120)
        } else if results.isEmpty {
            ContentUnavailableView(
                "Nothing called “\(needle)”",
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
}
