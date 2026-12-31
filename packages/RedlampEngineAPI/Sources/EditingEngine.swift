import CoreGraphics
import Foundation

/// The only surface the UI sees of the rendering engine.
///
/// Everything crossing this boundary is a value type or an IOSurface. The concrete engine
/// lives in `RedlampEngine`, which UI modules are not allowed to import; the app's
/// composition root hands them an `EditingEngine`.
public protocol EditingEngine: AnyObject, Sendable {
    /// The raw revision `url`'s edit renders with (`EditRecipe.rawRevision`), told as soon as it's
    /// known: a photo built after this is built at it, so an edit made before the raw stages last
    /// changed renders without the photo being built again.
    func expect(_ revision: RawRevision, for url: URL)

    /// Decodes an image and makes it the current image. Replaces any previous one.
    func open(_ url: URL) async throws -> ImageInfo

    /// Makes `url` the current image if it is already decoded (see `prefetch`), without
    /// waiting. Returns nil when it still needs `open(_:)`.
    func openIfReady(_ url: URL) -> ImageInfo?

    /// Decodes these images in the background, most important first, so opening them is
    /// instant. Replaces the previous list; an `open` of an image no longer listed, whose
    /// decode hasn't started, throws `CancellationError`.
    func prefetch(_ urls: [URL])

    /// Lets go of every photo and what was kept for them (the editor window closed). Nothing
    /// is open afterwards: `open(_:)` decodes the photo again.
    func releaseResources() async

    /// Schedules an interactive render. Non-blocking; if a render is in flight, the
    /// newest request replaces any pending one.
    func render(_ request: RenderRequest)

    /// The stream of rendered frames for the current image. One consumer.
    func frames() -> AsyncStream<RenderedFrame>

    /// Renders the current image at export quality.
    func renderStill(_ request: StillRequest) async throws -> CGImage

    /// Estimates a neutral white balance for the current image (the "Auto" preset).
    func autoWhiteBalance() async -> WhiteBalanceValue?

    /// The white balance that makes the area around `point` neutral. `point` is in
    /// normalised, oriented image coordinates (0...1, origin top-left).
    func whiteBalance(sampledAt point: CGPoint) async -> WhiteBalanceValue?

    /// Suggested Basic-panel values for the current image (the "Auto" tone button).
    func autoTone(for recipe: EditRecipe) async -> [ParameterID: Double]

    /// OKLab (lightness 0...1) of the current image with `recipe`'s global edit, averaged over a
    /// small area around `point` (normalised, oriented): the colours Color and Luminance Range
    /// masks select on.
    func maskColor(sampledAt point: CGPoint, recipe: EditRecipe) async -> SIMD3<Double>?

    /// What Point Color receives with `recipe`, its masks included, averaged over a disc of `radius`
    /// (a fraction of the image height; 0 for a click) around `point` (normalised, oriented): the
    /// colour the eyedropper gives a new swatch.
    func pointColorInput(sampledAt point: CGPoint, radius: Double, recipe: EditRecipe) async -> OKLCh?

    /// What the current image renders as with `recipe` around `point` of the frame as shown
    /// (normalised, origin top-left, after the crop), averaged over `area` (fractions of the frame's
    /// width and height): the histogram's readout. Overlays such as clipping warnings never reach it.
    func readout(at point: CGPoint, area: CGSize, recipe: EditRecipe) async -> PixelReadout?

    /// Computes AI masks of the current image: one for Subject, Background or Sky, one per person
    /// for People. Throws `MaskComputationError` when the mask can't be made.
    func computeMasks(_ request: MaskRequest) async throws -> [AIMask]

    /// The people People finds in the current photo, in the order its masks number them.
    func peopleFound() async throws -> [PersonFound]

    /// The Landscape classes found in the current photo with their share of it, in
    /// `LandscapeClass`'s order. Throws `MaskComputationError.unsupported` without SAM 3.
    func landscapeFound() async throws -> [LandscapeFound]

    /// A quick, low-resolution Objects mask for hovering, or nil when its model isn't ready.
    func previewObjectMask(_ request: MaskRequest) async throws -> MaskBitmap?

