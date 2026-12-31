import Foundation
import Testing
@testable import RedlampEngineAPI

/// AI Denoise as an edit keeps it (DN-08): a switch and two amounts in `values`, and the model it names.
struct AIDenoiseChoiceTests {
    static let model = AIDenoiseChoice(model: "redlamp-denoise", modelVersion: 1)

    @Test func `it's off by default, and an edit without it writes nothing of it`() throws {
        let recipe = EditRecipe()
        #expect(recipe[.aiDenoise] == 0 && recipe[.aiDenoiseLuminance] == 80 && recipe[.aiDenoiseColor] == 100)
        #expect(recipe.aiDenoise == nil && recipe.isPristine)
        let written = try #require(String(data: JSONEncoder().encode(recipe), encoding: .utf8))
        #expect(!written.contains("aiDenoise"))
    }

    @Test func `the edit keeps the model, writes it and reads it back, also once it's turned off`() throws {
        var recipe = EditRecipe()
        recipe[.aiDenoise] = 1
        recipe[.aiDenoiseLuminance] = 70
        recipe.aiDenoise = Self.model
        let read = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(read == recipe && read.aiDenoise == Self.model)
        recipe[.aiDenoise] = 0
        let off = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(off.aiDenoise == Self.model && !off.isPristine)
    }

    @Test func `what a newer Redlamp wrote in it is kept`() throws {
        let json = #"{"version":3,"processVersion":21,"values":{"detail.aiDenoise":1},"#
            + #""aiDenoise":{"model":"redlamp-denoise","modelVersion":2,"mode":"rawDetails"}}"#
        var recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        recipe.aiDenoise?.modelVersion = 3
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let field = try #require(object?["aiDenoise"] as? [String: Any])
        #expect(field["mode"] as? String == "rawDetails" && field["modelVersion"] as? Int == 3)
    }

    @Test func `Detail's switch turns it off, and changing its model turns Detail back on`() {
        var recipe = EditRecipe()
        recipe[.aiDenoise] = 1
        recipe.aiDenoise = Self.model
        recipe.setPanel(.detail, on: false)
        #expect(recipe.rendered[.aiDenoise] == 0 && recipe[.aiDenoise] == 1)
        recipe.aiDenoise = Self.model
        #expect(!recipe.isOn(.detail), "setting the same model isn't a change")
        recipe.aiDenoise = AIDenoiseChoice(model: "redlamp-denoise", modelVersion: 2)
        #expect(recipe.isOn(.detail))
    }

    @Test func `its model travels with its settings when they're copied, and not with noise reduction's`() throws {
        var source = EditRecipe()
        source[.aiDenoise] = 1
        source[.aiDenoiseColor] = 60
        source.aiDenoise = Self.model
        let item = try #require(SettingsGroup.allItems.first { $0.id == "detail.aiDenoise" })
        #expect(item.selectedByDefault && item.panel == .detail)
        let pasted = EditRecipe().pasting(source, SettingsSelection(items: [item.id]))
        #expect(pasted[.aiDenoise] == 1 && pasted[.aiDenoiseColor] == 60 && pasted.aiDenoise == Self.model)
        let noise = EditRecipe().pasting(source, SettingsSelection(items: ["detail.noise"]))
        #expect(noise[.aiDenoise] == 0 && noise.aiDenoise == nil)
        #expect(SettingsSelection.changes(from: EditRecipe(), to: source).items == [item.id])
    }
}
