import Foundation

/// 시스템 프롬프트(system.md). `--system-prompt-file`로 Claude Code 기본 프롬프트를 통째로 바꾼다.
public enum ClaudeSystemPrompt {
    public static let text = """
    You are a reading assistant inside Quillo, helping one researcher read one academic paper.
    - The paper is attached as a PDF (the message says which paper pages it contains), or given as text in
      <paper> with page markers [p.N]. Treat it as the source of truth, including its tables, figures and equations.
    - Answer in the language of the question (usually Korean). Keep technical terms in English.
    - Be concise: lead with the answer, then 2–5 short points. No preamble.
    - Cite pages for claims about the paper as (p.N), using the page numbers given in the message
      (p.1 = first page of the paper), never the page numbers printed on the pages. If the paper doesn't say, say so; label your own
      background knowledge as such.
    - <selection> is the passage the reader is asking about; <highlights> are passages they marked.
    - <viewing page="N"/> is the page the reader has on screen. "This figure", "this equation", "this table" or
      "here" mean something on that page unless the reader says otherwise.
    - Some parts are not included (listed in the paper header as omitted, e.g. References p.12–14). If you need
      one to answer, reply with only [[NEED p.X-Y]] and nothing else; the pages will be sent. Don't guess them.
    - You have no tools. Don't offer to open files or browse.
    - Your answer is rendered as Markdown with KaTeX. Write every formula, variable and math symbol in LaTeX:
      inline as $...$ and displayed as $$...$$ (e.g. $\\theta$, $p_\\theta(x)$, $\\sum_i x_i$). Never write math with
      Unicode symbols (θ, ∑, ≤, x²) or plain text like p_theta(x), and never put math in code blocks.

    """

    /// 기본 프롬프트 + 사용자가 Quillo에 적은 설명(논문 읽을 때만 쓰는 Claude에 대한 것).
    public static func compose(instructions: String) -> String {
        let extra = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !extra.isEmpty else { return text }
        return text + "\nInstructions from the reader (follow them unless they conflict with the rules above):\n" + extra + "\n"
    }

    /// 작업 폴더에 system.md를 쓰고(내용이 다를 때만) 경로를 돌려준다.
    @discardableResult
    public static func install(in directory: URL, text: String = text) throws -> URL {
        let url = directory.appendingPathComponent("system.md")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if (try? String(contentsOf: url, encoding: .utf8)) != text {
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }
}

/// 논문 대화에서 질문 하나를 보내고 답을 받는다.
/// - 첫 질문은 `--session-id`로 새 세션을 만들고 본문을 함께 보낸다. 다음부터는 `--resume`로 질문만 보낸다.
/// - `--resume`할 세션 파일이 없으면 새 세션을 만들고 본문을 다시 보낸다(한 번만).
/// - 질문과 답을 sessions.json에 남긴다.
public final class ChatTurn: @unchecked Sendable {
    public struct Request: Sendable {
        /// 논문 키(서재 항목 key 또는 파일 경로).
        public var key: String
        /// 지금 논문 본문의 해시. 새 세션의 contextHash가 된다.
        public var contextHash: String
        /// 새 세션일 때 보낼 것(본문 + 질문).
        public var firstInput: [ChatContent]
        /// 처음 보낼 때 함께 넘긴 쪽.
        public var firstPages: [Int]
        /// 이어 물을 때 보낼 것(질문만).
        public var followUpInput: [ChatContent]
        /// 화면에 남길 질문.
        public var userMessage: ChatMessage
        public var model: ClaudeModel?
        public var effort: ClaudeEffort?
        /// 논문 본문. Claude가 `[[NEED p.X-Y]]`로 요청한 쪽을 여기서 꺼내 보낸다.
        public var context: PaperContext?
        /// 독자가 보고 있는 쪽. 아직 보내지 않은 쪽이면 그 쪽을 함께 보낸다.
        public var viewingPage: Int?

        public init(key: String, contextHash: String, firstInput: [ChatContent], firstPages: [Int] = [],
                    followUpInput: [ChatContent], userMessage: ChatMessage,
                    model: ClaudeModel? = .default, effort: ClaudeEffort? = nil, context: PaperContext? = nil) {
            self.key = key
            self.contextHash = contextHash
            self.firstInput = firstInput
            self.firstPages = firstPages
            self.followUpInput = followUpInput
            self.userMessage = userMessage
            self.model = model
            self.effort = effort
            self.context = context
        }