    /// An AI mask's bitmap with its edges solved again from the current photo, as masks of its kind
    /// are made now.
    func refineMaskEdges(_ mask: AIMask) async throws -> MaskBitmap

    /// A person's or object's mask, about to be removed, with the shadow it casts and its
    /// reflection in the current photo (RM-13); the mask itself when it has neither.
    func withShadowAndReflection(_ mask: AIMask) async -> AIMask

    /// An AI mask's bitmap with coverage under `strokes` (the Refine Edge brush) solved again per
    /// pixel from the current photo, and kept as it was everywhere else.
    func refineMaskEdges(_ bitmap: MaskBitmap, along strokes: [BrushStroke]) async throws -> MaskBitmap

    /// The AI mask kinds this device can compute now.
    func availableMaskKinds() -> Set<MaskKind>

    /// The People parts this device can compute now.
    func availablePersonParts() -> Set<PersonPart>

    /// Gets AI masks ready in the background (renders, models, embeddings) for the current photo
    /// and those opened after it, so computing one later is quicker. Called when the Masking
    /// tool opens.
    func warmUpMasks()

    /// Stops getting AI masks ready and frees their models' memory (the Masking tool closed).
    /// The models load again when a mask next needs them.
    func releaseMaskModels() async

    /// The AI mask kinds that need a model downloaded first, and that model.
    func modelNeeded(for kind: MaskKind) async -> ModelInfo?

    /// The model a People part needs downloaded first, if any: the parts only SAM 3 makes.
    func modelNeeded(for kind: MaskKind, part: PersonPart) async -> ModelInfo?

    /// The downloadable models that make `kind` better without being needed for it, and aren't on
    /// this Mac yet: Segment Anything 2.1 and Depth Anything 3 for Sky.
    func modelsImproving(_ kind: MaskKind) async -> [ModelInfo]

    /// The downloadable models and their state: the newest version of each, and older ones on this Mac.
    func models() async -> [ModelInfo]

    /// Downloads a model's newest version (`progress` gets 0...1 from any thread).
    func downloadModel(_ id: String, progress: @escaping @Sendable (Double) -> Void) async throws

    func removeModel(_ id: String) async throws

    /// The same for one version, for an edit that names it and for Settings.
    func downloadModel(_ id: String, version: Int, progress: @escaping @Sendable (Double) -> Void) async throws

    func removeModel(_ id: String, version: Int) async throws

    /// A fast preview for the filmstrip, usually the file's embedded thumbnail.
    func thumbnail(for url: URL, maxPixelSize: Int) async -> CGImage?

    /// The same preview, decoded on the calling thread, which it blocks: for callers that
    /// schedule decodes themselves (the filmstrip's thumbnail loader). Never call it on the
    /// main thread.
    func decodeThumbnail(for url: URL, maxPixelSize: Int) -> CGImage?

    /// Reads capture settings and focus thumbnails where the engine decodes (the decode service
    /// in the Mac app). Its calls block, so never make them on the main thread.
    var files: any FileInspecting { get }

    /// Makes a Base Look renderable. Edits reference it by id and version, and pin its
    /// look table by content hash; built-in looks need no registration. Registering the
    /// same look again is cheap. Edits whose look isn't registered render without it.
    func registerBaseLook(_ look: BaseLookDefinition)

    /// Registers looks without reading their tables: `canRender` answers from their
    /// references, and a render that uses one reads it first, from the render's thread.
    func registerBaseLooks(_ looks: [BaseLookSource])

    /// Whether the engine can render `reference` exactly as pinned.
    func canRender(_ reference: BaseLookReference) -> Bool

    /// The open photo's embedded camera profile look (`ImageInfo.embeddedBaseLook`), for
    /// keeping with the installed looks once an edit uses it.
    func embeddedBaseLook() -> BaseLookDefinition?

    /// The photographer's Adobe camera profiles that can render the open photo, in the Base Look
    /// menu's order (TON-51, TON-52). Lists Camera Raw's folders, so never call it on the main thread.
    func cameraProfileLooks() async -> [CameraProfileLook]

