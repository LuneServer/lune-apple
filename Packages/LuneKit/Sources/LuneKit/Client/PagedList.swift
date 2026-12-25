import Foundation

/// Reads a run of a long list in as many requests as it takes.
public enum PagedList {
    /// The most titles the server gives in one answer.
    public static let maxPageSize = 200
    private static let maxConcurrentPages = 4

    /// The `count` titles from `offset`, or as many as there are. `page` takes an offset and a limit.
    public static func items(
        from offset: Int = 0,
        count: Int,
        page: @escaping @Sendable (_ offset: Int, _ limit: Int) async throws -> ListItemsResponse
    ) async throws -> ListItemsResponse {
        let first = try await page(offset, min(maxPageSize, max(1, count)))
        let end = min(first.total, count > Int.max - offset ? Int.max : offset + count)
        var starts = Array(stride(from: offset + maxPageSize, to: max(offset + maxPageSize, end), by: maxPageSize))
        guard !starts.isEmpty, !first.items.isEmpty else { return first }

        var pages: [Int: [MediaItemSummaryDTO]] = [offset: first.items]
        try await withThrowingTaskGroup(of: (Int, [MediaItemSummaryDTO]).self) { group in
            func addNext() {
                guard !starts.isEmpty else { return }
                let start = starts.removeFirst()
                group.addTask { (start, try await page(start, min(maxPageSize, end - start)).items) }
            }
            for _ in 0..<maxConcurrentPages { addNext() }
            while let (start, items) = try await group.next() {
                pages[start] = items
                addNext()
            }
        }
        // A title added or removed between two requests can show up in both.
        var seen = Set<String>()
        let items = pages.keys.sorted().flatMap { pages[$0] ?? [] }.filter { seen.insert($0.id).inserted }
        return ListItemsResponse(items: items, total: first.total, limit: count, offset: offset, letters: first.letters)
    }
}
