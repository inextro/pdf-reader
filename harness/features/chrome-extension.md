# 크롬 확장 Save to Quillo

크롬에서 보고 있는 논문을 PDF와 함께 서재에 저장한다. 코드 `Extension/Chrome`, 테스트 `Extension/tests`(`node --test Extension/tests`).
설계 기록: [design/library-design.md](../design/library-design.md) §9.

## 설치와 연결

- 웹 스토어에 올리지 않고 개발자 모드로 로드한다. 앱 안에 들어 있고, 앱이 켤 때 `App Support/PaperLibrary/ChromeExtension`으로 복사한다. [정민]
- Quillo → Install Chrome Extension…이 설치 단계를 안내한다. 업데이트로 확장이 바뀌면 Reload를 누르라고 알린다. [미확인]
- 확장은 앱의 로컬 서버(127.0.0.1:23120, 헤더 `X-PaperLibrary: 1`)와 이야기한다. Quillo가 꺼져 있으면 `paperlibrary://`로 켠다. [가정]
- workspace를 고르기 전에는 Quillo를 열어 workspace를 고르라고 안내한다. [미확인]

## 저장

- 지금 페이지의 논문을 PDF와 함께 사이드바에서 고른 컬렉션에 저장한다. 페이지 메타데이터를 읽고 CrossRef·arXiv로 채운다. [정민]
- 학교 구독으로 열리는 사이트에서 동작해야 한다: ACM, IEEE Xplore, ScienceDirect, Taylor & Francis, Springer, arXiv, OpenReview, NeurIPS, ACL, ICLR, CVF, PMLR. [정민]
  이유: v1.0.0 배포 조건이 이 사이트들의 저장 시험이었다.
- OpenReview 논문은 채택됐을 때만 학회 논문으로, 학회 이름과 함께. [미확인]
- AC: 사이트별 저장 시험. (수동, checks/manual.md)

## 이미 있는 논문

- 팝업에 [Cancel] [Move here] [Add as reference]가 있고 기본은 Add as reference. [정민]
- Move here 아래에 바뀌는 자리를 한 줄로 보인다(예: `archive → RL-temp`, PDF가 없고 여러 컬렉션이면 `+ RL-temp`). [정민]
- 이미 그 컬렉션에 있으면 두 버튼 모두 꺼진다. Allow references가 꺼져 있으면 Add as reference가 꺼진다. [정민]
- 문구(정민이 고름): `Turn on Allow references in Settings.` / `Pick a collection to add a reference.` / `Added to “X” (reference).` [정민]
- AC: 위 버튼 상태 규칙. (`node --test Extension/tests`)

## DBLP·OpenReview 조회 대행

- DBLP와 OpenReview가 앱의 요청을 막아서 확장이 대신 조회한다. 그래서 DBLP 확인 중에는 크롬을 켜 둬야 한다. [미확인]
