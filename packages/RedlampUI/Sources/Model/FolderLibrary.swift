import AppKit
import Foundation
import Observation
import RedlampDocument
import RedlampEngineAPI
import RedlampLibrary

/// How the photos changed, for views that update row by row (the filmstrip): rows removed
/// (indices before the change), rows inserted and rows whose badges changed (indices after it).
/// `reset` replaces everything, as when another folder opens. `read` are a large source's rows just
/// read (`LibraryItems`), which views show as they show rows changed, but which aren't a change.
public struct LibraryDiff: Sendable, Equatable {
    public var reset = false
    public var removed = IndexSet()
    public var inserted = IndexSet()
    public var updated = IndexSet()
    public var read = IndexSet()

    public init(
        reset: Bool = false, removed: IndexSet = [], inserted: IndexSet = [], updated: IndexSet = [],
        read: IndexSet = [],
    ) {
        self.reset = reset
        self.removed = removed
        self.inserted = inserted
        self.updated = updated
        self.read = read
    }

    public var isEmpty: Bool {
        !reset && removed.isEmpty && inserted.isEmpty && updated.isEmpty && read.isEmpty
    }

    /// Whether it only brings rows just read.
    public var onlyReads: Bool {
        !reset && removed.isEmpty && inserted.isEmpty && updated.isEmpty && !read.isEmpty
    }

    /// The rows whose cells show something new: those changed, and those just read.
    public var redrawn: IndexSet {
        read.isEmpty ? updated : updated.union(read)
    }
}

extension IndexSet {
    /// `rows`, in any order, inserted a run of consecutive rows at a time: a selection's 20,000 rows are one
    /// insert, where one each takes most of a millisecond.
    init(rows: [Int]) {
        self.init()
        let sorted = zip(rows, rows.dropFirst()).allSatisfy { $0 <= $1 } ? rows : rows.sorted()
        var start = sorted.startIndex
        while start < sorted.endIndex {
            var end = start + 1
            while end < sorted.endIndex, sorted[end] <= sorted[end - 1] + 1 {
                end += 1
            }
            insert(integersIn: sorted[start] ... sorted[end - 1])
            start = end
        }
    }
}

/// A folder as the tree shows it: the photos directly in it and its subfolders, in Finder's order.
public struct FolderNode: Sendable, Equatable {
    public var count: Int
    public var subfolders: [URL]

    public init(count: Int, subfolders: [URL]) {
        self.count = count
        self.subfolders = subfolders
    }
}

/// The working set of folders, and the photos of the one that's open.
///
/// - Roots are the folders the user added (see `FolderLibrary+WorkingSet`), remembered by bookmark.
/// - Opening a folder lists it without reading sidecars; with Show Photos in Subfolders, every
///   folder beneath it is listed in parallel and streamed in in order. The badges of photos with a
///   sidecar follow from light probes of their `edit.json`, visible photos first.
/// - With the library on, a folder it has indexed is shown from its photo list instead, and one it
///   hasn't switches over once it has (see `FolderLibrary+Library`). The Library panel's entries and
///   the collections can be shown in place of a folder, from their photo lists (see
///   `FolderLibrary+Collections`), and so can Recently Trashed, the photos its batches moved to the
///   Trash (see `FolderLibrary+Trash`).
/// - `items` isn't observed (a badge mustn't re-render SwiftUI views); views observe `count`,
///   `revision` or `openFolder`, and the filmstrip applies `LibraryDiff`s row by row.
@MainActor
@Observable
public final class FolderLibrary {
    /// The folders the user added, in the order they were added.
    public internal(set) var roots: [WorkingFolder] = []
    /// `roots` are the working set a launch kept, not one made afresh: the library may take out what they lost.
    @ObservationIgnored var hasSavedRoots = false
    /// Roots that can't be found now (deleted, or on a volume that isn't mounted).
    public internal(set) var missing: Set<UUID> = []
    public internal(set) var openFolder: URL?
    /// Show Photos in Subfolders: on, as in Lightroom Classic, unless the user turned it off.
    public internal(set) var includesSubfolders = true
    /// The folder tree's expanded rows (paths). Not observed, like `tree`: the Folders panel
    /// changes only the rows a change touches.
    @ObservationIgnored public internal(set) var expandedFolders: Set<String> = []
    /// Folders listed for the tree, by path: how many photos each holds and its subfolders.
    /// Changes are announced to `observeTree` handlers.
    @ObservationIgnored public internal(set) var tree: [String: FolderNode] = [:]
    @ObservationIgnored var listingTree: Set<String> = []
    @ObservationIgnored var treeObservers: [UUID: @MainActor (Set<String>) -> Void] = [:]
    /// The library's counts of the folders it has indexed, for the tree (see `FolderLibrary+Library`).
    @ObservationIgnored var counting = Counting()
    /// Recently Trashed as the library last listed it (see `FolderLibrary+Trash`).
    @ObservationIgnored var trash = TrashFollowing()
    /// The open folder (and with subfolders, its tree) is still being listed.
    public internal(set) var isListing = false
    /// The open folder can't be listed (its volume went away).
    public internal(set) var isOpenFolderUnavailable = false
    /// Recently Trashed is the source shown, in place of a folder (LIB-26, `FolderLibrary+Trash`).
    public internal(set) var showsRecentlyTrashed = false
    /// The Library panel's entry or the collection shown in place of a folder, from the library's list of its
    /// photos (LIB-23, `FolderLibrary+Collections`).
    public internal(set) var shownSource: LibrarySource?
    /// Keeps the view of the entry or collection shown as another opening replaces it, while its photos are
    /// still the ones shown.
    @ObservationIgnored var leavingSource: (@MainActor (LibrarySource) -> Void)?
    /// How many photos Recently Trashed holds; nil until the library has looked, and with it off.
    public internal(set) var trashedCount: Int?
    /// The number of photos shown.
    public private(set) var count = 0
    /// Bumped by every change to `items`.
    public private(set) var revision = 0

