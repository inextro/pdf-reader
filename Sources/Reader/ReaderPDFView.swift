import AppKit
import PDFKit
import PaperMarkCore

/// 형광펜 등 사용자 주석 위에서 우클릭하면 지우기·색 바꾸기 메뉴를 앞에 붙이는 PDFView.
final class ReaderPDFView: PDFView {
    var highlightMenuItems: ((PlacedHighlight) -> [NSMenuItem])?
    /// 주석이 아닌 곳을 우클릭했을 때, 선택한 글자가 있으면 앞에 붙일 항목(번역 등).
    var selectionMenuItems: (() -> [NSMenuItem])?

    // Force Click(세게 누르기)은 macOS 데이터 감지로 이어져서 "84 × 84 × 4" 같은 숫자를 전화번호로 보고
    // 연락처 카드를 띄운다. 그 제스처 인식기를 끈다. 찾아보기 이벤트는 ReaderPane가 막는다.
    override var document: PDFDocument? {
        didSet {
            disableImmediateActions()
            Self.suppressLinkToolTips
            clearReturnSpots()
        }
    }

    // Force Click을 받는 NSImmediateActionGestureRecognizer는 공개 타입이 아니어서 클래스 이름으로 찾는다.
    private func disableImmediateActions() {
        guard let immediateAction = NSClassFromString("NSImmediateActionGestureRecognizer") else { return }
        for recognizer in gestureRecognizers where recognizer.isKind(of: immediateAction) {
            recognizer.isEnabled = false
        }
    }

    // PDFKit은 쪽을 그릴 때 링크마다 툴팁 영역을 등록하고 문구("Go to page N")를 목적지에서 바로 만든다.
    // 그래서 contents를 비워도 뜬다. 문서 안 링크는 미리보기가 대신하므로 PDFPageView가 툴팁 영역을
    // 등록할 때 빼 버린다(userData가 그 주석이다). 웹 주소 링크의 툴팁은 그대로 둔다.
    private static let suppressLinkToolTips: Void = {
        let selector = #selector(NSView.addToolTip(_:owner:userData:))
        guard let pageView = NSClassFromString("PDFPageView"),
              let method = class_getInstanceMethod(pageView, selector) else { return }
        typealias AddToolTip = @convention(c) (NSView, Selector, NSRect, AnyObject, UnsafeMutableRawPointer?) -> NSView.ToolTipTag
        let original = unsafeBitCast(method_getImplementation(method), to: AddToolTip.self)
        let block: @convention(block) (NSView, NSRect, AnyObject, UnsafeMutableRawPointer?) -> NSView.ToolTipTag = { view, rect, owner, userData in
            if let userData, view.responds(to: NSSelectorFromString("page")),
               let page = view.value(forKey: "page") as? PDFPage,
               let link = page.annotations.first(where: { Unmanaged.passUnretained($0).toOpaque() == userData }),
               PDFLinks.destination(of: link) != nil { return 0 }
            return original(view, selector, rect, owner, userData)
        }
        let replacement = imp_implementationWithBlock(block)
        // PDFPageView가 이 메서드를 직접 갖고 있지 않으면(NSView 것을 물려받으면) 덧붙이고, 갖고 있으면 바꾼다.
        if !class_addMethod(pageView, selector, replacement, method_getTypeEncoding(method)) {
            method_setImplementation(method, replacement)
        }
    }()

    // MARK: 링크로 옮겨 간 뒤 돌아가기

    // 문서 안 링크를 눌러 옮겨 가면 누르기 전 자리를 쌓아 두고, 아래쪽에 돌아가기 버튼을 띄운다.
    // PDFKit이 링크를 따라가는 경로는 공개돼 있지 않아서, 링크 위에서 눌렀다 뗀 뒤 보던 자리가 바뀌었으면 옮겨 간 것으로 본다.
    private struct Spot {
        let page: PDFPage
        let origin: NSPoint
        let scale: CGFloat
        let destination: PDFDestination
    }

    private var spotAtLinkClick: Spot?
    private var linkClickLocation = NSPoint.zero
    // 누른 자리의 형광펜 등에 덮인 링크. 끌지 않고 떼면 직접 따라간다.
    private var pressedCoveredLink: PDFAnnotation?
    private var returnSpots: [Spot] = [] { didSet { updateReturnBar() } }
    // 돌아가기로 떠난 자리. 앞으로 가기(마우스 앞으로 버튼, ⌘])로 다시 간다. 링크를 새로 누르면 비운다.
    private var forwardSpots: [Spot] = []
    private lazy var returnBar = ReturnBar(back: { [weak self] in self?.returnToLinkOrigin() },
                                           close: { [weak self] in self?.clearReturnSpots() })

