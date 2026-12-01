import CryptoKit
import Foundation
import PDFKit
import PaperMarkCore

/// Claude에게 보낼 내용 한 덩어리.
public enum ChatContent: Equatable, Sendable {
    case text(String)
    /// PDF 파일(쪽마다 글자와 쪽 이미지가 함께 넘어가 표·그림·수식도 읽힌다).
    case pdf(Data)
    /// 사진(image/png, image/jpeg 등).
    case image(Data, mediaType: String)
}

/// `--input-format stream-json`으로 넘길 사용자 메시지 한 줄.
public enum ChatInput {
    public static func jsonLine(_ content: [ChatContent]) -> String {
        let blocks: [[String: Any]] = content.map {
            switch $0 {
            case .text(let text): ["type": "text", "text": text]
            case .pdf(let data): ["type": "document",
                                  "source": ["type": "base64", "media_type": "application/pdf",
                                             "data": data.base64EncodedString()]]
            case .image(let data, let mediaType): ["type": "image",
                                                   "source": ["type": "base64", "media_type": mediaType,
                                                              "data": data.base64EncodedString()]]
            }
        }
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": blocks]]
        let data = (try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }
}

/// PDF 원본(참조로만 들고 다닌다).
public final class PDFSource: @unchecked Sendable {
    public let document: PDFDocument
    public init(_ document: PDFDocument) { self.document = document }

    /// 고른 쪽(1부터)만 담은 새 PDF. 형광펜 등 주석도 함께 간다.
    public func data(pages numbers: [Int]) -> Data? {
        let out = PDFDocument()
        for n in numbers {
            guard let page = document.page(at: n - 1)?.copy() as? PDFPage else { return nil }
            out.insert(page, at: out.pageCount)
        }
        return out.pageCount == numbers.count ? out.dataRepresentation() : nil
    }
}

/// Claude에게 넘길 논문. References·Appendix와 (길면) 가운데 쪽은 처음에 넘기지 않는다.
/// 넘기지 않은 부분은 목록만 적고, Claude가 `[[NEED p.X-Y]]`로 요청하면 그때 보낸다.
/// PDF 원본이 있으면 본문 쪽만 잘라 PDF로 보내고(정민 결정 2026-11-30), 없으면 쪽마다 `[p.N]`을 붙인 글로 보낸다.
public struct PaperContext: Equatable, Sendable {
    public struct Meta: Equatable, Sendable {
        public var title: String?
        public var authors: String?
        public var venue: String?
        public var year: String?
        public init(title: String? = nil, authors: String? = nil, venue: String? = nil, year: String? = nil) {
            self.title = title; self.authors = authors; self.venue = venue; self.year = year
        }
    }

    /// 쪽 하나. 쪽 가운데서 References가 시작하면 앞부분(body)만 처음에 보내고 뒷부분(rest)은 뺀다.
    public struct Page: Equatable, Sendable {
        public var number: Int
        public var body: String
        public var rest: String
        /// 처음 메시지에 body를 넣는지.
        public var included: Bool
        public var full: String { [body, rest].filter { !$0.isEmpty }.joined(separator: " ") }
    }

    /// 넘기지 않은 부분(목록에 적는 단위).
    public struct Omitted: Equatable, Sendable {
        public var title: String
        public var pages: ClosedRange<Int>
        public var label: String {
            pages.count == 1 ? "\(title) p.\(pages.lowerBound)" : "\(title) p.\(pages.lowerBound)–\(pages.upperBound)"
        }
    }

    public struct Highlight: Equatable, Sendable {
        public var page: Int
        public var text: String
        public var color: String?
        public init(page: Int, text: String, color: String? = nil) { self.page = page; self.text = text; self.color = color }
    }

    public var meta: Meta
    public var pages: [Page]
    public var omitted: [Omitted]
    /// 쪽 글 전체의 해시. 형광펜은 page.string에 들어가지 않아 바뀌어도 같다.
    public var contextHash: String
    /// PDF 원본. 있으면 PDF로 보낸다.
    public var source: PDFSource?

    /// PDF 한 덩어리 크기 한도(API 32MB, base64로 늘어나는 것을 감안).
    public static let maxPDFBytes = 22 * 1024 * 1024
    /// PDF로 처음 보내는 쪽 수 한도. 쪽당 약 3.5천 토큰이라 25쪽이면 약 9만 토큰.
    public static let maxPDFPages = 25

