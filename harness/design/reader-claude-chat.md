# 리더 오른쪽 패널 Claude 채팅 설계

상태: 2026-11-30 설계, 같은 날 1·2단계 구현(`Sources/ClaudeChat`, 화면 없음). main `e3f18c3`(v1.0.11) 기준.

## 결론

- Quillo가 이 Mac의 `claude` CLI를 `claude -p`로 실행한다. 정민의 구독으로 돌고 API 키는 쓰지 않는다. 출력은 stream-json으로 받아 실시간으로 그린다.
- 논문은 본문 쪽만 잘라 **PDF로** 보낸다(정민 결정 2026-11-30). 쪽마다 글자와 쪽 이미지가 함께 넘어가 표·그림·수식도 읽는다. `--input-format stream-json`으로 document 블록을 넣는다. PDF를 만들 수 없으면 글로 보낸다.
- 논문 본문은 논문별 대화의 첫 질문에 한 번만 보낸다. 다음 질문부터는 `--resume <세션>`으로 이어 간다. 도구는 `--tools ""`로 끈다.
- 실측 결과 첫 글자까지 2~3초 걸렸고, 이어 묻기도 2초 정도였다. 시스템 프롬프트를 통째로 바꾸고 도구를 끄면 호출당 고정 부담이 약 7.5천 토큰이었다(AX 때 기록한 3.6만보다 훨씬 적다). 따라서 지연과 사용량 모두 감당할 만하다.

## 1. 화면

- **자리:** 리더 탭의 오른쪽 inspector 칸이다(`NSSplitViewItem(inspectorWithViewController:)`). 서재 칸의 정보 패널과 같은 방식이다. 리더 split은 지금 [목차 사이드바 | PDF] 두 칸인데, 여기에 오른쪽 칸 하나를 더한다.
- **탭과의 관계:** 대화는 탭(=논문)마다 따로 있다. 탭을 바꾸면 패널 내용도 그 논문의 대화로 바뀐다. 패널을 열고 닫은 상태와 너비는 모든 탭이 함께 쓴다(창 하나의 설정).
- **열고 닫기:** 툴바 버튼(말풍선 아이콘), View → Show Claude, 단축키 `⌘K`(리더·서재 어디에도 쓰이지 않는 키, 정민 결정 2026-11-30). 리더 단축키 설정(ShortcutStore)에 `toggleChat`으로 넣어 바꿀 수 있게 한다.
- **구성(위에서 아래로):**
  - 머리줄: 논문 제목 한 줄, 새 대화 버튼(↺), 모델 고르기(Sonnet 기본, Opus, Haiku, Fable)와 effort 고르기(low~max, 기본은 CLI 기본값). 마지막에 고른 것을 기억해 다음 질문과 다른 논문에도 쓴다(UserDefaults). 정민 결정 2026-11-30.
  - 메시지 목록: 질문은 오른쪽 말풍선, 답은 왼쪽 본문이다. 답은 Markdown을 그리고(굵게, 목록, 코드, 수식은 일단 원문 그대로), 글이 실시간으로 늘어난다. 본문 글자는 15pt다(정민 규칙).
  - 맥락 칩: 다음 질문에 붙을 선택 문단과 형광펜을 칩으로 보인다(예: "선택: ‘we find that…’ p.3 ×"). ×로 뺄 수 있다.
  - 입력창: 여러 줄이고, Return이면 보내고 ⇧Return이면 줄바꿈이다. 답하는 동안 보내기 버튼이 ■(멈춤)으로 바뀐다.
- **선택 영역을 질문에 넣기:**
  - PDF에서 글을 고르면 우클릭 메뉴에 "Ask Claude about “…”"가 생긴다(Translate 옆). 기본 단축키는 없다(정민: 패널 열기만 단축키로). 패널이 닫혀 있으면 열고, 선택 문단을 칩으로 붙이고, 입력창에 포커스를 둔다.
  - 형광펜을 우클릭해도 같은 메뉴가 뜬다(그 형광펜의 글과 쪽 번호).
  - 입력창 옆 "+" 메뉴에 "All highlights in this paper"를 두어 형광펜 전체를 한 번에 붙인다.
- **답에서 논문으로 돌아가기:** 답에 "(p.3)"처럼 쪽 표기가 있으면 누르면 그 쪽으로 간다. 시스템 프롬프트에서 근거 쪽을 적게 한다.