    var canReturnToLinkOrigin: Bool { !returnSpots.isEmpty }
    var canRedoLinkJump: Bool { !forwardSpots.isEmpty }

    private var clipView: NSClipView? { documentView?.enclosingScrollView?.contentView }

    // currentPage·currentDestination은 스크롤 위치를 직접 되돌린 뒤 바로 갱신되지 않으므로 화면에서 직접 구한다.
    // 쪽은 화면 가운데의 쪽, 목적지는 화면 왼쪽 위 자리.
    private func currentSpot() -> Spot? {
        guard let clipView, let page = page(for: NSPoint(x: bounds.midX, y: bounds.midY), nearest: true) else { return nil }
        let top = NSPoint(x: bounds.minX, y: bounds.maxY)
        let topPage = self.page(for: top, nearest: true) ?? page
        return Spot(page: page, origin: clipView.bounds.origin, scale: scaleFactor,
                    destination: PDFDestination(page: topPage, at: convert(top, to: topPage)))
    }

    private func moved(from spot: Spot) -> Bool {
        guard let now = currentSpot() else { return false }
        return now.page !== spot.page || hypot(now.origin.x - spot.origin.x, now.origin.y - spot.origin.y) > 1
    }

    private func recordJumpIfMoved() {
        guard let spot = spotAtLinkClick, moved(from: spot) else { return }
        spotAtLinkClick = nil
        forwardSpots = []
        returnSpots.append(spot)
    }

    func returnToLinkOrigin() {
        guard let spot = returnSpots.popLast() else { return }
        if let here = currentSpot() { forwardSpots.append(here) }
        restore(spot)
    }

    /// 돌아가기 전에 보던 자리(링크로 옮겨 갔던 곳)로 다시 간다.
    func redoLinkJump() {
        guard let spot = forwardSpots.popLast() else { return }
        if let here = currentSpot() { returnSpots.append(here) }
        restore(spot)
    }

    private func restore(_ spot: Spot) {
        // 배율이 그대로면 스크롤 위치를 그대로 되돌리고, 그새 확대·축소했으면 그 쪽의 그 자리로 간다.
        if abs(spot.scale - scaleFactor) < 0.001, let clipView {
            clipView.scroll(to: spot.origin)
            clipView.enclosingScrollView?.reflectScrolledClipView(clipView)
        } else {
            go(to: spot.destination)
        }
    }

    func clearReturnSpots() {
        spotAtLinkClick = nil
        forwardSpots = []
        if !returnSpots.isEmpty { returnSpots = [] }
    }

    private func updateReturnBar() {
        guard let spot = returnSpots.last else {
            returnBar.removeFromSuperview()
            return
        }
        let label = spot.page.label ?? document.map { "\($0.index(for: spot.page) + 1)" } ?? ""
        returnBar.title = "Back to p. \(label)"
        guard returnBar.superview == nil else { return }
        returnBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(returnBar)
        NSLayoutConstraint.activate([
            returnBar.centerXAnchor.constraint(equalTo: centerXAnchor),
            returnBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
        ])
    }

    // MARK: 링크 미리보기

