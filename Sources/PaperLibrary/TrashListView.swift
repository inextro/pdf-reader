import AppKit
import PaperMarkLibrary

/// 사이드바 Recently Deleted를 고르면 서재 표 자리에 보이는 휴지통 목록(Finder·Zotero의 휴지통처럼).
/// 지운 논문은 30일 동안 여기 있다가 비워진다. Put Back은 원래 컬렉션과 PDF 자리로 되돌리고,
/// Delete Immediately(⌘⌫, 우클릭)와 Empty Trash는 확인을 받은 뒤 영구 삭제한다(PDF는 macOS 휴지통으로).
/// 휴지통 안에서는 편집·옮기기·태그·참고문헌 복사를 하지 않는다.
final class TrashListView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSMenuItemValidation {
    var query = "" { didSet { if query != oldValue { reload() } } }
    /// 보이는 논문 수가 바뀔 때(창 부제목).
    var onCountChange: ((Int) -> Void)?
    /// Put Back한 논문 id(서재에서 골라 보인다).
    var onPutBack: (([Int64]) -> Void)?

    private var entries: [TrashEntry] = []
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let note = NSTextField(labelWithString: "")
    private let putBackButton = NSButton(title: "Put Back", target: nil, action: nil)
    private let emptyButton = NSButton(title: "Empty Trash…", target: nil, action: nil)
    private let emptyLabel = NSTextField(labelWithString: "Recently Deleted is empty")

    var tableView: NSTableView { table }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for (id, title, width) in [("title", "Title", 340.0), ("authors", "Authors", 100.0), ("year", "Year", 48.0),
                                   ("from", "From", 130.0), ("deleted", "Deleted", 84.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.headerCell.font = .systemFont(ofSize: Style.fontSize - 2)
            column.resizingMask = .userResizingMask
            column.minWidth = id == "title" ? 120 : 40
            table.addTableColumn(column)
        }
        table.style = .inset
        table.rowSizeStyle = .custom
        table.rowHeight = Style.rowHeight + 5
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.dataSource = self
        table.delegate = self
        let menu = NSMenu()
        menu.font = Style.font
        menu.delegate = self
        table.menu = menu
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        note.font = .systemFont(ofSize: Style.fontSize - 2)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        putBackButton.target = self
        putBackButton.action = #selector(putBack(_:))
        emptyButton.target = self
        emptyButton.action = #selector(emptyTrash(_:))
        for button in [putBackButton, emptyButton] { button.controlSize = .small; button.font = .systemFont(ofSize: Style.fontSize - 2) }
        let bar = NSStackView(views: [note, putBackButton, emptyButton])
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)

        emptyLabel.font = .systemFont(ofSize: Style.fontSize + 1)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center