    /// The photographer's Adobe camera profiles that can render a raw photo from the camera `make` and
    /// `model`, without opening one: those found for the camera before, else listed now, as the open
    /// photo's render. What a Lightroom edit converted for such a photo can name (EDT-33). Lists Camera
    /// Raw's folders, so never call it on the main thread.
    func cameraProfileLooks(make: String, model: String) async -> [CameraProfileLook]

    /// The `.dcp` and `.xmp` files, or folders, the photographer chose, read where they are.
    func setChosenCameraProfiles(_ urls: [URL])

    /// Why a chosen file can't be used as a camera profile, or nil when it can.
    func cameraProfileIssue(_ url: URL) async -> String?

    /// The open photo's straight edges, for automatic Upright.
    func detectLines() async -> [DetectedLine]

    /// Where `spot` of the open photo should copy from: the nearby circle that matches its
    /// surroundings best, clear of the spot itself. `recipe`'s spots apply first. Nil when none fits.
    func retouchSource(for spot: RetouchSpot, recipe: EditRecipe) async -> ImagePoint?

    /// Sensor dust in the open photo as `recipe`'s spots leave it: soft, dark, colourless specks
    /// on smooth areas, strongest first. `sensitivity` 0...100.
    func detectDust(recipe: EditRecipe, sensitivity: Double) async -> [DetectedSpot]

    /// Sensor dust across a shoot: specks found in the same place on the sensor in several of
    /// `photos` (each as its edit leaves it), placed in every photo from that sensor, in the photo
    /// as it's shown. `progress` gets the photos looked at so far, from any thread.
    func detectDust(
        in photos: [(url: URL, recipe: EditRecipe)], sensitivity: Double, progress: @escaping @Sendable (Int) -> Void,
    ) async -> [URL: [DetectedSpot]]

    /// What `findThings` looks for, by name (litter, a sign, a car), or nothing while its model
    /// isn't downloaded.
    func thingsToFind() async -> [String]

    /// The model finding things by name needs, while it isn't downloaded.
    func modelNeededToFind() async -> ModelInfo?

    /// The `things` in the open photo scoring at least `threshold` (0...1), most certain first,
    /// one box for each. Throws `MaskComputationError.unsupported(.objects)` without its model.
    func findThings(_ things: Set<String>, threshold: Double) async throws -> [FoundThing]

    /// Whether a Remove spot can be filled generatively on this Mac (RM-10).
    func generativeFillAvailability() async -> GenerativeFillAvailability

    /// Why generative fill may not work on this Mac: it has less memory than the model has been
    /// tested on (RM-15). Nil otherwise.
    func generativeFillCaution() async -> String?

    /// Fills for `spot`, a Remove spot of the open photo's `recipe`, one for each of `seeds`: the
    /// photo around it, with the spots before it in, repainted where the spot is by the generative
    /// model, as `options` say. `progress` hears 0…1 from any thread.
    func generateFills(
        for spot: RetouchSpot, in recipe: EditRecipe, seeds: [Int], options: GenerativeFillOptions,
        progress: @escaping @Sendable (Double) -> Void,
    ) async throws -> [GeneratedFill]

    /// Frees the generative model's memory (the Healing tool closed).
    func releaseGenerativeFill() async

    /// The focus stack document at `url`, merged now or read from the cache, developed with the
    /// default edit within `maxLongEdge`. `progress` gets 0 ... 1 from any thread. Opening the
    /// document afterwards shows this merge, even if it changed since it was last opened.
    func focusStack(
        at url: URL, maxLongEdge: Int, progress: @escaping @Sendable (Double) -> Void,
    ) async throws -> FocusStackPreview

    /// The lens correction `recipe` renders `photo` with, before Enable Profile Corrections and its
    /// amounts (`GeometryMap.profile`): the lens profile the edit names where it's on this Mac and
    /// fits (LNS-15), else the photo's own (`ImageInfo.lensCorrection`). Overlays use it, so they
    /// agree with the render. Answers from what's kept for the photo when it's the open one.
    func lensCorrection(for recipe: EditRecipe, of photo: ImageInfo) -> LensCorrection?

