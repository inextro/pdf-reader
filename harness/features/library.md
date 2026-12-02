# 서재

논문의 서지 데이터와 컬렉션을 관리한다. 설계 기록: [design/library-design.md](../design/library-design.md)(§10이 workspace).

## Workspace: 컬렉션 = 폴더

- workspace는 정민이 고르는 폴더 하나(지금 `My Drive/zotero`). 그 안의 폴더 트리가 컬렉션 트리다. [결정]
  이유: Zotero를 떠나려고 만드는 앱이라 컬렉션을 앱 안 가상 분류가 아니라 Drive의 실제 폴더로 둔다(2026-11-02).
- 처음 켜면 workspace를 고르거나 Zotero를 가져와야 쓸 수 있다. [미확인]
- 논문은 PDF가 있는 폴더가 원본 자리이고, 다른 컬렉션에는 참조로 들어간다(파일은 생기지 않음). 표에서 참조는 화살표 아이콘. [결정]
- Settings의 **Allow references**(기본 켜짐)를 끄면 참조를 쓰지 않는다. [결정]
- 표에서 컬렉션으로 끌면 옮기기(원본이면 PDF도 옮김), `⌥` 끌기·Add Reference는 참조 넣기, Remove from Collection은 참조 빼기. [결정]
- 같은 이름 파일이 있으면 교체(기존 파일은 휴지통)·둘 다 유지(번호 붙임)·건너뛰기(아무것도 지우지 않음)를 묻는다. 파일 옮기기가 실패하면 DB도 바꾸지 않는다. [결정]
- 컬렉션 만들기·이름 바꾸기·지우기는 폴더도 같이 한다. 지우기는 그 안의 논문을 PDF와 함께 서재 휴지통(Recently Deleted)으로 보내고, 남은 폴더는 macOS 휴지통으로. [결정]
  - AC: 컬렉션을 지우면 논문은 휴지통에, PDF는 `.Quillo/Trash`에 있고 폴더는 없다. ⌘Z로 컬렉션·논문·참조가 돌아온다. (pmcheck)
- PDF 경로는 workspace 기준 상대 경로라 workspace 폴더를 옮겨도 다시 고르기만 하면 된다. [결정]
- AC: 컬렉션 끌기·참조 넣기·빼기가 폴더와 DB에 맞게 반영된다. (pmcheck)
- AC: 실제 앱에서 새 폴더는 컬렉션이 되고, 원본을 옮기면 PDF도 옮겨지고, 참조는 파일 없이 들어가고, PDF 경로는 상대 경로다. (verify)

## Finder에서 바꾼 것 따라가기

- workspace를 감시해 Finder에서 바꾼 것을 바로 맞춘다. 앱이 꺼져 있을 때 바뀐 것은 켤 때 맞춘다. [결정]
- 사라진 PDF는 workspace 안에 같은 이름의 새 파일이 하나면 옮긴 것으로 본다. [가정]
- PDF 이름만 바꾼 경우: 같은 폴더에서 사라진 것과 새것이 하나씩이면 이름을 바꾼 것으로 본다(글자 있는 PDF는 앞 두 쪽에 제목이 있어야). 아니면 새 PDF 중 앞 두 쪽에 그 논문 제목이 있는 것이 하나뿐일 때. 다른 논문의 새 PDF는 붙이지 않는다. [결정]
- 폴더가 사라진 컬렉션은 옮김·이름 바꿈으로 보이면 따라가고, 아니면 컬렉션을 지운다. 그 안에 PDF가 있던 논문 중 PDF를 어디서도 다시 찾지 못한 것은 서재 휴지통으로 보내고 알린다. 컬렉션 없는 새 폴더는 컬렉션을 만든다. [결정]
  - 사라진 폴더가 둘 이상이거나 논문의 절반 넘게 PDF를 잃으면(5개 이상) Drive 동기화가 꼬였을 수 있어 아무것도 바꾸지 않고 묻는다(Not Now / Move to Recently Deleted). [결정]
  - AC: 폴더 하나를 지우면 PDF를 잃은 논문만 휴지통으로, 다른 곳으로 옮긴 PDF의 논문은 따라간다. 둘을 한꺼번에 지우면 묻기만 한다. (pmcheck)
