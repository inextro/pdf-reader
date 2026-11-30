import Foundation

/// `claude -p` 한 번 실행. 질문은 stdin으로 넘기고, stream-json을 읽어 사건을 넘긴다.
/// 멈춤(SIGINT → 2초 뒤 SIGTERM), 첫 줄·출력 멈춤 타임아웃을 맡는다.
public final class ClaudeRun: @unchecked Sendable {
    public struct Options: Sendable {
        public var executable: URL
        public var arguments: [String]
        public var input: String
        public var workingDirectory: URL
        public var environment: [String: String]
        /// 첫 줄이 이만큼 안 오면 끝낸다.
        public var firstOutputTimeout: TimeInterval
        /// 첫 줄 뒤 출력이 이만큼 멈추면 끝낸다.
        public var stallTimeout: TimeInterval
        /// SIGINT 뒤 이만큼 기다렸다 SIGTERM.
        public var killGrace: TimeInterval

        public init(executable: URL, arguments: [String], input: String, workingDirectory: URL,
                    environment: [String: String] = ClaudeEnvironment.make(),
                    firstOutputTimeout: TimeInterval = 60, stallTimeout: TimeInterval = 120, killGrace: TimeInterval = 2) {
            self.executable = executable
            self.arguments = arguments
            self.input = input
            self.workingDirectory = workingDirectory
            self.environment = environment
            self.firstOutputTimeout = firstOutputTimeout
            self.stallTimeout = stallTimeout
            self.killGrace = killGrace
        }
    }

    public enum Outcome: Equatable, Sendable {
        /// `result` 줄을 받고 끝남. 오류여도 여기로 온다(`result.isError`).
        case finished(ClaudeResult, stderr: String)
        /// 사용자가 멈춤. 받은 데까지의 글.
        case stopped(partial: String)
        /// 첫 줄이 안 오거나 출력이 멈춤.
        case timedOut(partial: String, firstOutput: Bool)
        /// `result` 없이 끝남(실행 실패, 비정상 종료).
        case failed(exitCode: Int32, stderr: String, partial: String)
    }

    public let options: Options
    /// 받은 글(델타를 이어 붙인 것, `assistant`로 보정).
    public private(set) var text = ""
    public private(set) var sessionID: String?

    private let queue = DispatchQueue(label: "Quillo.ClaudeRun")
    private let callbackQueue: DispatchQueue
    private let onEvent: (ClaudeEvent) -> Void
    private let onDone: (Outcome) -> Void
    private let process = Process()
    private var lines = LineBuffer()
    private var stderrData = Data()
    private var result: ClaudeResult?
    private var sawOutput = false
    private var endReason: EndReason?
    private var timer: DispatchSourceTimer?
    private var killTimer: DispatchSourceTimer?
    private var finished = false

    private enum EndReason { case stopped, timedOut }

    public init(options: Options, callbackQueue: DispatchQueue = .main,
                onEvent: @escaping (ClaudeEvent) -> Void, onDone: @escaping (Outcome) -> Void) {
        self.options = options
        self.callbackQueue = callbackQueue
        self.onEvent = onEvent
        self.onDone = onDone
    }

    private static let ignoreSIGPIPE: Void = { signal(SIGPIPE, SIG_IGN) }()

    public func start() throws {
        try FileManager.default.createDirectory(at: options.workingDirectory, withIntermediateDirectories: true)
        process.executableURL = options.executable
        process.arguments = options.arguments
        process.currentDirectoryURL = options.workingDirectory
        process.environment = options.environment
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.queue.async { self?.receive(data) }
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.queue.async { self?.stderrData.append(data) }
        }
        process.terminationHandler = { [weak self] _ in
            // 남은 출력이 readabilityHandler로 다 들어오도록 잠깐 기다린 뒤 끝낸다.
            // readDataToEndOfFile은 쓰지 않는다: 자식 프로세스가 파이프를 쥐고 있으면 끝나지 않는다.
            self?.queue.asyncAfter(deadline: .now() + 0.3) {
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                self?.finish()
            }
        }

        try process.run()
        queue.async { self.arm(self.options.firstOutputTimeout) }
        // 입력은 크게 올 수 있으니 따로 쓴다. 쓰다가 프로세스가 먼저 끝나도 앱이 죽지 않게 SIGPIPE를 무시한다.
        Self.ignoreSIGPIPE
        let input = Data(options.input.utf8)
        DispatchQueue.global(qos: .userInitiated).async {
            try? stdin.fileHandleForWriting.write(contentsOf: input)
            try? stdin.fileHandleForWriting.close()
        }
    }

    /// 멈춤(■). SIGINT를 보내고, 끝나지 않으면 SIGTERM.
    public func stop() {
        queue.async { self.end(.stopped) }
    }

    public var isRunning: Bool { process.isRunning }

    // MARK: - 안쪽 (queue에서만)

    private func receive(_ data: Data) {
        guard !data.isEmpty else { return }
        for line in lines.append(data) { handle(line) }
    }

    private func handle(_ line: String) {
        if !sawOutput {
            sawOutput = true
        }
        if endReason == nil { arm(options.stallTimeout) }
        guard let event = StreamParser.parse(line) else { return }
        switch event {
        case .started(let id, _): sessionID = id
        case .textDelta(let t): text += t
        case .assistantText(let full):
            // 델타를 놓쳤을 때만 보정한다(여러 메시지가 이어질 수 있어 덮어쓰지 않고 뒤만 맞춘다).
            if !text.hasSuffix(full) && full.hasPrefix(text) { text = full }
        case .result(let r):
            result = r
            if sessionID == nil { sessionID = r.sessionID }
        }
        if endReason == nil { callbackQueue.async { self.onEvent(event) } }
    }

    private func arm(_ seconds: TimeInterval) {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + seconds)
        t.setEventHandler { [weak self] in self?.end(.timedOut) }
        t.resume()
        timer = t
    }

    private func end(_ reason: EndReason) {
        guard endReason == nil, !finished else { return }
        endReason = reason
        timer?.cancel()
        guard process.isRunning else { return }
        process.interrupt()
        let k = DispatchSource.makeTimerSource(queue: queue)
        k.schedule(deadline: .now() + options.killGrace)
        k.setEventHandler { [weak self] in
            guard let self, self.process.isRunning else { return }
            self.process.terminate()
        }
        k.resume()
        killTimer = k
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        timer?.cancel()
        killTimer?.cancel()
        for line in lines.flush() { handle(line) }
        let stderr = String(decoding: stderrData.suffix(4000), as: UTF8.self)
        let outcome: Outcome
        switch endReason {
        case .stopped: outcome = .stopped(partial: text)
        case .timedOut: outcome = .timedOut(partial: text, firstOutput: !sawOutput)
        case nil:
            if let result { outcome = .finished(result, stderr: stderr) }
            else { outcome = .failed(exitCode: process.terminationStatus, stderr: stderr, partial: text) }
        }
        callbackQueue.async { self.onDone(outcome) }
    }
}
