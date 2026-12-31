import AppKit
import Foundation
import RedlampDocument

/// What `FolderLibrary` keeps for following the file system.
struct Watching {
    var watcher: FolderWatcher?
    var paths: [String] = []
    var mountObservers: [any NSObjectProtocol] = []
    /// Roots on network volumes, which FSEvents doesn't cover: their folders are polled.
    var remote: [String] = []
    var poll: Timer?
    /// A poll's listings are still being read: the next waits for a later tick.
    var isPolling = false
    /// Subfolders that appeared and are being walked.
    var walks = 0
    /// Directories waiting for files still being written to settle.
    var settling: Set<String> = []
    /// Roots' real paths (symlinks resolved), which FSEvents reports, with the paths the library
    /// knows them by.
    var aliases: [(real: String, path: String)] = []

    /// `path` as the library knows it.
    func translate(_ path: String) -> String {
        for alias in aliases where alias.real != alias.path {
            if path == alias.real {
                return alias.path
            }
            if path.hasPrefix(alias.real + "/") {
                return alias.path + path.dropFirst(alias.real.count)
            }
        }
        return path
    }
}

/// Following the disk: the roots are watched with FSEvents; a changed directory that's shown is
/// listed again and diffed into the photos (inserts, removals, rewritten files, never a reload),
/// unless the library shows the open folder and follows it itself, and a changed directory in the
/// tree updates its row. Mounting and unmounting volumes finds and loses roots. Network volumes are
/// polled.
extension FolderLibrary {
    nonisolated static let settleDelay: TimeInterval = 2

    /// A file written in the last `settleDelay` may still be being written. One dated ahead of the
    /// clock (a share's clock that runs fast, a file copied with its date) isn't.
    nonisolated static func isSettling(_ modified: Date, at now: Date) -> Bool {
        let age = now.timeIntervalSince(modified)
        return age >= 0 && age < settleDelay
    }

    static let pollInterval: TimeInterval = 15
    /// How many folders one job of a poll lists.
    static let pollBatch = 64

