import SwiftUI

/// Joins Marquee's own Tailscale node, for reaching the servers away from home.
struct TailscaleSection: View {
    @State private var tailnet = Tailnet.shared
    @State private var key = ""

    var body: some View {
        Section {
            switch tailnet.state {
            case .off, .failed:
                if !tailnet.hasJoined {
                    SecureField("Auth key", text: $key)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                Button(tailnet.hasJoined ? "Reconnect" : "Join") {
                    Task {
                        if tailnet.hasJoined {
                            await tailnet.resume()
                        } else {
                            await tailnet.join(authKey: key)
                            key = ""
                        }
                    }
                }
                .disabled(!tailnet.hasJoined && key.trimmed().isEmpty)
            case .joining:
                HStack {
                    Text("Joining…")
                    Spacer()
                    ProgressView()
                }
            case .connected(let address):
                LabeledContent("Connected", value: address ?? "")
            }

            if tailnet.hasJoined || tailnet.state != .off {
                Button("Leave", role: .destructive) {
                    Task { await tailnet.leave() }
                }
            }
        } header: {
            Text("Away from home (Tailscale)")
        } footer: {
            if case .failed(let message, let detail) = tailnet.state {
                VStack(alignment: .leading, spacing: 6) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)

                    TechnicalDetail(detail)
                }
            } else if case .connected = tailnet.state {
                Text("Marquee reaches the servers through Tailscale, without the Tailscale app. Use their Tailscale addresses above, like http://100.101.102.103:7878.")
            } else {
                Text("Optional. To reach the servers away from home without the Tailscale app, make an auth key at login.tailscale.com/admin/settings/keys and paste it here. It's only needed once.")
            }
        }
    }
}
