import AppKit
import DeskLinkCore
import SwiftUI
import UniformTypeIdentifiers

/// Background queue Finder uses to ask for promised (downloaded) files.
private let filePromiseQueue: OperationQueue = {
    let q = OperationQueue()
    q.qualityOfService = .userInitiated
    return q
}()

extension NSPasteboard.PasteboardType {
    static let deskLinkRef = NSPasteboard.PasteboardType(FileRef.pasteboardType)
}

/// Actions the table forwards to SwiftUI.
struct FileTableActions {
    var open: (FileItem) -> Void
    var drop: ([FileRef], String, Bool) -> Void
    var rename: (FileItem) -> Void
    var delete: ([FileItem]) -> Void
    var newFolder: () -> Void
    var goUp: () -> Void
    var download: ([FileItem]) -> Void
    var focus: () -> Void
    var promise: (FileRef, URL, @escaping (Error?) -> Void) -> Void
}

/// Finder-style list backed by NSTableView: multi-select, sortable columns, type-to-select,
/// drag out (file URLs for Mac items, file promises for desktop items) and drop in (from Finder,
/// other tabs/panes, or onto a folder row).
struct FileTableView: NSViewRepresentable {
    let tab: BrowserTab
    let items: [FileItem]
    let actions: FileTableActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = FileNSTableView()
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.allowsColumnReordering = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.rowHeight = 22
        table.intercellSpacing = NSSize(width: 6, height: 2)

