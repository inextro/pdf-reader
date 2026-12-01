import AppKit
import ClaudeChat
import PDFKit

/// 서재 앱이 알려 주는 논문 정보. 대화를 파일 경로 대신 서재 항목으로 찾고(옮기거나 이름이 바뀌어도 이어짐),
/// Claude에게 넘길 제목·저자·학회·연도를 서재 정보로 채운다.
public struct ClaudePaperInfo {
    public var key: String
    public var title: String?
    public var authors: String?
    public var venue: String?
    public var year: String?
    public init(key: String, title: String? = nil, authors: String? = nil, venue: String? = nil, year: String? = nil) {
        self.key = key; self.title = title; self.authors = authors; self.venue = venue; self.year = year
    }
}

@MainActor
public enum ClaudeIntegration {
    /// PDF 파일 → 서재 항목. 서재에 없는 PDF면 nil(그때는 파일 경로로 찾는다).
    public static var paperInfo: ((URL) -> ClaudePaperInfo?)?
}

/// 리더 탭들이 함께 쓰는 Claude 설정과 대화 저장소.
enum ClaudeShared {
    /// 대화 저장소.
    static let store = ChatSessionStore()

    private static var lastPrune: Date?

    /// 30일 넘게 안 쓴 대화를 사진과 함께 지운다. 앱을 오래 켜 두어도 지워지도록 패널이 대화를 그리거나 보낼 때마다
    /// 부르고, 실제 정리는 한 시간에 한 번만 한다.
    static func pruneIfNeeded(_ store: ChatSessionStore = store, now: Date = Date()) {
        if let lastPrune, now.timeIntervalSince(lastPrune) < 3600, store === Self.store { return }
        if store === Self.store { lastPrune = now }
        store.prune(olderThan: 30, now: now, imagesDirectory: store.url.deletingLastPathComponent().appendingPathComponent("images"))
    }
    static let settingsDidChange = Notification.Name("QuilloClaudeSettingsDidChange")
    /// 패널을 열어 두었는지. 모든 PDF 탭이 따른다.
    static let panelOpenKey = "readerClaudePanelOpen"
    private static let modelKey = "claudeModel", effortKey = "claudeEffort", pathKey = "claudePath"
    private static let connectedKey = "claudeConnected"
    private static let instructionsKey = "claudeInstructions"

    /// 논문 읽을 때만 쓰는 Claude에 대한 설명(사용자가 적음). 전역 Claude Code 설정은 넘기지 않는다.
    static var instructions: String {
        get { UserDefaults.standard.string(forKey: instructionsKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: instructionsKey); changed() }
    }

    /// 마지막에 고른 모델(기본 Sonnet).
    static var model: ClaudeModel {
        get { UserDefaults.standard.string(forKey: modelKey).flatMap(ClaudeModel.init(rawValue:)) ?? .default }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modelKey); changed() }
    }

    /// 마지막에 고른 effort. 고른 적이 없으면 Claude Code 설정의 effortLevel(없으면 Medium). 늘 명시해서 넘긴다.
    static var effort: ClaudeEffort {
        get {
            UserDefaults.standard.string(forKey: effortKey).flatMap(ClaudeEffort.init(rawValue:))
                ?? ClaudeEffort.userDefault() ?? .medium
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: effortKey); changed() }
    }

    private static let modelIDsKey = "claudeModelIDs"

    /// 별칭(sonnet)이 실제로 가리킨 모델 ID. 돌려 본 적이 없으면 알려진 값.
    static func modelID(for model: ClaudeModel) -> String {
        (UserDefaults.standard.dictionary(forKey: modelIDsKey)?[model.rawValue] as? String) ?? model.knownID
    }

    /// "Sonnet 5.5"
    static func modelName(_ model: ClaudeModel) -> String {
        ClaudeModel.displayName(of: modelID(for: model)) ?? model.title
    }

    /// CLI가 알려 준 모델 ID를 기억한다(다음부터 메뉴에 그 버전을 보인다).
    static func remember(_ id: String, for model: ClaudeModel) {
        var ids = UserDefaults.standard.dictionary(forKey: modelIDsKey) ?? [:]
        guard ids[model.rawValue] as? String != id else { return }
        ids[model.rawValue] = id
        UserDefaults.standard.set(ids, forKey: modelIDsKey)
        changed()
    }

    /// 직접 고른 claude 경로.
    static var configuredPath: String? {
        get { UserDefaults.standard.string(forKey: pathKey) }
        set { UserDefaults.standard.set(newValue, forKey: pathKey); cached = nil }
    }

    /// 처음 연결(Connect)을 마쳤는지. 끊으면(Disconnect) 다시 연결 화면을 보인다.
    static var connected: Bool {
        get { UserDefaults.standard.bool(forKey: connectedKey) }
        set { UserDefaults.standard.set(newValue, forKey: connectedKey); changed() }
    }

    /// 연결할 때 읽은 계정과 버전(앱을 켜 있는 동안만 기억).
    static var account: ClaudeAuthStatus?
    static var version: String?

    private static func changed() { NotificationCenter.default.post(name: settingsDidChange, object: nil) }

    /// 찾은 claude(한 번 찾으면 기억). 못 찾았으면 다음에 다시 찾는다.
    private static var cached: URL?

    /// claude를 찾는다. 로그인 셸까지 볼 수 있어 백그라운드에서 찾고 main에서 돌려준다.
    static func executable(_ completion: @escaping (URL?) -> Void) {
        if let cached { return completion(cached) }
        let configured = configuredPath
        DispatchQueue.global(qos: .userInitiated).async {
            let found = ClaudeLocator.find(configured: configured)
            DispatchQueue.main.async {
                cached = found
                completion(found)
            }
        }
    }

    enum Check { case notInstalled, signedOut(URL), ready(URL, ClaudeAuthStatus) }

    /// 연결 확인: claude가 있는지, 실행되는지, 로그인했는지. API는 부르지 않는다.
    static func check(_ completion: @escaping (Check) -> Void) {
        cached = nil
        executable { url in
            guard let url else { return completion(.notInstalled) }
            DispatchQueue.global(qos: .userInitiated).async {
                let version = ClaudeLocator.version(of: url)
                let auth = version == nil ? nil : ClaudeLocator.authStatus(of: url)
                DispatchQueue.main.async {
                    guard version != nil else { return completion(.notInstalled) }
                    self.version = version
                    self.account = auth
                    if let auth, auth.loggedIn { completion(.ready(url, auth)) } else { completion(.signedOut(url)) }
                }
            }
        }
    }
}

