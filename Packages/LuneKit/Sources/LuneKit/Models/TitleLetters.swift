import Foundation

/// The first letters of a library's title-sorted series and films together, and how far each list
/// must be loaded to show a letter.
public struct TitleLetters: Sendable, Equatable {
    /// Every letter a strip can show, in the order the server sorts them.
    public static let order = ["#"] + "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init) + ["other"]

    private let series: [String: Int]
    private let films: [String: Int]
    private let filmCount: Int
    /// Titles in both lists.
    public let titleCount: Int
    /// The letters that have titles, in order.
    public let present: [String]

    /// nil when a list has no letters: an older server, or a sort other than the title.
    public init?(series: [TitleLetterDTO]?, films: [TitleLetterDTO]?, wantsSeries: Bool, wantsFilms: Bool) {
        guard series != nil || !wantsSeries, films != nil || !wantsFilms else { return nil }
        let (series, films) = (series ?? [], films ?? [])
        self.series = Dictionary(series.map { ($0.letter, $0.offset) }) { first, _ in first }
        self.films = Dictionary(films.map { ($0.letter, $0.offset) }) { first, _ in first }
        filmCount = films.reduce(0) { $0 + $1.count }
        titleCount = filmCount + series.reduce(0) { $0 + $1.count }
        let letters = Set(series.map(\.letter)).union(films.map(\.letter))
        present = Self.order.filter(letters.contains)
    }

    public func seriesOffset(_ letter: String) -> Int? { series[letter] }
    public func filmOffset(_ letter: String) -> Int? { films[letter] }

    /// How many films must be loaded before `letter` is on screen: up to its first film, or the
    /// first film after it, since series are held back until the films around them are there.
    public func filmsNeeded(for letter: String) -> Int {
        guard let rank = Self.order.firstIndex(of: letter) else { return 0 }
        guard let next = Self.order[rank...].lazy.compactMap({ films[$0] }).first else { return filmCount }
        return next + 1
    }

    /// The letter to go to for one that may have no titles: itself, the next that has some, or the last.
    public func nearest(to letter: String) -> String? {
        guard let rank = Self.order.firstIndex(of: letter) else { return nil }
        return Self.order[rank...].first(where: present.contains) ?? present.last
    }
}

extension TitleLetters {
    /// What a strip writes for a letter.
    public static func glyph(_ letter: String) -> String { letter == "other" ? "…" : letter }

    /// What VoiceOver says for it.
    public static func name(_ letter: String) -> String {
        switch letter {
        case "#": "Numbers and symbols"
        case "other": "Accented and other letters"
        default: letter
        }
    }
}
