import Foundation
import LuneKit

/// One label-over-value fact in a title page's Details tab ("Director" / "Denis Villeneuve").
struct DetailFact: Identifiable, Hashable, Sendable {
    let label: String
    let value: String

    var id: String { label }
}

/// The facts and concise technical summaries a title page shows in its Details tab (and the tvOS
/// inline Media Info panel). Shared so tvOS and iOS say the same thing in the same order.
enum DetailFacts {
    /// Credit names with blanks dropped, so a label never shows over an empty value.
    private static func names(_ raw: [String]) -> [String] {
        raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Credits and release facts, then the file's technical summary. Empty values are left out.
    static func facts(for item: MediaItemDetailDTO) -> [DetailFact] {
        var facts: [DetailFact] = []
        let directors = names(item.directors)
        if !directors.isEmpty {
            facts.append(DetailFact(label: directors.count == 1 ? "Director" : "Directors", value: directors.joined(separator: ", ")))
        }
        let writers = names(item.writers)
        if !writers.isEmpty {
            facts.append(DetailFact(label: writers.count == 1 ? "Writer" : "Writers", value: writers.joined(separator: ", ")))
        }
        if let released = item.releaseDate?.trimmingCharacters(in: .whitespacesAndNewlines), !released.isEmpty {
            facts.append(DetailFact(label: "Released", value: released))
        }
        facts.append(DetailFact(label: "Video", value: videoSummary(item)))
        facts.append(DetailFact(label: "Audio", value: audioSummary(item)))
        facts.append(DetailFact(label: "Subtitles", value: subtitleSummary(item)))
        facts.append(DetailFact(label: "File", value: fileSummary(item)))
        if let edition = item.edition?.trimmingCharacters(in: .whitespacesAndNewlines), !edition.isEmpty {
            facts.append(DetailFact(label: "Edition", value: edition))
        }
        if let releaseGroup = item.releaseGroup?.trimmingCharacters(in: .whitespacesAndNewlines), !releaseGroup.isEmpty {
            facts.append(DetailFact(label: "Release group", value: releaseGroup))
        }
        return facts
    }

    /// `4K · HEVC · DV`; SDR when the file has no HDR format.
    static func videoSummary(_ item: MediaItemDetailDTO) -> String {
        var parts: [String] = []
        if let res = DetailFormatting.resolutionLabel(width: item.videoWidth, height: item.videoHeight) {
            parts.append(res)
        }
        if let codec = item.videoCodec, !codec.isEmpty {
            parts.append(codec.uppercased())
        }
        parts.append(DetailFormatting.hdrLabel(item.videoHDR) ?? "SDR")
        return parts.joined(separator: " · ")
    }

    /// The default (else first) audio track: `English · EAC3 · 5.1 · +2`.
    static func audioSummary(_ item: MediaItemDetailDTO) -> String {
        var parts: [String] = []
        if let primary = item.audioTracks.first(where: { $0.isDefault == true }) ?? item.audioTracks.first {
            parts.append(DetailFormatting.languageDisplayName(primary.language))
            parts.append(primary.codec.uppercased())
            if let ch = DetailFormatting.audioChannelsLabel(primary.channels) {
                parts.append(ch)
            }
            if item.audioTracks.count > 1 {
                parts.append("+\(item.audioTracks.count - 1)")
            }
        } else {
            if let codec = item.audioCodec, !codec.isEmpty {
                parts.append(codec.uppercased())
            }
            if let ch = DetailFormatting.audioChannelsLabel(item.audioChannels) {
                parts.append(ch)
            }
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// `MKV · 18.2 GB · 24.1 Mbps`.
    static func fileSummary(_ item: MediaItemDetailDTO) -> String {
        var parts: [String] = []
        if let container = item.container, !container.isEmpty {
            parts.append(container.uppercased())
        }
        if let size = DetailFormatting.fileSizeLabel(item.fileSize) {
            parts.append(size)
        }
        if let bitrate = DetailFormatting.bitrateLabel(item.bitrate) {
            parts.append(bitrate)
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// Up to three subtitle languages, then a count: `English, French, German +4`.
    static func subtitleSummary(_ item: MediaItemDetailDTO) -> String {
        guard !item.subtitles.isEmpty else { return "None" }
        var seen = Set<String>()
        var langs: [String] = []
        for sub in item.subtitles {
            let name = DetailFormatting.languageDisplayName(sub.language)
            if seen.insert(name).inserted {
                langs.append(name)
            }
        }
        if langs.count <= 3 {
            return langs.joined(separator: ", ")
        }
        return "\(langs.prefix(3).joined(separator: ", ")) +\(langs.count - 3)"
    }

    /// Resume progress (0…1) for an in-progress, unfinished title; nil otherwise. Drawn inside the
    /// Play / Resume pill and under episode stills.
    static func resumeFraction(_ progress: ProgressDTO?, fallbackDurationMS: Int64 = 0) -> Double? {
        guard let progress, !progress.completed, progress.positionMS > 0 else { return nil }
        let duration = progress.durationMS > 0 ? progress.durationMS : fallbackDurationMS
        guard duration > 0 else { return nil }
        let fraction = Double(progress.positionMS) / Double(duration)
        return fraction > 0 && fraction < 1 ? fraction : nil
    }
}
