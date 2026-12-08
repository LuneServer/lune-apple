import SwiftUI

/// Dot-separated metadata text (`2026 · 1 Season · 7 Episodes`, `S01E07 · Melzez Door · 23m`),
/// the tvOS twin of lune-web's `MetaLine`. Empty parts are dropped, so a line never starts or ends
/// with a `·` and never shows two in a row. The Home hero and the item and series pages all use it
/// for the plain-text part of their metadata row (ratings and the age-rating pill come before it,
/// technical pills after), so every row reads the same.
public struct LuneMetaLine: View {
    private let parts: [String]

    public init(_ parts: [String?]) {
        self.parts = parts
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    #if os(tvOS)
    private static let font = Font.system(size: 22, weight: .medium)
    #else
    private static let font = Font.subheadline.weight(.medium)
    #endif

    public var body: some View {
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(Self.font)
                .foregroundStyle(LuneColor.inkSecondary)
                .luneTabular()
                .lineLimit(1)
        }
    }
}