private let bodyFont = NSFont.systemFont(ofSize: 15)

/// 색: 어두운 모드와 밝은 모드에서 따로.
private func dynamic(light: NSColor, dark: NSColor) -> NSColor {
    NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
}
private let cardFill = dynamic(light: NSColor(white: 0, alpha: 0.045), dark: NSColor(white: 1, alpha: 0.07))
private let cardStroke = dynamic(light: NSColor(white: 0, alpha: 0.10), dark: NSColor(white: 1, alpha: 0.12))
private let inputFill = dynamic(light: .white, dark: NSColor(white: 1, alpha: 0.06))

/// 리더 오른쪽 칸: 이 논문에 대해 Claude와 대화한다. 탭(=논문)마다 하나씩 있다.
/// 모양은 Claude 대화창을 따른다: 답은 말풍선 없이 본문으로, 질문은 오른쪽 카드로, 아래에 큰 입력 상자.
final class ClaudePanel: NSViewController {
    /// 지금 파일 위치(탭을 연 뒤 옮겨질 수 있어 그때그때 묻는다).
    private let fileURLProvider: () -> URL?
    private var fileURL: URL? { fileURLProvider() }
    private let displayName: String
    /// 지금 보이는 PDF(파일이 없을 때만 쓴다).
    private let currentPDF: () -> PDFDocument?
    /// 리더가 알려 주는, 지금 화면에 보이는 쪽(1부터).
    var currentPage: () -> Int? = { nil }
    /// 리더에서 고른 글(파란 선택): (쪽, 글). 질문에 함께 보낸다.
    var currentSelection: () -> (page: Int, text: String)? = { nil }
    var clearSelection: () -> Void = {}
    /// 입력 상자 아래 줄 왼쪽: 질문에 붙을 쪽 "p.5". 눌러서 켜고 끈다.
    private let pageButton = NSButton()
    private static let includePageKey = "claudeIncludeViewingPage"
    private var includePage: Bool {
        get { UserDefaults.standard.object(forKey: Self.includePageKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.includePageKey) }
    }
    /// 답의 (p.N)을 누르면 그 쪽으로 간다.
    var onGoToPage: ((Int) -> Void)? {
        get { conversation.onGoToPage }
        set { conversation.onGoToPage = newValue }
    }

    private let newButton = NSButton()
    private let conversation = ClaudeConversationView()
    /// 입력 상자에 붙인 사진(보내기 전).
    private var attachments: [Attachment] = []
    private let attachmentRow = NSStackView()
    private var attachmentHeight: NSLayoutConstraint!
    private let emptyView = NSStackView()
    private let connectView = NSStackView()
    private let activity = NSStackView()
    private let spinner = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let inputCard = CardView()
    private let input = ChatInputView()
    private let inputScroll = NSScrollView()
    private var inputHeight: NSLayoutConstraint!
    private let modelButton = NSButton()
    private let instructionsButton = NSButton()
    private let sendButton = CircleButton()

    private var turn: ChatTurn?
    private var streaming = false
    private var shownConnected: Bool?
    private var context: PaperContext?
    private var preparing = false
    private var startedAt = Date()
    private var timer: Timer?

    /// 대화 키: 서재 논문이면 "item:<서재 항목 key>", 아니면 파일 경로. 경로로 저장된 옛 대화는 처음 볼 때 옮긴다.
    private var key: String {
        if let cachedKey { return cachedKey }
        let k = resolveKey()
        cachedKey = k
        return k
    }
    /// 대화를 다시 그리거나 보낼 때 새로 찾는다(그사이 파일이 옮겨졌거나 서재에 들어왔을 수 있다).
    private var cachedKey: String?

    private func resolveKey() -> String {
        guard let url = fileURL else { return "untitled:\(displayName)" }
        return ChatKey.resolve(path: url.path, itemKey: ClaudeIntegration.paperInfo?(url)?.key, store: store)
    }
    private let store: ChatSessionStore

