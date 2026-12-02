import Foundation

/// 서재 휴지통(Recently Deleted). 지운 논문은 바로 사라지지 않고 30일 동안 여기 있다가 비워진다.
/// - 논문은 백업과 같은 모양(LibraryBackup.Item, 내부 id 대신 key)으로 `trash` 표에 둔다. 백업을 되살려 id가 바뀌어도 맞는다.
/// - PDF는 workspace 안 숨은 폴더 `.Quillo/Trash/<id>/`로 옮긴다(Drive에 그대로 있어 Put Back 때 확실히 돌아온다).
///   다른 논문도 쓰는 PDF, workspace 밖 PDF, 이미 없는 PDF(Finder에서 지운 경우)는 그대로 둔다.
/// - 영구 삭제(Empty Trash, Delete Immediately, 30일 경과) 때 PDF를 macOS 휴지통으로 보낸다. 거기서 한 번 더 살릴 수 있다.
public struct TrashedPaper: Codable, Equatable {
    /// 지우기 전 DB id. 비어 있으면 Put Back 때 같은 id로 넣는다(⌘Z·⇧⌘Z가 같은 논문을 가리키게).
    public var id: Int64?
    /// collections는 비워 두고 아래 컬렉션 경로를 쓴다(그 컬렉션이 함께 지워졌을 수 있다).
    public var item: LibraryBackup.Item
    /// 지울 때 속해 있던 컬렉션의 workspace 기준 폴더 경로.
    public var collections: [String]
    public var files: [File]

    public struct File: Codable, Equatable {
        /// 원래 첨부 경로(workspace 기준 상대 경로 또는 절대 경로).
        public var original: String
        /// Quillo가 옮겨 둔 곳(workspace 기준 `.Quillo/Trash/...`). nil이면 옮기지 않았다.
        public var stored: String?
    }
}

public struct TrashEntry: Equatable {
    public var id: Int64
    public var deletedAt: String
    public var reason: Reason
    public var paper: TrashedPaper

    public enum Reason: String, Codable {
        /// Quillo에서 지움(⌘⌫, 컬렉션 지우기).
        case deleted
        /// Finder에서 컬렉션 폴더를 지워 PDF를 찾을 수 없게 됨.
        case finder
    }
}

extension Library {
    static let trashSchema = """
        CREATE TABLE IF NOT EXISTS trash (
          id INTEGER PRIMARY KEY,
          deleted_at TEXT NOT NULL,
          reason TEXT NOT NULL,
          paper TEXT NOT NULL
        );
        """

    /// 휴지통의 논문들(최근에 지운 것부터).
    public func trashEntries() throws -> [TrashEntry] {
        try db.query("SELECT * FROM trash ORDER BY deleted_at DESC, id DESC").compactMap { row in
            guard let id = row.int("id"), let json = row["paper"],
                  let paper = try? JSONDecoder().decode(TrashedPaper.self, from: Data(json.utf8)) else { return nil }
            return TrashEntry(id: id, deletedAt: row["deleted_at"] ?? "", reason: TrashEntry.Reason(rawValue: row["reason"] ?? "") ?? .deleted,
                              paper: paper)
        }
    }

    @discardableResult
    func insertTrash(_ paper: TrashedPaper, reason: TrashEntry.Reason, deletedAt: String = Library.now()) throws -> Int64 {
        let json = String(decoding: try JSONEncoder.sorted.encode(paper), as: UTF8.self)
        try db.run("INSERT INTO trash (deleted_at, reason, paper) VALUES (?,?,?)", [.text(deletedAt), .text(reason.rawValue), .text(json)])
        return db.lastInsertID
    }

