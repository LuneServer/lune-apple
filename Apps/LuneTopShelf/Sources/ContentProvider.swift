import Foundation
import TVServices
import LuneKit

/// Provides Apple TV Home Screen Top Shelf content for Lune's Continue Watching (and Next Up) rows.
///
/// Supports two styles selectable in Settings ▸ Display ▸ Top Shelf:
/// - **Continue Watching Shelf** (default): `TVTopShelfSectionedContent` with 16:9 `.hdtv` cards,
///   native playback progress bars, and one-click resume.
/// - **Full-Bleed Carousel**: `TVTopShelfCarouselContent(style: .details)` with full-screen
///   16:9 backdrops, native Play / More Info buttons, a reason-first context line
///   (`Continue watching · 42m left`), synopsis, and 4K / HDR badges only.
///
/// When signed out or nothing is in Continue Watching, returns `nil` so tvOS falls back to Lune's
/// static Horizon Top Shelf artwork.
final class ContentProvider: TVTopShelfContentProvider {
    private let store = TopShelfStore()

    override func loadTopShelfContent(
        completionHandler: @escaping ((any TVTopShelfContent)?) -> Void
    ) {
        guard let snapshot = store.loadSnapshot(), !snapshot.isEmpty else {
            completionHandler(nil)
            return
        }

        let content: (any TVTopShelfContent)?
        switch TopShelfStyle.current {
        case .carousel:
            content = makeCarouselContent(from: snapshot)
        case .shelf:
            content = makeSectionedContent(from: snapshot)
        }
        completionHandler(content)
    }

    // MARK: - Full-Bleed Carousel

    private func makeCarouselContent(from snapshot: TopShelfSnapshot) -> TVTopShelfCarouselContent? {
        let entries = snapshot.sections.flatMap(\.items)
        guard !entries.isEmpty else { return nil }

        let items: [TVTopShelfCarouselItem] = entries.map { entry in
            let item = TVTopShelfCarouselItem(identifier: entry.id)
            item.title = entry.carouselTitle ?? entry.title
            item.contextTitle = entry.contextTitle
            item.summary = entry.summary
            item.genre = entry.genre
            if let duration = entry.durationSeconds, duration > 0 {
                item.duration = duration
            }
            if let year = entry.year, year > 1800 {
                var comps = DateComponents()
                comps.year = year
                comps.month = 1
                comps.day = 1
                item.creationDate = Calendar(identifier: .gregorian).date(from: comps)
            }
            item.mediaOptions = mediaOptions(for: entry)
            item.playAction = TVTopShelfAction(url: TopShelfDeepLink.play(id: entry.itemID).url)
            item.displayAction = TVTopShelfAction(url: TopShelfDeepLink.item(id: entry.itemID).url)

            if let filename = entry.imageFilename,
               let fileURL = store.imageURL(for: filename) {
                item.setImageURL(fileURL, for: .screenScale1x)
                item.setImageURL(fileURL, for: .screenScale2x)
            }

            return item
        }

        return TVTopShelfCarouselContent(style: .details, items: items)
    }

    /// Only what sets a title apart: 4K and HDR (Dolby Vision, or HDR10 / HLG). HD is the norm,
    /// so it gets no badge.
    private func mediaOptions(for entry: TopShelfEntry) -> TVTopShelfCarouselItem.MediaOptions {
        var options: TVTopShelfCarouselItem.MediaOptions = []
        let w = entry.videoWidth ?? 0
        let h = entry.videoHeight ?? 0
        if w >= 3800 || h >= 2100 {
            options.insert(.videoResolution4K)
        }

        if let rawHDR = entry.videoHDR?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !rawHDR.isEmpty, rawHDR != "sdr", rawHDR != "none" {
            if rawHDR.contains("dovi") || rawHDR.contains("dolby") {
                options.insert(.videoColorSpaceDolbyVision)
            } else if rawHDR.contains("hdr") || rawHDR.contains("hlg") {
                options.insert(.videoColorSpaceHDR)
            }
        }
        return options
    }

    // MARK: - Sectioned Continue Watching Shelf

    private func makeSectionedContent(from snapshot: TopShelfSnapshot) -> TVTopShelfSectionedContent? {
        let collections: [TVTopShelfItemCollection<TVTopShelfSectionedItem>] = snapshot.sections.compactMap { section in
            let items: [TVTopShelfSectionedItem] = section.items.map { entry in
                let item = TVTopShelfSectionedItem(identifier: entry.id)
                item.imageShape = .hdtv
                item.playbackProgress = entry.playbackProgress
                // One-click resume on Select, matching Apple TV Up Next; Play/Pause also resumes.
                let resumeAction = TVTopShelfAction(url: TopShelfDeepLink.play(id: entry.itemID).url)
                item.displayAction = resumeAction
                item.playAction = resumeAction

                if let cardFilename = entry.cardImageFilename,
                   let cardURL = store.imageURL(for: cardFilename) {
                    // Title & subtitle are already composited on the card artwork; omit item.title
                    // so focusing the card doesn't duplicate the title underneath.
                    item.title = nil
                    item.setImageURL(cardURL, for: .screenScale1x)
                    item.setImageURL(cardURL, for: .screenScale2x)
                } else {
                    item.title = entry.title
                    if let filename = entry.imageFilename,
                       let fileURL = store.imageURL(for: filename) {
                        item.setImageURL(fileURL, for: .screenScale1x)
                        item.setImageURL(fileURL, for: .screenScale2x)
                    }
                }

                return item
            }
            guard !items.isEmpty else { return nil }
            let collection = TVTopShelfItemCollection(items: items)
            collection.title = section.title
            return collection
        }

        guard !collections.isEmpty else { return nil }
        return TVTopShelfSectionedContent(sections: collections)
    }
}