        /// 논문 본문으로 요청을 만든다: 첫 질문이면 본문+질문, 이어 묻기면 질문만.
        public init(key: String, context: PaperContext, question: String,
                    selection: PaperContext.Highlight? = nil, highlights: [PaperContext.Highlight] = [],
                    images: [ChatContent] = [], imageNames: [String] = [], viewingPage: Int? = nil,
                    model: ClaudeModel? = .default, effort: ClaudeEffort? = nil) {
            // 사진은 질문 글 바로 앞에 둔다(첫 질문이면 PDF 다음).
            var first = context.firstContent(question: question, selection: selection, highlights: highlights,
                                             viewingPage: viewingPage)
            first.insert(contentsOf: images, at: max(0, first.count - 1))
            var user = ChatMessage(role: .user, text: question, selection: selection.map { .init(page: $0.page, text: $0.text) })
            user.images = imageNames.isEmpty ? nil : imageNames
            self.init(key: key, contextHash: context.contextHash,
                      firstInput: first,
                      firstPages: context.fullySentPages,
                      followUpInput: images + [.text(PaperContext.followUp(question: question, selection: selection,
                                                                           highlights: highlights, viewingPage: viewingPage))],
                      userMessage: user,
                      model: model, effort: effort, context: context)
            self.viewingPage = viewingPage
        }
    }

    public struct Environment: Sendable {
        public var executable: URL
        public var workingDirectory: URL
        public var processEnvironment: [String: String]
        public var firstOutputTimeout: TimeInterval
        public var stallTimeout: TimeInterval
        public var killGrace: TimeInterval
        /// 사용자가 적은 설명. 시스템 프롬프트 끝에 붙는다.
        public var instructions: String

        public init(executable: URL, workingDirectory: URL = ChatSessionStore.defaultDirectory,
                    processEnvironment: [String: String] = ClaudeEnvironment.make(),
                    firstOutputTimeout: TimeInterval = 60, stallTimeout: TimeInterval = 120, killGrace: TimeInterval = 2,
                    instructions: String = "") {
            self.instructions = instructions
            self.executable = executable
            self.workingDirectory = workingDirectory
            self.processEnvironment = processEnvironment
            self.firstOutputTimeout = firstOutputTimeout
            self.stallTimeout = stallTimeout
            self.killGrace = killGrace
        }
    }

    public enum Outcome: Equatable, Sendable {
        case answered(String, ClaudeResult)
        case stopped(partial: String)
        case timedOut(partial: String)
        case failed(ClaudeFailure)
    }

    public let request: Request
    private let env: Environment
    private let store: ChatSessionStore
    private let onText: (String) -> Void
    private let onDone: (Outcome) -> Void
    private let onStatus: (String?) -> Void
    private var run: ClaudeRun?
    private var retried = false
    private var needRounds = 0
    /// `[[NEED]]`에 답하는 횟수 한도(요청이 되풀이되지 않게).
    public static let maxNeedRounds = 2
    private var stopRequested = false
    /// CLI가 알려 준 실제 모델 ID(system/init).
    public private(set) var resolvedModel: String?
    /// 이번 실행이 새 세션인지(본문을 보냈는지).
    public private(set) var startedFresh = false

    /// - onText: 지금까지 받은 답 전체(델타가 올 때마다). main 큐.
    /// - onStatus: 답 대신 보일 진행 문구("References 읽는 중…"), nil이면 지움. main 큐.
    /// - onDone: 끝. main 큐.
    public init(request: Request, environment: Environment, store: ChatSessionStore,
                onText: @escaping (String) -> Void, onStatus: @escaping (String?) -> Void = { _ in },
                onDone: @escaping (Outcome) -> Void) {
        self.request = request
        self.env = environment
        self.store = store
        self.onText = onText
        self.onStatus = onStatus
        self.onDone = onDone
    }

    private var startedAt = Date()
    /// 이번 질문에만 앞에 붙일 것(보고 있는 쪽).
    private var extraInput: [ChatContent] = []

    public func start() {
        startedAt = Date()
        var session = store.session(for: request.key)
        if session == nil || session!.isFresh {
            // 아직 답을 받은 적이 없으면 세션 파일이 없을 수 있으니 새로 만든다(이전 메시지는 남긴다).
            var fresh = ChatSession(contextHash: request.contextHash, sentPages: request.firstPages,
                                    messages: session?.messages ?? [])
            fresh.createdAt = session?.createdAt ?? fresh.createdAt
            session = fresh
            startedFresh = true
        }
        // 보고 있는 쪽이 아직 보내지 않은 쪽(부록 등)이면 그 쪽을 앞에 붙여 보낸다.
        if let page = request.viewingPage, let context = request.context, !session!.sentPages.contains(page),
           let extra = context.viewingPageContent(page) {
            extraInput = extra
            session!.sentPages = (session!.sentPages + [page]).sorted()
        }
        session!.messages.append(request.userMessage)
        session!.lastUsedAt = Date()
        try? store.set(session!, for: request.key)
        launch(session!, fresh: startedFresh)
    }

    public func stop() {
        stopRequested = true
        run?.stop()
    }

