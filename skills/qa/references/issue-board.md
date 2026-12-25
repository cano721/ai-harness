# Jira 초안 보드 — issues.json 형식, 기록, 빌드, 게시, 등록

`$ROOT`는 플러그인 루트다(`SKILL.md` 참고). 모든 명령은 `python3 "$ROOT/scripts/qa.py" <하위 명령>`이다.

## 목차
1. 작업 폴더 구조
2. 증거 기록
3. issues.json 형식
4. 이슈 쓰는 법 (문장 규칙)
5. 빌드와 게시
6. 재검증 결과 반영
7. Jira 등록

## 1. 작업 폴더 구조
작업 폴더는 세션 임시 폴더 아래에 둔다(휘발성이므로 보드 링크와 핵심 사실은 메모리에 남긴다).
```
<work>/
  qa.config.json        # references/qa.config.example.json 복사 후 수정
  curls.json            # qa.py record가 덧붙이는 증거 기록(배열)
  rv.json               # qa.py rv가 덧붙이는 재검증 기록(배열)
  media/                # 캡처(.png)
  vid/                  # 동영상(.webm)
  issues.json           # 이슈 원본
  out/                  # qa.py board 결과 (index.html, media/, files.json)
```

## 2. 증거 기록
브라우저 스킬·CDP 어댑터·curl 직접 호출 중 무엇으로 얻었든 요청과 응답을 파일로 받아 같은 명령으로 기록한다.
```bash
# 요청 JSON: {"method": "POST", "url": "...", "headers": {"Authorization": "Bearer ..."}, "body": {...}}
python3 "$ROOT/scripts/qa.py" record --dir <work> --name B13 --title "회원 목록 조회" \
  --request req.json --status 200 --response resp.json --token-var ADMIN_TOKEN --media <work>/media/B13_목록.png
```
- curl의 인증 헤더는 `$ADMIN_TOKEN` 같은 변수 참조로, 다른 키 헤더는 헤더 이름 변수로 바뀐다. 응답의 휴대폰·이메일·`redact.names` 실명·민감 키 값은 가려서 남는다.
- 같은 이름으로 여러 번 기록하면 보드에서 `B13:0,2`처럼 순서로 골라 붙일 수 있다.
- 따로 가림만 확인하려면 `qa.py redact --input resp.json`, curl 문자열만 보려면 `qa.py curl --request req.json`.
- 요청·응답 파일은 임시 파일이다. 원문이 남지 않게 기록 뒤 지운다.

## 3. issues.json 형식
```json
{
  "meta": {
    "title": "서비스명 기능명 Jira 이슈",
    "eyebrow": "Jira 이슈 초안 · 기능 스테이징 검증 2026-11-19",
    "footer": "기능 스테이징 검증 2026-11-19",
    "idPrefix": "QA",
    "specLabel": "프로토타입",
    "tabs": [{ "key": "main", "label": "1차 검증" }],
    "ledes": { "todo": "…", "all": "…", "main": "…" },
    "accountDefault": "사용자 qa-user · 관리자 qa-admin (비밀번호는 별도 공유)",
    "defaultLabels": "기능명, STAGING",
    "fieldHints": { "parent": "예: ACME-1028", "fixVersion": "예: v9.0.0", "priority": "예: B" },
    "tokenLegend": [["USER_TOKEN", "사용자 사이트 API"], ["ADMIN_TOKEN", "관리자 API"]],
    "passedTitle": "프로토타입 기준으로 확인했고 설계대로 동작한 것 (이슈 제외)"
  },
  "issues": [
    { "sev": "P1", "type": "bug", "area": "개인정보", "proto": true, "protoRef": "CASE 2",
      "title": "[관리자] 목록의 휴대폰 번호 마스킹이 화면마다 다름",
      "env": "PC Chrome (staging)", "url": "https://admin.acme-staging.example.com/members",
      "steps": ["…를 연다.", "…를 누른다."],
      "actual": "실제로 본 것. 숫자·응답 코드·문구 그대로.",
      "expected": "어떻게 돼야 하는지. 정책 결정이 필요하면 그렇게 적는다.",
      "protoNote": "문서 원문 인용", "note": "캡처의 번호는 문서용으로 가림.",
      "media": ["B13_목록.png"], "curl": ["B13", "X_C11:1,2"] }
  ],
  "passed": [["CASE 2", "일괄 승인 확인 창 \"선택한 3건을 승인할까요?\"", "main"]],
  "untested": ["실제 iPhone 기기: 에뮬레이션으로만 확인", { "text": "…", "tab": "main" }]
}
```
- `title`은 `<title>`과 h1. 2~4단어 이름. `footer`는 본문 맨 끝 출처 줄.
- `idPrefix`: QA01, QA02 … (배열 순서). 보드 db가 ID로 필드를 저장하므로 새 이슈는 항상 맨 끝에 붙인다.
- `tabs`: '작업 필요'·'전체' 탭은 자동으로 앞에 붙는다. 묶음이 생기면(예: 새 배포분 재검증) 탭을 추가하고 이슈에 `tab`을 준다.
- 필드: `type` bug|imp, `sev` P1|P2|P3, `tab`(생략 시 첫 탭), `proto`/`protoRef`/`protoNote`(기준 문서 관련일 때), `media`(캡처 파일 이름), `curl`(curls.json의 이름, `:인덱스`로 일부만), `status`(선택: `open` 기본·`fixed`·`closed`·`wontfix`).
- **blocking 이슈**: `sev`가 `P1`이고 `status`가 `open`이거나 없는 이슈다. 러너의 병합 뒤 `qa` 단계는 보드가 있고 blocking 이슈가 0개여야 통과시킨다. 고친 이슈는 `status`를 `fixed`로 바꾸고 보드를 다시 만든다.

