import SwiftUI
import Sentry

/// The one technical corner of the app: where the servers are, and what quality to ask for.
struct SetupView: View {
    let isWelcome: Bool

    @State private var plexLinking = PlexLinking()

    var body: some View {
        NavigationStack {
            Form {
                if isWelcome {
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Welcome to Marquee")
                                .font(.title2.weight(.bold))

                            Text("Connect Radarr for movies, Sonarr for TV shows, or both. This only needs doing once.")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 12)
                    }
                }

                // first, so the servers below can use their Tailscale addresses
                if Tailnet.isAvailable {
                    TailscaleSection()
                }

                ServerSection(type: .radarr)
                ServerSection(type: .sonarr)
                PlexSection(linking: plexLinking)

                if Device.isTV {
                    Section {
                        Text("Typing is easier from an iPhone: select a field, then tap the keyboard notification on the phone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(isWelcome ? "" : "Setup")
        }
        .fullScreenCover(item: $plexLinking.pin) { pin in
            PlexCodeView(pin: pin) { plexLinking.cancel() }
        }
    }
}

/// The in-progress Plex link, owned by the Setup screen so its code can cover the whole screen.
@MainActor
@Observable
final class PlexLinking {
    var pin: Plex.Pin?
    var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        pin = nil
    }
}

struct ServerSection: View {
    @Environment(Library.self) private var library

    let type: InstanceType

    @State private var address = ""
    @State private var key = ""
    @State private var isConnecting = false
    @State private var note: String?
    @State private var failed = false
    @State private var detail: String?

    // bumped to re-read the stored defaults after a picker writes them
    @State private var revision = 0

    private let settings = AppSettings.shared

    var saved: Instance? {
        settings.instances.first { $0.type == type }
    }

    var body: some View {
        Section {
            TextField(type == .radarr ? "Address, like http://192.168.1.20:7878" : "Address, like http://192.168.1.20:8989", text: $address)
                .textContentType(.URL)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            TextField("API key", text: $key)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            Button {
                Task { await connect() }
            } label: {
                if isConnecting {
                    ProgressView()
                } else {
                    Text(saved == nil ? "Connect" : "Reconnect")
                }
            }
            .disabled(address.trimmed().isEmpty || key.trimmed().isEmpty || isConnecting)

            if let saved, !saved.qualityProfiles.isEmpty, !saved.rootFolders.isEmpty {
                Picker("Quality to ask for", selection: profile(saved)) {
                    ForEach(saved.qualityProfiles) { Text($0.name).tag($0.id) }
                }

                Picker("Save to", selection: folder(saved)) {
                    ForEach(saved.rootFolders) { Text($0.label).tag($0.label) }
                }
            }

            if saved != nil {
                Button("Disconnect", role: .destructive) {
                    disconnect()
                }
            }
        } header: {
            Text(type == .radarr ? "Movies (Radarr)" : "TV shows (Sonarr)")
        } footer: {
            if let note {
                VStack(alignment: .leading, spacing: 6) {
                    Label(note, systemImage: failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(failed ? .orange : .green)

                    TechnicalDetail(detail)
                }
            } else if let saved {
                Text("Connected to \(saved.name ?? type.rawValue) \(saved.version ?? "")")
            }
        }
        .onAppear {
            address = saved?.url ?? address
            key = saved?.apiKey ?? key
        }
    }

    func connect() async {
        isConnecting = true
        note = nil
        detail = nil

        var instance = saved ?? Instance()
        instance.type = type
        instance.label = type.rawValue
        instance.url = normalized(address)
        instance.apiKey = key.trimmed()

        do {
            let status = try await dependencies.api.instance.status(instance)

            guard Library.isDemo || status.appName.caseInsensitiveCompare(type.rawValue) == .orderedSame else {
                throw AppError(String(localized: "That address belongs to \(status.appName), not \(type.rawValue)."))
            }

            instance.name = status.instanceName
            instance.version = status.version
            instance.rootFolders = try await dependencies.api.instance.rootFolders(instance)
            instance.qualityProfiles = try await dependencies.api.instance.qualityProfiles(instance)

            settings.saveInstance(instance)
            address = instance.url

            failed = false
            note = String(localized: "Connected to \(status.instanceName) \(status.version)")

            await library.refresh()
        } catch {
            failed = true
            note = (error as? API.Error)?.recoverySuggestionFallback ?? error.localizedDescription
            detail = error is AppError ? nil : technicalDetail(error)
        }

        isConnecting = false
    }

    func disconnect() {
        guard let saved else { return }

        settings.deleteInstance(saved)

        address = ""
        key = ""
        note = nil

        library.connect()
    }

    func normalized(_ string: String) -> String {
        var value = string.trimmed()

        if !value.contains("://") {
            value = "http://" + value
        }

        return value.untrailingSlashIt ?? value
    }

    func profile(_ instance: Instance) -> Binding<Int> {
        Binding {
            _ = revision
            let stored = RequestDefaults.profile(for: type)
            return instance.qualityProfiles.contains { $0.id == stored } ? stored : instance.qualityProfiles[0].id
        } set: {
            RequestDefaults.save(profile: $0, folder: folder(instance).wrappedValue, for: type)
            revision += 1
        }
    }

    func folder(_ instance: Instance) -> Binding<String> {
        Binding {
            _ = revision
            let stored = RequestDefaults.folder(for: type)
            return instance.rootFolders.contains { $0.label == stored } ? stored : instance.rootFolders[0].label
        } set: {
            RequestDefaults.save(profile: profile(instance).wrappedValue, folder: $0, for: type)
            revision += 1
        }
    }
}

/// What to ask for when something is requested. Stored under the same keys Ruddarr uses.
enum RequestDefaults {
    static func profile(for type: InstanceType) -> Int {
        switch type {
        case .radarr: movies.qualityProfile
        case .sonarr: series.qualityProfile
        }
    }