    /// Watches the roots that can be found; called whenever they change. The stream that follows them starts
    /// before the one it replaces stops, both off the main thread (`FolderWatcher`).
    func watchRoots() {
        observeMounts()
        service?.follow(roots.map(\.url))
        let paths = roots.filter { !missing.contains($0.id) }.map(\.path)
        guard paths != watching.paths else { return }
        let replaced = watching.watcher
        watching.paths = paths
        watching.watcher = paths.isEmpty ? nil : FolderWatcher(paths: paths) { [weak self] directories in
            Task { @MainActor in
                guard let library = self else { return }
                library.changed(directories.map(library.watching.translate))
            }
        }
        replaced?.stop()
        scheduler.submit(.lookAhead) {
            // `realpath`, not `resolvingSymlinksInPath`, which strips `/private` back off.
            let aliases = paths.map { path in
                guard let real = realpath(path, nil) else { return (path, path) }
                defer { free(real) }
                return (String(cString: real), path)
            }
            let remote = paths.filter { path in
                (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == false
            }
            Task { @MainActor [weak self] in
                self?.watching.aliases = aliases
                self?.poll(remote)
            }
        }
    }

    private func poll(_ remote: [String]) {
        watching.remote = remote
        watching.poll?.invalidate()
        watching.poll = nil
        guard !remote.isEmpty else { return }
        watching.poll = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let library = self else { return }
                let remote = library.watching.remote
                let watched = library.listedDirectories.union(library.tree.keys)
                    .filter { path in remote.contains { path == $0 || path.hasPrefix($0 + "/") } }
                Task { await library.pollDirectories(watched) }
            }
        }
    }

    /// Lists `directories` again and merges only those whose listing isn't what's shown, which is worked out off the
    /// main thread: a poll reads every folder of a share, and merging each walks every photo shown (#572).
    func pollDirectories(_ directories: Set<String>) async {
        guard !watching.isPolling else { return }
        watching.isPolling = true
        defer { watching.isPolling = false }
        followTree(directories)
        // A walk still under way hasn't listed every subfolder yet: each would be taken for a new one and walked again.
        guard !isShownFromLibrary, !isListing, watching.walks == 0 else { return }
        let generation = generation
        let shown = directories.filter { shows($0) }.sorted()
        let (rows, listed, subfolders, now) = (allListed, listedDirectories, includesSubfolders, clock())
        guard !shown.isEmpty, let grouped = try? await scheduler.run(.lookAhead, {
            Dictionary(grouping: rows, by: \.folderPath)
        }) else { return }
        var merged = false
        for start in stride(from: 0, to: shown.count, by: Self.pollBatch) {
            let batch = Array(shown[start ..< min(start + Self.pollBatch, shown.count)])
            let changes = try? await scheduler.run(.lookAhead) {
                batch.compactMap { directory -> (directory: String, listing: FolderListing?)? in
                    let listing = try? FolderScanner.list(URL(fileURLWithPath: directory, isDirectory: true))
                    guard let listing else {
                        // One that can't be read and shows nothing (a share's recycle bin) has nothing to lose.
                        guard grouped.keys.contains(where: { $0 == directory || $0.hasPrefix(directory + "/") })
                        else { return nil }
                        return (directory: directory, listing: nil)
                    }
                    guard !FolderLibrary.matches(
                        listing, rows: grouped[directory] ?? [], listed: subfolders ? listed : nil, at: now,
                    ) else { return nil }
                    return (directory: directory, listing: listing)
                }
            }
            guard self.generation == generation, !isShownFromLibrary else { return }
            for change in changes ?? [] {
                merge(change.listing, at: change.directory, findingStacks: false)
                merged = true
            }
        }
        if merged {
            refreshStacks()
        }
    }

    /// Whether merging `listing` would change nothing: `rows`, its folder's photos as shown, are its files as they are
    /// now, none still being written, and each of its subfolders is in `listed` (nil: subfolders aren't shown).
    nonisolated static func matches(
        _ listing: FolderListing, rows: [LibraryItem], listed: Set<String>?, at now: Date,
    ) -> Bool {
        if let listed, listing.subfolders.contains(where: { !listed.contains($0.path) }) {
            return false
        }
        let files = Dictionary(LibraryItem.items(listing).map { ($0.url, $0) }) { first, _ in first }
        guard files.values.allSatisfy({ !isSettling($0.modified, at: now) }) else { return false }
        var found = 0
        for row in rows {
            guard !row.isSettling, let file = files[row.url], isSameFile(file, as: row) else { return false }
            if row.version == nil {
                found += 1
            } else if !file.hasSidecar {
                return false
            }
        }
        return found == files.count
    }

    /// Whether a file as listed again is as its row has it.
    private nonisolated static func isSameFile(_ file: LibraryItem, as row: LibraryItem) -> Bool {
        file.size == row.size && file.modified == row.modified && file.hasSidecar == row.hasSidecar
            && file.sidecarModified == row.sidecarModified
    }

    private func observeMounts() {
        guard watching.mountObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            watching.mountObservers
                .append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.volumesChanged()
                        // A volume's Trash came or went with it, which its events don't say.
                        self?.service?.checkTrash()
                    }
                })
        }
    }

    /// A volume came or went: roots are found or lost, and the open folder follows its root.
    func volumesChanged() {
        recheckRoots { [weak self] appeared in
            guard let self else { return }
            takeInNestedRoots()
            watchRoots()
            guard let open = openFolder, let root = root(containing: open) else { return }
            if missing.contains(root.id) {
                guard !isOpenFolderUnavailable else { return }
                closeLibraryList()
                isOpenFolderUnavailable = true
                listedDirectories = []
                replace(with: [])
            } else if isOpenFolderUnavailable || appeared.contains(where: { $0.id == root.id }) {
                self.open(open) { [weak self] found in self?.onReopened?(found) }
            }
        }
    }

    // MARK: - Changes

    /// Directories FSEvents (or polling) reported changed.
    func changed(_ directories: some Sequence<String>) {
        let directories = Set(directories)
        followTree(directories)
        for directory in directories where shows(directory) {
            relist(directory)
        }
    }

    /// `directories`' rows in the folder tree, and the roots among them, looked at again.
    private func followTree(_ directories: Set<String>) {
        for directory in directories {
            if tree[directory] != nil {
                listTree(URL(fileURLWithPath: directory, isDirectory: true))
            }
            if roots.contains(where: { $0.path == directory }) {
                volumesChanged()
            }
        }
    }

    /// Whether photos in `directory` are shown, or would be once listed (a new subfolder).
    func shows(_ directory: String) -> Bool {
        guard let open = openFolder?.path else { return false }
        return directory == open || includesSubfolders && directory.hasPrefix(open + "/")
    }

    private func relist(_ directory: String) {
        guard !isShownFromLibrary else { return }
        let generation = generation
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        scheduler.submit(.onScreen, key: keyPrefix + "relist:\(generation):\(directory)") {
            let listing = try? FolderScanner.list(url)
            Task { @MainActor [weak self] in
                guard let self, self.generation == generation else { return }
                merge(listing, at: directory)
            }
        }
    }

    /// Diffs a directory's new listing into the photos (nil: it's gone, with everything beneath). A caller merging
    /// several looks for stacks once itself (`findingStacks: false`).
    func merge(_ listing: FolderListing?, at directory: String, findingStacks: Bool = true) {
        guard !isShownFromLibrary else { return }
        guard onDisk?.isChanging != false else {
            return changingAll { merge(listing, at: directory, findingStacks: findingStacks) }
        }
        let now = clock()
        var incoming: [URL: LibraryItem] = [:]
        for var item in listing.map(LibraryItem.items) ?? [] {
            item.isSettling = Self.isSettling(item.modified, at: now)
            incoming[item.url] = item
        }
        var removed = IndexSet()
        var updated: [PhotoAddress] = []
        let files = incoming
        for (index, item) in items.enumerated() {
            if item.folderPath == directory {
                // A version's row (LIB-48), which a listing never has, goes with its file or its file's sidecar, and
                // has its file's fields.
                let listed = item.version == nil ? incoming.removeValue(forKey: item.url)
                    : files[item.url].flatMap { $0.hasSidecar ? $0 : nil }
                guard var new = listed else {
                    removed.insert(index)
                    continue
                }
                guard new.isSettling != item.isSettling || !Self.isSameFile(new, as: item) else { continue }
                new.version = item.version
                new.versionName = item.versionName
                new.hasEdits = item.hasEdits
                new.metadata = item.metadata
                items[index] = new
                updated.append(item.address)
            } else if listing == nil, item.folderPath.hasPrefix(directory + "/") {
                removed.insert(index)
            }
        }
        let inserting = incoming.values.sorted(by: LibraryItem.walkPrecedes)
        if !removed.isEmpty || !inserting.isEmpty || !updated.isEmpty {
            apply(removed: removed, inserting: inserting, updated: updated)
        }
        if let listing {
            listedDirectories.insert(directory)
            if includesSubfolders {
                for subfolder in listing.subfolders where !listedDirectories.contains(subfolder.path) {
                    walkIn(subfolder)
                }
            }
            // Unchanged photos too: one that arrived while the directory already waited was listed
            // again when that wait ended, maybe before its own date was old enough.
            if items.contains(where: { $0.folderPath == directory && $0.isSettling }) {
                settle(directory)
            }
        } else {
            listedDirectories = listedDirectories.filter { $0 != directory && !$0.hasPrefix(directory + "/") }
        }
        if findingStacks {
            refreshStacks()
        }
    }

    /// Publishes photos removed (by their indexes now), inserted in order, each after those it doesn't precede (a
    /// version after its file's own row and the versions before it), and changed in place (already in `items`).
    /// `probing` reads the badges of those with a sidecar. A photo inserted takes its ID in the index from `ids` while
    /// every photo shown has theirs, else one given here.
    func apply(
        removed: IndexSet, inserting: [LibraryItem], updated: [PhotoAddress], probing: Bool = true,
        ids: [PhotoAddress: Int64] = [:],
    ) {
        if !removed.isEmpty {
            items = LibraryItems(items.enumerated().filter { !removed.contains($0.offset) }.map(\.element))
            photoIDs = ContiguousArray(photoIDs.enumerated().filter { !removed.contains($0.offset) }.map(\.element))
        }
        for item in inserting {
            var low = 0
            var high = items.count
            while low < high {
                let middle = (low + high) / 2
                if !LibraryItem.walkPrecedes(item, items[middle]) {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            items.insert(item, at: low)
            if fromLibrary.indexIDs, let id = ids[item.address] {
                photoIDs.insert(id, at: low)
                noteIndexID(id)
            } else {
                fromLibrary.indexIDs = false
                photoIDs.insert(newPhotoIDs(1).lowerBound, at: low)
            }
        }
        if !removed.isEmpty || !inserting.isEmpty {
            let files = items.enumerated().filter { $0.element.version == nil }
            positions = Dictionary(files.map { ($1.url, $0) }) { first, _ in first }
            versionPositions = Self.versionPositions(of: items)
            photosMoved()
        }
        let inserted = IndexSet(inserting.compactMap { place(of: $0.address) })
        let changed = IndexSet(updated.compactMap(place(of:)))
        publish(LibraryDiff(removed: removed, inserted: inserted, updated: changed))
        for row in inserted.union(changed) where probing && items[row].needsSummary {
            probeSidecars(in: row ..< row + 1, generation: generation)
        }
    }

    /// A subfolder that appeared under the open subtree: walked, and merged in in order.
    private func walkIn(_ folder: URL) {
        let generation = generation
        listedDirectories.insert(folder.path)
        watching.walks += 1
        Task {
            defer { watching.walks -= 1 }
            for await listing in FolderScanner.walk(folder, scheduler: scheduler) {
                guard self.generation == generation else { return }
                merge(listing, at: listing.folder.path)
            }
        }
    }

    /// Lists `directory` again once files still being written have had time to settle.
    private func settle(_ directory: String) {
        guard watching.settling.insert(directory).inserted else { return }
        let generation = generation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.settleDelay))
            guard let self else { return }
            watching.settling.remove(directory)
            guard self.generation == generation else { return }
            relist(directory)
        }
    }

    // MARK: - Focus stacks

    /// Looks for focus stacks in each shown directory on the background lane, one directory at a
    /// time (detection decodes thumbnails, and warming shares the lane), reusing what was found
    /// while a directory's listing is unchanged. Versions (LIB-48) are never frames of one.
    func refreshStacks() {
        let generation = generation
        let snapshot = allListed
        let cached = stackCache.mapValues(\.signature)
        scheduler.submit(.background, key: keyPrefix + "stacks:\(generation)") {
            var groups: [String: [LibraryItem]] = [:]
            for item in snapshot where item.version == nil {
                groups[item.folderPath, default: []].append(item)
            }
            var stale: [(directory: String, signature: Int, urls: [URL])] = []
            for (directory, photos) in groups {
                var hasher = Hasher()
                for photo in photos {
                    hasher.combine(photo.url)
                    hasher.combine(photo.size)
                    hasher.combine(photo.modified)
                }
                let signature = hasher.finalize()
                if cached[directory] != signature {
                    stale.append((directory, signature, photos.map(\.url)))
                }
            }
            let shown = groups.keys.sorted(by: FileOrder.precedes)
            Task { @MainActor [weak self] in
                guard let self, self.generation == generation else { return }
                detectStacks(
                    stale.sorted { FileOrder.precedes($0.directory, $1.directory) },
                    shown: shown,
                    generation: generation,
                )
            }
        }
    }

    private func detectStacks(
        _ remaining: [(directory: String, signature: Int, urls: [URL])], shown: [String], generation: Int,
    ) {
        onStacks?(shown.flatMap { stackCache[$0]?.suggestions ?? [] })
        guard let next = remaining.first else { return }
        let files = files
        scheduler.submit(.background, key: keyPrefix + "stacks:\(generation):\(next.directory)") {
            let found = StackDetector.suggestions(in: next.urls, reading: files, concurrently: false)
            Task { @MainActor [weak self] in
                guard let self, self.generation == generation else { return }
                stackCache[next.directory] = (next.signature, found)
                detectStacks(Array(remaining.dropFirst()), shown: shown, generation: generation)
            }
        }
    }
}
