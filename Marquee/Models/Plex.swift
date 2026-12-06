import Foundation

/// Plex, for handing off to the right movie or show when something is ready.
///
/// Linking uses Plex's own code flow: Marquee shows a short code, someone enters it at
/// plex.tv/link on their phone, and Plex hands back a token. Nothing is typed on the TV.
@MainActor
@Observable
final class Plex {
    static let shared = Plex()

    struct Server: Codable, Equatable, Identifiable, Hashable {
        /// Plex's `clientIdentifier` for the server, which the Plex app calls the machine identifier.
        let id: String
        let name: String
        let accessToken: String?
        let connections: [Connection]
    }

    struct Connection: Codable, Equatable, Hashable {
        let uri: String
        let local: Bool
        let relay: Bool
    }

    struct Pin: Decodable, Equatable, Identifiable {
        let id: Int
        let code: String
        let authToken: String?
    }

    enum Failure: LocalizedError {
        case codeExpired
        case unreachable(String)
        case notInLibrary

        var errorDescription: String? {
            switch self {
            case .codeExpired: String(localized: "The code ran out. Get a new one and try again.")
            case .unreachable: String(localized: "Couldn't reach the Plex server.")
            case .notInLibrary: String(localized: "Plex hasn't picked this one up yet.")
            }
        }

        var detail: String? {
            switch self {
            case .codeExpired, .notInLibrary: nil
            case .unreachable(let reason): reason
            }
        }
    }

    private(set) var token: String? = dependencies.store.string(forKey: "plexToken") {
        didSet { dependencies.store.set(token, forKey: "plexToken") }
    }

    private(set) var server: Server? = dependencies.store.string(forKey: "plexServer").flatMap(Plex.decode) {
        didSet { dependencies.store.set(server.flatMap(Plex.encode), forKey: "plexServer") }
    }

    var isLinked: Bool { token != nil }

    /// The connection that answered last, tried first next time.
    @ObservationIgnored private var workingURI: String?

    @ObservationIgnored private lazy var clientId: String = {
        if let id = dependencies.store.string(forKey: "plexClientId") { return id }

        let id = UUID().uuidString
        dependencies.store.set(id, forKey: "plexClientId")
        return id
    }()

    // MARK: Linking

    func requestCode() async throws -> Pin {
        try await account(.post, "/api/v2/pins", query: [.init(name: "strong", value: "false")])
    }

    /// Waits for the code to be entered at plex.tv/link, then stores the token.
    func waitForLink(_ pin: Pin) async throws {
        let deadline = Date.now.addingTimeInterval(15 * 60)

        while Date.now < deadline {
            try await Task.sleep(for: .seconds(2))

            let latest: Pin = try await account(.get, "/api/v2/pins/\(pin.id)")

            if let token = latest.authToken, !token.isEmpty {
                self.token = token
                return
            }
        }

        throw Failure.codeExpired
    }

    /// The Plex Media Servers this account can see.
    func servers() async throws -> [Server] {
        struct Resource: Decodable {
            let name: String
            let provides: String
            let clientIdentifier: String
            let accessToken: String?
            let connections: [Connection]?
        }

        let resources: [Resource] = try await account(.get, "/api/v2/resources", query: [
            .init(name: "includeHttps", value: "1"),
            .init(name: "includeRelay", value: "1"),
        ])

        return resources
            .filter { $0.provides.split(separator: ",").contains("server") }
            .map { Server(id: $0.clientIdentifier, name: $0.name, accessToken: $0.accessToken, connections: $0.connections ?? []) }
    }

    /// Uses an account token and server handed over by Marquee Hub, instead of linking by code.
    func adopt(token: String, serverId: String) async throws {
        if token != self.token {
            self.token = token
            server = nil
        }

        let servers = try await servers()

        guard let match = servers.first(where: { $0.id == serverId }) ?? servers.first else {
            throw AppError(String(localized: "This Plex account can't see any servers."))
        }

        choose(match)
    }

    func choose(_ server: Server) {
        self.server = server
        workingURI = nil
    }

    func unlink() {
        token = nil
        server = nil
        workingURI = nil
    }

    // MARK: Handing off

    /// The Plex app link straight to `title`'s page, ready to press play.
    func link(to title: Title) async throws -> URL {
        guard let server else { throw Failure.notInLibrary }

        let ratingKey = try await find(title, on: server)

        var components = URLComponents()
        components.scheme = "plex"
        components.host = "preplay"
        components.path = "/"
        components.queryItems = [
            .init(name: "metadataKey", value: "/library/metadata/\(ratingKey)"),
            .init(name: "server", value: server.id),
        ]

        guard let url = components.url else { throw Failure.notInLibrary }

        return url
    }

