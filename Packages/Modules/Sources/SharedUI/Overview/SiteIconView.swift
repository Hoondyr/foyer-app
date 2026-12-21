import Core
import SwiftUI
import UIKit

/// Icons for quick links, kept as files in Caches so each site is asked once. A site that gave
/// no icon gets an empty file, so it isn't asked again until Refresh Icon. Files are named by
/// link and address, so a link whose address is edited fetches its new site's icon.
enum SiteIconCache {
    enum Entry { case icon(UIImage), noIcon }

    static var folder: URL {
        URL.cachesDirectory.appending(path: "QuickLinkIcons", directoryHint: .isDirectory)
    }

    static func file(for link: QuickLink) -> URL {
        // FNV-1a over the address: stable between launches, unlike hashValue.
        let hash = link.url.absoluteString.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        return folder.appending(path: "\(link.id.uuidString)-\(String(hash, radix: 16)).img")
    }

    static func cached(_ link: QuickLink) -> Entry? {
        guard let data = try? Data(contentsOf: file(for: link)) else { return nil }
        return UIImage(data: data).map(Entry.icon) ?? Entry.noIcon
    }

    static func store(_ data: Data?, for link: QuickLink) {
        remove(link.id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? (data ?? Data()).write(to: file(for: link), options: .atomic)
    }

    /// Every cached file for a link, whatever address it was fetched for.
    static func remove(_ id: UUID) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(id.uuidString) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}

/// A link's icon on a rounded tile, or its first letter on a colour when the site gives none.
struct SiteIconView: View {
    let link: QuickLink
    /// Goes up when the user asks for the icon again.
    let refresh: Int
    /// Called with the page's title, so a link saved without a name gets one.
    let onTitle: (String) -> Void

    @State private var image: UIImage?
    @State private var tried = false

    private static let colours: [Color] = [.blue, .indigo, .purple, .pink, .red, .orange, .teal, .green]

    var body: some View {
        ZStack {
            if let image {
                RoundedRectangle(cornerRadius: 14).fill(.background.secondary)
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(image.size.width < 64 ? 14 : 0)
            } else {
                RoundedRectangle(cornerRadius: 14).fill(Self.colours[link.colorIndex].gradient)
                if tried {
                    Text(link.initial)
                        .font(.title.weight(.semibold))
                        .foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white)
                }
            }
        }
        .frame(width: 60, height: 60)
        .clipShape(.rect(cornerRadius: 14))
        .task(id: "\(link.id)|\(link.url)|\(refresh)") { await load() }
    }

    private func load() async {
        // Refresh Icon removes the files first, so the cache is always right to use.
        switch SiteIconCache.cached(link) {
        case let .icon(cached)?:
            image = cached
            tried = true
            return
        case .noIcon?:
            image = nil
            tried = true
            return
        case nil:
            break
        }
        tried = false
        let result = await SiteIconFetcher().fetch(link.url)
        guard !Task.isCancelled else { return }
        let fetched = result.image.flatMap(UIImage.init(data:))
        SiteIconCache.store(fetched == nil ? nil : result.image, for: link)
        image = fetched
        tried = true
        if link.name.trimmingCharacters(in: .whitespaces).isEmpty, let title = result.title { onTitle(title) }
    }
}
