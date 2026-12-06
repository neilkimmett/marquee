import Foundation
import Network
import Security

#if os(iOS)
import UIKit
#endif

/// Marquee Hub, the small server on the Mac that runs Radarr, Sonarr and Plex (`hub/` in this repo).
///
/// Marquee finds it on the home network with Bonjour and asks to be set up. Once someone approves
/// this device on the hub's page, the hub hands over the servers' addresses and keys, the request
/// defaults, the Plex account and, for phones, a Tailscale key. Marquee checks back on later launches
/// so changes made on the hub reach every device.
@MainActor
@Observable
final class Hub {
    static let shared = Hub()

    enum State: Equatable {
        case idle
        case searching
        case notFound
        /// Asked to be set up; someone needs to approve it on the hub's page.
        case waiting(hub: String, admin: String?)
        case applying
        case denied
        case failed(message: String, detail: String?)
    }

    private(set) var state: State = .idle

    /// The hub that set this device up, if one did.
    private(set) var pairedHub: String? = dependencies.store.string(forKey: "hubName") {
        didSet { dependencies.store.set(pairedHub, forKey: "hubName") }
    }

    private(set) var lastSynced: Date?

    private var url: URL? {
        get { dependencies.store.string(forKey: "hubURL").flatMap(URL.init(string:)) }
        set { dependencies.store.set(newValue?.absoluteString, forKey: "hubURL") }
    }

    /// This device's secret, chosen here and only usable once the hub approves it.
    private var token: String {
        if let token = dependencies.store.string(forKey: "hubToken") { return token }

        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        dependencies.store.set(token, forKey: "hubToken")

        return token
    }

    private var deviceId: String {
        if let id = dependencies.store.string(forKey: "hubDeviceId") { return id }

        let id = UUID().uuidString
        dependencies.store.set(id, forKey: "hubDeviceId")

        return id
    }

    @ObservationIgnored private var pairing: Task<Void, Never>?

    var isBusy: Bool {
        switch state {
        case .searching, .waiting, .applying: true
        default: false
        }
    }

    // MARK: Pairing

    /// Finds the hub, asks to be set up, and waits for approval. Safe to call while already pairing.
    func pair() {
        guard pairing == nil else { return }

        pairing = Task {
            await runPairing()
            pairing = nil
        }
    }

    func cancel() {
        pairing?.cancel()
        pairing = nil
        state = .idle
    }

    private func runPairing() async {
        state = .searching

        guard let found = await Self.discover(for: .seconds(8)) else {
            state = .notFound
            return
        }

        do {
            var response = try await ask(found.url)
            state = .waiting(hub: found.name, admin: response.admin)

            // approval happens on another device, so check back every couple of seconds
            let deadline = Date.now.addingTimeInterval(15 * 60)

            while Date.now < deadline {
                if let config = try await fetchConfig(from: found.url) {
                    url = found.url
                    try await apply(config)
                    return
                }

                response = try await status(at: found.url)

                switch response.status {
                case "denied":
                    state = .denied
                    return
                case "unknown":
                    // removed on the hub while waiting: ask again
                    response = try await ask(found.url)
                default:
                    break
                }

                try await Task.sleep(for: .seconds(2))
            }

            state = .failed(message: String(localized: "Nobody approved this \(Device.kind) in time."), detail: nil)
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .failed(message: String(localized: "Couldn't set up from Marquee Hub."), detail: technicalDetail(error))
        }
    }

    // MARK: Staying in step

    /// Picks up changes made on the hub. Quiet: a hub that's off or away just means no changes.
    func sync() async {
        guard pairedHub != nil, !isBusy else { return }

        var config: Config?

        if let url {
            config = try? await fetchConfig(from: url)
        }

        // the Mac may have a new address; look for it again
        if config == nil, let found = await Self.discover(for: .seconds(4)) {
            config = try? await fetchConfig(from: found.url)
            if config != nil { url = found.url }
        }

        guard let config else { return }

        try? await apply(config, quietly: true)
    }

    /// Forgets the hub. The servers it set up stay as they are.
    func forget() {
        cancel()
        pairedHub = nil
        url = nil
        dependencies.store.removeObject(forKey: "hubToken")
    }

    // MARK: Applying

    struct Config: Decodable, Equatable {
        struct HubInfo: Decodable, Equatable {
            let name: String
            let admin: String?
        }

        struct Server: Decodable, Equatable {
            let url: String
            let alternateURL: String
            let apiKey: String
            let qualityProfile: Int?
            let rootFolder: String?
        }

        struct PlexAccount: Decodable, Equatable {
            let token: String
            let server: String
        }

        struct TailscaleKey: Decodable, Equatable {
            let authKey: String
        }

