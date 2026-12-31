import Foundation

/// Every action's keys (LIB-36): a preset's, and those changed from it, kept by the action's ID, so a key stays
/// with its action whatever is added or moved around it: panels opening, closing or arriving don't renumber
/// ⌘1 to ⌘9, which open the same panels whichever are shown.
public struct Keymap: Sendable {
    public var preset: KeymapPreset {
        didSet { index() }
    }

    /// The keys changed from the preset's, by action; an action whose keys are the preset's again leaves it.
    public private(set) var changes: [ShortcutAction: [KeyCombo]]
    /// Every action's keys, and the actions that have each key in the actions' order, made again on every change:
    /// the menus and the key monitor read them many times a change.
    private var keys: [ShortcutAction: [KeyCombo]] = [:]
    private var owners: [KeyCombo: [ShortcutAction]] = [:]

    public init(preset: KeymapPreset = .lightroomClassic, changes: [ShortcutAction: [KeyCombo]] = [:]) {
        self.preset = preset
        self.changes = [:]
        for (action, combos) in changes {
            let unique = Self.unique(combos)
            if unique != preset.combos(for: action) {
                self.changes[action] = unique
            }
        }
        index()
    }

    /// Redlamp's own keys, Lightroom Classic's, with nothing changed.
    public static let standard = Keymap()

    /// `action`'s keys, the first shown as its key.
    public func combos(for action: ShortcutAction) -> [KeyCombo] {
        keys[action] ?? []
    }

    public func isChanged(_ action: ShortcutAction) -> Bool {
        changes[action] != nil
    }

    /// Gives `action` the keys `combos`, once each, in their order.
    public mutating func setCombos(_ combos: [KeyCombo], for action: ShortcutAction) {
        let unique = Self.unique(combos)
        changes[action] = unique == preset.combos(for: action) ? nil : unique
        index()
    }

    /// Gives `action` the preset's keys again.
    public mutating func reset(_ action: ShortcutAction) {
        changes[action] = nil
        index()
    }

    /// The actions that have `combo`, in the actions' order.
    public func actions(with combo: KeyCombo) -> [ShortcutAction] {
        owners[combo] ?? []
    }

    /// The action a key runs in `module`. Exact keys win; an action that takes ⇧ as a variant (a rating key moves
    /// on, a nudge takes a larger step) also answers its key with ⇧, and is told so with `shifted`. Of the actions
    /// that share a key (`ShortcutAction.givesKeys`), one given it runs where `claims` says it takes it, and the one
    /// giving it elsewhere.
    public func resolve(
        _ combo: KeyCombo, in module: AppModule, claims: (ShortcutAction) -> Bool = { _ in true },
    ) -> (action: ShortcutAction, shifted: Bool)? {
        let owners = actions(with: combo).filter { $0.applies(in: module) }
        let given = owners.filter { owner in owners.contains { $0.givesKeys.contains(owner) } }
        if let exact = given.first(where: claims) ?? owners.first(where: { !given.contains($0) }) {
            return (exact, combo.shift && exact.acceptsShift)
        }
        guard combo.shift else { return nil }
        var unshifted = combo
        unshifted.shift = false
        if let action = actions(with: unshifted).first(where: { $0.acceptsShift && $0.applies(in: module) }) {
            return (action, true)
        }
        return nil
    }

    private mutating func index() {
        keys = [:]
        owners = [:]
        for action in ShortcutAction.allCases {
            let combos = changes[action] ?? presetCombos(for: action)
            keys[action] = combos
            for combo in combos {
                owners[combo, default: []].append(action)
            }
        }
    }

    /// The preset's keys for an action that hasn't been changed. One that shares another's keys
    /// (`ShortcutAction.takingKeys`) leaves those a changed action has: the keymap may have been saved before the
    /// action existed, when its key was free to take.
    private func presetCombos(for action: ShortcutAction) -> [KeyCombo] {
        let combos = preset.combos(for: action)
        guard !changes.isEmpty, ShortcutAction.takingKeys.contains(action) else { return combos }
        return combos.filter { combo in
            !changes.contains { $0.value.contains(combo) && $0.key.contends(with: action) }
        }
    }

    private static func unique(_ combos: [KeyCombo]) -> [KeyCombo] {
        var unique: [KeyCombo] = []
        for combo in combos where !unique.contains(combo) {
            unique.append(combo)
        }
        return unique
    }

    // MARK: - Conflicts

    /// What giving `combo` to `action` would collide with, before anything is saved: another action that has it
    /// where both run, an action that answers it as its key with ⇧, or the Mac's and the app's own keys. Actions that
    /// share keys (`ShortcutAction.givesKeys`) don't collide.
    public func conflicts(assigning combo: KeyCombo, to action: ShortcutAction) -> [KeyConflict] {
        if let use = Self.reserved[combo] {
            return [.reserved(use)]
        }
        let taken = actions(with: combo).filter { $0 != action && $0.contends(with: action) }
        guard combo.shift else { return taken.map { .taken(by: $0) } }
        var unshifted = combo
        unshifted.shift = false
        let variants = actions(with: unshifted).filter {
            $0 != action && $0.acceptsShift && $0.contends(with: action) && !taken.contains($0)
        }
        return taken.map { .taken(by: $0) } + variants.map { .shiftVariant(of: $0) }
    }

