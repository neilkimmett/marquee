import Foundation

/// A movie or a TV show. Marquee treats both the same way wherever it can.
enum Title: Identifiable, Hashable {
    case movie(Movie)
    case series(Series)

    var id: String {
        switch self {
        case .movie(let movie): "movie-\(movie.tmdbId)"
        case .series(let series): "series-\(series.tvdbId)"
        }
    }

    static func == (lhs: Title, rhs: Title) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    var name: String {
        switch self {
        case .movie(let movie): movie.title
        case .series(let series): series.title
        }
    }

    var isMovie: Bool {
        if case .movie = self { return true }
        return false
    }

    var kind: String {
        isMovie ? String(localized: "Movie") : String(localized: "TV Show")
    }

    var poster: String? {
        switch self {
        case .movie(let movie): movie.remotePoster
        case .series(let series): series.remotePoster
        }
    }

    var backdrop: String? {
        let images = switch self {
        case .movie(let movie): movie.images
        case .series(let series): series.images
        }

        return images.first { $0.coverType == "fanart" }?.remoteURL
    }

    var overview: String? {
        let text = switch self {
        case .movie(let movie): movie.overview
        case .series(let series): series.overview
        }

        guard let text, !text.trimmed().isEmpty else { return nil }
        return text
    }

    var year: Int {
        switch self {
        case .movie(let movie): movie.year
        case .series(let series): series.year
        }
    }

    /// The short line under the name: "Movie · 2024 · 2h 46m · Sci-Fi, Adventure".
    var facts: [String] {
        var facts: [String] = [kind]

        if year > 0 {
            facts.append(String(year))
        }

        switch self {
        case .movie(let movie):
            if let runtime = movie.runtimeLabel { facts.append(runtime) }
            if !movie.genres.isEmpty { facts.append(movie.genreLabel) }
        case .series(let series):
            if series.seasonCount == 1 {
                facts.append(String(localized: "1 season"))
            } else if series.seasonCount > 1 {
                facts.append(String(localized: "\(series.seasonCount) seasons"))
            }

            if !series.genres.isEmpty { facts.append(series.genreLabel) }
        }

        return facts
    }
}

/// How much of a TV show to fetch.
enum SeriesScope {
    case everything
    case latestSeason
}