    @ObservationIgnored public internal(set) var items = LibraryItems()
    /// Each photo's ID, beside `items`, so a selection over them (`photoList`) outlives any change: the index's ID
    /// for the photos of a Library entry or a collection (`FolderLibrary+Collections`), which the index never
    /// gives twice; for others, one given here as it's listed and kept while it's shown, never reused, and above
    /// every ID the index has given by `ownIDMargin`, so the two never meet.
    @ObservationIgnored public internal(set) var photoIDs: ContiguousArray<Int64> = []
    @ObservationIgnored var nextPhotoID: Int64 = 0
    /// The highest photo ID the index is known to have given, as a launch kept it.
    @ObservationIgnored var highestIndexID: Int64 = 0
    @ObservationIgnored var isReadingHighestIndexID = false
    @ObservationIgnored private var madeList: PhotoList?
    /// Each file's own row, by its URL, in a folder's photos; a library's source finds its rows by `PhotoPaths`.
    @ObservationIgnored var positions: [URL: Int] = [:]
    /// Each version's row (LIB-48), by its address, in a folder's photos, beside `positions`.
    @ObservationIgnored var versionPositions: [PhotoAddress: Int] = [:]
    /// Sources shown with more photos than this have their rows read as they're asked for (`LibraryItems`), those of
    /// their first `firstRead` photos with their first change.
    @ObservationIgnored var largestRead = LibrarySourceList.largestRead
    @ObservationIgnored var firstRead = LibrarySourceList.firstRead
    @ObservationIgnored let scheduler: WorkScheduler
    /// Starts every key this library gives `scheduler`, which other libraries share (the harness's
    /// scenes', each test's): a job with another's key would replace it, or be cancelled with it.
    @ObservationIgnored let keyPrefix = "library \(UUID().uuidString) "
    @ObservationIgnored let defaults: UserDefaults?
    /// Puts the badges of a change's rows right before anyone is told of it (culling's, which the library's
    /// lists can be a change behind).
    @ObservationIgnored var adjust: (@MainActor (LibraryDiff) -> Void)?
    /// Where each photo's sidecar is read and written: beside it, or where the library keeps it.
    @ObservationIgnored public let sidecars = SidecarPlacement()
    /// The library, when it's on (`attach`).
    @ObservationIgnored public internal(set) var service: LibraryService?
    @ObservationIgnored var fromLibrary = FromLibrary()
    /// The time the settle rule (`isSettling(_:at:)`) reads.
    @ObservationIgnored var clock: () -> Date = { Date() }
    @ObservationIgnored var generation = 0
    @ObservationIgnored private var observers: [UUID: @MainActor (LibraryDiff) -> Void] = [:]
    /// The first rows of probe batches still waiting, for `prioritize`.
    @ObservationIgnored var probeStarts: Set<Int> = []
    /// The open folder is in iCloud Drive and filtered or sorted here (`FolderLibrary+DiskFilter`).
    @ObservationIgnored var onDisk: DiskFilter?
    @ObservationIgnored private var probedGeneration = 0
    /// The last photo shown in each folder (paths), most recent last.
    @ObservationIgnored var lastPhotos: [String: String] = [:]
    @ObservationIgnored var lastPhotoOrder: [String] = []
    /// Roots whose access was started, by ID, and the URL each was started through.
    @ObservationIgnored var accessing: [UUID: URL] = [:]
    /// Roots whose bookmark is being made (`add`, `locate`), by ID, and what's saved in place of each meanwhile: the
    /// root as it was for one located again; for one just added, which isn't saved until it has its bookmark, the roots
    /// it took in, if any.
    @ObservationIgnored var bookmarking: [UUID: [WorkingFolder]] = [:]
    /// The directories whose photos are shown (the open folder, and its subtree with subfolders).
    @ObservationIgnored var listedDirectories: Set<String> = []
    /// File-system watching (see `FolderLibrary+Watching`).
    @ObservationIgnored var watching = Watching()
    /// The open folder was listed again after its volume came back.
    @ObservationIgnored var onReopened: (@MainActor ([LibraryItem]) -> Void)?
    /// Focus stacks found in the shown directories.
    @ObservationIgnored var onStacks: (@MainActor ([StackSuggestion]) -> Void)?
    /// Called once a folder has left the library, from Folders or as the library opened (`LibraryService.removed`).
    @ObservationIgnored var onRemoved: (@MainActor () -> Void)?
    /// Called with the photos an XMP sync took other apps' fields into, before the lists hear of them
    /// (`LibraryService.takenFromOtherApps`).
    @ObservationIgnored var onTakenFromOtherApps: (@MainActor ([XMPPhotoSync]) -> Void)?
    /// Finishes a move of a root's edits and metadata a quit interrupted, once the library is open
    /// (`followUnfinishedSidecarMove`).
    @ObservationIgnored var unfinishedSidecarMove: (@MainActor (SidecarMoveJournal) -> Void)?
    @ObservationIgnored var lookedForSidecarMove = false
    /// What stacks are found from: the engine's reader, which in the Mac app reads in the decode
    /// service. Until it is set, no stacks are found.
    @ObservationIgnored var files: any FileInspecting = UnreadableFiles()
    /// Focus stacks found per directory, kept while its listing is unchanged.
    @ObservationIgnored var stackCache: [String: (signature: Int, suggestions: [StackSuggestion])] = [:]