    init(fileURL: @escaping () -> URL?, displayName: String, store: ChatSessionStore = ClaudeShared.store,
         currentPDF: @escaping () -> PDFDocument?) {
        self.fileURLProvider = fileURL
        self.displayName = displayName
        self.store = store
        self.currentPDF = currentPDF
        super.init(nibName: nil, bundle: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged),
                                               name: ClaudeShared.settingsDidChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var isRunning: Bool { turn != nil }

    // MARK: 화면

    override func viewWillAppear() {
        super.viewWillAppear()
        // 다시 열 때(앱을 며칠 켜 둔 뒤 등) 30일 지난 대화가 남아 있지 않게 한다.
        if isViewLoaded, ClaudeShared.connected { reloadMessages() }
    }

    override func loadView() {
        let view = NSView()

        // 머리줄: Claude 이름, 새 대화
        let mark = PanelIcon.view(size: 12)
        let title = NSTextField(labelWithString: "Claude")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.textColor = .secondaryLabelColor
        newButton.bezelStyle = .toolbar
        newButton.isBordered = false
        newButton.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "New Conversation")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        newButton.contentTintColor = .secondaryLabelColor
        newButton.toolTip = "New conversation about this paper"
        newButton.target = self
        newButton.action = #selector(newConversation(_:))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        // 설명 버튼: 입력 상자 바로 위 왼쪽에 늘 보인다.
        instructionsButton.isBordered = false
        instructionsButton.image = NSImage(systemSymbolName: "text.badge.star", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        instructionsButton.imagePosition = .imageLeading
        instructionsButton.target = self
        instructionsButton.action = #selector(editInstructions(_:))
        instructionsButton.translatesAutoresizingMaskIntoConstraints = false
        let header = NSStackView(views: [mark, title, spacer, newButton])
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false

        // 메시지 목록(웹 보기: Markdown·수식·표)
        conversation.translatesAutoresizingMaskIntoConstraints = false

        buildEmptyView()
        connectView.orientation = .vertical
        connectView.alignment = .centerX
        connectView.spacing = 12
        connectView.translatesAutoresizingMaskIntoConstraints = false

        // 답을 기다리는 동안: 돌아가는 표시 + "Thinking… 3s"
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        activity.setViews([spinner, statusLabel], in: .leading)
        activity.spacing = 6
        activity.translatesAutoresizingMaskIntoConstraints = false
        activity.isHidden = true

        // 입력 상자: 위는 글, 아래 줄은 모델 메뉴와 보내기
        input.font = bodyFont
        input.isRichText = false
        input.allowsUndo = true
        input.drawsBackground = false
        input.textContainerInset = NSSize(width: 2, height: 4)
        input.isVerticallyResizable = true
        input.autoresizingMask = [.width]
        input.textContainer?.widthTracksTextView = true
        input.placeholder = "Ask Claude"
        input.onSubmit = { [weak self] in self?.send() }
        input.onChange = { [weak self] in self?.inputChanged() }
        input.onImages = { [weak self] in self?.attach($0) }
        inputScroll.documentView = input
        inputScroll.hasVerticalScroller = true
        inputScroll.autohidesScrollers = true
        inputScroll.drawsBackground = false
        inputScroll.borderType = .noBorder
        inputScroll.translatesAutoresizingMaskIntoConstraints = false

        modelButton.isBordered = false
        modelButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        modelButton.imagePosition = .imageTrailing
        modelButton.contentTintColor = .secondaryLabelColor
        modelButton.target = self
        modelButton.action = #selector(showModelPicker(_:))
        modelButton.translatesAutoresizingMaskIntoConstraints = false
        modelButton.toolTip = "Model and effort for the next question"

        sendButton.target = self
        sendButton.action = #selector(sendOrStop(_:))
        sendButton.translatesAutoresizingMaskIntoConstraints = false

        inputCard.fill = inputFill
        inputCard.radius = 14
        inputCard.translatesAutoresizingMaskIntoConstraints = false
        attachmentRow.spacing = 8
        attachmentRow.alignment = .centerY
        attachmentRow.translatesAutoresizingMaskIntoConstraints = false
        pageButton.isBordered = false
        pageButton.imagePosition = .imageLeading
        pageButton.target = self
        pageButton.action = #selector(togglePage(_:))
        pageButton.translatesAutoresizingMaskIntoConstraints = false
        pageButton.lineBreakMode = .byTruncatingTail
        pageButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for sub in [attachmentRow, inputScroll, pageButton, modelButton, sendButton] as [NSView] { inputCard.addSubview(sub) }

        for sub in [header, conversation, emptyView, connectView, activity, instructionsButton, inputCard] as [NSView] { view.addSubview(sub) }
        attachmentHeight = attachmentRow.heightAnchor.constraint(equalToConstant: 0)
        inputHeight = inputScroll.heightAnchor.constraint(equalToConstant: 26)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            conversation.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            conversation.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            conversation.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyView.centerYAnchor.constraint(equalTo: conversation.centerYAnchor),
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            connectView.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -20),
            connectView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            connectView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            activity.topAnchor.constraint(equalTo: conversation.bottomAnchor, constant: 4),
            activity.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            activity.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -18),
            instructionsButton.topAnchor.constraint(equalTo: activity.bottomAnchor, constant: 6),
            instructionsButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            inputCard.topAnchor.constraint(equalTo: instructionsButton.bottomAnchor, constant: 6),
            inputCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            inputCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            inputCard.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            attachmentRow.topAnchor.constraint(equalTo: inputCard.topAnchor, constant: 10),
            attachmentRow.leadingAnchor.constraint(equalTo: inputCard.leadingAnchor, constant: 12),
            attachmentRow.trailingAnchor.constraint(lessThanOrEqualTo: inputCard.trailingAnchor, constant: -12),
            attachmentHeight,
            inputScroll.topAnchor.constraint(equalTo: attachmentRow.bottomAnchor, constant: 0),
            inputScroll.leadingAnchor.constraint(equalTo: inputCard.leadingAnchor, constant: 12),
            inputScroll.trailingAnchor.constraint(equalTo: inputCard.trailingAnchor, constant: -12),
            inputHeight,
            sendButton.topAnchor.constraint(equalTo: inputScroll.bottomAnchor, constant: 8),
            sendButton.trailingAnchor.constraint(equalTo: inputCard.trailingAnchor, constant: -10),
            sendButton.bottomAnchor.constraint(equalTo: inputCard.bottomAnchor, constant: -10),
            sendButton.widthAnchor.constraint(equalToConstant: 28),
            sendButton.heightAnchor.constraint(equalToConstant: 28),
            modelButton.centerYAnchor.constraint(equalTo: sendButton.centerYAnchor),
            modelButton.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),
            pageButton.leadingAnchor.constraint(equalTo: inputCard.leadingAnchor, constant: 12),
            pageButton.centerYAnchor.constraint(equalTo: sendButton.centerYAnchor),
            modelButton.leadingAnchor.constraint(greaterThanOrEqualTo: pageButton.trailingAnchor, constant: 8),
        ])
        self.view = view
        settingsChanged()
        updateSendButton()
        updatePageButton()
    }

    /// 패널을 열 때: 연결하지 않았으면 연결 화면, 했으면 입력창에 포커스.
    func focusInput() {
        guard ClaudeShared.connected else { return }
        view.window?.makeFirstResponder(input)
    }

    @objc private func settingsChanged() {
        guard isViewLoaded else { return }
        updateModelButton()
        let connected = ClaudeShared.connected
        // 모델·effort·설명만 바뀌었으면 대화를 다시 그리지 않는다(설명을 칠 때마다 그리지 않게).
        if connected == shownConnected {
            if connected, !emptyView.isHidden { updateEmptyView() }
            return
        }
        shownConnected = connected
        connectView.isHidden = connected
        conversation.isHidden = !connected
        inputCard.isHidden = !connected
        newButton.isHidden = !connected
        instructionsButton.isHidden = !connected
        if connected {
            reloadMessages()
        } else {
            emptyView.isHidden = true
            showConnect(.intro)
        }
    }

    // MARK: 처음 연결

    private enum ConnectStep { case intro, checking, notInstalled, signedOut, connected(ClaudeAuthStatus), failed(String) }

    private func showConnect(_ step: ConnectStep) {
        connectView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        func label(_ text: String, size: CGFloat = 14, weight: NSFont.Weight = .regular,
                   color: NSColor = .secondaryLabelColor) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: text)
            l.font = .systemFont(ofSize: size, weight: weight)
            l.textColor = color
            l.alignment = .center
            l.isSelectable = true
            return l
        }
        func button(_ title: String, _ action: Selector, primary: Bool = false) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.controlSize = .large
            b.font = .systemFont(ofSize: 14, weight: primary ? .semibold : .regular)
            if primary { b.keyEquivalent = "\r"; b.bezelColor = .controlAccentColor }
            return b
        }
        let icon = PanelIcon.view(size: 36)
        var views: [NSView] = [icon, label("Connect Claude", size: 19, weight: .semibold, color: .labelColor)]
        switch step {
        case .intro:
            views += [label("Uses Claude Code on this Mac."),
                      button("Connect", #selector(connect(_:)), primary: true)]
        case .checking:
            let progress = NSProgressIndicator()
            progress.style = .spinning
            progress.controlSize = .small
            progress.startAnimation(nil)
            views += [progress]
        case .notInstalled:
            views += [label("Claude Code not found."),
                      buttons([button("Check Again", #selector(connect(_:)), primary: true),
                               button("Choose claude…", #selector(chooseCLI(_:)))])]
        case .signedOut:
            views += [label("Not signed in."),
                      buttons([button("Sign In…", #selector(signIn(_:)), primary: true),
                               button("Check Again", #selector(connect(_:)))])]
        case .connected(let account):
            // 어느 계정·요금제로 쓰는지 보이고 Start를 누르면 대화 화면으로 간다.
            views[1] = label("Connected", size: 19, weight: .semibold, color: .labelColor)
            let who = [account.email, account.planName.map { "\($0) plan" }].compactMap { $0 }.joined(separator: " · ")
            if !who.isEmpty { views.append(label(who)) }
            if let version = ClaudeShared.version { views.append(label("Claude Code \(version.replacingOccurrences(of: " (Claude Code)", with: ""))", size: 12, color: .tertiaryLabelColor)) }
            views.append(button("Start", #selector(startChatting(_:)), primary: true))
        case .failed(let text):
            views += [label(text), button("Try Again", #selector(connect(_:)), primary: true)]
        }
        for v in views { connectView.addArrangedSubview(v) }
        connectView.setCustomSpacing(16, after: icon)
    }

    private func buttons(_ list: [NSButton]) -> NSView {
        let row = NSStackView(views: list)
        row.spacing = 10
        return row
    }

    @objc private func connect(_ sender: Any?) {
        showConnect(.checking)
        ClaudeShared.check { [weak self] result in
            switch result {
            case .notInstalled: self?.showConnect(.notInstalled)
            case .signedOut: self?.showConnect(.signedOut)
            case .ready(_, let account):
                self?.showConnect(.connected(account))
            }
        }
    }

    @objc private func startChatting(_ sender: Any?) {
        ClaudeShared.connected = true
        focusInput()
    }

    /// 터미널에서 `claude auth login`을 연다(브라우저로 로그인). 끝나면 Check Again.
    @objc private func signIn(_ sender: Any?) {
        ClaudeShared.executable { url in
            let command = (url?.path ?? "claude").replacingOccurrences(of: "\"", with: "\\\"")
            let script = "tell application \"Terminal\"\nactivate\ndo script \"\\\"\(command)\\\" auth login\"\nend tell"
            NSAppleScript(source: script)?.executeAndReturnError(nil)
        }
        showConnect(.signedOut)
    }

    @objc private func disconnect(_ sender: Any?) {
        ClaudeShared.connected = false
    }

    @objc private func chooseCLI(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.message = "Choose the claude command (for example ~/.local/bin/claude)."
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ClaudeShared.configuredPath = url.path
        connect(nil)
    }

    // MARK: 모델 고르기(입력 상자 아래 줄), 설명(머리줄)

    /// "Sonnet 5.5 · High ⌄"
    private func updateModelButton() {
        let title = "\(ClaudeShared.modelName(ClaudeShared.model)) · \(ClaudeShared.effort.label)"
        modelButton.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        let set = !ClaudeShared.instructions.isEmpty
        let color: NSColor = set ? .controlAccentColor : .secondaryLabelColor
        instructionsButton.contentTintColor = color
        instructionsButton.attributedTitle = NSAttributedString(string: set ? " Instructions for Claude · On" : " Instructions for Claude · Off",
                                                                attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: color])
        instructionsButton.toolTip = "Tell Claude about you and how to answer. Applies to every paper in Quillo."
    }

    private var popover: NSPopover?

    private func show(_ controller: NSViewController, from button: NSView, edge: NSRectEdge) {
        popover?.performClose(nil)
        let p = NSPopover()
        p.behavior = .transient
        p.contentViewController = controller
        p.show(relativeTo: button.bounds, of: button, preferredEdge: edge)
        popover = p
    }

    @objc private func showModelPicker(_ sender: Any?) {
        let picker = ModelPickerController()
        picker.onDisconnect = { [weak self] in
            self?.popover?.performClose(nil)
            ClaudeShared.connected = false
        }
        show(picker, from: modelButton, edge: .maxY)
    }

    @objc private func editInstructions(_ sender: Any?) {
        show(InstructionsController(), from: instructionsButton, edge: .maxY)
    }

    // MARK: 보고 있는 쪽

    /// 리더에서 쪽을 넘길 때 부른다.
    func viewingPageChanged() {
        guard isViewLoaded else { return }
        updatePageButton()
    }

    private func updatePageButton() {
        // 고른 글이 있으면 그 글을, 없으면 보고 있는 쪽을 보인다.
        if let selection = currentSelection() {
            pageButton.isHidden = false
            let preview = selection.text.count > 28 ? String(selection.text.prefix(28)) + "…" : selection.text
            pageButton.image = NSImage(systemSymbolName: "text.quote", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
            pageButton.contentTintColor = .controlAccentColor
            pageButton.attributedTitle = NSAttributedString(string: " “\(preview)” p.\(selection.page)", attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.controlAccentColor,
            ])
            pageButton.toolTip = "The selected text is sent with your question. Click to deselect."
            return
        }
        guard let page = currentPage() else { pageButton.isHidden = true; return }
        pageButton.isHidden = false
        let on = includePage
        let color: NSColor = on ? .secondaryLabelColor : .tertiaryLabelColor
        pageButton.image = NSImage(systemSymbolName: on ? "doc.text" : "doc", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
        pageButton.contentTintColor = color
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: color]
        if !on { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        pageButton.attributedTitle = NSAttributedString(string: " p.\(page)", attributes: attrs)
        pageButton.toolTip = on ? "Claude knows you are looking at page \(page). Click to stop sending it."
                                : "Click to tell Claude which page you are looking at."
    }

    @objc private func togglePage(_ sender: Any?) {
        if currentSelection() != nil {
            clearSelection()
        } else {
            includePage.toggle()
        }
        updatePageButton()
    }

    // MARK: 입력

    private func inputChanged() {
        updateSendButton()
        // 입력 상자는 글에 맞춰 늘어난다(한 줄 ~ 7줄 정도).
        guard let layout = input.layoutManager, let container = input.textContainer else { return }
        layout.ensureLayout(for: container)
        let height = layout.usedRect(for: container).height + input.textContainerInset.height * 2
        inputHeight.constant = min(max(26, ceil(height)), 160)
    }

    private func updateSendButton() {
        let running = turn != nil || preparing
        sendButton.symbol = running ? "stop.fill" : "arrow.up"
        sendButton.isEnabled = running || hasQuestion
        sendButton.toolTip = running ? "Stop" : "Send (Return)"
        sendButton.needsDisplay = true
    }

    private var hasQuestion: Bool { !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // MARK: 사진

    /// 보내기 전 사진: 보낼 데이터와 입력 상자에 보일 썸네일.
    struct Attachment {
        var data: Data
        var mediaType: String
        var thumbnail: NSImage
    }

    /// 긴 변 1600px로 줄여 PNG로(3.5MB를 넘으면 JPEG). API의 사진 한도(5MB)를 넘지 않게 한다.
    static func encode(_ image: NSImage) -> Attachment? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, 1600 / CGFloat(max(cg.width, cg.height)))
        let size = NSSize(width: max(1, CGFloat(cg.width) * scale), height: max(1, CGFloat(cg.height) * scale))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSImage(cgImage: cg, size: size).draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        if let png = rep.representation(using: .png, properties: [:]), png.count < 3_500_000 {
            return Attachment(data: png, mediaType: "image/png", thumbnail: image)
        }
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return nil }
        return Attachment(data: jpeg, mediaType: "image/jpeg", thumbnail: image)
    }

    private func attach(_ images: [NSImage]) {
        for image in images.prefix(max(0, 5 - attachments.count)) {
            if let a = Self.encode(image) { attachments.append(a) }
        }
        rebuildAttachmentRow()
        updateSendButton()
    }

    private func clearAttachments() {
        attachments = []
        rebuildAttachmentRow()
    }

    private func rebuildAttachmentRow() {
        attachmentRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, a) in attachments.enumerated() {
            let thumb = AttachmentThumbnail(image: a.thumbnail) { [weak self] in
                self?.attachments.remove(at: i)
                self?.rebuildAttachmentRow()
                self?.updateSendButton()
            }
            attachmentRow.addArrangedSubview(thumb)
        }
        attachmentHeight.constant = attachments.isEmpty ? 0 : 56
    }

    /// 보낸 사진은 Claude 폴더의 images/에 남긴다(대화를 다시 그릴 때 보인다).
    private var imageDirectory: URL { store.url.deletingLastPathComponent().appendingPathComponent("images", isDirectory: true) }

    private func saveImage(_ a: Attachment) -> String? {
        let name = UUID().uuidString.lowercased() + (a.mediaType == "image/png" ? ".png" : ".jpg")
        do {
            try FileManager.default.createDirectory(at: imageDirectory, withIntermediateDirectories: true)
            try a.data.write(to: imageDirectory.appendingPathComponent(name))
            return name
        } catch { return nil }
    }

    private var thumbnails: [String: String] = [:]

    /// 질문 카드에 보일 작은 사진(data URL, 긴 변 240px).
    private func thumbnailURL(_ name: String) -> String? {
        if let cached = thumbnails[name] { return cached }
        guard let image = NSImage(contentsOf: imageDirectory.appendingPathComponent(name)),
              let small = Self.encodeThumbnail(image) else { return nil }
        let url = "data:image/jpeg;base64," + small.base64EncodedString()
        thumbnails[name] = url
        return url
    }

    private static func encodeThumbnail(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, 240 / CGFloat(max(cg.width, cg.height)))
        let size = NSSize(width: max(1, CGFloat(cg.width) * scale), height: max(1, CGFloat(cg.height) * scale))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        NSImage(cgImage: cg, size: size).draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    // MARK: 메시지

    private func buildEmptyView() {
        emptyView.orientation = .vertical
        emptyView.alignment = .centerX
        emptyView.spacing = 8
        emptyView.translatesAutoresizingMaskIntoConstraints = false
    }

    private func updateEmptyView() {
        emptyView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let headline = NSTextField(wrappingLabelWithString: "Ask anything about this paper.")
        headline.font = .systemFont(ofSize: 15)
        headline.textColor = .tertiaryLabelColor
        headline.alignment = .center
        emptyView.setViews([headline], in: .center)
    }

    private func reloadMessages() {
        cachedKey = nil
        ClaudeShared.pruneIfNeeded(store)
        let messages = store.session(for: key)?.messages ?? []
        conversation.render(messages.map(webMessage))
        streaming = false
        updateEmptyView()
        emptyView.isHidden = !messages.isEmpty || !ClaudeShared.connected
    }

    /// 웹 보기에 넘길 메시지 하나.
    private func webMessage(_ message: ChatMessage) -> [String: Any] {
        var m: [String: Any] = ["role": message.role.rawValue, "text": message.text]
        if let selection = message.selection { m["selection"] = ["page": selection.page, "text": selection.text] }
        if let names = message.images, !names.isEmpty { m["images"] = names.compactMap(thumbnailURL) }
        if let duration = message.duration, duration >= 1 { m["worked"] = "Worked for \(Self.durationText(duration))" }
        if let error = message.error { m["error"] = error }
        if message.stopped { m["stopped"] = true }
        let model = message.model.flatMap(ClaudeModel.displayName(of:))
        m["footer"] = [Self.timeFormatter.string(from: message.date), model].compactMap { $0 }.joined(separator: " · ")
        return m
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    static func durationText(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s < 60 ? "\(s)s" : "\(s / 60)m \(s % 60)s"
    }

    // MARK: 보내기

    @objc private func sendOrStop(_ sender: Any?) {
        if turn != nil { turn?.stop() } else if !preparing { send() }
    }

    private func send() {
        let question = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ClaudeShared.connected, !question.isEmpty, turn == nil, !preparing else { return }
        cachedKey = nil
        // 오래 켜 둔 동안 30일이 지났으면 먼저 지우고 새 대화로 시작한다.
        let before = store.session(for: key) != nil
        ClaudeShared.pruneIfNeeded(store)
        if before, store.session(for: key) == nil { reloadMessages() }
        preparing = true
        updateSendButton()
        showActivity("Preparing…")
        ClaudeShared.executable { [weak self] executable in
            guard let self else { return }
            guard let executable else {
                self.preparing = false
                self.hideActivity()
                self.updateSendButton()
                ClaudeShared.connected = false
                return self.showConnect(.notInstalled)
            }
            self.prepareContext { context in
                self.preparing = false
                guard let context else {
                    self.showActivity("Couldn't read this PDF.", spinning: false)
                    return self.updateSendButton()
                }
                self.confirmContext(context)
                self.start(question, context: context, executable: executable)
            }
        }
    }

    private func start(_ question: String, context: PaperContext, executable: URL) {
        input.string = ""
        inputChanged()
        let images = attachments
        clearAttachments()
        let names = images.compactMap { saveImage($0) }
        let selected = currentSelection()
        let request = ChatTurn.Request(key: key, context: context, question: question,
                                       selection: selected.map { PaperContext.Highlight(page: $0.page, text: $0.text) },
                                       images: images.map { .image($0.data, mediaType: $0.mediaType) }, imageNames: names,
                                       viewingPage: includePage ? currentPage() : nil,
                                       model: ClaudeShared.model, effort: ClaudeShared.effort)
        let turn = ChatTurn(request: request, environment: .init(executable: executable, instructions: ClaudeShared.instructions), store: store,
                            onText: { [weak self] in self?.stream($0) },
                            onStatus: { [weak self] in self?.showActivity($0 ?? "Thinking…") },
                            onDone: { [weak self] _ in self?.finished() })
        self.turn = turn
        // 보낸 글은 PDF에서 선택을 풀어 다음 질문에 다시 붙지 않게 한다.
        if selected != nil { clearSelection(); updatePageButton() }
        emptyView.isHidden = true
        conversation.appendUser(webMessage(request.userMessage))
        startedAt = Date()
        showActivity("Thinking…")
        updateSendButton()
        turn.start()
    }

    private var activityText = ""

    private func showActivity(_ text: String, spinning: Bool = true) {
        activityText = text
        activity.isHidden = false
        if spinning { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        updateActivityLabel()
        guard spinning else { return }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updateActivityLabel() }
        }
    }

    private func updateActivityLabel() {
        let seconds = Date().timeIntervalSince(startedAt)
        statusLabel.stringValue = turn != nil && seconds >= 2 ? "\(activityText)  \(Self.durationText(seconds))" : activityText
    }

    private func hideActivity() {
        timer?.invalidate()
        timer = nil
        spinner.stopAnimation(nil)
        activity.isHidden = true
    }

    private func stream(_ text: String) {
        if !streaming { streaming = true; activityText = "Writing…" }
        conversation.stream(text)
    }

    private func finished() {
        if let id = turn?.resolvedModel { ClaudeShared.remember(id, for: turn?.request.model ?? ClaudeShared.model) }
        turn = nil
        hideActivity()
        updateSendButton()
        reloadMessages()
    }

    fileprivate func previewState(status: String, draft: String) {
        if !status.isEmpty { showActivity(status) }
        if !draft.isEmpty { input.string = draft; input.didChangeText() }
    }
    var conversationForPreview: ClaudeConversationView { conversation }
    fileprivate func previewConnected(_ account: ClaudeAuthStatus) { showConnect(.connected(account)) }

    /// 멈춤(탭을 닫을 때).
    func stopRunning() { turn?.stop() }

    /// 다른 곳에서 고친 PDF를 다시 읽었다. 다음 질문 때 본문을 새로 만든다.
    func documentDidChange() { context = nil }

    /// PaperContext는 파일에서 따로 열어 백그라운드에서 만든다(보이는 PDF와 섞이지 않게).
    private func prepareContext(_ completion: @escaping (PaperContext?) -> Void) {
        if let context { return completion(context) }
        let url = fileURL, name = displayName
        let fallback = url == nil ? currentPDF() : nil
        // 서재 논문이면 서재의 제목·저자·학회·연도를 쓴다.
        let info = url.flatMap { ClaudeIntegration.paperInfo?($0) }
        DispatchQueue.global(qos: .userInitiated).async {
            let document = url.flatMap(PDFDocument.init(url:)) ?? fallback
            let pdfTitle = (document?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)
                .flatMap { $0.trimmingCharacters(in: .whitespaces).count > 8 ? $0 : nil }
            let meta = PaperContext.Meta(title: info?.title ?? pdfTitle ?? name, authors: info?.authors,
                                         venue: info?.venue, year: info?.year)
            let context = document.map { PaperContext.from(document: $0, meta: meta) }
            DispatchQueue.main.async { [weak self] in
                self?.context = context
                completion(context)
            }
        }
    }

    /// 대화를 시작한 뒤 논문 파일이 바뀌었으면 새 대화로 할지 묻는다.
    private func confirmContext(_ context: PaperContext) {
        guard let session = store.session(for: key), !session.isFresh, session.contextHash != context.contextHash
        else { return }
        let alert = NSAlert()
        alert.messageText = "This PDF has changed since the conversation started."
        alert.informativeText = "Start a new conversation so Claude reads the current file?"
        alert.addButton(withTitle: "New Conversation")
        alert.addButton(withTitle: "Keep Conversation")
        if alert.runModal() == .alertFirstButtonReturn {
            try? store.remove(key)
            reloadMessages()
        } else {
            // 계속 이어 가면 다시 묻지 않는다.
            var kept = session
            kept.contextHash = context.contextHash
            try? store.set(kept, for: key)
        }
    }

    @objc private func newConversation(_ sender: Any?) {
        guard turn == nil, store.session(for: key) != nil else { return }
        let alert = NSAlert()
        alert.messageText = "Start a new conversation?"
        alert.informativeText = "The current conversation about this paper will be removed."
        alert.addButton(withTitle: "New Conversation")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        try? store.remove(key)
        reloadMessages()
        focusInput()
    }
}

// MARK: - 부품

/// 입력 상자 위의 사진 썸네일. 오른쪽 위 ×로 뺀다.
private final class AttachmentThumbnail: NSView {
    init(image: NSImage, onRemove: @escaping () -> Void) {
        self.onRemove = onRemove
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 8
        imageView.layer?.masksToBounds = true
        imageView.layer?.borderWidth = 1
        imageView.layer?.borderColor = NSColor.separatorColor.cgColor
        imageView.translatesAutoresizingMaskIntoConstraints = false
        let remove = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove") ?? NSImage(),
                              target: self, action: #selector(removeTapped))
        remove.isBordered = false
        remove.contentTintColor = .secondaryLabelColor
        remove.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        addSubview(remove)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 56), heightAnchor.constraint(equalToConstant: 56),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor), imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 50), imageView.heightAnchor.constraint(equalToConstant: 50),
            remove.topAnchor.constraint(equalTo: topAnchor), remove.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private let onRemove: () -> Void
    @objc private func removeTapped() { onRemove() }
}

/// 둥근 카드(질문, 입력 상자).
private final class CardView: NSView {
    var fill: NSColor = .clear
    var stroke: NSColor = cardStroke
    var radius: CGFloat = 12

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// 보내기·멈춤: 꽉 찬 동그라미 안의 화살표(못 누를 때는 흐리게).
private final class CircleButton: NSButton {
    var symbol = "arrow.up"

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
        (isEnabled ? NSColor.labelColor : NSColor.quaternaryLabelColor).setFill()
        circle.fill()
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: symbol == "stop.fill" ? 10 : 13, weight: .bold)) else { return }
        let tinted = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            NSColor.windowBackgroundColor.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        let rect = NSRect(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2,
                          width: image.size.width, height: image.size.height)
        // 버튼은 뒤집힌 좌표라 respectFlipped로 그린다(안 그러면 화살표가 아래를 향한다).
        tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: isHighlighted ? 0.6 : 1,
                    respectFlipped: true, hints: nil)
    }
}

/// 여러 줄 입력창. Return은 보내기, ⇧Return은 줄바꿈. 한글 조합 중의 Return은 조합 확정으로 둔다.
final class ChatInputView: NSTextView {
    var onSubmit: (() -> Void)?
    var onChange: (() -> Void)?
    /// 사진을 붙여 넣거나 끌어다 놓았을 때.
    var onImages: (([NSImage]) -> Void)?
    var placeholder = ""

    /// ⌘V가 읽을 클립보드(검사에서 바꾼다).
    var pasteboard: NSPasteboard = .general

    /// ⌘V: 사진이 있으면(스크린샷 복사 등) 글 대신 사진으로 붙인다.
    override func paste(_ sender: Any?) {
        if let images = Self.images(from: pasteboard) { onImages?(images) } else { super.paste(sender) }
    }

    /// 글자 전용 칸이라 클립보드에 사진만 있으면 NSTextView가 Paste를 꺼 버린다. 사진이 있으면 켜 둔다.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), Self.images(from: pasteboard) != nil { return true }
        return super.validateUserInterfaceItem(item)
    }

    // 사진 파일·사진을 끌어다 놓기
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL, .png, .tiff]
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.images(from: sender.draggingPasteboard) != nil ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.images(from: sender.draggingPasteboard) != nil ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let images = Self.images(from: sender.draggingPasteboard) { onImages?(images); return true }
        return super.performDragOperation(sender)
    }

    static func images(from pasteboard: NSPasteboard) -> [NSImage]? {
        // 파일(사진 파일을 Finder에서 복사·끌기)
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true,
                .urlReadingContentsConformToTypes: ["public.image"]]) as? [URL], !urls.isEmpty {
            let images = urls.compactMap(NSImage.init(contentsOf:))
            return images.isEmpty ? nil : images
        }
        guard pasteboard.canReadObject(forClasses: [NSImage.self], options: nil),
              let images = pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage], !images.isEmpty else { return nil }
        // 글도 함께 있으면 글을 붙인다(웹·문서에서 복사한 글은 그림 표현이 같이 오기도 한다).
        // 다만 브라우저의 '이미지 복사'처럼 글이 주소 한 줄뿐이면 사진으로 본다.
        if let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
           !(text.hasPrefix("http") && !text.contains(" ") && !text.contains("\n")) {
            return nil
        }
        return images
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, !hasMarkedText(), !event.modifierFlags.contains(.shift), !event.modifierFlags.contains(.option) {
            onSubmit?()
            return
        }
        super.keyDown(with: event)
    }

    override func didChangeText() {
        super.didChangeText()
        onChange?()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let origin = NSPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5),
                             y: textContainerInset.height)
        (placeholder as NSString).draw(at: origin, withAttributes: [
            .font: font ?? bodyFont, .foregroundColor: NSColor.placeholderTextColor,
        ])
    }
}

