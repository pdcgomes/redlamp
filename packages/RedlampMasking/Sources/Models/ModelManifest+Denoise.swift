import Foundation

public extension ModelManifest {
    /// How AI Denoise runs a model (DN-08): what goes in, what comes out and where it was checked.
    /// A version covers its weights and all of this, so a change to either is a new version, and an
    /// edit that names a version always renders the same.
    struct Denoise: Codable, Sendable, Hashable {
        /// What the network takes and returns, which decides where its output joins the pipeline.
        public enum Shape: String, Codable, Sendable {
            /// A mosaic to a denoised mosaic, which Redlamp's demosaic takes.
            case rawToRaw
            /// A mosaic to camera RGB at full resolution, in place of the demosaic.
            case joint
            /// The demosaic's camera RGB to camera RGB.
            case rgb
        }

        public enum CFA: String, Codable, Sendable {
            case bayer, xTrans

            /// Photosites after which the pattern repeats, in both directions.
            public var period: Int {
                switch self {
                case .bayer: 2
                case .xTrans: 6
                }
            }
        }

        public enum Input: String, Codable, Sendable {
            /// R, G1, G2 and B at half resolution.
            case bayerPlanes
            /// Each photosite in its colour's plane, and the three planes' masks, at full resolution.
            case cfaPlanes
            /// Level 0 of the photo's pyramid.
            case cameraRGB

            /// Photosites along one side of an input sample.
            public var photosites: Int {
                self == .bayerPlanes ? 2 : 1
            }
        }

        /// The values the network takes: 0 at black and 1 at white, then `value * scale + offset`.
        public struct Values: Codable, Sendable, Hashable {
            /// White balanced as shot, as the demosaic takes them.
            public var balanced: Bool
            public var scale: Double
            public var offset: Double
        }

        /// How the network is told the photo's noise.
        public struct Noise: Codable, Sendable, Hashable {
            public enum Form: String, Codable, Sendable {
                /// The values are transformed so their noise is 1 everywhere.
                case stabilised
                /// A channel of each sample's predicted standard deviation.
                case sigmaMap
                /// The noise model's two parameters per colour, as constant channels.
                case parameters
            }

            public var form: Form
            /// A constant channel that goes with stabilised values, for a network that also takes sigma.
            public var sigmaChannel: Double?
        }

        public struct Tiles: Codable, Sendable, Hashable {
            public enum Feather: String, Codable, Sendable {
                case linear, raisedCosine
            }

            /// A tile's side, in input samples: the sizes the model was converted at.
            public var sizes: [Int]
            /// How far neighbouring tiles overlap, in input samples.
            public var overlap: Int
            public var feather: Feather
        }

        public enum ComputeUnits: String, Codable, Sendable {
            case cpuAndGPU, cpuAndNeuralEngine
        }

        /// How well float16 agreed with float32 at one tile size on one compute unit.
        public struct PrecisionCheck: Codable, Sendable, Hashable {
            public struct Agreement: Codable, Sendable, Hashable {
                /// The noise level, as `Leftover.noise`.
                public var noise: Double
                public var decibels: Double
            }

            public var tileSize: Int
            public var computeUnits: ComputeUnits
            public var agreement: [Agreement]
        }

        /// The share of the photo's noise the network leaves, 0 to 1, at one noise level.
        public struct Leftover: Codable, Sendable, Hashable {
            /// The noise's standard deviation at 18% of white, in the demosaic's values.
            public var noise: Double
            public var luminance: Double
            public var color: Double
        }

        public var shape: Shape
        public var cfas: [CFA]
        public var input: Input
        public var values: Values
        public var noise: Noise
        public var tiles: Tiles
        /// Where the model was checked; it runs nowhere else.
        public var precision: [PrecisionCheck]
        /// Chips that run it on another unit than the manifest's `computeUnits`, by name: "Apple M1"
        /// covers "Apple M1 Ultra" too, unless that has an entry of its own.
        public var computeUnitsByChip: [String: ComputeUnits]?
        /// By noise level, rising.
        public var leftover: [Leftover]

