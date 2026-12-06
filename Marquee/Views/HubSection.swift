import SwiftUI

/// Setting up from Marquee Hub on the Mac, the way that needs no typing.
struct HubSection: View {
    /// On the welcome screen, look for the hub straight away.
    let startsAutomatically: Bool

    @State private var hub = Hub.shared

    var body: some View {
        Section {
            content
        } header: {
            Text("Marquee Hub")
        } footer: {
            footer
        }
        .task {
            if startsAutomatically, hub.pairedHub == nil, hub.state == .idle {
                hub.pair()
            }
        }
    }

    @ViewBuilder
    var content: some View {
        switch hub.state {
        case .searching:
            working("Looking for Marquee Hub on this network…")
        case .applying:
            working("Setting up…")
        case .waiting(let name, _):
            working("Waiting for approval on \(name)…")

            Button("Cancel", role: .cancel) { hub.cancel() }
        case .notFound, .denied, .failed, .idle:
            if let name = hub.pairedHub, hub.state == .idle {
                LabeledContent("Set up by", value: name)

                Button("Update from \(name)") {
                    Task { await hub.sync() }
                }

                Button("Forget hub", role: .destructive) { hub.forget() }
            } else {
                Button(hub.state == .idle ? "Set up from Marquee Hub" : "Look again") { hub.pair() }
            }
        }
    }

    @ViewBuilder
    var footer: some View {
        switch hub.state {
        case .waiting(_, let admin):
            Text("Open Marquee Hub on the Mac, or at \(admin ?? "its address") from any device on your tailnet, and approve this \(Device.kind).")
        case .notFound:
            Text("No hub answered on this network. Check the \(Device.kind) is on the same Wi-Fi as the Mac, or set the servers up by hand below.")
        case .denied:
            Text("The hub turned this \(Device.kind) down. Ask again to send a new request.")
        case .failed(let message, let detail):
            VStack(alignment: .leading, spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)

                TechnicalDetail(detail)
            }
        default:
            if let synced = hub.lastSynced, hub.pairedHub != nil {
                Text("Settings changed on the hub reach this \(Device.kind) when Marquee opens. Last checked \(synced.formatted(.relative(presentation: .named))).")
            } else if hub.pairedHub != nil {
                Text("Settings changed on the hub reach this \(Device.kind) when Marquee opens.")
            } else {
                Text("If the Mac with your servers runs Marquee Hub, it can set everything up. Otherwise, fill in the servers by hand below.")
            }
        }
    }

    func working(_ label: LocalizedStringKey) -> some View {
        HStack {
            Text(label)
            Spacer()
            ProgressView()
        }
    }
}
