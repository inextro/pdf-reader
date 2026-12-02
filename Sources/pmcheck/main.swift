import AppKit
import ClaudeChat
import Reader
import CoreText
import CryptoKit
import PDFKit
import PaperMarkCore
import PaperMarkLibrary

// 사용법: pmcheck <출력 폴더>
// 텍스트 PDF를 만들고, 형광펜을 칠해 저장한 뒤 다시 열어 주석이 보존되는지 확인한다.

// pmcheck --claude-context <pdf>...: 실제 논문에서 Claude에게 넘길 본문을 어떻게 나누는지 보여 준다(읽기만).
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--claude-context" {
    for path in CommandLine.arguments.dropFirst(2) {
        guard let pdf = PDFDocument(url: URL(fileURLWithPath: path)) else { print("열 수 없음:", path); continue }
        let ctx = PaperContext.from(document: pdf, meta: .init(title: URL(fileURLWithPath: path).lastPathComponent))
        print("\(URL(fileURLWithPath: path).lastPathComponent): \(ctx.pages.count)쪽, 처음 보낼 본문 약 \(ctx.bodyTokens) 토큰, 뺀 부분: \(ctx.omitted.map(\.label).joined(separator: "; "))")
    }
    exit(0)
}

// pmcheck --claude-ask <pdf> <model> <작업 폴더> <질문>: 실제 claude로 질문 하나(사용량이 드니 확인할 때만).
if CommandLine.arguments.count > 5, CommandLine.arguments[1] == "--claude-ask" {
    let a = CommandLine.arguments
    guard let pdf = PDFDocument(url: URL(fileURLWithPath: a[2])), let exe = ClaudeLocator.find() else { print("PDF나 claude 없음"); exit(1) }
    let work = URL(fileURLWithPath: a[4])
    let ctx = PaperContext.from(document: pdf, meta: .init(title: URL(fileURLWithPath: a[2]).deletingPathExtension().lastPathComponent))
    print("보냄: p.\(PaperContext.rangeText(ctx.includedPages)) / 뺌: \(ctx.omitted.map(\.label).joined(separator: "; "))")
    var done: ChatTurn.Outcome?
    let started = Date()
    var firstText: TimeInterval?
    // 7번째 인자: 보고 있는 쪽(선택)
    let viewing = a.count > 6 ? Int(a[6]) : nil
    let turn = ChatTurn(request: .init(key: a[2], context: ctx, question: a[5], viewingPage: viewing, model: ClaudeModel(rawValue: a[3])),
                        environment: .init(executable: exe, workingDirectory: work),
                        store: ChatSessionStore(url: work.appendingPathComponent("sessions.json")),
                        onText: { _ in if firstText == nil { firstText = Date().timeIntervalSince(started) } },
                        onStatus: { if let s = $0 { print("상태:", s, String(format: "(%.1f초)", Date().timeIntervalSince(started))) } },
                        onDone: { done = $0 })
    turn.start()
    while done == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    switch done! {
    case .answered(let text, let r):
        print(String(format: "첫 글자 %.1f초, 끝 %.1f초, 이번 실행 입력 %d(캐시 읽기 %d) 출력 %d", firstText ?? -1,
                     Date().timeIntervalSince(started), r.inputTokens + r.cacheCreationTokens + r.cacheReadTokens, r.cacheReadTokens, r.outputTokens))
        print(text)
    default: print(done!)
    }
    exit(0)
}

// pmcheck --claude-preview <출력 폴더>: Claude 패널을 창 없이 그려 PNG로 남긴다(밝은·어두운 모드).
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--claude-preview" {
    _ = NSApplication.shared
    let dir = URL(fileURLWithPath: CommandLine.arguments[2])
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let messages = [
        ChatMessage(role: .user, text: "이 논문의 핵심 기여가 뭐야?"),
        ChatMessage(role: .assistant, text: "**Serendipity를 직접 최적화하는 LLM 추천기**를 제안합니다 (p.1).\n\n### 핵심\n1. 사용자 피드백에서 *뜻밖의 만족*을 라벨로 만들고 (p.3)\n2. `SUN` 데이터로 정렬 학습을 합니다 (p.5)\n\n- 기존 방법보다 serendipity 지표가 올랐습니다 (p.7).\n- 대신 정확도는 조금 떨어집니다.", duration: 9.4),
        ChatMessage(role: .user, text: "부록의 latency 결과는?", selection: .init(page: 6, text: "we report the latency of SOLAR in Appendix E")),
        ChatMessage(role: .assistant, text: "평균 2.13초, P99 2.98초, QPS 10.48입니다 (p.15).\n\n| 지표 | 값 |\n|---|---|\n| 평균 | 2.13s |\n| P99 | 2.98s |\n\n손실은 $\\mathcal{L} = -\\sum_{i} \\log p_\\theta(y_i \\mid x)$ 이고,\n$$\\hat{r}_{ui} = \\frac{\\exp(s_{ui}/\\tau)}{\\sum_j \\exp(s_{uj}/\\tau)}$$", duration: 6.1, model: "claude-sonnet-5-5"),
        ChatMessage(role: .user, text: "다른 모델과 비교하면?"),
        ChatMessage(role: .assistant, text: "", error: "Claude usage limit reached. resets 5pm"),
    ]
    for dark in [false, true] {
        let name = dark ? "dark" : "light"
        let data = ClaudePanelPreview.render(messages: messages, size: NSSize(width: 400, height: 760), dark: dark,
                                             draft: "Table 2에서 가장 좋은 baseline은?",
                                             storeURL: dir.appendingPathComponent("preview-\(name).json"))
        try? data?.write(to: dir.appendingPathComponent("claude-panel-\(name).png"))
    }
    let empty = ClaudePanelPreview.render(messages: [], size: NSSize(width: 400, height: 500), dark: true,
                                          storeURL: dir.appendingPathComponent("preview-empty.json"))
    try? empty?.write(to: dir.appendingPathComponent("claude-panel-empty.png"))
    let connect = ClaudePanelPreview.render(messages: [], size: NSSize(width: 400, height: 500), dark: true, connected: false,
                                            storeURL: dir.appendingPathComponent("preview-connect.json"))
    try? connect?.write(to: dir.appendingPathComponent("claude-panel-connect.png"))
    let connected = ClaudePanelPreview.render(messages: [], size: NSSize(width: 400, height: 500), dark: true, connected: false,
                                              showConnectedStep: true, storeURL: dir.appendingPathComponent("preview-connected.json"))
    try? connected?.write(to: dir.appendingPathComponent("claude-panel-connected.png"))
    let running = ClaudePanelPreview.render(messages: Array(messages.prefix(2)) + [ChatMessage(role: .user, text: "부록도 봐줘")],
                                            size: NSSize(width: 400, height: 600), dark: true, status: "Reading Appendix…",
                                            selection: (6, "we report the latency of SOLAR in Appendix E"),
                                            storeURL: dir.appendingPathComponent("preview-running.json"))
    try? running?.write(to: dir.appendingPathComponent("claude-panel-running.png"))
    for (name, data) in ClaudePanelPreview.renderPopovers(dark: true) {
        try? data.write(to: dir.appendingPathComponent("claude-\(name).png"))
    }
    print("→", dir.path)
    exit(0)
}

// pmcheck --workspace-check <workspace 폴더>: 그 폴더(예: iCloud Drive)를 임시 workspace로 써서 크롬 저장 → 맞추기 → 열기를 흉내 낸다.
// 임시 서재 DB를 쓰고, 실제 서재·설정은 건드리지 않는다. 끝나면 만든 폴더를 지운다.
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--workspace-check" {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    try? fm.createDirectory(at: root.appendingPathComponent("Inbox"), withIntermediateDirectories: true)
    let tmp = fm.temporaryDirectory.appendingPathComponent("quillo-ws-check-\(UUID().uuidString)")
    try! fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    let lib = try! Library(url: tmp.appendingPathComponent("lib.sqlite"))
    let ws = Workspace(library: lib, root: root)
    print("1. reconcile(처음):", (try? ws.reconcile(createMissingFolders: true)).map { "\($0)" } ?? "실패")
    let inbox = try! lib.collections().first { $0.name == "Inbox" }!.id
    var m = PaperMetadata(); m.title = "Workspace check paper"
    let id = try! lib.add(m, citationKey: "wscheck", collectionID: inbox)
    // 크롬 저장(Connector.attach)과 같은 순서: 컬렉션 폴더에 쓰고 workspace 기준 경로로 붙인다.
    let src = tmp.appendingPathComponent("src.pdf")
    makeSamplePDF(at: src)
    let file = root.appendingPathComponent("Inbox/Workspace check paper.pdf")
    try? fm.removeItem(at: file)
    do { try Data(contentsOf: src).write(to: file, options: .withoutOverwriting); print("2. PDF 쓰기: 됨", file.path) }
    catch { print("2. PDF 쓰기 실패:", error) }
    let stored = Library.storedPath(for: file, in: root)
    try! lib.addAttachment(stored, to: id)
    print("3. 저장된 경로:", stored, stored.hasPrefix("/") ? "(절대 경로!)" : "(상대 경로)")
    for t in [0, 3, 10] {
        if t > 0 { Thread.sleep(forTimeInterval: TimeInterval(t == 3 ? 3 : 7)) }
        let r = try? ws.reconcile()
        let item = try! lib.item(id)!
        let url = item.attachments.first.map { Library.resolve($0, in: root) }
        let exists = url.map { fm.fileExists(atPath: $0.path) } ?? false
        let opens = url.flatMap { PDFDocument(url: $0) } != nil
        let listing = (try? fm.contentsOfDirectory(atPath: root.appendingPathComponent("Inbox").path)) ?? []
        print("4. \(t)초 뒤: 첨부 \(item.attachments), 있음 \(exists), PDFKit으로 열림 \(opens), 폴더 \(listing), 맞추기 \(r.map { "\($0)" } ?? "실패")")
    }
    try? fm.removeItem(at: root)
    try? fm.removeItem(at: tmp)
    exit(0)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

var failures = 0
func check(_ ok: Bool, _ message: String) {
    print(ok ? "PASS" : "FAIL", message)
    if !ok { failures += 1 }
}

func makeSamplePDF(at url: URL) {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
    let sentence = "The quick brown fox jumps over the lazy dog. Recommendation systems learn from implicit feedback. "
    for page in 0..<2 {
        ctx.beginPDFPage(nil)
        let text = "Page \(page + 1). " + String(repeating: sentence, count: 14)
        let attr = NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: 14)!])
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                             CGPath(rect: box.insetBy(dx: 72, dy: 72), transform: nil), nil)
        CTFrameDraw(frame, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
}

func renderPNG(_ page: PDFPage, to url: URL) {
    let image = page.thumbnail(of: NSSize(width: 918, height: 1188), for: .mediaBox)
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let sourceURL = outDir.appendingPathComponent("sample.pdf")
let savedURL = outDir.appendingPathComponent("highlighted.pdf")
makeSamplePDF(at: sourceURL)

let doc = PDFDocument(url: sourceURL)!
let page0 = doc.page(at: 0)!, page1 = doc.page(at: 1)!

// 1) 여러 줄 선택(1쪽 안), 2) 쪽을 넘는 선택
let yellow = NSColor(hex: "#FFE45C")!, pink = NSColor(hex: "#F7A8C8")!
let multiLine = page0.selection(for: NSRange(location: 30, length: 180))!
let crossPage = doc.selection(from: page0, atCharacterIndex: page0.numberOfCharacters - 60,
                              to: page1, atCharacterIndex: 50)!

let first = Highlights.make(from: multiLine, color: yellow, author: "tester")
let second = Highlights.make(from: crossPage, color: pink, author: "tester")
check(first.count == 1, "여러 줄 선택 → 주석 1개 (got \(first.count))")
check(second.count == 2, "쪽을 넘는 선택 → 쪽마다 1개, 총 2개 (got \(second.count))")
let lineCount = multiLine.selectionsByLine().count
check(Highlights.rects(of: first[0].annotation).count == lineCount, "줄 수(\(lineCount))만큼 QuadPoints 사각형")

let expectedRects = Highlights.rects(of: first[0].annotation)
for h in first + second { h.page.addAnnotation(h.annotation) }

// 칠한 줄 가운데는 맞고, 페이지 구석은 안 맞아야 한다
let mid = CGPoint(x: expectedRects[0].midX, y: expectedRects[0].midY)
check(Highlights.highlight(on: page0, at: mid) != nil, "칠한 영역 클릭 → 형광펜 찾음")
check(Highlights.highlight(on: page0, at: CGPoint(x: 5, y: 5)) == nil, "빈 영역 클릭 → 없음")

try doc.dataRepresentation()!.write(to: savedURL)

// 다시 열어서 확인
let reloaded = PDFDocument(url: savedURL)!
let r0 = reloaded.page(at: 0)!.annotations.filter(Highlights.isHighlight)
let r1 = reloaded.page(at: 1)!.annotations.filter(Highlights.isHighlight)
check(r0.count == 2 && r1.count == 1, "저장 후 형광펜 개수 유지 (1쪽 \(r0.count), 2쪽 \(r1.count))")
let colors = Set(r0.map { $0.color.hexString })
check(colors == ["#FFE45C", "#F7A8C8"], "색 유지 \(colors.sorted())")
if let y = r0.first(where: { $0.color.hexString == "#FFE45C" }) {
    let got = Highlights.rects(of: y)
    let same = got.count == expectedRects.count && zip(got, expectedRects).allSatisfy {
        abs($0.minX - $1.minX) < 0.5 && abs($0.minY - $1.minY) < 0.5 && abs($0.width - $1.width) < 0.5
    }
    check(same, "저장 후 QuadPoints 위치 유지")
    check(y.userName == "tester", "작성자 유지")
}

renderPNG(reloaded.page(at: 0)!, to: outDir.appendingPathComponent("page1.png"))

// 지우기 → 저장 → 다시 열기
let removeDoc = PDFDocument(url: savedURL)!
for a in removeDoc.page(at: 0)!.annotations.filter(Highlights.isHighlight) { removeDoc.page(at: 0)!.removeAnnotation(a) }
let removedURL = outDir.appendingPathComponent("removed.pdf")
try removeDoc.dataRepresentation()!.write(to: removedURL)
check(PDFDocument(url: removedURL)!.page(at: 0)!.annotations.filter(Highlights.isHighlight).isEmpty, "지운 뒤 저장하면 1쪽 형광펜 없음")

// 겹친 형광펜 합치기: 겹치면 주석 하나(새 색, 한 겹)로, 떨어져 있으면 그대로
let mergeDoc = PDFDocument(url: sourceURL)!
let mp = mergeDoc.page(at: 0)!
let green = NSColor(hex: "#A8E6A1")!
func place(_ hs: [PlacedHighlight]) -> (added: [PlacedHighlight], removed: [PlacedHighlight]) {
    let m = Highlights.merge(hs, color: hs[0].annotation.color)
    for h in m.removed { h.page.removeAnnotation(h.annotation) }
    for h in m.added { h.page.addAnnotation(h.annotation) }
    return m
}
_ = place(Highlights.make(from: mp.selection(for: NSRange(location: 30, length: 120))!, color: yellow))
let overlap = place(Highlights.make(from: mp.selection(for: NSRange(location: 100, length: 150))!, color: green))
let onPage = mp.annotations.filter(Highlights.isHighlight)
check(overlap.removed.count == 1 && onPage.count == 1, "겹친 형광펜 → 주석 1개로 합침 (got \(onPage.count))")
check(onPage.first?.color.hexString == "#A8E6A1", "합친 형광펜은 새 색")
let unionLines = mp.selection(for: NSRange(location: 30, length: 220))!.selectionsByLine().count
let mergedRects = onPage.first.map(Highlights.rects(of:)) ?? []
check(mergedRects.count == unionLines, "줄마다 사각형 하나 (\(mergedRects.count) / \(unionLines)줄)")
let layered = mergedRects.enumerated().contains { i, a in
    mergedRects.enumerated().contains { j, b in i < j && a.intersection(b).width * a.intersection(b).height > 1 } }
check(!layered, "합친 주석 안에서 겹치는 사각형 없음")
let apart = place(Highlights.make(from: mp.selection(for: NSRange(location: 900, length: 40))!, color: yellow))
check(apart.removed.isEmpty && mp.annotations.filter(Highlights.isHighlight).count == 2, "떨어진 형광펜은 합치지 않음")

// PDFKit이 한 줄을 "From Figure ", "3, ", "we" 조각으로 돌려준 실제 논문의 사각형들. 다음 줄은 두 단에 걸쳐 있다.
let pieces = [CGRect(x: 63.76, y: 347.48, width: 44.62, height: 8.74), CGRect(x: 110.61, y: 347.48, width: 6.12, height: 8.74),
              CGRect(x: 118.97, y: 347.48, width: 10.60, height: 8.74), CGRect(x: 53.80, y: 336.52, width: 241.80, height: 8.74),
              CGRect(x: 318.00, y: 336.52, width: 240.20, height: 8.74)]
let joinedLines = Highlights.joinLinePieces(pieces)
check(joinedLines.count == 3 && joinedLines[0] == pieces[0].union(pieces[2]),
      "한 줄 조각은 단어 사이까지 한 사각형으로, 다음 줄·옆 단은 따로 (\(joinedLines.count)개)")

// 형광펜 말고 다른 주석: 밑줄은 줄 사각형, 펜은 실제 선 근처, 메모는 bounds로 판정. 링크는 제외
let markDoc = PDFDocument(url: sourceURL)!
let kp = markDoc.page(at: 0)!
let underline = PDFAnnotation(bounds: .zero, forType: .underline, withProperties: nil)
let lineRect = Highlights.rects(of: Highlights.make(from: kp.selection(for: NSRange(location: 30, length: 20))!,
                                                    color: yellow)[0].annotation)[0]
underline.bounds = lineRect
underline.quadrilateralPoints = [NSPoint(x: 0, y: lineRect.height), NSPoint(x: lineRect.width, y: lineRect.height),
                                 NSPoint(x: 0, y: 0), NSPoint(x: lineRect.width, y: 0)].map { NSValue(point: $0) }
underline.color = .red
kp.addAnnotation(underline)
// 펜: (100,300)에서 (300,500)으로 가는 대각선. bounds 안이지만 선에서 먼 (280,320)은 안 맞아야 한다.
let inkBounds = CGRect(x: 90, y: 290, width: 220, height: 220)
let ink = PDFAnnotation(bounds: inkBounds, forType: .ink, withProperties: nil)
let stroke = NSBezierPath()
stroke.move(to: NSPoint(x: 10, y: 10)); stroke.line(to: NSPoint(x: 210, y: 210))
ink.add(stroke)
ink.color = .blue
kp.addAnnotation(ink)
let note = PDFAnnotation(bounds: CGRect(x: 500, y: 700, width: 20, height: 20), forType: .text, withProperties: nil)
note.contents = "memo"
let popup = PDFAnnotation(bounds: CGRect(x: 520, y: 600, width: 150, height: 100), forType: .popup, withProperties: nil)
note.popup = popup
kp.addAnnotation(note); kp.addAnnotation(popup)
let link = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 60, height: 20), forType: .link, withProperties: nil)
kp.addAnnotation(link)
let markURL = outDir.appendingPathComponent("markups.pdf")
try markDoc.dataRepresentation()!.write(to: markURL)

let mk = PDFDocument(url: markURL)!.page(at: 0)!
func found(_ p: CGPoint) -> String? { Markups.markup(on: mk, at: p).map(Markups.displayName(of:)) }
check(found(CGPoint(x: lineRect.midX, y: lineRect.midY)) == "Underline", "밑줄 위 → Underline")
check(found(CGPoint(x: 200, y: 400)) == "Drawing", "펜 선 위 → Drawing")
check(found(CGPoint(x: 280, y: 320)) == nil, "펜 bounds 안이지만 선에서 먼 곳 → 없음")
check(found(CGPoint(x: 510, y: 710)) == "Note", "메모 아이콘 위 → Note")
check(found(CGPoint(x: 60, y: 50)) == nil, "링크는 사용자 주석이 아님")
// PDFKit은 저장할 때 팝업을 쓰지 않으므로 메모리의 페이지로 확인한다(파일에서 읽으면 팝업이 연결된다).
check(Markups.removalSet(for: note, on: kp).count == 2, "메모를 지우면 팝업도 함께 지움")

// 단축키 정규화와 표시
let shiftD = Shortcut.normalized(characters: "D", modifiers: [.command, .shift])!
check(shiftD.key == "d" && shiftD.modifiers == [.command, .shift] && shiftD.display == "⇧⌘D", "⇧⌘D → d + ⇧⌘ (\(shiftD.display))")
let plus = Shortcut.normalized(characters: "+", modifiers: [.command, .shift])!
check(plus.key == "+" && plus.modifiers == .command, "⇧⌘= → ⌘+ (\(plus.display))")
check(Shortcut.normalized(characters: "\u{7F}", modifiers: .command)!.display == "⌘⌫", "Delete → ⌘⌫")
check(Shortcut.normalized(characters: "e", modifiers: [.shift])?.isValid == false, "⇧E 단독은 안 됨")
let f5 = Shortcut.normalized(characters: "\u{F708}", modifiers: [.function])!
check(f5.isValid && f5.display == "F5", "F5 단독 허용 (\(f5.display))")
let ctrlOptUp = Shortcut.normalized(characters: "\u{F700}", modifiers: [.control, .option, .shift])!
check(ctrlOptUp.display == "⌃⌥⇧↑", "기능 키는 Shift 유지 (\(ctrlOptUp.display))")
let roundTrip = try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(shiftD))
check(roundTrip == shiftD, "저장 후 복원")

// 번역용 텍스트 다듬기: 줄 끝 하이픈 잇기, 줄바꿈·겹친 공백 정리
check(PDFText.cleaned("recom-\nmender sys-\ntems\nlearn   from\n") == "recommender systems learn from",
      "하이픈으로 끊긴 단어 잇기와 공백 정리")
check(PDFText.cleaned("Top-\nK results") == "Top- K results", "다음 줄이 대문자면 하이픈을 지우지 않음")
let textDoc = PDFDocument(url: sourceURL)!
let tp = textDoc.page(at: 0)!
let marked = Highlights.make(from: tp.selection(for: NSRange(location: 30, length: 180))!, color: yellow)[0]
let expected = PDFText.cleaned(tp.selection(for: NSRange(location: 30, length: 180))!.string ?? "")
let got = PDFText.text(of: marked.annotation, on: tp)
check(got.contains(String(expected.dropFirst(3).dropLast(3))), "형광펜이 덮은 여러 줄 글자 뽑기 (\(got.count)자)")

// 단어 단위 맞춤: 단어 중간이면 넓히고, 문장부호(오타 "results.In")에서는 멈추고, 앞뒤 공백은 뺀다
func makeTextPDF(_ text: String, at url: URL) -> PDFDocument {
    makeTextPDF(NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: 14)!]), at: url)
}
func makeTextPDF(_ attr: NSAttributedString, at url: URL) -> PDFDocument {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
    ctx.beginPDFPage(nil)
    let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attr), CFRange(location: 0, length: 0),
                                         CGPath(rect: box.insetBy(dx: 72, dy: 72), transform: nil), nil)
    CTFrameDraw(frame, ctx)
    ctx.endPDFPage()
    ctx.closePDF()
    return PDFDocument(url: url)!
}
// 번역할 글의 수식: 자리표로 바꾸고 PDF에서 잘라 낼 자리를 찾는다. 원문에 "X2"가 있으면 자리표는 다른 글자(Q)로 한다.
check(["pθ(x0)", "x1,...,xT", "dx1:T,", "q(x0).", "T", "I):", "0,I", "∼", "β1"].allSatisfy(PDFMath.looksLikeMath)
      && !["a", "A", "the", "models", "[53]", "(1)", "ResNet50", "e.g.,", "Figure"].contains(where: PDFMath.looksLikeMath),
      "수식 낱말 알아보기")
let mathDoc = makeTextPDF("We define pθ(x0) := pθ(x0:T) dx1:T, where x1,...,xT are latents of the same dimensionality as the data x0 ∼ q(x0). The X2 model is not math.",
                          at: outDir.appendingPathComponent("math.pdf"))
let mathPage = mathDoc.page(at: 0)!
let mathSplit = PDFMath.split(mathPage.selection(for: mathPage.bounds(for: .cropBox))!)
check(mathSplit.marker == "Q"
      && mathSplit.text == "We define Q1, where Q2 are latents of the same dimensionality as the data Q3. The Q4 model is not math."
      && mathSplit.spans.map(\.text) == ["pθ(x0) := pθ(x0:T) dx1:T", "x1,...,xT", "x0 ∼ q(x0)", "X2"]
      && mathSplit.spans.allSatisfy { $0.rects.count == 1 && $0.rects[0].width > 10 && $0.rects[0].height > 10 },
      "수식을 자리표로 바꾸기: \(mathSplit.text)")
check(mathSplit.pieces(of: "Q 2는 Q1의 잠재 변수이고 Q9는 아니다")
      == [.math(1), .text("는 "), .math(0), .text("의 잠재 변수이고 Q9는 아니다")]
      && mathSplit.plain.hasPrefix("We define pθ(x0) := pθ(x0:T) dx1:T, where x1,...,xT are"),
      "번역문의 자리표를 수식으로 되돌리기")

// 페이지는 문서를 약하게 참조하므로 문서를 변수로 붙잡아 둔다.
let wordsDoc = makeTextPDF("The quick brown fox saw results.In this case don't stop. See (word). Also [f(x)] here. The users' data and ‘replay’ too. Named ‘t-SNE’ here.",
                          at: outDir.appendingPathComponent("words.pdf"))
