# Quillo — 에이전트 지침

Quillo는 Zotero를 대체하는 정민 전용 macOS 논문 서재 + 내장 PDF 리더다(AppKit, PDFKit, SwiftPM).
범용성보다 정민 본인의 흐름을 우선한다. 사용자 문구(메뉴·버튼·README·CHANGELOG)는 영어, 코드 주석과 harness 문서는 한국어.

## 먼저 읽을 것

- 제품 원칙과 하지 않을 것: [harness/product.md](harness/product.md)
- 기능을 바꾸기 전에 해당 영역 명세를 읽는다: [harness/features/](harness/features/)
- 동작이 바뀌면 명세도 같은 커밋에서 고친다. 명세와 다르게 만들어야 하면 먼저 정민에게 묻는다.
- 문서 쓰는 규칙과 표시(`[결정]`·`[가정]`·`[미확인]`): [harness/README.md](harness/README.md)

## 코드 지도

보이는 이름만 Quillo다. bundle ID `com.inextro.paperlibrary`, App Support 폴더 `PaperLibrary`, `paperlibrary://`,
`X-PaperLibrary` 헤더, Swift 타깃 이름은 예전 이름 그대로 둔다(바꾸면 기존 설치와 업데이트가 깨진다).

| 위치 | 역할 |
|---|---|
| `Sources/PaperLibrary` | 앱 본체: 서재 화면, 정보 패널, workspace 동기화, 크롬 확장용 로컬 서버(127.0.0.1:23120), 메뉴 |
| `Sources/Reader` | 내장 PDF 리더(예전 PaperMark): 탭 창, 형광펜, 번역, 인용 미리보기, Claude 패널 화면 |
| `Sources/ClaudeChat` | Claude 패널의 실행부: claude CLI 찾기·실행, stream-json, 대화 저장. UI 없음 |
| `Sources/PaperMarkLibrary` | 서재 데이터: SQLite, Zotero 가져오기, 백업·복원, 메타데이터 조회. UI 없음 |
| `Sources/PaperMarkCore` | 공통: 형광펜 기하, 단축키, 경로 판단, 업데이트, 데이터 폴더(`AppData`) |
| `Sources/AppUpdater` | 업데이트 확인·설치 창 |
| `Sources/pmcheck` | 검증 CLI. UI 없는 타깃은 여기서 시험한다 |
| `Extension/Chrome` | Save to Quillo 크롬 확장. 테스트는 `Extension/tests` |
| `Resources/` | Info.plist·아이콘(`PaperLibrary/`), Claude 대화 화면(`ClaudeWeb/`, marked·KaTeX) |

## 명령

```sh
./scripts/check.sh                       # 커밋 전 점검: 빌드 + pmcheck + 확장 테스트
./scripts/build-app.sh --dev             # 확인용 빌드(arm64 debug) → build/Quillo.app
./scripts/build-app.sh --dev --install   # 확인용 빌드를 ~/Applications에 설치
./scripts/build-app.sh --test            # 시험 앱 build/Quillo Test.app (데이터 PaperLibrary-Test, 실제 서재와 분리)
.build/debug/pmcheck --claude-preview <폴더>   # Claude 패널을 창 없이 PNG로
.build/debug/pmcheck --claude-context <pdf>    # Claude에 넘길 쪽 나누기 보기(읽기만)
```

- 확인용은 늘 `--dev`. universal release 빌드는 배포 때만(맥이 뜨거워진다).
- 실행 중인 Quillo에 설치할 때: osascript로 끄기 → `--dev --install` → `open -g`로 다시 켜기.
- 화면 동작 확인은 프로젝트 스킬 `/verify`(시험 앱을 조작해 증거를 남긴다). 아직 없거나 낡았으면 `/create-verification-skill`, `/maintain-verification-skill`. 출처는 `.claude/skills/README.md`.
- 시험 앱은 커넥터 포트 23121을 써서 실제 Quillo(23120)와 동시에 켤 수 있다. 끝나면 `build/Quillo Test.app`을 지우고 `lsregister -u`로 등록을 푼다.

## 버전과 배포

- 버전: 셋째 자리 = 수정·다듬기, 둘째 자리 = 새 기능이 하나라도 있을 때(CHANGELOG에 New), 첫째 자리 = 예전 버전과 안 맞는 변경(DB·백업 형식 등).
- 배포 절차: `Resources/PaperLibrary/Info.plist`의 `CFBundleShortVersionString`·`CFBundleVersion` 올리기 → `CHANGELOG.md` 맨 위에
  `## <버전>` 칸 → 필요하면 README → 커밋·push → `./scripts/release.sh`.
- 커밋·push·배포는 정민이 지시할 때만 한다. 커밋 뒤 마지막 태그 이후 사용자에게 보이는 변경이 있으면 배포 시점을 한 줄로 제안한다.

## 하지 않는 것

- 실제 서재에 디버깅용으로 쓰지 않는다: 실행 중인 커넥터에 POST `/save`·`/attach`·`/collection`·`/reference`를 보내지 않고,
  `~/Library/Application Support/PaperLibrary/library.sqlite`에 쓰지 않는다. 읽기 GET과 읽기 전용 sqlite는 된다. 쓰는 시험은 시험 앱이나 pmcheck로.
- 시험 중에 정민 화면에 창을 띄우거나 포커스를 뺏지 않는다(창은 화면 밖에서 만들고 이벤트를 뷰에 직접 보낸다). 꼭 화면이 필요하면 먼저 묻는다.
- 로고·아이콘을 임의로 그리지 않는다. 공식 자산이 없으면 시스템 기호를 쓴다.
- `rm -rf "$VAR"/*` 형태를 쓰지 않는다(훅이 막는다). 리터럴 경로나 `"${VAR:?}"`를 쓴다.
- 실제 `claude` 호출은 확인에 꼭 필요할 때만 한다(정민 구독 사용량).

## 설계 판단

- 선택지는 작업량보다 UX로 비교해 추천한다.
- 새 UI 글자는 15pt 안팎, 여백은 넉넉하게(정민이 작은 글자를 읽기 어려워한다).
- 정민은 Mac 한 대만 쓴다. 기기 간 서재 동기화는 필요 없고, 백업에서 복원이 중요하다.
