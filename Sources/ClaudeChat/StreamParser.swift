import Foundation

/// `claude -p --output-format stream-json --verbose --include-partial-messages`가 찍는 줄에서
/// 패널이 쓰는 것만 골라낸 사건.
public enum ClaudeEvent: Equatable, Sendable {
    /// `system/init`: 세션 ID와 실제 모델.
    case started(sessionID: String, model: String?)
    /// `stream_event`의 `content_block_delta`(text_delta): 답에 이어 붙일 글.
    case textDelta(String)
    /// `assistant`: 완성된 메시지의 글 전체. 델타를 놓쳤을 때 보정용.
    case assistantText(String)
    /// `result`: 한 번의 실행이 끝남.
    case result(ClaudeResult)
}

/// `result` 줄 요약.
public struct ClaudeResult: Equatable, Sendable {
    public var isError: Bool
    public var subtype: String?
    public var text: String
    public var errors: [String]
    public var sessionID: String?
    public var numTurns: Int
    public var inputTokens: Int
    public var cacheCreationTokens: Int
    public var cacheReadTokens: Int
    public var outputTokens: Int
    public var costUSD: Double
    public var durationMS: Int
    public var ttftMS: Int?

    public init(isError: Bool = false, subtype: String? = nil, text: String = "", errors: [String] = [],
                sessionID: String? = nil, numTurns: Int = 0, inputTokens: Int = 0, cacheCreationTokens: Int = 0,
                cacheReadTokens: Int = 0, outputTokens: Int = 0, costUSD: Double = 0, durationMS: Int = 0,
                ttftMS: Int? = nil) {
        self.isError = isError
        self.subtype = subtype
        self.text = text
        self.errors = errors
        self.sessionID = sessionID
        self.numTurns = numTurns
        self.inputTokens = inputTokens
        self.cacheCreationTokens = cacheCreationTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.costUSD = costUSD
        self.durationMS = durationMS
        self.ttftMS = ttftMS
    }

    /// 오류 문구 전체(결과 글 + errors 배열).
    public var errorText: String { ([text] + errors).filter { !$0.isEmpty }.joined(separator: "\n") }
}

public enum StreamParser {
    /// 한 줄을 읽는다. JSON이 아니거나 패널이 쓰지 않는 줄이면 nil(모르는 줄은 무시한다).
    public static func parse(_ line: some StringProtocol) -> ClaudeEvent? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return nil }
        switch type {
        case "system":
            guard obj["subtype"] as? String == "init", let id = obj["session_id"] as? String else { return nil }
            return .started(sessionID: id, model: obj["model"] as? String)
        case "stream_event":
            guard let event = obj["event"] as? [String: Any],
                  event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return nil }
            return .textDelta(text)
        case "assistant":
            guard let message = obj["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { return nil }
            let text = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
            return .assistantText(text)
        case "result":
            let usage = obj["usage"] as? [String: Any] ?? [:]
            func int(_ any: Any?) -> Int { (any as? NSNumber)?.intValue ?? 0 }
            return .result(ClaudeResult(
                isError: obj["is_error"] as? Bool ?? false,
                subtype: obj["subtype"] as? String,
                text: obj["result"] as? String ?? "",
                errors: (obj["errors"] as? [Any])?.compactMap { $0 as? String } ?? [],
                sessionID: obj["session_id"] as? String,
                numTurns: int(obj["num_turns"]),
                inputTokens: int(usage["input_tokens"]),
                cacheCreationTokens: int(usage["cache_creation_input_tokens"]),
                cacheReadTokens: int(usage["cache_read_input_tokens"]),
                outputTokens: int(usage["output_tokens"]),
                costUSD: (obj["total_cost_usd"] as? NSNumber)?.doubleValue ?? 0,
                durationMS: int(obj["duration_ms"]),
                ttftMS: (obj["ttft_ms"] as? NSNumber)?.intValue))
        default:
            return nil
        }
    }
}

/// 파이프에서 조각으로 오는 바이트를 줄 단위로 끊는다. 줄 중간에서 잘린 UTF-8도 다음 조각과 이어 읽는다.
public struct LineBuffer {
    private var pending = Data()
    public init() {}

    public mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            let lineData = pending[pending.startIndex..<nl]
            pending = Data(pending[pending.index(after: nl)...])
            if let s = String(data: lineData, encoding: .utf8), !s.isEmpty { lines.append(s) }
        }
        return lines
    }

    /// 끝에 줄바꿈 없이 남은 것.
    public mutating func flush() -> [String] {
        defer { pending = Data() }
        guard !pending.isEmpty, let s = String(data: pending, encoding: .utf8), !s.isEmpty else { return [] }
        return [s]
    }
}

/// 오류 종류 판정. 문구에 기대므로 CLI가 바뀌면 다시 본다.
public enum ClaudeFailure: Equatable, Sendable {
    /// 구독 사용 한도. 문구를 그대로 보인다.
    case usageLimit(String)
    /// 로그인 안 됨.
    case notLoggedIn
    /// `--resume`할 세션 파일이 없다 → 새 세션으로 다시.
    case sessionMissing
    case other(String)

    public static func classify(errorText: String, stderr: String = "") -> ClaudeFailure {
        let all = errorText + "\n" + stderr
        let lower = all.lowercased()
        if lower.contains("no conversation found") { return .sessionMissing }
        if lower.contains("not logged in") || lower.contains("/login") || lower.contains("please log in")
            || lower.contains("invalid api key") || lower.contains("oauth token") { return .notLoggedIn }
        if lower.contains("usage limit") || lower.contains("rate limit") || lower.contains("limit reached")
            || (lower.contains("limit") && lower.contains("reset")) {
            return .usageLimit(errorText.isEmpty ? stderr : errorText)
        }
        return .other(all.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
