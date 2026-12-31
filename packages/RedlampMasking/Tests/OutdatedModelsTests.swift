import Foundation
import Testing
@testable import RedlampMasking

struct OutdatedModelsTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "outdated-\(UUID().uuidString)")
    private var models: URL {
        base.appending(path: "Models")
    }

    private var compiled: URL {
        base.appending(path: "CompiledModels")
    }

    private func manifest(_ id: String, version: Int, denoises: Bool = false) throws -> ModelManifest {
        let json = """
        {"id":"\(id)","version":\(version),"name":"Test","purpose":"Tests","provider":"test",
         "assetPack":"models.\(id).v\(version)","source":"https://example.com/","computeUnits":"cpuAndGPU",
         "cleared":true,"evaluationOnly":false,"files":[],"licenses":{"code":"MIT","weights":"MIT","data":[]}}
        """
        var manifest = try JSONDecoder().decode(ModelManifest.self, from: Data(json.utf8))
        manifest.denoise = denoises ? try DenoiseManifestTests.manifest().denoise : nil
        return manifest
    }

    private func make(_ paths: [String], in root: URL, modified: Date = Date()) throws {
        for path in paths {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
    }

    private func contents(_ path: String) throws -> Set<String> {
        try Set(FileManager.default.contentsOfDirectory(atPath: base.appending(path: path).path))
    }

    @Test func `older versions of a catalogued model go; newer ones and unlisted models stay`() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try make(["depth/1", "depth/2", "depth/3", "retired/1"], in: models)
        let store = ModelStore(root: models)
        try await store.removeOutdated(catalog: [manifest("depth", version: 2)], compiled: compiled)
        #expect(try contents("Models/depth") == ["2", "3"])
        #expect(try contents("Models") == ["depth", "retired"])
    }

    /// An edit names the AI Denoise version that made its result, so the catalogue keeps listing it (DN-08).
    @Test func `an older version of a denoise model stays with its compile while the catalogue lists it`() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try make(["denoise/1", "denoise/2", "denoise/3", "depth/1", "depth/2"], in: models)
        try make(
            ["denoise-v1-D.mlmodelc", "denoise-v2-D.mlmodelc", "denoise-v3-D.mlmodelc", "depth-v1-D.mlmodelc"],
            in: compiled,
        )
        try await ModelStore(root: models).removeOutdated(catalog: [
            manifest("denoise", version: 3, denoises: true), manifest("denoise", version: 1, denoises: true),
            manifest("depth", version: 2),
        ], compiled: compiled)
        #expect(try contents("Models/denoise") == ["1", "3"])
        #expect(try contents("Models/depth") == ["2"])
        #expect(try contents("CompiledModels") == ["denoise-v1-D.mlmodelc", "denoise-v3-D.mlmodelc"])
    }

    @Test func `compiles of versions the catalogue doesn't list go`() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try make([
            "sam3-v1-Sam3ImageEncoder.mlmodelc", "sam3-v1-Sam3TextDecoder.mlmodelc",
            "sam3-landscape-v1-Sam3ImageEncoder.mlmodelc", "depth-v1-Depth.mlmodelc", "depth-v2-Depth.mlmodelc",
        ], in: compiled)
        let store = ModelStore(root: models)
        try await store.removeOutdated(
            catalog: [manifest("sam3", version: 1), manifest("depth", version: 2)], compiled: compiled,
        )
        #expect(try contents("CompiledModels") == [
            "sam3-v1-Sam3ImageEncoder.mlmodelc", "sam3-v1-Sam3TextDecoder.mlmodelc", "depth-v2-Depth.mlmodelc",
        ])
    }

    /// Version 2 of ViTMatte replaced version 1 (MSK-33), so a launch removes version 1's files
    /// and its compile.
    @Test func `ViTMatte's version 1 goes with its compile, now the catalogue lists version 2`() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(ModelCatalog.manifest("vitmatte-base")?.version == 2)
        try make(
            ["vitmatte-base/1/ViTMatteBaseW8.mlpackage", "vitmatte-base/2/ViTMatteBaseW8RelPos16.mlpackage"],
            in: models,
        )
        try make(
            ["vitmatte-base-v1-ViTMatteBaseW8.mlmodelc", "vitmatte-base-v2-ViTMatteBaseW8RelPos16.mlmodelc"],
            in: compiled,
        )
        await ModelStore(root: models).removeOutdated(catalog: ModelCatalog.all, compiled: compiled)
        #expect(try contents("Models/vitmatte-base") == ["2"])
        #expect(try contents("CompiledModels") == ["vitmatte-base-v2-ViTMatteBaseW8RelPos16.mlmodelc"])
    }

    @Test func `staging a download cut short left goes after a day`() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let now = Date()
        try make([".sam3-1-A"], in: models, modified: now.addingTimeInterval(-2 * ModelStore.leftoverAge))
        try make([".sam3-1-B"], in: models, modified: now.addingTimeInterval(-60))
        let store = ModelStore(root: models)
        await store.removeOutdated(catalog: [], compiled: compiled, now: now)
        #expect(try contents("Models") == [".sam3-1-B"])
    }
}