심각도 기준:
- P1: 개인정보 노출·동의 범위 위반, 데이터 정합성 붕괴(한 사람 두 소속, 이력 소실), 핵심 흐름 차단, 중복 생성.
- P2: 서버 검증 누락, 잘못된 오류·문구로 사용자가 막힘, 상태 정리 누락(영구 대기), 결과 안내 없음, 주요 화면 레이아웃 깨짐.
- P3: 문구·용어 불일치, 사소한 UI, 접근성, 문서 불일치, 개선 제안.

## 4. 이슈 쓰는 법 (문장 규칙)
- 제목: `[영역] 무엇이 어떻게 잘못됨 (보조 정보)`. 사용자가 보는 현상으로 쓴다. 개선은 `[개선]`, 정책 판단이 필요하면 `[확인 필요]`.
- 재현 방법은 번호 단계, 한 단계에 한 행동. 테스트 데이터(기관명, 값)를 구체적으로.
- 현재 상황에는 본 것만: 응답 코드, 오류 코드, 화면 문구를 따옴표로, 숫자(전체 47 → 44). 추측은 "~로 보인다"로 구분.
- 기대결과는 한 문장. 기준 문서 근거가 있으면 protoNote에 원문.
- 쉬운 해요체·평서문, 내부 용어 대신 화면 용어. 개인정보는 캡처·응답 모두 가린다(`qa.py`가 휴대폰·이메일·`redact.names`·민감 키를 처리, 이름은 설정 `redact.names`에 추가).
- 비밀번호·API 키 원문은 어디에도 쓰지 않는다. 계정은 "비밀번호는 별도 공유". 테스트 계정 금고(`/ai-harness:test-accounts`)를 쓰면 계정 이름(`staging/shop/manager`)만 적는다.

## 5. 빌드와 게시
```bash
python3 "$ROOT/scripts/qa.py" board --dir <work> --issues <work>/issues.json
```
출력에서 `missing media: none`, `empty curl refs: none`인지 확인한다. 이슈 문장에 남은 실명·번호도 빌드 때 한 번 더 가린다. 저장소 템플릿 대신 다른 템플릿을 쓰려면 `--template`.

이슈 트래커 키(`--issue-key ACME-12`·`owner/repo#N`·이슈 URL, 여러 번 가능)나 그래프 러너 런 ID(`--run <RUN_ID>`)를 주면 `${HARNESS_METRICS_DIR:-~/.ai-harness}/qa/index.json`에 `{key, run, dir, board, issues, at}`를 남긴다(같은 키·런·폴더는 갈아끼운다). 러너의 병합 뒤 `qa` 단계(`<run>/qa-request.md`가 이 명령을 준다)와 러너 밖 이슈 완료 전환을 막는 QA close guard가 이 인덱스로 보드를 찾는다. 키는 Jira 대문자, GitHub 소문자 `owner/repo#N`으로 맞춘다.
```bash
python3 "$ROOT/scripts/qa.py" board --dir <work> --issues <work>/issues.json --issue-key <키> [--run <RUN_ID>]
```

