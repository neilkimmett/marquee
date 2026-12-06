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
        .clipShape(.rect(cornerRadius: 16))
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
    static let width: CGFloat = 250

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

    init(_ suggestion: Suggestion) {
        self.route = .suggestion(suggestion)
        self.name = suggestion.name
        self.poster = suggestion.poster
    }

    var body: some View {
        NavigationLink(value: route) {
            PosterImage(url: poster, name: name)
                .frame(width: Self.width, height: Self.width * 1.5)
                .overlay(alignment: .topTrailing) { badge }
                .hoverEffect(.highlight)

            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)

                Text(caption ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: Self.width, alignment: .leading)
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    var badge: some View {
        if let status, status != .available {
            Image(systemName: status.badge)
                .font(.caption.weight(.heavy))
                .foregroundStyle(.black)
                .frame(width: 44, height: 44)
                .background(status.tint, in: .circle)
                .shadow(color: .black.opacity(0.4), radius: 6)
                .padding(12)
        }
    }
}

/// A titled row of cards that scrolls sideways.
struct Shelf<Content: View>: View {
    let heading: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(heading)
                .font(.title3.weight(.semibold))

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 44) {
                    content
                }
                .padding(.vertical, 30)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}
