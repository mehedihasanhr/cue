#if DEBUG
import AppKit
import DictationKit
import os
import WebKit

/// `cue://debug/…` — drives the task dashboard and its editor from a script, so their
/// behaviour can be checked on screen without a person at the keyboard. Debug builds
/// only; a release build has none of it.
///
///     cue://debug/open?index=0&page=1       a task in the dashboard (as a page, or the peek)
///     cue://debug/delete?title=Test          a task a test made, by its exact title
///     cue://debug/focus?block=2&at=end      the caret into a block
///     cue://debug/type?text=Hello           typed into whatever has the caret, key by key
///     cue://debug/key?name=return           return, up, down, left, right, backspace, esc, tab
///     cue://debug/hover?block=1             a block's margin handles shown
///     cue://debug/menu?block=1              a block's actions menu opened
///     cue://debug/size?width=1400&height=1000   the key window resized
///     cue://debug/markdown                  the editor's Markdown written to ~/Pictures/Cue Debug/markdown.md
///     cue://debug/note?index=0&page=1       the notes dashboard with that note open
///     cue://debug/wheel[?hovered=record]    the quick wheel on screen, a segment lit
///     cue://debug/image-frame[?off=1]       holds every image's resize frame open
///     cue://debug/sort?column=priority      a table heading clicked (again: the other way, then off)
///     cue://debug/sidebar?folded=a,b        sidebar folders and sections folded (ids, section.projects)
///     cue://debug/image-drop?from=2.1&to=4&slot=0   the 2nd image of block 2 dragged beside block 4's
///                                            images at slot 0 (from=2 drags the whole block; no slot:
///                                            above block `to`, below=1 under it) → blocks.txt
///     cue://debug/test-image?file=a.png     a picture in Cue Debug kept as a task image → its
///                                            Markdown in test-image.txt; remove=cue://x.png deletes one
///     cue://debug/blocks?select=all          blocks picked across lines (select=1-3, or none);
///                                            copy=1 copies them, delete=1 deletes them → blocks.txt
///     cue://debug/select?project=Name&index=0,2  the task page on a project (or list=archived,
///                                            layout=board), the tasks shown at
///                                            those places picked (as ⌘-click), shift=4 a run to there
///                                            (as ⇧-click), action=all|none; bulk=status:review,
///                                            priority:high, move:none, archive, unarchive, delete
///                                            changes them all → picked list in select.txt
///     cue://debug/snapshot?name=a           the Tasks window drawn to ~/Pictures/Cue Debug/a.png
///                                            (window=pinned draws the newest pinned capture instead,
///                                             window=notes the notes dashboard)
///     cue://debug/pin?index=0                the nth capture (newest first) pinned to the screen
///     cue://debug/pinned?action=edit         a pinned capture's own button: close, edit, copy, ghost
///     cue://debug/dictation                  what dictation is set to → ~/Pictures/Cue Debug/dictation.txt
///                                            (engine=whisper|apple, model=<id> and download=<id> set it first)
///     cue://debug/dictate?action=start       voice typing as if the talk key were held (handsfree=1: tapped);
///                                            action=stop lets go (clip=a.aiff: that file in Cue Debug is
///                                            heard instead of the microphone), action=cancel is Esc
///     cue://debug/throw                      raises an exception, to check it is caught and logged
///     cue://debug/island?tab=captures        the island opened on a tab, so its panel is on screen
///     cue://debug/floating                   the floating library panel opened
///     cue://debug/pick?index=0,2             the island panel's cards picked, as ⌘-click picks them
///     cue://debug/picks                      what is picked, and what a copy would carry, to picks.txt
///     cue://debug/copy-picks                 the picks copied, and what landed on the pasteboard, to copied.txt
@MainActor
enum DebugCommands {
    static func handles(_ url: URL) -> Bool { url.scheme == "cue" && url.host == "debug" }

