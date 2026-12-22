import Foundation
import Testing
@testable import LuneKit

@Suite("Library order")
struct LibraryOrderTests {
    private func merge(_ series: [String], _ films: [String], complete: Bool) -> [String] {
        LibraryOrder.merge(series.map { ($0, false) }, films.map { ($0, true) }, secondIsComplete: complete) {
            LibraryOrder.goesBefore(LibraryOrder.titleKey($0.0, isFilm: $0.1), LibraryOrder.titleKey($1.0, isFilm: $1.1))
        }.map(\.0)
    }

    @Test("Films sort without their article, series with it, and case doesn't matter")
    func titles() {
        #expect(merge(["Baki", "The Eminence"], ["Akira", "The Boy", "zombie"], complete: true)
            == ["Akira", "Baki", "The Boy", "The Eminence", "zombie"])
    }

    @Test("Series after the last loaded film wait, so later films only add to the end")
    func holdsBack() {
        let first = merge(["Baki", "Naruto"], ["Akira", "Castle"], complete: false)
        #expect(first == ["Akira", "Baki", "Castle"])
        let second = merge(["Baki", "Naruto"], ["Akira", "Castle", "Mirai", "Paprika"], complete: true)
        #expect(Array(second.prefix(3)) == first)
        #expect(second == ["Akira", "Baki", "Castle", "Mirai", "Naruto", "Paprika"])
    }

    @Test("Never reorders what the server sent")
    func keepsServerOrder() {
        #expect(merge([], ["b", "a", "c"], complete: true) == ["b", "a", "c"])
        #expect(merge(["b", "a"], [], complete: true) == ["b", "a"])
        #expect(merge(["b", "a"], [], complete: false).isEmpty)
    }

    @Test("A long list is read in pages, in order and without doubles")
    func pages() async throws {
        @Sendable func item(_ n: Int) -> MediaItemSummaryDTO {
            MediaItemSummaryDTO(id: "\(n)", libraryID: "l", kind: "movie", title: "T\(n)", durationMS: 0, createdAt: .distantPast)
        }
        let result = try await PagedList.items(count: .max) { offset, limit in
            #expect(limit <= 200)
            let end = min(450, offset + limit)
            // The first title of the second page moved: it was also the last of the first.
            let numbers = (offset..<end).map { $0 == 200 ? 199 : $0 }
            return ListItemsResponse(items: numbers.map(item), total: 450, limit: limit, offset: offset)
        }
        #expect(result.items.count == 449)
        #expect(result.items.map(\.id) == (0..<450).filter { $0 != 200 }.map(String.init))
        let some = try await PagedList.items(from: 100, count: 250) { offset, limit in
            ListItemsResponse(items: (offset..<min(450, offset + limit)).map(item), total: 450, limit: limit, offset: offset)
        }
        #expect(some.items.count == 250)
        #expect(some.items.first?.id == "100")
    }
}