    /// 지금 DB의 항목을 휴지통에 둘 모양으로 읽는다.
    func trashedPaper(_ entry: LibraryEntry, collectionPaths: [Int64: String]) throws -> TrashedPaper {
        let zoteroKey = try db.query("SELECT zotero_key FROM items WHERE id = ?", [.int(entry.id)]).first?["zotero_key"]
        let item = LibraryBackup.Item(
            key: entry.key, type: entry.type, title: entry.title, date: entry.date, venue: entry.venue, doi: entry.doi,
            arxivID: entry.arxivID, url: entry.url, abstract: entry.abstract, citationKey: entry.citationKey,
            fields: entry.fields, addedAt: entry.addedAt, modifiedAt: entry.modifiedAt, creators: entry.creators,
            attachments: entry.attachments, collections: [], tags: entry.tags, notes: try notes(of: entry.id),
            year: entry.year, zoteroKey: zoteroKey)
        return TrashedPaper(id: entry.id, item: item,
                            collections: entry.collectionIDs.compactMap { collectionPaths[$0] }.sorted(),
                            files: entry.attachments.map { TrashedPaper.File(original: $0, stored: nil) })
    }

    /// 휴지통의 논문을 서재에 다시 넣는다. 같은 key의 논문이 이미 있으면(백업에서 되살림 등) 넣지 않고 그 id를 돌려준다.
    /// 그사이 같은 citation key나 Zotero key가 생겼으면 citation key는 뒤에 글자를 붙이고 Zotero key는 비운다.
    func insertTrashed(_ paper: TrashedPaper, attachments: [String], collections: [Int64]) throws -> Int64 {
        try db.transaction {
            let item = paper.item
            if let existing = try db.query("SELECT id FROM items WHERE key = ?", [.text(item.key)]).first?.int("id") { return existing }
            func taken(_ column: String, _ value: String) throws -> Bool {
                try !db.query("SELECT 1 FROM items WHERE \(column) = ? LIMIT 1", [.text(value)]).isEmpty
            }
            var citationKey = item.citationKey
            if let base = citationKey, try taken("citation_key", base) {
                citationKey = nil
                for suffix in "bcdefghijklmnopqrstuvwxyz" where try !taken("citation_key", base + String(suffix)) {
                    citationKey = base + String(suffix)
                    break
                }
            }
            let zoteroKey = try item.zoteroKey.flatMap { try taken("zotero_key", $0) ? nil : $0 }
            let idFree = try paper.id.map { try db.query("SELECT 1 FROM items WHERE id = ?", [.int($0)]).isEmpty } ?? false
            let fields = String(decoding: try JSONEncoder.sorted.encode(item.fields), as: UTF8.self)
            var columns = ["key", "type", "title", "date", "year", "venue", "doi", "arxiv_id", "url", "abstract",
                           "citation_key", "fields", "added_at", "modified_at", "zotero_key"]
            var values: [SQLValue] = [
                .text(item.key), .text(item.type), .text(item.title), SQLValue(item.date),
                SQLValue(item.year ?? ZoteroImport.parseDate(item.date).year), SQLValue(item.venue),
                SQLValue(item.doi), SQLValue(item.arxivID), SQLValue(item.url), SQLValue(item.abstract),
                SQLValue(citationKey), .text(fields), .text(item.addedAt), .text(Library.now()), SQLValue(zoteroKey),
            ]
            if idFree, let id = paper.id { columns.insert("id", at: 0); values.insert(.int(id), at: 0) }
            try db.run("INSERT INTO items (\(columns.joined(separator: ","))) VALUES (\(columns.map { _ in "?" }.joined(separator: ",")))", values)
            let id = db.lastInsertID
            for (position, creator) in item.creators.enumerated() {
                try db.run("INSERT INTO creators (item_id, position, role, family, given) VALUES (?,?,?,?,?)",
                           [.int(id), .int(Int64(position)), .text(creator.role), .text(creator.family), SQLValue(creator.given)])
            }
            for path in attachments {
                try db.run("INSERT INTO attachments (item_id, path) VALUES (?,?)", [.int(id), .text(path)])
            }
            for c in collections {
                try db.run("INSERT OR IGNORE INTO collection_items (collection_id, item_id) VALUES (?,?)", [.int(c), .int(id)])
            }
            for name in item.tags {
                try db.run("INSERT OR IGNORE INTO tags (name) VALUES (?)", [.text(name)])
                if let tag = try db.query("SELECT id FROM tags WHERE name = ?", [.text(name)]).first?.int("id") {
                    try db.run("INSERT OR IGNORE INTO item_tags (item_id, tag_id) VALUES (?,?)", [.int(id), .int(tag)])
                }
            }
            for html in item.notes {
                try db.run("INSERT INTO notes (item_id, html) VALUES (?,?)", [.int(id), .text(html)])
            }
            try db.run("DELETE FROM deleted_items WHERE key = ?", [.text(item.key)])
            return id
        }
    }
}

