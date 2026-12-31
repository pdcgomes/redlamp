import Foundation

/// The model an edit's AI Denoise uses. Its result is a cache on the Mac, never in the sidecar, so
/// the edit names the version that makes it again: a version, once shipped, always renders the same.
public struct AIDenoiseChoice: Codable, Sendable, Hashable {
    /// The model's id in Redlamp's catalogue.
    public var model: String
    public var modelVersion: Int
    /// Fields written by a newer Redlamp, written back unchanged.
    public var unknownFields: [String: JSONValue] = [:]

    public init(model: String, modelVersion: Int) {
        self.model = model
        self.modelVersion = modelVersion
    }
}
