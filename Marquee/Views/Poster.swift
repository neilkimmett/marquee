import SwiftUI
import Nuke
import NukeUI

/// A 2:3 poster that fills whatever frame it's given.
struct PosterImage: View {
    let url: String?
    let name: String

    var body: some View {
        Group {
            if let url = url.flatMap(URL.init(string:)) {
                LazyImage(request: Self.request(url)) { state in
                    if let image = state.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        placeholder
                    }
                }
                .pipeline(Images.shared)
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: sized(tv: 16, phone: 8)))
    }

    var placeholder: some View {
        Rectangle()
            .fill(.white.opacity(0.08))
            .overlay {
                Text(name)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .padding(16)
            }
    }

    private static func request(_ url: URL) -> ImageRequest {
        // TMDb serves originals at several thousand pixels, w780 is plenty for a TV poster
        let sized = URL(string: url.absoluteString.replacingOccurrences(of: "/t/p/original/", with: "/t/p/w780/")) ?? url

        return ImageRequest(
            urlRequest: URLRequest(url: sized, timeoutInterval: 10),
            processors: [.resize(size: CGSize(width: 400, height: 600), contentMode: .aspectFill, crop: true, upscale: true)]
        )
    }
}

/// Wide artwork that sits dimmed behind a title's page.
struct Backdrop: View {
    let url: String?

    var body: some View {
        ZStack {
            Color.black

            if let url = url.flatMap(URL.init(string:)) {
                LazyImage(url: url) { state in
                    if let image = state.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    }
                }
                .pipeline(Images.shared)
                .opacity(0.45)
            }

            LinearGradient(
                stops: [.init(color: .black.opacity(0.92), location: 0), .init(color: .black.opacity(0.35), location: 1)],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        .ignoresSafeArea()
    }
}

struct PosterCard: View {
    static let width: CGFloat = sized(tv: 250, phone: 110)

    let route: Route
    let name: String
    let poster: String?
    var caption: String?
    var status: TitleStatus?

    init(_ title: Title, caption: String? = nil, status: TitleStatus? = nil) {
        self.route = .title(title)
        self.name = title.name
        self.poster = title.poster
        self.caption = caption
        self.status = status
    }

    /// `downloaded` shows a green check: it's already here.
    init(_ suggestion: Suggestion, downloaded: Bool = false) {
        self.route = .suggestion(suggestion)
        self.name = suggestion.name
        self.poster = suggestion.poster
        self.status = downloaded ? .ready(next: nil) : nil
    }

    var body: some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: sized(tv: 20, phone: 6)) {
                PosterImage(url: poster, name: name)
                    .frame(width: Self.width, height: Self.width * 1.5)
                    .overlay(alignment: .topTrailing) { badge }
                    .hoverEffect(.highlight)

                VStack(alignment: .leading, spacing: sized(tv: 4, phone: 1)) {
                    Text(name)
                        .font(sized(tv: Font.callout, phone: .footnote).weight(.medium))
                        .lineLimit(1)

                    Text(caption ?? " ")
                        .font(sized(tv: .caption, phone: .caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(width: Self.width, alignment: .leading)
            }
        }
        .posterButtonStyle()
    }

    @ViewBuilder
    var badge: some View {
        if let status, status != .available {
            Image(systemName: status.badge)
                .font(.caption.weight(.heavy))
                .foregroundStyle(.black)
                .frame(width: sized(tv: 44, phone: 26), height: sized(tv: 44, phone: 26))
                .background(status.tint, in: .circle)
                .shadow(color: .black.opacity(0.4), radius: 6)
                .padding(sized(tv: 12, phone: 6))
        }
    }
}

/// A titled row of cards that scrolls sideways.
struct Shelf<Content: View>: View {
    let heading: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: sized(tv: 24, phone: 10)) {
            Text(heading)
                .font(.title3.weight(.semibold))
                .phoneMargins()

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: sized(tv: 44, phone: 12)) {
                    content
                }
                .padding(.vertical, sized(tv: 30, phone: 0))
            }
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, sized(tv: 0, phone: 16), for: .scrollContent)
        }
        .remoteFocusSection()
    }
}
