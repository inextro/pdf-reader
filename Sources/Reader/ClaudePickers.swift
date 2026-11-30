import AppKit
import ClaudeChat

/// 입력 상자의 모델 버튼을 누르면 뜨는 작은 창: 모델 목록, effort 단계 버튼, 연결된 계정.
final class ModelPickerController: NSViewController {
    var onDisconnect: (() -> Void)?
    /// 고르고 나면(창을 닫을 때).
    var onClose: (() -> Void)?

    private let effortControl = NSSegmentedControl()
    private let accountLabel = NSTextField(labelWithString: "")

    private func updateAccount() {
        let account = ClaudeShared.account
        let who = [account?.email, account?.planName.map { "\($0) plan" }].compactMap { $0 }.joined(separator: " · ")
        accountLabel.stringValue = who.isEmpty ? "Claude Code" : who
        accountLabel.toolTip = accountLabel.stringValue
    }
    private var rows: [ClaudeModel: ChoiceRow] = [:]

    override func loadView() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)

        stack.addArrangedSubview(header("Model"))
        // 정민 요청 순서: Fable, Haiku, Opus, Sonnet.
        for model in ClaudeModel.allCases.reversed() {
            let row = ChoiceRow(title: ClaudeShared.modelName(model)) { [weak self] in
                ClaudeShared.model = model
                self?.refresh()
            }
            rows[model] = row
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
        }

        let effortHeader = header("Effort")
        stack.addArrangedSubview(effortHeader)
        stack.setCustomSpacing(8, after: effortHeader)
        effortControl.segmentCount = ClaudeEffort.allCases.count
        for (i, effort) in ClaudeEffort.allCases.enumerated() {
            effortControl.setLabel(effort == .xhigh ? "XHigh" : effort == .medium ? "Med" : effort.label, forSegment: i)
            effortControl.setToolTip(effort.label, forSegment: i)
        }
        effortControl.segmentDistribution = .fillEqually
        effortControl.controlSize = .regular
        effortControl.target = self
        effortControl.action = #selector(effortChanged(_:))
        stack.addArrangedSubview(effortControl)
        effortControl.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
        stack.setCustomSpacing(6, after: stack.arrangedSubviews[stack.arrangedSubviews.count - 2])

        let line = NSBox()
        line.boxType = .separator
        stack.addArrangedSubview(line)
        line.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
        stack.setCustomSpacing(10, after: effortControl)

        // 계정 줄(이메일 · 요금제)은 한 줄을 다 쓰고, Disconnect는 그 아래 오른쪽에 둔다(잘리지 않게).
        accountLabel.font = .systemFont(ofSize: 12)
        accountLabel.textColor = .secondaryLabelColor
        accountLabel.lineBreakMode = .byTruncatingMiddle
        accountLabel.maximumNumberOfLines = 1
        let disconnect = NSButton(title: "Disconnect", target: self, action: #selector(disconnectTapped))
        disconnect.isBordered = false
        disconnect.font = .systemFont(ofSize: 12)
        disconnect.contentTintColor = .secondaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let accountRow = NSStackView(views: [accountLabel])
        accountRow.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        let disconnectRow = NSStackView(views: [spacer, disconnect])
        disconnectRow.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        for row in [accountRow, disconnectRow] {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
        }
        updateAccount()
        // 앱을 다시 켜면 계정을 아직 모른다. 그때 읽어 온다(API를 부르지 않는다).
        if ClaudeShared.account == nil {
            ClaudeShared.executable { url in
                guard let url else { return }
                DispatchQueue.global(qos: .userInitiated).async {
                    let auth = ClaudeLocator.authStatus(of: url)
                    DispatchQueue.main.async { [weak self] in
                        ClaudeShared.account = auth
                        self?.updateAccount()
                    }
                }
            }
        }

        stack.widthAnchor.constraint(equalToConstant: 280).isActive = true
        view = stack
        refresh()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        onClose?()
    }

    private func header(_ title: String) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .secondaryLabelColor
        let box = NSStackView(views: [label])
        box.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 2, right: 8)
        return box
    }

    private func refresh() {
        for (model, row) in rows { row.checked = model == ClaudeShared.model }
        effortControl.selectedSegment = ClaudeEffort.allCases.firstIndex(of: ClaudeShared.effort) ?? 1
    }

    @objc private func effortChanged(_ sender: NSSegmentedControl) {
        ClaudeShared.effort = ClaudeEffort.allCases[sender.selectedSegment]
    }

    @objc private func disconnectTapped() { onDisconnect?() }
}

/// 고르는 줄 하나: 이름과 오른쪽 체크. 마우스를 올리면 옅게 칠한다.
private final class ChoiceRow: NSView {
    var checked = false { didSet { check.isHidden = !checked } }
    private let action: () -> Void
    private let check = NSImageView(image: NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Selected") ?? NSImage())
    private var hovering = false { didSet { needsDisplay = true } }

    init(title: String, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 14)
        check.contentTintColor = .controlAccentColor
        check.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        for v in [label, check] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            check.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            check.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        guard hovering else { return }
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
}

/// 머리줄의 설명 버튼을 누르면 뜨는 작은 창: 논문 읽을 때만 쓰는 Claude에게 줄 설명. 고치는 대로 저장한다.
final class InstructionsController: NSViewController, NSTextViewDelegate {
    private let text = NSTextView()

    override func loadView() {
        let title = NSTextField(labelWithString: "Instructions for Claude")
        title.font = .systemFont(ofSize: 14, weight: .semibold)

        text.font = .systemFont(ofSize: 14)
        text.string = ClaudeShared.instructions
        text.isRichText = false
        text.allowsUndo = true
        text.textContainerInset = NSSize(width: 6, height: 8)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.delegate = self
        text.hintText = "Applies to every paper in Quillo.\nNot used anywhere else."
        let scroller = NSScrollView()
        scroller.documentView = text
        scroller.hasVerticalScroller = true
        scroller.borderType = .bezelBorder
        scroller.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [title, scroller])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.setCustomSpacing(10, after: title)
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: 340),
            scroller.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28),
            scroller.heightAnchor.constraint(equalToConstant: 160),
        ])
        view = stack
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(text)
    }

    func textDidChange(_ notification: Notification) {
        ClaudeShared.instructions = text.string
        text.needsDisplay = true
    }
}

/// 빈 칸일 때 흐린 안내 글을 보이는 NSTextView.
extension NSTextView {
    private static var placeholderKey = 0
    @objc var hintText: String? {
        get { objc_getAssociatedObject(self, &Self.placeholderKey) as? String }
        set {
            objc_setAssociatedObject(self, &Self.placeholderKey, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC)
            setValue(newValue.map { NSAttributedString(string: $0, attributes: [.foregroundColor: NSColor.placeholderTextColor,
                                                                                 .font: font ?? .systemFont(ofSize: 14)]) },
                     forKey: "placeholderAttributedString")
        }
    }
}
