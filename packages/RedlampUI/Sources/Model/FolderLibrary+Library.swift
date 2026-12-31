import Foundation
import RedlampDocument
import RedlampLibrary

/// What `FolderLibrary` keeps for showing the open folder from the library.
struct FromLibrary {
    /// The open folder's photo list, while it's shown from the library.
    var list: LibraryFolderList?
    /// The list's first change hasn't arrived.
    var awaitingFirst = false
    /// Told of the photos once the first change is in, for a folder that wasn't listed here.
    var opened: (@MainActor ([LibraryItem]) -> Void)?
    /// The photos listed here are being taken over from the first change: the changes after it
    /// wait for that.
    var adopting = false
    var pending: [LibraryFolderList.Change] = []
    /// The open folder was listed here, and is shown from the library once it can be.
    var waiting = false
    var checking = false
    /// The library had more to say while a check ran.
    var recheck = false
    var observation: LibraryObservation?
    /// Photos added or rewritten still settle.
    var settling = false
    /// The content keys of the photos shown from the library, for their thumbnails.
    var keys: [URL: ContentKey] = [:]
    /// The photos a batch moves, shown where it puts them before the list has them there.
    var ahead = MovesAhead()
    /// The opening whose list didn't deliver within `libraryPatience`: it stays listed here.
    var gaveUp: Int?
    /// The photos of the Library panel's entry or collection shown, as the query engine knows them, and their
    /// list, which `LibrarySources` keeps (`FolderLibrary+Collections`).
    var sourcePhotos: PhotoSource?
    weak var sourceList: LibrarySourceList?
    /// The content keys and the paths of the entry's or the collection's photos, filtered or not, by their IDs in
    /// the index, which are their IDs here; nil until its photos are shown.
    var sourceKeys: [Int64: ContentKey] = [:]
    var sourcePaths: PhotoPaths?
    /// A large source's rows asked for and on screen (`FolderLibrary+Items`).
    var rows = SourceRows()
    /// What the rows of the large source or folder shown are read from as they're asked for.
    var rowReader: LargeListRows?
    /// Every photo of the open folder shown from the library has its ID in the index as its ID here: as its list
    /// first hands them over, not when photos listed here are taken over from it.
    var indexIDs = false

    /// What freeing takes milliseconds of for thousands of photos, for doing off the main thread.
    var tables: some Sendable {
        (keys, sourceKeys, sourcePaths)
    }
}

/// What `FolderLibrary` keeps for counting the folder tree from the library.
struct Counting {
    var counts = FolderCounts()
    /// Counting runs, and was asked for again meanwhile.
    var running = false
    var again = false
    var observation: LibraryObservation?
    var observers: [UUID: @MainActor (Set<String>) -> Void] = [:]
}

/// Folders shown from the library (LIB-10). A folder it has indexed is shown from its photo list:
/// the same photos, in the same order, with the same badges as listing it gives, and LibraryLive's
/// changes become `LibraryDiff`s in place of FSEvents' listings. A folder it hasn't indexed yet is
/// listed here as before, then switches over once the library has it, changing only what differs,
/// so the filmstrip doesn't jump.
public extension FolderLibrary {
    /// Shows the folders `service` has indexed from its photo lists, starting it, and has it follow
    /// the folders in Folders; the tree counts the folders it has indexed from it. With a working set
    /// a launch kept, the library takes out the folders Folders lost while it was off.
    func attach(_ service: LibraryService) {
        self.service = service
        counting.observation = service.observe { [weak self] in
            self?.countFolders()
            self?.followDiskFilter()
            self?.followTrash()
            self?.findUnfinishedSidecarMove()
            self?.readHighestIndexID()
        }
        service.removed = { [weak self] in self?.onRemoved?() }
        service.filterOnDisk = { [weak self] folder, subfolders, filter in
            self?.filterOnDisk(folder, includingSubfolders: subfolders, by: filter) == true
        }
        service.takenFromOtherApps = { [weak self] photos in self?.onTakenFromOtherApps?(photos) }
        service.start(following: roots.map(\.url), removingOthers: hasSavedRoots)
    }