    // 인용 링크 위에 마우스를 잠깐 두면 가리키는 참고문헌 항목을 popover로 보여 준다. 그림·표 링크는 누르면 가기만 한다.
    // PDFView 자체 추적 영역과 섞이지 않도록 마우스 움직임은 따로 둔 추적 영역에서 받는다.
    private lazy var hoverTracker = LinkHoverTracker(view: self)
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if hoverArea == nil {
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: hoverTracker, userInfo: nil)
            addTrackingArea(area)
            hoverArea = area
        }
    }

    /// 마우스 아래 링크가 문서 안을 가리키면 그 링크와 링크가 있는 쪽.
    fileprivate func internalLink(at locationInWindow: NSPoint) -> (PDFAnnotation, PDFPage)? {
        let point = convert(locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false) else { return nil }
        // annotation(at:)은 맨 위 주석만 주므로, 인용 번호까지 칠한 형광펜이 링크를 덮으면 못 찾는다.
        let pagePoint = convert(point, to: page)
        for annotation in page.annotations.reversed() where annotation.bounds.contains(pagePoint) {
            if PDFLinks.destination(of: annotation) != nil { return (annotation, page) }
        }
        return nil
    }

    // MARK: 형광펜에 덮인 링크

    // PDFKit은 맨 위 주석만 보고 링크인지 가린다. 그래서 링크 위에 형광펜을 칠하면 손가락 커서가 뜨지 않고,
    // 눌러도 링크를 따라가지 않는다. 그런 링크는 커서를 직접 바꾸고, 누르면 직접 따라간다.

    /// 마우스 아래에서 형광펜 등 사용자 주석에 덮인 링크. 덮이지 않은 링크는 PDFKit이 처리하므로 nil.
    private func coveredLink(at locationInWindow: NSPoint) -> PDFAnnotation? {
        let point = convert(locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false) else { return nil }
        let pagePoint = convert(point, to: page)
        guard let top = page.annotation(at: pagePoint), Markups.isUserMarkup(top) else { return nil }
        return page.annotations.last { Markups.type(of: $0) == "Link" && $0.bounds.contains(pagePoint) }
    }

    override func areaOfInterest(forMouse event: NSEvent) -> PDFAreaOfInterest {
        var area = super.areaOfInterest(forMouse: event)
        if coveredLink(at: event.locationInWindow) != nil { area.insert(.linkArea) }
        return area
    }

    // MARK: 링크에서 시작해 끌기

    // PDFKit은 링크 위에서 누르면 끌어도 글자를 고르지 않아서, 링크가 걸린 글자("Figure 3", 인용 번호)를
    // 칠할 수 없었다. 그래서 덮이지 않은 링크도 누름을 직접 받는다: 끌면 누른 자리부터 글자를 고르고
    // (형광펜 모드면 떼는 순간 칠해진다), 끌지 않고 떼면 링크를 따라간다.
    private var pressedLink: (link: PDFAnnotation, page: PDFPage, point: NSPoint)?
    private var draggedFromLink = false

    /// 마우스 아래 맨 위 주석이 링크면 그 링크와 쪽, 쪽 좌표. 형광펜에 덮인 링크는 coveredLink가 맡는다.
    private func uncoveredLink(at locationInWindow: NSPoint) -> (link: PDFAnnotation, page: PDFPage, point: NSPoint)? {
        let point = convert(locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false) else { return nil }
        let pagePoint = convert(point, to: page)
        guard let top = page.annotation(at: pagePoint), Markups.type(of: top) == "Link" else { return nil }
        return (top, page, pagePoint)
    }

    private func selectFromPressedLink(to event: NSEvent) {
        guard let pressed = pressedLink else { return }
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: true),
              let selection = document?.selection(from: pressed.page, at: pressed.point, to: page, at: convert(point, to: page))
        else { return }
        setCurrentSelection(selection, animate: false)
    }

    /// PDFKit이 링크를 누를 때처럼 링크의 동작을 실행한다. 문서 안 링크는 그 자리로 가고, 웹 주소는 브라우저로 연다.
    private func follow(_ link: PDFAnnotation) {
        guard let action = link.action ?? link.destination.map(PDFActionGoTo.init(destination:)) ?? link.url.map(PDFActionURL.init(url:))
        else { return }
        perform(action)
    }

    override func scrollWheel(with event: NSEvent) {
        hoverTracker.dismiss()
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        hoverTracker.dismiss()
        spotAtLinkClick = event.clickCount == 1 && internalLink(at: event.locationInWindow) != nil ? currentSpot() : nil
        linkClickLocation = event.locationInWindow
        pressedCoveredLink = event.clickCount == 1 ? coveredLink(at: event.locationInWindow) : nil
        pressedLink = event.clickCount == 1 ? uncoveredLink(at: event.locationInWindow) : nil
        draggedFromLink = false
        if pressedLink != nil {
            window?.makeFirstResponder(self)
            return
        }
        super.mouseDown(with: event)
        // PDFView가 mouseDown 안에서 뗄 때까지 추적하며 링크를 따라갔을 수도 있다.
        DispatchQueue.main.async { [weak self] in self?.recordJumpIfMoved() }
    }

    // 링크에서 시작해 글자를 끌어 고르다 화면이 저절로 스크롤된 것은 옮겨 간 게 아니다.
    // 형광펜에 덮인 링크에서 시작해 끌면 칠하려는 것이므로 링크를 따라가지 않는다.
    override func mouseDragged(with event: NSEvent) {
        if hypot(event.locationInWindow.x - linkClickLocation.x, event.locationInWindow.y - linkClickLocation.y) > 4 {
            spotAtLinkClick = nil
            pressedCoveredLink = nil
            if pressedLink != nil, !draggedFromLink {
                draggedFromLink = true
                NSCursor.iBeam.set()
            }
        }
        guard pressedLink == nil else {
            if draggedFromLink { selectFromPressedLink(to: event) }
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if let pressed = pressedLink {
            pressedLink = nil
            if !draggedFromLink { follow(pressed.link) }
        } else {
            super.mouseUp(with: event)
        }
        if let link = pressedCoveredLink {
            pressedCoveredLink = nil
            follow(link)
        }
        DispatchQueue.main.async { [weak self] in
            self?.recordJumpIfMoved()
            self?.spotAtLinkClick = nil
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        hoverTracker.dismiss()
        let menu = super.menu(for: event) ?? NSMenu()
        let items = highlight(at: event).flatMap { highlightMenuItems?($0) } ?? selectionMenuItems?() ?? []
        guard !items.isEmpty else { return menu }
        if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
        for item in items.reversed() { menu.insertItem(item, at: 0) }
        return menu
    }

    private func highlight(at event: NSEvent) -> PlacedHighlight? {
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false),
              let annotation = Markups.markup(on: page, at: convert(point, to: page)) else { return nil }
        return PlacedHighlight(page: page, annotation: annotation)
    }
}