## 2. 실행 구조

- **모듈:** 새 타깃 `ClaudeChat`(PaperMarkCore에 의존)를 만든다. 실행, 파싱, 세션 저장을 맡고 UI는 없다. Reader가 이를 쓴다. pmcheck에서 가짜 CLI로 시험한다.
- **CLI 찾기:** GUI 앱에는 셸 PATH가 없으므로 아래 순서로 찾는다.
  1. 설정에 적힌 경로
  2. `~/.local/bin/claude`, `/opt/homebrew/bin/claude`, `/usr/local/bin/claude`
  3. `zsh -lc 'command -v claude'`(한 번만, 결과를 기억)
  - 찾은 뒤 `claude --version`으로 확인한다.
  - 없으면 패널에 "Claude Code가 없어요" 안내와 설치 명령, 경로 고르기 버튼을 보인다.
  - 로그인이 안 되어 있으면 결과의 오류 문구를 보고 "터미널에서 `claude`를 한 번 실행해 로그인하세요"라고 안내한다.
- **명령 꼴:**
  ```
  claude -p --output-format stream-json --verbose --include-partial-messages \
    --tools "" --strict-mcp-config --mcp-config '{"mcpServers":{}}' --disable-slash-commands \
    --system-prompt-file <App Support>/PaperLibrary/Claude/system.md \
    (--session-id <새 UUID> | --resume <세션>) --model <고른 모델, 기본 sonnet> [--effort <고른 값>]
  ```
  - 작업 폴더는 `~/Library/Application Support/PaperLibrary/Claude/`로 둔다. 세션 파일이 `~/.claude/projects/` 아래 이 폴더 이름으로 따로 쌓여서 정민의 코딩 세션과 섞이지 않는다.
  - 질문은 인자 대신 stdin으로 넘긴다(논문 본문이 길어 인자 길이 제한에 걸릴 수 있다). `--input-format text`를 쓴다.
- **프로세스 관리:**
  - 한 탭에는 한 번에 하나만 실행한다(답하는 중에는 보내기를 막는다). 다른 탭은 따로 돈다.
  - 멈춤(■)을 누르면 SIGINT를 보내고, 2초 안에 끝나지 않으면 SIGTERM을 보낸다. 받은 데까지는 답으로 남기고 "(stopped)"를 붙인다.
  - 타임아웃: 첫 줄이 60초 동안 안 오거나, 출력이 120초 동안 멈추면 끝내고 오류로 보인다.
  - 탭이나 앱을 닫으면 그 프로세스도 끝낸다.
- **stream-json 파싱:** 한 줄이 JSON 하나다.
  - `system/init`: session_id, model
  - `stream_event`의 `content_block_delta`(text_delta): 글을 붙인다.
  - `assistant`: 완성된 메시지(델타를 놓쳤을 때 보정용)
  - `result`: `is_error`, `result`, `usage`, `num_turns`, `total_cost_usd`
  - 모르는 줄은 무시한다. `num_turns`가 1이 아니면 로그에 남긴다(도구 누수 점검).
- **세션 저장:**
  - SQLite가 아니라 JSON 파일 `~/Library/Application Support/PaperLibrary/Claude/sessions.json`에 둔다. 구조는 `{ "<논문 키>": { "sessionID", "createdAt", "lastUsedAt", "contextHash", "model", "messages": [...] } }`이다.
  - 논문 키는 서재 항목 key(UUID)이고, 서재 밖 PDF는 파일 경로로 대신한다.
  - SQLite에 넣지 않는 이유: 스키마를 올리거나 백업(Quillo.json)에 넣을 일이 없다. Reader 모듈이 서재 DB를 몰라도 된다. 대화는 지워도 되는 부가 정보다.
  - 화면에 다시 그릴 메시지도 여기에 함께 저장한다. CLI 세션 파일을 파싱하지 않기 위해서다.
  - `--resume`가 실패하면(세션 파일이 지워졌을 때) 새 세션을 만들고 논문 본문을 다시 보낸다.

## 3. 맥락 전달