extension Workspace {
    /// 휴지통 PDF를 두는 곳(workspace 기준). `.Quillo`는 숨은 폴더라 컬렉션이나 Not in Library로 보지 않는다.
    public static let trashFolder = LibraryBackup.folderName + "/Trash"
    /// 휴지통에 두는 날 수. 지나면 영구 삭제한다.
    public static let trashDays = 30

    public struct TrashResult {
        /// 휴지통에 넣은 논문의 휴지통 id.
        public var entries: [Int64] = []
        /// PDF를 옮기지 못해 서재에 남긴 논문이 있으면 그 오류.
        public var failure: Failure?
    }

    /// 논문들을 휴지통으로 보낸다. 지우지 않는 다른 논문도 쓰는 PDF와 이미 없는 파일은 그대로 둔다.
    /// PDF를 옮기지 못한 논문(Google Drive가 아직 올리는 중일 때 등)은 파일과 어긋나지 않게 서재에 남기고 failure로 알린다.
    @discardableResult
    public func moveToTrash(_ ids: [Int64], reason: TrashEntry.Reason = .deleted) throws -> TrashResult {
        guard isDirectory(root) else { throw Failure.missingRoot(root) }
        let items = try library.items()
        let doomed = Set(ids)
        let kept = Set(items.filter { !doomed.contains($0.id) }.flatMap(\.attachments).map(Self.key))
        let collectionPaths = try currentPaths()
        var result = TrashResult()
        var failed: [String] = [], reason_ = ""
        for item in items where doomed.contains(item.id) {
            var paper = try library.trashedPaper(item, collectionPaths: collectionPaths)
            let folder = Self.trashFolder + "/" + UUID().uuidString
            var moved: [(from: URL, to: URL)] = []
            var failedHere = false
            for (n, file) in paper.files.enumerated() {
                let path = file.original
                guard !path.hasPrefix("/"), !kept.contains(Self.key(path)) else { continue }
                let source = url(path)
                guard fm.fileExists(atPath: source.path) else { continue }
                // 같은 이름의 첨부가 여럿이어도 겹치지 않게 번호 폴더에 둔다.
                let stored = folder + "/\(n)/" + (path as NSString).lastPathComponent
                do {
                    try fm.createDirectory(at: url(stored).deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.moveItem(at: source, to: url(stored))
                    moved.append((source, url(stored)))
                    paper.files[n].stored = stored
                } catch {
                    failed.append(source.lastPathComponent)
                    reason_ = (error as NSError).localizedFailureReason ?? error.localizedDescription
                    failedHere = true
                    break
                }
            }
            if failedHere {
                // 옮긴 파일을 되돌리고 이 논문은 남긴다.
                for (from, to) in moved.reversed() { try? fm.moveItem(at: to, to: from) }
                try? fm.removeItem(at: url(folder))
                continue
            }
            try library.db.transaction {
                result.entries.append(try library.insertTrash(paper, reason: reason))
                try library.deleteItem(item.id)
            }
        }
        if !failed.isEmpty { result.failure = Failure.trashFailed(failed.sorted(), reason_) }
        return result
    }

    /// 휴지통의 논문을 원래 자리로 되돌린다. PDF는 원래 경로로(같은 이름이 생겼으면 번호를 붙여), 컬렉션은 폴더 경로로 찾고
    /// 없으면 폴더째 다시 만든다. 되돌린 논문의 id를 돌려준다.
    @discardableResult
    public func putBack(_ trashIDs: [Int64]) throws -> [Int64] {
        guard isDirectory(root) else { throw Failure.missingRoot(root) }
        let wanted = Set(trashIDs)
        var restored: [Int64] = []
        for entry in try library.trashEntries() where wanted.contains(entry.id) {
            var attachments: [String] = []
            var trashDirs = Set<String>()
            for file in entry.paper.files {
                guard let stored = file.stored, fm.fileExists(atPath: url(stored).path) else {
                    attachments.append(file.original)
                    continue
                }
                trashDirs.insert(Self.folder(of: Self.folder(of: stored) ?? "") ?? "")
                var target = file.original
                var n = 2
                while fm.fileExists(atPath: url(target).path) {
                    let ext = (file.original as NSString).pathExtension
                    let base = ext.isEmpty ? file.original : String(file.original.dropLast(ext.count + 1))
                    target = "\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)")
                    n += 1
                }
                try fm.createDirectory(at: url(target).deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: url(stored), to: url(target))
                attachments.append(target)
            }
            // 컬렉션 = 폴더. 사라진 컬렉션은 폴더와 함께 다시 만든다.
            var report = Report()
            var collections: [Int64] = []
            for path in entry.paper.collections {
                try fm.createDirectory(at: url(path), withIntermediateDirectories: true)
                collections.append(try ensureCollection(path, report: &report))
            }
            try library.db.transaction {
                restored.append(try library.insertTrashed(entry.paper, attachments: attachments, collections: collections))
                try library.db.run("DELETE FROM trash WHERE id = ?", [.int(entry.id)])
            }
            for dir in trashDirs where !dir.isEmpty { try? fm.removeItem(at: url(dir)) }
        }
        return restored
    }

