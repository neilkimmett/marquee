import SwiftUI

/// Where a title stands, in words that need no knowledge of Radarr or Sonarr.
enum TitleStatus: Equatable {
    /// Not asked for yet.
    case available
    case queued
    case downloading(progress: Double, finishes: Date?)
    case finishing
    /// `problem` is the technical reason, for whoever looks after the server.
    case stuck(problem: String?)
    case ready(next: Date?)
    case partlyReady(have: Int, total: Int, next: Date?)
    case comingSoon(Date?)
    case looking

    var isOnItsWay: Bool {
        switch self {
        case .queued, .downloading, .finishing, .stuck: true
        default: false
        }
    }

    var isWatchable: Bool {
        switch self {
        case .ready, .partlyReady: true
        default: false
        }
    }

    var headline: String {
        switch self {
        case .available:
            String(localized: "Not asked for yet")
        case .queued:
            String(localized: "In line to download")
        case .downloading:
            String(localized: "Downloading")
        case .finishing:
            String(localized: "Almost ready")
        case .stuck:
            String(localized: "Hit a snag")
        case .ready:
            String(localized: "Ready to watch")
        case .partlyReady(let have, let total, _):
            String(localized: "\(have) of \(total) episodes ready")
        case .comingSoon(let date):
            if let date, date > .now {
                String(localized: "Coming \(friendlyDay(date))")
            } else {
                String(localized: "Not out yet")
            }
        case .looking:
            String(localized: "Looking for it")
        }
    }

    var detail: String {
        switch self {
        case .available:
            ""
        case .queued:
            String(localized: "It will start in a moment.")
        case .downloading(let progress, let finishes):
            timeLeft(until: finishes) ?? String(localized: "\(Int(progress * 100))% done")
        case .finishing:
            String(localized: "Just tidying up. A minute or two.")
        case .stuck:
            String(localized: "This one needs a hand from whoever looks after the server.")
        case .ready(let next):
            if let next, next > .now {
                String(localized: "Next episode \(friendlyDay(next)).")
            } else {
                String(localized: "It's waiting for you in Plex.")
            }
        case .partlyReady(_, _, let next):
            if let next, next > .now {
                String(localized: "Next episode \(friendlyDay(next)).")
            } else {
                String(localized: "Still looking for the rest.")
            }
        case .comingSoon:
            String(localized: "It will download by itself as soon as it's out.")
        case .looking:
            String(localized: "No good copy has turned up yet. Marquee keeps checking.")
        }
    }

    /// A few words for under a poster.
    var caption: String {
        switch self {
        case .downloading(let progress, let finishes):
            timeLeft(until: finishes) ?? String(localized: "\(Int(progress * 100))% done")
        case .ready(let next):
            if let next, next > .now {
                String(localized: "Next episode \(friendlyDay(next))")
            } else {
                headline
            }
        default:
            headline
        }
    }

    var symbol: String {
        switch self {
        case .available: "plus.circle.fill"
        case .queued: "hourglass"
        case .downloading: "arrow.down.circle.fill"
        case .finishing: "sparkles"
        case .stuck: "exclamationmark.triangle.fill"
        case .ready, .partlyReady: "checkmark.circle.fill"
        case .comingSoon: "calendar"
        case .looking: "binoculars.fill"
        }
    }

    /// The bare glyph for the small round badge on a poster.
    var badge: String {
        switch self {
        case .available: "plus"
        case .queued: "hourglass"
        case .downloading: "arrow.down"
        case .finishing: "sparkles"
        case .stuck: "exclamationmark"
        case .ready, .partlyReady: "checkmark"
        case .comingSoon: "calendar"
        case .looking: "binoculars.fill"
        }
    }

    var tint: Color {
        switch self {
        case .available: .white
        case .queued, .downloading, .finishing: .marquee
        case .stuck: .orange
        case .ready, .partlyReady: .green
        case .comingSoon: .cyan
        case .looking: .white
        }
    }

    private func timeLeft(until date: Date?) -> String? {
        guard let date else { return nil }

        let minutes = Int((date.timeIntervalSinceNow / 60).rounded(.up))

        if minutes <= 0 { return nil }
        if minutes == 1 { return String(localized: "About a minute left") }
        if minutes < 60 { return String(localized: "About \(minutes) minutes left") }

        let hours = minutes / 60
        let rest = (minutes % 60) / 5 * 5

        if rest == 0 {
            return hours == 1
                ? String(localized: "About an hour left")
                : String(localized: "About \(hours) hours left")
        }

        return String(localized: "About \(hours) hr \(rest) min left")
    }
}

extension TitleStatus {
    /// The technical reason behind `.stuck`, shown small and grey.
    var problem: String? {
        if case .stuck(let problem) = self { return problem }
        return nil
    }
}

extension QueueItem {
    /// What Radarr or Sonarr says is wrong, as one line: "Unable to Import Automatically: No files found… (SABnzbd)".
    var problemDescription: String {
        var details: [String] = []

        if let errorMessage, !errorMessage.trimmed().isEmpty {
            details.append(errorMessage.trimmed())
        }

        for message in messages.flatMap(\.messages) where !details.contains(message) {
            details.append(message)
        }

        var line = details.isEmpty ? extendedStatusLabel : "\(extendedStatusLabel): \(details.joined(separator: " "))"

        if let client = downloadClient, !client.isEmpty {
            line += " (\(client))"
        }

        return line
    }
}

/// The technical version of an error, for whoever looks after the server.
func technicalDetail(_ error: any Error) -> String {
    if let error = error as? Library.RequestError {
        return error.detail ?? error.localizedDescription
    }

    if let error = error as? Plex.Failure {
        return error.detail ?? error.localizedDescription
    }

    guard let error = error as? API.Error else {
        return String(describing: error)
    }

    switch FailedRequest.Reason(error) {
    case .status(let code, let message):
        return message.map { "HTTP \(code): \($0)" } ?? "HTTP \(code)"
    case .decoding(let text), .transport(let text):
        return text
    }
}

/// Small grey text with the technical reason something went wrong.
struct TechnicalDetail: View {
    let text: String?

    init(_ text: String?) {
        self.text = text
    }

    var body: some View {
        if let text, !text.isEmpty {
            Text(text)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(3)
        }
    }
}

/// "today", "tomorrow", "Friday", "3 March", "3 March 2027".
func friendlyDay(_ date: Date, relativeTo now: Date = .now) -> String {
    let calendar = Calendar.current

    if calendar.isDate(date, inSameDayAs: now) { return String(localized: "today") }

    let days = calendar.dateComponents(
        [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)
    ).day ?? 0

    if days == 1 { return String(localized: "tomorrow") }
    if days == -1 { return String(localized: "yesterday") }
    if (2...6).contains(days) { return date.formatted(.dateTime.weekday(.wide)) }

    if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
        return date.formatted(.dateTime.day().month(.wide))
    }

    return date.formatted(.dateTime.day().month(.wide).year())
}

extension Color {
    /// The warm bulb yellow of a cinema marquee.
    static let marquee = Color(red: 1.0, green: 0.78, blue: 0.24)
}

extension ShapeStyle where Self == Color {
    static var marquee: Color { Color.marquee }
}