/// 화면에 창을 띄우지 않고 패널을 그림으로 그린다(pmcheck에서 모양 확인용).
public enum ClaudePanelPreview {
    /// 검사용: 이 클립보드로 입력 칸의 Paste가 켜지는지, 누르면 사진 몇 장이 붙는지.
    public static func pasteForCheck(_ pasteboard: NSPasteboard) -> (enabled: Bool, images: Int) {
        let input = ChatInputView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        input.isRichText = false
        input.pasteboard = pasteboard
        var count = 0
        input.onImages = { count = $0.count }
        let item = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let enabled = input.validateUserInterfaceItem(item)
        input.paste(nil)
        return (enabled, count)
    }

    /// 모델 고르기 창, 설명 창을 그림으로.
    public static func renderPopovers(dark: Bool) -> [String: Data] {
        ClaudeShared.account = ClaudeAuthStatus(loggedIn: true, email: "me@example.com", subscription: "team")
        var out: [String: Data] = [:]
        for (name, controller) in [("picker", ModelPickerController() as NSViewController), ("instructions", InstructionsController())] {
            let view = controller.view
            view.layoutSubtreeIfNeeded()
            let size = view.fittingSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let background = PreviewBackground(frame: NSRect(origin: .zero, size: size))
            window.contentView = background
            view.frame = background.bounds
            background.addSubview(view)
            view.layoutSubtreeIfNeeded()
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                guard let rep = background.bitmapImageRepForCachingDisplay(in: background.bounds) else { return }
                background.cacheDisplay(in: background.bounds, to: rep)
                out[name] = rep.representation(using: .png, properties: [:])
            }
        }
        return out
    }

    /// 검사용: 사진을 보낼 꼴로 줄인 결과(데이터 크기, 종류, 가로·세로 픽셀).
    public static func encodeForCheck(_ image: NSImage) -> (bytes: Int, mediaType: String, pixels: CGSize)? {
        guard let a = ClaudePanel.encode(image), let rep = NSBitmapImageRep(data: a.data) else { return nil }
        return (a.data.count, a.mediaType, CGSize(width: rep.pixelsWide, height: rep.pixelsHigh))
    }

    public static func render(messages: [ChatMessage], size: NSSize, dark: Bool, status: String = "",
                              draft: String = "", connected: Bool = true, showConnectedStep: Bool = false,
                              selection: (page: Int, text: String)? = nil, storeURL: URL) -> Data? {
        let store = ChatSessionStore(url: storeURL)
        let fileURL = URL(fileURLWithPath: "/preview/paper.pdf")
        if !messages.isEmpty {
            try? store.set(ChatSession(contextHash: "preview", messages: messages), for: fileURL.path)
        }
        let wasConnected = ClaudeShared.connected
        ClaudeShared.connected = connected
        ClaudeShared.account = ClaudeAuthStatus(loggedIn: true, email: "me@example.com", subscription: "team")
        defer { ClaudeShared.connected = wasConnected }
        let panel = ClaudePanel(fileURL: { fileURL }, displayName: "paper", store: store) { nil }
        panel.currentPage = { 5 }
        panel.currentSelection = { selection }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        _ = panel.view
        panel.previewState(status: status, draft: draft)
        if showConnectedStep {
            ClaudeShared.version = "2.1.332 (Claude Code)"
            panel.previewConnected(ClaudeShared.account!)
        }
        // 실제 앱에서는 inspector 칸이 배경을 그린다. 미리보기에서는 창 배경색을 깐다.
        let background = PreviewBackground(frame: NSRect(origin: .zero, size: size))
        let view = panel.view
        view.frame = background.bounds
        view.autoresizingMask = [.width, .height]
        window.contentView = background
        background.addSubview(view)
        view.layoutSubtreeIfNeeded()
        // 웹 보기는 cacheDisplay로 그려지지 않는다. 페이지가 준비되면 따로 찍어 그 자리에 겹친다.
        let web = panel.conversationForPreview
        func spin(_ seconds: TimeInterval, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        spin(10) { web.isReady }
        spin(0.8) { false }
        var shot: NSImage?
        var shotDone = web.isHidden
        if !web.isHidden { web.snapshot { shot = $0; shotDone = true } }
        spin(5) { shotDone }
        var png: Data?
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            guard let rep = background.bitmapImageRepForCachingDisplay(in: background.bounds) else { return }
            background.cacheDisplay(in: background.bounds, to: rep)
            if let shot {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                shot.draw(in: web.convert(web.bounds, to: background))
                NSGraphicsContext.restoreGraphicsState()
            }
            png = rep.representation(using: .png, properties: [:])
        }
        return png
    }
}

private final class PreviewBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }
}

/// 패널 표시 아이콘. 이 Mac에 Claude 데스크톱 앱이 있으면 그 앱의 공식 아이콘을 쓰고(레포에 로고 파일을 넣지 않는다),
/// 없으면 기본 기호 sparkles를 쓴다. 직접 그린 로고는 쓰지 않는다(정민 결정 2026-11-30).
enum PanelIcon {
    private static let claudeApp: URL? = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")

    static func image(size: CGFloat) -> NSImage? {
        if let app = claudeApp {
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            // 앱 아이콘은 둘레에 여백이 있어 조금 크게 잡는다.
            icon.size = NSSize(width: size * 1.25, height: size * 1.25)
            return icon
        }
        return NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Claude")?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
    }

    static func view(size: CGFloat) -> NSImageView {
        let view = NSImageView(image: image(size: size) ?? NSImage())
        if claudeApp == nil { view.contentTintColor = .secondaryLabelColor }
        return view
    }
}