let wp = wordsDoc.page(at: 0)!
let wtext = wp.string! as NSString
func snapped(_ fragment: String, offset: Int = 0, length: Int) -> String {
    let at = wtext.range(of: fragment).location + offset
    return Highlights.snappedToWords(wp.selection(for: NSRange(location: at, length: length))!).string ?? ""
}
check(snapped("quick", offset: 2, length: 7) == "quick brown", "단어 중간 → 단어 끝까지 (\(snapped("quick", offset: 2, length: 7)))")
check(snapped("results", offset: 2, length: 3) == "results", "오타 results.In → 마침표 앞에서 멈춤 (\(snapped("results", offset: 2, length: 3)))")
check(snapped(" quick ", length: 7) == "quick", "앞뒤 공백 빼기 (\(snapped(" quick ", length: 7)))")
check(snapped("don't", offset: 1, length: 2) == "don't", "아포스트로피는 단어 안 (\(snapped("don't", offset: 1, length: 2)))")
check(snapped("stop.", length: 5) == "stop.", "직접 포함한 문장부호는 유지 (\(snapped("stop.", length: 5)))")
check(snapped("(word)", length: 3) == "(word)", "여는 괄호를 잡으면 닫는 괄호까지 (\(snapped("(word)", length: 3)))")
check(snapped("(word)", offset: 2, length: 4) == "(word)", "닫는 괄호를 잡으면 여는 괄호까지 (\(snapped("(word)", offset: 2, length: 4)))")
check(snapped("(word)", offset: 1, length: 3) == "word", "괄호 없이 단어만 잡으면 괄호는 빼기 (\(snapped("(word)", offset: 1, length: 3)))")
check(snapped("[f(x)]", length: 4) == "[f(x)]", "중첩 괄호 (\(snapped("[f(x)]", length: 4)))")
check(snapped("users'", offset: 1, length: 2) == "users", "단어 뒤 아포스트로피는 넓히지 않음 (\(snapped("users'", offset: 1, length: 2)))")
check(snapped("‘replay’", offset: 2, length: 3) == "replay", "작은따옴표는 넓히지 않음 (\(snapped("‘replay’", offset: 2, length: 3)))")

// 더블클릭: 누른 글자가 속한 단어만
func clicked(_ fragment: String, offset: Int) -> String {
    Highlights.word(at: wtext.range(of: fragment).location + offset, on: wp)?.string ?? "nil"
}
check(clicked("‘t-SNE’", offset: 4) == "t-SNE", "더블클릭 ‘t-SNE’ → 따옴표 없이 하이픈 단어 (\(clicked("‘t-SNE’", offset: 4)))")
check(clicked("don't", offset: 1) == "don't", "더블클릭 don't (\(clicked("don't", offset: 1)))")
check(clicked("users'", offset: 2) == "users", "더블클릭 users' → 아포스트로피 빼기 (\(clicked("users'", offset: 2)))")
check(clicked("(word)", offset: 0) == "nil", "괄호를 더블클릭하면 단어 없음 (\(clicked("(word)", offset: 0)))")
func doubleClicked(_ fragment: String, offset: Int = 0, length: Int) -> String {
    let at = wtext.range(of: fragment).location + offset
    return Highlights.doubleClickedWord(wp.selection(for: NSRange(location: at, length: length))!)?.string ?? "nil"
}
check(doubleClicked("t-SNE’", offset: 1, length: 5) == "t-SNE", "PDFKit이 잡은 -SNE’ → t-SNE (\(doubleClicked("t-SNE’", offset: 1, length: 5)))")
check(doubleClicked("quick brown", length: 11) == "nil", "더블클릭한 채 여러 단어를 끌면 다시 고르지 않음 (\(doubleClicked("quick brown", length: 11)))")

// 인용 번호 위첨자: 본문보다 작은 글자가 바로 붙어 있다. "replay²¹⁻²³"
let body = NSFont(name: "Helvetica", size: 14)!, small = NSFont(name: "Helvetica", size: 9)!
let supText = NSMutableAttributedString(string: "termed experience replay", attributes: [.font: body])
supText.append(NSAttributedString(string: "21–23", attributes: [.font: small, kCTBaselineOffsetAttributeName as NSAttributedString.Key: 5]))
supText.append(NSAttributedString(string: " that uses word2vec, named ‘t-SNE’", attributes: [.font: body]))
supText.append(NSAttributedString(string: "25", attributes: [.font: small, kCTBaselineOffsetAttributeName as NSAttributedString.Key: 5]))
supText.append(NSAttributedString(string: " here.", attributes: [.font: body]))
let supDoc = makeTextPDF(supText, at: outDir.appendingPathComponent("superscript.pdf"))
let sp = supDoc.page(at: 0)!
let stext = sp.string! as NSString
func snappedSup(_ fragment: String, offset: Int = 0, length: Int) -> String {
    let at = stext.range(of: fragment).location + offset
    return Highlights.snappedToWords(sp.selection(for: NSRange(location: at, length: length))!).string ?? ""
}
check(snappedSup("experience", offset: 3, length: 12) == "experience replay", "위첨자 앞에서 멈춤 (\(snappedSup("experience", offset: 3, length: 12)))")
check(snappedSup("replay21", length: 8) == "replay21", "위첨자를 직접 잡으면 유지 (\(snappedSup("replay21", length: 8)))")
check(snappedSup("word2vec", length: 5) == "word2vec", "같은 크기 숫자는 단어 안 (\(snappedSup("word2vec", length: 5)))")
let replayAt = stext.range(of: "replay21").location
check(Highlights.word(at: replayAt + 2, on: sp)?.string == "replay", "더블클릭 replay²¹ → 위첨자 빼기 (\(Highlights.word(at: replayAt + 2, on: sp)?.string ?? "nil"))")
let tsneAt = stext.range(of: "t-SNE").location
check(Highlights.word(at: tsneAt + 3, on: sp)?.string == "t-SNE", "더블클릭 ‘t-SNE’²⁵ → 따옴표·위첨자 빼기 (\(Highlights.word(at: tsneAt + 3, on: sp)?.string ?? "nil"))")
check(snappedSup("t-SNE", offset: 2, length: 2) == "SNE", "드래그 SN → ‘t-SNE’²⁵의 따옴표 빼기 (\(snappedSup("t-SNE", offset: 2, length: 2)))")

// 문서 안 링크: hyperref처럼 이름 붙인 목적지로 이어진 링크와 GoTo 동작 링크만 잡고, 웹 주소 링크는 뺀다.
let refs = (1...12).map { "[\($0)] Author \($0). A paper title that is long enough to wrap onto a second line. In Proc. Conf." }
    .joined(separator: "\n")
let linkURL = outDir.appendingPathComponent("links.pdf")
do {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(linkURL as CFURL, mediaBox: &box, nil)!
    ctx.beginPDFPage(nil)
    let attr = NSAttributedString(string: refs, attributes: [.font: NSFont(name: "Helvetica", size: 9)!])
    let setter = CTFramesetterCreateWithAttributedString(attr)
    // 두 단: 왼쪽 단에 다 못 넣은 글자는 오른쪽 단으로 이어진다.
    let leftFrame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0),
                                             CGPath(rect: CGRect(x: 54, y: 540, width: 240, height: 200), transform: nil), nil)
    CTFrameDraw(leftFrame, ctx)
    let rest = CTFrameGetVisibleStringRange(leftFrame)
    CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: rest.length, length: 0),
                                         CGPath(rect: CGRect(x: 318, y: 540, width: 240, height: 200), transform: nil), nil), ctx)
    ctx.addDestination("cite.2" as CFString, at: CGPoint(x: 54, y: 718))
    ctx.endPDFPage()
    ctx.beginPDFPage(nil)
    ctx.setDestination("cite.2" as CFString, for: CGRect(x: 10, y: 10, width: 20, height: 10))
    ctx.setURL(URL(string: "https://example.com")! as CFURL, for: CGRect(x: 70, y: 10, width: 20, height: 10))
    ctx.endPDFPage()
    ctx.closePDF()
}
let linkDoc = PDFDocument(url: linkURL)!
let lp = linkDoc.page(at: 0)!, lp2 = linkDoc.page(at: 1)!
let ltext = lp.string! as NSString
let links = lp2.annotations.filter { $0.type == "Link" }.sorted { $0.bounds.minX < $1.bounds.minX }
check(links.map { PDFLinks.destination(of: $0) != nil } == [true, false],
      "이름 붙인 목적지 링크만 문서 안 링크, 웹 주소는 아님 (\(links.map { PDFLinks.destination(of: $0) != nil }))")
check(links.first.flatMap(PDFLinks.destination(of:))?.page === lp, "링크가 1쪽을 가리킴")
let viaAction = PDFAnnotation(bounds: CGRect(x: 40, y: 10, width: 20, height: 10), forType: .link, withProperties: nil)
viaAction.action = PDFActionGoTo(destination: PDFDestination(page: lp, at: CGPoint(x: 54, y: 700)))
check(PDFLinks.destination(of: viaAction)?.page === lp, "GoTo 동작만 있는 링크도 문서 안 링크")
/// 그 글자가 있는 줄 위쪽(참고문헌 링크의 목적지 자리).
func destination(atStartOf fragment: String) -> PDFDestination {
    let bounds = lp.selection(for: ltext.range(of: fragment))!.bounds(for: lp)
    return PDFDestination(page: lp, at: CGPoint(x: bounds.minX, y: bounds.maxY + 2))
}

// 미리보기 영역: 두 단이면 그 단 너비로, 한 단이면 본문 너비로.
let rightStart = (1...12).map { "[\($0)]" }.first { lp.selection(for: ltext.range(of: $0))?.bounds(for: lp).minX ?? 0 > 300 }!
func top(of fragment: String) -> CGPoint {
    let bounds = lp.selection(for: ltext.range(of: fragment))!.bounds(for: lp)
    return CGPoint(x: bounds.minX, y: bounds.maxY + 1)
}
let leftRect = PDFLinks.previewRect(on: lp, at: top(of: "[2]"))
check(leftRect.minX < 54 && abs(leftRect.maxX - 308) < 1 && leftRect.height == 80, "두 단 왼쪽 단 미리보기 (\(leftRect))")
let rightRect = PDFLinks.previewRect(on: lp, at: top(of: rightStart))
check(rightRect.minX > 300 && rightRect.maxX == 612, "두 단 오른쪽 단 미리보기 \(rightStart) (\(rightRect))")
let singleRect = PDFLinks.previewRect(on: wp, at: CGPoint(x: 72, y: 722))
check(singleRect.minX == 66 && singleRect.maxX == 546, "한 단 미리보기는 본문 너비 (\(singleRect))")
let unspecified = CGFloat(kPDFDestinationUnspecifiedValue)
check(PDFLinks.point(of: PDFDestination(page: lp, at: CGPoint(x: unspecified, y: unspecified))) == CGPoint(x: 0, y: 792),
      "좌표를 정하지 않은 목적지는 쪽 왼쪽 위")

// 인용 미리보기: 목적지 좌표가 엉뚱해도(단 끝·쪽 머리) 번호로 항목을 찾고, 그림·식 번호 링크는 미리보지 않는다.
let citeDoc = makeTextPDF((1...14).map { "[\($0)] Author\($0) Name. A paper title, 20\(10 + $0)." }.joined(separator: "\n")
                          + "\nSmith, J. and Lee, K. A study of things, 2020."
                          + "\nSee Figure 3, (5), Jones 2021, Smith et al. 2020 and [7].",
                          at: outDir.appendingPathComponent("cites.pdf"))
let cp = citeDoc.page(at: 0)!, ctext = cp.string! as NSString
func link(over fragment: String, offset: Int = 0, length: Int? = nil, to point: CGPoint) -> PDFAnnotation {
    let r = ctext.range(of: fragment)
    let range = NSRange(location: r.location + offset, length: length ?? r.length - offset)
    let a = PDFAnnotation(bounds: cp.selection(for: range)!.bounds(for: cp), forType: .link, withProperties: nil)
    a.destination = PDFDestination(page: cp, at: point)
    return a
}
func previewHead(_ a: PDFAnnotation, on linkPage: PDFPage? = nil) -> String {
    guard let first = PDFLinks.citationPreview(for: a, on: linkPage ?? cp)?.first else { return "nil" }
    let (page, rect) = (first.page, first.rect)
    return page.selection(for: CGRect(x: rect.minX, y: rect.maxY - 18, width: rect.width, height: 18))?.string?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "?"
}
let pageTop = CGPoint(x: 72, y: 792), pageBottom = CGPoint(x: 72, y: 60)
check(previewHead(link(over: "[7].", offset: 1, length: 1, to: pageTop)).hasPrefix("[7]"),
      "쪽 머리에 찍힌 목적지도 [7] 항목을 찾음 (\(previewHead(link(over: "[7].", offset: 1, length: 1, to: pageTop))))")
check(previewHead(link(over: "[7].", offset: 1, length: 1, to: pageBottom)).hasPrefix("[7]"), "단 끝에 찍힌 목적지도 [7] 항목을 찾음")
let shownSeven = PDFLinks.citationPreview(for: link(over: "[7].", offset: 1, length: 1, to: pageTop), on: cp)?.first
    .flatMap { $0.page.selection(for: $0.rect)?.string } ?? ""
check(shownSeven.hasPrefix("[7]") && !shownSeven.contains("[6]") && !shownSeven.contains("[8]"),
      "미리보기는 그 항목만 담는다 (\(shownSeven.debugDescription))")
check(previewHead(link(over: "Figure 3", offset: 7, length: 1, to: top(of: "[3]"))) == "nil", "Figure 3의 번호 링크는 미리보지 않음")
check(previewHead(link(over: "(5)", offset: 1, length: 1, to: pageTop)) == "nil", "식 번호 (5) 링크는 미리보지 않음")
check(previewHead(link(over: "Smith et al. 2020", to: pageTop)).hasPrefix("Smith, J."),
      "저자-연도 인용은 저자 성으로 항목을 찾음 (\(previewHead(link(over: "Smith et al. 2020", to: pageTop))))")
check(previewHead(link(over: "2020 and", length: 4, to: pageTop)).hasPrefix("Smith, J."), "연도에만 걸린 링크는 앞 낱말의 저자로 찾음")
check(previewHead(link(over: "Jones 2021", to: pageTop)) == "nil", "참고문헌에 없는 저자는 미리보지 않음")
// 이름이 앞에 오는 형식에서 저자가 많아 연도가 미리보기 아래에 있고, 인용 링크는 괄호까지 들거나 줄을 넘어 둘로 나뉜다.
let helvetica: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Helvetica", size: 14)!]
let hanging = NSMutableParagraphStyle()
hanging.headIndent = 12
let authorText = NSMutableAttributedString(
    string: "Ann Park, " + (1...40).map { "Bo Kim\($0)" }.joined(separator: ", ") + ". A paper with many authors, 2019.\n",
    attributes: helvetica.merging([.paragraphStyle: hanging]) { $1 })
authorText.append(NSAttributedString(string: "As shown (Park et al., 2019) here. Wrapped Park et al.,\n2019 ends.", attributes: helvetica))
let authorDoc = makeTextPDF(authorText, at: outDir.appendingPathComponent("authors.pdf"))
let ap = authorDoc.page(at: 0)!, atext = ap.string! as NSString
func authorLink(_ fragment: String, offset: Int = 0, length: Int? = nil) -> PDFAnnotation {
    let r = atext.range(of: fragment)
    let range = NSRange(location: r.location + offset, length: length ?? r.length - offset)
    let a = PDFAnnotation(bounds: ap.selection(for: range)!.bounds(for: ap), forType: .link, withProperties: nil)
    a.destination = PDFDestination(page: ap, at: pageTop)
    ap.addAnnotation(a)
    return a
}
check(previewHead(authorLink("(Park et al., 2019)"), on: ap).hasPrefix("Ann Park"),
      "괄호까지 링크에 든 인용, 연도가 미리보기 아래에 있는 긴 항목 (\(previewHead(authorLink("(Park et al., 2019)"), on: ap)))")
_ = authorLink("Park et al.,\n", length: 12)
let wrappedYear = authorLink("\n2019 ends", offset: 1, length: 4)
check(previewHead(wrappedYear, on: ap).hasPrefix("Ann Park"), "줄을 넘어 나뉜 인용의 연도 쪽 링크도 윗줄 저자로 찾음 (\(previewHead(wrappedYear, on: ap)))")
let shownLong = PDFLinks.citationPreview(for: wrappedYear, on: ap)?.first.flatMap { $0.page.selection(for: $0.rect)?.string } ?? ""
check(shownLong.hasSuffix("many authors, 2019.") && !shownLong.contains("As shown"),
      "긴 항목은 끝(연도)까지 늘려 보여 주고 아래 본문은 담지 않는다 (…\(String(shownLong.suffix(40)).debugDescription))")

// 두 단 참고문헌: 왼쪽 단 끝에서 끊긴 항목은 오른쪽 단 맨 위의 이어지는 부분까지 붙여 보여 준다.
// 번호는 오른쪽에 맞춰 찍어서 "[9]"가 "[10]"보다 안쪽에서 시작하고, 본문과 따로 그린다(ACM처럼).
let spillURL = outDir.appendingPathComponent("spill.pdf")
let spillFont = NSFont(name: "Helvetica", size: 9)!
let entryTexts = (1...14).map { "Author\($0) Name, Other Person, and Third Writer. A fairly long paper title number \($0) about many things. In Proceedings of a Conference, 20\(10 + $0)." }
var spillTop: [CGPoint] = []
var splitEntry = 0
do {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(spillURL as CFURL, mediaBox: &box, nil)!
    ctx.beginPDFPage(nil)
    let hanging = NSMutableParagraphStyle()
    hanging.headIndent = 0
    let body = NSAttributedString(string: entryTexts.joined(separator: "\n"), attributes: [.font: spillFont, .paragraphStyle: hanging])
    let setter = CTFramesetterCreateWithAttributedString(body)
    // 번호 자리(18pt)를 비우고 본문을 그린 뒤, 각 항목 첫 줄 왼쪽에 번호를 따로 찍는다.
    var leftHeight: CGFloat = 200, left: CTFrame
    repeat {   // 항목 중간에서 끊기도록 왼쪽 단 높이를 고른다
        left = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0),
                                        CGPath(rect: CGRect(x: 72, y: 720 - leftHeight, width: 222, height: leftHeight), transform: nil), nil)
        let cut = CTFrameGetVisibleStringRange(left).length
        let starts = entryTexts.indices.map { entryTexts[..<$0].reduce(0) { $0 + ($1 as NSString).length + 1 } }
        splitEntry = starts.lastIndex { $0 < cut } ?? 0
        if !starts.contains(cut) && cut - starts[splitEntry] > 30 { break }
        leftHeight += 3
    } while leftHeight < 400
    let rest = CTFrameGetVisibleStringRange(left).length
    let right = CTFramesetterCreateFrame(setter, CFRange(location: rest, length: 0),
                                         CGPath(rect: CGRect(x: 336, y: 72, width: 222, height: 648), transform: nil), nil)
    for frame in [left, right] {
        CTFrameDraw(frame, ctx)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let frameX: CGFloat = frame === left ? 72 : 336, frameY: CGFloat = frame === left ? 720 - leftHeight : 72
        for (line, origin) in zip(lines, origins) {
            let start = CTLineGetStringRange(line).location
            guard let n = entryTexts.indices.first(where: { entryTexts[..<$0].reduce(0) { $0 + ($1 as NSString).length + 1 } == start }) else { continue }
            let label = NSAttributedString(string: "[\(n + 1)]", attributes: [.font: spillFont])
            let labelLine = CTLineCreateWithAttributedString(label)
            let width = CTLineGetTypographicBounds(labelLine, nil, nil, nil)
            ctx.textPosition = CGPoint(x: frameX - 4 - width, y: frameY + origin.y)   // 오른쪽 맞춤
            CTLineDraw(labelLine, ctx)
            spillTop.append(CGPoint(x: frameX - 18, y: frameY + origin.y + 10))
        }
    }
    ctx.textPosition = CGPoint(x: 72, y: 750)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "See \(splitEntry + 1) and 9 here.", attributes: [.font: spillFont])), ctx)
    ctx.endPDFPage()
    ctx.closePDF()
}
let spillDoc = PDFDocument(url: spillURL)!
let spillPage = spillDoc.page(at: 0)!
/// 쪽 위 "See n and 9 here."(n은 끊긴 항목 번호)의 번호에 건 링크.
func spillCite(_ number: Int, to entry: Int) -> PDFAnnotation {
    let sentence = "See \(splitEntry + 1) and 9"
    let start = (spillPage.string! as NSString).range(of: sentence).location
    let range = number == 9 ? NSRange(location: start + sentence.count - 1, length: 1) : NSRange(location: start + 4, length: "\(number)".count)
    let a = PDFAnnotation(bounds: spillPage.selection(for: range)!.bounds(for: spillPage), forType: .link, withProperties: nil)
    a.destination = PDFDestination(page: spillPage, at: spillTop[entry])
    return a
}
let spillLink = spillCite(splitEntry + 1, to: splitEntry)
let spillRegions = PDFLinks.citationPreview(for: spillLink, on: spillPage) ?? []
let spillShown = spillRegions.map { $0.page.selection(for: $0.rect)?.string ?? "" }
check(spillRegions.count == 2 && spillShown[0].hasPrefix("[\(splitEntry + 1)]") && spillShown[1].hasSuffix("20\(11 + splitEntry).")
      && !spillShown.joined().contains("[\(splitEntry + 2)]"),
      "단 끝에서 끊긴 [\(splitEntry + 1)] 항목은 오른쪽 단 이어지는 부분까지, 다음 항목 없이 (\(spillShown.map { String($0.suffix(30)) }))")
let nineLink = spillCite(9, to: 8)
let nineShown = (PDFLinks.citationPreview(for: nineLink, on: spillPage) ?? []).map { $0.page.selection(for: $0.rect)?.string ?? "" }.joined()
check(nineShown.hasPrefix("[9]") && nineShown.contains("2019.") && !nineShown.contains("[10]"),
      "오른쪽 맞춤 번호: [9] 항목은 왼쪽으로 삐져나온 [10]에서 끝난다 (…\(String(nineShown.suffix(30)).debugDescription))")

// 저자가 너무 많아 한도를 넘는 항목은 앞 몇 줄과 끝(제목·연도)만 보여 주고 가운데는 건너뛴다.
let manyText = NSMutableAttributedString(
    string: "Ann Park, " + (1...260).map { "Bo Kim\($0)" }.joined(separator: ", ") + ". A paper with very many authors. Big Conference, 2018.\n",
    attributes: [.font: NSFont(name: "Helvetica", size: 10)!, .paragraphStyle: hanging])
manyText.append(NSAttributedString(string: "As shown by Park et al. (2018) here.", attributes: [.font: NSFont(name: "Helvetica", size: 10)!]))
let manyDoc = makeTextPDF(manyText, at: outDir.appendingPathComponent("many.pdf"))
let manyPage = manyDoc.page(at: 0)!
let manyLink = PDFAnnotation(bounds: manyPage.selection(for: (manyPage.string! as NSString).range(of: "Park et al."))!.bounds(for: manyPage), forType: .link, withProperties: nil)
manyLink.destination = PDFDestination(page: manyPage, at: pageTop)
manyPage.addAnnotation(manyLink)
let manyRegions = PDFLinks.citationPreview(for: manyLink, on: manyPage) ?? []
let manyShown = manyRegions.map { $0.page.selection(for: $0.rect)?.string ?? "" }
check(manyRegions.count == 2 && manyRegions[1].omittedBefore && manyShown[0].hasPrefix("Ann Park")
      && manyShown[1].hasSuffix("Big Conference, 2018.") && !manyShown.joined().contains("As shown")
      && manyRegions.map(\.rect.height).reduce(0, +) < 120,
      "저자가 너무 많은 항목은 앞뒤만, 가운데 생략 (\(manyRegions.map { Int($0.rect.height) }) …\(String(manyShown.last?.suffix(30) ?? "").debugDescription))")
check(PDFLinks.citationNumber("[12]") == 12 && PDFLinks.citationNumber("12,") == 12 && PDFLinks.citationNumber("2017") == nil
      && PDFLinks.citationNumber("Fig. 3") == nil, "번호 인용 번호 읽기")
check(PDFLinks.startsEntry("[3] Author", number: 3) && PDFLinks.startsEntry("3. Author", number: 3)
      && PDFLinks.startsEntry("3 Author", number: 3) && !PDFLinks.startsEntry("30. Author", number: 3)
      && !PDFLinks.startsEntry("3 of the", number: 3), "번호 항목 첫 줄 알아보기")

// 목차: 지금 읽는 위치를 지난 마지막 항목. 두 단이라 같은 쪽 안에서 목차 순서와 높이 순서가 어긋날 수 있다.
let sections = [PDFContents.Position(page: 0, y: 700), .init(page: 2, y: 600), .init(page: 2, y: 300), .init(page: 2, y: 700), .init(page: 4, y: 500)]
check(PDFContents.current(in: sections, at: .init(page: 0, y: 750)) == nil, "첫 절 위면 고른 항목 없음")
check(PDFContents.current(in: sections, at: .init(page: 1, y: 100)) == 0, "다음 절 전까지는 앞 절")
check(PDFContents.current(in: sections, at: .init(page: 2, y: 400)) == 3, "같은 쪽에서 위치를 지난 목차 순서의 마지막 항목")
check(PDFContents.current(in: sections, at: .init(page: 3, y: 0)) == 3, "쪽을 넘기면 그 쪽의 마지막 절")
check(PDFContents.current(in: sections, at: .init(page: 9, y: 0)) == 4, "끝 절")
let item = PDFOutline()
item.action = PDFActionGoTo(destination: PDFDestination(page: lp, at: CGPoint(x: 0, y: 500)))
check(PDFLinks.destination(of: item)?.page === lp, "GoTo 동작만 있는 목차 항목도 목적지가 있다")
check(PDFLinks.destination(of: PDFOutline()) == nil, "목적지 없는 목차 항목")

// 업데이트: 버전 비교, 릴리스 JSON, 내려받은 zip 검증과 앱 교체
check(Updates.isNewer("0.10.0", than: "0.9.1") && Updates.isNewer("v0.5.1", than: "0.5.0")
      && Updates.isNewer("1.0", than: "0.9.9") && !Updates.isNewer("0.5.0", than: "0.5.0")
      && !Updates.isNewer("0.5", than: "0.5.0") && !Updates.isNewer("0.4.9", than: "0.5.0"), "버전 비교")