    /// The lens profiles on this Mac a photographer can choose for `photo` (LNS-15): those made
    /// for raws on a sensor at least as large as its sensor, by make, model and name.
    func lensProfileOptions(for photo: ImageInfo) async -> [LensProfileOption]
}

public extension EditingEngine {
    /// Engines without raw stages build every photo the same way.
    func expect(_: RawRevision, for _: URL) {}

    /// Engines without the user's lens profiles have only what the photo carries.
    func lensCorrection(for _: EditRecipe, of photo: ImageInfo) -> LensCorrection? {
        photo.lensCorrection
    }

    func lensProfileOptions(for _: ImageInfo) async -> [LensProfileOption] {
        []
    }

    func registerBaseLooks(_ looks: [BaseLookSource]) {
        for look in looks {
            if let definition = look.load() {
                registerBaseLook(definition)
            }
        }
    }

    func warmUpMasks() {}

    func peopleFound() async throws -> [PersonFound] {
        []
    }

    func landscapeFound() async throws -> [LandscapeFound] {
        []
    }

    func modelNeeded(for kind: MaskKind, part _: PersonPart) async -> ModelInfo? {
        await modelNeeded(for: kind)
    }

    func modelsImproving(_: MaskKind) async -> [ModelInfo] {
        []
    }

    func downloadModel(
        _ id: String, version _: Int, progress: @escaping @Sendable (Double) -> Void,
    ) async throws {
        try await downloadModel(id, progress: progress)
    }

    func removeModel(_ id: String, version _: Int) async throws {
        try await removeModel(id)
    }

    func pointColorInput(sampledAt _: CGPoint, radius _: Double, recipe _: EditRecipe) async -> OKLCh? {
        nil
    }

    func readout(at _: CGPoint, area _: CGSize, recipe _: EditRecipe) async -> PixelReadout? {
        nil
    }

    func availablePersonParts() -> Set<PersonPart> {
        Set(PersonPart.allCases)
    }

    func decodeThumbnail(for _: URL, maxPixelSize _: Int) -> CGImage? {
        nil
    }

    var files: any FileInspecting {
        UnreadableFiles()
    }

    func embeddedBaseLook() -> BaseLookDefinition? {
        nil
    }

    func cameraProfileLooks() async -> [CameraProfileLook] {
        []
    }

    func cameraProfileLooks(make _: String, model _: String) async -> [CameraProfileLook] {
        []
    }

    func setChosenCameraProfiles(_: [URL]) {}

    func cameraProfileIssue(_: URL) async -> String? {
        "isn't a camera profile"
    }

    func detectLines() async -> [DetectedLine] {
        []
    }

    func retouchSource(for _: RetouchSpot, recipe _: EditRecipe) async -> ImagePoint? {
        nil
    }

    func detectDust(recipe _: EditRecipe, sensitivity _: Double) async -> [DetectedSpot] {
        []
    }

    func detectDust(
        in _: [(url: URL, recipe: EditRecipe)], sensitivity _: Double, progress _: @escaping @Sendable (Int) -> Void,
    ) async -> [URL: [DetectedSpot]] {
        [:]
    }

    func thingsToFind() async -> [String] {
        []
    }

    func modelNeededToFind() async -> ModelInfo? {
        nil
    }

    func findThings(_: Set<String>, threshold _: Double) async throws -> [FoundThing] {
        []
    }

    func generativeFillAvailability() async -> GenerativeFillAvailability {
        .unavailable("This build has no generative model.")
    }

    func generativeFillCaution() async -> String? {
        nil
    }

    func withShadowAndReflection(_ mask: AIMask) async -> AIMask {
        mask
    }

    func generateFills(
        for _: RetouchSpot, in _: EditRecipe, seeds _: [Int], options _: GenerativeFillOptions,
        progress _: @escaping @Sendable (Double) -> Void,
    ) async throws -> [GeneratedFill] {
        []
    }

    func releaseGenerativeFill() async {}

    func releaseMaskModels() async {}

    func releaseResources() async {}
}
