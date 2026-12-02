import Foundation

public struct Creator: Codable, Equatable {
    public var role: String          // author | editor
    public var family: String
    public var given: String?

    public init(role: String, family: String, given: String?) {
        self.role = role
        self.family = family
        self.given = given
    }
}

extension Creator {
    /// 논문 페이지를 긁을 때 저자 사이에 끼어드는 화면 문구(ACM의 저자 카드 등).
    private static let pageWords: Set<String> = [
        "view profile", "view orcid profile", "orcid", "search about this author", "search for this author",
        "authors info & claims", "author information", "et al", "et al.",
    ]

    /// 이름에 붙은 주소(https://orcid.org/…)와 ORCID 번호를 떼어 낸 저자. 남는 것이 사람 이름이 아니면 nil.
    /// 예: "https://orcid.org/0000-0002-7592-8925" → nil, "View Profile" → nil, "Liu https://orcid.org/…" → "Liu".
    public var cleaned: Creator? {
        func strip(_ text: String) -> String {
            text.replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\borcid(?:\.org)?/?\s*:?\s*"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\b\d{4}-\d{4}-\d{4}-\d{3}[\dXx]\b"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:|·/")))
        }
        let family = strip(self.family), given = given.map(strip).flatMap { $0.isEmpty ? nil : $0 }
        let full = [given, family].compactMap { $0 }.joined(separator: " ")
        guard !full.isEmpty, !Self.pageWords.contains(full.lowercased()),
              full.contains(where: \.isLetter) else { return nil }
        if family.isEmpty, let given { return Creator(role: role, family: given, given: nil) }
        return Creator(role: role, family: family, given: given)
    }

    /// 사람이 아닌 항목을 빼고 이름에 붙은 ORCID를 뗀 저자 목록.
    public static func people(_ list: [Creator]) -> [Creator] { list.compactMap(\.cleaned) }
}

/// 서지 항목 하나와 거기 딸린 저자·PDF·컬렉션·태그.
public struct LibraryEntry: Equatable {
    public var id: Int64
    public var key: String
    public var type: String
    public var title: String
    public var date: String?
    public var year: Int?
    public var venue: String?
    public var doi: String?
    public var arxivID: String?
    public var url: String?
    public var abstract: String?
    public var citationKey: String?
    public var fields: [String: String]
    public var addedAt: String
    public var modifiedAt: String
    public var creators: [Creator] = []
    /// 라이브러리 폴더 기준 상대 경로(또는 폴더 밖이면 절대 경로).
    public var attachments: [String] = []
    public var collectionIDs: Set<Int64> = []
    public var tags: [String] = []
    public var noteCount = 0

    public var authors: [Creator] { creators.filter { $0.role == "author" } }

    /// 표에 보일 저자: "Liu", "Liu & Mao", "Liu et al.". 저자가 없으면 편집자.
    public var authorSummary: String {
        let people = authors.isEmpty ? creators : authors
        switch people.count {
        case 0: return ""
        case 1: return people[0].family
        case 2: return "\(people[0].family) & \(people[1].family)"
        default: return "\(people[0].family) et al."
        }
    }

    /// 검색어의 낱말이 모두 제목·저자·venue·citation key·DOI 중 어딘가에 있으면 맞는다.
    public func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let haystack = ([title, venue ?? "", citationKey ?? "", doi ?? "", arxivID ?? ""]
                        + creators.flatMap { [$0.family, $0.given ?? ""] }).joined(separator: " ")
        return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

public struct LibraryCollection: Equatable {
    public var id: Int64
    public var key: String
    public var parentID: Int64?
    public var name: String
}

/// 사이드바에서 고르는 범위.
public enum LibraryFilter: Equatable {
    case all
    case unfiled
    case collection(Int64)
    case tag(String)
    /// 사용자가 고를 것이 남은 논문. 지금은 DBLP 확인의 출판본 제안이나 다른 값.
    case needsReview
    /// 같은 논문으로 보이는 항목이 서재에 또 있는 논문(`Duplicates`).
    case duplicates
    /// 서재 휴지통(Recently Deleted). 서재 항목이 아니라 휴지통 표에서 읽으므로 어떤 항목도 들지 않는다.
    case trash
    /// Not in Library: workspace에 있지만 서재에 없는 PDF. 서재 항목이 아니라 파일 목록이라 어떤 항목도 들지 않는다.
    case newFiles

    /// duplicates: 중복인 항목 id. 항목 하나만 봐서는 알 수 없어 부르는 쪽이 넘긴다.
    public func includes(_ item: LibraryEntry, duplicates: Set<Int64> = []) -> Bool {
        switch self {
        case .all: return true
        case .unfiled: return item.collectionIDs.isEmpty
        case .collection(let id): return item.collectionIDs.contains(id)
        case .tag(let name): return item.tags.contains(name)
        case .needsReview: return DBLPCheck.needsReview(item)
        case .duplicates: return duplicates.contains(item.id)
        case .trash, .newFiles: return false
        }
    }
}