    /// Photos per probe job: big enough that scheduling is noise, small enough that the visible
    /// ones' badges come first.
    static let probeBatch = 32

    /// `defaults` keeps the working set across launches; nil keeps it in memory only.
    public init(scheduler: WorkScheduler = .shared, defaults: UserDefaults? = nil) {
        self.scheduler = scheduler
        self.defaults = defaults
        loadSettings()
    }

    isolated deinit {
        fromLibrary.list?.close()
        fromLibrary.sourceList?.close()
        trash.following?.cancel()
        if let activation = trash.activation {
            NotificationCenter.default.removeObserver(activation)
        }
        watching.watcher?.stop()
        watching.poll?.invalidate()
        for observer in watching.mountObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    // MARK: - Reading

    public func index(of url: URL) -> Int? {
        guard let paths = fromLibrary.sourcePaths else { return positions[url] }
        return paths.id(of: url).flatMap(photoList.index(of:))
    }

    public func item(for url: URL) -> LibraryItem? {
        index(of: url).map { items[$0] }
    }

    /// The photos shown, by ID in their order, for selections; made again after photos come or go.
    public var photoList: PhotoList {
        if let madeList {
            return madeList
        }
        let source = openFolder.map { PhotoSource.folder($0, includingSubfolders: includesSubfolders) }
            ?? fromLibrary.sourcePhotos
        let list = PhotoList(source: source ?? .allPhotographs, ids: photoIDs)
        madeList = list
        return list
    }

    public func photoID(of url: URL) -> Int64? {
        index(of: url).map { photoIDs[$0] }
    }

    /// The URL of photo `id`; nil for a large source's photo whose row isn't read.
    public func url(ofPhoto id: Int64) -> URL? {
        photoList.index(of: id).flatMap { items.row($0)?.url }
    }

    /// The row of the photo `address` names: its file's own, as `index(of:)` finds it by URL, or one of its versions
    /// (LIB-48).
    public func index(of address: PhotoAddress) -> Int? {
        guard address.version != nil else { return index(of: address.url) }
        guard let paths = fromLibrary.sourcePaths else { return place(of: address) }
        return paths.id(of: address).flatMap(photoList.index(of:))
    }

    /// The row of `address` in a folder's photos, from `positions` and `versionPositions`; a version's only while
    /// its row is still that version, rows replaced by a list of files alone (Recently Trashed's) leaving the table
    /// behind them.
    func place(of address: PhotoAddress) -> Int? {
        guard address.version != nil else { return positions[address.url] }
        return versionPositions[address].flatMap { row in
            items.indices.contains(row) && items.row(row)?.address == address ? row : nil
        }
    }

    /// The rows of the versions of the file at `url` in a folder's photos, in their order: right after its own row
    /// but while they're filtered or sorted.
    func versionRows(of url: URL) -> [Int] {
        guard !versionPositions.isEmpty else { return [] }
        guard !isFiltered, let own = positions[url] else {
            return versionPositions.keys.filter { $0.url == url }.compactMap(place(of:)).sorted()
        }
        return (own + 1 ..< items.count).prefix { items[$0].url == url && items[$0].version != nil }.map(\.self)
    }

    /// The rows of `items`' versions, by address.
    static func versionPositions(of items: some Sequence<LibraryItem>) -> [PhotoAddress: Int] {
        var positions: [PhotoAddress: Int] = [:]
        for (index, item) in items.enumerated() where item.version != nil {
            positions[item.address] = index
        }
        return positions
    }

    /// The file and the edit photo `id` is: its URL and its version; nil for a large source's photo whose row isn't
    /// read.
    public func address(ofPhoto id: Int64) -> PhotoAddress? {
        photoList.index(of: id).flatMap { items.row($0)?.address }
    }

    /// The ID of the photo `address` names, as `index(of:)` finds it.
    public func photoID(of address: PhotoAddress) -> Int64? {
        index(of: address).map { photoIDs[$0] }
    }

    /// How far above the index's IDs those given here start: a session would have to index more photos than this
    /// before one of them met an ID given here, while bits over IDs (`PhotoList`) stay small.
    static let ownIDMargin: Int64 = 1 << 21

    /// IDs for `count` photos just listed.
    func newPhotoIDs(_ count: Int) -> Range<Int64> {
        nextPhotoID = max(nextPhotoID, highestIndexID + Self.ownIDMargin)
        defer { nextPhotoID += Int64(count) }
        return nextPhotoID ..< nextPhotoID + Int64(count)
    }

    /// The index has given photo IDs up to `id`: those given here from now on are above it.
    func noteIndexID(_ id: Int64) {
        guard id > highestIndexID else { return }
        highestIndexID = id
        defaults?.set(id, forKey: Key.highestIndexID)
    }

    /// Photos came or went: `photoList` is made again when it's next asked for.
    func photosMoved() {
        madeList = nil
    }

    /// Photos came or went, as `list`, made off the main thread, has them.
    func photosMoved(to list: PhotoList) {
        madeList = list
    }

    /// Calls `handler` after every change, until the returned token is released.
    public func observe(_ handler: @escaping @MainActor (LibraryDiff) -> Void) -> LibraryObservation {
        let id = UUID()
        observers[id] = handler
        return LibraryObservation { [weak self] in self?.observers.removeValue(forKey: id) }
    }

    // MARK: - Opening

    /// Lists `folder` (and, with Show Photos in Subfolders, every folder beneath it) and shows its
    /// photos, then calls `opened` with them once the first ones are in (once, unless another
    /// folder opens first); a large folder shown from the library calls it with its first screens', having read
    /// those at `wanted` too (`LibraryFolderList`). `nil` closes the open folder.
    public func open(
        _ folder: URL?, wanted: [URL] = [], opened: @escaping @MainActor ([LibraryItem]) -> Void = { _ in },
    ) {
        // The photos are named below the folder's URL, which must be the path the index keeps (`LibraryIndexer.path`):
        // given with `//`, `.`, `..` or `/private`, it would name them apart from the same photos anywhere else.
        let folder = folder?.standardizedFileURL
        if let shownSource {
            leavingSource?(shownSource)
            self.shownSource = nil
        }
        generation += 1
        let generation = generation
        scheduler.cancel(prefix: probeKeyPrefix(generation - 1))
        closeLibraryList()
        showsRecentlyTrashed = false
        trash.opened = nil
        trash.folderBefore = nil
        trash.keys = [:]
        openFolder = folder
        isOpenFolderUnavailable = false
        listedDirectories = []
        replace(with: [])
        saveSettings()
        isListing = folder != nil
        guard let folder else { return }
        guard let service else { return list(folder, generation: generation, opened: opened) }
        service.show([folder])
        Task {
            guard await !openFromLibrary(folder, generation: generation, wanted: wanted, opened: opened),
                  self.generation == generation
            else { return }
            list(folder, generation: generation, opened: opened)
        }
    }

    /// Lists `folder`, and with Show Photos in Subfolders every folder beneath it, then has the
    /// library show it once it can.
    func list(_ folder: URL, generation: Int, opened: @escaping @MainActor ([LibraryItem]) -> Void) {
        let includesSubfolders = includesSubfolders
        followDiskFilter()
        Task {
            if includesSubfolders {
                var announced = false
                var listed = false
                for await listing in FolderScanner.walk(folder, scheduler: scheduler) {
                    guard self.generation == generation else { return }
                    listed = true
                    remember(listing)
                    append(LibraryItem.items(listing))
                    if !announced, !items.isEmpty {
                        announced = true
                        opened(items.allRows)
                    }
                }
                guard self.generation == generation else { return }
                isListing = false
                isOpenFolderUnavailable = !listed
                if !announced {
                    announce(opened)
                }
                refreshStacks()
                awaitLibrary(generation)
                let directories = listedDirectories
                _ = try? await scheduler.run(.background) {
                    for directory in directories {
                        SidecarStore.removeLeftovers(in: URL(fileURLWithPath: directory))
                    }
                }
            } else {
                let found = try? await scheduler.run(.onScreen) {
                    try LibraryItem.items(FolderScanner.list(folder))
                }
                guard self.generation == generation else { return }
                isListing = false
                isOpenFolderUnavailable = found == nil
                if found != nil {
                    listedDirectories = [folder.path]
                }
                changingAll {
                    replace(with: found ?? [])
                    probeSidecars(in: 0 ..< items.count, generation: generation)
                }
                announce(opened)
                refreshStacks()
                awaitLibrary(generation)
                _ = try? await scheduler.run(.background) { SidecarStore.removeLeftovers(in: folder) }
            }
        }
    }

    /// Shows or hides the photos of the open folder's subfolders, and counts them in the folder tree or
    /// not: the user's choice, kept across launches.
    public func setIncludesSubfolders(
        _ include: Bool, opened: @escaping @MainActor ([LibraryItem]) -> Void = { _ in },
    ) {
        guard include != includesSubfolders else { return }
        includesSubfolders = include
        defaults?.set(include, forKey: Key.subfolders)
        if let openFolder {
            open(openFolder, opened: opened)
        }
    }

    func replace(with items: [LibraryItem]) {
        let files = items.enumerated().filter { $0.element.version == nil }
        replace(with: items, positions: Dictionary(files.map { ($1.url, $0) }) { first, _ in first })
    }

    /// `positions` being each file's own row's index, as made off the main thread; `ids` their IDs in the index, for
    /// photos shown from the library, which take them as theirs, else IDs given here.
    func replace(with items: [LibraryItem], positions: [URL: Int], ids: ContiguousArray<Int64>? = nil) {
        self.items = LibraryItems(items)
        self.positions = positions
        versionPositions = Self.versionPositions(of: items)
        if let ids, ids.count == items.count {
            photoIDs = ids
            if let highest = ids.max() {
                noteIndexID(highest)
            }
        } else {
            photoIDs = ContiguousArray(newPhotoIDs(items.count))
        }
        photosMoved()
        publish(LibraryDiff(reset: true))
    }

    private func remember(_ listing: FolderListing) {
        listedDirectories.insert(listing.folder.path)
    }

    /// Adds photos after the last (a subfolder's, in walk order).
    private func append(_ new: [LibraryItem]) {
        guard !new.isEmpty else { return }
        changingAll(soon: true) {
            let start = items.count
            items += new
            photoIDs += newPhotoIDs(new.count)
            photosMoved()
            reindex(from: start)
            publish(LibraryDiff(inserted: IndexSet(integersIn: start ..< items.count)))
            probeSidecars(in: start ..< items.count, generation: generation)
        }
    }

    /// Adds a photo in name order (a stack document just saved), to a folder's photos: a Library entry's or a
    /// collection's photos are the library's, whose list brings it.
    func insert(_ item: LibraryItem) {
        guard onDisk?.isChanging != false else { return changingAll { insert(item) } }
        guard fromLibrary.sourcePaths == nil, positions[item.url] == nil else { return }
        fromLibrary.indexIDs = false
        let index = items.firstIndex { FileOrder.precedes(item.name, $0.name) } ?? items.count
        items.insert(item, at: index)
        photoIDs.insert(newPhotoIDs(1).lowerBound, at: index)
        photosMoved()
        reindex(from: index)
        publish(LibraryDiff(inserted: [index]))
    }

    /// Changes one photo's badges.
    func update(_ url: URL, _ change: (inout LibraryItem) -> Void) {
        update(PhotoAddress(url: url), change)
    }

    /// Changes the badges of the photo `address` names: a file's own row, or one of its versions' (LIB-48).
    func update(_ address: PhotoAddress, _ change: (inout LibraryItem) -> Void) {
        guard let index = index(of: address) else {
            // One its folder's filter leaves out.
            if onDisk?.isChanging == false {
                changingAll(soon: true) { update(address, change) }
            }
            return
        }
        var item = items[index]
        change(&item)
        guard item != items[index] else { return }
        items[index] = item
        publish(LibraryDiff(updated: [index]))
    }

    func reindex(from start: Int) {
        for index in start ..< items.count {
            let item = items[index]
            if item.version == nil {
                positions[item.url] = index
            } else {
                versionPositions[item.address] = index
            }
        }
    }

    func publish(_ diff: LibraryDiff) {
        guard onDisk?.isChanging != true else {
            onDisk?.hasChanged = true
            return
        }
        adjust?(diff)
        keepListed(diff)
        count = items.count
        revision += 1
        for observer in observers.values {
            observer(diff)
        }
    }

    // MARK: - Badges

    private func probeKeyPrefix(_ generation: Int) -> String {
        keyPrefix + "probe:\(generation):"
    }

    /// Reads the badges of the photos in `rows` with a local sidecar, a batch per job, in order; a version's
    /// (LIB-48) come with its file's. A batch is keyed by its first row, so `prioritize` can find the visible ones.
    func probeSidecars(in rows: Range<Int>, generation: Int) {
        let sidecars = sidecars
        if generation != probedGeneration {
            probedGeneration = generation
            probeStarts = []
        }
        for start in stride(from: rows.lowerBound, to: rows.upperBound, by: Self.probeBatch) {
            let urls = items[start ..< min(start + Self.probeBatch, rows.upperBound)]
                .filter { $0.version == nil && $0.needsSummary }.map(\.url)
            guard !urls.isEmpty else { continue }
            probeStarts.insert(start)
            scheduler.submit(.lookAhead, key: probeKeyPrefix(generation) + "\(start)") {
                let summaries = urls.map { ($0, sidecars.store(for: $0).summary(for: $0)) }
                Task { @MainActor [weak self] in
                    guard let self, self.generation == generation else { return }
                    probeStarts.remove(start)
                    changingAll(soon: true) { apply(summaries) }
                }
            }
        }
    }

    /// Shows the sidecars' badges, and each photo's versions as they list them (`follow(_:ofRow:into:)`).
    private func apply(_ summaries: [(URL, SidecarSummary?)]) {
        var changes = VersionChanges()
        for (url, summary) in summaries {
            guard let index = positions[url] else { continue }
            let summary = summary ?? SidecarSummary()
            if items[index].hasEdits != summary.hasEdits || items[index].metadata != summary.metadata {
                items[index].hasEdits = summary.hasEdits
                items[index].metadata = summary.metadata
                changes.updated.append(PhotoAddress(url: url))
            }
            follow(summary.versions, ofRow: index, into: &changes)
        }
        apply(changes)
    }

    /// Shows the versions of `url`'s edit as `sidecar`, just saved, lists them (`follow(_:ofRow:into:)`): Redlamp's
    /// own writes don't reach FSEvents on this Mac.
    func showVersions(in sidecar: Sidecar?, of url: URL) {
        showVersions((sidecar?.versions ?? []).map { version in
            VersionSummary(
                id: version.id, name: version.name, created: version.created, hasEdits: !version.recipe.isPristine,
                metadata: version.metadata ?? PhotoMetadata(),
            )
        }, of: url)
    }

    /// Shows the versions of `url`'s edit as `versions`, read from its sidecar, lists them.
    func showVersions(_ versions: [VersionSummary], of url: URL) {
        changingAll {
            guard let index = positions[url] else { return }
            var changes = VersionChanges()
            follow(versions, ofRow: index, into: &changes)
            apply(changes)
        }
    }

    /// The rows of a folder's photos changed, and the versions' rows it gains and loses, as its sidecars are read.
    private struct VersionChanges {
        var removed = IndexSet()
        var inserting: [LibraryItem] = []
        var updated: [PhotoAddress] = []
    }

    /// In a folder listed from the disk, the versions (LIB-48) of the file's own row at `index` after it, as
    /// `versions` lists them: those it gained inserted, those it lost removed, the others changed in place. A folder
    /// shown from the library has its versions' rows from the library's list.
    private func follow(_ versions: [VersionSummary], ofRow index: Int, into changes: inout VersionChanges) {
        guard !isShownFromLibrary else { return }
        let url = items[index].url
        var shown: [UUID: Int] = [:]
        for row in index + 1 ..< items.count {
            guard items[row].url == url, let version = items[row].version else { break }
            shown[version] = row
        }
        for version in versions {
            let item = Self.item(version, of: items[index])
            guard let row = shown.removeValue(forKey: version.id) else {
                changes.inserting.append(item)
                continue
            }
            if items[row] != item {
                items[row] = item
                changes.updated.append(item.address)
            }
        }
        changes.removed.formUnion(IndexSet(shown.values))
    }

    private func apply(_ changes: VersionChanges) {
        guard !changes.updated.isEmpty || !changes.removed.isEmpty || !changes.inserting.isEmpty else { return }
        apply(removed: changes.removed, inserting: changes.inserting, updated: changes.updated, probing: false)
    }

    /// Version `version` of `file`'s edit as a photo of its own (LIB-48): its name, edit and metadata, with its file's
    /// fields.
    nonisolated static func item(_ version: VersionSummary, of file: LibraryItem) -> LibraryItem {
        var item = file
        item.version = version.id
        item.versionName = version.name
        item.hasEdits = version.hasEdits
        item.metadata = version.metadata
        item.renderedEdit = nil
        return item
    }

    /// Reads the badges of these rows before any others still waiting.
    public func prioritize(_ rows: Range<Int>) {
        // A filtered folder's rows aren't those its batches are keyed by.
        guard !rows.isEmpty, probedGeneration == generation, onDisk == nil else { return }
        let prefix = probeKeyPrefix(generation)
        for start in max(rows.lowerBound - Self.probeBatch + 1, 0) ..< rows.upperBound
            where probeStarts.contains(start) {
            scheduler.promote(prefix + "\(start)", to: .onScreen)
        }
    }
}

/// Keeps a `FolderLibrary.observe` handler registered while it lives.
@MainActor
public final class LibraryObservation {
    private var cancel: (() -> Void)?

    init(_ cancel: @escaping () -> Void) {
        self.cancel = cancel
    }

    public func invalidate() {
        cancel?()
        cancel = nil
    }

    isolated deinit {
        cancel?()
    }
}