/// 링크 위에서 잠깐 멈추면 미리보기를 띄우고, 링크를 벗어나거나 스크롤·클릭하면 닫는다.
private final class LinkHoverTracker: NSResponder {
    private unowned let view: ReaderPDFView
    private var hovered: PDFAnnotation?
    private var pending: DispatchWorkItem?
    private var popover: NSPopover?
    private static let delay: TimeInterval = 0.35

    init(view: ReaderPDFView) {
        self.view = view
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func mouseMoved(with event: NSEvent) {
        // 지우개를 쓰거나 끌어서 칠하는 중에는 띄우지 않는다.
        guard !ColorStore.shared.eraserMode, NSEvent.pressedMouseButtons == 0,
              let (annotation, page) = view.internalLink(at: event.locationInWindow) else {
            dismiss()
            return
        }
        guard annotation !== hovered else { return }
        dismiss()
        hovered = annotation
        let work = DispatchWorkItem { [weak self] in self?.show(annotation, on: page) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: work)
    }

    override func mouseExited(with event: NSEvent) { dismiss() }

    /// 팝오버 가운데 x: 링크 가운데에 두되, 팝오버가 PDF 칸(bounds) 밖으로 나가지 않게 당긴다.
    static func anchorX(linkMidX: CGFloat, width: CGFloat, in bounds: NSRect, margin: CGFloat = 12) -> CGFloat {
        let lowest = bounds.minX + margin + width / 2, highest = bounds.maxX - margin - width / 2
        return lowest <= highest ? min(max(linkMidX, lowest), highest) : bounds.midX
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        hovered = nil
        popover?.close()
        popover = nil
    }

    private func show(_ annotation: PDFAnnotation, on page: PDFPage) {
        // 글자 위아래가 잘리지 않게 줄 영역을 조금 넓힌다(쪽 밖으로는 넓히지 않음).
        guard view.window?.isKeyWindow == true,
              let found = PDFLinks.citationPreview(for: annotation, on: page)?.filter({ $0.rect.width > 1 && $0.rect.height > 1 })
        else { return }
        let regions = found.map { region in
            (page: region.page, omittedBefore: region.omittedBefore,
             rect: region.rect.insetBy(dx: -2, dy: -2).intersection(region.page.bounds(for: .cropBox)))
        }
        guard let widest = regions.map(\.rect.width).max() else { return }
        // 본문과 같은 크기로 보이게 지금 배율로 그린다(확대하면 미리보기도 커진다). 다만 PDF 화면보다 넓어지지는 않게 한다.
        // 둘레 여백(pad)을 두어 팝오버 가장자리가 보이게 한다.
        let pad: CGFloat = 10
        let scale = min(view.scaleFactor, (view.bounds.width - 40 - pad * 2) / widest)
        // 다음 단·다음 쪽으로 이어진 부분은 아래에 붙이고, 사이에 옅은 선을 그어 끊긴 자리를 알린다.
        // 저자가 너무 많아 가운데를 건너뛴 자리에는 그렇다고 적는다.
        let gap: CGFloat = 7, omittedGap: CGFloat = 20
        let omittedText = NSAttributedString(string: "··· Many authors omitted ···", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(white: 0.45, alpha: 1),
        ])
        let gaps = regions.dropFirst().map { $0.omittedBefore ? omittedGap : gap }.reduce(0, +)
        let inner = NSSize(width: (widest * scale).rounded(),
                           height: (regions.map { $0.rect.height * scale }.reduce(0, +) + gaps).rounded())
        let size = NSSize(width: inner.width + pad * 2, height: inner.height + pad * 2)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.white.setFill()
            NSRect(origin: .zero, size: size).fill()
            context.translateBy(x: pad, y: pad)
            var top = inner.height
            for (index, region) in regions.enumerated() {
                if index > 0, region.omittedBefore {
                    let textSize = omittedText.size()
                    omittedText.draw(at: NSPoint(x: (inner.width - textSize.width) / 2, y: top - omittedGap / 2 - textSize.height / 2))
                    top -= omittedGap
                } else if index > 0 {
                    NSColor(white: 0.85, alpha: 1).setFill()
                    NSRect(x: 8, y: top - gap / 2 - 0.5, width: inner.width - 16, height: 1).fill()
                    top -= gap
                }
                let frame = NSRect(x: 0, y: top - region.rect.height * scale,
                                   width: region.rect.width * scale, height: region.rect.height * scale)
                let box = region.page.bounds(for: .cropBox)
                context.saveGState()
                context.clip(to: frame)
                context.translateBy(x: frame.minX, y: frame.minY)
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: box.minX - region.rect.minX, y: box.minY - region.rect.minY)
                region.page.draw(with: .cropBox, to: context)
                context.restoreGState()
                top = frame.minY
            }
            return true
        }
        let imageView = NSImageView(image: image)
        imageView.frame = NSRect(origin: .zero, size: size)
        let controller = NSViewController()
        controller.view = imageView
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.contentViewController = controller
        popover.contentSize = size
        // 팝오버는 기준 사각형의 가운데에 맞춰 뜬다. 링크가 PDF 칸 가장자리 가까이 있으면 넓은 팝오버가 옆 칸(목차·Claude)
        // 위로 삐져나가므로, 기준 사각형을 PDF 칸 안에 들어오는 자리로 옮긴다(높이는 링크 그대로라 바로 아래에 뜬다).
        let link = view.convert(annotation.bounds, from: page)
        let anchorX = Self.anchorX(linkMidX: link.midX, width: size.width, in: view.bounds)
        popover.show(relativeTo: NSRect(x: anchorX - 1, y: link.minY, width: 2, height: link.height), of: view, preferredEdge: .minY)
        self.popover = popover
    }
}

