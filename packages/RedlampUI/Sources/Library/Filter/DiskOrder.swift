import Foundation
import RedlampDocument
import RedlampLibrary

extension LibraryListFilter {
    /// Whether its query can be answered from the photos' badges, in a folder the library never indexes.
    var canFilterOnDisk: Bool {
        query?.asksOnlyBadges ?? true
    }

    /// Whether its sort needs only what a folder's listing and its sidecars say.
    var canSortOnDisk: Bool {
        switch sort?.key {
        case .captured, .edited: false
        case .name, .rating, .modified, .size, nil: true
        }
    }

    /// It without the query or the sort a folder listed from the disk can't have.
    var onDisk: LibraryListFilter {
        var filter = self
        if !canFilterOnDisk {
            filter.query = nil
        }
        if !canSortOnDisk {
            filter.sort = nil
        }
        return filter
    }

    /// The rows of `items`, a folder's photos in Folders' order, that the filter finds, in the sort's order. Photos
    /// the sort has as equals keep Folders' order, and descending is ascending the other way round, as in the
    /// library's lists.
    func rows(of items: [LibraryItem]) -> [Int] {
        var rows = Array(items.indices)
        if let query {
            rows.removeAll { row in
                let item = items[row]
                return !query.finds(PhotoBadges(
                    metadata: item.metadata, isEdited: item.hasEdits, isVersion: item.version != nil,
                ))
            }
        }
        switch sort?.key {
        case .name:
            // One folder's photos are in this order already.
            if let first = items.first?.folderPath, items.contains(where: { $0.folderPath != first }) {
                let keys = Dictionary(uniqueKeysWithValues: rows.map { ($0, FileOrder.key(items[$0].name)) })
                rows.sort { left, right in
                    guard let a = keys[left], let b = keys[right], a != b else { return left < right }
                    return a.lexicographicallyPrecedes(b)
                }
            }
        case .rating: Self.sort(&rows) { items[$0].metadata.rating }
        case .modified: Self.sort(&rows) { items[$0].modified }
        case .size: Self.sort(&rows) { items[$0].size }
        case .captured, .edited, nil: break
        }
        if reversed || sort?.ascending == false {
            rows.reverse()
        }
        return rows
    }

    private static func sort<Value: Comparable>(_ rows: inout [Int], by value: (Int) -> Value) {
        let values: [(row: Int, value: Value)] = rows.map { ($0, value($0)) }
        rows = values.sorted { left, right in
            left.value == right.value ? left.row < right.row : left.value < right.value
        }.map(\.row)
    }
}

extension LibraryDiff {
    /// What changes the photos `ids` into `next`, row by row while those that stay keep their order and few come or
    /// go, as the library's lists have it (`LibraryFolderList`); else a reset. `changed` hears the rows, before and
    /// after, of each photo that stays.
    static func from(
        _ ids: ContiguousArray<Int64>, to next: ContiguousArray<Int64>, changed: (Int, Int) -> Bool,
    ) -> LibraryDiff {
        let before = Dictionary(ids.enumerated().map { ($1, $0) }) { first, _ in first }
        var diff = LibraryDiff()
        var stayed = IndexSet()
        var last = -1
        for (row, id) in next.enumerated() {
            guard let old = before[id] else {
                diff.inserted.insert(row)
                continue
            }
            guard old > last else { return LibraryDiff(reset: true) }
            last = old
            stayed.insert(old)
            if changed(old, row) {
                diff.updated.insert(row)
            }
        }
        diff.removed = IndexSet(ids.indices).subtracting(stayed)
        return diff.removed.count + diff.inserted.count <= largestRowByRow ? diff : LibraryDiff(reset: true)
    }

    private static let largestRowByRow = 32
}
