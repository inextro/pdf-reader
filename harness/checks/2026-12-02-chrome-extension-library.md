# 재점검: 크롬 확장 + 서재 (2026-12-02)

명세: [chrome-extension.md](../features/chrome-extension.md), [library.md](../features/library.md).
방법: `.claude/skills/verify/journeys/connector-library.sh`(시험 앱, 포트 23121, 크롬 확장과 같은 요청), `./scripts/check.sh`(pmcheck, 확장 테스트).
실제 서재와 실제 Quillo는 건드리지 않았다(점검 내내 23120에서 켜져 있었다).

## 결과

`verify` 14/14 통과, pmcheck ALL PASS, 확장 테스트 11/11.

| 확인 | 결과 |
|---|---|
| 새 폴더 → 컬렉션 | 통과 |
| 저장 + PDF 받기 → 논문과 PDF가 workspace에 | 통과 |
| PDF 경로가 workspace 기준 상대 경로 | 통과 |
| 원본을 컬렉션으로 옮기면 PDF도 옮겨짐 | 통과 |
| 참조 넣기: 파일 없이 컬렉션에, 문구 `Added to “Beta” (reference).` | 통과 |
| 이미 그 컬렉션에 있으면 참조를 다시 넣지 않음 | 통과 |
| 같은 논문을 다시 저장하면 existing | 통과 |
| 켜져 있을 때 Finder에서 폴더 이름 바꾸기 → 같은 컬렉션, PDF 경로도 따라감 | 통과 |
| `.Quillo/Quillo.json` 백업 생성 | 통과 |
| 꺼져 있을 때 만든 폴더 → 켤 때 컬렉션 | 통과 |
| 설치된 확장이 옛것이면 켤 때 새로 복사 | 통과 |
| Allow references 꺼짐 → 참조 안 넣음, 문구 `Turn on Allow references in Settings.` | 통과 |

## 명세를 고친 곳

- 크롬 확장 복사 시점: "앱이 켤 때 복사한다"고 적었지만 실제로는 설치할 때 복사하고, 켤 때는 이미 설치된 사본만 새로 바꾼다.
  명세 문장이 틀렸던 것이라 명세를 고쳤다(앱 동작은 그대로). 켤 때 바꾸는 부분은 `[가정]`.

## 아직 확인하지 못한 것

창 조작이 필요해서 Orca Computer Use에 손쉬운 사용 권한이 생긴 뒤에 한다.
- 사이드바에서 고른 컬렉션으로 저장되는지(확장 팝업에서 컬렉션 바꾸기는 위 "옮기기"로 확인)
- Citation Key 칸 바로 편집, 겹치는 키 막기
- Add by Identifier, 켤 때 마지막 컬렉션 열기, 읽기 상태 태그, Duplicates, 지우기·되살리기
- 같은 이름 파일 질문, 컬렉션 지우기(휴지통)

## 정민에게 물은 것 (2026-12-02 답)

1. 같은 이름 PDF로 옮기기: 지금의 Keep Both / Replace / Skip을 유지한다. Skip은 아무것도 지우지 않는다. → `[결정]`
2. 컬렉션을 지우면 그 폴더를 PDF째 휴지통으로 보낸다. → 맞음, `[결정]`
3. Finder에서 컬렉션 폴더를 지웠을 때: PDF를 어디서도 못 찾은 논문을 서재 휴지통(Recently Deleted, 30일)으로. 한꺼번에 많이 사라지면 아무것도 하지 않고 묻는다. → 구현함(library.md Recently Deleted)
4. workspace 폴더 전체가 안 보일 때 아무것도 바꾸지 않는다. → `[결정]`
5. 정보 패널에서 고친 칸 보호: 크롬에서 이미 있는 논문을 다시 저장하면 아무것도 덮어쓰지 않아 따로 할 일이 없다. → 접음
6. 켤 때 확장이 옛것이면 새 파일로 바꾸고, 확장이 스스로 다시 불러온다(Reload 안내 없앰). → 구현함, `[결정]`
