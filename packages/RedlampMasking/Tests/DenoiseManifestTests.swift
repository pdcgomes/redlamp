import Foundation
import Testing
@testable import RedlampMasking

/// The block of a manifest that says how AI Denoise runs a model (DN-08).
struct DenoiseManifestTests {
    /// A raw-to-raw Bayer model, laid out as AutoShade's is.
    static func manifest(version: Int = 1) throws -> ModelManifest {
        let json = """
        {"id":"test-denoise","version":\(version),"name":"Test","purpose":"Tests","provider":"test",
         "assetPack":"models.test-denoise.v\(version)","source":"https://example.com/",
         "computeUnits":"cpuAndNeuralEngine","cleared":true,"evaluationOnly":false,"files":[],
         "licenses":{"code":"MIT","weights":"MIT","data":[]},
         "denoise":{
          "shape":"rawToRaw","cfas":["bayer"],"input":"bayerPlanes",
          "values":{"balanced":true,"scale":1,"offset":0},
          "noise":{"form":"stabilised","sigmaChannel":1},
          "tiles":{"sizes":[512],"overlap":32,"feather":"linear"},
          "precision":[
           {"tileSize":512,"computeUnits":"cpuAndNeuralEngine","agreement":[
            {"noise":0.01,"decibels":69},{"noise":0.03,"decibels":68},{"noise":0.1,"decibels":67}]},
           {"tileSize":512,"computeUnits":"cpuAndGPU","agreement":[
            {"noise":0.01,"decibels":83},{"noise":0.03,"decibels":81},{"noise":0.1,"decibels":79}]}],
          "computeUnitsByChip":{"Apple M1":"cpuAndGPU","Apple M1 Ultra":"cpuAndNeuralEngine"},
          "leftover":[{"noise":0.01,"luminance":0.4,"color":0.2},{"noise":0.03,"luminance":0.2,"color":0.1}]}}
        """
        return try JSONDecoder().decode(ModelManifest.self, from: Data(json.utf8))
    }

    /// The problems of the test's model after `change`.
    private func problems(_ change: (inout ModelManifest.Denoise) -> Void) throws -> [String] {
        var manifest = try Self.manifest()
        change(&manifest.denoise!)
        return manifest.denoiseProblems
    }

    @Test func `a manifest's block is read and written back, and has no problems`() throws {
        let manifest = try Self.manifest()
        #expect(manifest.denoise?.shape == .rawToRaw && manifest.denoise?.noise.sigmaChannel == 1)
        #expect(manifest.denoiseProblems.isEmpty)
        #expect(try JSONDecoder().decode(ModelManifest.self, from: JSONEncoder().encode(manifest)) == manifest)
    }

    @Test func `every bundled manifest that has one is sound`() {
        for manifest in ModelCatalog.all {
            #expect(manifest.denoiseProblems.isEmpty, "\(manifest.id): \(manifest.denoiseProblems)")
        }
    }

    @Test func `the leftover lies between the levels measured, and stays at the nearest beyond them`() throws {
        let denoise = try #require(Self.manifest().denoise)
        let middle = try #require(denoise.leftover(at: 0.02))
        #expect(abs(middle.luminance - 0.3) < 1e-9 && abs(middle.color - 0.15) < 1e-9)
        #expect(denoise.leftover(at: 0.001)?.luminance == 0.4 && denoise.leftover(at: 0.01)?.luminance == 0.4)
        #expect(denoise.leftover(at: 0.5)?.luminance == 0.2 && denoise.leftover(at: 0.5)?.color == 0.1)
    }

    @Test func `a chip runs it on the unit named for it, else on the manifest's`() throws {
        let manifest = try Self.manifest()
        #expect(manifest.denoiseComputeUnits(chip: "Apple M1") == .cpuAndGPU)
        #expect(manifest.denoiseComputeUnits(chip: "Apple M1 Pro") == .cpuAndGPU)
        #expect(manifest.denoiseComputeUnits(chip: "Apple M1 Ultra") == .cpuAndNeuralEngine)
        #expect(manifest.denoiseComputeUnits(chip: "Apple M10") == .cpuAndNeuralEngine)
        #expect(try #require(ModelCatalog.manifest("sam2.1-tiny")).denoiseComputeUnits(chip: "Apple M1") == nil)
    }

    @Test func `it runs only at the sizes checked on the unit`() throws {
        var denoise = try #require(Self.manifest().denoise)
        denoise.tiles.sizes = [512, 768]
        denoise.precision.append(.init(tileSize: 768, computeUnits: .cpuAndGPU, agreement: []))
        #expect(denoise.tileSizes(on: .cpuAndGPU) == [512, 768])
        #expect(denoise.tileSizes(on: .cpuAndNeuralEngine) == [512])
    }

    @Test func `a block that doesn't hold together says why`() throws {
        #expect(try problems { $0.shape = .rgb }.count == 1)
        #expect(try problems { $0.cfas = [.bayer, .xTrans] }.contains { $0.hasPrefix("bayerPlanes") })
        #expect(try problems { $0.tiles.sizes.append(768) } == ["A tile of 768 wasn't checked"])
        #expect(try problems { $0.tiles.overlap = 256 } == ["A tile of 512 is all overlap"])
        #expect(try problems { $0.precision.removeFirst() }
            == ["It wasn't checked on cpuAndNeuralEngine, which it uses"])
        #expect(try problems { $0.precision[0].agreement.removeLast() }.count == 1)
        #expect(try problems { $0.leftover.reverse() } == ["Its leftover isn't at rising noise levels"])
        #expect(try problems { $0.leftover[0].color = 1.2 } == ["Its leftover isn't a share from 0 to 1"])
        #expect(try problems { $0.noise.form = .sigmaMap }.count == 1)
        var everywhere = try Self.manifest()
        everywhere.computeUnits = "all"
        #expect(everywhere.denoiseProblems == ["all isn't one compute unit"])
    }

    @Test func `tiles over an X-Trans mosaic all start at the same place in its pattern`() throws {
        func full(_ size: Int, _ overlap: Int) throws -> [String] {
            try problems {
                $0.input = .cfaPlanes
                $0.cfas = [.bayer, .xTrans]
                $0.tiles = .init(sizes: [size], overlap: overlap, feather: .raisedCosine)
                for index in $0.precision.indices {
                    $0.precision[index].tileSize = size
                }
            }
        }
        #expect(try full(512, 32).isEmpty)
        #expect(try full(512, 48).count == 1)
    }

    @Test func `the newest version of a model comes first, and an older one is found by its number`() throws {
        let sorted = try [Self.manifest(version: 1), Self.manifest(version: 3), Self.manifest(version: 2)]
            .sorted(by: ModelCatalog.inOrder)
        #expect(sorted.map(\.version) == [3, 2, 1])
        #expect(ModelCatalog.manifest("vitmatte-base", version: 2) == ModelCatalog.manifest("vitmatte-base"))
        #expect(ModelCatalog.manifest("vitmatte-base", version: 1) == nil)
    }
}