    /// 휴지통에서 영구 삭제한다. Quillo가 옮겨 둔 PDF는 macOS 휴지통으로 보낸다.
    /// PDF를 보내지 못한 논문은 휴지통에 남기고 오류를 던진다(나머지는 지운다).
    public func deletePermanently(_ trashIDs: [Int64]) throws {
        let wanted = Set(trashIDs)
        var failed: [String] = [], reason = ""
        for entry in try library.trashEntries() where wanted.contains(entry.id) {
            var dirs = Set<String>()
            var ok = true
            for file in entry.paper.files {
                guard let stored = file.stored else { continue }
                dirs.insert(Self.folder(of: Self.folder(of: stored) ?? "") ?? "")
                guard fm.fileExists(atPath: url(stored).path) else { continue }
                do { _ = try trash(url(stored)) } catch {
                    failed.append((stored as NSString).lastPathComponent)
                    reason = (error as NSError).localizedFailureReason ?? error.localizedDescription
                    ok = false
                }
            }
            guard ok else { continue }
            try library.db.run("DELETE FROM trash WHERE id = ?", [.int(entry.id)])
            for dir in dirs where !dir.isEmpty { try? fm.removeItem(at: url(dir)) }
        }
        if !failed.isEmpty { throw Failure.trashFailed(failed.sorted(), reason) }
    }

    /// 휴지통에 30일 넘게 있던 논문을 영구 삭제한다. 지운 수를 돌려준다.
    @discardableResult
    public func emptyExpired(now: Date = Date()) throws -> Int {
        let cutoff = now.addingTimeInterval(-Double(Self.trashDays) * 86_400)
        let formatter = ISO8601DateFormatter()
        let expired = try library.trashEntries().filter { entry in
            formatter.date(from: entry.deletedAt).map { $0 < cutoff } ?? false
        }.map(\.id)
        guard !expired.isEmpty else { return 0 }
        try deletePermanently(expired)
        return expired.count
    }
}