    /// Whether the photos shown are the library's: the open folder's from its photo list, or those of the Library
    /// panel's entry or the collection shown.
    var isShownFromLibrary: Bool {
        fromLibrary.list != nil || shownSource != nil
    }

    /// What the library's search waits for while it opens, for the filter bar and the palette to say
    /// rather than finding nothing: its index being updated for this version of Redlamp (seconds at a
    /// million photos), or its opening. Nil once it's open, and with the library off.
    var libraryWaiting: String? {
        guard let service, service.state == .opening else { return nil }
        return service.isUpdatingIndex
            ? "Waiting for the library's index, which is being updated for this version of Redlamp"
            : "Waiting for the library to open"
    }

    /// The store's thumbnails and the content key of a photo shown from the library, or from Recently
    /// Trashed.
    func storeThumbnail(for item: LibraryItem) -> (StoreThumbnails, ContentKey)? {
        guard let key = contentKey(of: item.url) ?? trash.keys[item.url], let thumbnails = service?.thumbnails
        else { return nil }
        return (thumbnails, key)
    }

    /// The cache of originals of photos kept in Apple Photos (LIB-60), once the library is open.
    var originals: ApplePhotosOriginals? {
        service?.originals
    }

    /// Whether `url` is a photo kept in Apple Photos whose original isn't on this Mac: what reads its file downloads
    /// it first (LIB-60).
    func needsDownload(_ url: URL) -> Bool {
        originals.map { $0.owns(url) && !$0.isLocal(url) } ?? false
    }

    /// Redlamp wrote `photo`'s sidecar: the library reads it again, since FSEvents doesn't report
    /// Redlamp's own writes on this Mac.
    func sidecarSaved(_ photo: URL) {
        service?.sidecarSaved(photo, store: sidecars.store(for: photo))
    }
}

extension FolderLibrary {
    /// Notes the highest photo ID the index has given, as it opens and as it changes, so the IDs given here stay
    /// above it.
    func readHighestIndexID() {
        guard !isReadingHighestIndexID, let core = service?.core else { return }
        isReadingHighestIndexID = true
        Task { [weak self] in
            let highest = await (try? core.index.read { reader in
                try reader.database.cached("SELECT max(id) FROM photos").first { $0.int64(at: 0) }
            }) ?? nil
            guard let self else { return }
            isReadingHighestIndexID = false
            if let highest {
                noteIndexID(highest)
            }
        }
    }
}

extension FolderLibrary {
    /// How long the first photos from the library may take before the folder is listed instead.
    static let libraryPatience = Duration.seconds(10)

    /// Starts showing `folder` from the library if it can be; false when it's to be listed. A large folder's first
    /// photos come with the rows of those at `wanted` (`LibraryFolderList`).
    func openFromLibrary(
        _ folder: URL, generation: Int, wanted: [URL], opened: @escaping @MainActor ([LibraryItem]) -> Void,
    ) async -> Bool {
        guard let service, service.isReady,
              await service.canShow(folder, includingSubfolders: includesSubfolders),
              self.generation == generation
        else { return false }
        show(folder, from: service, generation: generation, wanted: wanted, opened: opened)
        return true
    }

    /// Follows the open folder's photo list. Its first change replaces what's shown, or, when the
    /// folder was listed here, changes only what differs; a large folder's replaces it.
    private func show(
        _ folder: URL, from service: LibraryService, generation: Int, wanted: [URL] = [],
        opened: (@MainActor ([LibraryItem]) -> Void)?,
    ) {
        setDiskFilter(LibraryListFilter())
        fromLibrary.waiting = false
        fromLibrary.observation = nil
        fromLibrary.awaitingFirst = true
        fromLibrary.opened = opened
        fromLibrary.list = service.list(
            folder, includingSubfolders: includesSubfolders, largestRead: largestRead, firstRead: firstRead,
            wanted: wanted + [lastPhoto(in: folder)].compactMap(\.self),
        ) { [weak self] change in
            self?.received(change, generation: generation)
        }
        Task { [weak self] in
            try? await Task.sleep(for: Self.libraryPatience)
            guard let self, self.generation == generation, fromLibrary.awaitingFirst else { return }
            let opened = fromLibrary.opened
            closeLibraryList()
            fromLibrary.gaveUp = generation
            if let opened {
                list(folder, generation: generation, opened: opened)
            }
        }
    }