    /// Every key two actions have where both run, as pairs in the actions' order, which a keymap read from the
    /// preferences may hold and Settings shows; not those that share keys (`ShortcutAction.givesKeys`).
    public var clashes: [(KeyCombo, ShortcutAction, ShortcutAction)] {
        var found: [(KeyCombo, ShortcutAction, ShortcutAction)] = []
        for (combo, actions) in owners where actions.count > 1 {
            for (index, action) in actions.enumerated() {
                for other in actions[(index + 1)...] where other.contends(with: action) {
                    found.append((combo, action, other))
                }
            }
        }
        return found.sorted { ($0.1.order, $0.2.order) < ($1.1.order, $1.2.order) }
    }

    /// Keys the Mac or the app's own menu items answer, which no action can take: what each does.
    public static let reserved: [KeyCombo: String] = [
        .char("q", command: true): "Quit Redlamp",
        .char("h", command: true): "Hide Redlamp",
        .char("h", option: true, command: true): "Hide Others",
        .char(",", command: true): "Settings",
        .char("m", command: true): "Minimize",
        .char("w", command: true): "Close",
        .char("x", command: true): "Cut",
        .char("c", command: true): "Copy",
        .char("v", command: true): "Paste",
        .char("a", command: true): "Select All",
        .char("f", command: true, control: true): "Enter Full Screen",
        // AppKit's, for the toolbar's sidebar button.
        .char("s", option: true, command: true): "Toggle Sidebar",
        .char("`", command: true): "the next window",
        .char("/", shift: true, command: true): "Help",
        .char("3", shift: true, command: true): "a screenshot",
        .char("4", shift: true, command: true): "a screenshot",
        .char("5", shift: true, command: true): "a screenshot",
        KeyCombo(.space, command: true): "Spotlight",
        KeyCombo(.space, control: true): "the input source",
        KeyCombo(.tab, command: true): "the app switcher",
        KeyCombo(.left, control: true): "Mission Control",
        KeyCombo(.right, control: true): "Mission Control",
        KeyCombo(.up, control: true): "Mission Control",
        KeyCombo(.down, control: true): "Mission Control",
    ]
}

/// What a key would collide with if an action took it (`Keymap.conflicts`).
public enum KeyConflict: Hashable, Sendable {
    /// Another action has the key where both run: it gives the key up if this one takes it.
    case taken(by: ShortcutAction)
    /// The key is another action's with ⇧, which it answers as a variant (⇧1 rates one star and moves on): that
    /// variant goes if this action takes the key.
    case shiftVariant(of: ShortcutAction)
    /// The Mac or the app's own menus answer the key.
    case reserved(String)

    /// Whether the key can't be taken as it stands: only a variant is lost otherwise.
    public var blocks: Bool {
        if case .shiftVariant = self {
            return false
        }
        return true
    }
}

extension Keymap: Hashable {
    public static func == (lhs: Keymap, rhs: Keymap) -> Bool {
        lhs.preset == rhs.preset && lhs.changes == rhs.changes
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(preset)
        hasher.combine(changes)
    }
}

public extension ShortcutAction {
    /// Whether the action runs in `module`: the Library's own meanings of keys aren't Develop's, and Develop's
    /// canvas, tools and edit aren't the Library's.
    func applies(in module: AppModule) -> Bool {
        module == .library ? !isDevelopOnly : !isLibraryOnly
    }

    /// Whether there's a module both actions run in, where one key can't mean both.
    func sharesModule(with other: ShortcutAction) -> Bool {
        AppModule.allCases.contains { applies(in: $0) && other.applies(in: $0) }
    }

    /// The actions this one lets have the keys it shares with them where they take them (`EditorModel.claimsKey`),
    /// answering those keys itself elsewhere (LIB-46): Move to Trash's ⌫ is Remove from Collection's in a collection
    /// and in Marked, and Delete Selected Mask or Spot's in Develop's Masking and Healing tools; its ⌘⌫ is Put Back's
    /// in Recently Trashed, as the Finder's is in the Trash. The first three Develop panels' keys are the Masking
    /// tool's panels' there (UX-17).
    var givesKeys: Set<ShortcutAction> {
        switch self {
        case .moveToTrash: [.removeFromCollection, .deleteMask, .putBack]
        case .panelBasic: [.maskPanelMasks]
        case .panelToneCurve: [.maskPanelMask]
        case .panelColorMixer: [.maskPanelAdjustments]
        default: []
        }
    }

    /// The actions another gives the keys they share (`givesKeys`).
    static let takingKeys: Set<ShortcutAction> = Set(allCases.flatMap(\.givesKeys))

    /// Whether one key can't mean both actions: a module runs both, and neither gives the other its keys.
    func contends(with other: ShortcutAction) -> Bool {
        sharesModule(with: other) && !givesKeys.contains(other) && !other.givesKeys.contains(self)
    }

    /// The action's place in the command list.
    internal var order: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }
}

// MARK: - Preferences

extension Keymap: Codable {
    private enum CodingKeys: String, CodingKey {
        case preset, keys
    }

    /// An action or a preset this version doesn't know (one a later version kept) is passed over.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let preset = try (container.decodeIfPresent(String.self, forKey: .preset)).flatMap(KeymapPreset.init)
        let keys = try container.decodeIfPresent([String: [String]].self, forKey: .keys) ?? [:]
        var changes: [ShortcutAction: [KeyCombo]] = [:]
        for (name, stored) in keys {
            guard let action = ShortcutAction(rawValue: name) else { continue }
            changes[action] = stored.compactMap(KeyCombo.init(stored:))
        }
        self.init(preset: preset ?? .lightroomClassic, changes: changes)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(preset.rawValue, forKey: .preset)
        let keys = Dictionary(uniqueKeysWithValues: changes.map { ($0.key.rawValue, $0.value.map(\.stored)) })
        try container.encode(keys, forKey: .keys)
    }
}