        /// The leftover at a noise level: between two levels in proportion, and beyond them the nearest's.
        public func leftover(at noise: Double) -> Leftover? {
            guard let first = leftover.first, let last = leftover.last else { return nil }
            guard let upper = leftover.firstIndex(where: { $0.noise >= noise }) else {
                return Leftover(noise: noise, luminance: last.luminance, color: last.color)
            }
            guard upper > 0 else { return Leftover(noise: noise, luminance: first.luminance, color: first.color) }
            let (below, above) = (leftover[upper - 1], leftover[upper])
            let share = (noise - below.noise) / (above.noise - below.noise)
            return Leftover(
                noise: noise, luminance: below.luminance + (above.luminance - below.luminance) * share,
                color: below.color + (above.color - below.color) * share,
            )
        }

        /// The tile sizes it may run at on `units`.
        public func tileSizes(on units: ComputeUnits) -> [Int] {
            tiles.sizes.filter { size in precision.contains { $0.tileSize == size && $0.computeUnits == units } }
        }
    }

    /// The compute unit AI Denoise runs it on with `chip` ("Apple M1 Ultra"); nil for a model that isn't
    /// AI Denoise's.
    func denoiseComputeUnits(chip: String) -> Denoise.ComputeUnits? {
        guard let denoise else { return nil }
        let named = denoise.computeUnitsByChip?
            .filter { chip == $0.key || chip.hasPrefix($0.key + " ") }
            .max { $0.key.count < $1.key.count }
        return named?.value ?? Denoise.ComputeUnits(rawValue: computeUnits)
    }

    /// What is wrong with its `denoise` block, for the tests that check the bundled manifests: AI
    /// Denoise doesn't run a model with any.
    var denoiseProblems: [String] {
        guard let denoise else { return [] }
        var problems: [String] = []
        func require(_ holds: Bool, _ problem: @autoclosure () -> String) {
            if !holds {
                problems.append(problem())
            }
        }
        require(!denoise.cfas.isEmpty, "It names no CFA")
        require(
            (denoise.shape == .rgb) == (denoise.input == .cameraRGB),
            "An rgb model takes cameraRGB, and only an rgb model does",
        )
        require(
            denoise.input != .bayerPlanes || denoise.cfas == [.bayer], "bayerPlanes holds a Bayer mosaic only",
        )
        require(denoise.values.scale != 0, "Its values' scale is 0")
        require(
            denoise.noise.sigmaChannel == nil || denoise.noise.form == .stabilised,
            "A constant sigma channel goes with stabilised values only",
        )
        require(!denoise.tiles.sizes.isEmpty, "It names no tile size")
        require(denoise.tiles.overlap >= 0, "Its tiles' overlap is negative")
        for size in denoise.tiles.sizes {
            require(size > 2 * denoise.tiles.overlap, "A tile of \(size) is all overlap")
            require(denoise.precision.contains { $0.tileSize == size }, "A tile of \(size) wasn't checked")
            if denoise.input != .cameraRGB {
                let step = (size - denoise.tiles.overlap) * denoise.input.photosites
                for cfa in denoise.cfas {
                    require(
                        step.isMultiple(of: cfa.period),
                        "Tiles of \(size) don't all start at the same place in the \(cfa.rawValue) pattern",
                    )
                }
            }
        }
        for check in denoise.precision {
            let name = "The check at \(check.tileSize) on \(check.computeUnits.rawValue)"
            require(denoise.tiles.sizes.contains(check.tileSize), "\(name) is of a size it doesn't list")
            let levels = check.agreement.map(\.noise)
            require(levels.count == 3 && Self.rises(levels), "\(name) isn't at three rising noise levels")
        }
        let usual = Denoise.ComputeUnits(rawValue: computeUnits)
        require(usual != nil, "\(computeUnits) isn't one compute unit")
        let units = [usual].compactMap(\.self) + (denoise.computeUnitsByChip ?? [:]).values
        for unit in Set(units) {
            require(!denoise.tileSizes(on: unit).isEmpty, "It wasn't checked on \(unit.rawValue), which it uses")
        }
        require(
            !denoise.leftover.isEmpty && Self.rises(denoise.leftover.map(\.noise)),
            "Its leftover isn't at rising noise levels",
        )
        require(
            denoise.leftover.allSatisfy { (0 ... 1).contains($0.luminance) && (0 ... 1).contains($0.color) },
            "Its leftover isn't a share from 0 to 1",
        )
        return problems
    }

    /// Whether `levels` are above 0 and each is above the one before.
    private static func rises(_ levels: [Double]) -> Bool {
        levels.allSatisfy { $0 > 0 } && zip(levels, levels.dropFirst()).allSatisfy { $0 < $1 }
    }
}