    func closeLibraryList() {
        onDisk = nil
        fromLibrary.list?.close()
        fromLibrary.sourceList?.close()
        let tables = fromLibrary.tables
        fromLibrary = FromLibrary(gaveUp: fromLibrary.gaveUp)
        scheduler.submit(.background) { withExtendedLifetime(tables) {} }
    }

    private func received(_ change: LibraryFolderList.Change, generation: Int) {
        guard generation == self.generation, fromLibrary.list != nil else { return }
        if let large = change.large {
            return show(large: large)
        }
        if let ordered = change.ordered {
            return show(ordered)
        }
        guard let all = change.all else {
            if fromLibrary.adopting {
                fromLibrary.pending.append(change)
                return
            }
            return apply(library: change)
        }
        fromLibrary.awaitingFirst = false
        fromLibrary.keys = change.keys
        fromLibrary.ahead = MovesAhead()
        let opened = fromLibrary.opened
        fromLibrary.opened = nil
        if let opened {
            fromLibrary.indexIDs = all.ids.count == all.items.count
            replace(with: all.items, positions: all.positions, ids: all.ids)
            listedDirectories = Set(all.items.map(\.folderPath)).union(openFolder.map { [$0.path] } ?? [])
            isListing = false
            isOpenFolderUnavailable = false
            opened(items.allRows)
            refreshStacks()
            let directories = listedDirectories
            scheduler.submit(.background) {
                for directory in directories {
                    SidecarStore.removeLeftovers(in: URL(fileURLWithPath: directory))
                }
            }
        } else {
            adopt(all.items, generation: generation)
        }
    }

    /// A large folder's change (`LibraryFolderList.Large`): its photos' IDs in Folders' order, filtered or not, with
    /// the
    /// rows read for it, as a large source's are; the others are read as they're asked for (`FolderLibrary+Items`).
    /// The first replaces the photos listed here, if the folder was, and brings those its view opens on.
    private func show(large change: LibrarySourceList.Change) {
        fromLibrary.awaitingFirst = false
        fromLibrary.indexIDs = true
        fromLibrary.keys = [:]
        fromLibrary.ahead = MovesAhead()
        fromLibrary.rowReader = fromLibrary.list?.largeRows
        take(change)
        guard let opened = fromLibrary.opened else { return }
        fromLibrary.opened = nil
        listedDirectories = openFolder.map { [$0.path] } ?? []
        opened(items.indices.prefix(LibrarySources.warmedAsShown).compactMap(items.row))
        refreshStacks()
    }

    /// Takes over the photos listed here from the library's, off the main thread: photos only one
    /// side has are removed or inserted, and those whose badges differ updated, keeping each file's
    /// dates as listed so cells and the thumbnail cache see the same photo. The edited photos are updated
    /// too, whatever shows the same: they're the library's now, with its renders of their edits (LIB-17).
    private func adopt(_ library: [LibraryItem], generation: Int) {
        let (current, revision) = (items.allRows, revision)
        fromLibrary.adopting = true
        Task { [weak self] in
            let (difference, edited) = await Task.detached(priority: .userInitiated) {
                (Self.difference(from: current, to: library), library.filter(\.hasEdits).map(\.address))
            }.value
            guard let self, self.generation == generation, fromLibrary.list != nil else { return }
            guard self.revision == revision else { return adopt(library, generation: generation) }
            for (index, item) in difference.updated {
                items[index] = item
            }
            let inserting = Set(difference.inserting.map(\.address))
            let updated = difference.updated.map { items[$0.index].address }
                + edited.filter { !inserting.contains($0) }
            if !difference.removed.isEmpty || !difference.inserting.isEmpty || !updated.isEmpty {
                apply(
                    removed: difference.removed, inserting: difference.inserting, updated: updated, probing: false,
                )
            }
            listedDirectories.formUnion(difference.inserting.map(\.folderPath))
            if items.contains(where: \.isSettling) {
                settleFromLibrary(generation)
            }
            fromLibrary.adopting = false
            let pending = fromLibrary.pending
            fromLibrary.pending = []
            pending.forEach(apply(library:))
        }
    }