    static func folder(for type: InstanceType) -> String {
        switch type {
        case .radarr: movies.rootFolder
        case .sonarr: series.rootFolder
        }
    }

    static func save(profile: Int, folder: String, for type: InstanceType) {
        switch type {
        case .radarr:
            let defaults = MovieDefaults(
                monitor: .movieOnly, monitored: true, rootFolder: folder, qualityProfile: profile, minimumAvailability: .released
            )

            dependencies.store.set(defaults.rawValue, forKey: "movieDefaults")
        case .sonarr:
            let defaults = SeriesDefaults(monitor: .all, rootFolder: folder, seasonFolder: true, qualityProfile: profile)

            dependencies.store.set(defaults.rawValue, forKey: "seriesDefaults")
        }
    }

    static var movies: MovieDefaults {
        MovieDefaults(rawValue: dependencies.store.string(forKey: "movieDefaults") ?? "") ?? .init()
    }

    static var series: SeriesDefaults {
        SeriesDefaults(rawValue: dependencies.store.string(forKey: "seriesDefaults") ?? "") ?? .init()
    }
}

/// Links a Plex account so "Watch in Plex" opens the right movie or show.
struct PlexSection: View {
    let linking: PlexLinking

    @State private var plex = Plex.shared
    @State private var servers: [Plex.Server] = []
    @State private var isWorking = false
    @State private var failure: (any Error)?

    var body: some View {
        Section {
            if plex.isLinked {
                linked
            } else {
                Button {
                    linking.task = Task { await link() }
                } label: {
                    if isWorking { ProgressView() } else { Text("Link Plex") }
                }
                .disabled(isWorking)
            }
        } header: {
            Text("Watching (Plex)")
        } footer: {
            if let failure {
                VStack(alignment: .leading, spacing: 6) {
                    Label(failure.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)

                    TechnicalDetail(technicalDetail(failure))
                }
            } else if plex.server == nil {
                Text("Optional. With Plex linked, \u{201C}Watch in Plex\u{201D} opens the movie or show itself, not just the Plex app.")
            } else {
                Text("\u{201C}Watch in Plex\u{201D} opens titles on this server.")
            }
        }
        .task(id: plex.isLinked) {
            guard plex.isLinked, servers.isEmpty else { return }
            await loadServers()
        }
        .task {
            if DebugLaunch.startsPlexLink, !plex.isLinked { await link() }
        }
    }