    /// A line or two for a test to read, in ~/Pictures/Cue Debug.
    private static func write(report: String, to name: String) {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? report.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    static func run(_ url: URL, tasks: TaskStore, notes: NoteStore, createTask: (TaskSeed) -> Void = { _ in },
                    pinCapture: (Int) -> Void = { _ in }, openIsland: (IslandTab?) -> Void = { _ in },
                    openFloatingPanel: @escaping () -> Void = {}, openNote: (Note, Bool) -> Void = { _, _ in },
                    showWheel: (QuickAction?, Bool) -> Void = { _, _ in },
                    openTask: (TaskItem, Bool) -> Void) {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        let model = BlockEditorModel.current
        func block(_ key: String = "block") -> DocBlock? {
            guard let model, let index = Int(query[key] ?? ""), model.blocks.indices.contains(index) else { return nil }
            return model.blocks[index]
        }
        // The Tasks window whether or not it is key (a sleeping display has no key window).
        // `window=panel`: the floating task form instead.
        let window: NSWindow? = switch query["window"] {
        case "panel": NSApp.windows.first { $0 is QuickTaskPanel && $0.isVisible }
        case "pinned": PinnedCaptureWindow.debugWindows.last
        case "notes": NSApp.windows.first { $0.title == "Cue Notes" && $0.isVisible }
        case "player": NSApp.windows.first { $0.title == "Cue Mini Player" && $0.isVisible }
        case "wheel": NSApp.windows.first { $0.title == "Cue Quick Wheel" && $0.isVisible }
        case "settings": NSApp.windows.first { $0.windowController is SettingsWindowController && $0.isVisible }
        default: NSApp.windows.first { $0.title == "Cue Tasks" && $0.isVisible } ?? NSApp.keyWindow
        }
        let responder = window?.firstResponder

        switch url.path {
        case "/note":
            // The notes dashboard with one note open: in the peek, or `page=1` as a page.
            let index = Int(query["index"] ?? "0") ?? 0
            guard notes.notes.indices.contains(index) else { return }
            openNote(notes.notes[index], query["page"] == "1")
        case "/open":
            let index = Int(query["index"] ?? "0") ?? 0
            #if DEBUG
            // A negative index closes whatever is open, for a clear look at the table.
            if index < 0 { TaskDashboardModel.current?.closePeek(); return }
            #endif
            guard tasks.tasks.indices.contains(index) else { return }
            let start = Date()
            openTask(tasks.tasks[index], query["page"] == "1")
            // How long the main thread is held: the next turns of the run loop after the
            // open (layout and drawing included), written for a script to read.
            DispatchQueue.main.async {
                DispatchQueue.main.async {
                    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try? String(format: "%.0f ms", Date().timeIntervalSince(start) * 1000).write(to: folder.appendingPathComponent("open-time.txt"), atomically: true, encoding: .utf8)
                }
            }
        case "/stall":
            // The longest the main thread goes without a turn over the next 1.5 s: what a
            // person would see as a hitch. Written to ~/Pictures/Cue Debug/stall.txt.
            var last = Date(), worst: TimeInterval = 0
            let end = Date().addingTimeInterval(1.5)
            Timer.scheduledTimer(withTimeInterval: 0.005, repeats: true) { timer in
                let now = Date()
                worst = max(worst, now.timeIntervalSince(last))
                last = now
                guard now > end else { return }
                timer.invalidate()
                let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
                try? String(format: "%.0f ms", worst * 1000).write(to: folder.appendingPathComponent("stall.txt"), atomically: true, encoding: .utf8)
            }
        case "/delete":
            // A task made by a test, by its exact title.
            guard let title = query["title"] else { return }
            for task in tasks.tasks where task.title == title { tasks.delete(task) }
        case "/focus":
            guard let model, let block = block() else { return }
            model.focus(block.id, query["at"] == "start" ? .start : .end)
        case "/type":
            guard let view = responder as? NSTextView else { return }
            for character in query["text"] ?? "" {
                view.insertText(String(character), replacementRange: view.selectedRange())
            }
        case "/key":
            guard let view = responder as? NSResponder else { return }
            let selector: Selector? = switch query["name"] {
            case "return": #selector(NSResponder.insertNewline(_:))
            case "up": #selector(NSResponder.moveUp(_:))
            case "down": #selector(NSResponder.moveDown(_:))
            case "left": #selector(NSResponder.moveLeft(_:))
            case "right": #selector(NSResponder.moveRight(_:))
            case "backspace": #selector(NSResponder.deleteBackward(_:))
            case "esc": #selector(NSResponder.cancelOperation(_:))
            case "tab": #selector(NSResponder.insertTab(_:))
            case "selectall": #selector(NSResponder.selectAll(_:))
            case "linebreak": #selector(NSResponder.insertLineBreak(_:))
            case "copy": #selector(NSText.copy(_:))
            default: nil
            }
            if let selector { view.doCommand(by: selector) }
        case "/drag-preview":
            let index = Int(query["index"] ?? "0") ?? 0
            guard tasks.tasks.indices.contains(index),
                  let image = debugDragPreview(store: tasks, task: tasks.tasks[index], look: query["look"] == "row" ? .row : .card),
                  let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? png.write(to: folder.appendingPathComponent("\(query["name"] ?? "drag").png"))
        case "/table":
            // How the next table drawn opens: hovered at a cell, a menu open, a cell edited.
            func cell(_ key: String) -> TableBlockView.Cell? {
                let parts = (query[key] ?? "").split(separator: ",").compactMap { Int($0) }
                return parts.count == 2 ? TableBlockView.Cell(row: parts[0], column: parts[1]) : nil
            }
            let menu: TableBlockView.OpenMenu? = switch query["menu"] {
            case "row": cell("hover").map { .row($0.row) }
            case "column": cell("hover").map { .column($0.column) }
            case "cell": cell("edit").map { .cell($0) }
            default: nil
            }
            TableBlockView.debugState = query.isEmpty ? nil : (cell("hover"), menu, cell("edit"))
        case "/keyevent":
            // A key press as the keyboard makes it, through the app's own routing
            // (key window, then the main menu): `chars=v&cmd=1` is ⌘V.
            guard let window, let characters = query["chars"] else { return }
            let flags: NSEvent.ModifierFlags = query["cmd"] == "1" ? .command : []
            let codes: [String: UInt16] = ["v": 9, "c": 8, "x": 7, "a": 0, "z": 6]
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, characters: characters,
                                                   charactersIgnoringModifiers: characters, isARepeat: false, keyCode: codes[characters] ?? 0) else { continue }
                NSApp.sendEvent(event)
            }
        case "/seed-task":
            // What "Create Task" in the editor (or "Create as Task" on a card) does, with a test picture.
            let image = NSImage(size: NSSize(width: 360, height: 180), flipped: false) { rect in
                NSColor.systemIndigo.setFill(); rect.fill()
                NSString("EDITED CAPTURE").draw(at: NSPoint(x: 70, y: 80), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 26), .foregroundColor: NSColor.white])
                return true
            }
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let png = ImageEncoding.png(cg) else { return }
            createTask(.image(png))
        case "/floating":
            // The floating library panel opened (it closes the moment anything else takes
            // the keyboard, so drive it from this one URL). Its glass hosting view draws
            // blank through `cacheDisplay`, so there is no snapshot of it.
            openFloatingPanel()
        case "/dictation":
            if let engine = query["engine"].flatMap(AppPreferences.DictationEngine.init(rawValue:)) {
                DictationService.preferences?.dictationEngine = engine
            }
            if let id = query["model"] { DictationService.preferences?.dictationWhisperModel = id.isEmpty ? nil : id }
            if let model = query["download"].flatMap(WhisperModel.named) { DictationService.shared.download(model) }
            // What dictation is set to, inside the sandbox where a test cannot look.
            write(report: """
            \(VoiceTyping.shared.debugSummary)
            \(DictationService.shared.debugSummary)
            """, to: "dictation.txt")
        case "/dictate":
            // clip=<name>: a file in ~/Pictures/Cue Debug heard instead of the microphone.
            let clip = query["clip"].map { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug/\($0)") }
            VoiceTyping.shared.debugDictate(query["action"] ?? "", handsFree: query["handsfree"] == "1", clip: clip)
        case "/throw":
            // Checks the net under AppKit's drawing exceptions: this one should be
            // written to the log by CueApplication and leave Cue running.
            NSException(name: .internalInconsistencyException, reason: "cue://debug/throw", userInfo: nil).raise()
        case "/island":
            // The island expanded, so `IslandPanel` — and the picks below — are on screen.
            openIsland(query["tab"].flatMap { IslandTab(rawValue: $0) })
        case "/pin":
            // The nth capture (newest first) pinned to the screen, as "Pin to Screen" does.
            pinCapture(Int(query["index"] ?? "0") ?? 0)
        case "/pinned":
            // One of the pinned window's own buttons, on the newest pinned capture.
            PinnedCaptureWindow.debugWindows.last?.debugRun(query["action"] ?? "")
            let frames = PinnedCaptureWindow.debugWindows.map { window in
                let frame = window.frame
                return "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)) alpha \(String(format: "%.2f", window.alphaValue)) clicks \(window.ignoresMouseEvents ? "off" : "on")"
            }
            let visible = (NSScreen.main?.visibleFrame ?? .zero)
            write(report: """
            pinned: \(frames.count)
            screen: \(Int(visible.minX)),\(Int(visible.minY)) \(Int(visible.width))x\(Int(visible.height))
            \(frames.joined(separator: "\n"))
            """, to: "pinned.txt")
        case "/pick":
            // The island panel's cards picked by their place in the open tab (from 0).
            let places = (query["index"] ?? "").split(separator: ",").compactMap { Int($0) }
            IslandPicks.debugPick?(places)
            write(report: IslandPicks.debugReport?() ?? "no panel", to: "picks.txt")
        case "/picks":
            write(report: IslandPicks.debugReport?() ?? "no panel", to: "picks.txt")
        case "/copy-picks":
            let before = IslandPicks.debugReport?() ?? "no panel"
            IslandPicks.debugCopy?()
            let pasteboard = NSPasteboard.general
            let files = (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).map(\.path)
            let report = """
            \(before)
            --- pasteboard ---
            types: \(pasteboard.types?.map(\.rawValue).joined(separator: ", ") ?? "")
            files:
            \(files.joined(separator: "\n"))
            string:
            \(pasteboard.string(forType: .string) ?? "")
            """
            write(report: report, to: "copied.txt")
        case "/clipboard-text":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(query["text"] ?? "", forType: .string)
        case "/clipboard-image":
            // A capture's way onto the clipboard: a promised PNG of a test picture.
            let image = NSImage(size: NSSize(width: 240, height: 120), flipped: false) { rect in
                NSColor.systemTeal.setFill(); rect.fill()
                NSString("TEST CAPTURE").draw(at: NSPoint(x: 40, y: 50), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white])
                return true
            }
            if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { Clipboard.copy(cg) }
        case "/panel-text":
            // What the floating task form holds, written out.
            func editors(in view: NSView) -> [NSTextView] { (view as? NSTextView).map { [$0] } ?? [] + view.subviews.flatMap(editors) }
            guard let content = window?.contentView else { return }
            let text = editors(in: content).map { ($0 as? RichTextView)?.markdown ?? $0.string }.joined(separator: "\n---\n")
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? text.write(to: folder.appendingPathComponent("panel-text.txt"), atomically: true, encoding: .utf8)
        case "/icon-catalog":
            // What the icon picker has to offer, read inside the sandbox as the picker reads it.
            IconCatalog.shared.load()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                let catalog = IconCatalog.shared
                let report = """
                loaded: \(catalog.loaded)
                symbols: \(catalog.symbols.count)
                emoji: \(catalog.emoji.count)
                search "calendar": \(catalog.symbols.filter { $0.contains("calendar") }.prefix(6).joined(separator: ", "))
                search emoji "rocket": \(catalog.emoji.filter { $0.name.contains("rocket") }.map(\.character).joined())
                search emoji "heart": \(catalog.emoji.filter { $0.name.contains("heart") }.prefix(12).map(\.character).joined())
                """
                let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? report.write(to: folder.appendingPathComponent("icons.txt"), atomically: true, encoding: .utf8)
            }
        case "/hover":
            model?.hoveredID = block()?.id
        case "/menu":
            model?.menuID = block()?.id
        case "/size":
            guard let window, let width = Double(query["width"] ?? ""), let height = Double(query["height"] ?? "") else { return }
            var frame = window.frame
            frame.origin.y += frame.height - height
            frame.size = CGSize(width: width, height: height)
            window.setFrame(frame, display: true)
        case "/scroll":
            // The tallest scroll view in the window (the page), scrolled to `y`.
            func scrollViews(in view: NSView) -> [NSScrollView] {
                (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(scrollViews)
            }
            guard let content = window?.contentView, let y = Double(query["y"] ?? "") else { return }
            let page = scrollViews(in: content).filter { ($0.documentView?.frame.height ?? 0) > $0.frame.height }
                .max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
            page?.contentView.scroll(to: NSPoint(x: 0, y: y))
            page.map { $0.reflectScrolledClipView($0.contentView) }
        case "/wheel":
            // The quick wheel on screen, optionally with one segment lit.
            showWheel(QuickAction(rawValue: query["hovered"] ?? ""), query["hub"] == "1")
        case "/sort":
            // A table heading clicked, as the button does it: cue://debug/sort?column=priority
            // (again for the other way, a third time for no sort), or ?off=1 to clear it.
            guard let model = TaskDashboardModel.current else { return }
            if query["off"] == "1" {
                model.sort = nil
            } else if let column = TaskColumn(rawValue: query["column"] ?? "") {
                model.sort = TaskSort.next(after: model.sort, column: column)
            }
            write(report: model.sort.map { "\($0.column.rawValue) \($0.descending ? "descending" : "ascending")" } ?? "none", to: "sort.txt")
        case "/select":
            guard let model = TaskDashboardModel.current else { return }
            if let name = query["project"], let project = tasks.projects.first(where: { $0.name == name }) {
                model.selection = .project(project.id)
            }
            if let list = query["list"].flatMap({ TaskDashboardSelection(rawValue: "list:" + $0) }) { model.selection = list }
            if let layout = query["layout"].flatMap(TaskDashboardModel.Layout.init(rawValue:)) { model.layout = layout }
            let order = model.visibleOrder
            for index in (query["index"] ?? "").split(separator: ",").compactMap({ Int($0) }) where order.indices.contains(index) {
                model.toggleSelected(order[index])
            }
            if let index = query["shift"].flatMap(Int.init), order.indices.contains(index) { model.extendSelection(to: order[index]) }
            switch query["action"] {
            case "all": model.selectAll()
            case "none": model.clearSelection()
            default: break
            }
            let picked = tasks.tasks.filter { model.isSelected($0.id) }
            if let bulk = query["bulk"] {
                let parts = bulk.split(separator: ":", maxSplits: 1).map(String.init)
                switch parts[0] {
                case "status": TaskStatus(rawValue: parts[1]).map { status in picked.forEach { tasks.setStatus(status, for: $0) } }
                case "priority": TaskPriority(rawValue: parts[1]).map { priority in picked.forEach { tasks.setPriority(priority, for: $0) } }
                case "move": tasks.move(picked, to: tasks.projects.first { $0.name == parts[1] }?.id)
                case "archive", "unarchive": picked.forEach { tasks.setArchived(parts[0] == "archive", for: $0) }
                case "delete":
                    model.clearSelection()
                    tasks.delete(.tasks(picked))
                default: break
                }
            }
            // Read after the page has laid out again (a change can take tasks off it).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                let titles = model.visibleOrder.map { id in
                    (model.isSelected(id) ? "[x] " : "[ ] ") + (tasks.tasks.first { $0.id == id }?.title ?? "?")
                }
                write(report: titles.joined(separator: "\n"), to: "select.txt")
            }
        case "/delete-project":
            // An empty project a test made, by its exact name.
            if let project = tasks.projects.first(where: { $0.name == query["name"] }), tasks.tasks(in: project.id).isEmpty {
                tasks.deleteProject(project)
            }
        case "/undo":
            // Edit › Undo (⌘Z) as the menu sends it, down the responder chain; redo=1 for Redo.
            let line = (responder as? NSResponder)?.undoManager
            write(report: "\(type(of: responder as Any)) · line: \(line.map { $0.canUndo ? "can undo" : "nothing" } ?? "none") · window: \(window?.undoManager?.canUndo == true ? "can undo" : "nothing") · same: \(line === window?.undoManager)", to: "undo.txt")
            // To the view with the caret (a window in the background is not key, so the
            // app's own search for a target would miss it), else as the menu sends it.
            let action = NSSelectorFromString(query["redo"] == "1" ? "redo:" : "undo:")
            if (responder as? NSResponder)?.tryToPerform(action, with: nil) != true { NSApp.sendAction(action, to: nil, from: nil) }
        case "/insert-image":
            // An image put in at the caret, as a paste or a drop puts one: cue://debug/insert-image?source=cue://x.png
            (responder as? RichTextView)?.insertBlock(markdown: "![image](\(query["source"] ?? ""))")
        case "/test-image":
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
            if let source = query["remove"], let file = tasks.imageURL(for: source) {
                try? FileManager.default.removeItem(at: file)
                write(report: "removed \(source)", to: "test-image.txt")
            } else if let name = query["file"], let data = try? Data(contentsOf: folder.appendingPathComponent(name)) {
                write(report: tasks.saveImage(data) ?? "not saved", to: "test-image.txt")
            }
        case "/image-drop", "/blocks":
            guard let model else { return }
            func id(_ text: String?) -> UUID? {
                text.flatMap { Int($0.split(separator: ".")[0]) }.flatMap { model.blocks.indices.contains($0) ? model.blocks[$0].id : nil }
            }
            if url.path == "/image-drop", let from = query["from"], let source = id(from), let target = id(query["to"]) {
                let parts = from.split(separator: ".")
                if parts.count == 2, let index = Int(parts[1]) {
                    model.draggingImage = .init(block: source, index: index)
                } else {
                    model.draggingID = source
                }
                model.dropTarget = .init(id: target, below: query["below"] == "1", slot: query["slot"].flatMap(Int.init))
                model.performDrop()
            }
            switch query["select"] {
            case "all": model.selectAllBlocks()
            case "none": model.clearBlockSelection()
            case let range?:
                let ends = range.split(separator: "-").compactMap { Int($0) }.filter(model.blocks.indices.contains)
                if ends.count == 2 { model.selectBlocks(from: model.blocks[ends[0]].id, to: model.blocks[ends[1]].id) }
            default: break
            }
            if query["copy"] == "1" { model.copySelection() }
            if query["delete"] == "1" { model.deleteSelection() }
            let lines = model.blocks.enumerated().map { index, block in
                (model.selectedBlocks.contains(block.id) ? "[x] " : "[ ] ") + "\(index): " + BlockMarkdown.serialize([block])
            }
            write(report: lines.joined(separator: "\n"), to: "blocks.txt")
        case "/sidebar":
            // The task window's sidebar folded (collapsed=1) or not, for a snapshot.
            TaskDashboardModel.current?.sidebarCollapsed = query["collapsed"] == "1"
            // What the sidebar tree folds away: project ids and section.organization /
            // section.projects, comma-separated (folded= with nothing unfolds all).
            if let folded = query["folded"] { UserDefaults.standard.set(folded, forKey: "tasks.sidebar.folded") }
        case "/image-frame":
            // Every image in the editor shows its resize frame, for a snapshot.
            ImageBlockView.debugShowsFrame = query["off"] != "1"
        case "/snapshot":
            // The window drawn into a picture by Cue itself: works with the display asleep.
            guard let view = window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(query["name"] ?? "snapshot").png"))
        case "/snapshot-web":
            // A web view's own drawing (the window snapshot leaves web content blank).
            func webViews(in view: NSView) -> [WKWebView] {
                (view as? WKWebView).map { [$0] } ?? [] + view.subviews.flatMap(webViews)
            }
            guard let content = window?.contentView, let web = webViews(in: content).first else { return }
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
            let name = query["name"] ?? "web"
            web.takeSnapshot(with: nil) { image, _ in
                guard let image, let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
                try? png.write(to: folder.appendingPathComponent("\(name).png"))
            }
        case "/markdown":
            guard let model else { return }
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Cue Debug", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? model.markdown.write(to: folder.appendingPathComponent("markdown.md"), atomically: true, encoding: .utf8)
        default:
            Log.app.notice("Unknown debug command: \(url.absoluteString, privacy: .public)")
        }
    }
}
#endif
