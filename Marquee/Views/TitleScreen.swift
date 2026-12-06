import SwiftUI

/// The page for one movie or show: what it is, where it stands, and one thing to press.
struct TitleScreen: View {
    @Environment(Library.self) private var library

    let route: Route

    @State private var resolved: Title?
    @State private var notFound = false

    var body: some View {
        Group {
            if let resolved {
                TitleDetail(title: library.current(resolved))
            } else if notFound {
                ContentUnavailableView(
                    "Couldn't open that one",
                    systemImage: "questionmark.circle",
                    description: Text("Try searching for it by name instead.")
                )
            } else {
                ProgressView()
            }
        }
        .task {
            await resolve()
        }
    }

    func resolve() async {
        guard resolved == nil else { return }

        switch route {
        case .title(let title):
            resolved = title
        case .suggestion(let suggestion):
            resolved = try? await library.resolve(suggestion)
            notFound = resolved == nil
        }
    }
}

struct TitleDetail: View {
    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL

    let title: Title

    @State private var isWorking = false
    @State private var asked = false
    @State private var removed = false
    @State private var confirmsRemoval = false
    @State private var problem: (message: String, detail: String?)?

    @State private var plexLink: URL?
    @State private var plexProblem: (any Error)?

    var status: TitleStatus {
        library.status(of: title)
    }

    var body: some View {
        layout
            .background {
                Backdrop(url: title.backdrop)
            }
            .task(id: status.isWatchable) {
                await findInPlex()
            }
    }

    #if os(tvOS)
        /// Read from across the room: big name on the left, poster on the right.
        var layout: some View {
            HStack(alignment: .center, spacing: 90) {
                VStack(alignment: .leading, spacing: 30) {
                    Text(title.name)
                        .font(.system(size: 76, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)

                    facts

                    if status != .available {
                        standing
                    }

                    actions
                        .focusSection()

                    if let overview = title.overview {
                        Text(overview)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .lineLimit(5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                PosterImage(url: title.poster, name: title.name)
                    .frame(width: 400, height: 600)
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    #else
        /// Held in a hand: poster and name up top, the buttons under a thumb.
        var layout: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .bottom, spacing: 16) {
                        PosterImage(url: title.poster, name: title.name)
                            .frame(width: 120, height: 180)
                            .shadow(color: .black.opacity(0.5), radius: 12, y: 6)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(title.name)
                                .font(.title.weight(.bold))
                                .lineLimit(3)
                                .minimumScaleFactor(0.7)

                            facts
                        }
                    }

                    if status != .available {
                        standing
                    }

                    actions

                    if let overview = title.overview {
                        Text(overview)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    #endif

    var facts: some View {
        Text(title.facts.joined(separator: " · "))
            .font(sized(tv: .headline, phone: .subheadline))
            .foregroundStyle(.secondary)
    }

    var standing: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(status.headline, systemImage: status.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(status.tint)

            if case .downloading(let progress, _) = status {
                ProgressView(value: progress)
                    .tint(.marquee)
                    .frame(maxWidth: sized(tv: 560, phone: .infinity))
            }

            Text(status.detail)
                .font(.callout)

            TechnicalDetail(status.problem)
        }
    }

    @ViewBuilder
    var actions: some View {
        let stack = Device.isTV
            ? AnyLayout(HStackLayout(spacing: 30))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))

        stack {
            switch status {
            case .available:
                if title.isMovie {
                    askButton("Get it", symbol: "plus", scope: .everything)
                } else {
                    askButton("Get every season", symbol: "plus", scope: .everything)
                    askButton("Just the latest season", symbol: "sparkles.tv", scope: .latestSeason)
                }
            case .ready, .partlyReady:
                Button {
                    openPlex()
                } label: {
                    working(Label("Watch in Plex", systemImage: "play.fill"))
                }
                .actionButtonStyle()
                .disabled(isWorking)
            case .looking:
                Button {
                    act { try await library.lookAgain(for: title) }
                } label: {
                    working(Label("Look again now", systemImage: "arrow.clockwise"))
                }
                .actionButtonStyle()
                .disabled(isWorking)
            case .queued, .downloading, .finishing, .stuck, .comingSoon:
                EmptyView()
            }

            if library.canRemove(title) {
                Button(role: .destructive) {
                    confirmsRemoval = true
                } label: {
                    working(Label("Remove", systemImage: "xmark"))
                }
                .secondaryActionButtonStyle()
                .disabled(isWorking)
            }
        }
        .confirmationDialog("Remove \(title.name)?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                act(removing: true) { try await library.remove(title) }
            }
        } message: {
            Text("Marquee will stop looking for it and cancel any download. You can ask for it again later.")
        }

        if let problem {
            VStack(alignment: .leading, spacing: 6) {
                Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)

                TechnicalDetail(problem.detail)
            }
        } else if removed {
            Label("Removed. It won't be downloaded.", systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if asked {
            Label("Asked for it. Marquee will take it from here.", systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.green)
        } else if status.isWatchable, let plexProblem {
            VStack(alignment: .leading, spacing: 6) {
                Text("Plex will open on its home screen: \(plexProblem.localizedDescription)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TechnicalDetail((plexProblem as? Plex.Failure)?.detail)
            }
        }
    }

    func askButton(_ label: LocalizedStringKey, symbol: String, scope: SeriesScope) -> some View {
        Button {
            act { try await library.request(title, scope: scope) }
        } label: {
            working(Label(label, systemImage: symbol))
        }
        .actionButtonStyle()
        .disabled(isWorking)
    }

    @ViewBuilder
    func working(_ label: some View) -> some View {
        Group {
            if isWorking {
                ProgressView()
            } else {
                label
            }
        }
        // full width buttons on the phone
        .frame(maxWidth: sized(tv: nil, phone: .infinity))
    }

    func act(removing: Bool = false, _ action: @escaping () async throws -> Void) {
        guard !isWorking else { return }

        isWorking = true
        problem = nil

        Task {
            do {
                try await action()
                asked = !removing
                removed = removing
            } catch {
                problem = (error.localizedDescription, technicalDetail(error))
            }

            isWorking = false
        }
    }

    /// Looks the title up in Plex ahead of time, so the button opens it straight away.
    func findInPlex() async {
        guard status.isWatchable, Plex.shared.server != nil, plexLink == nil else { return }

        do {
            plexLink = try await Plex.shared.link(to: title)
            plexProblem = nil
        } catch is CancellationError {
            return
        } catch {
            plexProblem = error
        }
    }

    func openPlex() {
        isWorking = true

        Task {
            await findInPlex()

            let target = plexLink ?? URL(string: "plex://")

            isWorking = false

            guard let target else { return }

            openURL(target) { accepted in
                if !accepted {
                    problem = (String(localized: "Plex didn't open. Is it installed on this \(Device.kind)?"), target.absoluteString)
                }
            }
        }
    }
}