let updateDir = outDir.appendingPathComponent("update")
try? FileManager.default.removeItem(at: updateDir)
try FileManager.default.createDirectory(at: updateDir, withIntermediateDirectories: true)
/// Info.plist만 든 가짜 PaperMark.app을 만들어 release.sh처럼 ditto로 묶는다.
func makeAppZip(version: String, bundleID: String = "com.inextro.papermark", name: String, appName: String = "PaperMark") -> URL {
    let folder = updateDir.appendingPathComponent(name)
    let app = folder.appendingPathComponent("\(appName).app")
    try! FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    (["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": version] as NSDictionary)
        .write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
    let zip = updateDir.appendingPathComponent("\(name).zip")
    let ditto = Process()
    ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    ditto.arguments = ["-c", "-k", "--keepParent", app.path, zip.path]
    try! ditto.run()
    ditto.waitUntilExit()
    return zip
}
func sha256(_ url: URL) -> String {
    "sha256:" + SHA256.hash(data: try! Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
}
let goodZip = makeAppZip(version: "9.9.9", name: "good")
let libraryZip = makeAppZip(version: "9.9.9", bundleID: "com.inextro.paperlibrary", name: "library", appName: "PaperLibrary")
let releaseJSON = """
{"tag_name": "v9.9.9", "html_url": "https://github.com/inextro/quillo/releases/tag/v9.9.9",
 "body": "- New: something\\n\\n---\\nDownload `PaperMark-9.9.9.zip`, unzip, and move it.",
 "assets": [{"name": "PaperMark-9.9.9.zip", "browser_download_url": "\(goodZip.absoluteString)", "digest": "\(sha256(goodZip))"},
            {"name": "PaperLibrary-9.9.9.zip", "browser_download_url": "\(libraryZip.absoluteString)", "digest": "\(sha256(libraryZip))"}]}
"""
let releaseFile = updateDir.appendingPathComponent("latest.json")
try releaseJSON.write(to: releaseFile, atomically: true, encoding: .utf8)
let semaphore = DispatchSemaphore(value: 0)
var fetched: Updates.Release?
Task { fetched = try? await Updates.latestRelease(from: releaseFile); semaphore.signal() }
semaphore.wait()
check(fetched?.version == "9.9.9" && fetched?.zip?.url == goodZip, "릴리스 JSON에서 버전과 zip 찾기 (\(fetched?.version ?? "nil"))")
check(fetched?.zip(for: "PaperLibrary")?.url == libraryZip && fetched?.zip(for: "PaperLibrary")?.digest == sha256(libraryZip),
      "같은 릴리스에서 PaperLibrary zip 찾기")
let unpackedLibrary = try? Updates.unpack(zip: libraryZip, digest: sha256(libraryZip), bundleID: "com.inextro.paperlibrary",
                                          version: "9.9.9", appName: "PaperLibrary")
check(unpackedLibrary?.lastPathComponent == "PaperLibrary.app", "PaperLibrary zip을 풀어 앱 찾기")

// PaperLibrary → Quillo: 옛 앱의 업데이트는 PaperLibrary.app 자리에 새 앱을 넣는다. 새 앱은 켤 때 Quillo.app으로 옮긴다.
let renameApps = updateDir.appendingPathComponent("Rename")
try? FileManager.default.removeItem(at: renameApps)
try FileManager.default.createDirectory(at: renameApps.appendingPathComponent("PaperLibrary.app/Contents"), withIntermediateDirectories: true)
let renamed = Updates.rename(renameApps.appendingPathComponent("PaperLibrary.app"), from: "PaperLibrary", to: "Quillo")
check(renamed?.lastPathComponent == "Quillo.app" && FileManager.default.fileExists(atPath: renameApps.appendingPathComponent("Quillo.app/Contents").path)
      && !FileManager.default.fileExists(atPath: renameApps.appendingPathComponent("PaperLibrary.app").path), "PaperLibrary.app을 Quillo.app으로 옮기기")
check(Updates.rename(renameApps.appendingPathComponent("Quillo.app"), from: "PaperLibrary", to: "Quillo") == nil, "이미 Quillo.app이면 그대로")
try FileManager.default.createDirectory(at: renameApps.appendingPathComponent("PaperLibrary.app/Contents"), withIntermediateDirectories: true)
check(Updates.rename(renameApps.appendingPathComponent("PaperLibrary.app"), from: "PaperLibrary", to: "Quillo") == nil
      && FileManager.default.fileExists(atPath: renameApps.appendingPathComponent("PaperLibrary.app").path), "Quillo.app이 이미 있으면 옮기지 않기")
check(Updates.rename(renameApps.appendingPathComponent("PaperLibrary copy.app"), from: "PaperLibrary", to: "Quillo") == nil, "다른 이름의 앱은 그대로")
check(fetched?.changes == "- New: something", "패치 노트에서 설치 안내 빼기 (\(fetched?.changes ?? "nil"))")

let unpacked = try? Updates.unpack(zip: goodZip, digest: sha256(goodZip), bundleID: "com.inextro.papermark", version: "9.9.9")
check(unpacked?.lastPathComponent == "PaperMark.app", "zip을 풀어 앱 찾기")
func unpackError(_ zip: URL, digest: String?, version: String = "9.9.9") -> Updates.UpdateError? {
    do { _ = try Updates.unpack(zip: zip, digest: digest, bundleID: "com.inextro.papermark", version: version); return nil }
    catch { return error as? Updates.UpdateError }
}
check(unpackError(goodZip, digest: "sha256:" + String(repeating: "0", count: 64)) == .checksumMismatch, "체크섬이 다르면 거부")
check(unpackError(goodZip, digest: nil, version: "9.9.8") == .notTheApp("version"), "버전이 다르면 거부")
check(unpackError(makeAppZip(version: "9.9.9", bundleID: "com.example.other", name: "other"), digest: nil) == .notTheApp("bundle ID"),
      "번들 ID가 다르면 거부")

let installedApp = updateDir.appendingPathComponent("Installed/PaperMark.app")
try FileManager.default.createDirectory(at: installedApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
(["CFBundleShortVersionString": "0.5.0"] as NSDictionary).write(to: installedApp.appendingPathComponent("Contents/Info.plist"), atomically: true)
if let unpacked { try? Updates.replace(installedApp, with: unpacked) }
let replacedVersion = NSDictionary(contentsOf: installedApp.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
check(replacedVersion == "9.9.9", "설치된 앱을 새 앱으로 교체 (\(replacedVersion ?? "nil"))")

// 라이브러리: 스키마, Zotero 가져오기(합성 DB와 실제 DB), 다시 가져오기, 백업
let libDir = outDir.appendingPathComponent("library")
try? FileManager.default.removeItem(at: libDir)
try FileManager.default.createDirectory(at: libDir, withIntermediateDirectories: true)

let libURL = libDir.appendingPathComponent("library.sqlite")
check((try? Library(url: libURL))?.version == Library.schemaVersion, "빈 DB에 스키마 만들기")
check((try? Library(url: libURL))?.version == Library.schemaVersion, "다시 열어도 같은 스키마")

check(ZoteroImport.parseDate("2023-10-31 2023-10-31") == ("2023-10-31", 2023)
      && ZoteroImport.parseDate("1994-12-00 1994-12") == ("1994-12", 1994)
      && ZoteroImport.parseDate("0000-00-00 Spring") == ("Spring", nil)
      && ZoteroImport.parseDate(nil) == (nil, nil), "Zotero 날짜 읽기")
check(ZoteroImport.arxivID(archiveID: "arXiv:2310.20453", extra: nil, url: nil) == "2310.20453"
      && ZoteroImport.arxivID(archiveID: nil, extra: "TLDR: x\narXiv:2303.14524 [cs]", url: nil) == "2303.14524"
      && ZoteroImport.arxivID(archiveID: nil, extra: nil, url: "https://arxiv.org/abs/2509.20234v2") == "2509.20234v2"
      && ZoteroImport.arxivID(archiveID: nil, extra: "PMID: 1", url: "https://doi.org/10.1/x") == nil, "arXiv ID 찾기")
check(ZoteroImport.prefValue("extensions.zotero.baseAttachmentPath",
                             in: #"user_pref("extensions.zotero.baseAttachmentPath", "/Users/a/My Drive/zotero");"#)
      == "/Users/a/My Drive/zotero", "prefs.js에서 첨부 base 폴더 읽기")

/// Zotero 스키마에서 가져오기가 읽는 테이블만 가진 작은 DB.
let zURL = libDir.appendingPathComponent("zotero.sqlite")
let zdb = try SQLiteDatabase(path: zURL.path)
try zdb.execute("""
    CREATE TABLE libraries (libraryID INTEGER PRIMARY KEY, type TEXT);
    CREATE TABLE itemTypes (itemTypeID INTEGER PRIMARY KEY, typeName TEXT);
    CREATE TABLE items (itemID INTEGER PRIMARY KEY, itemTypeID INT, dateAdded TEXT, dateModified TEXT, libraryID INT, key TEXT);
    CREATE TABLE fields (fieldID INTEGER PRIMARY KEY, fieldName TEXT);
    CREATE TABLE itemDataValues (valueID INTEGER PRIMARY KEY, value UNIQUE);
    CREATE TABLE itemData (itemID INT, fieldID INT, valueID INT);
    CREATE TABLE creators (creatorID INTEGER PRIMARY KEY, firstName TEXT, lastName TEXT, fieldMode INT);
    CREATE TABLE creatorTypes (creatorTypeID INTEGER PRIMARY KEY, creatorType TEXT);
    CREATE TABLE itemCreators (itemID INT, creatorID INT, creatorTypeID INT, orderIndex INT);
    CREATE TABLE itemAttachments (itemID INTEGER PRIMARY KEY, parentItemID INT, linkMode INT, contentType TEXT, path TEXT);
    CREATE TABLE itemNotes (itemID INTEGER PRIMARY KEY, parentItemID INT, note TEXT, title TEXT);
    CREATE TABLE collections (collectionID INTEGER PRIMARY KEY, collectionName TEXT, parentCollectionID INT, libraryID INT, key TEXT);
    CREATE TABLE collectionItems (collectionID INT, itemID INT, orderIndex INT);
    CREATE TABLE tags (tagID INTEGER PRIMARY KEY, name TEXT);
    CREATE TABLE itemTags (itemID INT, tagID INT, type INT);
    CREATE TABLE deletedItems (itemID INTEGER PRIMARY KEY);
    CREATE TABLE deletedCollections (collectionID INTEGER PRIMARY KEY);
    INSERT INTO libraries VALUES (1, 'user');
    INSERT INTO itemTypes VALUES (3, 'attachment'), (11, 'conferencePaper'), (22, 'journalArticle'), (28, 'note'), (31, 'preprint'), (5, 'thesis');
    INSERT INTO creatorTypes VALUES (1, 'author'), (2, 'editor');
    INSERT INTO fields VALUES (1, 'title'), (2, 'date'), (3, 'DOI'), (4, 'citationKey'), (5, 'proceedingsTitle'), (6, 'extra'), (7, 'pages'), (8, 'publicationTitle');
    INSERT INTO items VALUES
      (1, 11, '2026-02-09 05:30:49', '2026-03-02 05:30:30', 1, 'AAAA0001'),
      (2, 22, '2026-02-10 00:00:00', '2026-02-10 00:00:00', 1, 'AAAA0002'),
      (3, 31, '2026-02-11 00:00:00', '2026-02-11 00:00:00', 1, 'AAAA0003'),
      (4, 5,  '2026-02-12 00:00:00', '2026-02-12 00:00:00', 1, 'AAAA0004'),
      (10, 3, '2026-02-09 05:30:49', '2026-02-09 05:30:49', 1, 'ATT00010'),
      (11, 3, '2026-02-09 05:30:49', '2026-02-09 05:30:49', 1, 'ATT00011'),
      (12, 28, '2026-02-09 05:30:49', '2026-02-09 05:30:49', 1, 'NOTE0012'),
      (13, 3, '2026-02-09 05:30:49', '2026-02-09 05:30:49', 1, 'ATT00013');
    INSERT INTO itemDataValues VALUES (1, 'A ConvNet for the 2020s'), (2, '2022-06-00 2022-06'), (3, '10.1109/CVPR52688.2022.01167'),
      (4, 'liu2022convnet'), (5, 'Proceedings of CVPR'), (6, 'TALLRec'), (7, '2023 2023'), (8, 'bao2023tallrec'),
      (9, 'A Preprint'), (10, 'arXiv:2310.20453 [cs]'), (11, '11976-11986'), (12, 'A Thesis'), (13, 'RecSys Journal');
    INSERT INTO itemData VALUES (1,1,1), (1,2,2), (1,3,3), (1,4,4), (1,5,5), (1,7,11),
      (2,1,6), (2,2,7), (2,4,8), (2,8,13), (3,1,9), (3,6,10), (4,1,12);
    INSERT INTO creators VALUES (1, 'Zhuang', 'Liu', 0), (2, 'Hanzi', 'Mao', 0), (3, 'Keqin', 'Bao', 0), (4, '', 'OpenAI', 1), (5, 'Ed', 'Itor', 0);
    INSERT INTO itemCreators VALUES (1,2,1,1), (1,1,1,0), (1,5,2,2), (2,3,1,0), (3,4,1,0);
    INSERT INTO itemAttachments VALUES (10, 1, 2, 'application/pdf', 'attachments:archive/ConvNet.pdf'),
      (11, 3, 1, 'application/pdf', 'storage:preprint.pdf'), (13, 2, 2, 'application/pdf', '/elsewhere/TALLRec.pdf');
    INSERT INTO itemNotes VALUES (12, 1, '<p>Accepted at CVPR</p>', 'Accepted');
    INSERT INTO collections VALUES (1, 'Vision', NULL, 1, 'COLL0001'), (2, 'CNN', 1, 1, 'COLL0002'), (3, 'RecSys', NULL, 1, 'COLL0003');
    INSERT INTO collectionItems VALUES (2, 1, 0), (3, 2, 0);
    INSERT INTO tags VALUES (1, 'to-read'), (2, 'unused');
    INSERT INTO itemTags VALUES (1, 1, 0), (3, 1, 0);
    """)
let zBase = URL(fileURLWithPath: "/Drive/zotero", isDirectory: true)
let library = try Library(url: libURL)
let firstImport = try ZoteroImport.run(zotero: zURL, attachmentBase: zBase, libraryFolder: zBase, into: library)
check(firstImport.items == 4 && firstImport.attachments == 2 && firstImport.skippedAttachments == 1 && firstImport.collections == 3
      && firstImport.tags == 1 && firstImport.notes == 1, "합성 Zotero DB 가져오기 (\(firstImport))")
let imported = try library.items()
let convnet = imported.first { $0.citationKey == "liu2022convnet" }
check(convnet?.title == "A ConvNet for the 2020s" && convnet?.year == 2022 && convnet?.date == "2022-06"
      && convnet?.venue == "Proceedings of CVPR" && convnet?.doi == "10.1109/CVPR52688.2022.01167"
      && convnet?.fields["pages"] == "11976-11986" && convnet?.addedAt == "2026-02-09T05:30:49Z",
      "서지 필드 매핑")
check(convnet?.creators.map(\.family) == ["Liu", "Mao", "Itor"] && convnet?.creators.last?.role == "editor"
      && convnet?.authorSummary == "Liu & Mao", "저자 순서와 역할 (\(convnet?.authorSummary ?? "nil"))")
check(convnet?.attachments == ["archive/ConvNet.pdf"]
      && imported.first { $0.title == "TALLRec" }?.attachments == ["/elsewhere/TALLRec.pdf"],
      "PDF 경로는 라이브러리 폴더 기준 상대 경로, 밖이면 절대 경로")
let preprint = imported.first { $0.title == "A Preprint" }
check(preprint?.arxivID == "2310.20453" && preprint?.authorSummary == "OpenAI" && preprint?.attachments == []
      && preprint?.tags == ["to-read"], "preprint: arXiv ID, 기관 저자, storage 첨부 건너뛰기")
check(imported.first { $0.title == "A Thesis" }?.type == "other", "모르는 유형은 other")
let collections = try library.collections()
let vision = collections.first { $0.name == "Vision" }, cnn = collections.first { $0.name == "CNN" }
check(cnn?.parentID == vision?.id && vision?.parentID == nil && convnet.map { LibraryFilter.collection(cnn!.id).includes($0) } == true
      && convnet.map { LibraryFilter.collection(vision!.id).includes($0) } == false, "하위 컬렉션과 소속")
check(imported.filter { LibraryFilter.unfiled.includes($0) }.map(\.title).sorted() == ["A Preprint", "A Thesis"], "Unfiled")
check(convnet?.matches("convnet liu") == true && convnet?.matches("cvpr 2020s") == true
      && convnet?.matches("tallrec") == false, "검색어 낱말이 모두 맞아야 한다")
let foundByPath = try library.itemID(forPDF: zBase.appendingPathComponent("archive/ConvNet.pdf"), in: zBase)
check(foundByPath == convnet?.id,
      "PDF 경로로 항목 찾기")

// 다시 가져오기: 같은 결과, key 유지, Zotero에서 지우거나 바꾼 것 반영
let again = try ZoteroImport.run(zotero: zURL, attachmentBase: zBase, libraryFolder: zBase, into: library)
let againItems = try library.items()
check(again == firstImport && againItems == imported, "다시 가져와도 결과가 같다")
try zdb.execute("""
    INSERT INTO deletedItems VALUES (4);
    UPDATE itemDataValues SET value = 'TALLRec: Efficient' WHERE valueID = 6;
    DELETE FROM collections WHERE collectionID = 3;
    DELETE FROM collectionItems WHERE collectionID = 3;
    DELETE FROM itemTags;
    """)
let third = try ZoteroImport.run(zotero: zURL, attachmentBase: zBase, libraryFolder: zBase, into: library)
let afterEdit = try library.items()
let afterTags = try library.tags()
check(third.items == 3 && third.removed == 1 && third.collections == 2 && third.tags == 0
      && afterEdit.contains { $0.title == "TALLRec: Efficient" && $0.key == imported.first { $0.title == "TALLRec" }?.key }
      && !afterEdit.contains { $0.title == "A Thesis" } && afterTags.isEmpty,
      "Zotero에서 지우고 고친 것 반영, PaperMark key는 유지 (\(third))")

let backupURL = try LibraryBackup.write(library, to: libDir)
let backup = try? JSONDecoder().decode(LibraryBackup.File.self, from: Data(contentsOf: backupURL))
let backupConvnet = backup?.items.first { $0.citationKey == "liu2022convnet" }
check(backup?.items.count == 3 && backup?.deleted.count == 1 && backup?.collections.count == 2
      && backup?.collections.first { $0.name == "CNN" }?.parent == vision?.key
      && backupConvnet?.collections == [cnn?.key ?? ""] && backupConvnet?.notes == ["<p>Accepted at CVPR</p>"],
      "JSON 백업은 key로 서로를 가리킨다")
check(backupURL.lastPathComponent == "Quillo.json", "백업 파일 이름은 Quillo.json")
// PaperMark 설정 가져오기: 정한 키만, Quillo에 이미 있는 값은 그대로, 한 번만.
let fakePaperMark = UserDefaults(suiteName: "pmcheck.papermark")!, fakeQuillo = UserDefaults(suiteName: "pmcheck.quillo")!
for d in [fakePaperMark, fakeQuillo] { d.dictionaryRepresentation().keys.forEach(d.removeObject(forKey:)) }
fakePaperMark.set(["#FF0000", "#00FF00"], forKey: "presets")
fakePaperMark.set("#00FF00", forKey: "currentColor")
fakePaperMark.set(["/a.pdf"], forKey: "openFiles")
fakePaperMark.set("/Users/x/Drive", forKey: "fileTreeRoot")
fakePaperMark.set(true, forKey: "checksForUpdates")
fakeQuillo.set("#0000FF", forKey: "currentColor")
PaperMarkSettings.importOnce(from: fakePaperMark, into: fakeQuillo)
check(fakeQuillo.stringArray(forKey: "presets") == ["#FF0000", "#00FF00"] && fakeQuillo.stringArray(forKey: "openFiles") == ["/a.pdf"],
      "PaperMark 팔레트와 열린 파일 가져오기")
check(fakeQuillo.string(forKey: "currentColor") == "#0000FF", "Quillo에 이미 있는 값은 덮어쓰지 않기")
check(fakeQuillo.object(forKey: "fileTreeRoot") == nil && fakeQuillo.object(forKey: "checksForUpdates") == nil,
      "Files 탭과 업데이트 설정은 가져오지 않기")
fakePaperMark.set(["#123456"], forKey: "presets")
fakeQuillo.removeObject(forKey: "presets")
PaperMarkSettings.importOnce(from: fakePaperMark, into: fakeQuillo)
check(fakeQuillo.object(forKey: "presets") == nil, "설정 가져오기는 한 번만")
for d in [fakePaperMark, fakeQuillo] { d.dictionaryRepresentation().keys.forEach(d.removeObject(forKey:)) }
UserDefaults.standard.removePersistentDomain(forName: "pmcheck.papermark")
UserDefaults.standard.removePersistentDomain(forName: "pmcheck.quillo")
// 이름을 바꾸기 전의 PaperLibrary.json만 있으면 Quillo.json으로 옮겨 쓴다. 둘 다 있으면 옛 파일은 두고 새 파일만 쓴다.
// 백업은 workspace의 숨김 폴더 .Quillo에 둔다. 예전 자리(workspace 바로 아래)의 Quillo.json·PaperLibrary.json은 옮긴다.
check(backupURL.path.hasSuffix("/.Quillo/Quillo.json"), "백업은 .Quillo 폴더에")
let fm0 = FileManager.default
for oldName in ["PaperLibrary.json", "Quillo.json"] {
    let dir = libDir.appendingPathComponent("backup-move-\(oldName)")
    try fm0.createDirectory(at: dir, withIntermediateDirectories: true)
    try JSONEncoder().encode(LibraryBackup.make(from: library)).write(to: dir.appendingPathComponent(oldName))
    check(try LibraryBackup.read(from: dir)?.items.count == 3, "예전 자리의 \(oldName)도 읽는다")
    _ = try LibraryBackup.write(library, to: dir)
    check(!fm0.fileExists(atPath: dir.appendingPathComponent(oldName).path)
          && fm0.fileExists(atPath: dir.appendingPathComponent(".Quillo/Quillo.json").path), "예전 백업 \(oldName)을 .Quillo로 옮기기")
    try Data("old".utf8).write(to: dir.appendingPathComponent(oldName))
    _ = try LibraryBackup.write(library, to: dir)
    check((try? Data(contentsOf: dir.appendingPathComponent(oldName))) == Data("old".utf8),
          "새 자리에 백업이 있으면 예전 자리 \(oldName)은 건드리지 않기")
}
// 날짜별 사본: 그날 마지막 상태가 남고, 최근 30개만 둔다.
do {
    let dir = libDir.appendingPathComponent("backup-daily")
    let day: TimeInterval = 86400
    let start = Date(timeIntervalSince1970: 1_790_000_000)
    for n in 0..<35 { _ = try LibraryBackup.write(library, to: dir, now: start.addingTimeInterval(Double(n) * day)) }
    let daily = LibraryBackup.dailyBackups(in: dir)
    check(daily.count == LibraryBackup.dailyCopies
          && daily.first?.lastPathComponent == LibraryBackup.dailyName(for: start.addingTimeInterval(34 * day))
          && daily.last?.lastPathComponent == LibraryBackup.dailyName(for: start.addingTimeInterval(5 * day)),
          "날짜별 사본은 최근 30개만 (\(daily.count), \(daily.first?.lastPathComponent ?? "-") … \(daily.last?.lastPathComponent ?? "-"))")
    check(try LibraryBackup.read(daily[0]).items.count == 3 && LibraryBackup.day(of: daily[0]) != nil, "날짜별 사본을 읽고 날짜를 안다")
    let names = (try fm0.contentsOfDirectory(atPath: dir.path))
    check(names == [".Quillo"], "workspace에는 숨김 폴더만 생긴다 \(names)")
} catch { check(false, "날짜별 사본: \(error)") }
// 되살리기: 빈 DB에 백업을 넣으면 같은 서재가 된다(id만 다르다). 이미 있던 내용은 바뀐다.
do {
    let file = try LibraryBackup.make(from: library)
    let restored = try Library(url: libDir.appendingPathComponent("restored.sqlite"))
    var gone = PaperMetadata()
    gone.title = "Will be replaced"
    _ = try restored.add(gone, citationKey: "gone2020", collectionID: nil)
    let result = try LibraryBackup.restore(file, into: restored)
    let again = try LibraryBackup.make(from: restored)
    check(result.items == file.items.count && again.items == file.items && again.collections == file.collections
          && again.deleted == file.deleted, "백업에서 되살리면 같은 서재 (\(result))")
    check(try restored.items().contains { $0.citationKey == "gone2020" } == false, "되살리면 있던 논문은 바뀐다")
    let zoteroKeys = try restored.db.query("SELECT count(*) AS n FROM items WHERE zotero_key IS NOT NULL").first?.int("n")
    let years = (try restored.items().map(\.year), try library.items().map(\.year))
    check(zoteroKeys == Int64(file.items.count) && years.0 == years.1,
          "되살려도 Zotero key와 연도가 남아 다시 가져와도 겹치지 않는다")
    // 빈 서재가 논문이 든 백업을 덮어쓰지 않는다.
    let empty = try Library(url: libDir.appendingPathComponent("empty.sqlite"))
    let guardDir = libDir.appendingPathComponent("backup-guard")
    try FileManager.default.createDirectory(at: guardDir, withIntermediateDirectories: true)
    _ = try LibraryBackup.write(library, to: guardDir)
    _ = try LibraryBackup.write(empty, to: guardDir)
    check(try LibraryBackup.read(from: guardDir)?.items.count == file.items.count, "빈 서재는 백업을 덮어쓰지 않는다")
    check(try LibraryBackup.read(from: libDir.appendingPathComponent("no-such-folder")) == nil, "백업이 없으면 nil")
} catch { check(false, "되살리기: \(error)") }

// 실제 Zotero 라이브러리(있을 때만): 임시 DB로 가져와 개수와 PDF 경로 확인
if FileManager.default.fileExists(atPath: ZoteroImport.defaultDatabase.path), let base = ZoteroImport.attachmentBase() {
    let real = try Library(url: libDir.appendingPathComponent("real.sqlite"))
    let result = try ZoteroImport.run(zotero: ZoteroImport.defaultDatabase, attachmentBase: base, libraryFolder: base, into: real)
    let items = try real.items()
    let missing = items.flatMap(\.attachments).filter { !FileManager.default.fileExists(atPath: Library.resolve($0, in: base).path) }
    // PaperLibrary에서 지우거나 옮긴 PDF는 Zotero에 경로만 남아 있으므로, 없는 PDF 수는 알리기만 하고 실패로 보지 않는다.
    check(result.items > 0 && result.unresolvedAttachments == 0
          && items.filter { $0.citationKey != nil }.count == result.items,
          "실제 Zotero 가져오기: 서지 \(result.items), PDF \(result.attachments), 컬렉션 \(result.collections), 태그 \(result.tags), 노트 \(result.notes), 건너뜀 \(result.skippedAttachments), 없는 PDF \(missing.count)(참고)")
} else {
    print("SKIP 실제 Zotero 라이브러리 없음")
}

// MARK: 브라우저 확장으로 추가하기: 메타태그·CrossRef·arXiv 읽기, 이름 짓기, 항목 만들기

// 실제 페이지(2026-11-02)의 citation_* 메타태그
let arxivPage = PaperMetadata.page(meta: [
    ("citation_title", "LightGCN: Simplifying and Powering Graph Convolution Network for Recommendation"),
    ("citation_author", "He, Xiangnan"), ("citation_author", "Deng, Kuan"), ("citation_author", "Wang, Xiang"),
    ("citation_date", "2020/02/06"), ("citation_online_date", "2020/07/07"),
    ("citation_pdf_url", "https://arxiv.org/pdf/2002.02126"), ("citation_arxiv_id", "2002.02126"),
    ("citation_abstract", "Graph Convolution Network (GCN) has become new state-of-the-art   for collaborative filtering."),
], url: "https://arxiv.org/abs/2002.02126", title: "[2002.02126] LightGCN")
check(arxivPage.type == "preprint" && arxivPage.venue == "arXiv" && arxivPage.arxivID == "2002.02126"
      && arxivPage.date == "2020-02-06" && arxivPage.creators.first == Creator(role: "author", family: "He", given: "Xiangnan")
      && arxivPage.abstract == "Graph Convolution Network (GCN) has become new state-of-the-art for collaborative filtering."
      && arxivPage.pdfURL == "https://arxiv.org/pdf/2002.02126", "arXiv 페이지 메타태그")
let neuripsPage = PaperMetadata.page(meta: [
    ("citation_title", "Training language models to follow instructions with human feedback"),
    ("citation_author", "Ouyang, Long"), ("citation_journal_title", "Advances in Neural Information Processing Systems"),
    ("citation_volume", "35"), ("citation_firstpage", "27730"), ("citation_lastpage", "27744"),
    ("citation_publication_date", "2022-12-06"), ("citation_doi", "10.52202/068431-2011"),
], url: "https://proceedings.neurips.cc/paper_files/paper/2022/hash/b1ef-Abstract-Conference.html", title: nil)
check(neuripsPage.type == "conferencePaper" && neuripsPage.fields["pages"] == "27730-27744"
      && neuripsPage.fields["volume"] == "35" && neuripsPage.doi == "10.52202/068431-2011" && neuripsPage.year == 2022,
      "NeurIPS 페이지: journal 메타태그여도 학회 논문")
let aclPage = PaperMetadata.page(meta: [
    ("citation_title", "RecMind: Large Language Model Powered Agent For Recommendation"),
    ("citation_author", "Yancheng Wang"), ("citation_author", "Ziyan Jiang"),
    ("citation_conference_title", "Findings of the Association for Computational Linguistics: NAACL 2024"),
    ("citation_publication_date", "2024/6"), ("citation_doi", "10.18653/v1/2024.findings-naacl.271"),
], url: "https://aclanthology.org/2024.findings-naacl.271/", title: nil)
check(aclPage.type == "conferencePaper" && aclPage.date == "2024-06"
      && aclPage.creators.first == Creator(role: "author", family: "Wang", given: "Yancheng")
      && aclPage.venue == "Findings of the Association for Computational Linguistics: NAACL 2024", "ACL Anthology 페이지")
let blankPage = PaperMetadata.page(meta: [("og:site_name", "Some Blog")], url: "https://example.com/post", title: " A Post ")
check(blankPage.type == "webpage" && blankPage.title == "A Post" && blankPage.venue == "Some Blog", "논문이 아닌 페이지는 webpage")

let crossrefJSON = """
{"status":"ok","message":{"type":"proceedings-article","DOI":"10.1145/3397271.3401063",
 "title":["LightGCN: Simplifying and Powering Graph Convolution Network for Recommendation"],
 "author":[{"given":"Xiangnan","family":"He","sequence":"first"},{"given":"Kuan","family":"Deng"},{"name":"ACM Team"}],
 "container-title":["Proceedings of the 43rd International ACM SIGIR Conference on Research and Development in Information Retrieval"],
 "issued":{"date-parts":[[2020,7,25]]},"page":"639-648","publisher":"ACM","publisher-location":"New York, NY, USA",
 "ISBN":["9781450380164"],"event":{"name":"SIGIR '20: The 43rd International ACM SIGIR conference"},
 "abstract":"<jats:title>Abstract</jats:title><jats:p>Graph Convolution Network (GCN) has become\\n new state-of-the-art.</jats:p>"}}
"""
let crossref = PaperMetadata.crossref(Data(crossrefJSON.utf8))
check(crossref?.type == "conferencePaper" && crossref?.date == "2020-07-25" && crossref?.creators.count == 3
      && crossref?.creators[2] == Creator(role: "author", family: "ACM Team", given: nil)
      && crossref?.fields["pages"] == "639-648" && crossref?.fields["place"] == "New York, NY, USA"
      && crossref?.fields["conferenceName"]?.hasPrefix("SIGIR '20") == true
      && crossref?.abstract == "Graph Convolution Network (GCN) has become new state-of-the-art.", "CrossRef 응답 읽기")
check(PaperMetadata.crossref(Data(#"{"message":{"title":["Unveiling the types of growth patterns of mobile startups: <i>do business models matter?</i>"],"container-title":["Technology Analysis &amp; Strategic Management"],"type":"journal-article"}}"#.utf8))
      .map { [$0.title, $0.venue ?? ""] } == ["Unveiling the types of growth patterns of mobile startups: do business models matter?",
                                                 "Technology Analysis & Strategic Management"],
      "CrossRef 제목·학술지 이름의 HTML 태그와 &amp;를 푼다")

let arxivAtom = """
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:arxiv="http://arxiv.org/schemas/atom">
  <title>ArXiv Query</title><id>http://arxiv.org/api/xyz</id>
  <entry>
    <id>http://arxiv.org/abs/2002.02126v4</id>
    <published>2020-02-06T08:45:58Z</published>
    <title>LightGCN: Simplifying and Powering Graph
      Convolution Network for Recommendation</title>
    <summary>  Graph Convolution Network (GCN) has become new state-of-the-art. </summary>
    <author><name>Xiangnan He</name></author>
    <author><name>Kuan Deng</name><arxiv:affiliation>USTC</arxiv:affiliation></author>
    <arxiv:doi>10.1145/3397271.3401063</arxiv:doi>
  </entry>
</feed>
"""
let arxivEntry = PaperMetadata.arxiv(Data(arxivAtom.utf8))
check(arxivEntry?.metadata.arxivID == "2002.02126" && arxivEntry?.publishedDOI == "10.1145/3397271.3401063"
      && arxivEntry?.metadata.title == "LightGCN: Simplifying and Powering Graph Convolution Network for Recommendation"
      && arxivEntry?.metadata.creators.map(\.family) == ["He", "Deng"] && arxivEntry?.metadata.date == "2020-02-06"
      && arxivEntry?.metadata.fields["archiveID"] == "arXiv:2002.02126", "arXiv 응답 읽기")
check(PaperMetadata.arxiv(Data("<feed><entry><id>http://arxiv.org/api/errors#bad</id><title>Error</title></entry></feed>".utf8)) == nil,
      "arXiv에 없는 번호")

let merged = arxivPage.merged(with: crossref!, preferOther: true)
check(merged.type == "conferencePaper" && merged.venue == crossref?.venue && merged.arxivID == "2002.02126"
      && merged.doi == "10.1145/3397271.3401063" && merged.url == "https://arxiv.org/abs/2002.02126"
      && merged.creators.count == 3 && merged.pdfURL == "https://arxiv.org/pdf/2002.02126", "페이지 + CrossRef 합치기(온라인 우선)")
let pageFirst = neuripsPage.merged(with: crossref!, preferOther: false)
check(pageFirst.title == neuripsPage.title && pageFirst.fields["pages"] == "27730-27744" && pageFirst.fields["place"] == "New York, NY, USA",
      "페이지 우선이면 빈 칸만 채운다")

for (title, expected) in [
    ("LightGCN: Simplifying and Powering Graph Convolution Network for Recommendation",
     "LightGCN: Simplifying and powering graph convolution network for recommendation"),
    ("Score-Based Generative Modeling through Stochastic Differential Equations",
     "Score-based generative modeling through stochastic differential equations"),
    ("Rethinking Semantic–Collaborative Integration: Why Alignment Is Not Enough",
     "Rethinking semantic–collaborative integration: Why alignment is not enough"),
    ("A Survey on 3D Vision with BERT and Q-Learning", "A survey on 3D vision with BERT and Q-learning"),
    ("DEEP LEARNING FOR RECOMMENDER SYSTEMS", "Deep learning for recommender systems"),
    ("Neural collaborative filtering", "Neural collaborative filtering"),
] {
    let got = PaperMetadata.sentenceCase(title)
    check(got == expected, "첫 글자만 대문자: \(got)")
}

let named = PaperMetadata.sentenceCase(merged.title)
var namedMeta = merged
namedMeta.title = named
check(Naming.citationKey(pattern: Naming.defaultCitationKey, metadata: namedMeta, taken: []) == "he2020lightgcn"
      && Naming.citationKey(pattern: Naming.defaultCitationKey, metadata: namedMeta, taken: ["he2020lightgcn", "he2020lightgcna"]) == "he2020lightgcnb"
      && Naming.citationKey(pattern: "{Auth}_{title2}", metadata: namedMeta, taken: []) == "He_lightgcnsimplifying",
      "citation key 패턴과 겹칠 때 a, b")
var scoreMeta = PaperMetadata()
(scoreMeta.title, scoreMeta.date, scoreMeta.creators) = ("Score-based generative modeling", "2020", [Creator.author("Yang Song")])
check(Naming.citationKey(pattern: "{auth}{year}{Title1}", metadata: scoreMeta, taken: []) == "song2020ScoreBased"
      && Naming.citationKey(pattern: Naming.defaultCitationKey, metadata: scoreMeta, taken: []) == "song2020scorebased",
      "하이픈 낱말(song2020ScoreBased, song2020scorebased)")
check(Naming.fileName(pattern: Naming.defaultFileName, metadata: namedMeta)
      == "LightGCN Simplifying and powering graph convolution network for recommendation"
      && Naming.fileName(pattern: "{year} - {authors} - {title}", metadata: namedMeta).hasPrefix("2020 - He et al. - LightGCN Simplifying"),
      "PDF 파일 이름 패턴")

check(PaperID.doi(in: "https://dl.acm.org/doi/pdf/10.1145/3397271.3401063?download=true") == "10.1145/3397271.3401063"
      && PaperID.doi(in: "doi:10.18653/v1/2024.findings-naacl.271.") == "10.18653/v1/2024.findings-naacl.271"
      && PaperID.doi(in: "https://doi.org/10.1016%2Fj.knosys.2023.110364") == "10.1016/j.knosys.2023.110364"
      && PaperID.arxiv(in: "https://arxiv.org/pdf/2002.02126v4") == "2002.02126"
      && PaperID.arxiv(in: "10.48550/arXiv.2310.20453") == "2310.20453"
      && PaperID.arxiv(in: "arXiv:2310.20453v2 [cs.LG] 31 Oct 2023") == "2310.20453", "DOI, arXiv 번호 찾기")
let wand = PaperID.identifiers(in: "10.1145/3397271.3401063, https://doi.org/10.1145/3397271.3401063\n2002.02126v2 arXiv:2310.20453 "
                                + "https://arxiv.org/abs/1706.03762 10.48550/arXiv.2401.00001 hello 2024")
check(wand.map { $0.doi ?? "arxiv:" + ($0.arxivID ?? "") }
      == ["10.1145/3397271.3401063", "arxiv:2002.02126", "arxiv:2310.20453", "arxiv:1706.03762", "arxiv:2401.00001"],
      "마술 지팡이 입력에서 DOI·arXiv 번호 찾기")
var tandfPage = PaperMetadata()
tandfPage.doi = "10.1080/09537325.2024.2361420"
var acmPage = PaperMetadata()
acmPage.doi = "10.1145/3397271.3401063"
check(PaperID.pdfCandidates(for: acmPage, pageURL: "https://dl.acm.org/doi/10.1145/3397271.3401063", isPDF: false,
                            links: ["https://dl.acm.org/doi/pdf/10.1145/3397271.3401063", "https://x.org/a.pdf"])
      == ["https://dl.acm.org/doi/pdf/10.1145/3397271.3401063", "https://x.org/a.pdf"]
      && PaperID.pdfCandidates(for: PaperMetadata(), pageURL: "https://openreview.net/forum?id=PxTIG12RRHS", isPDF: false, links: [])
      == ["https://openreview.net/pdf?id=PxTIG12RRHS"]
      && PaperID.pdfCandidates(for: PaperMetadata(), pageURL: "https://ieeexplore.ieee.org/abstract/document/10857049", isPDF: false, links: [])
      == ["https://ieeexplore.ieee.org/stampPDF/getPDF.jsp?tp=&arnumber=10857049&ref="]
      && PaperID.pdfCandidates(for: PaperMetadata(), pageURL: "https://ieeexplore.ieee.org/stamp/stamp.jsp?tp=&arnumber=10857049", isPDF: false, links: [])
      == ["https://ieeexplore.ieee.org/stampPDF/getPDF.jsp?tp=&arnumber=10857049&ref="]
      && PaperID.pdfCandidates(for: tandfPage, pageURL: "https://www.tandfonline.com/doi/full/10.1080/09537325.2024.2361420", isPDF: false,
                               links: ["https://www.tandfonline.com/doi/pdf/10.1080/09537325.2024.2361420"])
      == ["https://www.tandfonline.com/doi/pdf/10.1080/09537325.2024.2361420?download=true",
          "https://www.tandfonline.com/doi/pdf/10.1080/09537325.2024.2361420"], "PDF 주소 후보(ACM, OpenReview, IEEE, Taylor & Francis)")

let edited = try Library(url: libDir.appendingPathComponent("edited.sqlite"))
try edited.db.run("INSERT INTO collections (key, name) VALUES ('c1', 'Inbox'), ('c2', 'Read')")
let newID = try edited.add(namedMeta, citationKey: "he2020lightgcn", collectionID: 1)
try edited.addAttachment("archive/LightGCN.pdf", to: newID)
try edited.moveItem(newID, from: 1, to: 2)
let added = try edited.item(newID)
check(added?.title == named && added?.type == "conferencePaper" && added?.year == 2020 && added?.arxivID == "2002.02126"
      && added?.creators.count == 3 && added?.attachments == ["archive/LightGCN.pdf"] && added?.collectionIDs == [2]
      && added?.fields["proceedingsTitle"] == crossref?.venue, "항목 추가, PDF 붙이기, 컬렉션 옮기기")
var sameByArxiv = PaperMetadata()
sameByArxiv.arxivID = "2002.02126"
var sameByTitle = PaperMetadata()
sameByTitle.title = "LIGHTGCN — simplifying and powering graph convolution network for recommendation"
check(try edited.existingItem(for: acmPage) == newID && edited.existingItem(for: sameByArxiv) == newID
      && edited.existingItem(for: sameByTitle) == newID && edited.existingItem(for: aclPage) == nil, "이미 있는 논문 찾기")
// 표에서 citation key 고치기: 다른 논문이 쓰는 키(대소문자 무시)와 BibTeX에서 깨지는 글자는 막는다.
do {
    let keyed = try Library(url: libDir.appendingPathComponent("keys-\(UUID().uuidString).sqlite"))
    let a = try keyed.add(namedMeta, citationKey: "he2020lightgcn", collectionID: nil)
    let b = try keyed.add(sameByTitle, citationKey: "other2021", collectionID: nil)
    check(try keyed.citationKeyOwner("He2020LightGCN", excluding: b) == a && keyed.citationKeyOwner("he2020lightgcn", excluding: a) == nil
          && keyed.citationKeyOwner("new2024", excluding: b) == nil, "citation key 편집: 다른 논문이 쓰는 키 찾기")
    check(Library.citationKeyProblem("he2020lightgcn") == nil && Library.citationKeyProblem("smith_2020:deep-learning.v2") == nil
          && Library.citationKeyProblem("") != nil && Library.citationKeyProblem("he 2020") == "A citation key can’t contain space."
          && Library.citationKeyProblem("a,b{c}") == "A citation key can’t contain , { }.", "citation key 편집: BibTeX에서 깨지는 키 막기")
    try keyed.edit(b, to: PaperMetadata(try keyed.item(b)!), citationKey: "new2024")
    check(try keyed.item(b)?.citationKey == "new2024" && Library.editedFields(of: try keyed.item(b)!).contains("citationKey"),
          "citation key 편집: 저장하고 손으로 고친 칸으로 표시")
}
// 식별자로 추가: 이미 있는 논문은 고른 컬렉션에 참조로 넣는다(참조가 꺼져 있으면 알리기만).
do {
    let placed = try Library(url: libDir.appendingPathComponent("placed-\(UUID().uuidString).sqlite"))
    let inbox = try placed.insertCollection(name: "Inbox", parent: nil)
    let proj = try placed.insertCollection(name: "Proj", parent: nil)
    let paper = try placed.add(namedMeta, citationKey: "he2020lightgcn", collectionID: inbox)
    let loose = try placed.add(sameByTitle, citationKey: "loose", collectionID: nil)
    func homes(_ id: Int64) throws -> Set<Int64> { try placed.item(id)?.collectionIDs ?? [] }
    let found = try placed.existingItem(for: sameByArxiv)
    check(found == paper, "식별자로 추가: 이미 있는 논문 찾기")
    // (4) 참조 꺼짐: 넣지 않고 원래 컬렉션을 알린다.
    let off = try placed.placeExisting(paper, in: proj, allowReferences: false)
    check(try off == .referencesOff(in: [inbox]) && homes(paper) == [inbox], "식별자로 추가: 참조 꺼짐이면 바꾸지 않는다")
    // (3) 컬렉션을 고르지 않음: 바꾸지 않는다.
    check(try placed.placeExisting(paper, in: nil, allowReferences: true) == .alreadyInLibrary && homes(paper) == [inbox],
          "식별자로 추가: 컬렉션 없음이면 바꾸지 않는다")
    // (1) 다른 컬렉션: 참조로 들어간다.
    check(try placed.placeExisting(paper, in: proj, allowReferences: true) == .addedReference && homes(paper) == [inbox, proj],
          "식별자로 추가: 다른 컬렉션이면 참조로 넣는다")
    // (2) 이미 그 컬렉션: 바꾸지 않는다(참조 설정과 상관없이).
    check(try placed.placeExisting(paper, in: proj, allowReferences: true) == .alreadyInCollection
          && placed.placeExisting(paper, in: inbox, allowReferences: false) == .alreadyInCollection && homes(paper) == [inbox, proj],
          "식별자로 추가: 이미 그 컬렉션이면 바꾸지 않는다")
    check(try placed.placeExisting(loose, in: proj, allowReferences: false) == .referencesOff(in: []) && homes(loose) == [],
          "식별자로 추가: Unfiled 논문도 참조 꺼짐이면 그대로")
    let names: [Int64: String] = [inbox: "Inbox", proj: "Proj"]
    let summary = { (o: [AddOutcome], c: String?) in AddOutcome.summary(o, collection: c, name: { names[$0] }) }
    check(summary([.addedReference], "Proj") == "Added to Proj as a reference."
          && summary([.alreadyInCollection], "Proj") == "Already in Proj."
          && summary([.alreadyInLibrary], nil) == "Already in the library."
          && summary([.referencesOff(in: [inbox])], "Proj")
             == "Already in the library (in Inbox). Turn on Allow references in Settings to add it to Proj too."
          && summary([.referencesOff(in: [])], "Proj")
             == "Already in the library (in Unfiled). Turn on Allow references in Settings to add it to Proj too.",
          "식별자로 추가: 한 편 알림")
    let mixed = summary([.added, .added, .addedReference, .alreadyInCollection, .alreadyInCollection], "Proj")
    check(mixed == "Added 2 papers. 1 added to Proj as a reference. 2 already in Proj.", "식별자로 추가: 여러 편 요약 (\(mixed))")
    let mixedOff = summary([.added, .referencesOff(in: [inbox]), .referencesOff(in: [proj, inbox])], "Other")
    check(mixedOff == "Added 1 paper. 2 already in the library (in Inbox, Proj). Turn on Allow references in Settings to add them to Other too.",
          "식별자로 추가: 참조 꺼짐 여러 편 요약 (\(mixedOff))")
}

try edited.update(newID, with: aclPage, citationKey: "wang2024RecMind")
check(try edited.item(newID).map { $0.title == aclPage.title && $0.citationKey == "wang2024RecMind" && $0.creators.count == 2
                                   && $0.attachments.count == 1 && $0.collectionIDs == [2] } == true, "서지 정보 바꾸기")

// MARK: Workspace: 컬렉션 = 폴더, 원본과 참조, 옮기기, 바깥에서 고친 것 맞추기
do {
    let fm = FileManager.default
    let wsRoot = libDir.appendingPathComponent("workspace", isDirectory: true)
    try? fm.removeItem(at: wsRoot)
    try fm.createDirectory(at: wsRoot.appendingPathComponent("archive"), withIntermediateDirectories: true)
    for name in ["A.pdf", "B.pdf", "Stray.pdf"] { try Data("%PDF-1.4 \(name)".utf8).write(to: wsRoot.appendingPathComponent("archive/" + name)) }
    let wsLib = try Library(url: libDir.appendingPathComponent("workspace.sqlite"))
    let archive = try wsLib.insertCollection(name: "archive", parent: nil)
    let mainC = try wsLib.insertCollection(name: "main", parent: nil)
    let proj = try wsLib.insertCollection(name: "Proj", parent: mainC)
    var meta = PaperMetadata()
    meta.title = "Paper A"
    let a = try wsLib.add(meta, citationKey: "a", collectionID: proj)
    try wsLib.addAttachment("archive/A.pdf", to: a)
    meta.title = "Paper B"
    let b = try wsLib.add(meta, citationKey: "b", collectionID: archive)
    try wsLib.addAttachment("archive/B.pdf", to: b)
    meta.title = "Paper C"
    let c = try wsLib.add(meta, citationKey: "c", collectionID: mainC)
    var ws = Workspace(library: wsLib, root: wsRoot)
    // 진짜 휴지통 대신 옆 폴더로 옮겨, 되살리기를 확인할 수 있게 한다.
    let wsTrash = libDir.appendingPathComponent("workspace-trash", isDirectory: true)
    try? fm.removeItem(at: wsTrash)
    try fm.createDirectory(at: wsTrash, withIntermediateDirectories: true)
    let fakeTrash: (URL) throws -> URL? = { url in
        let to = wsTrash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: to)
        return to
    }
    ws.trash = fakeTrash
    func entry(_ id: Int64) throws -> LibraryEntry { try wsLib.item(id)! }
    func paths() throws -> [Int64: String] { Workspace.paths(of: try wsLib.collections()) }

    let first = try ws.reconcile(createMissingFolders: true)
    check(first.createdFolders == 2 && first.newFiles == ["archive/Stray.pdf"] && first.homesAdded == 1
          && fm.fileExists(atPath: wsRoot.appendingPathComponent("main/Proj").path), "처음 맞추기: 없는 폴더 만들기, 새 PDF, 원본 자리 소속 (\(first))")
    check(try Workspace.home(of: entry(a), paths: paths()) == .collection(archive)
          && Workspace.isReference(try entry(a), in: proj, paths: try paths())
          && !Workspace.isReference(try entry(a), in: archive, paths: try paths())
          && Workspace.home(of: try entry(c), paths: try paths()) == .none, "원본 자리와 참조")
    check(try ws.reconcile() == Workspace.Report(newFiles: ["archive/Stray.pdf"]), "다시 맞춰도 바뀌는 것이 없다")

    // 원본 옮기기: PDF도 옮기고 원래 컬렉션에서 뺀다.
    let moveA = try ws.planMove([a], viewing: archive, to: mainC)
    check(moveA.count == 1 && moveA[0].file?.to == "main/A.pdf" && moveA[0].removeFrom == archive && !moveA[0].conflict, "원본 옮기기 계획")
    try ws.perform(moveA) { _ in .skip }
    check(try entry(a).attachments == ["main/A.pdf"] && entry(a).collectionIDs == [mainC, proj]
          && fm.fileExists(atPath: wsRoot.appendingPathComponent("main/A.pdf").path)
          && !fm.fileExists(atPath: wsRoot.appendingPathComponent("archive/A.pdf").path), "원본 옮기기: 파일과 소속")
    // 참조 옮기기: 소속만. 원본 자리로 옮기면 참조만 빠진다.
    let refMove = try ws.planMove([a], viewing: proj, to: mainC)
    check(refMove == [Workspace.Move(itemID: a, removeFrom: proj, addTo: nil, file: nil, conflict: false)], "참조를 원본 자리로: 참조만 빠진다")
    try ws.addReferences([b], to: proj)
    check(try ws.removeReferences([a, b], from: proj) == 2 && entry(b).collectionIDs == [archive] && entry(a).collectionIDs == [mainC]
      && ws.removeReferences([a], from: mainC) == 0, "참조 넣고 빼기, 원본 자리는 빼지 않는다")
try ws.addReferences([a], to: proj)
    // PDF 없는 논문은 소속만.
    let moveC = try ws.planMove([c], viewing: nil, to: proj)
    check(moveC == [Workspace.Move(itemID: c, removeFrom: mainC, addTo: proj, file: nil, conflict: false)], "PDF 없는 논문 옮기기")
    // 같은 이름이 있으면 고른 대로.
    try Data("%PDF-1.4 other".utf8).write(to: wsRoot.appendingPathComponent("main/B.pdf"))
    let moveB = try ws.planMove([b], viewing: nil, to: mainC)
    check(moveB.first?.conflict == true, "같은 이름 파일 알아채기")
    try ws.perform(moveB) { _ in .keepBoth }
    check(try entry(b).attachments == ["main/B (2).pdf"] && entry(b).collectionIDs == [mainC], "둘 다 유지: 번호 붙이기")
    try Data("%PDF-1.4 other".utf8).write(to: wsRoot.appendingPathComponent("archive/B (2).pdf"))
    try ws.perform(try ws.planMove([b], viewing: mainC, to: archive)) { _ in .replace }
    check(try entry(b).attachments == ["archive/B (2).pdf"]
          && String(decoding: try Data(contentsOf: wsRoot.appendingPathComponent("archive/B (2).pdf")), as: UTF8.self) == "%PDF-1.4 B.pdf",
          "교체: 있던 파일을 버리고 옮기기")
    try ws.perform(try ws.planMove([b], viewing: archive, to: mainC)) { _ in .skip }

    // 앱에서 이름 바꾸기, 만들기
    try ws.renameCollection(mainC, to: "Main2")
    check(try entry(a).attachments == ["Main2/A.pdf"] && fm.fileExists(atPath: wsRoot.appendingPathComponent("Main2/Proj").path)
          && paths()[proj] == "Main2/Proj", "컬렉션 이름 바꾸기: 폴더와 PDF 경로")
    try ws.createCollection("Agent", parent: nil)
    var taken = false
    do { try ws.createCollection("agent", parent: nil) } catch Workspace.Failure.nameTaken { taken = true }
    check(taken && fm.fileExists(atPath: wsRoot.appendingPathComponent("Agent").path), "컬렉션 만들기, 같은 이름 막기")

    // Finder에서 고친 것 맞추기: 폴더 이름 바꾸기, 새 폴더, 폴더 지우기, PDF 옮기기
    try fm.moveItem(at: wsRoot.appendingPathComponent("Main2"), to: wsRoot.appendingPathComponent("Projects"))
    let renamed = try ws.reconcile()
    try fm.removeItem(at: wsRoot.appendingPathComponent("Agent"))
    let removed = try ws.reconcile()
    try fm.createDirectory(at: wsRoot.appendingPathComponent("New/Sub"), withIntermediateDirectories: true)
    try fm.moveItem(at: wsRoot.appendingPathComponent("archive/Stray.pdf"), to: wsRoot.appendingPathComponent("New/Stray.pdf"))
    let added = try ws.reconcile()
    check(renamed.renamedCollections == 1 && renamed.relinked == 2 && removed.deletedCollections == 1 && removed.renamedCollections == 0
          && added.createdCollections == 2 && added.newFiles == ["New/Stray.pdf", "Projects/B.pdf"], "바깥 변경 맞추기 (\(renamed), \(removed), \(added))")
    check(try paths()[mainC] == "Projects" && paths()[proj] == "Projects/Proj" && !paths().values.contains("Agent")
          && entry(a).attachments == ["Projects/A.pdf"] && entry(c).collectionIDs == [mainC] && entry(a).collectionIDs == [mainC, proj],
          "이름 바뀐 폴더를 따라가고 소속은 그대로")
    // PDF를 Finder로 다른 컬렉션 폴더에 옮기면 원본 자리도 따라간다.
    try fm.moveItem(at: wsRoot.appendingPathComponent("Projects/A.pdf"), to: wsRoot.appendingPathComponent("archive/A.pdf"))
    _ = try ws.reconcile()
    check(try entry(a).attachments == ["archive/A.pdf"] && entry(a).collectionIDs == [archive, proj], "Finder로 옮긴 PDF의 원본 자리")

    // 서재 휴지통 도우미.
    func trashKeys() throws -> [String] { try wsLib.trashEntries().map(\.paper.item.key) }
    func keyOf(_ id: Int64) throws -> String { try wsLib.db.query("SELECT key FROM items WHERE id = ?", [.int(id)]).first?["key"] ?? "" }
    func trashed(_ key: String) throws -> TrashEntry? { try wsLib.trashEntries().first { $0.paper.item.key == key } }
    func exists(_ path: String) -> Bool { fm.fileExists(atPath: wsRoot.appendingPathComponent(path).path) }

    // 컬렉션 지우기: 폴더는 휴지통으로, 원본 자리가 그 안인 논문은 PDF와 함께 서재 휴지통으로.
    let summary = try ws.deletionSummary(mainC)
    let bKey = try keyOf(b)
    try ws.deleteCollection(mainC)
    let bTrash = try trashed(bKey)
    check(summary.pdfs == 2 && summary.items == 1 && (try? wsLib.item(b)) == nil && (try? entry(a)) != nil && (try? entry(c))?.collectionIDs == []
          && !exists("Projects") && bTrash?.paper.files.first?.stored.map(exists) == true && bTrash?.paper.collections == ["Projects"],
          "컬렉션 지우기: 논문과 PDF는 서재 휴지통으로 (\(summary))")

    // 논문 지우기: 서재 휴지통으로. PDF는 .Quillo/Trash로, 다른 논문도 쓰는 PDF는 남긴다.
    meta.title = "Paper D"
    let d = try wsLib.add(meta, citationKey: "d", collectionID: archive)
    try wsLib.addAttachment("archive/A.pdf", to: d)
    meta.title = "Paper E"
    let e = try wsLib.add(meta, citationKey: "e", collectionID: archive)
    try Data("%PDF-1.4 E".utf8).write(to: wsRoot.appendingPathComponent("archive/E.pdf"))
    try wsLib.addAttachment("archive/E.pdf", to: e)
    let (dKey, eKey) = (try keyOf(d), try keyOf(e))
    try ws.moveToTrash([d, e])
    let eStored = try trashed(eKey)?.paper.files.first?.stored
    check(try (try? wsLib.item(d)) == nil && (try? wsLib.item(e)) == nil && (try? entry(a)) != nil
          && exists("archive/A.pdf") && !exists("archive/E.pdf") && eStored?.hasPrefix(".Quillo/Trash/") == true && eStored.map(exists) == true
          && (try trashed(dKey))?.paper.files.first?.stored == nil
          && (try ws.reconcile()).newFiles.allSatisfy { !$0.contains("E.pdf") },
          "논문 지우기: 서재 휴지통, PDF는 .Quillo/Trash, 같이 쓰는 PDF는 남기기")

    // PDF를 옮기지 못한 논문(Drive가 막을 때)은 남기고, 나머지는 휴지통으로.
    for name in ["F", "G"] {
        meta.title = "Paper \(name)"
        let id = try wsLib.add(meta, citationKey: name.lowercased(), collectionID: archive)
        try Data("%PDF-1.4 \(name)".utf8).write(to: wsRoot.appendingPathComponent("archive/\(name).pdf"))
        try wsLib.addAttachment("archive/\(name).pdf", to: id)
    }
    let ids = try wsLib.items().filter { ["f", "g"].contains($0.citationKey) }.map(\.id)
    let gFile = wsRoot.appendingPathComponent("archive/G.pdf")
    try fm.setAttributes([.immutable: true], ofItemAtPath: gFile.path)
    var trashError: [String] = []
    if case .trashFailed(let names, _)? = try ws.moveToTrash(ids).failure { trashError = names }
    try fm.setAttributes([.immutable: false], ofItemAtPath: gFile.path)
    let left = try wsLib.items().filter { ["f", "g"].contains($0.citationKey) }.compactMap(\.citationKey)
    check(trashError == ["G.pdf"] && left == ["g"] && !exists("archive/F.pdf") && exists("archive/G.pdf"),
          "논문 지우기: PDF를 옮기지 못한 논문만 남긴다 (\(left), \(trashError))")

    // Put Back(⌘Z도 같다): 같은 id·key·태그·소속으로, PDF는 원래 자리로, 삭제 기록은 지운다.
    meta.title = "Paper H"
    let h = try wsLib.add(meta, citationKey: "h", collectionID: archive)
    try Data("%PDF-1.4 H".utf8).write(to: wsRoot.appendingPathComponent("archive/H.pdf"))
    try wsLib.addAttachment("archive/H.pdf", to: h)
    try wsLib.addTag("/To Do", to: h)
    try wsLib.db.run("INSERT INTO notes (item_id, html) VALUES (?,?)", [.int(h), .text("<p>memo</p>")])
    let refC = try ws.createCollection("Ref", parent: nil)
    try wsLib.moveItem(h, from: nil, to: refC)
    let hBefore = try entry(h)
    let hKey = try keyOf(h)
    let hTrash = try ws.moveToTrash([h]).entries
    let hGone = try (try? wsLib.item(h)) == nil && !exists("archive/H.pdf")
        && !(try wsLib.db.query("SELECT 1 FROM deleted_items WHERE key = ?", [.text(hKey)])).isEmpty
    let hBack = try ws.putBack(hTrash)
    let hAfter = try? entry(h)
    check(try hGone && hBack == [h] && hAfter?.citationKey == "h" && hAfter?.tags == hBefore.tags && hAfter?.collectionIDs == hBefore.collectionIDs
          && hAfter?.attachments == ["archive/H.pdf"] && exists("archive/H.pdf") && wsLib.notes(of: h) == ["<p>memo</p>"]
          && (try wsLib.db.query("SELECT 1 FROM deleted_items WHERE key = ?", [.text(hKey)])).isEmpty
          && (try trashed(hKey)) == nil,
          "Put Back: 서지 정보·태그·노트·소속과 PDF를 되돌린다")

    // 원래 자리에 같은 이름의 파일이 생겼으면 겹치지 않는 이름으로 두고 첨부 경로를 맞춘다.
    let hTrash2 = try ws.moveToTrash([h]).entries
    try Data("%PDF-1.4 other".utf8).write(to: wsRoot.appendingPathComponent("archive/H.pdf"))
    try ws.putBack(hTrash2)
    check(try entry(h).attachments == ["archive/H 2.pdf"] && exists("archive/H 2.pdf"), "Put Back: 같은 이름의 파일이 있으면 'H 2.pdf'로")

    // 그사이 같은 citation key가 생겼으면 뒤에 글자를 붙인다. 컬렉션이 사라졌으면 폴더째 다시 만든다.
    let hTrash3 = try ws.moveToTrash([h]).entries
    meta.title = "Paper H2"
    let h2 = try wsLib.add(meta, citationKey: "h", collectionID: nil)
    try ws.deleteCollection(refC)
    let hBack3 = try ws.putBack(hTrash3)
    check(try hBack3.count == 1 && entry(hBack3[0]).citationKey == "hb" && exists("Ref")
          && entry(hBack3[0]).collectionIDs.contains { (try? paths())?[$0] == "Ref" },
          "Put Back: 겹치는 citation key는 'hb', 사라진 컬렉션은 다시 만든다")
    try wsLib.deleteItem(h2)

    // 컬렉션 지우기 되돌리기(⌘Z): 폴더·하위 컬렉션을 되살리고 논문을 휴지통에서 되돌린다.
    let tmp = try ws.createCollection("Tmp", parent: nil)
    let sub = try ws.createCollection("Sub", parent: tmp)
    meta.title = "Paper J"
    let j = try wsLib.add(meta, citationKey: "j", collectionID: sub)
    try Data("%PDF-1.4 J".utf8).write(to: wsRoot.appendingPathComponent("Tmp/Sub/J.pdf"))
    try wsLib.addAttachment("Tmp/Sub/J.pdf", to: j)
    try wsLib.moveItem(a, from: nil, to: sub)  // 다른 곳에 있는 논문의 참조
    let (cSnap, cTrash) = try ws.deleteCollection(tmp)
    let cGone = (try? wsLib.item(j)) == nil && !exists("Tmp") && cTrash.count == 1
    try ws.restore(cSnap)
    try ws.putBack(cTrash)
    let restoredPaths = try paths()
    check(try cGone && restoredPaths[tmp] == "Tmp" && restoredPaths[sub] == "Tmp/Sub" && (try? entry(j))?.collectionIDs == [sub]
          && (try entry(a)).collectionIDs.contains(sub) && exists("Tmp/Sub/J.pdf"),
          "컬렉션 지우기 되돌리기: 폴더·하위 컬렉션·논문·참조")
    _ = try ws.deleteCollection(tmp)

    // 영구 삭제: 휴지통에서 빠지고, 옮겨 둔 PDF는 macOS 휴지통(시험에서는 fakeTrash)으로.
    let eEntry = try trashed(eKey)!
    try ws.deletePermanently([eEntry.id])
    check(try trashed(eKey) == nil && eStored.map(exists) == false, "영구 삭제: 휴지통에서 빼고 PDF는 macOS 휴지통으로")

    // 30일이 지난 것만 비운다.
    let jEntry = try trashed(try wsLib.trashEntries().first { $0.paper.item.citationKey == "j" }!.paper.item.key)!
    try wsLib.db.run("UPDATE trash SET deleted_at = ? WHERE id = ?", [.text("2020-01-01T00:00:00Z"), .int(jEntry.id)])
    let before = try wsLib.trashEntries().count
    let expired = try ws.emptyExpired()
    check(try expired == 1 && wsLib.trashEntries().count == before - 1 && trashed(jEntry.paper.item.key) == nil, "30일 지난 것만 비우기")

    // Finder에서 컬렉션 폴더를 지우면: 그 안의 PDF를 다른 곳에서 찾지 못한 논문은 서재 휴지통으로(reason finder).
    let gone1 = try ws.createCollection("Gone1", parent: nil)
    meta.title = "Paper K"
    let k = try wsLib.add(meta, citationKey: "k", collectionID: gone1)
    try Data("%PDF-1.4 K".utf8).write(to: wsRoot.appendingPathComponent("Gone1/K.pdf"))
    try wsLib.addAttachment("Gone1/K.pdf", to: k)
    meta.title = "Paper L"
    let l = try wsLib.add(meta, citationKey: "l", collectionID: gone1)
    try Data("%PDF-1.4 L".utf8).write(to: wsRoot.appendingPathComponent("Gone1/L.pdf"))
    try wsLib.addAttachment("Gone1/L.pdf", to: l)
    let (kKey, lKey) = (try keyOf(k), try keyOf(l))
    try fm.moveItem(at: wsRoot.appendingPathComponent("Gone1/L.pdf"), to: wsRoot.appendingPathComponent("archive/L.pdf"))
    try fm.removeItem(at: wsRoot.appendingPathComponent("Gone1"))
    let finder = try ws.reconcile()
    check(try finder.trashedPapers == 1 && finder.deletedCollections == 1 && finder.removedFolders == ["Gone1"] && finder.pendingRemoval == nil
          && trashed(kKey)?.reason == .finder && (try? entry(l))?.attachments == ["archive/L.pdf"] && trashed(lKey) == nil,
          "Finder에서 폴더 지우기: PDF를 잃은 논문만 휴지통으로, 옮겨 둔 PDF의 논문은 따라간다 (\(finder))")

    // 한꺼번에 여러 폴더가 사라지면 아무것도 지우지 않고 묻는다. 확인하면(allowRemoval) 휴지통으로.
    var massIDs: [Int64] = []
    for name in ["M1", "M2"] {
        let c = try ws.createCollection(name, parent: nil)
        meta.title = "Paper \(name)"
        let id = try wsLib.add(meta, citationKey: name.lowercased(), collectionID: c)
        try Data("%PDF-1.4 \(name)".utf8).write(to: wsRoot.appendingPathComponent("\(name)/\(name).pdf"))
        try wsLib.addAttachment("\(name)/\(name).pdf", to: id)
        massIDs.append(id)
    }
    for name in ["M1", "M2"] { try fm.removeItem(at: wsRoot.appendingPathComponent(name)) }
    let held = try ws.reconcile()
    let heldOK = try held.pendingRemoval == Workspace.PendingRemoval(folders: ["M1", "M2"], papers: 2) && held.trashedPapers == 0
        && massIDs.allSatisfy { (try? wsLib.item($0)) != nil } && paths().values.contains("M1")
    let allowed = try ws.reconcile(allowRemoval: true)
    check(try heldOK && allowed.trashedPapers == 2 && allowed.pendingRemoval == nil && !paths().values.contains("M1"),
          "여러 폴더가 한꺼번에 사라지면 묻고, 확인하면 휴지통으로 (\(held))")

    // 백업에 휴지통이 들어가고, 되살리면 휴지통도 돌아온다.
    let backup = try LibraryBackup.make(from: wsLib)
    let copyLib = try Library(url: libDir.appendingPathComponent("trash-copy.sqlite"))
    try LibraryBackup.restore(backup, into: copyLib)
    check(try backup.trash?.count == wsLib.trashEntries().count && (backup.trash?.count ?? 0) > 0
          && copyLib.trashEntries().map(\.paper) == wsLib.trashEntries().map(\.paper),
          "백업: 휴지통도 함께 쓰고 되살린다")

    // 휴지통 전(스키마 1) DB를 켜면 trash 표만 더하고 논문은 그대로 둔다(정민의 실제 서재가 이 길로 올라온다).
    let oldURL = libDir.appendingPathComponent("schema1.sqlite")
    do {
        let old = try Library(url: oldURL)
        var m = PaperMetadata(); m.title = "Old Paper"
        _ = try old.add(m, citationKey: "old2020", collectionID: nil)
        try old.db.execute("DROP TABLE trash; PRAGMA user_version = 1;")
    }
    let upgraded = try Library(url: oldURL)
    check(try upgraded.version == Library.schemaVersion && upgraded.items().map(\.title) == ["Old Paper"] && upgraded.trashEntries().isEmpty,
          "스키마 1 DB를 열면 휴지통 표를 더하고 논문은 그대로")
    // 다른 테스트가 쓰는 개수에 맞춰 정리한다(Put Back이 다시 만든 Ref, 되돌린 논문 H).
    if let ref = try paths().first(where: { $0.value == "Ref" })?.key { _ = try ws.deleteCollection(ref) }
    for id in hBack3 { _ = try ws.moveToTrash([id]) }
    try wsLib.db.run("DELETE FROM trash")

    // workspace가 없으면 아무것도 바꾸지 않는다.
    var gone = false
    do { _ = try Workspace(library: wsLib, root: wsRoot.appendingPathComponent("nope")).reconcile() } catch Workspace.Failure.missingRoot { gone = true }
    check(try gone && wsLib.collections().count == 3, "workspace가 없으면 그대로")
}

// MARK: 기본 PDF 앱: workspace 안의 PDF만 PaperMark가 연다

do {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("pmcheck-route", isDirectory: true)
    try? FileManager.default.removeItem(at: temp)
    let root = temp.appendingPathComponent("ws", isDirectory: true)
    let sub = root.appendingPathComponent("archive", isDirectory: true)
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    let link = temp.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
    let sibling = temp.appendingPathComponent("ws2/a.pdf")
    check(PDFRouting.isInside(sub.appendingPathComponent("a.pdf"), root)
          && PDFRouting.isInside(link.appendingPathComponent("archive/a.pdf"), root)
          && !PDFRouting.isInside(sibling, root) && !PDFRouting.isInside(root, root),
          "workspace 안의 PDF만 고른다(하위 폴더·심링크 포함, 이름만 비슷한 옆 폴더 제외)")
    let defaults = UserDefaults(suiteName: "pmcheck.route")!
    defaults.removeObject(forKey: PDFRouting.libraryFolderKey)
    let unset = PDFRouting.workspaceFolder(defaults: defaults)
    defaults.set(root.path, forKey: PDFRouting.libraryFolderKey)
    check(unset == nil && PDFRouting.workspaceFolder(defaults: defaults)?.path == root.path,
          "PaperLibrary 설정의 workspace 폴더를 읽는다")
    defaults.removePersistentDomain(forName: "pmcheck.route")
    try? FileManager.default.removeItem(at: temp)
}

// MARK: 저자 칸의 ORCID·화면 문구
do {
    // Zotero의 ACM 수집기가 저자 사이에 ORCID 주소와 "View Profile"을 저자로 넣은 경우(SimGCF).
    let junk = [Creator(role: "author", family: "Liu", given: "Feng"),
                Creator(role: "author", family: "https://orcid.org/0009-0009-1384-1179", given: nil),
                Creator(role: "author", family: "View Profile", given: nil),
                Creator(role: "author", family: "Cang", given: "Hao"),
                Creator(role: "author", family: "Yuan https://orcid.org/0000-0002-7592-8925", given: "Huanhuan"),
                Creator(role: "author", family: "0000-0001-5659-7457", given: ""),
                Creator(role: "author", family: "OpenAI", given: nil)]
    let people = Creator.people(junk)
    check(people.map { [$0.given, $0.family].compactMap { $0 }.joined(separator: " ") } == ["Feng Liu", "Hao Cang", "Huanhuan Yuan", "OpenAI"],
          "저자에서 ORCID 주소·번호와 View Profile을 뺀다 (\(people))")
    let url = libDir.appendingPathComponent("orcid-\(UUID().uuidString).sqlite")
    var paper = PaperMetadata()
    paper.type = "conferencePaper"
    paper.title = "How do graph signals affect recommendation"
    paper.date = "2026"
    paper.creators = Array(junk.prefix(4))
    let lib = try Library(url: url)
    let id = try lib.add(paper, citationKey: "SimGCF", collectionID: nil)
    check(try lib.item(id)!.creators.count == 2, "저장할 때도 거른다")
    // 예전 버전이 그대로 저장해 둔 행은 다음에 열 때 DB에서 지운다.
    try lib.db.run("INSERT INTO creators (item_id, position, role, family, given) VALUES (?, 9, 'author', 'https://orcid.org/0000-0001-8980-4950', NULL)", [.int(id)])
    let reopened = try Library(url: url)
    let left = try reopened.db.query("SELECT family FROM creators WHERE item_id = ?", [.int(id)]).compactMap { $0["family"] }
    check(left == ["Liu", "Cang"], "열 때 DB에 남은 ORCID 행을 지운다 (\(left))")
    let apa = Citation.plain(try reopened.item(id)!, style: .apa)
    check(!apa.contains("orcid") && !apa.contains("View Profile"), "참고문헌에 ORCID가 없다 (\(apa))")
}

// MARK: 학술지 논문 번호와 종류 고치기
do {
    check(ArticleNumber.separated(["pages": "12:1–12:25"], type: "journalArticle") == ["articleNumber": "12", "pages": "1-25"],
          "ACM의 12:1–12:25를 논문 12, 1–25쪽으로 나눈다")
    check(ArticleNumber.separated(["pages": "103403"], type: "journalArticle") == ["articleNumber": "103403"],
          "끝 쪽 없는 큰 숫자는 논문 번호")
    check(ArticleNumber.separated(["pages": "e1002345"], type: "journalArticle") == ["articleNumber": "e1002345"], "e로 시작하는 논문 번호")
    check(ArticleNumber.separated(["pages": "5"], type: "journalArticle") == ["pages": "5"], "한 쪽짜리 논문의 쪽은 그대로")
    check(ArticleNumber.separated(["pages": "299-319"], type: "journalArticle") == ["pages": "299-319"], "쪽 범위는 그대로")
    check(ArticleNumber.separated(["pages": "103403"], type: "conferencePaper") == ["pages": "103403"], "학술지만 본다")
    check(ArticleNumber.separated(["pages": "103403", "articleNumber": "103403"], type: "journalArticle") == ["articleNumber": "103403"],
          "CrossRef가 쪽과 논문 번호를 같게 주면 쪽을 뺀다")
    let footer = "ACM Transactions on Information Systems, Vol. 41, No. 1, Article 12. Publication date: January 2023."
    check(ArticleNumber.inPDFText("Revisiting negative sampling\n12\n" + footer) == "12", "ACM PDF 첫 쪽에서 논문 번호를 읽는다")
    check(ArticleNumber.inPDFText("ACMComputingSurveys, Vol. 56,No.1,Article 19.Publicationdate:August 2023.") == "19",
          "PDFKit이 띄어쓰기를 뺀 꼬리말도 읽는다")
    check(ArticleNumber.inPDFText("Proceedings of KDD '24, Barcelona, Spain. Article 5 shows") == nil, "꼬리말 꼴이 아니면 읽지 않는다")
    let numbered = PaperMetadata.crossref(Data(#"{"message":{"title":["A"],"type":"journal-article","container-title":["Information Processing & Management"],"page":"103403","article-number":"103403"}}"#.utf8))
    check(numbered?.fields["articleNumber"] == "103403", "CrossRef의 article-number를 읽는다")
    let pnas = PaperMetadata.page(meta: [("citation_title", "X"), ("citation_journal_title", "Proceedings of the National Academy of Sciences")], url: nil, title: nil)
    check(pnas.type == "journalArticle", "PNAS는 이름에 Proceedings가 있어도 학술지")

    let url = libDir.appendingPathComponent("artnum-\(UUID().uuidString).sqlite")
    let lib = try Library(url: url)
    var paper = PaperMetadata()
    paper.type = "journalArticle"
    paper.title = "Revisiting negative sampling vs. non-sampling in implicit recommendation"
    paper.date = "2023"
    paper.creators = [Creator(role: "author", family: "Chen", given: "Chong")]
    paper.venue = "ACM Transactions on Information Systems"
    paper.doi = "10.1145/3522672"
    paper.fields = ["volume": "41", "issue": "1", "pages": "1-25"]
    let acmID = try lib.add(paper, citationKey: "chen2023", collectionID: nil)
    // 예전 버전·Zotero가 넣어 둔 값: pages의 논문 번호, 학술지로 들어온 NeurIPS 논문, 사용자가 학술지로 고친 학회 이름.
    func insert(_ type: String, _ venue: String, _ fields: String) throws -> Int64 {
        try lib.db.run("INSERT INTO items (key, type, title, venue, fields, added_at, modified_at) VALUES (?, ?, 'T', ?, ?, '', '')",
                       [.text(UUID().uuidString), .text(type), .text(venue), .text(fields)])
        return lib.db.lastInsertID
    }
    let ipm = try insert("journalArticle", "Information Processing & Management", #"{"pages":"103403","volume":"60"}"#)
    let neurips = try insert("journalArticle", "Advances in Neural Information Processing Systems",
                             #"{"pages":"59532-59569","publicationTitle":"Advances in Neural Information Processing Systems"}"#)
    let kept = try insert("journalArticle", "Proceedings of the Workshop", #"{"_edited":"type"}"#)
    let reopened = try Library(url: url)
    let ipmItem = try reopened.item(ipm)!, neuripsItem = try reopened.item(neurips)!
    check(ipmItem.fields == ["articleNumber": "103403", "volume": "60"], "열 때 pages의 논문 번호를 옮긴다 (\(ipmItem.fields))")
    check(neuripsItem.type == "conferencePaper" && neuripsItem.fields["proceedingsTitle"] == "Advances in Neural Information Processing Systems"
          && neuripsItem.fields["publicationTitle"] == nil, "학술지로 들어온 NeurIPS 논문을 학회 논문으로 (\(neuripsItem.type))")
    check(try reopened.item(kept)!.type == "journalArticle", "사용자가 고친 종류는 그대로")

    var acm = try reopened.item(acmID)!
    check(ArticleNumber.needsLookup(acm), "1쪽에서 시작하는 학술지 논문은 번호를 찾아본다")
    var m = PaperMetadata(acm)
    m.fields["articleNumber"] = "12"
    try reopened.update(acmID, with: m, citationKey: acm.citationKey)
    acm = try reopened.item(acmID)!
    check(!ArticleNumber.needsLookup(acm), "번호가 있으면 다시 찾지 않는다")
    let apa = Citation.plain(acm, style: .apa), ieee = Citation.plain(acm, style: .ieee), acmRef = Citation.plain(acm, style: .acm)
    check(apa.contains("ACM Transactions on Information Systems, 41(1), Article 12. https://doi.org"), "APA는 쪽 대신 Article 12 (\(apa))")
    check(ieee.contains("vol. 41, no. 1, Art. no. 12, 2023") && !ieee.contains("pp."), "IEEE는 Art. no. 12 (\(ieee))")
    check(acmRef.contains("41, 1 (2023), Article 12, 25 pages."), "ACM은 Article 12, 25 pages (\(acmRef))")
    let ipmAPA = Citation.plain(ipmItem, style: .apa)
    check(ipmAPA.contains(", 60, Article 103403") || ipmAPA.contains("60, Article 103403"), "논문 번호만 있는 학술지 (\(ipmAPA))")
}

// MARK: DOI 하나로: 숨은 arXiv ID
do {
    let lib = try Library(url: libDir.appendingPathComponent("arxivlink-\(UUID().uuidString).sqlite"))
    var lora = PaperMetadata()
    lora.type = "conferencePaper"
    lora.title = "LoRA: Low-rank adaptation of large language models"
    lora.creators = [Creator(role: "author", family: "Hu", given: "Edward J.")]
    lora.date = "2022"
    lora.venue = "International Conference on Learning Representations"
    lora.arxivID = "2106.09685"
    lora.url = "https://openreview.net/forum?id=nZeVKeeFYf9"
    let conf = try lib.item(try lib.add(lora, citationKey: "hu2022lora", collectionID: nil))!
    let apa = Citation.plain(conf, style: .apa)
    check(apa.hasSuffix("https://openreview.net/forum?id=nZeVKeeFYf9") && !apa.contains("48550"),
          "DOI 없는 학회 논문은 arXiv DOI 대신 주소를 링크로 (\(apa))")
    var pre = PaperMetadata()
    pre.type = "preprint"
    pre.title = "A preprint"
    pre.creators = [Creator(role: "author", family: "Kim", given: "Min")]
    pre.date = "2025"
    pre.venue = "arXiv"
    pre.doi = "10.48550/arXiv.2501.00002"
    pre.arxivID = "2501.00001"   // DOI만 고치고 남은 옛 값
    let preprint = try lib.item(try lib.add(pre, citationKey: "kim2025", collectionID: nil))!
    let preAPA = Citation.plain(preprint, style: .apa), preIEEE = Citation.plain(preprint, style: .ieee)
    check(preAPA.contains("(arXiv:2501.00002)") && preIEEE.contains("arXiv:2501.00002") && !preAPA.contains("2501.00001"),
          "프리프린트의 arXiv 번호는 DOI에서 읽는다 (\(preAPA))")
}

// MARK: 참고문헌 문장
do {
    let citeLib = try Library(url: libDir.appendingPathComponent("citation-\(UUID().uuidString).sqlite"))
    var paper = PaperMetadata()
    paper.type = "conferencePaper"
    paper.title = "LightGCN: Simplifying and powering graph convolution network for recommendation"
    paper.creators = [Creator(role: "author", family: "He", given: "Xiangnan"), Creator(role: "author", family: "Deng", given: "Kuan"),
                      Creator(role: "author", family: "Wang", given: "Xiang")]
    paper.date = "2020-07-25"
    paper.venue = "Proceedings of the 43rd International ACM SIGIR Conference on Research and Development in Information Retrieval"
    paper.doi = "10.1145/3397271.3401063"
    paper.fields = ["pages": "639-648", "publisher": "ACM", "series": "SIGIR '20"]
    let conf = try citeLib.item(try citeLib.add(paper, citationKey: "he2020lightgcn", collectionID: nil))!
    var article = PaperMetadata()
    article.type = "journalArticle"
    article.title = "Quasi-oracle estimation of heterogeneous treatment effects"
    article.creators = [Creator(role: "author", family: "Nie", given: "Xinkun"), Creator(role: "author", family: "Wager", given: "Stefan")]
    article.date = "2021"
    article.fields = ["publicationTitle": "Biometrika", "volume": "108", "issue": "2", "pages": "299-319"]
    let journal = try citeLib.item(try citeLib.add(article, citationKey: "nie2021quasi", collectionID: nil))!
    check(Citation.plain(conf, style: .apa) == "He, X., Deng, K., & Wang, X. (2020). LightGCN: Simplifying and powering graph convolution network for recommendation. In Proceedings of the 43rd International ACM SIGIR Conference on Research and Development in Information Retrieval (pp. 639–648). ACM. https://doi.org/10.1145/3397271.3401063"
          && Citation.pieces(conf, style: .apa).first { $0.italic }?.text == paper.venue, "APA 학회 논문 (\(Citation.plain(conf, style: .apa)))")
    check(Citation.plain(journal, style: .apa) == "Nie, X., & Wager, S. (2021). Quasi-oracle estimation of heterogeneous treatment effects. Biometrika, 108(2), 299–319.",
          "APA 학술지 (\(Citation.plain(journal, style: .apa)))")
    check(Citation.plain(conf, style: .ieee) == "X. He, K. Deng, and X. Wang, “LightGCN: Simplifying and powering graph convolution network for recommendation,” in Proceedings of the 43rd International ACM SIGIR Conference on Research and Development in Information Retrieval, 2020, pp. 639–648, doi: 10.1145/3397271.3401063.",
          "IEEE (\(Citation.plain(conf, style: .ieee)))")
    try citeLib.addTag("/To Do", to: conf.id)
    try citeLib.addTag("to do", to: journal.id)
    try citeLib.addTag("/To Do", to: conf.id)
    check(try citeLib.tags() == ["/To Do"] && citeLib.item(conf.id)?.tags == ["/To Do"] && citeLib.item(journal.id)?.tags == ["/To Do"],
          "태그 붙이기: 앞의 / 와 대소문자가 달라도 같은 태그")
    let statuses = ["/To Do", "/In Process", "/Verified"]
    try citeLib.addTag("Reading list", to: conf.id)
    try citeLib.setTag("/In Process", of: [conf.id, journal.id], removing: statuses)
    check(try citeLib.item(conf.id)?.tags == ["/In Process", "Reading list"] && (try citeLib.item(journal.id)?.tags == ["/In Process"]),
          "상태 바꾸기: 다른 상태 태그만 떼고 새 상태를 붙인다")
    try citeLib.setTag(nil, of: [journal.id], removing: statuses)
    check(try citeLib.item(journal.id)?.tags == [], "상태 None: 상태 태그를 모두 뗀다")
    try citeLib.renameTag("/In Process", to: "/Reading")
    check(try citeLib.item(conf.id)?.tags == ["/Reading", "Reading list"], "태그 이름 바꾸기")
    try citeLib.renameTag("/Reading", to: "reading list")
    check(try citeLib.item(conf.id)?.tags == ["Reading list"] && !(try citeLib.tags()).contains("/Reading"), "같은 이름으로 바꾸면 합친다")
    try citeLib.deleteTag("Reading list")
    check(try citeLib.item(conf.id)?.tags == [] && !(try citeLib.tags()).contains("Reading list") && (try citeLib.item(conf.id)) != nil,
          "태그 지우기: 논문은 남는다")
    // 손으로 고친 칸은 다시 채워도(확장, PDF의 DOI) 그대로
    var fixed = PaperMetadata(try citeLib.item(journal.id)!)
    fixed.title = "Quasi-oracle estimation (fixed)"
    fixed.fields["pages"] = "300-320"
    try citeLib.edit(journal.id, to: fixed, citationKey: "nie2021fixed")
    let editedJournal = try citeLib.item(journal.id)!
    check(Library.editedFields(of: editedJournal) == ["title", "pages", "citationKey"] && editedJournal.title == fixed.title,
          "편집: 바뀐 칸만 기억 (\(Library.editedFields(of: editedJournal).sorted()))")
    var refetched = PaperMetadata(journal)
    refetched.fields["pages"] = "299-319"
    refetched.abstract = "New abstract"
    try citeLib.update(journal.id, with: refetched, citationKey: "nie2021")
    let after = try citeLib.item(journal.id)!
    check(after.title == fixed.title && after.fields["pages"] == "300-320" && after.citationKey == "nie2021fixed"
          && after.abstract == "New abstract" && Library.editedFields(of: after) == Library.editedFields(of: editedJournal),
          "다시 채워도 고친 칸은 지키고 나머지는 바꾼다")
    check(Citation.list([conf, journal], style: .apa).first?.first?.text.hasPrefix("He") == true
          && Citation.list([journal, conf], style: .ieee).first?.first?.text == "[1] ", "여러 편: APA는 저자순, IEEE는 번호")
}

// 실제 CrossRef·arXiv(네트워크가 될 때만)
final class Box<T> { var value: T?; init() {} }
let online = Box<(PaperMetadata, [String])>()
// MARK: BibTeX (Copy BibTeX, ⌘⇧B)
do {
    let lib = try Library(url: libDir.appendingPathComponent("bibtex-\(UUID().uuidString).sqlite"))
    var conf = PaperMetadata()
    conf.type = "conferencePaper"
    conf.title = "LightGCN: Simplifying and powering graph convolution network for recommendation"
    conf.creators = [Creator(role: "author", family: "He", given: "Xiangnan"), Creator(role: "author", family: "Deng", given: "Kuan")]
    conf.date = "2020-07-25"
    conf.doi = "10.1145/3397271.3401063"
    conf.fields = ["proceedingsTitle": "Proceedings of the 43rd International ACM SIGIR Conference", "pages": "639-648",
                   "publisher": "ACM", "place": "New York, NY, USA", "series": "SIGIR '20"]
    let confBib = BibTeX.entry(try lib.item(try lib.add(conf, citationKey: "he2020lightgcn", collectionID: nil))!)
    check(confBib.hasPrefix("@inproceedings{he2020lightgcn,\n"), "학회 논문은 @inproceedings와 citation key (\(confBib))")
    check(confBib.contains("title = {{LightGCN}: Simplifying and powering graph convolution network for recommendation}"),
          "대문자가 섞인 낱말만 {}로 지킨다")
    check(confBib.contains("author = {He, Xiangnan and Deng, Kuan}") && confBib.contains("pages = {639--648}")
          && confBib.contains("booktitle = {Proceedings of the 43rd International ACM SIGIR Conference}")
          && confBib.contains("year = {2020}") && confBib.contains("doi = {10.1145/3397271.3401063}") && !confBib.contains("url ="),
          "저자, 쪽 범위 --, booktitle, 연도, DOI가 있으면 url 생략")

    var journal = PaperMetadata()
    journal.type = "journalArticle"
    journal.title = "Effects of R&D on 50% of firms_x"
    journal.creators = [Creator(role: "author", family: "OpenAI", given: nil)]
    journal.date = "2023"
    journal.fields = ["publicationTitle": "Information Processing & Management", "volume": "60", "issue": "3", "articleNumber": "103403"]
    let journalBib = BibTeX.entry(try lib.item(try lib.add(journal, citationKey: nil, collectionID: nil))!)
    check(journalBib.hasPrefix("@article{item"), "citation key가 없으면 item<번호> (\(journalBib))")
    check(journalBib.contains("title = {Effects of {R\\&D} on 50\\% of firms\\_x}") && journalBib.contains("journal = {Information Processing \\& Management}"),
          "LaTeX 특수 문자를 이스케이프")
    check(journalBib.contains("author = {{OpenAI}}") && journalBib.contains("number = {3}") && journalBib.contains("articleno = {103403}"),
          "이름 하나뿐인 저자는 {{}}, issue → number, 논문 번호")
    check(!journalBib.contains("numpages"), "쪽이 없으면 numpages도 없다")

    // 학술지 약칭: 기본은 전체 이름, 한 번만 약칭으로 복사. 번호 매긴 논문은 1부터 시작하는 쪽에서 numpages.
    var acm = PaperMetadata()
    acm.type = "journalArticle"
    acm.title = "Serendipity in recommender systems"
    acm.date = "2024"
    acm.fields = ["publicationTitle": "ACM Transactions on Information Systems", "journalAbbreviation": "ACM Trans. Inf. Syst.",
                  "articleNumber": "50", "pages": "1–25"]
    let acmFull = BibTeX.entry(acm, key: "acm2024"), acmShort = BibTeX.entry(acm, key: "acm2024", options: BibTeXOptions(abbreviateJournals: true))
    check(acmFull.contains("journal = {ACM Transactions on Information Systems}") && acmShort.contains("journal = {ACM Trans. Inf. Syst.}"),
          "journal: 기본은 전체 이름, abbreviateJournals면 약칭")
    check(acmFull.contains("numpages = {25}") && acmFull.contains("articleno = {50}"), "논문 번호가 있으면 쪽 1–25에서 numpages 25")
    check(BibTeX.entry(journal, key: "x", options: BibTeXOptions(abbreviateJournals: true)).contains("journal = {Information Processing \\& Management}"),
          "약칭이 없으면 약칭 복사에서도 전체 이름")
    check(BibTeX.numberOfPages("639-648") == nil && BibTeX.numberOfPages("1-37") == "37", "1쪽에서 시작할 때만 쪽수를 센다")

    var pre = PaperMetadata()
    pre.type = "preprint"
    pre.title = "Attention is all you need"
    pre.creators = [Creator(role: "author", family: "Vaswani", given: "Ashish")]
    pre.date = "2017"
    pre.arxivID = "1706.03762"
    pre.url = "https://arxiv.org/abs/1706.03762"
    let preBib = BibTeX.entry(try lib.item(try lib.add(pre, citationKey: "vaswani2017", collectionID: nil))!)
    check(preBib.hasPrefix("@misc{vaswani2017,") && preBib.contains("eprint = {1706.03762}") && preBib.contains("archivePrefix = {arXiv}")
          && preBib.contains("url = {https://arxiv.org/abs/1706.03762}"), "arXiv 프리프린트는 @misc와 eprint (\(preBib))")
    var sog = PaperMetadata()
    sog.title = "Search on graph"
    check(Naming.citationKey(pattern: "SoG", metadata: sog, taken: ["SOG"]) == "SoGa", "대소문자만 다른 citation key도 겹친 것으로 본다")
    check(BibTeX.entries([try lib.item(1)!, try lib.item(3)!]).contains("}\n\n@misc{"), "여러 항목은 빈 줄로 나눈다")

    // Settings → BibTeX: 뺄 필드, DOI가 있어도 url, month, keywords(상태 태그 제외)
    try lib.addTag("GNN", to: 1)
    try lib.addTag("To Do", to: 1)
    let all = BibTeX.entry(try lib.item(1)!, options: BibTeXOptions(hiddenTags: ["to do"]))
    check(all.contains("  month = jul,") && all.contains("keywords = {GNN}") && !all.contains("To Do"),
          "month는 괄호 없는 약어, keywords에서 상태 태그는 뺀다 (\(all))")
    let trimmed = BibTeX.entry(try lib.item(1)!, options: BibTeXOptions(omitted: ["pages", "Publisher", "keywords", "title"]))
    check(!trimmed.contains("pages =") && !trimmed.contains("publisher =") && !trimmed.contains("keywords =") && trimmed.contains("title ="),
          "고른 필드는 빼고 title은 늘 남긴다")
    var linked = conf
    linked.url = "https://dl.acm.org/doi/10.1145/3397271.3401063"
    let linkedID = try lib.add(linked, citationKey: "linked", collectionID: nil)
    let linkedEntry = try lib.item(linkedID)!
    check(!BibTeX.entry(linkedEntry).contains("url =")
          && BibTeX.entry(linkedEntry, options: BibTeXOptions(urlWithDOI: true)).contains("url = {https://dl.acm.org/"),
          "DOI가 있으면 url은 설정을 켰을 때만")
    let noEprint = BibTeX.entry(try lib.item(3)!, options: BibTeXOptions(omitted: ["eprint", "archiveprefix", "primaryclass"]))
    check(!noEprint.contains("eprint") && noEprint.contains("howpublished = {arXiv:1706.03762}"),
          "eprint를 빼면 arXiv 번호를 howpublished로 남긴다 (\(noEprint))")
}

// MARK: DBLP (확장이 받아 온 검색 결과·.bib), OpenReview
do {
    let search = """
    {"result":{"hits":{"@total":"3","hit":[
     {"info":{"authors":{"author":[{"@pid":"1","text":"Xiangnan He 0001"},{"@pid":"2","text":"Kuan Deng"}]},
      "title":"LightGCN: Simplifying and Powering Graph Convolution Network for Recommendation.","venue":"CoRR","year":"2020",
      "type":"Informal and Other Publications","key":"journals/corr/abs-2002-02126","doi":"10.48550/ARXIV.2002.02126"}},
     {"info":{"authors":{"author":[{"@pid":"1","text":"Xiangnan He 0001"},{"@pid":"2","text":"Kuan Deng"}]},
      "title":"LightGCN: Simplifying and Powering Graph Convolution Network for Recommendation.","venue":"SIGIR","pages":"639-648",
      "year":"2020","type":"Conference and Workshop Papers","key":"conf/sigir/0001DWLZ020","doi":"10.1145/3397271.3401063",
      "ee":"https://doi.org/10.1145/3397271.3401063"}},
     {"info":{"authors":{"author":{"@pid":"3","text":"Someone Else"}},"title":"Unrelated.","venue":"KDD","year":"2019",
      "type":"Conference and Workshop Papers","key":"conf/kdd/X19"}}]}}}
    """
    let hits = DBLP.hits(Data(search.utf8))
    check(hits.count == 3 && hits[1].authors == ["Xiangnan He", "Kuan Deng"] && hits[2].authors == ["Someone Else"]
          && hits[1].title.hasSuffix("Recommendation"), "DBLP 검색 결과: 저자 번호와 제목 끝 마침표를 뗀다")
    let hit = DBLP.match(hits, title: "LightGCN: Simplifying and powering graph convolution network for recommendation", firstAuthor: "He")
    check(hit?.key == "conf/sigir/0001DWLZ020", "CoRR 프리프린트가 아니라 학회 논문을 고른다")
    check(DBLP.match(hits, title: "LightGCN: Simplifying and powering graph convolution network for recommendation", firstAuthor: "Kim") == nil,
          "첫 저자가 다르면 고르지 않는다")
    let bib = """
    @inproceedings{DBLP:conf/nips/HoJA20,
      author       = {Jonathan Ho and
                      Ajay Jain and
                      Pieter Abbeel},
      title        = {Denoising Diffusion Probabilistic Models},
      booktitle    = {Advances in Neural Information Processing Systems 33: Annual Conference
                      on Neural Information Processing Systems 2020, NeurIPS 2020, December
                      6-12, 2020, virtual},
      year         = {2020},
      url          = {https://proceedings.neurips.cc/paper/2020/hash/4c5bcfec-Abstract.html},
    }
    """
    let fields = BibTeXReader.fields(bib)?.fields ?? [:]
    check(fields["author"] == "Jonathan Ho and Ajay Jain and Pieter Abbeel" && fields["year"] == "2020", "BibTeX 읽기: 여러 줄 값")
    let nips = DBLP.Hit(key: "conf/nips/HoJA20", title: "Denoising Diffusion Probabilistic Models", authors: ["Jonathan Ho"], venue: "NeurIPS",
                        year: 2020, type: "Conference and Workshop Papers", pages: nil, volume: nil, number: nil, doi: nil,
                        ee: "https://proceedings.neurips.cc/paper/2020/hash/4c5bcfec-Abstract.html")
    let nipsMeta = DBLP.metadata(nips, bib: fields)
    check(nipsMeta.venue == "Advances in Neural Information Processing Systems 33: Annual Conference on Neural Information Processing Systems 2020"
          && nipsMeta.url?.contains("neurips.cc") == true && nipsMeta.type == "conferencePaper",
          "학회 전체 이름에서 약칭·날짜·장소를 뗀다 (\(nipsMeta.venue ?? "-"))")
    let iclrBook = "The Ninth International Conference on Learning Representations, {ICLR} 2021, Virtual Event, Austria, May 3-7, 2021"
    let sigirBook = "Proceedings of the 43rd International {ACM} {SIGIR} conference on research and development in Information Retrieval, {SIGIR} 2020, Virtual Event, China, July 25-30, 2020"
    let iclr = DBLP.metadata(nips, bib: ["booktitle": iclrBook]).venue
    let sigir = DBLP.metadata(nips, bib: ["booktitle": sigirBook]).venue
    check(iclr == "The Ninth International Conference on Learning Representations"
          && sigir == "Proceedings of the 43rd International ACM SIGIR conference on research and development in Information Retrieval",
          "ICLR·SIGIR 이름 (\(iclr ?? "-") / \(sigir ?? "-"))")
    let acm = DBLP.Hit(key: "journals/tois/X", title: "T", authors: [], venue: "ACM Trans. Inf. Syst.", year: 2023, type: "Journal Articles",
                       pages: "12:1-12:25", volume: "41", number: "1", doi: nil, ee: nil)
    check(DBLP.metadata(acm).fields[ArticleNumber.key] == "12" && DBLP.metadata(acm).fields["pages"] == nil, "ACM 학술지 쪽 12:1-12:25 → 논문 번호 12")
    let uai = DBLP.venueName("{UAI} 2009, Proceedings of the Twenty-Fifth Conference on Uncertainty in Artificial Intelligence, Montreal, QC, Canada, June 18-21, 2009")
    check(uai == "Proceedings of the Twenty-Fifth Conference on Uncertainty in Artificial Intelligence", "약칭·연도가 앞에 온 학회 이름 (\(uai))")
    check(DBLP.plainURL(#"http://papers.nips.cc/paper\_files/paper/2023/hash/x.html"#) == "http://papers.nips.cc/paper_files/paper/2023/hash/x.html",
          "BibTeX 주소의 \\_ 이스케이프를 푼다")
    check(DBLP.conferenceMonth("The Ninth International Conference on Learning Representations, {ICLR} 2021, Virtual Event, Austria, May 3-7, 2021") == 5
          && DBLP.conferenceMonth("Proceedings of the 2nd Workshop") == nil, "학회 이름 끝의 개최 달")
    check(DBLP.metadata(nips, bib: ["booktitle": iclrBook]).date == "2020-05", "학회 달로 날짜를 만든다")
    check(DBLPCheck.pageKey("1–22") == DBLPCheck.pageKey("2:1-2:22") && DBLPCheck.pageKey("855-860") != DBLPCheck.pageKey("11966-11976"),
          "ACM 논문 번호:쪽을 쪽 범위와 같게 본다")

    // 서재 항목과 견주기
    let lib = try Library(url: libDir.appendingPathComponent("dblp-\(UUID().uuidString).sqlite"))
    var mine = PaperMetadata()
    mine.type = "conferencePaper"
    mine.title = "LightGCN: Simplifying and powering graph convolution network for recommendation"
    mine.creators = [Creator(role: "author", family: "He", given: "Xiangnan")]
    mine.date = "2021-07-25"
    mine.fields = ["pages": "1-10"]
    let id = try lib.add(mine, citationKey: "he2020", collectionID: nil)
    let found = DBLP.metadata(hits[1], bib: ["booktitle": sigirBook, "publisher": "{ACM}"])
    let applied = DBLPCheck.apply(found, key: hits[1].key, to: try lib.item(id)!)
    check(applied?.venue?.hasPrefix("Proceedings of the 43rd") == true && applied?.fields["proceedingsTitle"] == applied?.venue
          && applied?.doi == "10.1145/3397271.3401063" && applied?.fields["publisher"] == "ACM"
          && applied?.fields["pages"] == "1-10" && applied?.date == "2021-07-25", "빈 칸만 채우고 있는 값은 두다")
    try lib.update(id, with: applied!, citationKey: "he2020")
    var entry = try lib.item(id)!
    let record = DBLPCheck.record(of: entry)
    check(record?.differences == ["pages": "639-648", "year": "2020-07"], "다른 값은 적어 둔다(날짜는 학회 달까지) (\(record?.differences ?? [:]))")
    try lib.edit(id, to: DBLPCheck.useDBLP("pages", in: entry)!, citationKey: entry.citationKey)
    entry = try lib.item(id)!
    check(entry.fields["pages"] == "639-648" && DBLPCheck.record(of: entry)?.differences == ["year": "2020-07"]
          && !Library.editedFields(of: entry).contains(DBLPCheck.fieldKey), "Use DBLP’s: 그 값만 바꾸고 기록은 고친 칸으로 치지 않는다")
    try lib.edit(id, to: DBLPCheck.keep("year", in: entry)!, citationKey: entry.citationKey)
    entry = try lib.item(id)!
    check(entry.year == 2021 && DBLPCheck.record(of: entry)?.differences.isEmpty == true, "Keep Mine: 지금 값을 둔다")
    if let again = DBLPCheck.apply(found, key: hits[1].key, to: entry) { try lib.update(id, with: again, citationKey: entry.citationKey) }
    check(DBLPCheck.record(of: try lib.item(id)!)?.differences.isEmpty == true, "지키기로 한 값은 다시 확인해도 묻지 않는다")
    var monthly = found
    monthly.date = "2020-07"
    let keptYear = try lib.item(id)!
    check(DBLPCheck.apply(monthly, key: hits[1].key, to: keptYear).map { _ in true } == nil
          || DBLPCheck.apply(monthly, key: hits[1].key, to: keptYear).flatMap { $0.fields[DBLPCheck.fieldKey] }?.contains("2020-07") == false,
          "연도를 지키기로 했으면 같은 연도의 달 날짜도 묻지 않는다")

    // Verified 논문: 빈 칸을 채우지 않고 다른 값만 묻는다. 연도뿐인 날짜는 달까지 알면 묻는다.
    var verified = PaperMetadata()
    verified.type = "conferencePaper"
    verified.title = mine.title
    verified.creators = mine.creators
    verified.date = "2020"
    verified.venue = "SIGIR"
    let verifiedID = try lib.add(verified, citationKey: "verified2020", collectionID: nil)
    try lib.setTag("/Verified", of: [verifiedID], removing: [])
    let verifiedEntry = try lib.item(verifiedID)!
    check(DBLPCheck.isVerified(verifiedEntry) && DBLPCheck.dateNeedsCheck(verifiedEntry, year: 2020), "Verified·연도뿐인 날짜를 알아본다")
    let verifiedApplied = DBLPCheck.apply(found, key: hits[1].key, to: verifiedEntry)
    if let verifiedApplied { try lib.update(verifiedID, with: verifiedApplied, citationKey: "verified2020") }
    let verifiedAfter = try lib.item(verifiedID)!
    check(verifiedAfter.fields["pages"] == nil && verifiedAfter.doi == nil && verifiedAfter.date == "2020"
          && DBLPCheck.record(of: verifiedAfter)?.differences == ["year": "2020-07"],
          "Verified: 빈 칸은 두고 날짜(달까지)만 묻는다 (\(DBLPCheck.record(of: verifiedAfter)?.differences ?? [:]))")

    // arXiv 프리프린트 → 출판본
    var pre = PaperMetadata()
    pre.type = "preprint"
    pre.title = "Denoising diffusion probabilistic models"
    pre.creators = [Creator(role: "author", family: "Ho", given: "Jonathan")]
    pre.date = "2020-06-19"
    pre.doi = "10.48550/arXiv.2006.11239"
    pre.arxivID = "2006.11239"
    pre.venue = "arXiv"
    pre.fields = ["repository": "arXiv", "archiveID": "arXiv:2006.11239"]
    let preID = try lib.add(pre, citationKey: "ho2020denoising", collectionID: nil)
    try lib.update(preID, with: DBLPCheck.apply(nipsMeta, key: nips.key, to: try lib.item(preID)!)!, citationKey: "ho2020denoising")
    var preEntry = try lib.item(preID)!
    check(preEntry.type == "preprint" && DBLPCheck.record(of: preEntry)?.published?.type == "conferencePaper",
          "프리프린트는 그대로 두고 출판본을 적어 둔다")
    try lib.edit(preID, to: DBLPCheck.usePublished(in: preEntry)!, citationKey: preEntry.citationKey)
    preEntry = try lib.item(preID)!
    check(preEntry.type == "conferencePaper" && preEntry.venue?.hasPrefix("Advances in Neural") == true
          && preEntry.fields["proceedingsTitle"] == preEntry.venue && preEntry.fields["repository"] == nil
          && preEntry.doi == nil && preEntry.arxivID == "2006.11239" && preEntry.url?.contains("neurips.cc") == true
          && preEntry.citationKey == "ho2020denoising" && preEntry.title == pre.title,
          "Use Published Version: 종류·학회·주소를 바꾸고 제목·key·arXiv 번호는 둔다")
    check(BibTeX.entry(preEntry).hasPrefix("@inproceedings{ho2020denoising,") && BibTeX.entry(preEntry).contains("booktitle = {Advances"),
          "출판본은 @inproceedings로 내보낸다")

    var pre2 = pre
    pre2.title = "Another preprint"
    pre2.doi = "10.48550/arXiv.2101.00001"
    pre2.arxivID = "2101.00001"
    let pre2ID = try lib.add(pre2, citationKey: nil, collectionID: nil)
    try lib.update(pre2ID, with: DBLPCheck.apply(nipsMeta, key: "conf/x/Y", to: try lib.item(pre2ID)!)!, citationKey: nil)
    try lib.edit(pre2ID, to: DBLPCheck.keepPreprint(try lib.item(pre2ID)!)!, citationKey: nil)
    let kept = try lib.item(pre2ID)!
    check(kept.type == "preprint" && DBLPCheck.record(of: kept)?.published == nil
          && DBLPCheck.apply(nipsMeta, key: "conf/x/Y", to: kept) == nil, "Keep Preprint: 같은 출판본은 다시 묻지 않는다")

    // OpenReview
    let accepted = """
    {"notes":[{"id":"YicbFdNTTy","forum":"YicbFdNTTy","pdate":1610000000000,"content":{
      "title":{"value":"An Image is Worth 16x16 Words: Transformers for Image Recognition at Scale"},
      "authors":{"value":["Alexey Dosovitskiy","Lucas Beyer"]},"venue":{"value":"ICLR 2021 Oral"},"venueid":{"value":"ICLR.cc/2021/Conference"},
      "_bibtex":{"value":"@inproceedings{\\ndosovitskiy2021an,\\ntitle={An Image is Worth 16x16 Words},\\nbooktitle={International Conference on Learning Representations},\\nyear={2021},\\n}"}}}]}
    """
    let or = OpenReview.metadata(Data(accepted.utf8))
    check(or?.type == "conferencePaper" && or?.venue == "International Conference on Learning Representations" && or?.date == "2021"
          && or?.creators.first?.family == "Dosovitskiy" && or?.url == "https://openreview.net/forum?id=YicbFdNTTy",
          "OpenReview 채택 논문 (\(or?.venue ?? "-"))")
    let submitted = """
    {"notes":[{"id":"abc","content":{"title":"Some paper","authors":["A B"],"venue":"Submitted to ICLR 2024","venueid":"ICLR.cc/2024/Conference/Submission"}}]}
    """
    check(OpenReview.metadata(Data(submitted.utf8))?.type == "preprint", "OpenReview 심사 중(API v1)은 프리프린트")
}

let done = DispatchSemaphore(value: 0)
Task.detached {
    online.value = await MetadataLookup.complete(arxivPage, options: LookupOptions())
    done.signal()
}
if done.wait(timeout: .now() + 30) == .timedOut || online.value?.1.isEmpty == false {
    print("SKIP 실제 CrossRef·arXiv 조회:", online.value?.1 ?? ["시간 초과"])
} else if let (live, _) = online.value {
    check(live.type == "conferencePaper" && live.doi?.lowercased() == "10.1145/3397271.3401063" && live.arxivID == "2002.02126"
          && live.title.hasPrefix("LightGCN: Simplifying and powering") && live.venue?.contains("SIGIR") == true,
          "실제 조회: arXiv → 출판본(SIGIR) (\(live.venue ?? "-"))")
}

// 중복 찾기: DOI(대소문자 무시), arXiv 번호(버전 뺌), 긴 제목(문장부호 무시)이 같으면 중복. 짧은 제목은 보지 않는다.
do {
    let lib = try Library(url: libDir.appendingPathComponent("dup-\(UUID().uuidString).sqlite"))
    func add(_ title: String, doi: String? = nil, arxiv: String? = nil) throws -> Int64 {
        var m = PaperMetadata()
        m.type = "conferencePaper"
        m.title = title
        m.doi = doi
        m.arxivID = arxiv
        return try lib.add(m, citationKey: nil, collectionID: nil)
    }
    let a = try add("Paper one about graphs", doi: "10.1145/ABC")
    let b = try add("A different title entirely", doi: "10.1145/abc")
    let c = try add("Attention is all you need", arxiv: "1706.03762")
    let d = try add("Attention Is All You Need!", arxiv: "1706.03762v5")
    let e = try add("Graph condensation for graph neural networks")
    let f = try add("Graph Condensation: for Graph Neural Networks")
    let g = try add("Introduction")
    let h = try add("Introduction")
    let found = Duplicates.find(try lib.items())
    check(found[a] == [b] && found[b] == [a], "중복: DOI 대소문자 무시")
    check(found[c] == [d] && found[d] == [c], "중복: arXiv 버전 무시·제목 문장부호 무시")
    check(found[e] == [f], "중복: 제목만 같음")
    check(found[g] == nil && found[h] == nil, "중복: 짧은 제목은 보지 않음")
    let (ea, eg) = (try lib.item(a)!, try lib.item(g)!)
    check(LibraryFilter.duplicates.includes(ea, duplicates: Set(found.keys))
          && !LibraryFilter.duplicates.includes(eg, duplicates: Set(found.keys)), "Duplicates 필터")
} catch { check(false, "중복 찾기: \(error)") }

// MARK: 리더 Claude 채팅: stream-json 파서, CLI 찾기·인자, 실행·멈춤·타임아웃, 대화 저장, resume 실패 후 새 세션
do {
    // 실제 CLI(2.1.332) 출력 견본에서 줄인 것.
    let sample = """
    {"type":"system","subtype":"hook_started","hook_name":"SessionStart:startup","session_id":"s-1"}
    {"type":"system","subtype":"init","cwd":"/tmp","session_id":"s-1","tools":[],"model":"claude-haiku-5-5"}
    {"type":"rate_limit_event","rate_limit_info":{"status":"allowed"}}
    {"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}}
    {"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"h"}}}
    {"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"ello (p.1)"}}}
    {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"hello (p.1)"}]}}
    {"duration_api_ms":1430,"session_id":"s-1","total_cost_usd":0.0009,"usage":{"input_tokens":2,"cache_creation_input_tokens":4075,"cache_read_input_tokens":0,"output_tokens":9},"is_error":false,"num_turns":1,"subtype":"success","result":"hello (p.1)","ttft_ms":1114,"type":"result","duration_ms":1157}
    not json
    """
    let events = sample.split(separator: "\n").compactMap(StreamParser.parse)
    check(events.first == .started(sessionID: "s-1", model: "claude-haiku-5-5"), "Claude 파서: init → 세션 ID·모델")
    let deltas = events.compactMap { if case .textDelta(let t) = $0 { t } else { nil } }.joined()
    check(deltas == "hello (p.1)", "Claude 파서: 델타 이어 붙이기 (\(deltas))")
    check(events.contains(.assistantText("hello (p.1)")), "Claude 파서: assistant 완성 글")
    if case .result(let r)? = events.last {
        check(!r.isError && r.numTurns == 1 && r.cacheCreationTokens == 4075 && r.outputTokens == 9 && r.ttftMS == 1114,
              "Claude 파서: result 사용량")
    } else { check(false, "Claude 파서: result") }
    check(events.count == 5, "Claude 파서: hook·rate_limit·모르는 줄 무시 (\(events.count))")
    let missing = #"{"type":"result","subtype":"error_during_execution","is_error":true,"num_turns":0,"result":"","errors":["No conversation found with session ID: x"]}"#
    if case .result(let r)? = StreamParser.parse(missing) {
        check(ClaudeFailure.classify(errorText: r.errorText) == .sessionMissing, "Claude 오류: 세션 없음")
    } else { check(false, "Claude 오류: 세션 없음 파싱") }
    check(ClaudeFailure.classify(errorText: "Claude AI usage limit reached|resets 5pm") == .usageLimit("Claude AI usage limit reached|resets 5pm"),
          "Claude 오류: 사용 한도")
    check(ClaudeFailure.classify(errorText: "Invalid API key · Please run /login") == .notLoggedIn, "Claude 오류: 로그인 안 됨")

    // 줄이 조각나 오고, 한글이 바이트 중간에서 잘려도 이어 읽는다.
    var buffer = LineBuffer()
    let bytes = Array("{\"a\":\"가나\"}\n{\"b\":1}\n{\"c\"".utf8)
    var got = buffer.append(Data(bytes[0..<7])) + buffer.append(Data(bytes[7...]))
    check(got == [#"{"a":"가나"}"#, #"{"b":1}"#], "Claude 줄 끊기: 조각·한글 경계")
    got = buffer.flush()
    check(got == [#"{"c""#], "Claude 줄 끊기: 끝에 남은 줄")

    // 인자
    let sys = URL(fileURLWithPath: "/tmp/system.md")
    let newArgs = ClaudeCommand.arguments(session: .new("abc"), model: .sonnet, effort: .high, systemPromptFile: sys)
    check(newArgs.starts(with: ["-p", "--output-format", "stream-json"]) && newArgs.contains("--include-partial-messages"),
          "Claude 인자: stream-json")
    if let i = newArgs.firstIndex(of: "--tools") { check(newArgs[i + 1] == "", "Claude 인자: 도구 끔") }
    else { check(false, "Claude 인자: 도구 끔") }
    check(newArgs.suffix(6) == ["--session-id", "abc", "--model", "sonnet", "--effort", "high"], "Claude 인자: 새 세션·모델·effort")
    let resumeArgs = ClaudeCommand.arguments(session: .resume("abc"), model: nil, effort: nil, systemPromptFile: sys)
    check(resumeArgs.suffix(2) == ["--resume", "abc"] && !resumeArgs.contains("--model"), "Claude 인자: resume, 모델 생략")

    // CLI 찾기: 설정 경로 > 흔한 자리 > 로그인 셸
    let claudeDir = outDir.appendingPathComponent("claude-check")
    try? FileManager.default.removeItem(at: claudeDir)
    let fakeHome = claudeDir.appendingPathComponent("home")
    try FileManager.default.createDirectory(at: fakeHome.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
    func makeExecutable(_ url: URL, _ body: String) throws {
        try body.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    let fake = claudeDir.appendingPathComponent("fake-claude")
    let homeClaude = fakeHome.appendingPathComponent(".local/bin/claude")
    try makeExecutable(homeClaude, "#!/bin/sh\necho '9.9.9 (Claude Code)'\n")
    check(ClaudeLocator.find(configured: nil, home: fakeHome, shellLookup: { nil })?.path == homeClaude.path
          || FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/claude"),
          "Claude 찾기: ~/.local/bin")
    check(ClaudeLocator.find(configured: homeClaude.path, home: claudeDir, shellLookup: { nil })?.path == homeClaude.path,
          "Claude 찾기: 설정 경로 먼저")
    check(ClaudeLocator.version(of: homeClaude) == "9.9.9 (Claude Code)", "Claude 찾기: --version")

    // 가짜 claude: FAKE_MODE에 따라 견본 stream-json을 찍는다. 받은 인자와 stdin을 FAKE_LOG에 남긴다.
    try makeExecutable(fake, #"""
    #!/bin/bash
    sid=""; resume=""
    while [ $# -gt 0 ]; do
      case "$1" in --session-id) sid="$2"; shift;; --resume) resume="$2"; sid="$2"; shift;; esac
      shift
    done
    input=$(cat)
    printf '%s\t%s\t%s\n' "${resume:+resume}" "$sid" "${input//$'\n'/ }" >> "$FAKE_LOG"
    if [ -n "$resume" ] && ! grep -qx "$resume" "$FAKE_KNOWN" 2>/dev/null; then
      echo "{\"type\":\"result\",\"subtype\":\"error_during_execution\",\"is_error\":true,\"num_turns\":0,\"session_id\":\"$sid\",\"errors\":[\"No conversation found with session ID: $sid\"]}"
      echo "No conversation found with session ID: $sid" >&2
      exit 1
    fi
    delta() { echo "{\"type\":\"stream_event\",\"event\":{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"$1\"}}}"; }
    case "$FAKE_MODE" in
      hang) exec sleep 30;;
      crash) echo "boom" >&2; exit 3;;
    esac
    echo "{\"type\":\"system\",\"subtype\":\"init\",\"session_id\":\"$sid\",\"model\":\"fake\"}"
    case "$FAKE_MODE" in
      stall) exec sleep 30;;
      slow) for i in $(seq 1 40); do delta "w$i "; sleep 0.1; done;;
      need|needloop) if [ "$FAKE_MODE" = needloop ] || [[ "$input" != *"requested"* ]]; then
          echo "$sid" >> "$FAKE_KNOWN"; delta "[[NEED"; delta " p.5]]"
          echo "{\"type\":\"result\",\"is_error\":false,\"num_turns\":1,\"result\":\"[[NEED p.5]]\",\"session_id\":\"$sid\"}"; exit 0
        fi;;
      limit) echo "{\"type\":\"result\",\"is_error\":true,\"num_turns\":1,\"result\":\"Claude AI usage limit reached|resets 5pm\",\"session_id\":\"$sid\"}"; exit 1;;
    esac
    echo "$sid" >> "$FAKE_KNOWN"
    delta "답: "; delta "${#input}자 (p.1)"
    echo "{\"type\":\"result\",\"is_error\":false,\"subtype\":\"success\",\"num_turns\":1,\"result\":\"답: ${#input}자 (p.1)\",\"session_id\":\"$sid\",\"usage\":{\"output_tokens\":5}}"
    """#)
    let log = claudeDir.appendingPathComponent("log.tsv"), known = claudeDir.appendingPathComponent("known.txt")
    func env(_ mode: String) -> [String: String] {
        ClaudeEnvironment.make(extra: ["FAKE_MODE": mode, "FAKE_LOG": log.path, "FAKE_KNOWN": known.path])
    }
    func logLines() -> [[String]] {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n")
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }
    func wait(_ seconds: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    // 실행 한 번: 델타가 오고 result로 끝남, stdin으로 질문을 넘김
    func runFake(_ mode: String, input: String = "질문", first: TimeInterval = 5, stall: TimeInterval = 5,
                 stopAfter: TimeInterval? = nil) -> (ClaudeRun.Outcome?, [ClaudeEvent], TimeInterval) {
        var outcome: ClaudeRun.Outcome?
        var events: [ClaudeEvent] = []
        let run = ClaudeRun(options: .init(executable: fake, arguments: ["--session-id", "run-\(mode)"], input: input,
                                           workingDirectory: claudeDir.appendingPathComponent("work"),
                                           environment: env(mode), firstOutputTimeout: first, stallTimeout: stall, killGrace: 0.5),
                            onEvent: { events.append($0) }, onDone: { outcome = $0 })
        let started = Date()
        do { try run.start() } catch { check(false, "Claude 실행: \(error)") }
        if let stopAfter {
            wait(stopAfter) { false }
            run.stop()
        }
        wait(15) { outcome != nil }
        return (outcome, events, Date().timeIntervalSince(started))
    }

    let (ok, okEvents, _) = runFake("ok", input: String(repeating: "가", count: 200_000))
    if case .finished(let r, _)? = ok {
        check(!r.isError && r.text == "답: 200000자 (p.1)", "Claude 실행: 긴 stdin(20만 자) 전달·result (\(r.text))")
    } else { check(false, "Claude 실행: 끝남 \(String(describing: ok))") }
    check(okEvents.first == .started(sessionID: "run-ok", model: "fake") && okEvents.contains(.textDelta("답: ")),
          "Claude 실행: init·델타 사건")

    let (stopped, _, stopTime) = runFake("slow", stopAfter: 0.5)
    if case .stopped(let partial)? = stopped {
        check(partial.hasPrefix("w1 ") && !partial.contains("w40"), "Claude 멈춤: 받은 데까지 남김 (\(partial.split(separator: " ").count)조각)")
    } else { check(false, "Claude 멈춤: \(String(describing: stopped))") }
    check(stopTime < 3, "Claude 멈춤: 바로 끝남 (\(String(format: "%.1f", stopTime))초)")

    let (hang, _, hangTime) = runFake("hang", first: 1)
    check(hang == .timedOut(partial: "", firstOutput: true) && hangTime < 4,
          "Claude 타임아웃: 첫 줄 안 옴 (\(String(format: "%.1f", hangTime))초)")
    let (stall, _, stallTime) = runFake("stall", stall: 1)
    check(stall == .timedOut(partial: "", firstOutput: false) && stallTime < 4,
          "Claude 타임아웃: 출력 멈춤 (\(String(format: "%.1f", stallTime))초)")

    let (crash, _, _) = runFake("crash")
    if case .failed(let code, let stderr, _)? = crash {
        check(code == 3 && stderr.contains("boom"), "Claude 실패: result 없이 끝남·stderr")
    } else { check(false, "Claude 실패: \(String(describing: crash))") }

    // 대화: 첫 질문은 새 세션+본문, 다음은 resume+질문만, 세션 파일 없으면 새 세션으로 본문 다시
    try? FileManager.default.removeItem(at: log)
    let store = ChatSessionStore(url: claudeDir.appendingPathComponent("sessions.json"))
    let turnEnv = ChatTurn.Environment(executable: fake, workingDirectory: claudeDir.appendingPathComponent("work"),
                                       processEnvironment: env("ok"), firstOutputTimeout: 5, stallTimeout: 5, killGrace: 0.5)
    func ask(_ q: String, environment: ChatTurn.Environment? = nil) -> ChatTurn.Outcome? {
        var outcome: ChatTurn.Outcome?
        var streamed = ""
        let turn = ChatTurn(request: .init(key: "paper-1", contextHash: "h1", firstInput: [.text("<paper>본문</paper>\n질문: \(q)")],
                                           firstPages: [1, 2], followUpInput: [.text("질문: \(q)")],
                                           userMessage: ChatMessage(role: .user, text: q)),
                            environment: environment ?? turnEnv, store: store,
                            onText: { streamed = $0 }, onDone: { outcome = $0 })
        turn.start()
        wait(10) { outcome != nil }
        if case .answered(let text, _)? = outcome { check(streamed == text, "Claude 대화: 실시간 글 = 최종 답") }
        return outcome
    }
    _ = ask("첫 질문")
    _ = ask("두 번째")
    var lines = logLines()
    let sid = store.session(for: "paper-1")?.sessionID ?? "?"
    check(lines.count == 2 && lines[0][0] == "" && lines[0][1] == sid && lines[0][2].contains("<paper>본문</paper>"),
          "Claude 대화: 첫 질문 = 새 세션 + 본문")
    check(lines.count == 2 && lines[1][0] == "resume" && lines[1][1] == sid && lines[1][2].contains(#""text":"질문: 두 번째""#) && !lines[1][2].contains("<paper>"),
          "Claude 대화: 다음 질문 = resume + 질문만")
    let saved = ChatSessionStore(url: store.url).session(for: "paper-1")
    check(saved?.messages.map(\.role) == [.user, .assistant, .user, .assistant] && saved?.sentPages == [1, 2]
          && saved?.contextHash == "h1", "Claude 대화: sessions.json에 질문·답·보낸 쪽 저장")

    // 세션 파일이 지워진 것처럼: known을 비우면 resume가 실패 → 새 세션 + 본문 다시
    try "".write(to: known, atomically: true, encoding: .utf8)
    let recovered = ask("세 번째")
    lines = logLines()
    let newSid = store.session(for: "paper-1")?.sessionID ?? "?"
    if case .answered? = recovered {
        check(lines.count == 4 && lines[2][0] == "resume" && lines[3][0] == "" && lines[3][1] == newSid && newSid != sid
              && lines[3][2].contains("<paper>"), "Claude 대화: resume 실패 → 새 세션으로 본문 다시")
    } else { check(false, "Claude 대화: resume 실패 복구 \(String(describing: recovered))") }
    check(store.session(for: "paper-1")?.messages.count == 6, "Claude 대화: 복구해도 이전 메시지 유지")

    // 한도 오류는 문구 그대로, 기록에 오류로 남김
    let limited = ask("네 번째", environment: .init(executable: fake, workingDirectory: turnEnv.workingDirectory,
                                                  processEnvironment: env("limit"), firstOutputTimeout: 5, stallTimeout: 5))
    check(limited == .failed(.usageLimit("Claude AI usage limit reached|resets 5pm")), "Claude 대화: 사용 한도 오류")
    check(store.session(for: "paper-1")?.messages.last?.error?.contains("resets 5pm") == true, "Claude 대화: 오류를 기록에 남김")


    // MARK: 2단계: 본문 추출, References·Appendix 빼기, [[NEED]]
    check(PaperContext.isReferencesHeading("References") && PaperContext.isReferencesHeading("7 REFERENCES")
          && PaperContext.isReferencesHeading("VI. References") && !PaperContext.isReferencesHeading("References are listed below"),
          "Claude 본문: References 제목 줄 찾기")
    check(PaperContext.isAppendixHeading("Appendix A Proofs") && PaperContext.isAppendixHeading("A P P E N D I X") == false
          && PaperContext.isAppendixHeading("APPENDIX") && PaperContext.isAppendixHeading("Appendix B: More results")
          && !PaperContext.isAppendixHeading("Appendix A shows the full derivation of the bound."),
          "Claude 본문: Appendix 제목 줄 찾기")
    let raw = [
        "Graph Paper\nAbstract. We propose recom-\nmender graphs.",
        "2 Method\nOur method uses message passing.",
        "3 Experiments\nWe evaluate on three datasets.",
        "5 Conclusion\nWe conclude.\nReferences\n[1] A. Author. Old paper. 2020.",
        "[2] B. Author. Another paper. 2021.",
        "Appendix A Proofs\nProof of Theorem 1 goes here.",
    ]
    let ctx = PaperContext.build(rawPages: raw, meta: .init(title: "Graph \"Paper\"", authors: "Kim, Lee", year: "2025"))
    check(ctx.omitted.map(\.label) == ["References p.4–5", "Appendix p.6"], "Claude 본문: 뺀 부분 목록 \(ctx.omitted.map(\.label))")
    check(ctx.pages[3].body == "5 Conclusion We conclude." && ctx.pages[3].rest.hasPrefix("References [1]"),
          "Claude 본문: References가 쪽 가운데서 시작하면 앞부분만")
    check(ctx.fullySentPages == [1, 2, 3] && !ctx.pages[4].included && !ctx.pages[5].included, "Claude 본문: 처음 보내는 쪽")
    check(ctx.pages[0].body.contains("recommender graphs"), "Claude 본문: 하이픈 줄바꿈 잇기")
    let first = ctx.firstMessage(question: "핵심이 뭐야?", selection: .init(page: 2, text: "message passing"),
                                 highlights: [.init(page: 3, text: "three datasets", color: "yellow")])
    check(first.hasPrefix(#"<paper title="Graph &quot;Paper&quot;" authors="Kim, Lee" year="2025">"#)
          && first.contains("Omitted (not included below; ask with [[NEED p.X-Y]] if needed): References p.4–5; Appendix p.6")
          && first.contains("[p.4] 5 Conclusion We conclude.\n") && !first.contains("[p.5]") && !first.contains("Old paper"),
          "Claude 첫 메시지: 머리·뺀 부분·쪽 표지")
    check(first.hasSuffix("</paper>\n<highlights>\n[p.3] \"three datasets\" (yellow)\n</highlights>\n<selection page=\"2\">message passing</selection>\n질문: 핵심이 뭐야?"),
          "Claude 첫 메시지: 형광펜·선택·질문")
    check(PaperContext.followUp(question: "또?") == "질문: 또?", "Claude 이어 묻기: 질문만")
    let (pm, pmPages, pmLabel) = ctx.pagesMessage(for: [4, 5, 9], alreadySent: Set(ctx.fullySentPages))
    check(pmPages == [4, 5] && pmLabel == "References" && pm.contains("[p.4] References [1]") && !pm.contains("We conclude")
          && pm.contains("[p.5] [2] B. Author"), "Claude [[NEED]]: 뒷부분·안 보낸 쪽만 보냄")
    let (again, againPages, _) = ctx.pagesMessage(for: [2], alreadySent: Set(ctx.fullySentPages))
    check(againPages.isEmpty && again.contains("already"), "Claude [[NEED]]: 이미 보낸 쪽은 다시 안 보냄")
    check(PaperContext.build(rawPages: raw, meta: .init()).contextHash == ctx.contextHash
          && PaperContext.build(rawPages: raw.dropLast() + ["changed"], meta: .init()).contextHash != ctx.contextHash,
          "Claude 본문: contextHash")
    let lettered = PaperContext.build(rawPages: ["Intro\nBody.", "Results\nMore.", "References\nA. Vaswani, N. Shazeer. Attention.\nA Smith and B Jones",
                                                 "A Dataset and Preprocessing\nWe use X.", "B Implementation Details\nAdam."], meta: .init())
    check(lettered.omitted.map(\.label) == ["References p.3", "Appendix p.4–5"], "Claude 본문: 'A …' 'B …' 글자 제목 부록 \(lettered.omitted.map(\.label))")
    let glued = PaperContext.build(rawPages: ["Intro\nWe study references in RS.", "Method\nOther References\nbody.",
                                              "WSDM ’26, February 22-26, 2026, Boise, Idaho, USA References\n[1] Keqin Bao. 2023."], meta: .init())
    check(glued.omitted.map(\.label) == ["References p.3"], "Claude 본문: 머리글에 붙은 References(ACM) \(glued.omitted.map(\.label))")
    // 길면 가운데 쪽부터 뺀다
    let long = (1...9).map { "Section \($0)\n" + String(repeating: "word ", count: 400) }
    let trimmed = PaperContext.build(rawPages: long, meta: .init(), budgetTokens: 2000)
    check(trimmed.bodyTokens <= 2000 && trimmed.pages.first!.included && trimmed.pages.last!.included
          && trimmed.omitted.allSatisfy { $0.title == "Body (middle)" } && !trimmed.omitted.isEmpty,
          "Claude 본문: 길면 가운데 쪽 빼기 \(trimmed.omitted.map(\.label))")
    check(NeedRequest.pages(in: " [[NEED p.12-14]]\n") == [12, 13, 14] && NeedRequest.pages(in: "[[NEED pp. 3–4, p.9]]") == [3, 4, 9]
          && NeedRequest.pages(in: "The answer is [[NEED p.2]]") == nil && NeedRequest.pages(in: "[[NEED soon]]") == nil,
          "Claude [[NEED]] 읽기")
    check(NeedRequest.mightBe("") && NeedRequest.mightBe(" [[NE") && NeedRequest.mightBe("[[NEED p.1")
          && !NeedRequest.mightBe("이 논문") && !NeedRequest.mightBe("[1]"), "Claude [[NEED]] 실시간 숨김 판정")
    // 실제 PDF에서 뽑기
    let pdfCtx = PaperContext.from(document: doc, meta: .init(title: "sample"))
    check(pdfCtx.pages.count == 2 && pdfCtx.pages[0].body.hasPrefix("Page 1.") && pdfCtx.omitted.isEmpty,
          "Claude 본문: PDF에서 쪽마다 뽑기")

    // 가짜 claude가 [[NEED p.5]]로 답하면 그 쪽을 보내고 두 번째 답만 보인다
    try? FileManager.default.removeItem(at: log)
    var statuses: [String?] = [], shown: [String] = []
    var needOutcome: ChatTurn.Outcome?
    let needTurn = ChatTurn(request: .init(key: "paper-need", context: ctx, question: "참고문헌 2번은?"),
                            environment: .init(executable: fake, workingDirectory: turnEnv.workingDirectory,
                                               processEnvironment: env("need"), firstOutputTimeout: 5, stallTimeout: 5),
                            store: store, onText: { shown.append($0) }, onStatus: { statuses.append($0) },
                            onDone: { needOutcome = $0 })
    needTurn.start()
    wait(10) { needOutcome != nil }
    lines = logLines()
    if case .answered(let text, _)? = needOutcome {
        check(!text.contains("NEED") && shown.allSatisfy { !$0.contains("[[") }, "Claude [[NEED]]: 요청 표시는 화면에 안 보임")
    } else { check(false, "Claude [[NEED]]: 답 \(String(describing: needOutcome))") }
    check(statuses.first == "Reading References…" && statuses.last == .some(nil), "Claude [[NEED]]: 'Reading References…' 표시 \(statuses)")
    check(lines.count == 2 && lines[1][0] == "resume" && lines[1][2].contains("[p.5] [2] B. Author"),
          "Claude [[NEED]]: 같은 세션에 그 쪽 보냄")
    let needSession = store.session(for: "paper-need")
    check(needSession?.sentPages == [1, 2, 3, 5] && needSession?.messages.map(\.role) == [.user, .assistant],
          "Claude [[NEED]]: 보낸 쪽 기록, 요청 답은 기록에 안 남김")
    // 계속 요청하면 두 번까지만 보내고 멈춘다
    try? FileManager.default.removeItem(at: log)
    var loopOutcome: ChatTurn.Outcome?
    let loopTurn = ChatTurn(request: .init(key: "paper-loop", context: ctx, question: "?"),
                            environment: .init(executable: fake, workingDirectory: turnEnv.workingDirectory,
                                               processEnvironment: env("needloop"), firstOutputTimeout: 5, stallTimeout: 5),
                            store: store, onText: { _ in }, onDone: { loopOutcome = $0 })
    loopTurn.start()
    wait(10) { loopOutcome != nil }
    if case .failed(.other(let msg))? = loopOutcome {
        check(logLines().count == 3 && msg.contains("kept asking"), "Claude [[NEED]]: 되풀이는 두 번까지")
    } else { check(false, "Claude [[NEED]]: 되풀이 \(String(describing: loopOutcome))") }


    // PDF로 보내기(정민 결정 2026-11-30): 본문 쪽만 PDF로, 빼 둔 쪽은 [[NEED]] 때 그 쪽만 PDF로
    let pdfPagesURL = claudeDir.appendingPathComponent("paper.pdf")
    do {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pctx = CGContext(pdfPagesURL as CFURL, mediaBox: &box, nil)!
        for text in raw {
            pctx.beginPDFPage(nil)
            let attr = NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: 14)!])
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attr), CFRange(location: 0, length: 0),
                                                 CGPath(rect: box.insetBy(dx: 72, dy: 72), transform: nil), nil)
            CTFrameDraw(frame, pctx)
            pctx.endPDFPage()
        }
        pctx.closePDF()
    }
    let paperPDF = PDFDocument(url: pdfPagesURL)!
    let pctx = PaperContext.from(document: paperPDF, meta: .init(title: "Graph Paper"))
    check(pctx.omitted.map(\.label) == ["References p.4–5", "Appendix p.6"] && pctx.fullySentPages == [1, 2, 3, 4],
          "Claude PDF: 실제 PDF에서 뺀 부분 찾기, References가 시작하는 쪽은 통째로 보냄 \(pctx.omitted.map(\.label))")
    let pfirst = pctx.firstContent(question: "핵심?")
    if pfirst.count == 2, case .pdf(let data) = pfirst[0], case .text(let header) = pfirst[1] {
        check(PDFDocument(data: data)?.pageCount == 4 && header.contains("The attached PDF contains paper pages 1–4. Page mapping: PDF page 1 = p.1, PDF page 2 = p.2, PDF page 3 = p.3, and so on in order.")
              && header.contains("References p.4–5; Appendix p.6") && header.hasSuffix("질문: 핵심?"),
              "Claude PDF: 첫 메시지 = 본문 4쪽 PDF + 머리글·질문")
    } else { check(false, "Claude PDF: 첫 메시지 꼴 \(pfirst.count)") }
    let (pneed, pneedPages, pneedLabel) = pctx.pagesContent(for: [5, 6, 2], alreadySent: Set(pctx.fullySentPages))
    if case .pdf(let data)? = pneed.first {
        check(PDFDocument(data: data)?.pageCount == 2 && pneedPages == [5, 6] && pneedLabel == "References",
              "Claude PDF: [[NEED]]에 그 쪽만 PDF로")
    } else { check(false, "Claude PDF: [[NEED]] 꼴") }
    let line = ChatInput.jsonLine(pfirst)
    if let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
       let msg = obj["message"] as? [String: Any], let blocks = msg["content"] as? [[String: Any]] {
        let src = blocks.first?["source"] as? [String: Any]
        check(line.hasSuffix("}\n") && obj["type"] as? String == "user" && blocks.first?["type"] as? String == "document"
              && src?["media_type"] as? String == "application/pdf" && blocks.last?["type"] as? String == "text"
              && !line.contains(#"<\/paper>"#), "Claude PDF: stream-json 한 줄(document + text)")
    } else { check(false, "Claude PDF: stream-json 줄 읽기") }
    let manyPages = PaperContext.build(rawPages: (1...40).map { "Section \($0)\nshort." }, meta: .init(), budgetTokens: .max, maxPages: 25)
    check(manyPages.includedPages.count == 25 && manyPages.omitted.map(\.title) == ["Body (middle)"],
          "Claude PDF: 25쪽 넘으면 가운데 쪽 빼기")
    // 가짜 claude로 한 바퀴: 첫 줄에 document, 이어 묻기엔 없음, [[NEED]]에 document
    try? FileManager.default.removeItem(at: log)
    for (q, mode) in [("참고문헌?", "need"), ("또?", "ok")] {
        var done: ChatTurn.Outcome?
        let t = ChatTurn(request: .init(key: "paper-pdf", context: pctx, question: q),
                         environment: .init(executable: fake, workingDirectory: turnEnv.workingDirectory,
                                            processEnvironment: env(mode), firstOutputTimeout: 5, stallTimeout: 5),
                         store: store, onText: { _ in }, onDone: { done = $0 })
        t.start()
        wait(10) { done != nil }
        if case .answered? = done {} else { check(false, "Claude PDF 대화 \(q): \(String(describing: done))") }
    }
    let plines = logLines()
    check(plines.count == 3 && plines[0][2].contains(#""type":"document""#) && plines[1][0] == "resume"
          && plines[1][2].contains(#""type":"document""#) && plines[1][2].contains("requested paper pages 5")
          && plines[2][0] == "resume" && !plines[2][2].contains("document"),
          "Claude PDF 대화: 첫 질문·[[NEED]]만 PDF, 이어 묻기는 글만")
    check(store.session(for: "paper-pdf")?.sentPages == [1, 2, 3, 4, 5], "Claude PDF 대화: 보낸 쪽 기록")

    // 붙여 넣은 사진: 긴 변 1600px로 줄이고 5MB 아래로
    let bigImage = NSImage(size: NSSize(width: 4000, height: 3000), flipped: false) { rect in
        NSColor.systemTeal.setFill(); rect.fill()
        for i in 0..<200 { NSColor(hue: CGFloat(i) / 200, saturation: 0.8, brightness: 0.9, alpha: 1).setFill()
            NSRect(x: CGFloat(i * 20), y: CGFloat(i * 15), width: 300, height: 200).fill() }
        return true
    }
    if let enc = ClaudePanelPreview.encodeForCheck(bigImage) {
        check(enc.pixels == CGSize(width: 1600, height: 1200) && enc.bytes < 5_000_000 && enc.mediaType.hasPrefix("image/"),
              "Claude 사진: 긴 변 1600px, 5MB 아래 (\(enc.mediaType), \(enc.bytes / 1024)KB)")
    } else { check(false, "Claude 사진: 줄이기") }
    let withImage = ChatTurn.Request(key: "k", context: ctx, question: "그림?", images: [.image(Data([1, 2]), mediaType: "image/png")],
                                     imageNames: ["a.png"])
    if case .image? = withImage.followUpInput.first, case .text? = withImage.followUpInput.last,
       case .image = withImage.firstInput[withImage.firstInput.count - 2] {
        check(withImage.userMessage.images == ["a.png"], "Claude 사진: 질문 글 앞에 사진 블록, 기록에 파일 이름")
    } else { check(false, "Claude 사진: 블록 순서") }
    check(ChatInput.jsonLine([.image(Data([1]), mediaType: "image/png")]).contains(#""type":"image","source":{"#)
          || ChatInput.jsonLine([.image(Data([1]), mediaType: "image/png")]).contains(#""type":"image""#), "Claude 사진: stream-json image 블록")

    // ⌘V 사진 붙여넣기: 사진만 있으면 Paste가 켜지고 사진이 붙는다. 글이면 글로, 이미지 복사(사진+주소)는 사진으로
    do {
        let pb = NSPasteboard(name: NSPasteboard.Name("quillo-pmcheck-paste"))
        let shot = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { r in NSColor.systemRed.setFill(); r.fill(); return true }
        pb.clearContents(); pb.writeObjects([shot])
        let onlyImage = ClaudePanelPreview.pasteForCheck(pb)
        pb.clearContents(); pb.setString("plain text", forType: .string)
        let onlyText = ClaudePanelPreview.pasteForCheck(pb)
        pb.clearContents(); pb.writeObjects([shot]); pb.setString("https://example.com/fig1.png", forType: .string)
        let browserImage = ClaudePanelPreview.pasteForCheck(pb)
        pb.clearContents(); pb.writeObjects([shot]); pb.setString("a sentence copied from a document", forType: .string)
        let docText = ClaudePanelPreview.pasteForCheck(pb)
        check(onlyImage == (true, 1) && onlyText.images == 0 && browserImage.images == 1 && docText.images == 0,
              "Claude 사진: ⌘V 켜짐·사진 붙음, 글은 글로 (\(onlyImage), \(onlyText), \(browserImage), \(docText))")
        pb.releaseGlobally()
    }

    check(ClaudeModel.displayName(of: "claude-sonnet-5-5") == "Sonnet 5.5" && ClaudeModel.displayName(of: "claude-opus-5-5[1m]") == "Opus 5.5"
          && ClaudeModel.displayName(of: "sonnet") == nil, "Claude 모델 이름: ID → 'Sonnet 5.5'")
    let effortHome = claudeDir.appendingPathComponent("effort-home")
    try? FileManager.default.createDirectory(at: effortHome.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    try? #"{"model":"opus","effortLevel":"high","x":{"effortLevel":"low"}}"#.write(to: effortHome.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)
    check(ClaudeEffort.userDefault(home: effortHome) == .high && ClaudeEffort.userDefault(home: claudeDir) == nil,
          "Claude effort: Claude Code 설정의 effortLevel 읽기")
    check(ClaudeSystemPrompt.compose(instructions: "  ") == ClaudeSystemPrompt.text
          && ClaudeSystemPrompt.compose(instructions: "추천 시스템 연구자.\n짧게 답해.").hasSuffix("Instructions from the reader (follow them unless they conflict with the rules above):\n추천 시스템 연구자.\n짧게 답해.\n"),
          "Claude 설명: 시스템 프롬프트 끝에 붙임")
    check(newArgs.contains("--setting-sources") && newArgs[newArgs.firstIndex(of: "--setting-sources")! + 1] == "project",
          "Claude 인자: 전역 설정(CLAUDE.md·훅) 안 읽음")
    let auth = ClaudeAuthStatus.parse(#"{"loggedIn":true,"email":"a@b.c","subscriptionType":"team","orgName":"Lab"}"#)
    check(auth == ClaudeAuthStatus(loggedIn: true, email: "a@b.c", subscription: "team", organization: "Lab") && auth?.planName == "Team"
          && ClaudeAuthStatus.parse(#"{"loggedIn":false}"#)?.loggedIn == false && ClaudeAuthStatus.parse("nope") == nil,
          "Claude 연결: auth status 읽기")

    // 30일 넘게 안 쓴 대화는 사진과 함께 지운다
    do {
        let pruneDir = claudeDir.appendingPathComponent("prune")
        try? FileManager.default.removeItem(at: pruneDir)
        let imagesDir = pruneDir.appendingPathComponent("images")
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try Data([1]).write(to: imagesDir.appendingPathComponent("old.png"))
        try Data([1]).write(to: imagesDir.appendingPathComponent("new.png"))
        let pstore = ChatSessionStore(url: pruneDir.appendingPathComponent("sessions.json"))
        let now = Date()
        var oldUser = ChatMessage(role: .user, text: "옛 질문"); oldUser.images = ["old.png"]
        var newUser = ChatMessage(role: .user, text: "새 질문"); newUser.images = ["new.png"]
        var oldSession = ChatSession(contextHash: "a", messages: [oldUser]); oldSession.lastUsedAt = now.addingTimeInterval(-31 * 86_400)
        var newSession = ChatSession(contextHash: "b", messages: [newUser]); newSession.lastUsedAt = now.addingTimeInterval(-29 * 86_400)
        try pstore.set(oldSession, for: "old")
        try pstore.set(newSession, for: "new")
        let removed = pstore.prune(olderThan: 30, now: now, imagesDirectory: imagesDir)
        let reloaded = ChatSessionStore(url: pstore.url)
        check(removed == ["old"] && reloaded.session(for: "old") == nil && reloaded.session(for: "new") != nil
              && !FileManager.default.fileExists(atPath: imagesDir.appendingPathComponent("old.png").path)
              && FileManager.default.fileExists(atPath: imagesDir.appendingPathComponent("new.png").path),
              "Claude 보관: 30일 넘게 안 쓴 대화·사진만 지움")
    } catch { check(false, "Claude 보관: \(error)") }

    // 파일 경로로 찾던 대화를 서재 항목 키로 옮긴다(새 키에 이미 있으면 건드리지 않음)
    do {
        let rstore = ChatSessionStore(url: claudeDir.appendingPathComponent("rename/sessions.json"))
        try rstore.set(ChatSession(contextHash: "p", messages: [ChatMessage(role: .user, text: "옛 경로")]), for: "/old/paper.pdf")
        try rstore.set(ChatSession(contextHash: "q", messages: [ChatMessage(role: .user, text: "이미 있음")]), for: "item:B")
        let moved = rstore.rename("/old/paper.pdf", to: "item:A")
        let blocked = rstore.rename("item:A", to: "item:B")
        let reread = ChatSessionStore(url: rstore.url)
        check(moved && !blocked && reread.session(for: "/old/paper.pdf") == nil
              && reread.session(for: "item:A")?.messages.first?.text == "옛 경로"
              && reread.session(for: "item:B")?.messages.first?.text == "이미 있음",
              "Claude 대화 키: 경로 → 서재 항목으로 옮기기")
    } catch { check(false, "Claude 대화 키: \(error)") }

    // 논문을 옮겨도 대화가 이어진다(임시 서재·workspace에서. 실제 서재는 건드리지 않는다)
    do {
        let fm = FileManager.default
        let mvDir = claudeDir.appendingPathComponent("move")
        try? fm.removeItem(at: mvDir)
        var root = mvDir.appendingPathComponent("workspace")
        try fm.createDirectory(at: root.appendingPathComponent("X"), withIntermediateDirectories: true)
        makeSamplePDF(at: root.appendingPathComponent("X/paper.pdf"))
        let lib = try Library(url: mvDir.appendingPathComponent("lib.sqlite"))
        let x = try lib.insertCollection(name: "X", parent: nil)
        let y = try lib.insertCollection(name: "Y", parent: nil)
        var m = PaperMetadata()
        m.title = "Moving paper"
        let id = try lib.add(m, citationKey: "mv", collectionID: x)
        try lib.addAttachment("X/paper.pdf", to: id)
        var ws = Workspace(library: lib, root: root)
        _ = try ws.reconcile(createMissingFolders: true)
        let itemKey = try lib.item(id)!.key
        let mstore = ChatSessionStore(url: mvDir.appendingPathComponent("sessions.json"))
        // 예전 방식(파일 경로 키)으로 남아 있던 대화
        let oldPath = root.appendingPathComponent("X/paper.pdf").path
        let sid = "move-session-1"
        var old = ChatSession(sessionID: sid, contextHash: "h",
                              messages: [ChatMessage(role: .user, text: "처음 질문"), ChatMessage(role: .assistant, text: "처음 답")])
        old.sentPages = [1, 2]
        try mstore.set(old, for: oldPath)
        func keyFor(_ url: URL) throws -> String {
            ChatKey.resolve(path: url.path, itemKey: Library.entry(forPDF: url, in: try lib.items(), folder: root)?.key, store: mstore)
        }
        let k1 = try keyFor(URL(fileURLWithPath: oldPath))
        // 1) Quillo에서 다른 컬렉션으로 옮기기
        try ws.perform(try ws.planMove([id], viewing: x, to: y)) { _ in .skip }
        let k2 = try keyFor(root.appendingPathComponent("Y/paper.pdf"))
        // 2) Finder에서 컬렉션 폴더 이름 바꾸기
        try fm.moveItem(at: root.appendingPathComponent("Y"), to: root.appendingPathComponent("Z"))
        _ = try ws.reconcile()
        let k3 = try keyFor(root.appendingPathComponent("Z/paper.pdf"))
        // 3) workspace 폴더를 통째로 다른 곳으로 옮기고 다시 지정
        let newRoot = mvDir.appendingPathComponent("moved-workspace")
        try fm.moveItem(at: root, to: newRoot)
        root = newRoot
        ws = Workspace(library: lib, root: root)
        _ = try ws.reconcile()
        let finalURL = root.appendingPathComponent("Z/paper.pdf")
        let k4 = try keyFor(finalURL)
        check(k1 == "item:" + itemKey && [k2, k3, k4].allSatisfy { $0 == k1 } && mstore.session(for: oldPath) == nil
              && mstore.session(for: k1)?.messages.count == 2,
              "Claude 대화: 컬렉션 옮기기·폴더 이름 바꾸기·workspace 옮기기에도 같은 대화 (\(k1), \(k4))")
        // Finder에서 파일 이름만 바꿔도 서재가 따라가고 같은 대화가 이어진다
        try fm.moveItem(at: finalURL, to: root.appendingPathComponent("Z/renamed.pdf"))
        let renameReport = try ws.reconcile()
        let renamedKey = try keyFor(root.appendingPathComponent("Z/renamed.pdf"))
        let renamedAttachments = try lib.item(id)!.attachments
        check(renameReport.relinked == 1 && renameReport.newFiles.isEmpty && renamedAttachments == ["Z/renamed.pdf"]
              && renamedKey == k1, "Finder 파일 이름 바꾸기: 서재가 따라가고 같은 대화")
        try fm.moveItem(at: root.appendingPathComponent("Z/renamed.pdf"), to: finalURL)
        _ = try ws.reconcile()
        check(try lib.item(id)!.attachments == ["Z/paper.pdf"], "Finder 파일 이름 되돌리기도 따라감")

        // 서재에 없는 PDF는 경로로
        let stray = mvDir.appendingPathComponent("stray.pdf")
        makeSamplePDF(at: stray)
        check(try keyFor(stray) == stray.path, "Claude 대화: 서재 밖 PDF는 경로로 찾음")
        // 4) 옮긴 뒤 질문하면 같은 세션을 이어 묻는다(가짜 claude)
        try? fm.removeItem(at: log)
        try (sid + "\n").write(to: known, atomically: true, encoding: .utf8)
        let movedContext = PaperContext.from(document: PDFDocument(url: finalURL)!, meta: .init(title: "Moving paper"))
        var moved: ChatTurn.Outcome?
        let turn = ChatTurn(request: .init(key: k4, context: movedContext, question: "옮긴 뒤 질문"),
                            environment: .init(executable: fake, workingDirectory: turnEnv.workingDirectory,
                                               processEnvironment: env("ok"), firstOutputTimeout: 5, stallTimeout: 5),
                            store: mstore, onText: { _ in }, onDone: { moved = $0 })
        turn.start()
        wait(10) { moved != nil }
        let mlines = logLines()
        if case .answered? = moved {
            check(mlines.count == 1 && mlines[0][0] == "resume" && mlines[0][1] == sid
                  && mstore.session(for: k4)?.messages.map(\.text).prefix(2) == ["처음 질문", "처음 답"],
                  "Claude 대화: 옮긴 논문에서 이어 묻기(같은 세션 resume)")
        } else { check(false, "Claude 대화: 옮긴 뒤 질문 \(String(describing: moved))") }
    } catch { check(false, "Claude 대화 옮기기: \(error)") }

    // Finder 이름 바꾸기 판정: 같은 폴더 하나씩이면 이름만 바꾼 것, 여럿이면 앞 두 쪽의 제목으로, 다른 논문이면 붙이지 않음
    do {
        let fm = FileManager.default
        let rnDir = claudeDir.appendingPathComponent("rename-ws")
        try? fm.removeItem(at: rnDir)
        let root = rnDir.appendingPathComponent("ws")
        try fm.createDirectory(at: root.appendingPathComponent("A"), withIntermediateDirectories: true)
        func titled(_ path: String, _ text: String) {
            var box = CGRect(x: 0, y: 0, width: 612, height: 792)
            let ctx = CGContext(root.appendingPathComponent(path) as CFURL, mediaBox: &box, nil)!
            ctx.beginPDFPage(nil)
            let attr = NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: 14)!])
            CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attr), CFRange(location: 0, length: 0),
                                                 CGPath(rect: box.insetBy(dx: 72, dy: 72), transform: nil), nil), ctx)
            ctx.endPDFPage()
            ctx.closePDF()
        }
        let lib = try Library(url: rnDir.appendingPathComponent("lib.sqlite"))
        let a = try lib.insertCollection(name: "A", parent: nil)
        func add(_ title: String, _ file: String) throws -> Int64 {
            titled(file, title + "\nAbstract. Body text.")
            var m = PaperMetadata()
            m.title = title
            let id = try lib.add(m, citationKey: nil, collectionID: a)
            try lib.addAttachment(file, to: id)
            return id
        }
        let p1 = try add("Graph neural networks for recommendation", "A/one.pdf")
        let p2 = try add("Large language models as rankers", "A/two.pdf")
        let p3 = try add("Serendipity in recommender systems", "A/three.pdf")
        let ws = Workspace(library: lib, root: root)
        _ = try ws.reconcile()
        // 두 개를 한꺼번에 이름 바꿈(서로 바뀐 이름) → 제목으로 가려낸다
        try fm.moveItem(at: root.appendingPathComponent("A/one.pdf"), to: root.appendingPathComponent("A/GNN 2024.pdf"))
        try fm.moveItem(at: root.appendingPathComponent("A/two.pdf"), to: root.appendingPathComponent("A/LLM ranker.pdf"))
        let r1 = try ws.reconcile()
        let (a1, a2) = (try lib.item(p1)!.attachments, try lib.item(p2)!.attachments)
        check(r1.relinked == 2 && a1 == ["A/GNN 2024.pdf"] && a2 == ["A/LLM ranker.pdf"],
              "Finder 이름 바꾸기: 같은 폴더 여러 개는 제목으로 가려냄")
        // 지우고 다른 논문을 받음 → 붙이지 않는다
        try fm.removeItem(at: root.appendingPathComponent("A/three.pdf"))
        titled("A/other.pdf", "A completely different paper about databases\nAbstract.")
        let r2 = try ws.reconcile()
        let a3 = try lib.item(p3)!.attachments
        check(r2.relinked == 0 && r2.newFiles == ["A/other.pdf"] && a3 == ["A/three.pdf"],
              "Finder: 지우고 다른 논문을 받으면 붙이지 않음")
    } catch { check(false, "Finder 이름 바꾸기 판정: \(error)") }

    // 보고 있는 쪽: 질문에 <viewing page="N"/>를 붙이고, 아직 안 보낸 쪽이면 그 쪽 PDF를 함께 보낸다
    do {
        check(PaperContext.followUp(question: "이 그림?", viewingPage: 6) == "<viewing page=\"6\"/>\n질문: 이 그림?",
              "Claude 보고 있는 쪽: 질문에 붙음")
        try? FileManager.default.removeItem(at: log)
        try "".write(to: known, atomically: true, encoding: .utf8)
        let vstore = ChatSessionStore(url: claudeDir.appendingPathComponent("viewing/sessions.json"))
        func askViewing(_ q: String, page: Int?) -> ChatTurn.Outcome? {
            var out: ChatTurn.Outcome?
            let t = ChatTurn(request: .init(key: "paper-view", context: pctx, question: q, viewingPage: page),
                             environment: .init(executable: fake, workingDirectory: turnEnv.workingDirectory,
                                                processEnvironment: env("ok"), firstOutputTimeout: 5, stallTimeout: 5),
                             store: vstore, onText: { _ in }, onDone: { out = $0 })
            t.start()
            wait(10) { out != nil }
            return out
        }
        _ = askViewing("본문 질문", page: 2)       // 본문 쪽: 따로 붙이지 않음
        _ = askViewing("부록 그림?", page: 6)      // 부록 쪽: 그 쪽 PDF를 붙임
        _ = askViewing("또 부록", page: 6)        // 이미 보낸 쪽: 다시 안 붙임
        let vl = logLines()
        let docCount = { (line: String) in line.components(separatedBy: #""type":"document""#).count - 1 }
        check(vl.count == 3 && docCount(vl[0][2]) == 1 && vl[0][2].contains(#"<viewing page=\"2\"/>"#)
              && docCount(vl[1][2]) == 1 && vl[1][2].contains("the page the reader has on screen") && vl[1][2].contains(#"<viewing page=\"6\"/>"#)
              && docCount(vl[2][2]) == 0 && vstore.session(for: "paper-view")?.sentPages == [1, 2, 3, 4, 6],
              "Claude 보고 있는 쪽: 안 보낸 쪽(부록)만 한 번 붙여 보냄")
    }

    // system.md: 작업 폴더에 쓰고 내용이 같으면 다시 쓰지 않음
    let sysURL = try ClaudeSystemPrompt.install(in: claudeDir)
    let before = try FileManager.default.attributesOfItem(atPath: sysURL.path)[.modificationDate] as? Date
    Thread.sleep(forTimeInterval: 1.1)
    _ = try ClaudeSystemPrompt.install(in: claudeDir)
    let after = try FileManager.default.attributesOfItem(atPath: sysURL.path)[.modificationDate] as? Date
    let sysText = try String(contentsOf: sysURL, encoding: .utf8)
    check(before == after && sysText.contains("[[NEED p.X-Y]]"),
          "Claude system.md 설치")
} catch { check(false, "Claude 채팅: \(error)") }

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED", "→", outDir.path)
exit(failures == 0 ? 0 : 1)