- workspace 폴더 자체가 없으면(Drive 꺼짐 등) 아무것도 바꾸지 않는다. [결정]
- workspace에 있지만 서재의 어떤 논문에도 붙지 않은 PDF(Finder로 넣었거나 Drive로 들어온 파일)는 자동으로 넣지 않는다. 사이드바 **Not in Library**(옛 이름 Unlinked PDFs)를 고르면 표 자리에 그 파일 목록이 보이고, 골라서 Add to Library로 넣는다. 넣은 논문은 그 폴더의 컬렉션에 들어가고 첫 쪽의 DOI·arXiv 번호로 서지 정보를 채운다. 우클릭에 Open PDF·Show in Finder. [결정]
  - AC: workspace에 PDF를 넣으면 Not in Library 수가 늘고, 고르고 Add to Library를 누르면 서재에 들어가 목록에서 빠진다. (verify, 2026-12-02 화면 확인)
- AC: 이름 바꾸기 따라가기 규칙의 각 경우(하나씩, 제목 확인, 다른 논문). (pmcheck `--workspace-check`, 시험 앱)
- AC: 켜져 있을 때 Finder에서 컬렉션 폴더 이름을 바꾸면 같은 컬렉션이 따라가고 PDF 경로도 바뀐다. 꺼져 있을 때 만든 폴더는 켤 때 컬렉션이 된다. (verify)

## 논문 추가

- 크롬 확장으로 저장: [chrome-extension.md](chrome-extension.md).
- **Add by Identifier**(`⇧⌘N`): DOI나 arXiv ID로 메타데이터만 추가(PDF 없음). 이미 있는 논문이면 사이드바에서 고른 컬렉션에 참조로 넣는다. Allow references가 꺼져 있으면 어디 있는지만 알린다. [결정]
- Zotero 가져오기: 컬렉션·태그·노트·Better BibTeX citation key까지. workspace를 쓰기 시작하면 다시 가져오지 않는다. [결정]
- 켤 때 마지막에 보던 컬렉션·태그·목록을 연다(크롬 확장도 거기 저장). [결정]

## 메타데이터

- 정보 패널에서 칸을 눌러 바로 고친다. 고친 칸은 기억해, 빈 칸 채우기나 빈약한 항목 다시 채우기가 덮어쓰지 않는다. 크롬에서 이미 있는 논문을 다시 저장하면 아무것도 바꾸지 않는다. [결정]
- 정보 패널은 종류별로 참고문헌에 들어가는 칸만 보인다(학회 / 학술지). 순서는 Zotero를 따르고 Settings에서 바꾼다. [미확인]
- 학술지 논문 번호(Article No.)를 CrossRef나 PDF 첫 쪽에서 읽는다. [미확인]
- DOI 칸은 하나다. 프리프린트는 arXiv DOI, 출판본은 출판사 DOI. [미확인]
- **DBLP 확인**: 크롬에서 저장한 논문과 File → Check Library with DBLP…로 서재 전체를 DBLP와 비교한다. 빈 칸은 채우고, 다른 값은 Needs Review에서 정민이 고른다(Use This / Keep Mine). Verified 태그 논문은 조용히 채우지 않는다. 출판된 arXiv 논문은 Use Published Version. [미확인]
  이유: DBLP·OpenReview가 앱의 요청을 막아서 크롬 확장을 거친다. 크롬을 켜 둬야 한다.
- 정보 패널·우클릭 메뉴의 기본 구성은 정민과 함께 다듬기로 했다(아직). [결정]

## 목록

- 표의 Citation Key 칸을 고른 줄에서 다시 누르면 바로 편집(기다림 없음). Return 저장, Esc 취소. 이어서 더블클릭이면 편집을 거두고 PDF를 연다. [결정]
  이유: 0.5초 기다림은 느리다.
