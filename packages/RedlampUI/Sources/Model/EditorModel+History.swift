import Foundation
import RedlampDocument
import RedlampEngineAPI

/// History: this session's steps, undo and redo through them, and the photo's earlier sessions.
public extension EditorModel {
    var canUndo: Bool {
        historyIndex > 0
    }

    var canRedo: Bool {
        historyIndex < history.count - 1
    }

    /// Develop's step before this one, on the open photo. ⌘Z and ⇧⌘Z go to the newest change of either module
    /// (`EditorModel+LibraryUndo`), this among them.
    func undo() {
        commandPalette?.endBurst()
        endNudgeRun()
        guard canUndo else { return }
        goToHistory(historyIndex - 1)
    }

    func redo() {
        commandPalette?.endBurst()
        endNudgeRun()
        guard canRedo else { return }
        goToHistory(historyIndex + 1)
    }

    /// Clears the history of the edit open, this session's and its earlier ones saved with the photo; the photo's
    /// other edits keep theirs.
    func clearHistory() {
        guard opening == nil else { return }
        history = [HistoryStep(action: .clear, title: "History Cleared", recipe: recipe)]
        historyIndex = 0
        startCropSteps()
        settingsSync.endRun()
        historyTask?.cancel()
        earlierSessions = []
        clearsSavedHistory = true
        saveNow()
    }

    /// Brings back a step of an earlier session as a new step of this one, so earlier sessions
    /// never change.
    func restoreHistory(_ step: HistoryStep, from session: HistorySession) {
        let started = session.started.formatted(date: .abbreviated, time: .shortened)
        commit(step.recipe, .restore, "Restored") { _ in started }
    }
}

extension EditorModel {
    /// Records the edit as a step, with the photo's exposure anchor from process 16 if it has none
    /// (`withPhotoAnchor`). With `value`, the step shows the value it changed in `previous` and now,
    /// or only now when they read the same. `autoSyncs` false for a step that reaches the rest of
    /// the selection another way; `anchors` false for an edit taken as another writer left it.
    func recordHistory(
        _ action: HistoryAction,
        _ title: String,
        from previous: EditRecipe? = nil,
        value: ((EditRecipe) -> String)? = nil,
        autoSyncs: Bool = true,
        anchors: Bool = true,
    ) {
        guard opening == nil else { return }
        if anchors {
            anchorChangedEdit()
        }
        let after = value?(recipe)
        let before = previous.flatMap { value?($0) }
        let prior = history.indices.contains(historyIndex) ? history[historyIndex].recipe : previous
        defer {
            // A paste reaches the selection itself.
            if autoSyncs, action != .paste, let prior {
                autoSync(from: prior)
            }
        }
        if historyIndex < history.count - 1 {
            settingsSync.forget(history[(historyIndex + 1)...].map(\.id))
            history.removeSubrange((historyIndex + 1)...)
        }
        history.append(HistoryStep(
            action: action, title: title, before: before == after ? nil : before, after: after, recipe: recipe,
        ))
        if history.count > 500 {
            history.removeFirst(history.count - 500)
        }
        historyIndex = history.count - 1
        developStepRecorded()
        activity.record(.edit, history[historyIndex].name)
    }

    /// Notes the step the Crop tool starts from.
    func startCropSteps() {
        cropToolStart = history.indices.contains(historyIndex) ? history[historyIndex].id : nil
    }

    /// History went to step `index`: gone back past the step the Crop tool started from, the tool starts from there.
    func cropToolMoved(to index: Int) {
        guard activeTool == .crop, let start = history.firstIndex(where: { $0.id == cropToolStart }), index < start
        else { return }
        cropToolStart = history[index].id
    }

    /// Leaving the Crop tool makes the steps taken in it one, so one Undo shows the photo as it was before. Steps
    /// that changed anything but the crop, its angle or its orientation leave them all as they are, as do those an
    /// Auto Sync run gave the rest of the selection, which are followed back one by one. The step keeps the last's
    /// ID, and with it the last's turn on Undo; steps taken back stay on Redo after it.
    func joinCropSteps() {
        endNudgeRun()
        defer { cropToolStart = nil }
        guard opening == nil, editStart == nil, history.indices.contains(historyIndex),
              let start = history.firstIndex(where: { $0.id == cropToolStart }), historyIndex > start + 1
        else { return }
        let steps = history[(start + 1) ... historyIndex]
        let before = history[start].recipe
        guard let first = steps.first, let last = steps.last, last.recipe != before,
              steps.allSatisfy({ Self.differsOnlyInCrop($0.recipe, from: before) }),
              !settingsSync.follows(steps.map(\.id))
        else { return }
        let angle = HistoryAction.adjustment(.cropAngle)
        let joined = steps.allSatisfy { $0.action == angle }
            ? HistoryStep(
                id: last.id, action: angle, title: last.title, before: first.before, after: last.after,
                recipe: last.recipe,
            )
            : HistoryStep(id: last.id, action: .crop, title: "Crop", recipe: last.recipe)
        history.replaceSubrange((start + 1) ... historyIndex, with: [joined])
        historyIndex = start + 1
        scheduleSave()
    }

    /// Whether `edit` is `other` but for its crop, angle and orientation, and the exposure anchor the first change to
    /// a photo records.
    static func differsOnlyInCrop(_ edit: EditRecipe, from other: EditRecipe) -> Bool {
        var edit = edit
        edit.crop = other.crop
        edit.orientation = other.orientation
        edit[.cropAngle] = other[.cropAngle]
        edit.exposureAnchor = other.exposureAnchor
        return edit == other
    }

    /// Records a slider's change as a step: "Exposure", 0.00 → +0.50.
    func recordStep(for parameter: ParameterID, from previous: EditRecipe) {
        let spec = parameter.spec
        if parameter.isSpotScoped {
            let spot = selectedSpotID
            recordHistory(.retouch, "Spot \(spec.label)", from: previous) { recipe in
                spec.formatted(recipe.spots.first { $0.id == spot }?[parameter] ?? spec.defaultValue)
            }
        } else if parameter.isPointColorScoped {
            recordPointColorStep(for: parameter, from: previous)
        } else if parameter.isMaskScoped {
            let mask = selectedMaskID
            let component = selectedComponentID
            recordHistory(.mask(nil), "\(selectedMask?.name ?? "Mask") \(spec.label)", from: previous) { recipe in
                spec.formatted(Self.maskValue(parameter, in: recipe, mask: mask, component: component))
            }
        } else {
            recordHistory(.adjustment(parameter), parameter.displayName, from: previous) {
                spec.formatted($0[parameter])
            }
        }
    }
}
