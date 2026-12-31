import Foundation
import RedlampDocument
import Testing
@testable import RedlampLibrary

/// Queries answered from a photo's badges alone, for a folder the index doesn't have (#570).
struct BadgeQueryTests {
    private func finds(
        _ text: String, _ metadata: PhotoMetadata = PhotoMetadata(), edited: Bool = false, version: Bool = false,
    ) throws -> Bool {
        let query = try LibraryQuery(parsing: text)
        #expect(query.asksOnlyBadges, "\(text)")
        return query.finds(PhotoBadges(metadata: metadata, isEdited: edited, isVersion: version))
    }

    @Test func `flags, stars, labels, the quick collection, edits and versions are found from the badges`() throws {
        #expect(try finds("flag:pick", PhotoMetadata(flag: .pick)))
        #expect(try !finds("flag:pick", PhotoMetadata(flag: .reject)))
        #expect(try finds("flag:none"))
        #expect(try finds("rating>=3", PhotoMetadata(rating: 3)))
        #expect(try !finds("rating>3", PhotoMetadata(rating: 3)))
        #expect(try finds("rating:2..4", PhotoMetadata(rating: 4)))
        #expect(try finds("rating:0"))
        #expect(try finds("label:red,blue", PhotoMetadata(label: .blue)))
        #expect(try !finds("label:red,blue", PhotoMetadata(label: .green)))
        #expect(try finds("marked:yes", PhotoMetadata(mark: true)))
        #expect(try finds("edited:yes", edited: true))
        #expect(try finds("edited:no"))
        #expect(try finds("version:yes", version: true))
    }

    @Test func `a custom label is found by its name, and isn't the lack of a label`() throws {
        let urgent = PhotoMetadata(customLabel: "Urgent")
        #expect(try finds("label:urgent", urgent))
        #expect(try !finds("label:none", urgent))
        #expect(try finds("label:none"))
        #expect(try finds("label:approved", PhotoMetadata(label: .green)), "Bridge's name for green")
    }

    @Test func `terms are left out, joined and grouped`() throws {
        let photo = PhotoMetadata(rating: 4, flag: .pick)
        #expect(try finds("flag:pick rating>=4", photo))
        #expect(try !finds("flag:pick rating:5", photo))
        #expect(try finds("flag:reject OR rating:4", photo))
        #expect(try !finds("-flag:pick", photo))
        #expect(try finds("flag!=reject", photo))
        #expect(try finds("(flag:reject OR flag:pick) -edited:yes", photo))
    }

    @Test func `text, and what only the index has, can't be answered from the badges`() throws {
        for text in ["lisbon", "kw:beach", "iso>=800", "camera:fuji", "flag:pick lisbon", "rating:5 OR type:raw"] {
            #expect(try !LibraryQuery(parsing: text).asksOnlyBadges, "\(text)")
        }
    }
}