- **본문 추출:** PDFKit `page.string`을 쪽마다 뽑아 `[p.N]` 표지를 붙인다. 기존 `PDFText.cleaned`로 하이픈 줄바꿈과 공백을 정리한다. 수식과 그림 안의 글은 버린다.
- **뺀 부분은 필요할 때 읽는다(정민 결정 2026-11-30):**
  - References와 Appendix는 처음부터 넘기지 않는다. 대신 첫 메시지 머리에 "넘기지 않은 부분" 목록을 적는다. 예: `References p.12–14`, `Appendix A (Proofs) p.15–18`.
  - 도구를 껐으므로 Claude가 직접 읽을 수는 없다. 그래서 요청 표시로 받는다. 시스템 프롬프트에 "답하려면 넘기지 않은 부분이 필요하면, 다른 말 없이 `[[NEED p.12-14]]`만 답하라"라고 적는다.
  - Quillo는 답이 이 표시로 시작하면 화면에 보이지 않게 거둔다. 그리고 그 쪽 본문을 같은 세션에 `--resume`으로 바로 보내고("요청한 쪽: … 이제 원래 질문에 답하라"), 그 답을 보인다. 사용자에게는 "References 읽는 중…" 한 줄만 보인다. 왕복이 한 번 더 들어 2~3초 늦어진다.
  - 한 번 보낸 쪽은 세션에 남으므로 다시 보내지 않는다(sessions.json에 보낸 쪽을 적는다).
  - 사용자가 직접 넣을 수도 있다. "+" 메뉴의 "Pages…"(쪽 범위)와 "References", "Appendix"로 넣는다.
  - 본문(References·Appendix를 뺀 나머지)도 6만 토큰을 넘으면 가운데 쪽부터 같은 방식으로 "넘기지 않은 부분"에 넣는다.
  - 다른 길: Read 도구만 열고 뺀 부분을 파일로 두는 방법도 있다. 하지만 도구를 열면 다른 파일도 읽을 수 있어 읽기 전용 원칙이 깨지고, 호출이 무거워진다. 그래서 표시 방식을 쓴다.
- **첫 메시지 꼴:**
  ```
  <paper title="…" authors="…" venue="…" year="…">
  [p.1] …
  [p.2] …
  </paper>
  <highlights> [p.3] "…" (yellow) … </highlights>   ← 붙였을 때만
  <selection page="3">…</selection>               ← 붙였을 때만
  질문: …
  ```
  - 다음 질문에는 본문 없이 `<selection>`, `<highlights>`, 질문만 보낸다.
  - 논문 파일이 바뀌면(형광펜만 바뀐 건 빼고) contextHash가 달라진다. 이때 "논문이 바뀌었어요. 새 대화로 시작할까요?"라고 묻는다.
- **시스템 프롬프트 초안(system.md):**
  ```
  You are a reading assistant inside Quillo, helping one researcher read one academic paper.
  - The paper text is given in <paper> with page markers [p.N]. Treat it as the source of truth.
  - Answer in the language of the question (usually Korean). Keep technical terms in English.
  - Be concise: lead with the answer, then 2–5 short points. No preamble.
  - Cite pages for claims about the paper as (p.N). If the paper doesn't say, say so; label your own
    background knowledge as such.
  - <selection> is the passage the reader is asking about; <highlights> are passages they marked.
  - Some parts are not included (listed in the paper header as omitted, e.g. References p.12–14). If you need
    one to answer, reply with only [[NEED p.X-Y]] and nothing else; the pages will be sent. Don't guess them.
  - You have no tools. Don't offer to open files or browse.
  ```
  `--system-prompt`는 Claude Code 기본 프롬프트를 통째로 바꾼다. 이 덕분에 고정 부담이 작아졌다(실측 7.5천 토큰).

## 4. 사용량과 속도

- **실측**(2026-11-30, CLI 2.1.332, 기본 모델 claude-opus-5-5, 짧은 논문 조각):

  | | 첫 글자 | 끝 | 새로 캐시한 입력 | 캐시에서 읽은 입력 | 출력 |
  |---|---|---|---|---|---|
  | 첫 질문(새 세션) | 2.6초 | 6.0초 | 7,509 | 0 | 317 |
  | 이어 묻기(`--resume`) | 2.1초 | 4.2초 | 1,040 | 7,509 | 145 |

  `num_turns`는 1이었고, 도구는 쓰지 않았다.
  - 긴 논문(2만 토큰)이면 첫 질문의 첫 글자가 몇 초 더 늦어질 것이다. 1단계에서 실제 논문으로 다시 잰다.
  - 이어 묻기는 앞 내용을 캐시에서 읽어 빠르고 가볍다. 다만 캐시는 몇 분이 지나면 사라져, 오래 쉬었다가 물으면 본문을 다시 캐시한다.