    @ViewBuilder
    var linked: some View {
        if servers.count > 1 {
            Picker("Server", selection: Binding(get: { plex.server }, set: { $0.map(plex.choose) })) {
                ForEach(servers) { Text($0.name).tag(Optional($0)) }
            }
        } else if let server = plex.server {
            LabeledContent("Server", value: server.name)
        } else if isWorking {
            ProgressView()
        }

        Button("Unlink Plex", role: .destructive) {
            plex.unlink()
            servers = []
            failure = nil
        }
    }

    func link() async {
        isWorking = true
        failure = nil

        do {
            let pin = try await plex.requestCode()
            linking.pin = pin
            isWorking = false

            try await plex.waitForLink(pin)
            linking.pin = nil

            await loadServers()
        } catch is CancellationError {
            linking.pin = nil
        } catch {
            linking.pin = nil
            failure = error
            leaveBreadcrumb(.error, category: "plex", message: "Link failed", data: ["error": technicalDetail(error)])
        }

        isWorking = false
    }

    func loadServers() async {
        isWorking = true

        do {
            servers = try await Plex.shared.servers()

            // keep the chosen server, with its addresses refreshed, or pick the only one
            if let current = plex.server, let fresh = servers.first(where: { $0.id == current.id }) {
                plex.choose(fresh)
            } else if let first = servers.first {
                plex.choose(first)
            }

            if servers.isEmpty {
                failure = AppError(String(localized: "This Plex account can't see any servers."))
            }
        } catch {
            failure = error
        }

        isWorking = false
    }
}

struct PlexCodeView: View {
    let pin: Plex.Pin
    let cancel: () -> Void

    #if os(iOS)
        /// On the phone itself: open plex.tv/link in Safari and type the code there.
        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                Text("Link Plex")
                    .font(.largeTitle.weight(.bold))

                Text("Open plex.tv/link, sign in, and enter this code:")
                    .foregroundStyle(.secondary)

                Text(verbatim: pin.code)
                    .font(.system(size: 56, weight: .heavy, design: .monospaced))
                    .kerning(10)
                    .foregroundStyle(.marquee)
                    .textSelection(.enabled)

                Link(destination: URL(string: "https://plex.tv/link")!) {
                    Label("Open plex.tv/link", systemImage: "safari")
                        .frame(maxWidth: .infinity)
                }
                .actionButtonStyle()

                Text("Come back here afterwards. This screen closes by itself once it's done.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Button("Cancel", action: cancel)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Backdrop(url: nil)
            }
        }
    #else
    var body: some View {
        HStack(spacing: 120) {
            VStack(alignment: .leading, spacing: 20) {
                Text("Link Plex")
                    .font(.largeTitle.weight(.bold))
                    .padding(.bottom, 20)

                Text("On your phone, go to")
                    .foregroundStyle(.secondary)

                Text(verbatim: "plex.tv/link")
                    .font(.title2.weight(.semibold))

                Text("and enter this code:")
                    .foregroundStyle(.secondary)

                Text(verbatim: pin.code)
                    .font(.system(size: 90, weight: .heavy, design: .monospaced))
                    .kerning(16)
                    .foregroundStyle(.marquee)

                Text("Or scan the square with the phone's camera. This screen closes by itself once it's done.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 700, alignment: .leading)

                Button("Cancel", action: cancel)
                .padding(.top, 30)
            }

            AsyncImage(url: URL(string: "https://plex.tv/api/v2/pins/qr/\(pin.code)")) { image in
                image.resizable().interpolation(.none).scaledToFit().padding(20)
            } placeholder: {
                ProgressView()
            }
            .frame(width: 440, height: 440)
            // Plex draws the QR code in white on transparent
            .background(.black, in: .rect(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.25), lineWidth: 2))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Backdrop(url: nil)
        }
    }
    #endif
}