        for view in [bar, scroll, emptyLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            // 툴바 아래부터(창 위쪽은 툴바가 덮는다).
            bar.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            // 오른쪽 정보 패널이 표 위에 겹쳐 놓이므로 안전 영역에 맞춘다.
            bar.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: LibraryStore.didChange, object: nil)
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fitColumns), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        reload()
    }

    /// 제목 열이 남는 너비를 갖는다(서재 표의 fitColumns와 같은 방식: 정보 패널이 겹치는 만큼 contentView가 줄어든다).
    @objc private func fitColumns() {
        let available = scroll.contentView.bounds.width
        guard available > 0, let title = table.tableColumns.first else { return }
        for _ in 0..<2 {
            table.tile()
            guard let last = table.tableColumns.indices.last else { return }
            let over = table.rect(ofColumn: last).maxX + table.rect(ofColumn: 0).minX - available
            guard abs(over) > 0.5 else { return }
            title.width = max(title.minWidth, title.width - over)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func storeChanged() { reload() }

    func reload() {
        let selectedIDs = Set(selected.map(\.id))
        let all = LibraryStore.shared.trashEntries
        let words = query.lowercased().split(separator: " ").map(String.init)
        entries = words.isEmpty ? all : all.filter { entry in
            let text = ([entry.paper.item.title, entry.paper.item.citationKey ?? ""]
                        + entry.paper.item.creators.map(\.family)).joined(separator: " ").lowercased()
            return words.allSatisfy(text.contains)
        }
        table.reloadData()
        table.selectRowIndexes(IndexSet(entries.indices.filter { selectedIDs.contains(entries[$0].id) }), byExtendingSelection: false)
        note.stringValue = "Papers stay here for \(Workspace.trashDays) days, then they are deleted."
        emptyLabel.isHidden = !all.isEmpty
        onCountChange?(entries.count)
        updateButtons()
    }

    private var selected: [TrashEntry] { table.selectedRowIndexes.compactMap { entries.indices.contains($0) ? entries[$0] : nil } }

    /// 우클릭한 줄이 고른 줄 밖이면 그 줄만.
    private var targets: [TrashEntry] {
        let clicked = table.clickedRow
        if clicked >= 0, !table.selectedRowIndexes.contains(clicked), entries.indices.contains(clicked) { return [entries[clicked]] }
        return selected
    }

    private func updateButtons() {
        putBackButton.isEnabled = !selected.isEmpty
        emptyButton.isEnabled = !LibraryStore.shared.trashEntries.isEmpty
    }

    // MARK: 표

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, entries.indices.contains(row) else { return nil }
        let entry = entries[row]
        let item = entry.paper.item
        var tip: String?
        let text: String
        switch column.identifier.rawValue {
        case "title": text = item.title.isEmpty ? "(Untitled)" : item.title
        case "authors": text = Self.authors(item.creators)
        case "year": text = (item.year ?? ZoteroImport.parseDate(item.date).year).map(String.init) ?? ""
        case "from":
            let home = entry.paper.collections.first.map { ($0 as NSString).lastPathComponent } ?? "Unfiled"
            text = entry.reason == .finder ? "\(home) (Finder)" : home
            tip = entry.reason == .finder
                ? "Its folder was deleted in Finder, so its PDF is in the Trash in Finder. Restore the folder there before putting it back to get the PDF."
                : entry.paper.collections.joined(separator: "\n")
        default: text = Self.age(entry.deletedAt)
        }
        let label = NSTextField(labelWithString: text)
        label.font = Style.font
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = tip ?? text
        let cell = NSTableCellView()
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    static func authors(_ creators: [Creator]) -> String {
        let authors = creators.filter { $0.role == "author" }
        let people = authors.isEmpty ? creators : authors
        switch people.count {
        case 0: return ""
        case 1: return people[0].family
        case 2: return "\(people[0].family) & \(people[1].family)"
        default: return "\(people[0].family) et al."
        }
    }

    static func age(_ deletedAt: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: deletedAt) else { return "" }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date),
                                                   to: Calendar.current.startOfDay(for: Date())).day ?? 0
        switch days {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        default: return "\(days) days ago"
        }
    }

    // MARK: 우클릭

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard !targets.isEmpty else { return }
        menu.addItem(withTitle: "Put Back", action: #selector(putBack(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Delete Immediately…", action: #selector(deletePapers(_:)), keyEquivalent: "").target = self
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(deletePapers(_:)) || menuItem.action == #selector(putBack(_:)) { return !targets.isEmpty }
        return true
    }

    // MARK: 동작

    @objc func putBack(_ sender: Any?) {
        let ids = (sender is NSMenuItem ? targets : selected).map(\.id)
        guard !ids.isEmpty else { return }
        do {
            let restored = try LibraryStore.shared.putBack(ids)
            onPutBack?(restored)
        } catch {
            LibraryStore.shared.presentError(error, in: window)
        }
    }

    /// Edit > Delete(⌘⌫)와 우클릭 Delete Immediately: 확인을 받고 영구 삭제한다.
    @objc func deletePapers(_ sender: Any?) {
        let ids = (sender is NSMenuItem && (sender as? NSMenuItem)?.menu === table.menu ? targets : selected).map(\.id)
        guard !ids.isEmpty else { return }
        confirm(count: ids.count) { try LibraryStore.shared.deletePermanently(ids) }
    }

    @objc private func emptyTrash(_ sender: Any?) {
        let ids = LibraryStore.shared.trashEntries.map(\.id)
        guard !ids.isEmpty else { return }
        confirm(count: ids.count, all: true) { try LibraryStore.shared.deletePermanently(ids) }
    }

    private func confirm(count: Int, all: Bool = false, then action: @escaping () throws -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let papers = count == 1 ? "1 paper" : "\(count) papers"
        alert.messageText = all ? "Empty Recently Deleted?" : (count == 1 ? "Delete this paper immediately?" : "Delete \(papers) immediately?")
        alert.informativeText = "\(all ? papers.prefix(1).uppercased() + papers.dropFirst() : (count == 1 ? "It" : "They")) will be removed from the library. "
            + "This can’t be undone. \(count == 1 ? "Its PDF goes" : "Their PDFs go") to the Trash in Finder."
        alert.addButton(withTitle: all ? "Empty Trash" : "Delete")
        alert.addButton(withTitle: "Cancel")
        // 되돌릴 수 없는 삭제라 Return으로 바로 지우지 않게 한다.
        alert.buttons.first?.hasDestructiveAction = true
        let run = { [weak self] (response: NSApplication.ModalResponse) in
            guard response == .alertFirstButtonReturn else { return }
            do { try action() } catch { LibraryStore.shared.presentError(error, in: self?.window) }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: run) } else { run(alert.runModal()) }
    }
}
