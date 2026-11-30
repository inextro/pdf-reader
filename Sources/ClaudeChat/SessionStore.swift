import Foundation

/// 패널에 다시 그릴 메시지 하나.
public struct ChatMessage: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public var role: Role
    public var text: String
    public var date: Date
    /// 질문에 붙인 선택 문단(쪽, 글).
    public var selection: Selection?
    /// 답이 멈춤으로 끝났으면 true.
    public var stopped: Bool
    /// 답 대신 보인 오류 문구.
    public var error: String?
    /// 질문에 붙인 사진 파일 이름(Claude 폴더의 images/ 아래).
    public var images: [String]?
    /// 답에 걸린 시간(초). "Worked for 12s"로 보인다.
    public var duration: Double?
    /// 답한 모델 ID(예: claude-sonnet-5-5).
    public var model: String?

    public struct Selection: Codable, Equatable, Sendable {
        public var page: Int
        public var text: String
        public init(page: Int, text: String) { self.page = page; self.text = text }
    }

    public init(role: Role, text: String, date: Date = Date(), selection: Selection? = nil,
                stopped: Bool = false, error: String? = nil, duration: Double? = nil,
                model: String? = nil) {
        self.role = role
        self.text = text
        self.date = date
        self.selection = selection
        self.stopped = stopped
        self.error = error
        self.duration = duration
        self.model = model
    }
}

/// 논문 하나의 대화.
public struct ChatSession: Codable, Equatable, Sendable {
    /// CLI 세션 ID(`--session-id`로 만들고 `--resume`로 이어 감).
    public var sessionID: String
    public var createdAt: Date
    public var lastUsedAt: Date
    /// 처음 보낸 논문 본문의 해시. 논문 파일이 바뀌었는지 볼 때 쓴다.
    public var contextHash: String
    /// 본문을 이미 보낸 쪽(1부터). 처음 보낸 쪽과 `[[NEED]]`로 더 보낸 쪽.
    public var sentPages: [Int]
    public var messages: [ChatMessage]

    public init(sessionID: String = UUID().uuidString.lowercased(), createdAt: Date = Date(),
                contextHash: String, sentPages: [Int] = [], messages: [ChatMessage] = []) {
        self.sessionID = sessionID
        self.createdAt = createdAt
        self.lastUsedAt = createdAt
        self.contextHash = contextHash
        self.sentPages = sentPages
        self.messages = messages
    }

    /// 첫 질문을 아직 보내지 않았으면(세션 파일이 아직 없음) true.
    public var isFresh: Bool { !messages.contains { $0.role == .assistant && $0.error == nil } }
}

/// 대화 키: 서재 논문이면 "item:<서재 항목 key>"(파일을 옮기거나 이름이 바뀌어도 같음), 아니면 파일 경로.
public enum ChatKey {
    /// 파일 경로로 저장된 옛 대화가 있으면 서재 항목 키로 옮긴다.
    public static func resolve(path: String, itemKey: String?, store: ChatSessionStore) -> String {
        guard let itemKey else { return path }
        let key = "item:" + itemKey
        store.rename(path, to: key)
        return key
    }
}

/// `~/Library/Application Support/PaperLibrary/Claude/sessions.json`.
/// 논문 키(서재 항목 key, 서재 밖 PDF는 파일 경로) → 대화. SQLite·백업에는 넣지 않는다(지워도 되는 부가 정보).
public final class ChatSessionStore: @unchecked Sendable {
    public let url: URL
    private var sessions: [String: ChatSession]
    private let lock = NSLock()

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PaperLibrary/Claude", isDirectory: true)
    }

    public init(url: URL = ChatSessionStore.defaultDirectory.appendingPathComponent("sessions.json")) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let decoded = try? Self.decoder.decode([String: ChatSession].self, from: data) {
            sessions = decoded
        } else {
            sessions = [:]
        }
    }

    public func session(for key: String) -> ChatSession? {
        lock.withLock { sessions[key] }
    }

    public var keys: [String] { lock.withLock { Array(sessions.keys) } }

    public func set(_ session: ChatSession, for key: String) throws {
        lock.lock()
        sessions[key] = session
        let snapshot = sessions
        lock.unlock()
        try write(snapshot)
    }

    /// 마지막으로 쓴 지 days일이 지난 대화를 지운다(그 대화에 붙인 사진 파일도). Claude Code가 세션 파일을
    /// 기본 30일 뒤 지워서, 화면 기록도 같은 기간에 맞춘다(정민 결정 2026-11-30). 지운 키를 돌려준다.
    @discardableResult
    public func prune(olderThan days: Int = 30, now: Date = Date(), imagesDirectory: URL? = nil) -> [String] {
        lock.lock()
        let limit = now.addingTimeInterval(-Double(days) * 86_400)
        let old = sessions.filter { $0.value.lastUsedAt < limit }
        for key in old.keys { sessions[key] = nil }
        let snapshot = sessions
        lock.unlock()
        guard !old.isEmpty else { return [] }
        if let imagesDirectory {
            for name in old.values.flatMap({ $0.messages.flatMap { $0.images ?? [] } }) {
                try? FileManager.default.removeItem(at: imagesDirectory.appendingPathComponent(name))
            }
        }
        try? write(snapshot)
        return Array(old.keys)
    }

    /// 대화의 키를 바꾼다(파일 경로로 찾던 대화를 서재 항목 ID로 옮길 때). 새 키에 이미 대화가 있으면 그대로 둔다.
    @discardableResult
    public func rename(_ old: String, to new: String) -> Bool {
        lock.lock()
        guard old != new, sessions[new] == nil, let session = sessions[old] else { lock.unlock(); return false }
        sessions[new] = session
        sessions[old] = nil
        let snapshot = sessions
        lock.unlock()
        try? write(snapshot)
        return true
    }

    public func remove(_ key: String) throws {
        lock.lock()
        sessions[key] = nil
        let snapshot = sessions
        lock.unlock()
        try write(snapshot)
    }

    private func write(_ snapshot: [String: ChatSession]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(snapshot).write(to: url, options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
