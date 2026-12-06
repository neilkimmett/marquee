import Foundation

#if canImport(TailscaleKit)
import TailscaleKit
#endif

/// Marquee's own small Tailscale node, so the phone can reach Radarr and Sonarr away from
/// home without the Tailscale app running.
///
/// It joins the tailnet once with an auth key, then keeps its identity on the device and
/// rejoins by itself on later launches. Requests to the servers go through it; nothing
/// else on the phone does.
@MainActor
@Observable
final class Tailnet {
    static let shared = Tailnet()

    enum State: Equatable {
        case off
        case joining
        case connected(address: String?)
        case failed(message: String, detail: String?)
    }

    enum Failure: LocalizedError {
        case timedOut

        var errorDescription: String? {
            String(localized: "Tailscale didn't answer. Check the key hasn't expired or been used up.")
        }
    }

    /// Only the iPhone and iPad builds include Tailscale. The Apple TV stays at home.
    static var isAvailable: Bool {
        #if canImport(TailscaleKit)
            true
        #else
            false
        #endif
    }

    private(set) var state: State = .off

    /// Whether this device has joined, and so can rejoin without a key.
    private(set) var hasJoined: Bool = dependencies.store.bool(forKey: "tailnetJoined") {
        didSet { dependencies.store.set(hasJoined, forKey: "tailnetJoined") }
    }

    #if canImport(TailscaleKit)
        @ObservationIgnored private var node: TailscaleNode?
    #endif

    private var directory: URL {
        URL.applicationSupportDirectory.appending(path: "tailscale", directoryHint: .isDirectory)
    }

    /// Rejoins on launch if this device joined before.
    func resume() async {
        guard hasJoined else { return }

        switch state {
        case .off, .failed: await start(authKey: nil)
        case .joining, .connected: return
        }
    }

    func join(authKey: String) async {
        await start(authKey: authKey.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Leaves the tailnet and forgets this device's identity. Joining again needs a new key.
    func leave() async {
        #if canImport(TailscaleKit)
            try? await node?.close()
            node = nil
        #endif

        API.session = .shared
        try? FileManager.default.removeItem(at: directory)

        hasJoined = false
        state = .off
    }

    /// iOS can reclaim the node's local proxy while the app is suspended, so make a fresh
    /// session pointing at it whenever the app comes back.
    func reconnect() async {
        #if canImport(TailscaleKit)
            guard let node, case .connected = state else { return }

            if let session = try? await Self.session(through: node) {
                API.session = session
            }
        #endif
    }

    private func start(authKey: String?) async {
        #if canImport(TailscaleKit)
            state = .joining

            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

                if let node {
                    try? await node.close()
                    self.node = nil
                }

                let config = Configuration(
                    hostName: Self.hostName,
                    path: directory.path(percentEncoded: false),
                    authKey: authKey,
                    controlURL: kDefaultControlURL,
                    ephemeral: false
                )

                let node = try TailscaleNode(config: config, logger: nil)
                self.node = node

                // `up()` waits for login, which never comes with a bad or spent key
                try await withThrowingTaskGroup(of: Void.self) { group in
                    group.addTask { try await node.up() }
                    group.addTask {
                        try await Task.sleep(for: .seconds(45))
                        throw Failure.timedOut
                    }

                    try await group.next()
                    group.cancelAll()
                }

                API.session = try await Self.session(through: node)

                hasJoined = true
                state = .connected(address: try? await node.addrs().ip4)
            } catch {
                try? await node?.close()
                node = nil
                API.session = .shared

                state = error is Failure
                    ? .failed(message: error.localizedDescription, detail: nil)
                    : .failed(message: String(localized: "Couldn't join Tailscale."), detail: technicalDetail(error))
            }
        #endif
    }

    #if canImport(TailscaleKit)
        private static func session(through node: TailscaleNode) async throws -> URLSession {
            let (configuration, _) = try await URLSessionConfiguration.tailscaleSession(node)
            configuration.waitsForConnectivity = false

            return URLSession(configuration: configuration)
        }
    #endif

    /// How the device shows in the Tailscale admin console: unique and kept for good, so Marquee
    /// Hub can remove exactly this node when the device is removed there.
    static var hostName: String {
        if let name = dependencies.store.string(forKey: "tailnetHostName") { return name }

        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let name = "marquee-" + String((0..<10).map { _ in alphabet.randomElement()! })
        dependencies.store.set(name, forKey: "tailnetHostName")

        return name
    }
}
