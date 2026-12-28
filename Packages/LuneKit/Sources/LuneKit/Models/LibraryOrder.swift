import Foundation

/// Puts a library's series and its films, which the server lists separately, into one order.
public enum LibraryOrder {
    /// Merges two lists that are each already in the server's order, without reordering either.
    ///
    /// While `second` has more to load, what comes after its last title is held back, so titles
    /// loaded later only ever add to the end.
    public static func merge<Element>(
        _ first: [Element],
        _ second: [Element],
        secondIsComplete: Bool,
        firstGoesBefore: (_ first: Element, _ second: Element) -> Bool
    ) -> [Element] {
        var merged: [Element] = []
        merged.reserveCapacity(first.count + second.count)
        var next = first.startIndex
        for element in second {
            while next < first.endIndex, firstGoesBefore(first[next], element) {
                merged.append(first[next])
                next += 1
            }
            merged.append(element)
        }
        if secondIsComplete { merged.append(contentsOf: first[next...]) }
        return merged
    }

    /// A title as the server sorts it: letter case only matters outside A to Z, and films go
    /// without a leading "The", "An" or "A" (series keep theirs).
    public static func titleKey(_ title: String, isFilm: Bool) -> [UInt8] {
        var bytes = title.trimmingCharacters(in: .whitespacesAndNewlines).utf8.map { byte in
            (65...90).contains(byte) ? byte + 32 : byte
        }
        if isFilm {
            for article in ["the ", "an ", "a "] where bytes.starts(with: article.utf8) {
                bytes.removeFirst(article.utf8.count)
                break
            }
        }
        return bytes
    }

    public static func goesBefore(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        a.lexicographicallyPrecedes(b)
    }
}
