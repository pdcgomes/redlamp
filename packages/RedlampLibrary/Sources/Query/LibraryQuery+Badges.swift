import RedlampDocument

/// What a photo's sidecar says of it, which a folder the index doesn't have can be filtered by (#570).
public struct PhotoBadges: Sendable {
    public var metadata: PhotoMetadata
    public var isEdited: Bool
    public var isVersion: Bool

    public init(metadata: PhotoMetadata, isEdited: Bool, isVersion: Bool) {
        self.metadata = metadata
        self.isEdited = isEdited
        self.isVersion = isVersion
    }
}

public extension LibraryQuery {
    /// Whether each of its terms asks only for what `PhotoBadges` has, so it can be answered without the index.
    var asksOnlyBadges: Bool {
        switch self {
        case .all: true
        case .text: false
        case let .filter(filter):
            switch filter.field {
            case .rating, .flag, .label, .marked, .edited, .version: true
            default: false
            }
        case let .not(query): query.asksOnlyBadges
        case let .and(queries), let .or(queries): queries.allSatisfy(\.asksOnlyBadges)
        }
    }

    /// Whether it finds a photo with `badges`, as the index would (`QueryPlan`); a term that asks for anything else
    /// finds none.
    func finds(_ badges: PhotoBadges) -> Bool {
        switch self {
        case .all: true
        case .text: false
        case let .filter(filter):
            filter.values.contains { Self.finds(badges, filter.field, filter.comparison, $0) }
                != (filter.comparison == .notEqual)
        case let .not(query): !query.finds(badges)
        case let .and(queries): queries.allSatisfy { $0.finds(badges) }
        case let .or(queries): queries.contains { $0.finds(badges) }
        }
    }

    private static func finds(
        _ badges: PhotoBadges, _ field: Field, _ comparison: Comparison, _ value: Value,
    ) -> Bool {
        let metadata = badges.metadata
        if field == .rating {
            return QueryRanges.range(field, comparison, value, today: 0)?.contains(Int64(metadata.rating)) == true
        }
        switch (field, value) {
        case let (.flag, .flag(flag)):
            return metadata.flag == flag
        case let (.label, .label(label)):
            return metadata.label == label && (label != nil || metadata.customLabel == nil)
        case let (.label, .text(name)):
            if let label = XMPLabelNames.label(named: name), metadata.label == label {
                return true
            }
            return metadata.customLabel.map { QueryText.isSame($0, name) } == true
        case let (.marked, .bool(yes)): return metadata.mark == yes
        case let (.edited, .bool(yes)): return badges.isEdited == yes
        case let (.version, .bool(yes)): return badges.isVersion == yes
        default: return false
        }
    }
}