게시(Artifact 도구가 있을 때):
- 처음: `file_path` = `<work>/out/index.html`, `files` = `out/files.json` 내용(경로 → 파일), `capabilities` = `{ "db": {}, "downloads": {} }`(capabilities를 넘기기 전에 artifact-capabilities 스킬이 있으면 로드한다), `icon` = "bug".
- 갱신: 같은 file_path로 다시 게시. 새 캡처가 생겼으면 files에 추가. capabilities는 생략(유지됨).
- 게시 뒤 링크를 메모리(reference)에 남긴다. 임시 폴더는 지워질 수 있으므로 다음 세션에서는 Artifact를 읽어 갱신한다.
- Artifact 도구가 없으면 `out/index.html` 경로를 알려 준다. 그때 보드 필드는 그 브라우저에만 저장된다.

보드 기능: 탭(작업 필요 = 재검증에서 '수정됨'이 아닌 것, 전체, meta.tabs), 필터(등록 상태·유형·기준 문서·심각도·재검증), 이슈별 Jira 필드(상위 항목·우선 순위·수정 버전·Sprint·담당자·레이블)와 "등록 대상"·"버그 아님" 표시, 공통 필드 일괄 적용, 제목/본문(Markdown) 복사, 첨부 저장. 필드는 db `issues/<ID>`와 `settings/defaults`에 저장된다.

## 6. 재검증 결과 반영
```bash
python3 "$ROOT/scripts/qa.py" rv --dir <work> --id QA12 --status 재현 --note "무엇을 해서 무엇을 봤는지 한두 문장" \
  --media <work>/media/RV_QA12.png [--basis code] [--request req.json --http-status 200 --response resp.json]
```
- status: `재현` | `수정됨` | `변경`(동작은 바뀌었지만 문제가 남음) | `확인 불가`(이유를 note에).
- `--basis code` = 화면을 못 띄워 배포된 프론트 코드로 확인. 날짜는 `--date`, 없으면 `RV_DATE`, 없으면 오늘.
- 재검증 curl은 `--request`로 같은 기록에 붙이거나, `record --name RV_<ID>`(여러 개면 RV_QA03a, RV_QA03b)로 남기면 보드가 자동으로 붙인다. 같은 ID의 마지막 기록이 보드에 쓰인다.
- 재빌드·재게시 후, 수정됨인 이슈는 보드 db `issues/<ID>`의 include만 false로 바꾼다(문서 전체를 덮어쓰지 않는다).

## 7. Jira 등록
사용자가 명시적으로 등록을 요청할 때만 한다. 도구 선택·규칙 파일은 `SKILL.md` 6장을 따른다.
1. 보드 db의 `settings/defaults`와 `issues` 컬렉션을 읽는다. 보드에서 "등록 대상"(include true)이고 "버그 아님"(notBug)이 아닌 것만 대상이다. db가 없으면 사용자에게 대상 ID를 확인한다.
2. 이슈별 값이 비면 공통 값을 쓴다. 필요한 값(프로젝트 키, 상위 항목, 스프린트 이름)이 비어 있으면 묻는다.
3. 생성: 제목, 본문(보드의 bodyMd와 같은 Markdown), 우선 순위, 수정 버전, 스프린트, 담당자, 레이블, 상위 항목. 첨부는 `out/media`의 파일.
4. 만든 키를 db의 그 이슈에 적어 두고(예: `jiraKey`), 결과 표를 사용자에게 준다.

여러 미작업 항목을 스토리 하나로 묶어 달라는 요청이면: 작업 필요 탭에서 이미 다른 티켓이 있는 것과 고쳐진 것, 정책상 버그 아님을 빼고 체크리스트(ID · 제목)로 본문을 만든다. 개수를 직접 세서 적는다(상대가 말한 개수와 다를 수 있다).
