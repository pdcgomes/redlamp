import Foundation
import RedlampDocument
import Testing
@testable import RedlampUI

/// The filmstrip following the disk: files added, removed, renamed and rewritten in a temporary
/// tree arrive as row changes, never a reload.
@MainActor
struct FolderWatchTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "watch-\(UUID().uuidString)")

    private func write(_ path: String, bytes: Int = 1, age: TimeInterval = 60) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path,
        )
    }

    private func eventually(_ seconds: Double = 5, _ condition: () -> Bool) async throws {
        for _ in 0 ..< Int(seconds * 200) where !condition() {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func open(_ folder: String, subfolders: Bool = false) async throws -> (EditorModel, Diffs) {
        let model = EditorModel(engine: StubEngine())
        let diffs = Diffs()
        diffs.observation = model.library.observe { diffs.all.append($0) }
        if subfolders {
            model.setIncludesSubfolders(true)
        }
        model.open([root.appending(path: folder)])
        try await eventually { model.selection != nil }
        // FSEvents reports changes from when the stream starts.
        try await Task.sleep(for: .milliseconds(300))
        diffs.all = []
        return (model, diffs)
    }

    @MainActor
    final class Diffs {
        var all: [LibraryDiff] = []
        var observation: LibraryObservation?
    }

    @Test func `added, removed and renamed photos change rows, and the selection survives`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("Trip/A.ARW")
        try write("Trip/C.ARW")
        try write("Trip/E.ARW")
        let (model, diffs) = try await open("Trip")
        model.selectNext()
        #expect(model.selection?.lastPathComponent == "C.ARW")

        try write("Trip/B.ARW")
        try await eventually { model.items.count == 4 }
        #expect(model.items.map(\.name) == ["A.ARW", "B.ARW", "C.ARW", "E.ARW"])
        let reloaded = diffs.all.contains { $0.reset }
        #expect(!reloaded, "rows changed, the strip didn't reload")
        #expect(model.selection?.lastPathComponent == "C.ARW")

        try FileManager.default.moveItem(at: root.appending(path: "Trip/E.ARW"), to: root.appending(path: "Trip/D.ARW"))
        try await eventually { model.items.map(\.name) == ["A.ARW", "B.ARW", "C.ARW", "D.ARW"] }
        #expect(model.items.map(\.name) == ["A.ARW", "B.ARW", "C.ARW", "D.ARW"])

        try FileManager.default.removeItem(at: root.appending(path: "Trip/C.ARW"))
        try await eventually { model.items.count == 3 && model.selection?.lastPathComponent == "D.ARW" }
        #expect(model.selection?.lastPathComponent == "D.ARW", "its neighbour took its place")
    }

    @Test func `a rewritten photo updates its row, and a copy in progress waits to settle`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("Trip/A.ARW")
        let (model, diffs) = try await open("Trip")

        try write("Trip/A.ARW", bytes: 50, age: 30)
        try await eventually { model.items.first?.size == 50 }
        let rewrote = diffs.all.contains { $0.updated == [0] }
        #expect(rewrote)

        try write("Trip/B.ARW", bytes: 10, age: 0)
        try await eventually { model.items.count == 2 }
        #expect(model.items.last?.isSettling == true)
        try await eventually(6) { model.items.last?.isSettling == false }
        #expect(model.items.last?.isSettling == false, "settled once its date was older than the delay")
    }

    @Test func `a photo copied in while another settles settles too`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("Trip/A.ARW")
        let (model, _) = try await open("Trip")

        try write("Trip/B.ARW", age: 0)
        try await eventually { model.items.count == 2 }
        // The folder now waits for B; C arrives during the wait, and is younger than B when it ends.
        try write("Trip/C.ARW", age: 0)
        try await eventually { model.items.count == 3 }
        try await eventually(10) { !model.items.contains(where: \.isSettling) }
        #expect(model.items.filter(\.isSettling).map(\.name) == [])
    }

    @Test func `a photo dated ahead of the clock isn't taken for one still being written`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        #expect(FolderLibrary.isSettling(now.addingTimeInterval(-1), at: now))
        #expect(!FolderLibrary.isSettling(now.addingTimeInterval(-FolderLibrary.settleDelay), at: now))
        #expect(!FolderLibrary.isSettling(now.addingTimeInterval(3600), at: now), "a share's clock ahead of this Mac's")

        try write("Trip/A.ARW")
        let (model, _) = try await open("Trip")
        // Dated before it's moved in: a listing between writing it and dating it finds a file just written.
        try write("B.ARW", bytes: 10, age: -3600)
        try FileManager.default.moveItem(at: root.appending(path: "B.ARW"), to: root.appending(path: "Trip/B.ARW"))
        try await eventually { model.items.count == 2 }
        #expect(model.items.map(\.name) == ["A.ARW", "B.ARW"])
        #expect(model.items.last?.isSettling == false, "its thumbnail doesn't wait an hour")
    }

    @Test func `with subfolders, a new subfolder's photos arrive in order`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("Trip/a.ARW")
        try write("Trip/Day 3/c.ARW")
        let (model, _) = try await open("Trip", subfolders: true)
        try await eventually { model.items.count == 2 }

        try write("Trip/Day 2/b.ARW")
        try await eventually { model.items.count == 3 }
        #expect(model.items.map(\.name) == ["a.ARW", "b.ARW", "c.ARW"])

        try FileManager.default.removeItem(at: root.appending(path: "Trip/Day 3"))
        try await eventually { model.items.count == 2 }
        #expect(model.items.map(\.name) == ["a.ARW", "b.ARW"])
    }

    /// A share's folders are all listed again at each poll, and merging each walked every photo shown (#572).
    @Test func `a poll merges only the folders that changed`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        for day in 1 ... 5 {
            try write("Trip/Day \(day)/a.ARW")
        }
        let (model, diffs) = try await open("Trip", subfolders: true)
        let library = model.library
        try await eventually { model.items.count == 5 && !library.isListing }
        diffs.all = []
        let revision = library.revision

        await library.pollDirectories(library.listedDirectories)
        #expect(diffs.all.isEmpty && library.revision == revision, "nothing changed")
        #expect(!library.watching.isPolling)

        // Listed as a poll would find it, whether or not FSEvents has said so first.
        try write("Trip/Day 3/b.ARW")
        try write("Trip/Day 6/a.ARW")
        await library.pollDirectories(library.listedDirectories)
        try await eventually { model.items.count == 7 }
        #expect(model.items.map { $0.folderPath.suffix(1) + $0.name.prefix(1) }
            == ["1a", "2a", "3a", "3b", "4a", "5a", "6a"])
    }

    @Test func `a listing matches the photos shown until a file, sidecar or subfolder differs`() {
        let folder = URL(fileURLWithPath: "/share/Trip")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func entry(_ name: String, size: Int = 1, age: TimeInterval = 60, sidecar: Bool = false) -> PhotoEntry {
            PhotoEntry(
                url: folder.appending(path: name), size: size, modified: now.addingTimeInterval(-age),
                hasSidecar: sidecar,
            )
        }
        func listing(_ photos: [PhotoEntry], subfolders: [String] = []) -> FolderListing {
            FolderListing(folder: folder, photos: photos, subfolders: subfolders.map { folder.appending(path: $0) })
        }
        let shown = [entry("A.ARW"), entry("B.ARW")]
        let rows = LibraryItem.items(listing(shown))
        func matches(_ listing: FolderListing, listed: Set<String>? = nil) -> Bool {
            FolderLibrary.matches(listing, rows: rows, listed: listed, at: now)
        }
        #expect(matches(listing(shown)))
        #expect(!matches(listing([shown[0]])), "one gone")
        #expect(!matches(listing(shown + [entry("C.ARW")])), "one added")
        #expect(!matches(listing([shown[0], entry("B.ARW", size: 2)])), "one rewritten")
        #expect(!matches(listing([shown[0], entry("B.ARW", sidecar: true)])), "a sidecar written")
        #expect(!matches(listing([shown[0], entry("B.ARW", age: 1)])), "one still being written")
        #expect(matches(listing(shown, subfolders: ["Day 1"])), "subfolders aren't shown")
        #expect(matches(listing(shown, subfolders: ["Day 1"]), listed: ["/share/Trip/Day 1"]))
        #expect(!matches(listing(shown, subfolders: ["Day 1"]), listed: []), "a new subfolder")
    }

    @Test func `the folder tree's counts follow the disk`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("Trip/a.ARW")
        let (model, _) = try await open("Trip")
        let trip = root.appending(path: "Trip")
        model.library.listTree(trip)
        try await eventually { model.library.node(for: trip)?.count == 1 }
        try write("Trip/b.ARW")
        try await eventually { model.library.node(for: trip)?.count == 2 }
        #expect(model.library.node(for: trip)?.count == 2)
    }
}
