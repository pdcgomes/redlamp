#if DEBUG || REDLAMP_PROFILING
    import AppKit
    import RedlampEngineAPI
    import RedlampLibrary
    @_spi(Harness) import RedlampUI

    extension ActionCheck {
        /// Shows the Library grid; afterwards the bar hidden, the filter on and unlocked, and the folder's
        /// own order back.
        static func filter(_ action: ShortcutAction) -> ActionCheck {
            ActionCheck(action: action, setUp: { app in
                try app.main { model in
                    model.showLibrary(.grid)
                    model.libraryFilters?.setSort(LibrarySort(action == .sortByFolder ? .captured : .folder))
                }
                try app.settle()
            }, observe: filterState, restore: { app in
                try app.main { model in
                    guard let filters = model.libraryFilters else { return }
                    filters.setBarShown(false)
                    filters.setEnabled(true)
                    filters.setLocked(false)
                    filters.setSort(LibrarySort())
                }
                try app.backToDevelop()
            })
        }

        @MainActor static func filterState(_ model: EditorModel) -> String {
            guard let filters = model.libraryFilters else { return "no library" }
            return "\(filters.isBarShown) \(filters.filter.isEnabled) \(filters.isLocked) \(filters.sort.field) "
                + "\(filters.sort.ascending)"
        }
    }

    extension RunningApp {
        /// Runs `body` on the working folder's grid with the filter bar's text taking the keyboard, then
        /// clears the filter, also when `body` fails, so the scenarios after it find every photo.
        func withFilterBar(_ body: ([String]) throws -> Void) throws {
            let names = try showFilterBar()
            do {
                try body(names)
            } catch {
                try? resetFilter()
                throw error
            }
            try resetFilter()
        }

        /// The working folder's grid, shown from the library, with the filter bar's text taking the keyboard.
        func showFilterBar() throws -> [String] {
            // A launch that crashed keeps the folder's filter, which can leave it no photos to show.
            try main { $0.libraryFilters?.setFilter(LibraryFilter()) }
            let names = try showGrid()
            try wait("the folder shown from the library", timeout: 90) { $0.library.isShownFromLibrary }
            try main { $0.libraryFilters?.setFilter(LibraryFilter()) }
            if try !main({ $0.libraryFilters?.isBarShown ?? false }) {
                try press(.toggleFilterBar)
            }
            try wait("the filter bar's text to take the keyboard") { _ in
                (Views.editorWindow?.firstResponder as? NSTextView)?.delegate is NSTextField
            }
            return names
        }

        /// Esc while the filter bar's text has the keyboard, which would type the keys meant for the grid: it closes
        /// the completions, then gives the grid the keyboard.
        func leaveFilterText() throws {
            @MainActor func typing() -> Bool {
                (Views.editorWindow?.firstResponder as? NSTextView)?.delegate is NSTextField
            }
            guard try main({ _ in typing() }) else { return }
            for _ in 0 ..< 2 where try main({ _ in typing() }) {
                try pressInWindow(KeyCombo(.escape))
                pause(0.2)
            }
            try wait("Esc to give the grid the keyboard") { _ in
                Views.editorWindow?.firstResponder.map { "\(Swift.type(of: $0))" } == "LibraryGridContentView"
            }
        }

        /// Types `text` as keys, with Shift for the characters this keyboard layout types with it
        /// (`:`, `>` and `=` on most), which `type` has no key for.
        func typeQuery(_ text: String) throws {
            for character in text {
                if try main({ _ in Keyboard.hasKey(for: character) }) {
                    try pressInWindow(KeyCombo(.character(character)))
                    continue
                }
                let event = try main { _ in try Keyboard.shifted(character) }
                post { _ in Views.editorWindow?.sendEvent(event) }
                pause(0.03)
            }
        }

        /// `scratch` out of Folders and off the disk, and the run's folder shown again, as the scenarios after find it.
        func removeScratch(_ scratch: SourcesScratch) {
            scratch.remove(self)
            let photos = photos
            try? main { $0.showFolder(photos) }
            try? wait("the run's folder again", timeout: 20) { $0.folder == photos && !$0.library.isListing }
        }

        /// The filter cleared, the bar hidden, the folder's own order, and Develop again.
        func resetFilter() throws {
            try main { model in
                guard let filters = model.libraryFilters else { return }
                filters.setFilter(LibraryFilter())
                filters.setLocked(false)
                filters.setSort(LibrarySort())
                filters.setBarShown(false)
            }
            try wait("every photo back") { model in
                model.libraryFilters?.lastListed.map { $0.query == nil && $0.sort == nil && !$0.reversed } ?? true
            }
            try backToDevelop()
        }

        func filterText() throws -> String {
            try main { $0.libraryFilters?.filter.text ?? "" }
        }

        /// Clicks the button under `identifier` as `clickView` clicks a view, its release queued ahead of the press:
        /// a button's press tracks the mouse until the release, which a release sent after it can't reach.
        func clickButton(_ identifier: String) throws {
            let frame = try frame(of: .identifier(identifier))
            let location = NSPoint(x: frame.midX, y: frame.midY)
            try main { _ in
                guard let window = Views.editorWindow,
                      let view = window.contentView?.superview?.hitTest(location) else {
                    throw ScenarioFailure("Nothing to click at \(identifier)")
                }
                let events = [NSEvent.EventType.leftMouseDown, .leftMouseUp].compactMap { type in
                    NSEvent.mouseEvent(
                        with: type, location: location, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1,
                    )
                }
                guard events.count == 2 else { return }
                NSApp.postEvent(events[1], atStart: true)
                view.mouseDown(with: events[0])
            }
            pause(0.05)
        }
    }

    extension Keyboard {
        /// The key event typing `character` with Shift held, in the current keyboard layout.
        static func shifted(_ character: Character) throws -> NSEvent {
            let typed = String(character)
            for code in UInt16(0) ..< 128 {
                guard let probe = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                    context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code,
                ), probe.characters(byApplyingModifiers: .shift) == typed
                else { continue }
                guard let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .shift,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: EditorWindowController.frontWindow?.windowNumber ?? 0, context: nil,
                    characters: typed, charactersIgnoringModifiers: typed, isARepeat: false, keyCode: code,
                ) else { break }
                return event
            }
            throw ScenarioFailure("The keyboard layout has no key for \(character), with Shift or without")
        }
    }

    enum FilterScenarios {
        static let all: [Scenario] = [
            text, columns, sources, iCloudDrive, empty, suggestion, moments, momentsPerformance, damaged,
        ]
            + LensScenarios.all + FilterBarScenarios.all

        private static let raws: Set<String> = ["arw", "raf", "cr2", "cr3", "nef", "dng", "orf", "pef", "rw2", "3fr"]

        static func isRaw(_ name: String) -> Bool {
            raws.contains((name as NSString).pathExtension.lowercased())
        }

        static let text = Scenario(
            "library.filter-text",
            "\\ shows the filter bar; its text finds photos as it's typed, completes terms from the index with Tab, "
                + "shows what can't be read, and Esc goes back to the grid",
            tiers: [.smoke, .full], claims: [.action(.toggleFilterBar), .feature("library.filter")],
        ) { app in
            try app.withFilterBar { names in
                app.covered(.action(.toggleFilterBar), via: .key)
                let raws = names.filter(isRaw)
                try app.expect(!raws.isEmpty && raws.count < names.count, "The folder needs raws and other photos")
                try app.typeQuery("type:")
                try app.wait("a field without its value to leave every photo") { $0.items.count == names.count }
                try app.typeQuery("raw")
                try app.wait("only the raws, as typed") { model in
                    model.library.isFiltered && model.items.count == raws.count
                        && model.items.allSatisfy { isRaw($0.name) }
                }
                try app.typeQuery(" label:re")
                try app.wait("a label offered") { $0.libraryFilters?.completions.first?.text == "label:red " }
                try app.pressInWindow(KeyCombo(.tab))
                try app.wait("Tab to take it") { $0.libraryFilters?.filter.text == "type:raw label:red " }
                try app.typeQuery("rating>=9 a")
                try app.wait("what can't be read said") { $0.libraryFilters?.error != nil }
                try app.expect(
                    try app.main { $0.libraryFilters?.error?.message.contains("rating") == true },
                    "The error names rating",
                )
                app.covered(.feature("library.filter"), via: .key)
                if try app.main({ $0.libraryFilters?.completions.isEmpty == false }) {
                    try app.pressInWindow(KeyCombo(.escape))
                    try app.wait("Esc to close the completions") { $0.libraryFilters?.completions.isEmpty == true }
                }
                try app.pressInWindow(KeyCombo(.escape))
                try app.wait("Esc to give the grid the keyboard") { _ in
                    Views.editorWindow?.firstResponder.map { "\(Swift.type(of: $0))" } == "LibraryGridContentView"
                }
                try app.press(.toggleFilterBar)
                try app.wait("\\ to hide the bar") { $0.libraryFilters?.isBarShown == false }
            }
        }

        static let columns = Scenario(
            "library.filter-columns",
            "The Attribute section's buttons and the Metadata columns' rows choose photos, each choice showing in "
                + "the text, the columns counting the photos of the choices before them",
            claims: [.feature("library.filter")],
        ) { app in
            try app.withFilterBar { names in
                let raws = names.filter(isRaw)
                try app.main { model in
                    model.libraryFilters?.setColumns([.kind, .camera])
                }
                try app.clickButton("library.filter.attribute")
                try app.clickButton("library.filter.metadata")
                try app.wait("the three sections") { model in
                    model.libraryFilters?.filter.sections == [.text, .attribute, .metadata]
                }
                try app.clickButton("library.filter.kind.raw")
                try app.wait("the Raw button's filter in the text") { model in
                    model.libraryFilters?.filter.text == "ext:raw" && model.items.count == raws.count
                }
                try app.clickButton("library.filter.kind.raw")
                try app.wait("Raw again to take it out") { $0.libraryFilters?.filter.text.isEmpty == true }
                try app.wait("the File Type column's counts", timeout: 20) { model in
                    model.libraryFilters?.columns[0]?.values.contains { $0.name == "raw" } == true
                }
                try app.wait("its row on screen") { _ in
                    Views.editorWindow.flatMap { Views.find("library.filter.column.0.value.raw", in: $0) } != nil
                }
                try app.clickView("library.filter.column.0.value.raw")
                try app.wait("the row's filter in the text, and the raws") { model in
                    model.libraryFilters?.filter.text == "ext:raw" && model.items.count == raws.count
                }
                try app.wait("the next column counting the raws alone", timeout: 20) { model in
                    model.libraryFilters?.columns[1]?.total == raws.count
                }
                try app.expect(
                    try app.main { $0.libraryFilters?.columns[0]?.total == names.count },
                    "The first column counts every photo",
                )
                try app.clickButton("library.filter.offline")
                try app.wait("offline photos only: none") { model in
                    model.libraryFilters?.filter.text == "ext:raw offline:yes" && model.items.isEmpty
                }
                try app.clickView("library.filter.column.0.all")
                try app.wait("All to take the column's choice out") { $0.libraryFilters?.filter.text == "offline:yes" }
                app.covered(.feature("library.filter"), via: .mouse)
            }
        }

        static let sources = Scenario(
            "library.filter-sources",
            "Each source keeps its filter and sort, the lock keeps one filter across sources, sorts order the grid "
                + "both ways, and saved filters come back; a collection is filtered and counted as a folder is",
            claims: [
                .action(.lockFilters),
                .action(.sortByFileSize),
                .action(.reverseSort),
                .feature("library.filter"),
                .feature("library.collections"),
            ],
        ) { app in
            try app.withFilterBar { names in
                let raws = names.filter(isRaw)
                try app.typeQuery("type:raw")
                try app.wait("the raws") { $0.items.count == raws.count }
                try app.main { $0.setIncludesSubfolders(true) }
                try app.wait("the folder with its subfolders, with a filter of its own") { model in
                    model.library.includesSubfolders && model.libraryFilters?.filter.text.isEmpty == true
                }
                try app.main { $0.setIncludesSubfolders(false) }
                try app.wait("the folder alone, its filter back") { model in
                    !model.library.includesSubfolders && model.libraryFilters?.filter.text == "type:raw"
                        && model.items.count == raws.count
                }
                try app.choose(.lockFilters)
                try app.main { $0.setIncludesSubfolders(true) }
                try app.wait("the filter kept by the lock") { model in
                    model.library.includesSubfolders && model.libraryFilters?.filter.text == "type:raw"
                }
                try app.choose(.lockFilters)
                try app.main { $0.setIncludesSubfolders(false) }
                try app.wait("the folder alone") { !$0.library.includesSubfolders && !$0.library.isListing }

                try app.choose(.sortByFileSize)
                try app.wait("the raws by size, smallest first") { model in
                    model.items.count == raws.count && zip(model.items, model.items.dropFirst())
                        .allSatisfy { $0.size <= $1.size }
                }
                try app.choose(.reverseSort)
                try app.wait("largest first") { model in
                    model.items.count == raws.count && zip(model.items, model.items.dropFirst())
                        .allSatisfy { $0.size >= $1.size }
                }
                try app.main { model in
                    model.libraryFilters?.save(as: "E2E Raws")
                    model.libraryFilters?.clear()
                }
                try app.wait("every photo") { $0.items.count == names.count }
                try app.main { model in
                    if let preset = model.libraryFilters?.presets.first(where: { $0.name == "E2E Raws" }) {
                        model.libraryFilters?.choose(preset)
                    }
                }
                try app.wait("the saved filter back") { model in
                    model.libraryFilters?.filter.text == "type:raw" && model.items.count == raws.count
                }
                try app.main { model in
                    if let preset = model.libraryFilters?.preset {
                        model.libraryFilters?.delete(preset)
                    }
                }
                app.covered([.feature("library.filter"), .action(.lockFilters), .action(.sortByFileSize)], via: .menu)
            }

            // A collection: the bar's text narrows it and counts its photos, and it keeps its filter.
            defer { try? app.resetFilter() }
            try app.withCollection(of: ["Alpha.jpg", "Bravo.jpg", "Charlie.jpg"]) { scratch, path in
                try app.press(.toggleFilterBar)
                try app.wait("the filter bar's text to take the keyboard") { _ in
                    (Views.editorWindow?.firstResponder as? NSTextView)?.delegate is NSTextField
                }
                // A name's text is found from three characters, as the text index finds it.
                try app.typeQuery("name:bravo")
                try app.waitForSource("the collection's photo named Bravo, of its three") { model in
                    model.library.isFiltered && model.items.map(\.name) == ["Bravo.jpg"]
                        && model.libraryFilters?.listed.map { $0.shown == 1 && $0.total == 3 } == true
                }
                app.covered(.feature("library.filter"), via: .key)
                try app.main { $0.showFolder(scratch.folder) }
                try app.wait("the scratch folder, with a filter of its own") { model in
                    model.folder == scratch.folder && !model.library.isListing && model.items.count == 3
                        && model.libraryFilters?.filter.text.isEmpty == true
                }
                try app.clickSourceRow("collections.\(path.text)")
                try app.waitForSource("the collection again, its filter kept", timeout: 20) { model in
                    model.librarySources.shown == .collection(path) && model.items.map(\.name) == ["Bravo.jpg"]
                        && model.libraryFilters?.filter.text == "name:bravo"
                }
                app.covered(.feature("library.collections"), via: .mouse)
                try app.main { $0.libraryFilters?.setFilter(LibraryFilter()) }
                try app.wait("the collection's three photos") { $0.items.count == 3 && !$0.library.isFiltered }
            }
        }

        static let iCloudDrive = Scenario(
            "library.filter-icloud",
            "A folder in iCloud Drive, which the library doesn't index: a query typed shows its rated photos, a photo "
                + "rated out of the filter leaves, a sort turns them round, and what it can't be asked for is said",
            claims: [.feature("library.filter"), .action(.sortByName), .action(.reverseSort)],
        ) { app in
            let scratch = try SourcesScratch(app, photos: ["A.jpg", "B.jpg", "C.jpg"])
            guard let service = try app.main({ $0.library.service }) else { throw ScenarioSkip("the library is off") }
            let depth = try app.main { $0.cullingUndoCount }
            defer {
                try? app.takeBackCulling(to: depth)
                try? app.resetFilter()
                try? app.main { _ in service.takeAsICloudDrive(scratch.folder, false) }
                app.removeScratch(scratch)
            }
            // Never added to Folders, so it's listed from the disk.
            try app.main { model in
                service.takeAsICloudDrive(scratch.folder, true)
                model.showFolder(scratch.folder)
                model.showLibrary(.grid)
            }
            try app.wait("the folder's three photos", timeout: 30) { model in
                model.folder == scratch.folder && !model.library.isListing && model.items.count == 3
            }
            for name in ["A.jpg", "C.jpg"] {
                try app.clickStill("grid.\(name)")
                try app.press(.rating3)
                try app.wait("\(name) rated 3") {
                    $0.library.item(for: scratch.photo(name))?.metadata.rating == 3
                }
            }
            try app.press(.toggleFilterBar)
            try app.wait("the filter bar's text to take the keyboard") { _ in
                (Views.editorWindow?.firstResponder as? NSTextView)?.delegate is NSTextField
            }
            try app.typeQuery("rating>=3")
            try app.wait("the two rated photos, of three") { model in
                model.items.map(\.name) == ["A.jpg", "C.jpg"] && model.libraryFilterNote.isEmpty
                    && model.libraryFilters?.listed.map { $0.shown == 2 && $0.total == 3 } == true
            }
            app.covered(.feature("library.filter"), via: .key)
            try app.leaveFilterText()
            try app.choose(.sortByName)
            try app.choose(.reverseSort)
            try app.wait("them the other way round") { $0.items.map(\.name) == ["C.jpg", "A.jpg"] }
            app.covered([.action(.sortByName), .action(.reverseSort)], via: .menu)
            try app.clickStill("grid.C.jpg")
            try app.press(.rating1)
            try app.wait("C to leave, and A active") { model in
                model.items.map(\.name) == ["A.jpg"] && model.selection == scratch.photo("A.jpg")
            }
            try app.main { $0.libraryFilters?.setText("iso>=100") }
            try app.wait("every photo, and what the bar says instead") { model in
                model.items.count == 3 && !model.libraryFilterNote.isEmpty
            }
        }

        static let empty = Scenario(
            "library.filter-empty",
            "A filter that finds none of the folder's photos names the term whose removal brings the most back, and "
                + "its button takes that term out",
            claims: [.feature("library.filter")],
        ) { app in
            try app.withFilterBar { names in
                let raws = names.filter(isRaw)
                try app.typeQuery("type:raw kw:zzzz")
                try app.wait("no photos, and the keyword named") { model in
                    model.items.isEmpty && model.libraryFilters?.removal?.term == "kw:zzzz"
                        && model.libraryFilters?.removal?.count == raws.count
                }
                try app.wait("its button on screen") { _ in
                    Views.editorWindow.flatMap { Views.find("library.filter.removal", in: $0) } != nil
                }
                try app.clickButton("library.filter.removal")
                try app.wait("the raws back, the keyword taken out") { model in
                    model.libraryFilters?.filter.text == "ext:raw" && model.items.count == raws.count
                        && model.libraryFilters?.removal == nil
                }
                app.covered(.feature("library.filter"), via: .mouse)
            }
        }

        static let suggestion = Scenario(
            "library.filter-suggestion",
            "A filter that finds nothing offers a name of the library's a typo from a word typed, with the photos it "
                + "finds, beside the removal's button; its button puts the name in the word's place",
            claims: [.feature("library.filter")],
        ) { app in
            defer { try? app.resetFilter() }
            try app.withCollection(of: ["A.jpg", "B.jpg", "C.jpg"]) { scratch, _ in
                // Two of the collection's photos given a keyword, as the scenario's set-up.
                let (a, b) = (scratch.photo("A.jpg"), scratch.photo("B.jpg"))
                try app.main { model in
                    model.libraryPanels.follow()
                    model.select(a)
                    model.click(b, toggling: true)
                }
                try app.wait("the panels on the two") { $0.libraryPanels.selection.ids.count == 2 }
                guard let lisbon = KeywordPath("E2E Lisbon") else { throw ScenarioFailure("No keyword path") }
                try app.main { _ = $0.libraryPanels.add([lisbon]) }
                try app.waitForPanels()

                try app.press(.toggleFilterBar)
                try app.wait("the filter bar's text to take the keyboard") { _ in
                    (Views.editorWindow?.firstResponder as? NSTextView)?.delegate is NSTextField
                }
                try app.typeQuery("lisbom")
                try app.wait("no photo, and Lisbon offered with the two", timeout: 20) { model in
                    model.items.isEmpty && model.libraryFilters?.suggestion.map { $0.name == "Lisbon" && $0.count == 2 }
                        == true
                }
                try app.wait("its button beside the removal's") { _ in
                    guard let window = Views.editorWindow, let root = window.contentView?.superview,
                          let button = Views.all(NSView.self, in: root)
                          .first(where: { $0.accessibilityIdentifier() == "library.filter.suggestion" }),
                          Views.find("library.filter.removal", in: window) != nil
                    else { return false }
                    return !button.isHiddenOrHasHiddenAncestor
                        && button.accessibilityLabel() == "Did you mean Lisbon? 2 photos"
                }
                try app.clickButton("library.filter.suggestion")
                try app.wait("Lisbon in place of lisbom, and its two photos") { model in
                    model.libraryFilters?.filter.text == "Lisbon" && Set(model.items.map(\.url)) == [a, b]
                        && model.libraryFilters?.suggestion == nil
                }
                app.covered(.feature("library.filter"), via: .mouse)
            }
        }

        static let moments = Scenario(
            "library.filter-moments",
            "is:unpicked-moment, completed with Tab in the filter bar's text or chosen in its Attribute section, shows "
                + "the photos of the folder's moments without a pick, as Group By has them, with the folder's "
                + "Tighter–Looser setting",
            claims: [.feature("library.filter")],
        ) { app in
            try app.withCulling { names in
                try app.click(.identifier("grid.\(names[0])"))
                try app.wait("\(names[0]) alone") { $0.selectedPhotos.map(\.lastPathComponent) == [names[0]] }
                try app.press(.flagPick)
                try app.wait("\(names[0]) picked") { model in
                    model.items.first { $0.name == names[0] }?.metadata.flag == .pick
                }
                try app.waitWritten()
                let unpicked = try [0, MomentSetting.loosest].map { looseness in
                    try app.main { model in
                        model.setLooseness(looseness)
                        model.setGroupKey(.moment)
                    }
                    try app.wait("the folder's moments, \(looseness) steps looser") { model in
                        model.gridGroups.list
                            .map { $0.groups.key == .moment && $0.groups.setting.looseness == looseness }
                            == true && model.gridGroups.picks.reduce(0, +) > 0
                    }
                    return try app.main(Self.unpickedNames)
                }
                try app.main { model in
                    model.setGroupKey(.ungrouped)
                    model.setLooseness(0)
                }
                try app.expect(!unpicked[0].contains(names[0]), "\(names[0])'s moment has a pick")

                try app.withFilterBar { all in
                    try app.typeQuery("is:unpi")
                    try app.wait("the moments without a pick offered") { model in
                        model.libraryFilters?.completions.first?.text == "is:unpicked-moment "
                    }
                    try app.pressInWindow(KeyCombo(.tab))
                    try app.wait("Tab to take it, and the photos of the moments without a pick", timeout: 20) { model in
                        model.libraryFilters?.filter.text == "is:unpicked-moment " && model.library.isFiltered
                            && Set(model.items.map(\.name)) == unpicked[0]
                    }
                    app.covered(.feature("library.filter"), via: .key)

                    try app.clickButton("library.filter.attribute")
                    try app.wait("the Attribute section") { model in
                        model.libraryFilters?.filter.sections.contains(.attribute) == true
                    }
                    try app.clickButton("library.filter.unpicked-moments")
                    try app.wait("its Moment button to take the term out") { model in
                        model.libraryFilters?.filter.text.isEmpty == true && model.items.count == all.count
                    }
                    try app.clickButton("library.filter.unpicked-moments")
                    try app.wait("and to put it back") { model in
                        model.libraryFilters?.filter.text == "is:unpicked-moment"
                            && Set(model.items.map(\.name)) == unpicked[0]
                    }
                    app.covered(.feature("library.filter"), via: .mouse)

                    try app.choose(.groupByMoment)
                    for _ in 0 ..< MomentSetting.loosest {
                        try app.choose(.looserMoments)
                    }
                    try app.wait("the photos of the moments without a pick, four steps looser", timeout: 20) { model in
                        model.libraryViews.looseness == MomentSetting.loosest
                            && Set(model.items.map(\.name)) == unpicked[1]
                    }
                    app.covered(.feature("library.filter"), via: .menu)
                    try app.main { model in
                        model.setGroupKey(.ungrouped)
                        model.setLooseness(0)
                    }
                }
            }
        }

        /// The photos of the grid's moments without a pick, by name, as the toolbar counts them: from their badges.
        @MainActor private static func unpickedNames(_ model: EditorModel) -> Set<String> {
            guard let list = model.gridGroups.list else { return [] }
            let picks = model.gridGroups.picks
            var names = Set<String>()
            for group in list.groups.indices where group < picks.count && picks[group] == 0 {
                for id in list.groups.photos(ofGroup: group) {
                    if let url = model.library.url(ofPhoto: id) {
                        names.insert(url.lastPathComponent)
                    }
                }
            }
            return names
        }
    }

    extension FilterScenarios {
        static let damaged = Scenario(
            "library.filter-damaged",
            "is:damaged, completed with Tab in the filter bar's text or chosen with the Attribute section's Damaged "
                + "button, shows the folder's damaged files, as Library Health lists them",
            claims: [.feature("library.filter")],
        ) { app in
            let scratch = try SourcesScratch(app, photos: ["A.jpg", "B.jpg"], empty: ["Empty.jpg"])
            defer { app.removeScratch(scratch) }
            try scratch.index(app)
            defer { try? app.resetFilter() }
            try app.main { $0.libraryFilters?.setFilter(LibraryFilter()) }
            if try !app.main({ $0.libraryFilters?.isBarShown ?? false }) {
                try app.press(.toggleFilterBar)
            }
            try app.wait("the filter bar's text to take the keyboard") { _ in
                (Views.editorWindow?.firstResponder as? NSTextView)?.delegate is NSTextField
            }
            try app.typeQuery("is:dam")
            try app.wait("the damaged files offered, with the folder's one") { model in
                model.libraryFilters?.completions.first.map { $0.text == "is:damaged " && $0.count == 1 } == true
            }
            try app.pressInWindow(KeyCombo(.tab))
            try app.wait("Tab to take it, and the empty file alone", timeout: 20) { model in
                model.libraryFilters?.filter.text == "is:damaged " && model.items.map(\.name) == ["Empty.jpg"]
            }
            app.covered(.feature("library.filter"), via: .key)

            try app.clickButton("library.filter.attribute")
            try app.wait("the Attribute section") { model in
                model.libraryFilters?.filter.sections.contains(.attribute) == true
            }
            try app.clickButton("library.filter.damaged")
            try app.wait("its Damaged button to take the term out") { model in
                model.libraryFilters?.filter.text.isEmpty == true && model.items.count == 3
            }
            try app.clickButton("library.filter.damaged")
            try app.wait("and to put it back") { model in
                model.libraryFilters?.filter.text == "is:damaged" && model.items.map(\.name) == ["Empty.jpg"]
            }
            app.covered(.feature("library.filter"), via: .mouse)
        }
    }
#endif
