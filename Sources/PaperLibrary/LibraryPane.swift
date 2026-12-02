import AppKit
import PaperMarkCore
import PaperMarkLibrary
import Reader

/// 서재 칸: 왼쪽 사이드바(컬렉션·태그), 가운데 서지 표, 오른쪽 정보 패널, 툴바 검색.
/// Quillo 창의 탭 막대 맨 앞에 고정된다.
final class LibraryPane: Pane, NSToolbarDelegate, NSSearchFieldDelegate, NSMenuItemValidation {
    private let sidebar = LibrarySidebarView()
    private let libraryView = LibraryView()
    private let infoView = ItemInfoView()
    private let searchItem = NSSearchToolbarItem(itemIdentifier: .init("search"))
    private let addItem = NSToolbarItem(itemIdentifier: .init("addByIdentifier"))
    private let addPopover = NSPopover()
    /// 정보 패널 버튼. 기본 아이콘(sidebar.right)은 왼쪽 사이드바 버튼을 뒤집은 모양이라 구별되는 info 아이콘을 쓴다.
    private let infoToggleItem = NSToolbarItem(itemIdentifier: .init("toggleInfo"))
    /// Recently Deleted를 고르면 서재 표 대신 보인다.
    private let trashView = TrashListView()
    /// Not in Library를 고르면 서재 표 대신 보인다.
    private let newFilesView = NewFilesListView()
    private let mainView = NSView()
    private var infoItem: NSSplitViewItem!
    /// 고른 논문이 없어 정보 패널을 접었다. 다시 고르면 편다(사용자가 직접 접은 것은 그대로 둔다).
    /// 정보 패널을 펴는 것은 고른 논문이 바뀔 때만이다(내용만 바뀌었을 때는 정보 버튼으로 접은 상태를 둔다).
    private var shownIDs: Set<Int64> = []

    private let split = NSSplitViewController()

    init() {
        super.init(nibName: nil, bundle: nil)
        title = AppData.isTestBuild ? "Quillo Test" : "Quillo"

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: Self.controller(for: sidebar))
        sidebarItem.minimumThickness = SharedSidebarWidth.minimum
        sidebarItem.maximumThickness = SharedSidebarWidth.maximum
        split.addSplitViewItem(sidebarItem)
        for view in [libraryView, trashView, newFilesView] as [NSView] {
            view.frame = mainView.bounds
            view.autoresizingMask = [.width, .height]
            mainView.addSubview(view)
        }
        trashView.isHidden = true
        newFilesView.isHidden = true
        split.addSplitViewItem(NSSplitViewItem(viewController: Self.controller(for: mainView)))
        // 오른쪽 정보 패널. 툴바 버튼이나 View > Show Inspector(⌥⌘I)로 접고 편다.
        infoItem = NSSplitViewItem(inspectorWithViewController: Self.controller(for: infoView))
        infoItem.minimumThickness = 280
        infoItem.maximumThickness = 560
        infoItem.preferredThicknessFraction = 0.28
        split.addSplitViewItem(infoItem)
        split.splitView.autosaveName = "LibrarySplit"
        addChild(split)

        let toolbar = NSToolbar(identifier: "PaperLibraryToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        self.toolbar = toolbar
        searchItem.searchField.font = Style.font
        searchItem.searchField.controlSize = .large
        searchItem.searchField.sendsSearchStringImmediately = true
        searchItem.searchField.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(searchSettingsChanged),
                                               name: Settings.searchDidChange, object: nil)
        searchSettingsChanged()