- 대소문자만 다른 겹치는 키, BibTeX를 깨는 글자는 저장하지 않고 이유를 알린다. [결정]
- 읽기 상태 태그(To Do, In Process, Verified, Completed)는 Tags 칸의 알약을 눌러 바꾼다. 새 논문은 To Do. [미확인]
- **Duplicates**: 같은 DOI·arXiv 번호·제목인 논문을 사이드바에 모은다. 있을 때만 보인다. 합치기는 아직 없다. [미확인]
- `⌘⌫`로 지우면 논문이 PDF와 함께 서재 휴지통으로 간다. `⌘Z`로 바로 되돌린다. [결정]
- **Recently Deleted(서재 휴지통)**: 사이드바에 늘 보이고, 고르면 가운데 표 자리에 지운 논문 목록이 보인다(새 창이 아니다). 위 막대에 Put Back·Empty Trash…, 우클릭에 Put Back·Delete Immediately…, `⌘⌫`는 영구 삭제 확인. 휴지통 안에서는 편집하지 않고 정보 패널은 비운다. [결정]
  이유: 서지 관리 앱에서 논문이 의도치 않게 사라지는 것이 가장 나쁜 일이라, 어떤 삭제도 바로 지우지 않는다(2026-12-02).
  - 30일 동안 둔다. Put Back은 원래 컬렉션과 PDF 자리로 되돌린다(같은 이름이 생겼으면 번호를 붙이고, 컬렉션이 없으면 폴더째 다시 만든다).
  - PDF는 workspace의 `.Quillo/Trash/`에 옮겨 둔다(Drive에 그대로 있다). 다른 논문도 쓰는 PDF는 그대로 둔다.
  - Delete Immediately와 Empty Trash는 "되돌릴 수 없다"고 확인을 받는다. 그때와 30일이 지났을 때 PDF를 macOS 휴지통으로 보낸다.
  - 휴지통의 논문은 목록·검색·Duplicates·참고문헌 복사에서 빠진다. 백업(`Quillo.json`)에 휴지통도 들어간다.
  - AC: 지운 논문을 Put Back하면 같은 id·citation key·태그·노트·소속과 PDF가 돌아온다. 30일 지난 것만 비운다. 백업을 되살리면 휴지통도 돌아온다. (pmcheck)
  - AC: 사이드바 Recently Deleted를 고르면 목록이 표 자리에 보이고, Put Back·`⌘⌫` 영구 삭제가 동작한다. (verify, 2026-12-02 화면 확인)

## 인용 내보내기

- Copy Citation(`⇧⌘C`) APA·ACM·IEEE. [미확인]
- Copy BibTeX(`⇧⌘B`): 논문의 citation key를 그대로 쓴다. 학술지는 전체 이름, `⌥⇧⌘B`는 약어. 넣을 칸은 Settings → BibTeX. `issn`·`isbn`은 기본으로 뺀다. [미확인]
- 새 citation key는 기존 키와 대소문자만 다르게 만들지 않는다. [미확인]
  이유: BibTeX가 같은 키로 본다.
- AC: 대표 논문 몇 편의 BibTeX·인용 문자열이 기대값과 같다. (pmcheck)

## 백업과 복원

- workspace의 숨은 폴더 `.Quillo`에 최신 백업 `Quillo.json`과, 서재를 바꾼 날마다 그날 마지막 상태를 최근 30일치 남긴다. [결정]
  이유: Mac 한 대만 쓰므로 그 Mac이 고장 나도 Drive의 백업으로 되살려야 한다.
- 빈 서재는 논문이 있는 백업을 덮어쓰지 않는다. 켤 때도 백업을 쓴다. [가정]
- File → Restore Library from Backup…으로 최신이나 날짜별 사본에서 되살린다. 바꾸기 전 서재 사본을 App Support에 남긴다. [미확인]
- 서재가 빈 채로 켜졌고 workspace에 백업이 있으면 복원을 권한다. [미확인]
- AC: 백업 → 빈 DB에 복원 → 논문·컬렉션·태그·노트가 같다. (pmcheck)
- AC: 실제 앱에서 서재를 바꾸면 `workspace/.Quillo/Quillo.json`에 그 내용이 생긴다. (verify)