    /// What changes `current`, the photos listed, into `library`'s.
    nonisolated static func difference(from current: [LibraryItem], to library: [LibraryItem]) -> (
        removed: IndexSet, updated: [(index: Int, item: LibraryItem)], inserting: [LibraryItem],
    ) {
        let incoming = Dictionary(library.map { ($0.address, $0) }) { first, _ in first }
        var removed = IndexSet()
        var updated: [(index: Int, item: LibraryItem)] = []
        var listed = Set<PhotoAddress>()
        listed.reserveCapacity(current.count)
        for (index, item) in current.enumerated() {
            listed.insert(item.address)
            guard let new = incoming[item.address] else {
                removed.insert(index)
                continue
            }
            let kept = keeping(item, as: new)
            if kept != item {
                updated.append((index, kept))
            }
        }
        return (removed, updated, library.filter { !listed.contains($0.address) })
    }

    /// `new`, keeping `current`'s file and sidecar dates when they're the same within a millisecond:
    /// the index keeps dates as seconds since 1970, which rounds them, and the filmstrip and the
    /// thumbnail cache compare them exactly.
    nonisolated static func keeping(_ current: LibraryItem, as new: LibraryItem) -> LibraryItem {
        var kept = new
        if new.size == current.size, abs(new.modified.timeIntervalSince(current.modified)) < 1e-3 {
            kept.modified = current.modified
        }
        if let date = new.sidecarModified, let listed = current.sidecarModified,
           abs(date.timeIntervalSince(listed)) < 1e-3 {
            kept.sidecarModified = listed
        }
        // The index has no field a newer Redlamp wrote; the badges are what it has.
        if new.metadata.rating == current.metadata.rating, new.metadata.flag == current.metadata.flag,
           new.metadata.label == current.metadata.label, new.metadata.customLabel == current.metadata.customLabel,
           new.metadata.mark == current.metadata.mark {
            kept.metadata = current.metadata
        }
        kept.isSettling = current.isSettling
        return kept
    }

    /// LibraryLive's change to the open folder's photos, as a `LibraryDiff`: each photo looked up once, those a batch
    /// moves where they're shown.
    private func apply(library change: LibraryFolderList.Change) {
        let change = fromLibrary.ahead.isEmpty ? change : fromLibrary.ahead.translate(change)
        // A version's content key is its file's.
        for photo in change.removed where photo.version == nil {
            fromLibrary.keys[photo.url] = nil
        }
        fromLibrary.keys.merge(change.keys) { _, new in new }
        var removed = IndexSet(change.removed.compactMap(place(of:)))
        var updated: [PhotoAddress] = []
        var updatedRows: [Int] = []
        var inserting: [LibraryItem] = []
        // Only the photos a change brings can start settling: those settling already wait for `settleFromLibrary`.
        var settles = false
        let now = clock()
        for var item in [change.inserted, change.updated].joined() {
            guard let index = place(of: item.address) else {
                item.isSettling = Self.isSettling(item.modified, at: now)
                settles = settles || item.isSettling
                inserting.append(item)
                continue
            }
            if !removed.isEmpty {
                removed.remove(index)
            }
            var kept = Self.keeping(items[index], as: item)
            if kept.size != items[index].size || kept.modified != items[index].modified {
                kept.isSettling = Self.isSettling(kept.modified, at: now)
            }
            if kept != items[index] {
                items[index] = kept
                updated.append(item.address)
                updatedRows.append(index)
                settles = settles || kept.isSettling
            }
        }
        guard !removed.isEmpty || !inserting.isEmpty || !updated.isEmpty else { return }
        if removed.isEmpty, inserting.isEmpty {
            publish(LibraryDiff(updated: IndexSet(rows: updatedRows)))
        } else {
            apply(removed: removed, inserting: inserting, updated: updated, probing: false, ids: change.ids)
        }
        listedDirectories.formUnion(inserting.map(\.folderPath))
        if settles {
            settleFromLibrary(generation)
        }
        if !removed.isEmpty || !inserting.isEmpty {
            refreshStacks()
        }
    }