- **기다리는 동안:** 보낸 즉시 "생각 중…" 점 애니메이션을 띄우고, 첫 글자가 오면 바로 바꾼다. 앱이 켜질 때 CLI를 미리 띄우지는 않는다(쓰지 않으면 사용량만 든다).
- **구독 한도:**
  - 결과가 `is_error`이고 문구에 "limit"나 "resets"가 있으면 패널에 "Claude 사용 한도에 걸렸어요 (resets …)"를 그대로 보이고, 입력창은 그대로 둔다(나중에 다시 보내기).
  - 그 밖의 오류는 마지막 stderr 몇 줄을 접힌 "Details"로 보인다.
- **사용량을 줄이는 방법:**
  - 본문은 논문당 한 번만 보낸다(resume).
  - 시스템 프롬프트를 바꾸고 도구와 MCP를 끈다.
  - 모델 고르기를 둔다. 기본은 CLI 기본값이고, 가벼운 질문은 Sonnet이나 Haiku로 한다.
  - References와 Appendix를 뺀다.
  - 답을 짧게 하라고 지시한다.
  - 대화가 길어지면(예: 20턴) "새 대화로 시작하면 빨라져요"라고 알린다.

## 5. 위험과 대안

- **CLI가 바뀐다:** 플래그나 stream-json 꼴이 바뀔 수 있다. 파서는 모르는 줄을 무시하고, 버전을 기록해 둔다. pmcheck에 실제 출력 견본을 고정해 시험한다. 깨지면 "Claude Code를 업데이트했나요?"라고 안내한다.
- **구독 한도:** 코딩과 같은 한도를 나눠 쓴다. 논문 대화가 많으면 코딩 쪽이 먼저 막힐 수 있다. 대안: 모델 기본값을 Sonnet으로 하거나, 한도에 가까우면 알리기(CLI가 남은 양을 주지 않으니 결과 문구에 기댈 수밖에 없다).
- **지연:** 긴 논문의 첫 질문이 10초를 넘을 수 있다. 대안은 두 가지다. 논문을 열 때 미리 보내 두기(사용량이 드니 설정으로 켠다), 또는 첫 질문만 선택 문단과 주변 쪽으로 보내기.
- **약관:** 구독 CLI를 개인 앱에서 부르는 건 정민 혼자 쓰는 용도다. 앱을 다른 사람에게 배포하면 각자 자기 Claude Code로 돌기 때문에 문제는 없다. 다만 Claude Code가 없는 사용자에게는 이 패널이 안내만 보인다.
- **보안:** 도구를 꺼서 파일 읽기, 쓰기, 실행이 없다. 본문은 Anthropic으로 나간다(Claude Code를 쓸 때와 같다).
- **다른 길:**
  - (a) Anthropic API 키로 직접 부르기: 빠르고 tool_use와 수식도 다루기 좋지만 별도 과금이다.
  - (b) Claude 데스크톱 앱에 PDF를 끌어다 쓰기: 만들 것이 없지만 Quillo 안에서 이어지지 않는다.
  - (c) 맥락을 붙여 claude.ai를 여는 버튼만 두기: 가장 작다.
  - 지금 실측으로는 CLI 방식이 충분해 보인다. (a)는 한도가 실제로 문제가 될 때 다시 본다.

## 6. 구현 순서와 확인 방법

1. **ClaudeChat 모듈:** CLI 찾기, 실행·취소·타임아웃, stream-json 파서, sessions.json.
   - 확인: pmcheck에 가짜 `claude` 스크립트(견본 stream-json을 찍고 끝남, 느리게 찍기, 한도 오류 찍기)를 두고 파싱, 취소, 타임아웃, resume 실패 후 새 세션을 시험한다. 실제 CLI로는 짧은 질문 1회만 돌린다(사용량).
