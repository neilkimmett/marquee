import SwiftUI

/// The few places the Apple TV and the phone differ: sizes, focus, and what to call the device.
enum Device {
    static var isTV: Bool {
        #if os(tvOS)
            true
        #else
            false
        #endif
    }

    /// The device's kind as people say it, for messages like "Is Plex installed on this iPhone?"
    @MainActor static var kind: String {
        #if os(tvOS)
            "Apple TV"
        #else
            UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }
}

/// Picks a size for the TV, viewed from the sofa, or for the phone, held in a hand.
func sized<T>(tv: T, phone: T) -> T {
    Device.isTV ? tv : phone
}

extension View {
    /// Groups views for the Siri Remote's focus engine. Nothing to do on a touch screen.
    @ViewBuilder
    func remoteFocusSection() -> some View {
        #if os(tvOS)
            focusSection()
        #else
            self
        #endif
    }

    /// A tappable card: the lifting focus effect on TV, a plain rounded panel on the phone.
    @ViewBuilder
    func cardButtonStyle() -> some View {
        #if os(tvOS)
            buttonStyle(.card)
        #else
            buttonStyle(.plain)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 14))
        #endif
    }

    /// A button for a poster or anything else that draws its own look.
    @ViewBuilder
    func posterButtonStyle() -> some View {
        #if os(tvOS)
            buttonStyle(.borderless)
        #else
            buttonStyle(.plain)
        #endif
    }

    /// The main actions on a title's page: TV buttons as they are, big filled buttons on the phone.
    @ViewBuilder
    func actionButtonStyle() -> some View {
        #if os(tvOS)
            self
        #else
            buttonStyle(.borderedProminent)
                .controlSize(.large)
                .foregroundStyle(.black)
        #endif
    }

    /// For actions that undo something, like Remove: quieter than the main action.
    func secondaryActionButtonStyle() -> some View {
        #if os(tvOS)
            self
        #else
            buttonStyle(.bordered)
                .controlSize(.large)
        #endif
    }

    /// Side margins on the phone. The TV's safe area already keeps content off the edges.
    func phoneMargins() -> some View {
        padding(.horizontal, sized(tv: 0, phone: 16))
    }
}