    /// Photos added or rewritten in the last `settleDelay` may still be being written: their
    /// thumbnails wait until then, as for a listed folder.
    private func settleFromLibrary(_ generation: Int) {
        guard !fromLibrary.settling else { return }
        fromLibrary.settling = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.settleDelay))
            guard let self, self.generation == generation, fromLibrary.list != nil else { return }
            fromLibrary.settling = false
            let now = clock()
            var settled = IndexSet()
            var waiting = false
            for index in items.indices where items[index].isSettling {
                if !Self.isSettling(items[index].modified, at: now) {
                    items[index].isSettling = false
                    settled.insert(index)
                } else {
                    waiting = true
                }
            }
            if !settled.isEmpty {
                publish(LibraryDiff(updated: settled))
            }
            if waiting {
                settleFromLibrary(generation)
            }
        }
    }

    // MARK: - Switching over

    /// The open folder, listed here, is shown from the library once the library can show it.
    func awaitLibrary(_ generation: Int) {
        guard let service, generation == self.generation, fromLibrary.list == nil, openFolder != nil,
              fromLibrary.gaveUp != generation
        else { return }
        fromLibrary.waiting = true
        if fromLibrary.observation == nil {
            fromLibrary.observation = service.observe { [weak self] in self?.retryLibrary(generation) }
        }
        retryLibrary(generation)
    }

    private func retryLibrary(_ generation: Int) {
        guard let service, service.isReady, generation == self.generation, fromLibrary.waiting, !isListing,
              let folder = openFolder
        else { return }
        guard !fromLibrary.checking else {
            fromLibrary.recheck = true
            return
        }
        fromLibrary.checking = true
        let (listed, includesSubfolders) = (listedDirectories, includesSubfolders)
        Task { [weak self] in
            let can = await service.canShow(folder, includingSubfolders: includesSubfolders, listed: listed)
            guard let self, generation == self.generation else { return }
            fromLibrary.checking = false
            guard fromLibrary.waiting else { return }
            if can, listed == listedDirectories, !isListing {
                show(folder, from: service, generation: generation, opened: nil)
            } else if fromLibrary.recheck {
                fromLibrary.recheck = false
                retryLibrary(generation)
            }
        }
    }

    // MARK: - Counting the tree

    /// Counting at most this often while folders keep changing: it reads every folder's count.
    static let countingInterval = Duration.seconds(1)

    /// Counts the folders the library has indexed again, off the main thread, and tells the tree the paths
    /// whose counts changed: when the library opens, and as folders are indexed, which change tracking does
    /// as photos come and go.
    @_spi(Harness) public func countFolders() {
        guard let core = service?.core else { return }
        guard !counting.running else {
            counting.again = true
            return
        }
        counting.running = true
        let before = counting.counts
        Task { [weak self] in
            let started = ContinuousClock.now
            let counted = await Task.detached(priority: .utility) { () -> (FolderCounts, Set<String>)? in
                guard let counts = try? await FolderCounts.read(index: core.index) else {
                    return nil
                }
                return (counts, counts.changed(from: before))
            }.value
            guard let self else { return }
            if let (counts, changed) = counted {
                counting.counts = counts
                if !changed.isEmpty {
                    for observer in counting.observers.values {
                        observer(changed)
                    }
                }
            }
            guard counting.again else {
                counting.running = false
                return
            }
            counting.again = false
            try? await Task.sleep(for: max(Self.countingInterval - (ContinuousClock.now - started), .zero))
            counting.running = false
            countFolders()
        }
    }

    /// Calls `handler` with the paths of folders whose counts from the library changed.
    func observeCounts(_ handler: @escaping @MainActor (Set<String>) -> Void) -> LibraryObservation {
        let id = UUID()
        counting.observers[id] = handler
        return LibraryObservation { [weak self] in self?.counting.observers.removeValue(forKey: id) }
    }

    /// Returns once the counts asked for so far are in.
    @_spi(Harness) public func countedFolders() async {
        while counting.running {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// The library's index, for the performance harness to change what it counts.
    @_spi(Harness) public var libraryIndex: LibraryIndex? {
        service?.core?.index
    }
}