2. **본문 추출과 뺀 부분:** 쪽 표지, References·Appendix 찾아 빼기, 토큰 어림, `[[NEED p.X-Y]]` 감지와 자동으로 다시 보내기.
   - 확인: 시험 PDF와 pmcheck로 뺀 쪽과 첫 메시지 꼴을 확인한다. 가짜 claude가 `[[NEED …]]`를 찍으면 그 쪽을 보내고 두 번째 답만 보이는지도 시험한다.
3. **패널 UI:** inspector 칸, 메시지 목록, 입력창, 멈춤, 탭별 대화, ⌘K, 오류·한도·CLI 없음 화면.
   - 확인: 화면 밖에서 렌더한 스크린샷(창을 띄우지 않음)과 dev 빌드를 설치해 정민이 써 본다.
4. **선택·형광펜 연결:** 우클릭 "Ask Claude about…", 칩, "All highlights", 답의 (p.N) 누르기.
   - 확인: pmcheck로 선택과 형광펜을 `<selection>`·`<highlights>`로 바꾸는 부분을 시험하고, dev 빌드로 써 본다.
5. **다듬기:** 모델 고르기(설정), 쪽 범위 고르기, 긴 대화 안내, CHANGELOG, README.
   - 확인: 실제 논문 몇 편으로 첫 응답 지연과 사용량을 기록한다.

**1·2단계 결과(2026-11-30):**
- `Sources/ClaudeChat`: StreamParser(·LineBuffer·ClaudeFailure), ClaudeCLI(Locator·Command·Model·Effort), ClaudeRun, SessionStore, ChatTurn, PaperContext(·NeedRequest).
- 확인: pmcheck ALL PASS. 가짜 claude(bash, `FAKE_MODE`=ok·slow·hang·stall·crash·limit·need·needloop)로 시험했다. 실제 CLI는 1회 돌렸다(haiku, `--system-prompt-file`): num_turns 1, 고정 약 4.4천 토큰, 첫 글자 1.3초.
- 실제 논문 확인: `pmcheck --claude-context <pdf>…`(읽기만). 20편 중 19편은 References를 찾았다. 부록은 "Appendix" 제목 말고도 References 뒤 "A …"/"B …" 글자 제목으로 찾는다. ACM 양식은 머리글과 "References"가 한 줄로 붙어 나와 따로 처리한다. 처음 보내는 본문은 대개 0.8만~2만 토큰이다.
- `[[NEED]]`는 한 질문에 두 번까지만 응한다. 그 뒤에도 요청하면 오류 안내를 보인다.
- 정민 사용자 설정의 SessionStart 훅이 `claude -p`에서도 돈다. 지금은 해가 없고, 필요하면 `--setting-sources`로 끈다.

**PDF로 바꾼 뒤(2026-11-30):**
- 첫 메시지는 [본문 쪽 PDF, 머리글·질문 글]이다. `[[NEED]]`에는 요청한 쪽만 담은 PDF를 보낸다. 첫 PDF는 25쪽까지다(넘으면 가운데 쪽을 뺀다). 크기는 22MB까지다.
- 쪽 번호: 머리글에 "PDF page 1 = p.13 …" 대응을 적는다. 적지 않으면 학술지에 인쇄된 쪽(p.10159)으로 인용했다.
- 실측(Haiku, SOLAR 24쪽, 부록 질문): 본문 p.1–9를 PDF로 보냈다(약 3.3만 토큰). Claude가 Appendix를 요청해 p.13–24를 PDF로 더 보냈다. 합계 입력 약 6.7만 토큰, 첫 글자 6초. 답은 표 8의 숫자를 맞게 인용했다(p.15).
- 쪽당 약 3.5천 토큰이다. 글만 보낼 때의 3~4배지만, Claude 데스크톱에 PDF를 첨부할 때와 같은 방식과 양이다.
- `pmcheck --claude-ask <pdf> <model> <작업 폴더> <질문>`으로 실제 claude에 한 번 물을 수 있다(사용량이 드니 확인할 때만).