        let hub: HubInfo
        let radarr: Server?
        let sonarr: Server?
        let plex: PlexAccount?
        let tailscale: TailscaleKey?
    }

    private func apply(_ config: Config, quietly: Bool = false) async throws {
        if !quietly { state = .applying }

        do {
            for (type, server) in [(InstanceType.radarr, config.radarr), (.sonarr, config.sonarr)] {
                guard let server else { continue }

                let saved = AppSettings.shared.instances.first { $0.type == type }
                let changed = saved?.url != server.url || saved?.alternateURL != server.alternateURL || saved?.apiKey != server.apiKey

                if changed {
                    try await Library.shared.saveServer(type, url: server.url, alternateURL: server.alternateURL, apiKey: server.apiKey)
                }

                if let profile = server.qualityProfile, let folder = server.rootFolder {
                    RequestDefaults.save(profile: profile, folder: folder, for: type)
                }
            }

            if let plex = config.plex, Plex.shared.token != plex.token || Plex.shared.server?.id != plex.server {
                try await Plex.shared.adopt(token: plex.token, serverId: plex.server)
            }

            pairedHub = config.hub.name
            lastSynced = .now
            state = .idle
        } catch {
            if !quietly {
                state = .failed(message: String(localized: "The hub's settings didn't work from here."), detail: technicalDetail(error))
            }
            throw error
        }

        // last, and not waited for: joining can take a while and isn't needed at home
        if let key = config.tailscale?.authKey, Tailnet.isAvailable, !Tailnet.shared.hasJoined {
            Task { await Tailnet.shared.join(authKey: key) }
        }

        await Library.shared.refresh()
    }

    // MARK: Talking to the hub

    private struct Response: Decodable {
        let status: String
        let admin: String?
    }

    private func ask(_ hub: URL) async throws -> Response {
        var request = URLRequest(url: hub.appending(path: "pair"), timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body = [
            "id": deviceId,
            "name": Self.deviceName,
            "kind": Device.kind,
            "token": token,
        ]

        // so the hub can mint this device a Tailscale key, and remove its node if it's removed
        if Tailnet.isAvailable {
            body["tailnetHost"] = Tailnet.hostName
        }

        request.httpBody = try JSONEncoder().encode(body)

        let (data, _) = try await URLSession.shared.data(for: request)

        return try JSONDecoder().decode(Response.self, from: data)
    }

    private func status(at hub: URL) async throws -> Response {
        let (data, _) = try await URLSession.shared.data(for: configRequest(hub))
        return try JSONDecoder().decode(Response.self, from: data)
    }

    /// The setup, or nil while this device isn't approved.
    private func fetchConfig(from hub: URL) async throws -> Config? {
        let (data, response) = try await URLSession.shared.data(for: configRequest(hub))

        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }

        return try JSONDecoder().decode(Config.self, from: data)
    }

    private func configRequest(_ hub: URL) -> URLRequest {
        var url = hub.appending(path: "config")

        // the hub mints a single-use key for phones that haven't joined yet
        if Tailnet.isAvailable, !Tailnet.shared.hasJoined {
            url.append(queryItems: [
                URLQueryItem(name: "tailscale", value: "join"),
                URLQueryItem(name: "host", value: Tailnet.hostName),
            ])
        }

        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private static var deviceName: String {
        #if os(iOS)
            UIDevice.current.name
        #else
            ProcessInfo.processInfo.hostName.replacingOccurrences(of: ".local", with: "")
        #endif
    }

    // MARK: Finding the hub

    struct Found: Sendable {
        let name: String
        let url: URL
    }

    /// Browses for `_marquee._tcp`. The hub puts its address in the TXT record, so there's nothing to resolve.
    nonisolated static func discover(for duration: Duration) async -> Found? {
        await withCheckedContinuation { continuation in
            let search = Search(continuation)
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_marquee._tcp", domain: nil), using: .tcp)

            browser.browseResultsChangedHandler = { results, _ in
                for result in results {
                    guard case .bonjour(let txt) = result.metadata,
                          let address = txt["url"], let url = URL(string: address)
                    else { continue }

                    search.finish(Found(name: txt["name"] ?? "Mac", url: url))
                    browser.cancel()
                    return
                }
            }

            browser.start(queue: .main)

            DispatchQueue.main.asyncAfter(deadline: .now() + duration.timeInterval) {
                search.finish(nil)
                browser.cancel()
            }
        }
    }

    /// Resumes the continuation once, whichever comes first: a hub or the time limit.
    private final class Search: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Found?, Never>?

        init(_ continuation: CheckedContinuation<Found?, Never>) {
            self.continuation = continuation
        }

        func finish(_ found: Found?) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()

            pending?.resume(returning: found)
        }
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
