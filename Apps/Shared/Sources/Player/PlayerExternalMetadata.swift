import AVFoundation
import LuneKit

/// `AVPlayerItem.externalMetadata` for the Apple Native Player: title, "S01E02 · Series" and the
/// overview. AVKit shows it in its info panel (tvOS) and Now Playing (iOS and tvOS).
enum PlayerExternalMetadata {
    static func items(for detail: MediaItemDetailDTO) -> [AVMetadataItem] {
        var items: [AVMetadataItem] = [item(.commonIdentifierTitle, detail.title)]

        if detail.kind == "episode", let seriesTitle = detail.seriesTitle, !seriesTitle.isEmpty {
            let code = DetailFormatting.episodeCode(
                season: detail.seasonNumber,
                episode: detail.episodeNumber,
                absolute: detail.absoluteEpisodeNumber
            )
            items.append(item(.iTunesMetadataTrackSubTitle, [code, seriesTitle].compactMap { $0 }.joined(separator: " · ")))
        }

        if let overview = detail.overview, !overview.isEmpty {
            items.append(item(.commonIdentifierDescription, overview))
        }
        return items
    }

    private static func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item
    }
}
