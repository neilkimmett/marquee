import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library

    var findSomething: () -> Void

    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: sized(tv: 50, phone: 28)) {
                    header

                    if !library.hasLoaded {
                        loading
                    } else {
                        shelves
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollClipDisabled()
            .refreshable { await library.refresh() }
            .navigationDestination(for: Route.self) {
                TitleScreen(route: $0)
            }
        }
        .task {
            await keepFresh()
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
        HStack(alignment: .center, spacing: 40) {
            VStack(alignment: .leading, spacing: 8) {
                Text(greeting)
                    .font(.largeTitle.weight(.bold))

                Text(summary)
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            // the phone's tab bar already has Find a thumb away
            if Device.isTV {
                Button(action: findSomething) {
                    Label("Find something to watch", systemImage: "magnifyingglass")
                }
            }
        }
        .phoneMargins()
        .remoteFocusSection()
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
        .padding(.top, sized(tv: 160, phone: 80))
        .phoneMargins()
    }

    @ViewBuilder
    var shelves: some View {
        let onItsWay = library.onItsWay
        let ready = library.freshlyReady
        let soon = library.comingSoon
        let looking = library.stillLooking

        if !onItsWay.isEmpty {
            Shelf(heading: String(localized: "On its way")) {
                ForEach(onItsWay) { DownloadCard(title: $0, status: library.status(of: $0)) }
            }
        }

        if !ready.isEmpty {
            Shelf(heading: String(localized: "Ready to watch")) {
                ForEach(ready) { card($0) }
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

        if onItsWay.isEmpty, ready.isEmpty, soon.isEmpty, looking.isEmpty {
            ContentUnavailableView(
                "Nothing on the way",
                systemImage: "popcorn",
                description: Text("Ask for a movie or a show and it will turn up here.")
            )
            .padding(.top, 80)
        }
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
