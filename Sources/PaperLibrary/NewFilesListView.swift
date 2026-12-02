import AppKit
import PaperMarkLibrary

/// 사이드바 Not in Library를 고르면 서재 표 자리에 보이는 목록: workspace 폴더에 있지만 서재의 어떤 논문에도
/// 붙어 있지 않은 PDF(Finder로 넣었거나 Drive로 들어온 파일). 자동으로 넣지 않고, 골라서 Add to Library로 넣는다.
/// 넣은 논문은 그 파일이 있는 폴더의 컬렉션에 들어가고, 첫 쪽의 DOI·arXiv 번호로 서지 정보를 채운다.
final class NewFilesListView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSMenuItemValidation {
    var query = "" { didSet { if query != oldValue { reload() } } }
    var onCountChange: ((Int) -> Void)?
    /// 넣은 논문 id(서재에서 골라 보인다).
    var onAdded: (([Int64]) -> Void)?

    private var files: [String] = []
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let note = NSTextField(labelWithString: "")
    private let addButton = NSButton(title: "Add to Library", target: nil, action: nil)
    private let emptyLabel = NSTextField(labelWithString: "Every PDF in your workspace is in the library")

    var tableView: NSTableView { table }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for (id, title, width) in [("name", "Name", 340.0), ("folder", "Folder", 140.0), ("modified", "Modified", 110.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = id == "name" ? 120 : 50
            column.resizingMask = .userResizingMask
            column.headerCell.font = .systemFont(ofSize: Style.fontSize - 2)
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
        table.target = self
        table.doubleAction = #selector(openClicked(_:))
        let menu = NSMenu()
        menu.font = Style.font
        menu.delegate = self
        table.menu = menu
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        note.stringValue = "PDFs in your workspace folder that aren’t in the library yet."
        note.toolTip = "Added papers go to the collection of their folder, and their details are looked up from the DOI or arXiv ID on the first page."
        note.font = .systemFont(ofSize: Style.fontSize - 2)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addButton.target = self
        addButton.action = #selector(addToLibrary(_:))
        addButton.controlSize = .small
        addButton.font = .systemFont(ofSize: Style.fontSize - 2)
        let bar = NSStackView(views: [note, addButton])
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
            // 툴바 아래부터, 오른쪽은 겹쳐 놓이는 정보 패널 앞까지.
            bar.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: LibraryStore.newFilesDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: LibraryStore.didChange, object: nil)
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fitColumns), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        reload()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func storeChanged() { reload() }

    /// 이름 열이 남는 너비를 갖는다(휴지통 목록과 같은 방식).
    @objc private func fitColumns() {
        let available = scroll.contentView.bounds.width
        guard available > 0, let name = table.tableColumns.first else { return }
        for _ in 0..<2 {
            table.tile()
            guard let last = table.tableColumns.indices.last else { return }
            let over = table.rect(ofColumn: last).maxX + table.rect(ofColumn: 0).minX - available
            guard abs(over) > 0.5 else { return }
            name.width = max(name.minWidth, name.width - over)
        }
    }

    func reload() {
        let selectedPaths = Set(selected)
        let all = LibraryStore.shared.newFiles
        let words = query.lowercased().split(separator: " ").map(String.init)
        files = words.isEmpty ? all : all.filter { path in words.allSatisfy(path.lowercased().contains) }
        table.reloadData()
        table.selectRowIndexes(IndexSet(files.indices.filter { selectedPaths.contains(files[$0]) }), byExtendingSelection: false)
        emptyLabel.isHidden = !all.isEmpty
        onCountChange?(files.count)
        updateButtons()
    }

    private var selected: [String] { table.selectedRowIndexes.compactMap { files.indices.contains($0) ? files[$0] : nil } }

    /// 우클릭한 줄이 고른 줄 밖이면 그 줄만.
    private var targets: [String] {
        let clicked = table.clickedRow
        if clicked >= 0, !table.selectedRowIndexes.contains(clicked), files.indices.contains(clicked) { return [files[clicked]] }
        return selected
    }

    private func updateButtons() {
        let n = selected.count
        addButton.title = n > 1 ? "Add \(n) to Library" : "Add to Library"
        addButton.isEnabled = n > 0
    }

    private func url(_ path: String) -> URL? { LibraryStore.shared.folder.map { Library.resolve(path, in: $0) } }

    // MARK: 표

    func numberOfRows(in tableView: NSTableView) -> Int { files.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, files.indices.contains(row) else { return nil }
        let path = files[row]
        let text: String
        switch column.identifier.rawValue {
        case "name": text = (path as NSString).lastPathComponent
        case "folder":
            let folder = Workspace.folder(of: path) ?? ""
            text = folder.isEmpty ? "Unfiled" : (folder as NSString).lastPathComponent
        default:
            let date = url(path).flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            text = date.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .none) } ?? ""
        }
        let label = NSTextField(labelWithString: text)
        label.font = Style.font
        label.lineBreakMode = column.identifier.rawValue == "name" ? .byTruncatingMiddle : .byTruncatingTail
        label.toolTip = column.identifier.rawValue == "modified" ? text : path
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

    // MARK: 우클릭

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard !targets.isEmpty else { return }
        menu.addItem(withTitle: targets.count > 1 ? "Add \(targets.count) to Library" : "Add to Library",
                     action: #selector(addToLibrary(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open PDF", action: #selector(openPDF(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Show in Finder", action: #selector(showInFinder(_:)), keyEquivalent: "").target = self
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { !targets.isEmpty }

    // MARK: 동작

    @objc func addToLibrary(_ sender: Any?) {
        let paths = sender is NSMenuItem ? targets : selected
        guard !paths.isEmpty else { return }
        let ids = LibraryStore.shared.addNewFiles(paths)
        onAdded?(ids)
    }

    @objc private func openClicked(_ sender: Any?) {
        guard table.clickedRow >= 0, files.indices.contains(table.clickedRow), let url = url(files[table.clickedRow]) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func openPDF(_ sender: Any?) {
        for url in targets.compactMap(url) { NSWorkspace.shared.open(url) }
    }

    @objc private func showInFinder(_ sender: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting(targets.compactMap(url))
    }
}