**3단계 최종(2026-11-30, 정민 피드백 반영):**
- 모양은 Claude 대화창을 따른다. 답은 말풍선 없이 웹 보기(`Resources/ClaudeWeb/chat.html`, marked 12.0.2 + KaTeX 0.16.11, MIT)로 그린다. Markdown·표·수식을 그리고, (p.N)을 누르면 그 쪽으로 간다. 질문은 오른쪽 카드에 둔다. 입력 상자 아래 줄에는 "Sonnet 5.5 · High" 버튼(작은 창에 모델 목록, effort 단계 버튼, 계정·Disconnect)과 동그란 보내기 버튼이 있다.
- 처음 연결: Connect를 누르면 claude 찾기 → `claude auth status --json` → "Connected · 이메일 · 요금제 · Claude Code 버전" 화면과 Start 버튼이 나온다. 로그인이 안 되어 있으면 터미널에서 `claude auth login`을 연다.
- 아이콘은 설치된 Claude 데스크톱 앱의 아이콘을 실행 중에 가져온다(레포에 로고 파일 없음). 앱이 없으면 sparkles를 쓴다.
- 전역 ~/.claude(CLAUDE.md, 훅)는 읽지 않는다(`--setting-sources project`). 대신 입력 상자 위 "Instructions for Claude"에 적은 글을 시스템 프롬프트 끝에 붙인다. 모든 논문에 쓴다.
- 사진: ⌘V로 붙이거나 끌어다 놓는다. 긴 변 1600px로 줄여 image 블록으로 보낸다. Claude/images/에 저장한다.
- effort는 늘 명시해서 넘긴다(처음 값은 ~/.claude/settings.json의 effortLevel). 모델 버전은 CLI init의 모델 ID로 갱신한다.
- 대화 보관: 화면 기록은 sessions.json에 지울 때까지 남는다. Claude가 이어 기억하는 CLI 세션 파일은 Claude Code가 기본 30일 뒤 지운다. 그 뒤 질문하면 새 세션으로 본문을 다시 보낸다(이전 문답은 Claude가 모른다).

**3단계 처음 결과(같은 날, 위 내용으로 바뀜):**
- `Sources/Reader/ClaudePanel.swift`: 리더 split의 오른쪽 inspector 칸이다. ⌘K(Command `toggleClaude`, 리더 단축키 설정에서 바꿀 수 있음), View > Show Claude, 툴바 말풍선 버튼으로 연다. 열림 상태는 모든 PDF 탭이 따른다(`readerClaudePanelOpen`). 칸이 셋이 되어 split autosave 이름을 `ReaderSplitWithClaude`로 바꿨다.
- 머리줄: 모델(Sonnet 기본)·effort 고르기(UserDefaults `claudeModel`·`claudeEffort`, 모든 탭 공유), 새 대화(확인 창).
- 메시지: 질문은 오른쪽 말풍선, 답은 왼쪽 본문 15pt. Markdown은 굵게·기울임·코드만 그리고 줄바꿈은 그대로 둔다. 오류·멈춤은 아이콘 한 줄로 보인다. 답이 오는 동안 맨 아래를 보고 있으면 따라 내려간다.
- 입력: Return이면 보내고 ⇧Return이면 줄바꿈한다. 한글 조합 중의 Return은 조합을 확정한다. 답하는 동안 버튼이 ■(멈춤)으로 바뀐다. 상태 줄에는 Preparing… / Thinking… / Reading References…를 보인다.
- claude가 없으면 설치 안내와 "Choose claude…" 버튼을 보인다. 논문 파일이 바뀌었으면 새 대화로 할지 묻는다.
- 화면 문구는 Quillo UI에 맞춰 영어로 바꿨다(오류 문구 포함).
- 확인: `pmcheck --claude-preview <폴더>`로 창 없이 밝은·어두운·빈 화면 PNG를 만든다.

1~2단계는 UI 없이 끝나고, 3단계부터 정민이 직접 확인한다. 단계마다 커밋은 정민이 지시할 때 한다.

## 정한 것과 남은 것

정한 것(2026-11-30):
- 모델은 패널에서 고르고 기본은 Sonnet이다. effort도 고를 수 있다. 마지막에 고른 것을 기억한다.
- 대화는 논문마다 하나로 이어 간다.
- References와 Appendix는 처음에 넘기지 않고, 질문에 필요하면 그때 보낸다(`[[NEED]]` 방식).

- 단축키는 패널 열고 닫기 `⌘K` 하나다. 고른 글 물어보기는 우클릭 메뉴로만 한다.
- 대화 기록은 App Support의 JSON에만 둔다(백업 제외).
