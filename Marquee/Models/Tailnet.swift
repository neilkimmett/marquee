import Foundation
import TailnetKit

/// Marquee's own small Tailscale node, so the phone can reach Radarr and Sonarr away from
/// home without the Tailscale app running.
///
/// It joins the tailnet once with an auth key, then keeps its identity on the device and
/// rejoins by itself on later launches. Requests to the servers go through it; nothing
/// else on the phone does.
///
/// The node itself is `TailnetNode` from TailnetKit, the package Marquee shares with the other
/// apps that reach the Mac mini this way (in the Pantry repo). This class is what the screens watch.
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
    static var isAvailable: Bool { TailnetNode.isAvailable }

    private(set) var state: State = .off

    /// Whether this device has joined, and so can rejoin without a key.
    private(set) var hasJoined: Bool = dependencies.store.bool(forKey: "tailnetJoined") {
        didSet { dependencies.store.set(hasJoined, forKey: "tailnetJoined") }
    }

    /// "tailscale" is where this install keeps the node's identity; changing it would make every
    /// phone join again.
    @ObservationIgnored private let node = TailnetNode(directoryName: "tailscale")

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
        await node.erase()

        API.session = .shared

        hasJoined = false
        state = .off
    }

    /// iOS can reclaim the node's local proxy while the app is suspended, so make a fresh
    /// session pointing at it whenever the app comes back.
    func reconnect() async {
        guard case .connected = state else { return }

        if let session = try? await session() {
            API.session = session
        }
    }

    private func start(authKey: String?) async {
        guard Self.isAvailable else { return }

        state = .joining

        do {
            await node.stop()

            // without the limit, a bad or spent key would wait for a login that never comes
            try await node.start(hostName: Self.hostName, authKey: authKey, timeout: .seconds(45))

            API.session = try await session()

            hasJoined = true
            state = .connected(address: await node.ip4())
        } catch {
            await node.stop()
            API.session = .shared

            state = error as? TailnetError == .timedOut
                ? .failed(message: Failure.timedOut.localizedDescription, detail: nil)
                : .failed(message: String(localized: "Couldn't join Tailscale."), detail: technicalDetail(error))
        }
    }

    private func session() async throws -> URLSession {
        let configuration = try await node.sessionConfiguration(persistent: true)
        configuration.waitsForConnectivity = false

        return URLSession(configuration: configuration)
    }

    /// How the device shows in the Tailscale admin console: unique and kept for good, so Marquee
    /// Hub can remove exactly this node when the device is removed there.
    static var hostName: String {
        if let name = dependencies.store.string(forKey: "tailnetHostName") { return name }

        let name = TailnetNode.newHostName(prefix: "marquee-", length: 10)
        dependencies.store.set(name, forKey: "tailnetHostName")

        return name
    }
}
