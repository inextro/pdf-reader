import Foundation

/// 이 Mac의 `claude` CLI를 찾는다. GUI 앱에는 셸 PATH가 없으므로 정해진 순서로 찾는다.
public enum ClaudeLocator {
    /// 흔히 설치되는 자리(홈 기준 상대 경로는 `~/`로 시작).
    public static let commonPaths = ["~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                                     "~/.claude/local/claude"]

    /// 1) 설정에 적힌 경로 2) 흔한 자리 3) 로그인 셸의 `command -v claude`(시간이 걸리므로 마지막).
    public static func find(configured: String? = nil,
                            home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            shellLookup: () -> String? = loginShellLookup) -> URL? {
        func expand(_ path: String) -> String {
            path.hasPrefix("~/") ? home.appendingPathComponent(String(path.dropFirst(2))).path : path
        }
        func usable(_ path: String) -> URL? {
            FileManager.default.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        if let configured, !configured.isEmpty, let url = usable(expand(configured)) { return url }
        for path in commonPaths { if let url = usable(expand(path)) { return url } }
        if let found = shellLookup()?.trimmingCharacters(in: .whitespacesAndNewlines), found.hasPrefix("/") {
            return usable(found)
        }
        return nil
    }

    /// `zsh -lc 'command -v claude'`. 앱에서 한 번만 부르고 결과를 기억해 둔다.
    public static func loginShellLookup() -> String? {
        run(URL(fileURLWithPath: "/bin/zsh"), ["-lc", "command -v claude"], timeout: 5)
    }

    /// `claude --version`의 첫 줄(예: "2.1.332 (Claude Code)"). 실행되지 않으면 nil.
    public static func version(of executable: URL) -> String? {
        run(executable, ["--version"], timeout: 10)?
            .split(separator: "\n").first.map(String.init)
    }

    static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ClaudeEnvironment.make()
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = DispatchTime.now() + timeout
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        if done.wait(timeout: deadline) == .timedOut { process.terminate(); return nil }
        guard process.terminationStatus == 0 else { return nil }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
}

/// GUI 앱에서 띄울 때 쓸 환경 변수. PATH에 흔한 자리를 더한다(claude가 다른 도구를 찾을 때 필요).
public enum ClaudeEnvironment {
    public static func make(base: [String: String] = ProcessInfo.processInfo.environment,
                            extra: [String: String] = [:]) -> [String: String] {
        var env = base
        let home = env["HOME"] ?? NSHomeDirectory()
        let wanted = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var parts = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in wanted where !parts.contains(dir) { parts.append(dir) }
        env["PATH"] = parts.joined(separator: ":")
        for (k, v) in extra { env[k] = v }
        return env
    }
}

/// 패널에서 고르는 모델과 effort. CLI에 그대로 넘기는 값이다.
public enum ClaudeModel: String, CaseIterable, Codable, Sendable {
    case sonnet, opus, haiku, fable
    public static let `default`: ClaudeModel = .sonnet
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// 지금 이 별칭이 가리키는 모델 ID(2026-11 기준). 실제로 돌려 본 뒤에는 CLI가 알려 준 ID로 바꿔 쓴다.
    public var knownID: String {
        switch self {
        case .sonnet: "claude-sonnet-5-5"
        case .opus: "claude-opus-5-5"
        case .haiku: "claude-haiku-5-5"
        case .fable: "claude-fable-5-2"
        }
    }

    /// "claude-sonnet-5-5" → "Sonnet 5.5". 꼴이 다르면 nil.
    public static func displayName(of id: String) -> String? {
        guard let m = id.range(of: #"claude-([a-z]+)-(\d+)-(\d+)"#, options: .regularExpression) else { return nil }
        let parts = id[m].split(separator: "-")
        guard parts.count == 4 else { return nil }
        let name = parts[1].prefix(1).uppercased() + parts[1].dropFirst()
        return "\(name) \(parts[2]).\(parts[3])"
    }
}

public enum ClaudeEffort: String, CaseIterable, Codable, Sendable {
    case low, medium, high, xhigh, max
    public var title: String { rawValue }
    /// 메뉴·버튼에 보이는 이름.
    public var label: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "Extra High"
        case .max: "Max"
        }
    }

    /// Claude Code 설정(~/.claude/settings.json)의 effortLevel. `--effort`를 주지 않으면 이 값으로 돈다.
    public static func userDefault(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeEffort? {
        let url = home.appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let level = obj["effortLevel"] as? String else { return nil }
        return ClaudeEffort(rawValue: level)
    }
}

/// 한 번의 실행에 넘길 인자를 만든다.
public enum ClaudeCommand {
    public enum Session: Equatable, Sendable {
        /// 새 대화. 세션 ID를 미리 정해 넘긴다.
        case new(String)
        /// 이어 묻기.
        case resume(String)
    }

    public static func arguments(session: Session, model: ClaudeModel?, effort: ClaudeEffort?,
                                 systemPromptFile: URL) -> [String] {
        var args = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--input-format", "stream-json",
                    "--tools", "",
                    "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
                    "--disable-slash-commands",
                    // 사용자 설정(~/.claude: 전역 CLAUDE.md, 훅)을 읽지 않는다. 논문 읽기에는 Quillo가 준 설명만 쓴다.
                    "--setting-sources", "project",
                    "--system-prompt-file", systemPromptFile.path]
        switch session {
        case .new(let id): args += ["--session-id", id]
        case .resume(let id): args += ["--resume", id]
        }
        if let model { args += ["--model", model.rawValue] }
        if let effort { args += ["--effort", effort.rawValue] }
        return args
    }
}

/// `claude auth status --json`: 로그인했는지, 어떤 계정·요금제인지. API를 부르지 않아 사용량이 들지 않는다.
public struct ClaudeAuthStatus: Equatable, Sendable {
    public var loggedIn: Bool
    public var email: String?
    public var subscription: String?
    public var organization: String?

    public init(loggedIn: Bool, email: String? = nil, subscription: String? = nil, organization: String? = nil) {
        self.loggedIn = loggedIn
        self.email = email
        self.subscription = subscription
        self.organization = organization
    }

    public static func parse(_ json: String) -> ClaudeAuthStatus? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let loggedIn = obj["loggedIn"] as? Bool else { return nil }
        return ClaudeAuthStatus(loggedIn: loggedIn, email: obj["email"] as? String,
                                subscription: obj["subscriptionType"] as? String, organization: obj["orgName"] as? String)
    }

    /// "Team", "Max" 같은 보이는 이름.
    public var planName: String? {
        subscription.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }
}

extension ClaudeLocator {
    /// 로그인 상태. 실행되지 않거나 읽지 못하면 nil.
    public static func authStatus(of executable: URL) -> ClaudeAuthStatus? {
        run(executable, ["auth", "status", "--json"], timeout: 10).flatMap(ClaudeAuthStatus.parse)
    }
}
