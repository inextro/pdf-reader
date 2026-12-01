import AppKit
import PDFKit
import PaperMarkCore

/// PDF 파일 하나. 형광펜을 바꾸면 잠시 뒤 원래 파일에 자동 저장한다.
/// Google Drive 폴더의 파일이면 저장 즉시 Drive가 동기화한다.
@objc(PMDocument)
final class PMDocument: NSDocument {
    private(set) var pdf: PDFDocument?
    private var pendingSave: DispatchWorkItem?

    // Drive(File Provider) 볼륨에서 버전 보관이 확실치 않아 시스템 자동 저장 대신 직접 저장한다.
    override class var autosavesInPlace: Bool { false }

    // 탭 막대의 + 버튼으로 만든 PDF 없는 문서는 "Untitled" 대신 새 탭으로 부르고, 저장할 것도 없다.
    override var displayName: String! {
        get { fileURL == nil ? "New Tab" : super.displayName }
        set { super.displayName = newValue }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if pdf == nil, item.action == #selector(save(_:)) { return false }
        return super.validateUserInterfaceItem(item)
    }

    /// 이 문서를 보이는 PDF 탭. 문서는 창 컨트롤러 없이 Quillo 창(TabbedWindowController)의 탭으로 보인다.
    private(set) weak var pane: ReaderPane?

    /// 탭을 만들어 붙이기만 한다(고르지 않음). 지난번 PDF를 되살릴 때는 이것만 부른다.
    override func makeWindowControllers() {
        if let fileURL { Session.didOpen(fileURL) }
        guard pane == nil else { return }
        pane = MainActor.assumeIsolated {
            guard let host = TabbedWindowController.shared else { return nil }
            let pane = ReaderPane(document: self)
            host.add(pane, select: false)
            return pane
        }
    }

    /// 열거나 이미 열린 PDF를 다시 열면 그 탭을 고르고 창을 앞으로.
    override func showWindows() {
        // 창이 생기기 전에 열린 문서(켜자마자 Finder에서 연 PDF 등)는 탭이 없다. 그대로 두면 다시 열어도 아무 일이
        // 일어나지 않으므로, 지금 탭을 만든다.
        if pane == nil { makeWindowControllers() }
        guard let pane else { NSLog("%@", "Quillo: no window to show \(fileURL?.lastPathComponent ?? "PDF")"); return }
        MainActor.assumeIsolated {
            guard let host = pane.host else { return }
            host.select(pane)
            host.showWindow(nil)
            host.window?.makeKeyAndOrderFront(nil)
        }
    }

    override func read(from data: Data, ofType typeName: String) throws {
        guard let document = PDFDocument(data: data) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError)
        }
        // 데이터 감지가 켜져 있으면 "84 × 84 × 4"(전화번호), "20 episodes" 같은 글자에 점선 상자를 띄워
        // 그 위에서는 단어를 칠하기 어렵고, 누르면 전화를 걸기도 한다. 이 설정은 공개 헤더에 없어서
        // (PDFView 쪽은 deprecated) 있을 때만 KVC로 끈다.
        if document.responds(to: Selector(("setEnableDataDetectors:"))) {
            document.setValue(false, forKey: "enableDataDetectors")
        }
        pdf = document
        undoManager?.removeAllActions()
        if let pane { MainActor.assumeIsolated { pane.documentDidReload() } }
    }

    override func data(ofType typeName: String) throws -> Data {
        guard let data = pdf?.dataRepresentation() else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError)
        }
        return data
    }

    // MARK: 형광펜 편집 (모두 실행 취소 가능)

    func add(_ highlights: [PlacedHighlight]) {
        replace([], with: highlights, actionName: "Highlight")
    }

    func remove(_ highlights: [PlacedHighlight]) {
        replace(highlights, with: [], actionName: "Remove Highlight")
    }

    /// 지우기와 추가를 실행 취소 한 번으로 묶는다(겹친 형광펜 합치기).
    func replace(_ old: [PlacedHighlight], with new: [PlacedHighlight], actionName: String) {
        for h in old { h.page.removeAnnotation(h.annotation) }
        for h in new { h.page.addAnnotation(h.annotation) }
        undoManager?.registerUndo(withTarget: self) { $0.replace(new, with: old, actionName: actionName) }
        undoManager?.setActionName(actionName)
        scheduleSave()
    }

    /// 지우개처럼 이미 페이지에서 뗀 주석들을 실행 취소 한 번으로 묶어 기록한다.
    func didRemove(_ highlights: [PlacedHighlight], actionName: String) {
        guard !highlights.isEmpty else { return }
        undoManager?.registerUndo(withTarget: self) { $0.replace([], with: highlights, actionName: actionName) }
        undoManager?.setActionName(actionName)
        scheduleSave()
    }

    func recolor(_ highlight: PlacedHighlight, to color: NSColor) {
        let old = highlight.annotation.color
        highlight.annotation.color = color
        undoManager?.registerUndo(withTarget: self) { $0.recolor(highlight, to: old) }
        undoManager?.setActionName("Change Highlight Color")
        scheduleSave()
    }

    // MARK: 저장

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func saveNow(then done: (() -> Void)? = nil) {
        pendingSave = nil
        guard let url = fileURL, let type = fileType else { done?(); return }
        save(to: url, ofType: type, for: .saveOperation) { [weak self] error in
            if let error { self?.presentError(error) }
            done?()
        }
    }

    /// 탭을 닫을 때: 대기 중인 저장을 끝내고 문서를 닫는다.
    func closeFromTab() {
        guard let work = pendingSave else { close(); return }
        work.cancel()
        saveNow { [weak self] in self?.close() }
    }

    // 창을 닫거나 앱을 끌 때 대기 중인 저장을 먼저 끝내서 "저장할까요?" 창이 뜨지 않게 한다.
    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?,
                           contextInfo: UnsafeMutableRawPointer?) {
        guard let work = pendingSave, let url = fileURL, let type = fileType else {
            super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
            return
        }
        work.cancel()
        pendingSave = nil
        save(to: url, ofType: type, for: .saveOperation) { _ in
            super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
        }
    }

    // MARK: 다른 기기에서 바뀐 파일 다시 읽기

    override func presentedItemDidChange() {
        super.presentedItemDidChange()
        DispatchQueue.main.async { [weak self] in self?.reloadIfChangedElsewhere() }
    }

    private func reloadIfChangedElsewhere() {
        guard pendingSave == nil, !isDocumentEdited, let url = fileURL, let type = fileType,
              let known = fileModificationDate,
              let current = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              current > known else { return }
        try? revert(toContentsOf: url, ofType: type)
    }
}