/// 링크로 옮겨 간 뒤 PDF 아래쪽에 떠 있는 "돌아가기" 막대. 왼쪽은 돌아가기, 오른쪽 ×는 막대만 닫는다.
private final class ReturnBar: NSVisualEffectView {
    private let backButton: NSButton
    private let closeButton: NSButton

    var title: String {
        get { backButton.title }
        set { backButton.title = newValue }
    }

    init(back: @escaping () -> Void, close: @escaping () -> Void) {
        backButton = ActionButton(title: "", image: NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil), action: back)
        closeButton = ActionButton(title: "", image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close"), action: close)
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.cgColor

        backButton.imagePosition = .imageLeading
        backButton.font = .systemFont(ofSize: 13, weight: .medium)
        backButton.toolTip = "Return to where you clicked the link (⌘[)"
        closeButton.imagePosition = .imageOnly
        closeButton.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        closeButton.contentTintColor = .secondaryLabelColor
        let divider = NSBox()
        divider.boxType = .separator

        let stack = NSStackView(views: [backButton, divider, closeButton])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 16),
            heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// 누르면 클로저를 부르는 테두리 없는 버튼.
private final class ActionButton: NSButton {
    private let handler: () -> Void

    init(title: String, image: NSImage?, action: @escaping () -> Void) {
        handler = action
        super.init(frame: .zero)
        self.title = title
        self.image = image
        isBordered = false
        bezelStyle = .inline
        target = self
        self.action = #selector(fire)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { handler() }
}