        for (id, title, width, minW) in [("name", "Name", 340.0, 160.0), ("modified", "Date Modified", 170.0, 110.0),
                                         ("size", "Size", 80.0, 60.0), ("kind", "Kind", 150.0, 80.0)] {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            col.minWidth = minW
            col.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            if id == "size" { col.headerCell.alignment = .right }
            table.addTableColumn(col)
        }
        table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]

        let c = context.coordinator
        c.table = table
        table.dataSource = c
        table.delegate = c
        table.target = c
        table.doubleAction = #selector(Coordinator.doubleClicked)
        table.registerForDraggedTypes([.deskLinkRef, .fileURL])
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)
        table.draggingDestinationFeedbackStyle = .regular
        table.onKey = { [weak c] e in c?.handleKey(e) ?? false }
        table.onMouseDown = { [weak c] in c?.parent.actions.focus() }
        let menu = NSMenu()
        menu.delegate = c
        table.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        c.apply(items: items, selection: tab.selection, force: true)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(items: items, selection: tab.selection, force: false)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate,
                             NSFilePromiseProviderDelegate {
        var parent: FileTableView
        weak var table: FileNSTableView?
        private(set) var rows: [FileItem] = []
        private var sourceItems: [FileItem] = []
        private var applyingSelection = false

        private static let dateFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            f.doesRelativeDateFormatting = true
            return f
        }()

        private var iconCache: [String: NSImage] = [:]

        init(_ parent: FileTableView) { self.parent = parent }

        // MARK: Data

        func apply(items: [FileItem], selection: Set<String>, force: Bool) {
            guard let table else { return }
            if force || items != sourceItems {
                sourceItems = items
                rows = sorted(items)
                table.reloadData()
            }
            let wanted = IndexSet(rows.indices.filter { selection.contains(rows[$0].path) })
            if wanted != table.selectedRowIndexes {
                applyingSelection = true
                table.selectRowIndexes(wanted, byExtendingSelection: false)
                applyingSelection = false
                if let first = wanted.first { table.scrollRowToVisible(first) }
            }
        }

        private func sorted(_ items: [FileItem]) -> [FileItem] {
            let d = table?.sortDescriptors.first
            let key = d?.key ?? "name", asc = d?.ascending ?? true
            return items.sorted { a, b in
                let ordered: Bool
                switch key {
                case "modified":
                    if a.modified == b.modified { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
                    ordered = (a.modified ?? .distantPast) < (b.modified ?? .distantPast)
                case "size":
                    let sa = a.isDir ? -1 : a.size, sb = b.isDir ? -1 : b.size
                    if sa == sb { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
                    ordered = sa < sb
                case "kind":
                    if a.kind == b.kind { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
                    ordered = a.kind.localizedStandardCompare(b.kind) == .orderedAscending
                default:
                    ordered = a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
                return asc ? ordered : !ordered
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            let selected = Set(tableView.selectedRowIndexes.map { rows[$0].path })
            rows = sorted(sourceItems)
            tableView.reloadData()
            apply(items: sourceItems, selection: selected, force: false)
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let col = tableColumn, row < rows.count else { return nil }
            let item = rows[row]
            let id = col.identifier
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? makeCell(id)
            switch id.rawValue {
            case "name":
                cell.textField?.stringValue = item.name
                cell.imageView?.image = icon(for: item)
                cell.textField?.textColor = item.isHidden ? .secondaryLabelColor : .labelColor
            case "modified":
                cell.textField?.stringValue = item.modified.map { Self.dateFormatter.string(from: $0) } ?? "--"
            case "size":
                cell.textField?.stringValue = item.isDir ? "--"
                    : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
            default:
                cell.textField?.stringValue = item.isSymlink ? "Alias (\(item.kind))" : item.kind
            }
            return cell
        }

        private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = id
            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = .byTruncatingMiddle
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            cell.textField = text
            if id.rawValue == "name" {
                let img = NSImageView()
                img.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(img)
                cell.imageView = img
                NSLayoutConstraint.activate([
                    img.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    img.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    img.widthAnchor.constraint(equalToConstant: 18),
                    img.heightAnchor.constraint(equalToConstant: 18),
                    text.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 6),
                ])
            } else {
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2).isActive = true
                text.textColor = .secondaryLabelColor
                if id.rawValue == "size" { text.alignment = .right }
            }
            NSLayoutConstraint.activate([
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        private func icon(for item: FileItem) -> NSImage {
            if parent.tab.location == .mac {
                return NSWorkspace.shared.icon(forFile: item.path)
            }
            let ext = item.isDir ? "/" : (item.name as NSString).pathExtension.lowercased()
            if let cached = iconCache[ext] { return cached }
            let type: UTType = item.isDir ? .folder : (UTType(filenameExtension: ext) ?? .data)
            let img = NSWorkspace.shared.icon(for: type)
            iconCache[ext] = img
            return img
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            tableColumn?.identifier.rawValue == "name" ? rows[row].name : nil
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applyingSelection, let table else { return }
            let sel = Set(table.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0].path : nil })
            if sel != parent.tab.selection { parent.tab.selection = sel }
        }

        private var selectedItems: [FileItem] {
            guard let table else { return [] }
            return table.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0] : nil }
        }

        @objc func doubleClicked() {
            guard let table, table.clickedRow >= 0, table.clickedRow < rows.count else { return }
            parent.actions.open(rows[table.clickedRow])
        }

        func handleKey(_ e: NSEvent) -> Bool {
            let cmd = e.modifierFlags.contains(.command)
            switch e.keyCode {
            case 125 where cmd, 31 where cmd:            // ⌘↓, ⌘O
                selectedItems.forEach(parent.actions.open); return true
            case 126 where cmd:                           // ⌘↑
                parent.actions.goUp(); return true
            case 51 where cmd:                            // ⌘⌫
                let s = selectedItems
                if !s.isEmpty { parent.actions.delete(s) }
                return true
            case 36, 76:                                  // Return → rename (Finder behaviour)
                if selectedItems.count == 1 { parent.actions.rename(selectedItems[0]) }
                return true
            default:
                return false
            }
        }

        // MARK: Context menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table else { return }
            let clicked = table.clickedRow
            if clicked >= 0, !table.selectedRowIndexes.contains(clicked) {
                table.selectRowIndexes([clicked], byExtendingSelection: false)
            }
            let sel = clicked >= 0 ? selectedItems : []
            let remote = parent.tab.location != .mac
            if !sel.isEmpty {
                menu.addItem(item("Open", #selector(menuOpen)))
                if remote { menu.addItem(item("Download to Downloads", #selector(menuDownload))) }
                else { menu.addItem(item("Show in Finder", #selector(menuReveal))) }
                menu.addItem(.separator())
                if sel.count == 1 { menu.addItem(item("Rename…", #selector(menuRename))) }
                menu.addItem(item(sel.count == 1 ? "Copy Path" : "Copy Paths", #selector(menuCopyPath)))
                menu.addItem(.separator())
                menu.addItem(item(remote ? "Delete Permanently…" : "Move to Trash", #selector(menuDelete)))
                menu.addItem(.separator())
            }
            menu.addItem(item("New Folder", #selector(menuNewFolder)))
        }

        private func item(_ title: String, _ sel: Selector) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            i.target = self
            return i
        }

        @objc private func menuOpen() { selectedItems.forEach(parent.actions.open) }
        @objc private func menuDownload() { parent.actions.download(selectedItems) }
        @objc private func menuReveal() {
            NSWorkspace.shared.activateFileViewerSelecting(selectedItems.map { URL(fileURLWithPath: $0.path) })
        }
        @objc private func menuRename() { if let i = selectedItems.first { parent.actions.rename(i) } }
        @objc private func menuDelete() { parent.actions.delete(selectedItems) }
        @objc private func menuNewFolder() { parent.actions.newFolder() }
        @objc private func menuCopyPath() {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(selectedItems.map(\.path).joined(separator: "\n"), forType: .string)
        }

        // MARK: Drag source

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard row < rows.count else { return nil }
            let item = rows[row]
            let ref = FileRef(location: parent.tab.location, path: item.path, isDir: item.isDir)
            if ref.location == .mac {
                let pb = NSPasteboardItem()
                pb.setString(URL(fileURLWithPath: item.path).absoluteString, forType: .fileURL)
                pb.setData(ref.encoded(), forType: .deskLinkRef)
                return pb
            }
            let type: UTType = item.isDir ? .folder
                : (UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data)
            let p = RemoteFilePromiseProvider(fileType: type.identifier, delegate: self)
            p.ref = ref
            return p
        }

        nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
            (filePromiseProvider as? RemoteFilePromiseProvider)?.ref?.name ?? "file"
        }

        nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
                                 completionHandler: @escaping (Error?) -> Void) {
            guard let ref = (filePromiseProvider as? RemoteFilePromiseProvider)?.ref else {
                completionHandler(FSError("Nothing to copy")); return
            }
            // Block this (background) promise queue until the download is done, so Finder waits.
            let done = DispatchSemaphore(value: 0)
            var result: Error?
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.parent.actions.promise(ref, url) { err in result = err; done.signal() }
                }
            }
            done.wait()
            completionHandler(result)
        }

        nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { filePromiseQueue }

        // MARK: Drop target

        private func refs(from pb: NSPasteboard) -> [FileRef] {
            (pb.pasteboardItems ?? []).compactMap { item in
                if let d = item.data(forType: .deskLinkRef), let r = FileRef.decode(d) { return r }
                if let s = item.string(forType: .fileURL), let u = URL(string: s), u.isFileURL {
                    var dir: ObjCBool = false
                    FileManager.default.fileExists(atPath: u.path, isDirectory: &dir)
                    return FileRef(location: .mac, path: u.standardizedFileURL.path, isDir: dir.boolValue)
                }
                return nil
            }
        }

        private func destination(row: Int, op: NSTableView.DropOperation) -> String? {
            if op == .on, row >= 0, row < rows.count, rows[row].isDir { return rows[row].path }
            return nil
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            let here = parent.tab.path
            guard !here.isEmpty else { return [] }
            let dest: String
            if let d = destination(row: row, op: dropOperation) {
                dest = d
            } else {
                tableView.setDropRow(-1, dropOperation: .on)
                dest = here
            }
            let refs = refs(from: info.draggingPasteboard)
            let loc = parent.tab.location
            guard !refs.isEmpty else { return [] }
            if refs.allSatisfy({ $0.location == loc && $0.parent == PosixPath.normalize(dest) }) { return [] }
            if refs.contains(where: { $0.location == loc && $0.isDir && PosixPath.isSelfOrDescendant(dest, of: $0.path) }) {
                return []
            }
            let forceCopy = NSEvent.modifierFlags.contains(.option)
            let sameLoc = refs.allSatisfy { $0.location == loc }
            return sameLoc && !forceCopy ? .move : .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            let dest = destination(row: row, op: dropOperation) ?? parent.tab.path
            let refs = refs(from: info.draggingPasteboard)
            guard !refs.isEmpty else { return false }
            parent.actions.focus()
            parent.actions.drop(refs, dest, NSEvent.modifierFlags.contains(.option))
            return true
        }
    }
}

final class FileNSTableView: NSTableView {
    var onKey: ((NSEvent) -> Bool)?
    var onMouseDown: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onMouseDown?()
        super.rightMouseDown(with: event)
    }
}

/// File promise that also carries a DeskLink reference, so drops inside DeskLink transfer
/// directly (desktop → desktop, desktop → Mac tab) without going through Finder.
final class RemoteFilePromiseProvider: NSFilePromiseProvider, @unchecked Sendable {
    nonisolated(unsafe) var ref: FileRef?

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [.deskLinkRef]
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type == .deskLinkRef { return ref?.encoded() }
        return super.pasteboardPropertyList(forType: type)
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == .deskLinkRef ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }
}