        infoToggleItem.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: "Show Info")
        infoToggleItem.label = "Info"
        infoToggleItem.toolTip = "Show or hide paper info"
        infoToggleItem.action = #selector(NSSplitViewController.toggleInspector(_:))
        infoToggleItem.isNavigational = false

        addItem.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: "Add by Identifier")
        addItem.label = "Add by Identifier"
        addItem.toolTip = "Add papers by DOI or arXiv ID (metadata only)"
        addItem.target = self
        addItem.action = #selector(addByIdentifier(_:))
        let adder = AddByIdentifierController()
        adder.collection = { [weak self] in
            if case .collection(let id) = self?.sidebar.selection { return id }
            return nil
        }
        adder.onAdded = { [weak self] ids in self?.libraryView.select(itemIDs: ids) }
        adder.close = { [weak self] in self?.addPopover.performClose(nil) }
        addPopover.contentViewController = adder
        addPopover.behavior = .transient

        sidebar.onSelect = { [weak self] in
            self?.libraryView.filter = $0
            self?.showList(for: $0)
            LibraryStore.shared.selectedCollection = if case .collection(let id) = $0 { id } else { nil }
        }
        NotificationCenter.default.addObserver(forName: LibraryStore.showTrash, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showTrash() }
        }
        infoView.onShowDuplicates = { [weak self] ids in
            guard let self else { return }
            // 검색어가 있으면 범위와 관계없이 찾으므로, 사이드바만 바꾸고 표에서 함께 고른다.
            self.sidebar.show(.duplicates)
            self.libraryView.select(itemIDs: ids)
        }
        libraryView.onSelectionChange = { [weak self] in
            guard self?.libraryView.isHidden == false else { return }
            self?.infoView.show($0)
            self?.updateInfoPanel(selection: Set($0.map(\.id)))
        }
        libraryView.onCountChange = { [weak self] count in
            guard self?.libraryView.isHidden == false else { return }
            self?.windowSubtitle = "\(count) item\(count == 1 ? "" : "s")"
        }
        trashView.onCountChange = { [weak self] count in
            guard self?.trashView.isHidden == false else { return }
            self?.windowSubtitle = "\(count) deleted item\(count == 1 ? "" : "s")"
        }
        trashView.onPutBack = { [weak self] ids in
            guard let self, !ids.isEmpty else { return }
            // 되돌린 논문을 서재에서 보인다.
            self.sidebar.show(.all)
            self.libraryView.select(itemIDs: Set(ids))
        }
        libraryView.filter = sidebar.selection
        newFilesView.onCountChange = { [weak self] count in
            guard self?.newFilesView.isHidden == false else { return }
            self?.windowSubtitle = "\(count) PDF\(count == 1 ? "" : "s") not in the library"
        }
        newFilesView.onAdded = { [weak self] ids in
            guard let self, !ids.isEmpty else { return }
            self.sidebar.show(.all)
            self.libraryView.select(itemIDs: Set(ids))
        }
        showList(for: sidebar.selection)
        LibraryStore.shared.selectedCollection = if case .collection(let id) = sidebar.selection { id } else { nil }
        if !libraryView.isHidden {
            let n = LibraryStore.shared.items.count
            windowSubtitle = "\(n) item\(n == 1 ? "" : "s")"
        }
        updateInfoPanel(selection: Set(libraryView.selectedItems.map(\.id)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        // 분할 뷰를 감싸는 뷰를 둔다. 이 칸이 응답자 체인에서 분할 뷰 컨트롤러 뒤에 오게 한다.
        let view = NSView()
        split.view.frame = view.bounds
        split.view.autoresizingMask = [.width, .height]
        view.addSubview(split.view)
        self.view = view
    }

    // MARK: 칸

    override var showsWindowTitle: Bool { true }
    override var tabTitle: String { "Library" }
    override var tabImage: NSImage? { NSImage(systemSymbolName: "books.vertical", accessibilityDescription: "Library") }
    override var tabToolTip: String? { "Library (⌘L)" }
    /// ⌘Z가 라이브러리 지우기를 되돌리도록 LibraryStore의 실행 취소 기록을 쓴다.
    override var paneUndoManager: UndoManager? { LibraryStore.shared.undoManager }
    override var preferredFirstResponder: NSView? {
        !trashView.isHidden ? trashView.tableView : !newFilesView.isHidden ? newFilesView.tableView : libraryView.tableView
    }

    /// 사이드바에서 고른 곳에 맞춰 서재 표, 휴지통 목록(Recently Deleted), 서재에 없는 PDF 목록(Not in Library) 중 하나를 보인다.
    /// 두 목록에서는 정보 패널을 비운다(서재 논문이 아니다).
    private func showList(for filter: LibraryFilter) {
        let shown: NSView = filter == .trash ? trashView : filter == .newFiles ? newFilesView : libraryView
        guard shown.isHidden else { return }
        for view in [libraryView, trashView, newFilesView] as [NSView] { view.isHidden = view !== shown }
        if shown === trashView {
            infoView.show([])
            trashView.reload()
            window?.makeFirstResponder(trashView.tableView)
        } else if shown === newFilesView {
            infoView.show([])
            newFilesView.reload()
            window?.makeFirstResponder(newFilesView.tableView)
        } else {
            infoView.show(libraryView.selectedItems)
            let n = libraryView.tableView.numberOfRows
            windowSubtitle = "\(n) item\(n == 1 ? "" : "s")"
        }
    }

    /// 서재 사이드바는 PDF 탭의 사이드바와 따로 접고 편다(분할 뷰가 상태를 기억한다).
    // PDF 탭과 사이드바 폭을 맞춘다(탭을 바꿀 때 덜컹거리지 않게).
    override func paneDidActivate() {
        super.paneDidActivate()
        SharedSidebarWidth.apply(to: split)
    }

    override func paneWillDeactivate() {
        super.paneWillDeactivate()
        SharedSidebarWidth.remember(from: split)
    }

    @objc func toggleSidebar(_ sender: Any?) { split.toggleSidebar(sender) }
    @objc func toggleInspector(_ sender: Any?) { split.toggleInspector(sender) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleSidebar(_:)):
            item.title = split.splitViewItems.first?.isCollapsed == true ? "Show Sidebar" : "Hide Sidebar"
        case #selector(toggleInspector(_:)):
            item.title = infoItem.isCollapsed ? "Show Inspector" : "Hide Inspector"
        default:
            break
        }
        return true
    }

    private var window: NSWindow? { viewIfLoaded?.window }

    private static func controller(for view: NSView) -> NSViewController {
        let controller = NSViewController()
        controller.view = view
        return controller
    }

    /// 정보 패널은 늘 펴 둔다(고른 논문이 없으면 “No Item Selected”). 정보 버튼으로 접었어도 다른 논문을 고르면 다시 편다.
    private func updateInfoPanel(selection: Set<Int64>) {
        defer { shownIDs = selection }
        if !selection.isEmpty, selection != shownIDs, infoItem.isCollapsed {
            infoItem.animator().isCollapsed = false
        }
    }

    /// Finder 삭제 알림의 Show Recently Deleted: 사이드바에서 휴지통을 고른다.
    private func showTrash() {
        if window == nil { host?.showLibrary(nil) }
        sidebar.show(.trash)
    }

    @objc func addByIdentifier(_ sender: Any?) {
        // 다른 탭을 보고 있으면 서재 칸으로 먼저 간다(툴바의 버튼에 팝오버를 붙인다).
        if window == nil { host?.showLibrary(nil) }
        guard window != nil else { return }
        if addPopover.isShown { addPopover.performClose(nil) } else { addPopover.show(relativeTo: addItem) }
    }

    @objc func focusSearch(_ sender: Any?) {
        window?.makeFirstResponder(searchItem.searchField)
    }

    /// 돋보기를 누르면 찾을 칸과 범위를 고르는 메뉴. 안내 글자에 지금 찾는 칸을 보인다.
    @objc private func searchSettingsChanged() {
        let fields = Settings.searchFields
        let field = searchItem.searchField
        field.placeholderString = "Search " + fields.map(\.title).joined(separator: ", ")
        let menu = NSMenu()
        menu.font = Style.font
        menu.addItem(withTitle: "Search In", action: nil, keyEquivalent: "")
        for f in SearchField.allCases {
            let item = menu.addItem(withTitle: f.title, action: #selector(toggleSearchField(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = f.rawValue
            item.state = fields.contains(f) ? .on : .off
            item.indentationLevel = 1
        }
        menu.addItem(.separator())
        let scope = menu.addItem(withTitle: "Only in Selected Collection or Tag", action: #selector(toggleSearchScope(_:)), keyEquivalent: "")
        scope.target = self
        scope.state = Settings.searchWithinSelection ? .on : .off
        let restore = menu.addItem(withTitle: "Restore Defaults", action: #selector(restoreSearch(_:)), keyEquivalent: "")
        restore.target = self
        field.searchMenuTemplate = menu
    }

    @objc private func toggleSearchField(_ sender: NSMenuItem) {
        guard let f = (sender.representedObject as? String).flatMap(SearchField.init) else { return }
        var fields = Settings.searchFields
        if let i = fields.firstIndex(of: f) {
            guard fields.count > 1 else { return }  // 하나는 남긴다.
            fields.remove(at: i)
        } else {
            fields = SearchField.allCases.filter { fields.contains($0) || $0 == f }
        }
        Settings.searchFields = fields
    }

    @objc private func toggleSearchScope(_ sender: Any?) { Settings.searchWithinSelection.toggle() }

    @objc private func restoreSearch(_ sender: Any?) {
        Settings.searchFields = SearchField.defaults
        Settings.searchWithinSelection = false
    }

    func controlTextDidChange(_ notification: Notification) {
        libraryView.query = searchItem.searchField.stringValue
        trashView.query = searchItem.searchField.stringValue
        newFilesView.query = searchItem.searchField.stringValue
    }

    // MARK: NSToolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // 정보 버튼은 검색 칸 바로 옆에 둔다. 정보 패널 위로 툴바를 나누면(inspectorTrackingSeparator)
        // 패널이 열렸을 때 버튼만 패널 위 빈 줄에 따로 남는다.
        [.quilloSidebar, .flexibleSpace, addItem.itemIdentifier, searchItem.itemIdentifier,
         infoToggleItem.itemIdentifier]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if itemIdentifier == .quilloSidebar { return .quilloSidebar() }
        return [searchItem, addItem, infoToggleItem].first { $0.itemIdentifier == itemIdentifier }
    }
}