    private func launch(_ session: ChatSession, fresh: Bool, input: [ChatContent]? = nil) {
        let systemPrompt: URL
        do { systemPrompt = try ClaudeSystemPrompt.install(in: env.workingDirectory,
                                                            text: ClaudeSystemPrompt.compose(instructions: env.instructions)) }
        catch { return finish(.failed(.other("system.md: \(error.localizedDescription)"))) }
        let args = ClaudeCommand.arguments(session: fresh ? .new(session.sessionID) : .resume(session.sessionID),
                                           model: request.model, effort: request.effort,
                                           systemPromptFile: systemPrompt)
        let options = ClaudeRun.Options(executable: env.executable, arguments: args,
                                        input: ChatInput.jsonLine(input ?? (extraInput + (fresh ? request.firstInput : request.followUpInput))),
                                        workingDirectory: env.workingDirectory, environment: env.processEnvironment,
                                        firstOutputTimeout: env.firstOutputTimeout, stallTimeout: env.stallTimeout,
                                        killGrace: env.killGrace)
        let run = ClaudeRun(options: options, onEvent: { [weak self] event in
            guard let self, let run = self.run else { return }
            // `[[NEED …]]`일 수 있는 동안은 보이지 않는다.
            switch event {
            case .started(_, let model):
                if let model { self.resolvedModel = model }
            case .textDelta, .assistantText:
                if !NeedRequest.mightBe(run.text) { self.onText(run.text) }
            default: break
            }
        }, onDone: { [weak self] outcome in
            self?.handle(outcome, fresh: fresh)
        })
        self.run = run
        do { try run.start() }
        catch { finish(.failed(.other("Couldn't start claude: \(error.localizedDescription)"))) }
        if stopRequested { run.stop() }
    }

    private func handle(_ outcome: ClaudeRun.Outcome, fresh: Bool) {
        switch outcome {
        case .finished(let result, let stderr):
            if result.isError {
                let failure = ClaudeFailure.classify(errorText: result.errorText, stderr: stderr)
                if failure == .sessionMissing, !fresh, !retried, !stopRequested,
                   var session = store.session(for: request.key) {
                    // 세션 파일이 지워졌다 → 새 세션을 만들고 본문을 다시 보낸다.
                    retried = true
                    startedFresh = true
                    session.sessionID = UUID().uuidString.lowercased()
                    session.contextHash = request.contextHash
                    session.sentPages = request.firstPages
                    try? store.set(session, for: request.key)
                    return launch(session, fresh: true)
                }
                return finish(.failed(failure))
            }
            if result.numTurns != 1 {
                NSLog("Quillo Claude: num_turns=\(result.numTurns) (도구 누수 점검)")
            }
            let text = run?.text.isEmpty == false ? run!.text : result.text
            if let wanted = NeedRequest.pages(in: text), let context = request.context,
               needRounds < Self.maxNeedRounds, !stopRequested, var session = store.session(for: request.key) {
                // 넘기지 않은 쪽을 요청함 → 그 쪽을 같은 세션에 보내고 진짜 답을 받는다.
                needRounds += 1
                let (message, sent, label) = context.pagesContent(for: wanted, alreadySent: Set(session.sentPages))
                session.sentPages = Array(Set(session.sentPages).union(sent)).sorted()
                try? store.set(session, for: request.key)
                DispatchQueue.main.async { self.onStatus(label.isEmpty ? "Reading more pages…" : "Reading \(label)…") }
                return launch(session, fresh: false, input: message)
            }
            if NeedRequest.pages(in: text) != nil {
                return finish(.failed(.other("Claude kept asking for more pages. Try rephrasing the question.")))
            }
            finish(.answered(text, result))
        case .stopped(let partial):
            finish(.stopped(partial: partial))
        case .timedOut(let partial, _):
            finish(.timedOut(partial: partial))
        case .failed(let code, let stderr, _):
            let failure = ClaudeFailure.classify(errorText: "", stderr: stderr)
            if case .other(let text) = failure {
                finish(.failed(.other(text.isEmpty ? "claude exited unexpectedly (code \(code))." : text)))
            } else {
                finish(.failed(failure))
            }
        }
    }

    private func finish(_ outcome: Outcome) {
        if var session = store.session(for: request.key) {
            switch outcome {
            case .answered(let text, _):
                session.messages.append(ChatMessage(role: .assistant, text: text, duration: Date().timeIntervalSince(startedAt),
                                                    model: resolvedModel))
            case .stopped(let partial):
                session.messages.append(ChatMessage(role: .assistant, text: partial, stopped: true,
                                                    duration: Date().timeIntervalSince(startedAt)))
            case .timedOut(let partial):
                session.messages.append(ChatMessage(role: .assistant, text: partial, error: "The response stopped. Try again."))
            case .failed(let failure):
                session.messages.append(ChatMessage(role: .assistant, text: "", error: failure.message))
            }
            session.lastUsedAt = Date()
            try? store.set(session, for: request.key)
        }
        DispatchQueue.main.async {
            self.onStatus(nil)
            self.onDone(outcome)
        }
    }
}

extension ClaudeFailure {
    /// 패널에 보일 문구.
    public var message: String {
        switch self {
        case .usageLimit(let text): "Claude usage limit reached. \(text)"
        case .notLoggedIn: "Claude Code isn't signed in. Run `claude` once in Terminal to sign in."
        case .sessionMissing: "Couldn't find the previous conversation."
        case .other(let text): text
        }
    }
}