    private func find(_ title: Title, on server: Server) async throws -> String {
        struct Sections: Decodable {
            let MediaContainer: Container

            struct Container: Decodable {
                let Directory: [Section]?
            }

            struct Section: Decodable {
                let key: String
                let type: String
            }
        }

        struct Items: Decodable {
            let MediaContainer: Container

            struct Container: Decodable {
                let Metadata: [Item]?
            }

            struct Item: Decodable {
                let ratingKey: String
                let title: String
                let year: Int?
                let Guid: [Guid]?
            }

            struct Guid: Decodable {
                let id: String
            }
        }

        let (base, sections): (String, Sections) = try await firstReachable(on: server) { try await self.media($0, "/library/sections", on: server) }

        let type = title.isMovie ? "movie" : "show"
        let wanted: Set<String> = switch title {
        case .movie(let movie): Set(["tmdb://\(movie.tmdbId)", movie.imdbId.map { "imdb://\($0)" }].compactMap { $0 })
        case .series(let series): Set(["tvdb://\(series.tvdbId)", series.tmdbId.map { "tmdb://\($0)" }].compactMap { $0 })
        }

        var nearMiss: String?

        for section in sections.MediaContainer.Directory ?? [] where section.type == type {
            let items: Items = try await media(base, "/library/sections/\(section.key)/all", on: server, query: [
                .init(name: "title", value: title.name),
                .init(name: "includeGuids", value: "1"),
            ])

            for item in items.MediaContainer.Metadata ?? [] {
                if item.Guid?.contains(where: { wanted.contains($0.id) }) == true {
                    return item.ratingKey
                }

                // older libraries on the legacy agents have no external ids to compare
                if item.title.localizedCaseInsensitiveCompare(title.name) == .orderedSame, abs((item.year ?? 0) - title.year) <= 1 {
                    nearMiss = nearMiss ?? item.ratingKey
                }
            }
        }

        if let nearMiss { return nearMiss }

        throw Failure.notInLibrary
    }

    /// Tries the server's addresses, local ones first, and remembers the one that answers.
    private func firstReachable<T>(on server: Server, _ attempt: (String) async throws -> T) async throws -> (String, T) {
        let ordered = server.connections.sorted { rank($0) < rank($1) }.map(\.uri)
        let candidates = workingURI.map { [$0] + ordered.filter { $0 != workingURI } } ?? ordered

        var lastError: (any Error)?

        for uri in candidates {
            do {
                let result = try await attempt(uri)
                workingURI = uri
                return (uri, result)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }

        throw Failure.unreachable(lastError.map { String(describing: $0) } ?? "\(server.name) has no addresses")
    }

    private func rank(_ connection: Connection) -> Int {
        connection.relay ? 2 : connection.local ? 0 : 1
    }

    // MARK: Requests

    private enum Method: String {
        case get = "GET"
        case post = "POST"
    }

    private func account<T: Decodable>(_ method: Method, _ path: String, query: [URLQueryItem] = []) async throws -> T {
        guard let url = URL(string: "https://plex.tv\(path)")?.appending(queryItems: query) else {
            throw URLError(.badURL)
        }

        return try await send(url, method: method, token: token, timeout: 15)
    }

    private func media<T: Decodable>(_ base: String, _ path: String, on server: Server, query: [URLQueryItem] = []) async throws -> T {
        guard let url = URL(string: base + path)?.appending(queryItems: query) else {
            throw URLError(.badURL)
        }

        // through Tailscale too, when it's on, for servers only reachable on the tailnet
        return try await send(url, method: .get, token: server.accessToken ?? token, timeout: 6, session: API.session)
    }

    private func send<T: Decodable>(
        _ url: URL, method: Method, token: String?, timeout: TimeInterval, session: URLSession = .shared
    ) async throws -> T {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Marquee", forHTTPHeaderField: "X-Plex-Product")
        request.setValue(Device.isTV ? "tvOS" : "iOS", forHTTPHeaderField: "X-Plex-Platform")
        request.setValue(Device.kind, forHTTPHeaderField: "X-Plex-Device-Name")
        request.setValue(clientId, forHTTPHeaderField: "X-Plex-Client-Identifier")

        if let token {
            request.setValue(token, forHTTPHeaderField: "X-Plex-Token")
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 599

        guard (200..<300).contains(status) else {
            if status == 401, url.host() == "plex.tv" {
                self.token = nil
            }

            throw API.Error.badStatusCode(code: status)
        }

        return try JSONDecoder().decode(T.self, from: data)
    }

    private nonisolated static func decode(_ raw: String) -> Server? {
        try? JSONDecoder().decode(Server.self, from: Data(raw.utf8))
    }

    private nonisolated static func encode(_ server: Server) -> String? {
        (try? JSONEncoder().encode(server)).flatMap { String(data: $0, encoding: .utf8) }
    }
}