    public static func == (a: PaperContext, b: PaperContext) -> Bool {
        a.meta == b.meta && a.pages == b.pages && a.omitted == b.omitted && a.contextHash == b.contextHash
            && (a.source == nil) == (b.source == nil)
    }

    public var includedPages: [Int] { pages.filter(\.included).map(\.number) }

    /// 처음 메시지로 통째로 보내는 쪽. PDF면 넣은 쪽 전부, 글이면 뒷부분이 없는 쪽.
    public var fullySentPages: [Int] {
        source != nil ? includedPages : pages.filter { $0.included && $0.rest.isEmpty }.map(\.number)
    }

    // MARK: 만들기

    /// PDF에서 쪽마다 글을 뽑는다(줄바꿈 유지, 다듬기 전).
    public static func rawPages(of document: PDFDocument) -> [String] {
        (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
    }

    /// PDF에서 만든다. 본문 쪽을 PDF로 보낸다(쪽 수 한도 maxPDFPages).
    public static func from(document: PDFDocument, meta: Meta, maxPages: Int = maxPDFPages) -> PaperContext {
        var context = build(rawPages: rawPages(of: document), meta: meta, budgetTokens: .max, maxPages: maxPages)
        context.source = PDFSource(document)
        return context
    }

    /// 글만으로 만든다(시험용, PDF를 만들 수 없을 때).
    public static func build(rawPages: [String], meta: Meta, budgetTokens: Int = 60_000, maxPages: Int = .max) -> PaperContext {
        let n = rawPages.count
        let hash = SHA256.hash(data: Data(rawPages.joined(separator: "\u{c}").utf8))
            .map { String(format: "%02x", $0) }.joined()

        // 꼬리(References, Appendix)가 시작하는 자리: (쪽 index, 줄 index)
        let lines = rawPages.map { $0.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n") }
        let refStart = firstHeading(in: lines, from: n > 2 ? 1 : 0, matching: isReferencesHeading)
            ?? gluedReferences(in: lines, from: n > 2 ? 1 : 0)
        // 본문 중 "Appendix …"로 시작하는 줄을 잘못 잡지 않도록 뒤쪽 절반에서만 찾는다.
        let appStart = firstHeading(in: lines, from: max(1, n / 2), matching: isAppendixHeading)
            ?? refStart.flatMap { letteredAppendix(in: lines, after: $0) }
        let tailStart = [refStart, appStart].compactMap { $0 }.min { ($0.page, $0.line) < ($1.page, $1.line) }

        var pages: [Page] = []
        for (i, pageLines) in lines.enumerated() {
            var bodyLines = pageLines, restLines: [String] = []
            if let t = tailStart {
                if i > t.page { bodyLines = []; restLines = pageLines }
                else if i == t.page { bodyLines = Array(pageLines[..<t.line]); restLines = Array(pageLines[t.line...]) }
            }
            let body = PDFText.cleaned(bodyLines.joined(separator: "\n"))
            let rest = PDFText.cleaned(restLines.joined(separator: "\n"))
            pages.append(Page(number: i + 1, body: body, rest: rest, included: !body.isEmpty))
        }

        var omitted: [Omitted] = []
        func add(_ title: String, _ from: Int, _ to: Int) {
            if from <= to { omitted.append(Omitted(title: title, pages: (from + 1)...(to + 1))) }
        }
        let last = n - 1
        switch (refStart, appStart) {
        case let (r?, a?) where (a.page, a.line) < (r.page, r.line):
            add("Appendix", a.page, r.page); add("References", r.page, last)
        case let (r?, a?):
            add("References", r.page, a.line == 0 && a.page > r.page ? a.page - 1 : a.page); add("Appendix", a.page, last)
        case let (r?, nil): add("References", r.page, last)
        case let (nil, a?): add("Appendix", a.page, last)
        case (nil, nil): break
        }

        // 본문이 예산을 넘으면 가운데 쪽부터 뺀다(첫 쪽과 마지막 본문 쪽은 남긴다).
        var context = PaperContext(meta: meta, pages: pages, omitted: omitted, contextHash: hash)
        var included = pages.filter(\.included).map(\.number)
        var dropped: [Int] = []
        while (context.bodyTokens > budgetTokens || included.count > maxPages), included.count > 2 {
            let mid = included.count / 2
            let page = included.remove(at: mid)
            dropped.append(page)
            if let idx = context.pages.firstIndex(where: { $0.number == page }) { context.pages[idx].included = false }
        }
        for run in ranges(dropped.sorted()) {
            context.omitted.append(Omitted(title: "Body (middle)", pages: run))
        }
        context.omitted.sort { $0.pages.lowerBound < $1.pages.lowerBound }
        return context
    }

    static func ranges(_ sorted: [Int]) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        for p in sorted {
            if let lastRange = out.last, lastRange.upperBound + 1 == p { out[out.count - 1] = lastRange.lowerBound...p }
            else { out.append(p...p) }
        }
        return out
    }

    private static func firstHeading(in lines: [[String]], from startPage: Int,
                                     matching test: (String) -> Bool) -> (page: Int, line: Int)? {
        guard startPage < lines.count else { return nil }
        for p in startPage..<lines.count {
            for (l, line) in lines[p].enumerated() where test(line) { return (p, l) }
        }
        return nil
    }

    /// ACM 양식은 쪽 머리글과 제목이 한 줄로 붙어 나온다("SIGIR ’25, …, Italy References" 다음 줄이 "[1] …").
    static func gluedReferences(in lines: [[String]], from startPage: Int) -> (page: Int, line: Int)? {
        guard startPage < lines.count else { return nil }
        for p in startPage..<lines.count {
            for (l, line) in lines[p].enumerated() {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasSuffix(" References") || t.hasSuffix(" REFERENCES") else { continue }
                let next = lines[p][(l + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                if next.hasPrefix("[1]") || next.range(of: #"^1\.?\s"#, options: .regularExpression) != nil { return (p, l) }
            }
        }
        return nil
    }

    /// References 뒤 "A Dataset and Preprocessing" … "B Implementation Details"처럼 글자 번호 제목으로 시작하는 부록.
    /// 참고문헌 항목("A. Vaswani, …")과 헷갈리지 않게 쉼표 없는 짧은 줄만 보고, 뒤에 B 제목이 있어야 인정한다(그 바로 앞의 A).
    static func letteredAppendix(in lines: [[String]], after ref: (page: Int, line: Int)) -> (page: Int, line: Int)? {
        func heading(_ letter: String, _ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.count <= 70, !t.contains(","), !t.hasSuffix(".") else { return false }
            return t.range(of: "^\(letter)\\.?\\s+[A-Z][A-Za-z-]+(\\s+\\S+){0,10}$", options: .regularExpression) != nil
        }
        var found: (page: Int, line: Int)?
        for p in ref.page..<lines.count {
            for (l, line) in lines[p].enumerated() where (p, l) > (ref.page, ref.line) {
                // 참고문헌 중 "A …" 꼴 줄이 있어도, B 제목 바로 앞의 A 제목을 고른다.
                if heading("A", line) { found = (p, l) }
                else if found != nil, heading("B", line) { return found }
            }
        }
        return nil
    }

    public static func isReferencesHeading(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.range(of: #"^((\d+|[IVXLC]+)\.?\s+)?(References|REFERENCES|Bibliography|BIBLIOGRAPHY|Works Cited|Literature Cited|R\s?E\s?F\s?E\s?R\s?E\s?N\s?C\s?E\s?S)$"#,
                       options: .regularExpression) != nil
    }

    public static func isAppendixHeading(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.count <= 80, !t.hasSuffix(".") else { return false }
        return t.range(of: #"^((\d+|[IVXLC]+)\.?\s+)?(Appendix|APPENDIX|Appendices|APPENDICES|Supplementary Material|SUPPLEMENTARY MATERIAL)\b(\s+[A-Z0-9](\.|:|\s|$).*)?$"#,
                       options: .regularExpression) != nil
    }

    // MARK: 크기

    /// 토큰 어림(영어 기준 약 4자에 1토큰, 한글 등은 더 많이 든다).
    public static func estimateTokens(_ text: String) -> Int {
        var ascii = 0, other = 0
        for s in text.unicodeScalars { if s.isASCII { ascii += 1 } else { other += 1 } }
        return ascii / 4 + other
    }

    public var bodyTokens: Int { Self.estimateTokens(pages.filter(\.included).map(\.body).joined(separator: " ")) }

    // MARK: 메시지

    /// 새 대화의 첫 메시지. PDF 원본이 있으면 [본문 쪽 PDF, 머리글 + 질문], 없으면 글 하나.
    public func firstContent(question: String, selection: Highlight? = nil, highlights: [Highlight] = [],
                             viewingPage: Int? = nil) -> [ChatContent] {
        let included = includedPages
        if let source, !included.isEmpty, let data = source.data(pages: included), data.count <= Self.maxPDFBytes {
            var out = "<paper\(headerAttributes)>\n"
            out += "The attached PDF contains paper pages \(Self.rangeText(included)). \(Self.mapping(included))\n"
            if !omitted.isEmpty {
                out += "Omitted (not attached; ask with [[NEED p.X-Y]] if needed): " + omitted.map(\.label).joined(separator: "; ") + "\n"
            }
            out += "</paper>\n" + Self.followUp(question: question, selection: selection, highlights: highlights,
                                                viewingPage: viewingPage)
            return [.pdf(data), .text(out)]
        }
        return [.text(firstMessage(question: question, selection: selection, highlights: highlights, viewingPage: viewingPage))]
    }

    /// 이번 대화에서 PDF로 보내는지(본문 쪽 PDF를 만들 수 있는지).
    public var sendsPDF: Bool {
        guard let source, !includedPages.isEmpty, let data = source.data(pages: includedPages) else { return false }
        return data.count <= Self.maxPDFBytes
    }

    /// 첨부 PDF의 쪽과 논문 쪽 번호의 대응. 학술지에 인쇄된 쪽 번호(10147 등)를 쓰지 않게 한다.
    static func mapping(_ numbers: [Int]) -> String {
        let pairs = numbers.enumerated().prefix(3).map { "PDF page \($0.offset + 1) = p.\($0.element)" }
        return "Page mapping: " + pairs.joined(separator: ", ") + (numbers.count > 3 ? ", and so on in order" : "")
            + ". Cite these p. numbers, not the page numbers printed on the pages. Do not mention this mapping in your answer."
    }

    /// "1–8", "1–5, 12–14"
    public static func rangeText(_ numbers: [Int]) -> String {
        ranges(numbers.sorted()).map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)–\($0.upperBound)" }
            .joined(separator: ", ")
    }

    private var headerAttributes: String {
        var attrs: [String] = []
        func attr(_ key: String, _ value: String?) {
            if let value, !value.isEmpty { attrs.append("\(key)=\"\(Self.escapeAttr(value))\"") }
        }
        attr("title", meta.title); attr("authors", meta.authors); attr("venue", meta.venue); attr("year", meta.year)
        return attrs.isEmpty ? "" : " " + attrs.joined(separator: " ")
    }

    /// 글로 보낼 때의 첫 메시지: 본문 + (형광펜) + (선택) + 질문.
    public func firstMessage(question: String, selection: Highlight? = nil, highlights: [Highlight] = [],
                             viewingPage: Int? = nil) -> String {
        var out = "<paper\(headerAttributes)>\n"
        if !omitted.isEmpty {
            out += "Omitted (not included below; ask with [[NEED p.X-Y]] if needed): "
                + omitted.map(\.label).joined(separator: "; ") + "\n"
        }
        for page in pages where page.included {
            out += "[p.\(page.number)] \(page.body)\n"
        }
        out += "</paper>\n"
        out += Self.followUp(question: question, selection: selection, highlights: highlights, viewingPage: viewingPage)
        return out
    }

    /// 이어 묻기: (보고 있는 쪽) + (형광펜) + (선택) + 질문만.
    public static func followUp(question: String, selection: Highlight? = nil, highlights: [Highlight] = [],
                                viewingPage: Int? = nil) -> String {
        var out = viewingPage.map { "<viewing page=\"\($0)\"/>\n" } ?? ""
        if !highlights.isEmpty {
            out += "<highlights>\n"
            for h in highlights {
                out += "[p.\(h.page)] \"\(h.text)\"" + (h.color.map { " (\($0))" } ?? "") + "\n"
            }
            out += "</highlights>\n"
        }
        if let selection {
            out += "<selection page=\"\(selection.page)\">\(selection.text)</selection>\n"
        }
        out += "질문: \(question)"
        return out
    }

    /// 보고 있는 쪽이 아직 보내지 않은 쪽일 때 함께 붙일 것: 그 쪽만 담은 PDF와 짧은 설명. PDF가 없으면 그 쪽 글.
    public func viewingPageContent(_ page: Int) -> [ChatContent]? {
        guard page >= 1, page <= pages.count else { return nil }
        if let source, let data = source.data(pages: [page]), data.count <= Self.maxPDFBytes {
            return [.pdf(data), .text("The attached PDF is paper page \(page) (PDF page 1 = p.\(page)), the page the reader has on screen.")]
        }
        return [.text("<pages>\n[p.\(page)] \(pages[page - 1].full)\n</pages>\nAbove is paper page \(page), the page the reader has on screen.")]
    }

    /// `[[NEED …]]`에 답할 메시지. PDF 원본이 있으면 그 쪽만 담은 PDF, 없으면 글.
    public func pagesContent(for requested: [Int], alreadySent: Set<Int>) -> (content: [ChatContent], pages: [Int], label: String) {
        let valid = requested.filter { $0 >= 1 && $0 <= pages.count && !alreadySent.contains($0) }
        if let source, !valid.isEmpty, let data = source.data(pages: valid), data.count <= Self.maxPDFBytes {
            let label = Self.label(for: valid, omitted: omitted)
            let text = "The attached PDF contains the requested paper pages \(Self.rangeText(valid)). \(Self.mapping(valid)) "
                + "Now answer the original question. Do not ask for more pages."
            return ([.pdf(data), .text(text)], valid, label)
        }
        let (message, sent, label) = pagesMessage(for: requested, alreadySent: alreadySent)
        return ([.text(message)], sent, label)
    }

    static func label(for valid: [Int], omitted: [Omitted]) -> String {
        omitted.first { part in valid.contains { part.pages.contains($0) } }?.title
            ?? (valid.isEmpty ? "" : "p.\(rangeText(valid))")
    }

    /// 글로 보낼 때 `[[NEED …]]`에 답할 메시지. 아직 보내지 않은 쪽 글만 넣는다.
    /// - Returns: 메시지, 이번에 다 보낸 쪽, 화면에 보일 이름("References"). 보낼 것이 없으면 그 사실을 알리는 메시지.
    public func pagesMessage(for requested: [Int], alreadySent: Set<Int>) -> (message: String, pages: [Int], label: String) {
        let valid = requested.filter { $0 >= 1 && $0 <= pages.count && !alreadySent.contains($0) }
        let label = Self.label(for: valid, omitted: omitted)
        guard !valid.isEmpty else {
            return ("Those pages are already in this conversation or do not exist (the paper has \(pages.count) pages). "
                    + "Answer the original question with what you have; do not ask for pages again.", [], label)
        }
        var out = "<pages>\n"
        for number in valid {
            let page = pages[number - 1]
            // 본문만 먼저 보낸 쪽이면 뒷부분만 보낸다.
            let text = page.included && !page.rest.isEmpty ? page.rest : page.full
            out += "[p.\(number)] \(text)\n"
        }
        out += "</pages>\nThe requested pages are above. Now answer the original question. Do not ask for more pages."
        return (out, valid, label)
    }

    private static func escapeAttr(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\n", with: " ")
    }
}

/// Claude 답의 `[[NEED p.12-14]]` 표시.
public enum NeedRequest {
    static let marker = "[[NEED"

    /// 답 전체가 요청 표시면 쪽 목록. 아니면 nil.
    public static func pages(in answer: String) -> [Int]? {
        let t = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix(marker), let close = t.range(of: "]]") else { return nil }
        let inner = t[t.index(t.startIndex, offsetBy: marker.count)..<close.lowerBound]
        var result: [Int] = []
        let spec = inner.replacingOccurrences(of: "pp.", with: "").replacingOccurrences(of: "p.", with: "")
            .replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
        for part in spec.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let bounds = part.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if bounds.count == 1 { result.append(bounds[0]) }
            else if bounds.count == 2, bounds[0] <= bounds[1], bounds[1] - bounds[0] < 200 { result += Array(bounds[0]...bounds[1]) }
        }
        let unique = Array(Set(result)).sorted()
        return unique.isEmpty ? nil : unique
    }

    /// 실시간으로 받는 중인 글이 요청 표시일 수 있으면 true(화면에 아직 보이지 않는다).
    public static func mightBe(_ partial: String) -> Bool {
        let t = partial.drop { $0.isWhitespace }
        if t.isEmpty { return true }
        return t.count <= marker.count ? marker.hasPrefix(t) : t.hasPrefix(marker)
    }
}
