import Foundation
import RedlampDocument
import RedlampEngineAPI
import RedlampLibrary
import Testing
@testable import RedlampUI

/// A folder in iCloud Drive sorted and filtered without the library's index (#570).
@MainActor
struct DiskFilterTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "disk-\(UUID().uuidString)")

    private func photo(_ name: String) -> URL {
        folder.appending(path: name, directoryHint: .notDirectory)
    }

    private func write(_ name: String, bytes: Int = 1, _ metadata: PhotoMetadata? = nil) throws {
        let url = photo(name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
        )
        try Data(count: bytes).write(to: url)
        if let metadata {
            try SidecarStore().save(Sidecar(recipe: EditRecipe(), metadata: metadata), for: url)
        }
    }

    private func eventually(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition())
    }

    private func filter(_ text: String? = nil, _ sort: LibrarySort = LibrarySort()) throws -> LibraryListFilter {
        try LibraryListFilter(query: text.map { try LibraryQuery(parsing: $0) }, sort: sort)
    }

    /// Four photos: A with 2 stars, B picked with 5, C with none, and D picked with 2, in D's own subfolder.
    private func openFour() async throws -> FolderLibrary {
        try write("A.ARW", bytes: 40, PhotoMetadata(rating: 2))
        try write("B.ARW", bytes: 10, PhotoMetadata(rating: 5, flag: .pick))
        try write("C.ARW", bytes: 30)
        try write("Sub/AA.ARW", bytes: 20, PhotoMetadata(rating: 2, flag: .pick))
        let library = FolderLibrary()
        library.open(folder)
        try await eventually { library.items.filter { $0.metadata.rating > 0 }.count == 3 && !library.isListing }
        return library
    }

    private func names(_ library: FolderLibrary) -> [String] {
        library.items.map(\.name)
    }

    /// Every table agrees with the photos shown.
    private func check(_ library: FolderLibrary, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(library.count == library.items.count, sourceLocation: sourceLocation)
        #expect(library.photoIDs.count == library.items.count, sourceLocation: sourceLocation)
        #expect(Set(library.photoIDs).count == library.photoIDs.count, sourceLocation: sourceLocation)
        for (row, item) in library.items.enumerated() {
            #expect(library.place(of: item.address) == row, sourceLocation: sourceLocation)
        }
    }

    @Test func `a folder sorts by name, stars, date and size, either way round`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try await openFour()
        #expect(names(library) == ["A.ARW", "B.ARW", "C.ARW", "AA.ARW"])
        try library.setDiskFilter(filter(nil, LibrarySort(.name)))
        #expect(names(library) == ["A.ARW", "AA.ARW", "B.ARW", "C.ARW"])
        check(library)
        try library.setDiskFilter(filter(nil, LibrarySort(.rating)))
        #expect(names(library) == ["C.ARW", "A.ARW", "AA.ARW", "B.ARW"])
        try library.setDiskFilter(filter(nil, LibrarySort(.rating, ascending: false)))
        #expect(names(library) == ["B.ARW", "AA.ARW", "A.ARW", "C.ARW"])
        try library.setDiskFilter(filter(nil, LibrarySort(.size)))
        #expect(names(library) == ["B.ARW", "AA.ARW", "C.ARW", "A.ARW"])
        try library.setDiskFilter(filter(nil, LibrarySort(.folder, ascending: false)))
        #expect(names(library) == ["AA.ARW", "C.ARW", "B.ARW", "A.ARW"])
        check(library)
        library.setDiskFilter(LibraryListFilter())
        #expect(names(library) == ["A.ARW", "B.ARW", "C.ARW", "AA.ARW"])
        #expect(!library.isFiltered)
        check(library)
    }

    @Test func `a filter hides photos and brings them back row by row, each keeping its ID`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try await openFour()
        let ids = library.photoIDs
        var diffs: [LibraryDiff] = []
        let observation = library.observe { diffs.append($0) }
        defer { observation.invalidate() }
        try library.setDiskFilter(filter("flag:pick"))
        #expect(names(library) == ["B.ARW", "AA.ARW"] && library.isFiltered)
        #expect(Array(library.photoIDs) == [ids[1], ids[3]])
        #expect(diffs == [LibraryDiff(removed: [0, 2])])
        check(library)
        library.setDiskFilter(LibraryListFilter())
        #expect(library.photoIDs == ids)
        #expect(diffs.last == LibraryDiff(inserted: [0, 2]))
        check(library)
    }

    @Test func `a photo rated out of the filter leaves it, and one rated into it comes back`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try await openFour()
        try library.setDiskFilter(filter("rating>=2"))
        #expect(names(library) == ["A.ARW", "B.ARW", "AA.ARW"])
        library.updateMetadata([0]) { _, metadata in metadata.rating = 1 }
        #expect(names(library) == ["A.ARW", "B.ARW", "AA.ARW"], "rows stay put until the change is over")
        try await eventually { names(library) == ["B.ARW", "AA.ARW"] }
        check(library)
        library.update(photo("C.ARW")) { $0.metadata.rating = 3 }
        try await eventually { names(library) == ["B.ARW", "C.ARW", "AA.ARW"] }
        check(library)
        library.setDiskFilter(LibraryListFilter())
        #expect(library.items.map(\.metadata.rating) == [1, 5, 3, 2])
    }

    @Test func `files that come and go are followed while the folder is filtered and sorted`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try await openFour()
        try library.setDiskFilter(filter("rating>=2", LibrarySort(.rating, ascending: false)))
        #expect(names(library) == ["B.ARW", "AA.ARW", "A.ARW"])
        try FileManager.default.removeItem(at: photo("B.ARW"))
        try write("Z.ARW", PhotoMetadata(rating: 4))
        library.changed([folder.path])
        try await eventually { names(library) == ["Z.ARW", "AA.ARW", "A.ARW"] }
        check(library)
        library.setDiskFilter(LibraryListFilter())
        #expect(names(library) == ["A.ARW", "C.ARW", "Z.ARW", "AA.ARW"])
        check(library)
    }

    @Test func `versions are filtered by their own badges, and stay their file's`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try await openFour()
        try library.setDiskFilter(filter("rating:5"))
        let version = VersionSummary(
            id: UUID(), name: "Mono", created: Date(), hasEdits: true, metadata: PhotoMetadata(rating: 5),
        )
        library.showVersions([version], of: photo("A.ARW"))
        #expect(names(library) == ["A.ARW", "B.ARW"])
        #expect(library.items[0].version == version.id)
        #expect(library.versionRows(of: photo("A.ARW")) == [0])
        check(library)
        library.setDiskFilter(LibraryListFilter())
        #expect(library.items.map(\.version) == [nil, version.id, nil, nil, nil])
        check(library)
    }

    @Test func `photos renamed and moved away are followed in the photos hidden too`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try await openFour()
        try library.setDiskFilter(filter("rating>=2", LibrarySort(.name)))
        #expect(names(library) == ["A.ARW", "AA.ARW", "B.ARW"])
        let id = library.photoID(of: photo("A.ARW"))
        await library.show(LibraryMoves(moves: [
            LibraryMoves.Move(from: photo("A.ARW"), to: photo("Y.ARW")),
            LibraryMoves.Move(from: photo("C.ARW"), to: photo("X.ARW")),
            LibraryMoves.Move(from: photo("B.ARW"), to: nil),
        ]))
        #expect(names(library) == ["AA.ARW", "Y.ARW"])
        #expect(library.photoID(of: photo("Y.ARW")) == id)
        check(library)
        library.setDiskFilter(LibraryListFilter())
        #expect(names(library) == ["X.ARW", "Y.ARW", "AA.ARW"])
        check(library)
    }

    @Test func `what the folder can't be asked for is left out of the filter and the sort`() throws {
        let asked = try filter("flag:pick iso>=800", LibrarySort(.captured))
        #expect(!asked.canFilterOnDisk && !asked.canSortOnDisk && asked.onDisk.isEmpty)
        let stars = try filter("rating:5", LibrarySort(.edited))
        #expect(stars.onDisk == LibraryListFilter(query: stars.query))
    }
}
