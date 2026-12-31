import Foundation
import RedlampDocument
import RedlampLibrary

/// What `FolderLibrary` keeps while a folder in iCloud Drive, which the library never indexes, is filtered or
/// sorted here (#570).
struct DiskFilter {
    var filter: LibraryListFilter
    /// Every photo of the folder in Folders' order, beside those shown.
    var all: Rows
    /// The rows of `all` are in the photos' place, for a change to them.
    var isChanging = false
    /// The change made meanwhile was one.
    var hasChanged = false
    /// The photos shown are to be worked out again, once more changes have had time to come.
    var isWaiting = false
    /// Told of the photos once some are shown, or none will be: badges are still being read.
    var opened: (@MainActor ([LibraryItem]) -> Void)?

    struct Rows {
        var items: LibraryItems
        var photoIDs: ContiguousArray<Int64>
        var positions: [URL: Int]
        var versionPositions: [PhotoAddress: Int]
    }
}

/// A folder in iCloud Drive, sorted and filtered in memory by what its listing and its sidecars say: the index would
/// download every photo to say more. Its listing goes on keeping every photo in Folders' order (`changingAll`), and
/// those shown are worked out from them again after each change.
extension FolderLibrary {
    static let diskFilterDelay = Duration.milliseconds(100)

    /// Every photo of the folder listed, whether shown or not.
    var allListed: [LibraryItem] {
        guard let onDisk, !onDisk.isChanging else { return items.allRows }
        return onDisk.all.items.allRows
    }

    /// Filters and sorts the open folder by `filter`; false when the library's own list is to.
    func filterOnDisk(_ folder: URL, includingSubfolders: Bool, by filter: LibraryListFilter) -> Bool {
        guard openFolder == folder, includesSubfolders == includingSubfolders, isListedFromICloudDrive
        else { return false }
        setDiskFilter(filter.onDisk)
        return true
    }

    /// The filter bar's filter and sort of the open folder, once it's known to be in iCloud Drive.
    func followDiskFilter() {
        guard isListedFromICloudDrive, let openFolder, let filters else { return }
        setDiskFilter(filters.request(for: openFolder, includingSubfolders: includesSubfolders).onDisk)
    }

    private var isListedFromICloudDrive: Bool {
        guard let openFolder, !isShownFromLibrary, !isOpenFolderUnavailable else { return false }
        return service?.isLeftInICloudDrive(openFolder) == true
    }

    /// No filter shows every photo again.
    func setDiskFilter(_ filter: LibraryListFilter) {
        guard filter != onDisk?.filter ?? LibraryListFilter() else { return }
        guard !filter.isEmpty else {
            let (shown, ids) = (items, photoIDs)
            exchangeRows()
            let opened = onDisk?.opened
            onDisk = nil
            let diff = LibraryDiff.from(ids, to: photoIDs) { shown[$0] != items[$1] }
            if !diff.isEmpty {
                publish(diff)
            }
            filters?.listedOnDisk(nil, by: filter)
            opened?(items.allRows)
            return
        }
        if onDisk == nil {
            onDisk = DiskFilter(filter: filter, all: DiskFilter.Rows(
                items: items, photoIDs: photoIDs, positions: positions, versionPositions: versionPositions,
            ))
        } else {
            onDisk?.filter = filter
        }
        filterAgain()
    }

    /// Makes `change` to the folder's photos as they're listed, not as they're shown, then shows what it leaves:
    /// at once, or with `soon`, once the changes that follow it are in. `before` runs before anyone hears of it.
    func changingAll(soon: Bool = false, before: () -> Void = {}, _ change: () -> Void) {
        guard onDisk?.isChanging == false else {
            change()
            before()
            return
        }
        onDisk?.isChanging = true
        onDisk?.hasChanged = false
        exchangeRows()
        change()
        exchangeRows()
        onDisk?.isChanging = false
        guard onDisk?.hasChanged == true || onDisk?.opened != nil else { return before() }
        if soon {
            before()
            filterSoon()
        } else {
            filterAgain(before: before)
        }
    }

    /// Tells `opened` of the photos shown, once there are some or every badge has been read.
    func announce(_ opened: @escaping @MainActor ([LibraryItem]) -> Void) {
        guard onDisk != nil, items.isEmpty, !probeStarts.isEmpty else { return opened(items.allRows) }
        onDisk?.opened = opened
    }

    /// The rows of `diff`, as shown now, in the folder's own list too: a badge changed where it's shown.
    func keepListed(_ diff: LibraryDiff) {
        guard let disk = onDisk else { return }
        let all = disk.all
        var changed = false
        for row in diff.reset ? IndexSet(items.indices) : diff.updated.union(diff.inserted) {
            let item = items[row]
            let place = item.version == nil ? all.positions[item.url] : all.versionPositions[item.address]
            if let place, all.items[place] != item {
                onDisk?.all.items[place] = item
                changed = true
            }
        }
        if changed {
            filterSoon()
        }
    }

    private func exchangeRows() {
        guard var all = onDisk?.all else { return }
        onDisk?.all = DiskFilter.Rows(items: [], photoIDs: [], positions: [:], versionPositions: [:])
        swap(&items, &all.items)
        swap(&photoIDs, &all.photoIDs)
        swap(&positions, &all.positions)
        swap(&versionPositions, &all.versionPositions)
        onDisk?.all = all
        photosMoved()
    }

    private func filterSoon() {
        guard onDisk?.isWaiting == false else { return }
        onDisk?.isWaiting = true
        let generation = generation
        Task { [weak self] in
            try? await Task.sleep(for: Self.diskFilterDelay)
            guard let self, self.generation == generation, onDisk?.isWaiting == true else { return }
            filterAgain()
        }
    }

    private func filterAgain(before: () -> Void = {}) {
        guard let disk = onDisk else { return before() }
        onDisk?.isWaiting = false
        let listed = disk.all.items.allRows
        let rows = disk.filter.rows(of: listed)
        let (shown, ids) = (items, photoIDs)
        let next = rows.map { listed[$0] }
        items = LibraryItems(next)
        photoIDs = ContiguousArray(rows.map { disk.all.photoIDs[$0] })
        let files = next.enumerated().filter { $0.element.version == nil }
        positions = Dictionary(files.map { ($1.url, $0) }) { first, _ in first }
        versionPositions = Self.versionPositions(of: next)
        photosMoved()
        let diff = LibraryDiff.from(ids, to: photoIDs) { shown[$0] != next[$1] }
        before()
        if !diff.isEmpty {
            publish(diff)
        }
        filters?.listedOnDisk((next.count, listed.count), by: disk.filter)
        if let opened = disk.opened, !next.isEmpty || probeStarts.isEmpty {
            onDisk?.opened = nil
            opened(items.allRows)
        }
    }
}
