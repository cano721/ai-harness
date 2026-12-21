# Changelog

이 파일이 릴리스 노트의 단일 출처입니다. 버전을 올릴 때 여기에 항목을 먼저 쓰고, 그 절을 그대로 GitHub 릴리스 노트로 발행합니다.

플러그인과 함께 배포되므로 네트워크 없이도 `/harness-update`가 변경점을 설명할 수 있습니다.

작업 중인 변경은 PR마다 `changelog.d/<이슈>-<요약>.md` 조각으로 쌓이고, 릴리스할 때 `scripts/release-prep.sh <version>`이 조각과 `## Unreleased`에 남은 항목을 소제목별로 합쳐 버전 절로 확정합니다. 규칙은 [CONTRIBUTING.md](CONTRIBUTING.md)에 있습니다.

## Unreleased

## v0.139.0 (2026-12-21)
### 새 기능

- **기획 저장소 manifest `product.node_skills`에 스킬 이름 뒤 인자를 붙일 수 있습니다** — 다른 스킬의 한 모드로 들어가는 단계(예: 스토리 카드 → 이슈는 `issue story-sync`)를 가리킬 방법이 없어, 없는 스킬 이름이 노드 프롬프트에 들어갔습니다. (#1294)
  요약: `{"story": "issue story-sync"}`처럼 쓰면 러너가 "issue 스킬을 인자 story-sync로 쓰라"고 지시합니다. 한 단어 값은 전과 같습니다.

### 버그 수정

- **스킬 설명의 호출 문구를 앞으로 옮겨, 평소 말로도 스킬이 불립니다** — 스킬이 많으면 세션의 스킬 목록이 설명을 앞 250자쯤에서 자르는데, 22개 스킬은 "Use for/Use when" 문장이 그 뒤에 있어 모델이 보지 못했습니다. "버그 있는지 확인해 줘"에도 `qa`가 불리지 않던 원인입니다. (#1296)
  요약: 설명 문구는 그대로이고 순서만 바꿨습니다. 업데이트 뒤 새 세션부터 적용됩니다.

## v0.138.0 (2026-12-19)
### 업데이트 후 해야 할 일

- 기획 저장소 멤버가 있는 기존 workspace는 `/harness-init --sync --apply`로 manifest를 다시 기록하고, 제안되는 AGENTS.md 라우팅 규칙 diff를 확인해 수락하세요. 직접 고친 문구는 덮어쓰지 않습니다. (#1284)
- 기획 저장소 멤버가 있는 기존 workspace는 `/harness-init --sync`를 실행하세요. 제안되는 AGENTS.md 라우팅 문구·멤버 표 비고 diff를 확인하고 수락하면 됩니다. 직접 고친 문구는 덮어쓰지 않습니다. (#1288)

### 새 기능

- workspace 모드가 기획 저장소(`kind: product`) 멤버를 알아봅니다. `workspace-scan.sh`가 멤버마다 `kind`를 기록하고, 그런 멤버가 있을 때만 workspace AGENTS.md에 기획·디자인 라우팅 규칙을 넣습니다. 기획·PRD·정책·스토리·테스트케이스·프로토타입·화면 시안·디자인 시스템·페르소나 검증 요청은 그 멤버 세션(새 세션 또는 `/cd <member>`)이나 멤버 worktree 백그라운드 세션 인계로 보내고, 읽기만 하는 질문은 workspace 세션에서 답합니다. 멤버 표의 product 멤버에는 "팀 규칙·팀 전용 스킬은 그 저장소 세션에서만 로드" 비고가 붙습니다.
- `/plan-start`가 workspace 루트에서 불리면 대상 기획 저장소 멤버를 찾고, 그 멤버에 팀 규칙 문서가 있으면 두 방법을 안내하고 멈춥니다. 기획 저장소 안에서 연 세션은 그대로 동작합니다.
- `scripts/harness-manifest.sh product-root --root <폴더>`가 기획 저장소 루트를 절대 경로로 냅니다. 기획 저장소면 그 폴더, manifest 없이 규칙 문서(`.ai-harness/docs/skill-rules/*.md`)만 둔 저장소도 그 폴더를 냅니다. workspace 루트면 `kind: product` 멤버를 모두 냅니다(`kind`가 없는 옛 멤버는 멤버 자신을 보고 판정). 코드 저장소에서는 아무것도 내지 않고, 연결된 기획 저장소는 기존처럼 `product-repo`로 찾습니다.

### 동작 변경

- design-audit가 브라우저 기본 부품(색만 바꾼 `accent-color` 체크박스·라디오, 기본 화살표와 OS 목록의 `<select>`)과 상태가 바뀔 때의 움직임을 축 C에서 잽니다. 디자인 시스템이 직접 그리는 부품을 기본 모양으로 두면 위반 후보이고, 펼친 OS 목록은 캡처 대신 소스로 판정합니다. design-screen 채점 사본도 같습니다. #1233
- **`/design-screen` 독립 채점을 기본 1번으로 줄이고, 그리기 전 규칙 대조표와 채점 전 기계 검사를 더함** — 채점마다 새 에이전트가 규칙과 캡처를 다시 읽어 토큰이 많이 들었고, 위반 대부분이 미리 대조하면 막을 수 있는 것이었다. (#1272)
  요약: 다시 채점할지는 사용자에게 묻고, "통과할 때까지"라고 하면 기존처럼 최대 3번 채점합니다. 코드 시안의 캡처는 스크립트 한 번으로 찍고 폭마다 한 장으로 합쳐 읽습니다.
- 기획 스킬(`/plan-start`·`/policy-sync`·`/testcase-write`·`/decision-needed`·`/meeting-notes`·`/catalog`·`/persona-ux-check`·`/policy-lookup`·`/policy-code-check`·`/dev-request`·`/prototype-kit`·`/qa-board`·`/issue` story-sync)이 기획 저장소를 `product-root`로 찾습니다. 그래서 workspace 루트에서도 멈추지 않고 기획을 대화로 이어 갑니다. 이때 그 멤버의 `AGENTS.md`(있으면 `CLAUDE.md`)와 저장소 규칙 문서를 그 저장소에서 연 세션과 똑같이 따릅니다. 쓰기는 멤버 Git 규칙대로 멤버 worktree의 작업 브랜치에서만 하고, 멤버 본 체크아웃은 건드리지 않습니다. 기획 멤버가 여럿이면 어느 멤버로 할지 묻습니다.
- `/plan-start` 러너 모드를 workspace 루트에서 시작하면 멤버 worktree를 작업 폴더로 두고 그 멤버의 러너를 띄웁니다. 그래프 생성물이 없거나 worktree를 만들 수 없으면 대화 모드를 제안합니다. 규칙 문서가 있는 멤버에서 "멤버 세션을 열거나 `/cd` 하라"고 안내하고 멈추던 동작은 없어졌습니다.
- workspace AGENTS.md의 기획·디자인 라우팅 규칙이 바뀝니다. 기획은 workspace 세션에서 대화로 진행하고(기획 멤버 규칙 적용), 끝나면 `dev-request`로 코드 멤버에 인계합니다. 멤버 worktree 백그라운드 세션 인계는 범위가 정해진 비대화 작업에만 씁니다.

### 버그 수정

- release 런이 GitHub 러너 미배정(`not acquired by Runner`) 실패를 환경 실패로 보고 실패 job만 다시 돌린다. CI 실패로 멈춘 release 런은 같은 head의 CI가 통과한 뒤 `resume`하면 병합·태그까지 이어 간다. (#1251)
- **계정 자동 전환 뒤 이전 계정 폴더로 쉬고 있던 대화형 세션을 같은 대화(`--resume`)로 새 활성 계정에서 다시 띄웁니다** — 계정 선택은 새로 띄우는 세션에만 적용되어, 떠 있던 세션이 전환 뒤에도 이전 계정 사용량을 계속 썼습니다. (#1274)
  요약: 작업 중·입력 중인 세션은 쉬게 된 뒤 다시 띄우고, 관리 대상이 아닌 계정과 폴더에 고정된 세션은 건드리지 않습니다. 끄려면 `HM_ACCOUNT_SWITCH_RELAUNCH=0`
- 이벤트 파일이 수천 개를 넘으면 `sync-auto.sh repos`가 인자 목록 초과로 빈 목록을 내 issue-auto 큐·자동 sync가 멈추던 문제를 고쳤습니다. 효과 측정·impact·stats·origin 인덱스도 파일 수와 상관없이 동작하고, `repos`는 이벤트 탐색이 실패하면 원인을 stderr에 남깁니다. #1276
- 폴더별 계정 고정: Orca에서 계정을 직접 바꾼 직후 다시 띄운 묶음 규칙 폴더 세션이 낡은 캐시 때문에 직전 계정으로 돌던 문제를 고쳤습니다. Orca가 넣은 계정 폴더가 그 묶음의 구성원이면 그대로 씁니다. (#1280)
- **`/qa`·`/design-system-builder`가 평소 말로도 불리도록 description 트리거 보강** — "버그 있는지 확인해 줘", "토큰이랑 간격 규칙 정리해 줘" 같은 말로는 두 Skill이 불리지 않았다. (#1283)
  요약: qa는 "버그 있는지 확인해줘·이 버튼 안 눌리는지 봐줘"를, design-system-builder는 이미 있는 규칙 문서의 색·간격·타입 절 정리 요청을 알아듣습니다. 화면 그리기·채점 요청은 지금처럼 design-screen·design-audit로 갑니다.

## v0.137.0 (2026-12-17)
### 새 기능

- `/plan-start`에 러너 없이 사람과 단계별로 확인하며 기획하는 대화 모드를 추가하고, 기본 모드를 저장소 규칙으로 정할 수 있게 했습니다. `/persona-ux-check`는 캡처와 화면 설명만으로 페르소나를 나란히 돌리는 캡처 모드를 지원하고, 리포트 양식과 기록 위치를 저장소 규칙에서 받습니다. (#1229)

### 버그 수정

- bug-fix 런을 fix 도중 멈춘 뒤 resume하면, 이미 고친 변경이 있는데도 `fix changed nothing`으로 멈추던 문제를 고쳤다. 읽기 전용 노드 위반 메시지에는 그 노드가 도는 동안 달라진 파일만 나오고, 전후 지문과 그 입력을 런 폴더에 남긴다. (#1247)
- 자동 harvest가 세션 수만 넘어 건너뛴 batch가 큐에 남아, 그 뒤 들어온 교정·오류 신호까지 막던 문제를 고쳤습니다. 이제 새 신호가 기준을 넘으면 다시 판정해 자동 실행하고, 이미 멈춘 큐도 업데이트 뒤 저절로 풀립니다. (#1253)

## v0.136.0 (2026-12-17)
### 업데이트 후 해야 할 일

- 상태 표시줄 러너 요약을 켜 두었고 패널로 충분하면 `bash <플러그인>/scripts/runner-statusline.sh off`로 끄세요. 켜 둔 요약은 그대로 동작합니다. (#1242)

### 새 기능

- 기획 스킬과 `/qa`·`/issue`가 저장소 안 규칙 문서 `.ai-harness/docs/skill-rules/<스킬>.md`를 읽습니다. 폴더는 manifest `skill_rules.dir`로 바꾸고, 우선순위는 개인 블록 > 저장소 규칙 > 팀 블록 > 스킬 기본값입니다 (#1224)
- `/policy-lookup`이 규칙에 적힌 통합 브랜치에만 있는 정책 변경을 운영·릴리즈와 구분해 답합니다 (#1224)
- `harness-manifest.sh`에 `skill-rules`·`product` 명령이 생기고, `/setup team`이 `qa`·`issue` 규칙도 가져옵니다 (#1224)
- 기획 스킬 `decision-needed`·`catalog`·`meeting-notes`·`policy-code-check`·`dev-request`에 표준 라이브러리 Python 수집·검사 스크립트를 함께 둔다. 같은 입력이면 같은 결과를 내고, 저장소 규칙이 없으면 기본값으로 동작한다. (#1225)
- `/policy-sync`에 `prd` 모드가 생겨 PRD나 그 diff에서 바뀔 정책 절과 변경안(diff)을 PRD 위치와 함께 제안합니다. 확인 전에는 파일을 고치지 않습니다 (#1226)
- 미정 항목을 정책 본문 대신 지정한 문서에 모으도록 저장소 규칙으로 정할 수 있습니다. 기본은 지금처럼 본문 표기입니다 (#1226)
- `scripts/policy-doc.py`가 절 번호·목차·내부 참조를 맞추고, 문장을 다듬은 뒤 숫자·조건·고유 명칭이 달라지면 실패합니다 (#1226)
- **`/issue story-sync`가 마지막 동기화 뒤 바뀐 것만 보여 줍니다** — 카드·이미지·첨부·정책의 지문을 남겨 바뀐 것이 없으면 쓰지 않고, 트래커에서 사람이 고친 내용은 덮지 않고 알립니다. 본문 이미지와 폴더 첨부, 올리기 전 본문 검사(`story_sync.py check-body`)도 생겼습니다. (#1228)
  요약: 스토리 카드를 다시 맞출 때 바뀐 항목과 본문 차이를 먼저 보고 확인한 뒤 올립니다. GitHub 이슈의 파일은 직접 올린 뒤 주소를 넣어야 합니다.
- mod를 켠 Claude Code에서 러너 진행을 옆 패널로 봅니다. 이 프로젝트에 움직이는 런이 있으면 세션을 시작할 때 열리고 `/runs`로도 엽니다. 이슈 제목과 단계, 승인 대기·끊김을 보이고, 항목을 펼쳐 런을 쥔 세션으로 이동하거나 진행을 따라볼 수 있습니다. 자동으로 열지 않으려면 `~/.ai-harness/config`에 `HM_RUNNER_PANE=0`을 둡니다. (#1242)
- `workflow-driver.sh ps --json`이 활성 런을 화면용 JSON으로 냅니다. 러너는 지금 런을 쥔 Claude 세션을 `state.json`의 `process.session`에 남깁니다. (#1242)

### 동작 변경

- 정기 실행이 활동 기록 수집을 별도 레인으로 돌려, 수집이 길어져도 이슈 감시 큐·자동 병합·이슈 PR 동기화가 자기 주기에 돕니다. 수집이 이미 도는 중이면 그 회차의 수집만 건너뛰고, 정리·자동 harvest는 지금처럼 같은 회차의 수집이 끝난 뒤에 돕니다. 바뀌지 않은 세션은 파일마다 프로세스를 띄우지 않고 묶어서 판정합니다 (#1252)

### 버그 수정

- 폴더별 계정 고정: 고정 계정(묶음이면 구성원 전부)을 쓸 수 없을 때 다른 계정으로 조용히 실행하던 것을 막고, 이유와 해결 방법을 알린 뒤 실행하지 않습니다. 묶음 기본 계정을 쓸 수 없으면 로그인된 보조 계정을 고르고, 러너·자동 처리·자동 병합의 다른 계정 재시도도 단일 고정 규칙을 지킵니다. macOS에서 규칙 경로의 대소문자를 가리지 않습니다. (#1236)
- 자동 계정 전환 뒤 Orca가 세션을 새 터미널로 다시 띄우면 재개 문구를 보내지 못하던 문제를 고쳤습니다. 같은 세션 id로 다시 찾아 한 번 보내고, 헤드리스 러너 세션(`claude -p`)은 재개 대상에서 뺍니다. 재개 성공·건너뜀 사유 집계를 자동 전환 상태(`/settings/account-switch`의 `state.resume_summary`)에서 볼 수 있습니다. (#1237)
- 계정 전환 뒤 위임 세션 옮기기가 폴더에 고정된 계정을 벗어나거나, 이미 손으로 옮긴 세션을 또 옮기거나, 무관한 세션에 런을 잇지 않습니다. 새 세션을 띄우지 못한 런은 다음 전환에서 다시 옮기고, 저장소나 러너가 없는 런은 같은 사유를 한 번만 기록합니다. (#1238)
- 계정 자동 전환이 한도에 닿은 계정을 "사용량 모름"으로 보고 머물거나, 로그인이 만료된 보조 계정에 계속 머물던 문제를 고쳤습니다. 세션이 사용량 한도 오류로 끝나면 다음 5분 실행을 기다리지 않고 바로 전환을 판단합니다(Claude Code의 StopFailure hook이 있는 버전). 연속 전환 뒤 확인 창 감시가 사라지거나 전환 이력·상태가 유실되던 문제와, 오래된 사용량으로 무인 실행 휴지를 판정하던 문제도 고쳤습니다. (#1239)
- account-local: macOS 기본 bash(3.2)에서 셸 설정 파일에 PATH 설정을 쓰지 못해도 설치 성공으로 표시하던 문제를 고쳤습니다. 이제 오류로 끝나고 설치를 되돌립니다. (#1240)
- account-local·account-pin: 세션 여러 개가 동시에 시작할 때 claude·상태 표시줄 shim을 다시 쓰다 서로 임시 파일을 가로채던 문제를 고쳤습니다. (#1240)
- 상태 표시줄 러너 요약(`ps --line`)이 런마다 프로세스를 여러 개 띄워 느리던 것을 줄였습니다. (#1242)
- 계정 전환 기록이 꺼진 런을 방금 활동한 런처럼 보이게 하던 문제를 고쳤습니다. (#1242)

## v0.135.0 (2026-12-17)
### 업데이트 후 해야 할 일

- 이미 설치한 실행기에는 새 동작이 들어 있지 않습니다. 업데이트 뒤 `scripts/schedule.sh install`·`scripts/keep-awake.sh install`·`scripts/board/board.sh launcher install`을 설치했던 것만 다시 실행하세요(보드 설정 화면에서 다시 켜도 됩니다). #1211

### 새 기능

- 모니터링 에러 자동 수정이 같은 프로젝트에서 진행 중인 다른 시그니처의 PR을 보고, 근본 원인이 같으면 새 PR을 열지 않고 그 PR에 연결합니다. 연결된 에러는 대상이 해결되면 재발 여부로 함께 판정되며, 보드와 status에 연결 관계가 보입니다. #1206
- 이슈 감시: 결정 질문 없이 멈추거나 실패한 모니터링 소스(자동 수정 후보) 기록을 `issue-auto.sh retry <key>`나 보드 자동 수정 서랍의 [다시 실행]으로 다시 큐에 넣습니다. 다음 확인 때 최신 기준 브랜치의 새 clone에서 새 런으로 시작하며, 열린 결정 질문이 있으면 거부하고 `answer`를 안내합니다 (#1223)

### 동작 변경

- 원격 CI가 최종 관문인 런에서 Brief 검사가 `bash tests/run.sh --changed`뿐이면, 러너가 이번 변경에 든 영역 파일만 로컬에서 돌리고 `--changed`는 원격 CI에 맡긴다 — 리뷰·수정 회차마다 수십 개 영역을 다시 돌던 시간이 준다 (#1231)

### 버그 수정

- autofix 검증이 PR 상태 조회 실패에서 복구된 뒤, 열린 PR 시그니처의 `updated_at`을 sweep마다 바꾸지 않게 수정 (#1203)
- 이벤트가 prune돼 rollup만 남은 세션을 worktree가 지워진 뒤 다시 추출해도, cwd로 정했던 project를 이어 쓴다 (#1204)
- 자동 harvest가 ssh 설정 별칭(`github-work:org/repo`)·`git@` 이외 사용자(`user@host:path`)·`git://`·`git+ssh://` origin을 가진 저장소를 임시 clone으로 오판해 건너뛰던 문제를 고쳤습니다. 이제 origin이 로컬 경로·`file://`일 때만 건너뜁니다. (#1205)
- macOS 정기 실행·keep-awake·보드 런처가 설치본을 찾지 못할 때 쓰는 대체 경로가 플러그인을 업데이트한 뒤에도 옛 버전에 머물러, 옛 캐시가 지워지면 실행이 조용히 멈추던 문제를 고쳤습니다. 이제 실행할 때 찾은 최신 설치본으로 대체 경로를 다시 기록하고, 프로필 경로 대신 `~/.claude` 기준 경로를 기록합니다. #1211
- 자동 하네스 sync가 무인 작업 임시 clone을 대상으로 고르거나 사용량 한도 대기 중에 다시 시작하던 문제, 보드 sync 실패 항목 id가 실행마다 바뀌던 문제를 고쳤습니다 (#1213)
- 이슈 감시 큐: 병합 뒤 target_ci에서 실행 머신을 배정받지 못해 cancelled된 job과, 그 때문에 실패한 집계 job만 있으면 코드 실패로 보지 않습니다. 이 경우 `HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX`(기본 2)·`HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN`(기본 15분) 안에서 따로 다시 실행합니다. 상한 뒤에도 같으면, 병합 커밋을 포함한 뒤이은 기준 브랜치 CI가 통과했을 때 그 run id를 코멘트에 남기고 통과로 처리합니다. (#1218)
- 이슈 감시가 병합·검증 뒤 이슈 닫기·상태 라벨·결과 코멘트 쓰기가 일시적인 GitHub 오류로 실패하면 다시 시도하지 않아 이슈가 `pr-open` 라벨로 열린 채 남던 문제를 고쳤습니다. 실패한 쓰기는 기록에 남겨 다음 회차에 다시 시도하고(라벨은 그 시점 상태를 따르고 코멘트는 한 번만 달림), `HM_ISSUE_AUTO_WRITE_RETRY_MAX`(기본 5)번 실패하면 멈추고 `pending_write_gave_up` 이벤트를 남깁니다 (#1221)
- 이슈 감시 런이 시간 제한(`HM_ISSUE_AUTO_TIMEOUT_MIN`)으로 멈추면 사유가 `runner_exit_30`으로 기록되고 작업 clone이 지워져 이어 갈 수 없던 문제를 고쳤습니다. 이제 사유를 `timeout`으로 남기고 다음 회차가 같은 clone에서 한 번 자동으로 이어 갑니다. 다시 멈추면 `failed`로 두되 clone을 남기고 코멘트에 resume 명령을 적으며, `harness:retry`는 남은 런을 먼저 이어 갑니다 (#1230)
- 정기 실행 lock 폴더가 pid 파일 없이 남으면 이후 회차가 모두 멈추던 문제를 고쳤습니다. 5초 넘게 지난 빈 lock은 한 번의 시도 안에서도 회수합니다. (#1243)

## v0.134.0 (2026-12-15)
### 업데이트 후 해야 할 일

- 이미 `p-<숫자>-<저장소>`로 갈라진 개선 큐는 `scripts/harvest-auto.sh prune-orphans`로 목록(`merge:<저장소>`)을 확인한 뒤 `scripts/harvest-auto.sh prune-orphans --apply`로 원래 프로젝트 큐에 합칩니다. 기본 실행은 파일을 바꾸지 않습니다. (#1192)
- **진행 중이던 자동 수정 시그니처를 옮깁니다** — `autofix-auto.sh migrate`로 미리 보고 `autofix-auto.sh migrate --apply`로 옮깁니다. (#1197)
  요약: 승인 대기·PR 대기·병합 뒤 관찰 중인 시그니처를 이슈 감시 기록으로 옮깁니다. 기본은 미리보기이고 `--apply`만 상태 파일을 `state.json.bak-<UTC>`로 백업한 뒤 씁니다.

### 새 기능

- **계정 전환 뒤 'auto mode를 기본으로?' 창 막기** — 계정 자동 전환이 켜져 있으면 실행기가 `~/.claude.json`과 계정 폴더마다 `.claude.json`에 권유 창을 본 것으로 표시하는 키를 넣고, 자체 계정 등록 때도 넣습니다. 기본 권한 모드는 바꾸지 않습니다. `HM_ACCOUNT_SWITCH_AUTO_NOTICE=0`으로 끄고 `account_switch.py notice off`로 되돌립니다. (#1103)
- 이슈 감시 큐: 자동 병합 뒤 병합 커밋 CI(target_ci)가 실패하면 실패 job만 `gh run rerun --failed`로 다시 돌리고(병합 커밋당 `HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX`, 기본 1회) 통과하면 deploy·smoke 검증을 이어 갑니다. 다시 실패하면 지금처럼 `target_ci_failed`로 끝나고 코멘트에 다시 실행 횟수와 실패 job 이름을 남깁니다. #1184

### 동작 변경

- 계정 자동 전환이 켜져 있고 쓸 수 있는 다른 계정이 남아 있으면 사용량 한도 기록이 있어도 무인 실행(issue-auto·harvest·autofix)이 쉬지 않습니다. 쓸 계정이 없으면 기록된 리셋 시각까지만 쉬고, 리셋 시각을 모르면 지금처럼 `HM_LLM_BACKOFF_HOURS`만큼 쉽니다. 이슈 감시 처리 기록에 러너가 기다리던 리셋 시각(`resets_at`)이 남습니다. 계정 자동 전환을 쓰면 `HM_RUNNER_LIMIT_ACCOUNT_RETRY=1`도 같이 켜는 것을 권장합니다 (#924)
- **자동 수정 무인 실행이 이슈 감시 큐로 옮겨집니다** — 자동 수정(`HM_AUTOFIX_AUTO=1`)이 따로 headless `claude`를 띄우던 실행 기반(전용 lock·하루 상한·실행당 예산·전용 주기)이 사라지고, 모니터링 후보가 이슈 감시 큐에 `<project>#monitor:<signature>` 기록으로 들어가 프로젝트 러너(bug-fix 그래프)로 돕니다. 같은 실행 기반을 쓰므로 같은 시그니처의 PR 중복 감지·결정 대기·이어 가기·슬롯 관리가 이슈와 같습니다. 권한 경계(guard)는 같고 `scripts/autofix-guard.sh`로 옮겼습니다. 러너가 없는 저장소의 headless 실행은 더 이상 띄우지 않습니다(`needs_runner`). (#1197)
  요약: 자동 수정이 이슈 감시와 같은 큐·슬롯에서 돌고, 실행 주기·하루 상한·예산은 이슈 감시 설정을 따릅니다. `HM_AUTOFIX_DAILY_MAX`·`HM_AUTOFIX_BUDGET_USD`는 더 쓰이지 않고, `HM_AUTOFIX_INTERVAL_MINUTES`로 둔 전용 주기는 판정(verify)만 합니다.

### 버그 수정

- **workflow-driver: 비었거나 깨진 `state.json`의 런을 `--run`으로 이으면 feature로 돌며 상태를 지우던 문제를 고침** — 이제 exit 2로 거부하고, 상태 쓰기는 하나의 JSON 객체일 때만 바꿈. (#1178)
  요약: `resume`·`status`·`stop`·`abandon`·`wait`가 비었거나 객체가 아닌 `state.json`을 만나면 아무것도 바꾸지 않고 exit 2로 알립니다. 러너는 상태 파일을 빈 내용으로 덮어쓰지 않습니다.
- **auto-merge: 독립 리뷰가 사용량 한도로 막히면 한도가 풀릴 때까지 기다렸다 다시 리뷰** — 재시도 횟수를 쓰지 않고 리셋 시각 뒤에 다시 리뷰하며, 대기 상한(`HM_AUTO_MERGE_LIMIT_WAIT_DAYS`, 기본 7일)을 넘을 때만 사람에게 넘김. (#1183)
  요약: 주간 한도처럼 며칠 뒤 풀리는 한도에도 PR이 사람 리뷰로 넘어가지 않습니다. `/ai-harness:issue status`에 대기 사유와 리셋 예정 시각이 보이고, 계정 자동 전환이 켜져 있으면 다른 계정으로 바로 다시 리뷰합니다.
- **자동 harvest: 임시 clone을 건너뛰고, 사람에게 넘긴 batch가 큐를 막지 않게** — origin이 로컬 경로이거나 `.claude/jobs/` 아래인 임시 clone을 project harvest 저장소로 쓰지 않고 `temp_clone_repo` 사유로 건너뜁니다. 같은 프로젝트의 정상 저장소가 있으면 그쪽을 씁니다. 사람에게 넘긴(`left_for_user`) project batch는 `HM_HARVEST_AUTO_LEFT_RELEASE_HOURS`(기본 24)시간 뒤 큐에서 풀려 다음 세션 분석을 막지 않습니다. 이미 멈춘 큐도 업데이트 뒤 풀립니다. (#1191)
- **지워진 Orca 이슈 worktree 세션을 원래 저장소로 귀속** — 작업 경로가 지워진 `<저장소>/<숫자>-<슬러그>` 세션이 `p-1040-...` 같은 별도 프로젝트로 흩어지지 않고 부모 폴더(저장소 이름)로 귀속됩니다. 살아 있는 경로에서 harness.json·git으로 정한 프로젝트는 세션 기록에 출처를 남겨, worktree가 지워진 뒤 다시 추출해도 바뀌지 않습니다. (#1192)
  요약: 개선 큐와 지표가 이슈 worktree마다 갈라지지 않고 원래 프로젝트에 모입니다.
- autofix 검증이 PR 상태 조회에 실패하면 이유(종료 코드·HTTP 상태, 비밀값 가림)를 `verify_error`에 남기고, 같은 이유로 이어지는 실패는 실행 기록에 다시 쌓지 않고 `status`의 `verify_fail_count`·`verify_failed_since`로 보인다 (#1194)
- 러너의 원격 CI가 패키지 저장소 403 같은 인프라 실패로 떨어질 때 커밋 없는 repair 루프를 돌지 않고 실패 job만 다시 실행하고, 상한을 넘으면 실패 job·재실행 횟수를 적고 멈춘다. 같은 head에서 원격 CI 실패를 repair로 보내는 바퀴도 `limits.max_remote_ci_repairs`(기본 2)까지로 제한한다 #1198

## v0.133.0 (2026-12-14)
### 새 기능

- `resume --accept-ui [--reason "<사유>"]`로 UI 미검증(`ui_unverified`) 멈춤을 사람이 수용하고 publish → 원격 CI → (개인 단계가 merge·deploy면) 병합까지 러너가 그래프대로 이어 간다. 터미널 확인(승인 전 Bash 노드가 돌지 않은 실행이면 멈춘 뒤 대화의 "승인"도)만 받고, 수용 사실과 사유는 state·progress.log·PR 본문(`UI 미검증 항목을 사람이 수용함: <항목>·<사유>`)에 남는다. 다른 멈춤과 UI blocking finding으로 멈춘 실행은 상태를 바꾸지 않고 2로 거부한다. (#926)
- 이슈 감시 큐가 동시 실행일 때, 실행 중인 런이 바꿀 파일(승인된 Brief의 경로, 없으면 지금까지의 diff)과 이슈 본문의 경로·`area_labels` 영역이 겹치는 이슈는 시작을 미루고 겹치지 않는 다음 이슈를 띄웁니다(`skipped overlap:<run>`). 모든 후보가 겹치는 회차가 `HM_ISSUE_AUTO_OVERLAP_MAX_TICKS`(기본 3, 0이면 끔)번 이어지면 가장 오래된 이슈를 그대로 시작합니다. (#1150)
- 이슈 감시 큐의 자동 병합(조치 단계 `merge` + `HM_ISSUE_AUTO_MERGE=1`)에서 런이 PR을 연 뒤 원격 CI 실패로 멈추면, 사람에게 넘기기 전에 실패한 job만 `gh run rerun --failed`로 다시 실행하고 결과를 기다립니다. 통과하면 자동 병합 관문으로 이어 가고, 이슈당 상한(`HM_ISSUE_AUTO_CI_RERUN_MAX`, 기본 1회, 0이면 끔)에 닿았거나 다시 실행해도 실패하면 지금처럼 `needs-review`로 넘기며 사유(`ci_failed:rerun_<limit|failed|timeout|unavailable>`)와 다시 실행 횟수를 코멘트에 적습니다. 결과 대기는 `HM_ISSUE_AUTO_CI_RERUN_WAIT_MINUTES`(기본 30분)·`HM_ISSUE_AUTO_CI_RERUN_POLL_SEC`(기본 30초)로 정합니다. (#1170)

### 동작 변경

- `baseline_changed`·`ui_unverified` 멈춤 메시지와 `status`가 approval auto가 대신하지 않는 이유(`approval auto는 Brief 승인만 대신한다. 이 멈춤은 <기준점 변경 수용 / UI 미검증 수용>이라 사람이 정한다`)와 이어 갈 명령을 보인다. `docs/automation.md`에 approval auto가 대신하는/대신하지 않는 게이트 표를 더했다. (#926)
- interrogate 노드가 있는 사용자 그래프에서 `behavior_review`나 `ui_review`가 interrogate로 가는 전이(`behavior_verified_interrogate`·`ui_verified_interrogate`)가 빠졌으면, 이제 그래프 검증기(`validate-feature-graph.sh`·`validate-bug-fix-graph.sh`)가 그 그래프를 거부한다. 전이가 빠진 채로는 러너가 interrogate를 조용히 건너뛰었다. 기본 템플릿 그래프는 이미 이 전이를 갖고 있다. (#1113)
- 원격 CI 실패로 끝난 PR 런은 이제 바로 `needs-review`가 되지 않고 실패 job 재실행을 먼저 거칩니다. 원격 CI 실패가 아닌 exit 20은 예전과 같습니다. `needs-review` 이슈에 `harness:retry`를 붙여도 무시된다는 점을 `docs/automation.md`에 적었습니다. (#1170)

## v0.132.0 (2026-12-13)
### 업데이트 후 해야 할 일

- 기존 프로젝트는 `/ai-harness:harness-init --sync`로 진입점과 그래프를 받고, `maintainer`·`general.md`·AGENTS.md 제안을 검토해 반영한다. (#1019)

### 새 기능

- 폴더 이동·규칙 문서 정리·설정 제거처럼 기능도 버그도 아닌 저장소 변경을 다루는 `general` 워크플로와 `maintainer` 페르소나를 추가했다. 옛 참조가 남으면 검사가 실패하고, 새 동작이 섞인 요청은 `feature`로 돌려보낸다. (#1019)
- 자동 수정(autofix) 무인 실행이 러너 승인 대기·결정 대기로 멈추면 다음 세션 시작 때 에러 제목·대기 종류·이어 가는 명령을 한 번 알립니다 (#1037)
- issue-auto 회차가 이슈가 닫혔거나 릴리스(태그·PR 병합·develop 동기화)가 끝난 멈춘 러너 런을 `abandoned`로 닫고, 같은 이슈의 오래된 런은 `superseded by <id>` 사유로 닫는다. `workflow-driver.sh abandon`의 `--reason`은 선택이 됐다(기본 `manual`). #1124
- 이슈 감시 큐의 자동 병합 게이트가 기준 브랜치와의 내용 충돌을 만나면 PR을 만든 러너 런을 `sync_base`부터 다시 돌려(같은 브랜치, 일반 merge) 충돌을 풀고 checks·원격 CI·게이트 리뷰를 다시 거쳐 병합합니다. PR당 `HM_ISSUE_AUTO_CONFLICT_SYNC_MAX`(기본 2)회까지 시도하고, 풀지 못하면 `conflict_unresolved` 분류와 함께 needs-review로 넘깁니다. (#1151)

### 동작 변경

- **옛 릴리스 노트를 보관 파일로 나눔** — `CHANGELOG.md`에는 최근 버전 절만 남고(80KB 이하), 그보다 오래된 절은 형식 그대로 `changelog/archive.md`에 있습니다. 릴리스 때 `scripts/release-prep.sh`가 상한을 넘은 옛 절을 보관본으로 자동으로 옮기고, `scripts/changelog-section.sh`와 보드 "바뀐 것"·"릴리스 이력"은 보관본까지 읽어 지금과 같은 범위를 보여 줍니다. (#1039)
- 이슈 감시 큐가 독립 리뷰 판정 실패(no_verdict·budget), 같은 커밋의 다른 실행에서 통과한 불안정 CI job, 병합 시점 기준 브랜치 충돌(merge 방식 갱신), 리뷰가 지목한 이슈 범위 밖 변경을 상한까지 스스로 재시도하고, 그래도 안 되면 needs-review 코멘트에 원인 분류를 남깁니다. 보호 경로 변경은 지금처럼 사람 확인으로 넘깁니다. (#1096)
- **이슈 감시 큐가 연결 오류로 끝난 실행을 failed 대신 queued로 되돌려 30분 뒤 다시 시도한다(최대 3회, `HM_ISSUE_AUTO_NET_RETRY_MAX`·`HM_ISSUE_AUTO_NET_RETRY_MINUTES`)** — 이슈 어댑터 연결 실패·stale revert 확인용 fetch 실패·clone·이슈 fetch 실패 같은 일시 장애에도 이슈가 failed로 멈춰, 사람이 `harness:retry`를 붙이기 전까지 그대로 있었다. 상한에 닿으면 `network_retry_exhausted`로 failed가 된다. (#1120)
  요약: 잠깐 네트워크가 끊겨도 이슈가 자동으로 다시 처리된다. 재시도를 끄려면 `HM_ISSUE_AUTO_NET_RETRY_MAX=0`.

### 버그 수정

- base 대비 검사가 base 쪽 임시 경로 표기 차이만으로 새 오류를 잡아 repair가 반복되던 문제를 고칩니다. 러너 `base-compare` 하위 명령이 base를 별도 worktree에서 돌리고 경로를 정규화해 (코드·경로·메시지) 기준으로 새 오류만 셉니다. repair가 base에서 이미 실패하던 범위 밖 파일을 고치면 되돌리고 보고합니다. (#950)
- PR delivery guard가 릴리스 뒤 동기화 PR(`release_policy`의 source ← base, 예: `gh pr create --base develop --head main`)과, heredoc·따옴표 인자 안에 `gh pr create` 문자열만 든 명령을 막던 문제를 고쳤다. 작업 브랜치의 직접 `gh pr create`는 계속 막는다. (#1017)
- issue-auto: 결정 질문 없이 exit 10으로 끝난 런을 결정 대기(`waiting_decision`)로 기록하지 않고, 열린 결정 질문이 없는 needs-decision 기록은 `harness:retry`로 다시 큐에 넣습니다. (#1121)
- 이슈 감시가 로그인 만료(auth_expired)로 끝나면 다음 회차마다 다시 띄우지 않고 큐 전체를 "인증 대기"로 둡니다. 회차마다 `claude auth status`로 한 번 확인해 로그인이 돌아오면 이어 가고, 계정 자동 전환이 켜져 있으면 유효한 다른 계정으로 이어 갑니다. 대기에 들어갈 때 보드 카드와 세션 시작 안내로 한 번 알립니다. (#1131)
- 이슈 감시 큐: 사용량 한도·로그인 만료로 큐에 되돌린 이슈를 다시 돌릴 때 앞 런을 이어 가거나 열린 PR 브랜치에서 이어 가, 같은 이슈에 PR을 겹쳐 열지 않습니다. 이어 가지 못해 새 PR을 열면 앞 PR을 "#<새 PR>로 대체됨" 코멘트와 함께 닫고(브랜치는 남김), 한 이슈에 열린 PR이 둘 이상이면 보드에 알립니다. (#1132)
- **issue-auto 큐가 큐에 든 뒤 닫혔거나 대상에서 빠진(auto 라벨 제거) 이슈를 시작하던 문제를 고쳤습니다** — 시작 직전에 이슈를 다시 읽어 `skipped`(`issue_closed`·`label_removed`)를 남기고 큐와 `queued` 라벨에서 뺍니다. 조회가 실패하면 시작하지 않고 다음 회차에 다시 봅니다. 이슈 어댑터에 상태 라벨만 떼는 `clear_state <ref> <state>`를 더했습니다. (#1144)
  요약: 중복·철회로 닫힌 이슈가 큐에서 무인 런을 띄우지 않는다.
- 원격 CI가 403·rate limit·DNS·연결 거부·다운로드·러너 할당 같은 환경 문제로 실패하고 실패 지점이 변경 밖이면, 러너가 코드를 고치지 않고 실패 job만 다시 돌립니다. 재실행 상한을 넘으면 `environment_failure`로 멈추고 이슈 코멘트에 실패 로그 원문을 남깁니다. (#1149)
- 이슈 감시 큐가 기준 브랜치의 최신 CI가 실패한 동안 새 런을 시작하지 않고(`skipped base_ci_failed`), CI가 다시 통과하면 재개합니다. `HM_ISSUE_AUTO_BASE_CI_GATE=0`으로 끌 수 있습니다. (#1149)
- behavior_review가 증거 경로를 잘못 적으면 사람에게 넘기기 전에 빠진 경로와 실제 파일 목록을 주고 한 번 다시 묻습니다(`limits.max_behavior_evidence_retries`, 기본 1). 재시도도 틀리면 이유에 같은 접두어의 실제 파일을 적습니다. behavior_review 지시에 헬퍼가 만든 경로나 최종 이름의 파일만 증거로 적으라는 규칙을 더했습니다. (#1153)
- behavior_review 증거로 비어 있지 않은 폴더를 적으면 통과합니다(빈 폴더는 `empty directory`로 구분해 막습니다). mktemp 접미어만 붙어 남은 증거 파일(`runs-before.txt.sLDH`)은 러너가 적힌 이름으로 rename해 통과시키고, 헬퍼 기록(command·stdout·exit_code 또는 http status)이 다 있는 검사는 없는 경로 하나 때문에 사람 판단으로 멈추지 않습니다. 증거 폴더 밖·`..` 경로는 지금처럼 막습니다. (#1156)
- 러너 publish가 GitHub 일시 오류(GraphQL `Something went wrong`·5xx·rate limit·연결 끊김)를 만나면 간격을 늘려 가며 다시 시도합니다(`HM_PUBLISH_RETRIES` 기본 3, `HM_PUBLISH_RETRY_SECONDS` 기본 10초). 실패 응답 뒤 PR이 이미 생겼으면 다시 만들지 않습니다. 그래도 남으면 이슈 감시 큐가 사람 판단 대신 연결 오류 재시도(`network_retry`)로 다시 큐에 넣습니다. (#926)
- 이슈 감시 큐가 사람 판단(exit 20)으로 멈출 때 코멘트에 멈춘 이유와, 그것이 진짜 결정인지(`결정 필요`) 재시도 뒤에도 남은 기계적 확인 실패인지(`자동 확인 실패`)를 적습니다. (#1156)

## v0.131.0 (2026-12-13)
### 동작 변경

- **릴리스 런도 저장소에 원격 CI가 있으면 `final_checks`(전체 회귀)를 로컬에서 돌리지 않고 릴리스 PR의 원격 CI를 최종 관문으로 쓴다** — `checks`는 지금처럼 로컬에서 돌고, 맡긴 검사는 progress·PR 본문·`status`·완료 보고에 남는다. 원격 CI 설정이 없으면 예전처럼 로컬에서 돈다. GitHub에서 병합 커밋의 부모와 트리가 통과한 릴리스 PR CI의 병합 결과와 같으면 main CI도 기다리지 않고 비교한 SHA를 남기며, 다르거나 확인할 수 없으면 예전처럼 기다린다. (#1025)
  요약: 릴리스 런도 저장소에 원격 CI가 있으면 전체 회귀를 로컬에서 다시 돌리지 않고 릴리스 PR의 CI를 최종 관문으로 삼습니다. 병합 커밋이 그 CI가 검사한 트리와 같으면 main CI도 다시 기다리지 않습니다.

### 버그 수정

- Brief 검사 명령에 깨진 문자(U+FFFD)가 있으면 승인 전에 거부하고 원문 경로로 다시 쓰게 한다. 검사가 usage 오류·없는 파일·없는 명령처럼 명령 자체의 잘못으로 실패하면 repair 횟수를 쓰지 않고, feature는 Brief로 돌아가 명령을 고친 뒤 다시 승인을 거치며 그 밖의 워크플로는 사람에게 넘긴다. (#1020)
- 보드 서버가 포트에 묶을 때 역방향 DNS 조회(`socket.getfqdn`)를 하지 않습니다. 이름 조회가 느린 환경에서 `board open`이 기동 대기를 넘겨 "서버가 뜨지 않았습니다"로 끝나던 문제를 막습니다. (#1029)
- guard 실행에서 Brief 검사 명령의 `"${HM_TEST_JOBS:-N}"`·`"$HM_TEST_JOBS"` 참조가 허용 목록 밖으로 판정돼 `HM_APPROVAL=auto` 승인이 멈추던 문제를 고쳤다. 다른 `$` 확장·명령 치환·`;`는 계속 사람 승인을 기다린다. (#1031)
- autofix 무인 실행이 러너의 결정 대기(`waiting_decision`)를 실패로 보고 재시도하던 문제를 고친다. 이제 승인 대기와 같이 `awaiting_approval`로 두고 clone을 남겨 `resume --decide`로 이어 갈 수 있다 (#1034)
- `behavior-probe.sh start`가 준비 시간 초과로 실패하면 `app.log` 끝부분(20줄)을 stderr에 함께 내어 CI 로그만으로 원인을 볼 수 있다. GitHub macOS 러너에서 회귀 테스트의 준비 대기가 응답을 받지 못하던 문제를 고쳤다 (#1114)
- **이슈 감시 worker가 작업 clone에 실패하면 부분 디렉토리를 지우고 최대 3번까지 다시 시도하며, git 오류 원문을 worker 로그에 남긴다** — 동시 실행 중 같은 원본에서 fetch와 로컬 clone이 겹치면 worker가 바로 `clone_failed`로 끝났고, git 오류가 버려져 원인을 볼 수 없었다. (#1118)
  요약: 동시 실행에서 일시적인 clone 실패로 이슈가 실패 처리되는 일이 줄고, 실패하면 로그에서 git 오류를 확인할 수 있다.

## v0.130.0 (2026-12-12)
### 업데이트 후 해야 할 일

- `.ai-harness/harness.json`의 `release_policy`에 `--version` 없이 릴리스하려면 `bump_cmd`(`major`·`minor`·`patch`를 출력), 버전 파일 비교에는 `version_cmd`(현재 `x.y.z`를 출력), 릴리스 브랜치 검증 명령에는 `checks`·`final_checks`(명령 배열)를 넣습니다. 넣지 않으면 `--version`이 필요하고 검증 명령은 `--check`만 돕니다. (#1027)

### 새 기능

- 위험 변경용 선택형 interrogate 노드: manifest `interrogate`(off 기본·risky·always)로 켜면 review 통과 뒤 관점 2~3개의 read-only 검토자가 작업 트리 밖 사본에서 시나리오를 실행해 finding을 내고, 러너가 명령을 다시 실행해 재현된 것만 repair로 보내며 나머지는 PR 본문 "미증명 우려"로 남긴다 (#969)
- feature·bug-fix 런의 review가 UX 라이팅 규칙(`ux_writing` 또는 `.ai-harness/docs/ux-writing.md`)이 있는 화면 없는 저장소에서 diff의 사용자 문구(API 오류·검증 메시지·푸시·메일 등)를 `ux-writing-lint.py`로 점검해 결정적 위반을 blocking finding으로, 결과(또는 미채점)를 PR 본문 `## UX 라이팅 점검`에 남깁니다. 규칙 문서의 `## 검사 대상 경로` 절로 대상 파일을 좁힐 수 있습니다. (#1005)
- manifest에 `framework_traps.acknowledged: [{id, reason}]`로 의도된 구성인 프레임워크 함정을 인정 기록하면 `--sync` 계획이 그 함정을 다시 제안하지 않고 `acknowledged_traps`에 사유와 함께 보고합니다. 없는 id·빈 사유는 `harness-manifest.sh validate`가 거부합니다 (#1008)
- 그래프 러너: 저장소 manifest의 `baseline.accept_repair_scope`(기본 꺼짐)를 켜면 repair 중 resume에서 바뀐 파일이 모두 repair 범위 안이고 HEAD 이동·러너 밖 git 작업 흔적이 없을 때 기준점 변경을 자동 수용하고, `ui_review.accept_substitute`(예: `storybook`, 기본 꺼짐)를 켜면 그 종류의 대체 렌더가 차이 0일 때 `ui_unverified` 대신 publish하며 PR 본문에 "실제 앱 미검증 범위"를 적습니다. 수용 규칙은 state·progress.log·최종 보고에 남습니다. (#1010)
- 그래프 러너: `.ai-harness/harness.json`의 `merge_policy.base_rules`(`[{"from": "<셸 glob>", "base": "<브랜치>" | "same"}]`, 위에서부터 첫 일치)로 작업 브랜치를 딴 출처 브랜치별 PR 대상을 정합니다. 예: `release/*` → `same`(그 release 브랜치), `hotfix/*` → `main`. 규칙이 있으면 `start --base` → 맞는 규칙 → `merge_policy.base` → 폴백 순이고, 출처가 규칙에 없으면 `merge_policy.base`로 갑니다. state `.policy.base`에 출처(`fork_source`)와 일치한 규칙(`rule`)을 남기고, 형태 검사를 못 통과한 규칙은 쓰지 않고 `notice:`로 알립니다. `/harness-init`은 origin에 `release/*`·`hotfix/*` 브랜치가 있으면 기본 규칙을 제안합니다(사용자 확인 뒤에만 씀). (#1022)

### 동작 변경

- 그래프 러너: 작업 브랜치를 딴 기준(fork)을 추측하기 전에 git reflog의 생성 기록(`branch: Created from <브랜치>`)을 먼저 봅니다. 그래서 `develop`과 같은 커밋인 `release/1.2`에서 갓 딴 브랜치도 동점으로 버려지지 않고 `release/1.2`를 런 기준으로 잡습니다. 생성 기록이 `HEAD`·커밋 해시·origin에 없는 브랜치를 가리키면 예전처럼 추측합니다. (#1022)
- **release 런의 plan·publish를 모델 없이 러너가 한다** — 버전 확인과 PR 열기는 판단이 필요 없는데 모델 세션을 띄워 느리고 결과가 흔들렸다. (#1027)
  요약: plan은 origin 태그와 `origin/<source>` 임시 snapshot에서 `version_cmd`·`bump_cmd`·`prepare_cmd`(미리 실행)를 돌려 버전을 정하고, 이미 있는 태그·최신 태그나 버전 파일 현재 값 이하·조각 오류면 근거와 함께 사람에게 넘깁니다. publish는 릴리스 브랜치를 일반 push하고 `release_policy.base`로 PR을 열며, 열린 PR이 있으면 그것을 씁니다. 진행 로그의 전이 줄 끝에 노드 소요 `(<N>s)`가 붙고 state `history[]`에 `seconds`가 남습니다(모든 워크플로).

### 버그 수정

- implement-feature·fix-bug 진입점이 UI 문구를 쓸 때 `harness.json` `ux_writing.rules`(product_repo 정본 포함)를 따르고, 기획 저장소가 없으면 로컬 사본으로 넘어간 사실을 PR에 보고한다 (#1003)
- `harness-manifest.sh`는 `--root`를 생략하면 현재 git 저장소 루트(git 밖이면 현재 디렉터리)를 씁니다. 전에는 usage를 찍고 exit 2로 끝나 이 명령을 쓰는 Brief 검사가 수리 한도를 소모했습니다. (#1059)

## v0.129.0 (2026-12-12)
### 새 기능

- 폴더별 계정 고정 규칙이 계정 하나 대신 자동 전환 계정 묶음(`"accounts": "switch"`) 또는 계정 목록을 받습니다. 그 폴더에서는 묶음 안에서만 자동 전환을 따르고, 무인 실행(issue-auto·harvest·autofix·러너)도 같은 계정을 씁니다. 활성 계정을 묶음 밖으로 직접 바꾸면 이력과 보드·세션 시작 안내에 알립니다. (#1054)

### 동작 변경

- 이슈 감시 큐(issue-auto)와 이슈 출처 어댑터가 회차마다 띄우는 외부 프로세스(jq·date·mkdir)를 더 줄였습니다. 동작은 같습니다. (#1063)

### 버그 수정

- macOS 27의 `en_US.UTF-8` 정렬 규칙이 서로 다른 한글 문자열을 같게 비교해, 릴리스 준비가 changelog 조각을 모두 "버그 수정" 절로 모으고 러너 PR 본문에 결정 사항 같은 절이 여러 번 들어가던 문제를 고쳤습니다. 플러그인 스크립트와 러너는 문자열 비교·정렬을 바이트 순서로 합니다. (#1108)

## v0.128.0 (2026-12-11)
### 새 기능

- feature·bug-fix Brief에 화면 밖 동작 검증(`behavior_checks`) 절이 생겼습니다. HTTP 응답·CLI 출력·종료 코드·저장 값이 바뀌는 진입점마다 기능 지도 ID·진입 명령·관찰할 결과·부수효과 확인 방법을 적으면, 리뷰 뒤(화면 검증 앞) 새 읽기 노드 `behavior_review`가 `.ai-harness/docs/ui.md`의 앱 실행·Doctor로 앱을 띄우고 새 헬퍼 `scripts/behavior-probe.sh`로 진입점을 몰아 요청·응답·종료 코드·저장 값을 실행 디렉터리에 증거로 남깁니다. HTTP는 루프백 주소로만 보내고 작업 트리는 바꾸지 않으며, 몰지 못하면 done이 아니라 "behavior unverified"로 사람에게 넘깁니다. 항목이 없으면 흐름은 그대로이고, 노드가 없는 예전 그래프는 `/harness-init --sync`로 받습니다. (#974)
- `product_repo`가 있는 코드 저장소의 feature·bug-fix 런은 Brief에 근거 정책 절(파일·절 제목·읽은 브랜치/커밋, 기본 브랜치로 떨어졌는지)을 적고, 비어 있으면 승인 전에 다시 요청합니다. review는 정책 절의 값과 diff를 대조해 어긋나면 blocking으로 내고, 정책 쪽 변경이 필요하면 PR 본문에 "정책 변경 제안"으로 남깁니다. `product_repo`가 없는 저장소는 그대로입니다. (#1004)
- 계정 자동 전환 뒤 뜨는 '다른 계정 세션' 확인 창을 사용자 확인을 받아 끌 수 있습니다(`account_switch.py dialog on|off|status`, setup 8-6, 보드 하네스 설정 → 개인). 끄면 대화 기록이 지금 계정(조직이 다르면 그 조직 관리자)에게 넘어가므로 묻고 켭니다. 계정들의 조직이 모두 같으면 '권장', 섞여 있으면 경고를 보입니다. (#1046)
- 계정을 바꾸면(자동·직접) 다른 계정에 남아 있던 `--bg` 위임 세션의 러너를 `stop`으로 멈추고 현재 계정 세션으로 `resume`해 같은 노드부터 이어 갑니다. 옮긴 결과는 보드 계정 전환 이력과 런 progress.log에 남고, `HM_ACCOUNT_SWITCH_MOVE_BG=0`으로 끌 수 있습니다. (#1055)

### 동작 변경

- 러너 review·inspect·re_review가 blocking finding마다 재현 증거(명령·출력 요약 또는 file:line)를 요구하고, 증거가 빈 finding은 review를 다시 요청한다(한도 `limits.max_evidence_rewrites`, 기본 2). 이슈·요청 계약과 diff가 새로 읽는 바깥 스크립트 출력 계약을 대조하고, 증명하지 못한 우려는 `unproven_concerns`로 남긴다. (#968)
- 러너가 연 GitHub 이슈 런 PR 본문의 `Closes #N`을 본문 끝이 아니라 첫 줄에 둡니다. 모델 본문에 같은 줄이 있으면 한 번만 남깁니다. (#1023)
- issue PR 자동 병합 관문이 `.ai-harness/harness.json` 변경을 sync PR과 같은 함수로 판정합니다. `managed_files`·`harness_version` 밖 정책이 그대로이고, 바뀌거나 새로 생긴 관리 항목이 같은 PR이 바꾼 파일의 것이고, 지운 항목이 없고, 파일 모드가 100644이고, 바뀐 항목의 기록 해시가 head 파일과 같으면 통과합니다. 이제 `harness_version`만 바뀌거나 같은 PR이 만든 파일의 항목이 추가돼도 통과하고, 거부 사유는 `protected_path:.ai-harness/harness.json` 대신 `manifest_policy_changed`·`manifest_hash_changed_without_file:<경로>`·`manifest_entry_removed`·`bad_mode:<모드>:.ai-harness/harness.json`·`manifest_hash_mismatch:<경로>`로 남습니다. manifest는 PR의 분기점과 비교하므로, 기준 브랜치보다 뒤처진 PR도 내용 판정을 통과한 뒤 브랜치 갱신과 재판정을 거칩니다. (#1040)
- 이슈 감시 동시 실행 상한을 5로 올렸습니다. 동시 실행이 2 이상이면 칸마다 테스트 동시 실행 수(`HM_TEST_JOBS`)를 전체 값을 칸 수로 나눈 값으로 줄여 러너에 넘기고, 러너는 환경으로 받은 `HM_TEST_JOBS`를 사용자 설정보다 먼저 씁니다 (#1041)
- 확인 창 감시는 다음 전환이나 자동 전환·재개 설정을 끌 때까지 돕니다. 확인 창 끄기가 모든 계정 폴더에 켜져 있으면 감시를 띄우지 않습니다. (#1046)
- 이슈 감시 큐 PR이 자동 병합 관문을 통과하면 다음 정기 회차를 기다리지 않고 그 자리에서 호스트 조건(CI·충돌·사람 활동)을 확인해 병합을 시도합니다. 조건이 아직 안 맞으면 지금처럼 정기 sweep이 처리합니다. (#1061)
- 이슈 감시 큐(issue-auto)·자동 병합(auto-merge)·이슈 출처 어댑터가 한 번 돌 때 띄우는 외부 프로세스(jq·git·임시 파일 명령 등)를 줄였습니다. 동작은 같고, 프로세스 실행마다 검사하는 보안 에이전트가 있는 맥에서 부하가 줄어듭니다. 테스트별 프로세스 실행 수는 `python3 -I tests/exec-count.py <영역>`으로 잴 수 있습니다. (#1063)
- 원격 CI가 최종 관문인 그래프 러너 런은 검사 목록에 영역 이름을 적은 `tests/run.sh` 검사가 있으면 `tests/run.sh --changed`를 로컬에서 돌리지 않고 원격 CI에 맡깁니다. 공용 스크립트를 고친 런의 review 전 검사가 수십 분씩 걸리던 것이 영역 검사 시간으로 줄어듭니다. 미룬 검사는 진행 로그와 PR 본문에 따로 남습니다. (#1065)
- `HM_TARGET_CI=notify`로 병합 뒤 CI를 기다리지 않는 런은 그 CI가 실패하면 데스크톱 알림 대신 고칠 이슈를 엽니다(GitHub 이슈 소스). 이슈에는 병합 커밋·PR·실패 요약·되돌리기 안내·수용 기준이 들어가고 이슈 감시 큐의 auto 라벨과 우선 라벨이 붙어 큐가 먼저 처리합니다. 같은 병합 커밋으로는 이슈를 하나만 엽니다. 이슈를 열 수 없으면 지금처럼 데스크톱 알림을 보냅니다. (#1070)

### 버그 수정

- docs-drift: build 파일이 적용한 Gradle 플러그인(jacoco·Spring Boot·java-test-fixtures·checkstyle·pmd)의 표준 태스크(`jacocoTestReport` 등)를 문서에서 보면 더 이상 `stale_in_docs`로 올리지 않는다 (#1006)
- 하네스 sync가 서버 메일·알림·보고서 템플릿(`templates/mail/`·`templates/notification/`·`templates/report/` 등 경로나 이름에 `mail`이 든 파일)을 ui stack 후보 근거로 보지 않는다. 메일 템플릿만 있는 백엔드 저장소에 sync할 때마다 ui 후보가 잘못 제안되던 문제를 고친다. (#1007)
- 기획 저장소(`product_repo`)에 코드 작업 브랜치와 같은 이름의 브랜치가 없으면, 기본 브랜치로 가기 전에 코드 저장소 기준 브랜치(upstream·러너 런 기준·갈라져 나온 release/hotfix)의 이름으로 규칙·정책을 읽습니다. `ux-writing-lint.py`와 러너 brief.md가 읽은 브랜치를 보여 줍니다. 기준 브랜치도 없으면 지금처럼 기본 브랜치입니다. (#1009)
- autofix 무인 실행이 같은 에러로 새 러너 런을 띄우면 이전 런을 멈추고 `abandoned`(사유 `superseded by <새 run id>`)로 닫는다. 이전 런이 `ps`·보드에 남아 같은 에러로 PR이 두 개 생기던 문제를 고쳤다 (#1035)
- 무인 실행(autofix `--auto`·issue-auto)이 만든 worktree에서 Claude 노드 세션이 저장소 `.claude/settings.json`의 `permissions.allow`를 받지 못하던 문제를 고쳤습니다. 러너가 시작 커밋의 허용 목록을 한 번 읽어 Bash를 여는 노드의 `--allowedTools`에 덧붙입니다. guard 실행은 guard 허용 목록을 그대로 두고, 저장소 항목 중 도구 전체 허용(`Bash`)과 와일드카드뿐인 지정자(`Bash(*)`)는 뺍니다. (#1036)
- `hm_run_with_timeout`과 보드 `with_timeout`이 명령이 끝난 뒤 감시용 `sleep`을 고아 프로세스로 남기던 문제를 고쳤습니다. 정상 종료와 시간 초과 모두 감시 `sleep`이 함께 정리되며, 시간 초과 순서(TERM → 유예 → KILL)와 종료 코드는 그대로입니다. (#1044)
- 확인 창 감시가 1시간 뒤 멈추던 문제, 재개가 '세션을 찾지 못함'으로 넘긴 터미널을 아무도 처리하지 않던 문제, 처리 실패 때 화면이 남지 않던 문제를 고쳤습니다. 실패한 화면 끝부분은 `account-switch/owner-watch.json`(권한 600)에만 남습니다. (#1046)
- 계정 자동 전환이 임계값을 5시간 사용량으로 판정하고, 주간 사용량은 새 안전선 `weekly_max`(기본 90)로 따로 거릅니다. 주간 사용량 때문에 여유 있는 보조 계정이 빠지던 문제를 고쳤습니다. (#1047)
- 이슈 감시 큐: 재부팅 등으로 worker와 러너가 함께 끊긴 이슈를 실패로 바꾸지 않고, 같은 clone에서 그 런을 한 번 자동으로 이어 갑니다. 이미 연 PR은 needs-review·병합 관문 흐름으로 계속 추적합니다. (#1049)
- backfill-due: 정기 회차가 이슈 감시 큐(`issue-auto.sh run`·`sync`)를 먼저 돌리고, harvest·autofix sweep은 worker lock을 푼 뒤 별도 lock으로 돈다. 느린 harvest sweep이 같은 회차와 다음 회차의 이슈 처리를 막지 않는다 (#1050)
- harvest-auto: 지운 무인 작업 clone·worktree 세션을 원본 프로젝트로 귀속하고, 경로도 하네스도 없는 batch는 한 번 판정해 `orphaned`로 표시해 sweep이 다시 훑지 않는다. 쌓인 고아 batch는 `harvest-auto.sh prune-orphans [--apply]`로 옮겨 정리한다 (#1053)
- 자동 병합 관문의 독립 리뷰가 사용량 한도·로그인 만료·시간 제한·실행 실패 같은 일시 오류로 판정을 못 내면 PR을 바로 사람 리뷰(`needs-review`)로 넘기던 문제를 고쳤다. 이제 `review_pending`으로 대기열에 남기고, 다음 sweep이 한도 휴지·로그인 상태를 확인한 뒤 다시 리뷰한다(재시도 최대 3회, 넘으면 마지막 원인을 사유로 사람에게 넘긴다). 재시도 중 head가 바뀌거나 뒤처지면 새 head로 다시 판정하며, 리뷰를 통과하기 전에는 병합하지 않는다. 리뷰가 실제로 탈락시킨 PR은 지금처럼 바로 사람에게 넘긴다. (#1058)
- 근거 정책 대조(#1004)가 공백이 든 기획 저장소 경로에서도 정책을 읽고, 러너를 기준 브랜치나 detached HEAD에서 시작하면 기획 저장소 develop 대신 기본(운영) 브랜치를 읽고 그 사실을 Brief에 남깁니다. (#1060)
- 시간 제한 래퍼(`hm_run_with_timeout`, 보드 `with_timeout`)가 시간 초과 직후 종료 신호를 받는 경합에서 유예 sleep을 고아로 남기던 문제를 고쳤습니다 (#1076)

## v0.127.0 (2026-12-10)
### 새 기능

- 그래프 러너: `--request`에 같은 저장소 이슈(`#N`·이슈 URL)가 있으면 시작 시 이슈 본문을 읽어 discover·Brief에 넣고, 읽지 못하면 런을 만들기 전에 멈춥니다. Brief에 원문 근거 재진술(`restatement`)과 외부 증거(`external_evidence`) 칸이 생겨 brief.md·PR 본문에 "원문 근거 재진술"·"검증하지 못한 증거" 절로 보입니다. (#967)
- manifest `design_system.surfaces`로 한 저장소의 여러 제품 표면에 규칙·토큰 모드·메뉴·화면 폭을 따로 둡니다. `harness-manifest.sh design-system --surface <id>`·`design-surfaces`로 읽고, `/design-screen`은 요청에서 표면을 골라 그 기준만 쓰며, `/prototype-kit`은 표면과 메뉴를 manifest에서 먼저 읽습니다. `surfaces`가 없으면 지금과 같습니다. (#1033)

### 동작 변경

- 러너 검사(`tests/run.sh`)가 실패하면 실패한 영역만 한 번 다시 돌리고, 통과하면 수리 대신 "흔들림 의심"으로 결과 요약에 남긴다. 수리 노드에는 출력 꼬리 대신 실패 줄 주변 발췌와 전체 로그 경로를 넘긴다 (#981)
- 하네스 sync가 기록 해시와 다르더라도 템플릿 원본과 바이트가 같은 copy 생성물은 사람이 고친 파일이 아니라 최신으로 본다. 생성물을 고치는 PR이 `.ai-harness/harness.json`의 해시 줄을 함께 바꾸지 않아도 되어, 같은 생성물을 고친 PR끼리 그 줄에서 충돌하지 않는다. (#1030)

### 버그 수정

- 이슈 감시 큐: 러너가 이미 해결된 이슈를 변경 없이 끝내고 기준 브랜치에서 확인되는 근거를 내면 실패 대신 `needs-review`(사유 `already_resolved`)로 남기고 근거를 코멘트로 알립니다. 이슈는 자동으로 닫지 않습니다 (#850)
- Brief에 화면 시나리오가 없어 러너가 ui_review를 강제로 돌렸을 때, ui_review가 기록한 시나리오로 판정해 verified면 publish로 이어 간다. 기록이 없으면 별도 사유로 멈추고, 멈춘 사유에 기준 목록과 어긋난 시나리오·증거 파일 이름을 보인다 (#952)
- 러너 publish가 저장소에 없는 마일스톤이면(조회 실패 포함) 마일스톤 없이 PR을 열고, 같은 이름의 옛 원격 브랜치(열린 PR 없음)와 부딪치면 `-2` 같은 접미사 브랜치로 push합니다. 열린 PR이 있으면 그 번호를 사유에 적고 멈춥니다. 우회한 사실은 progress.log와 종료 메시지·이슈 결과 코멘트에 남습니다. (#997)
  요약: 없는 마일스톤이나 겹치는 옛 브랜치 이름 때문에 PR 직전에 런이 멈추지 않습니다.

## v0.126.0 (2026-12-10)
### 업데이트 후 해야 할 일

- `/ai-harness:harness-sync`를 돌려 "보호 파일 후속 조치" 표의 reviewer "경계 밖 영향" 제안 행을 확인하고, 승인하면 반영합니다. 같은 계약을 쓰는 다른 저장소가 있으면 `.ai-harness/harness.json`에 `related_repos`를 추가합니다 (#970)
- 업데이트 뒤 `/ai-harness:harness-init --sync`를 실행하면 `ui-review` 계약과 그래프 러너의 화면 검증 지침이 바뀝니다. 이미 UI 검토 계약을 쓰는 프로젝트는 `.ai-harness/docs/ui.md`에 `## 앱 실행`·`## Doctor`·`## 시드 핸들` 절을, `.ai-harness/docs/features/`에 기능 지도를 실측으로 채웁니다 — 두 파일 모두 사람이 소유하는 보호 파일이라 sync가 만들지 않습니다 (#973)

### 새 기능

- `/metrics` 리포트에 `## 러너 런` 절을 더한다 — 기간 안 러너 런의 워크플로별 런 수와 종료 상태(done / user_decision / 진행 중 / 기타) 비율, repair 횟수 중앙값, 첫 remote_ci 통과율, review 첫 라운드 blocking 비율 (#870)
- **하네스 효과 리포트에 대조군 보조 지표가 보입니다** — `impact.sh compare --control` 결과로 `render`하면 리포트 "상세" 절 아래에 하네스가 없는 다른 프로젝트와 같은 기간을 모델별로 나란히 놓은 보조 표(세션 시간·이슈 작업 시간·세션당 교정과 차이)가 붙습니다. 대조군 세션이 기준보다 적으면 표 대신 경고 한 줄만 보이고, `--control` 없이 만든 결과는 지금 리포트와 같습니다. (#872)
- `/harness-init`이 만드는 reviewer 페르소나에 "경계 밖 영향" 절이 기본으로 들어갑니다. 리뷰어는 변경이 diff 밖에서도 안전한 근거와 그 도달 단계(1 주장 ~ 5 실행 중인 앱 재현)를 적고, 2 미만이면 `unproven`으로 표시합니다. 요청·응답 계약(JSON 키·원시 타입 기본값·새 필수 검증)·DB 컬럼·메시지 큐 페이로드·다른 저장소·feature flag·`.ai-harness/docs` 진술을 보고, 문제없는 대상은 `Cleared` 목록으로 따로 남깁니다. diff 심볼이 나오는 `.ai-harness/docs` 문단이 새 동작과 어긋나면 docs-updater Mode A로 넘깁니다 (#970)
- manifest에 선택 필드 `related_repos: [{name, path, contract_paths}]`를 둘 수 있습니다(코드·기획 저장소 공통). `harness-manifest.sh validate`가 형식을 검사하고, 새 하위 명령 `harness-manifest.sh related-repos --root .`가 저장소 경로(`product-repo`와 같은 해석, 링크된 worktree 포함)와 계약 경로를 냅니다. 리뷰어는 그 저장소의 계약 파일을 `git -C <path> show <ref>:<file>`로 읽기만 합니다. 경로가 이 PC에 없으면 경고 한 줄만 내고 진행합니다 (#970)
- `/harvest`가 대상 저장소 git 이력(최근 12개월의 revert와 "되돌린다·복원·누락·fix" 류 수정 커밋)을 증거로 읽습니다. 같은 파일·같은 불변식을 고친 커밋이 두 번 이상이면 반복 실수로 보고, 파일 내용으로 판정 가능한 불변식(버전 정합, 필수 키, 금지 조합 등)은 문장 규칙보다 검사(스크립트·lint·테스트)로 만들어 빌드·CI에 연결하는 안을 먼저 냅니다. 검사 개선안 PR 본문에는 `## 검사 증명`(과거 실수 커밋에서 실패한 출력·HEAD에서 통과한 출력·최근 커밋 재실행 오탐 수)이 있어야 하고 빠지거나 오탐이 있으면 `harvest-reviewer`가 `revise`를 냅니다. 대상 저장소 `AGENTS.md`의 `## 규칙 → 강제 수단` 표를 유지하고 검사가 생기면 같은 내용의 문장 규칙을 줄입니다. 검사 개선안은 자동 병합되지 않고 사람이 승인하며, 무인 `--auto` 실행은 근거 커밋과 검사 초안만 보고하고, 그것 때문에 batch를 남기지 않습니다(같은 git 근거가 매 회차 무인 harvest를 멈추지 않게) (#971)
- UI 검토 계약을 만드는 프로젝트에 기능 지도 `.ai-harness/docs/features/`(형식·기능 목록을 담은 `README.md`와 기능별 파일)가 생깁니다. 하위 기능마다 화면·HTTP·CLI 진입점, 진입점별 명령과 관찰할 결과, 함정을 적고, 파일마다 `검증 상태: 증명됨 <커밋> <날짜>` 또는 `검증 상태: 미증명` 줄을 둡니다. `/harness-init`은 실제로 끝까지 몰아 본 기능만 증명됨으로 표시합니다. `.ai-harness/docs/ui.md`에는 `## 앱 실행`(단독 기동·준비 판정·종료)·`## Doctor`(읽기 전용 안전 점검)·`## 시드 핸들` 절이 생깁니다 (#973)
- 그래프 러너의 `--issue` 런이 merge 노드로 병합하고 병합 뒤 검증까지 통과하면, 결과 코멘트 뒤 이슈를 `done`으로 바꾸고 닫습니다. `develop`처럼 기본이 아닌 브랜치로 병합해 `Closes #N`이 동작하지 않아도 이슈가 열린 채 남지 않습니다. 이미 닫힌 이슈는 그대로 두고, 닫기를 지원하지 않는 출처(Jira·command)는 `done` 라벨만 남기며, 닫기 실패는 진행 로그에 한 줄만 남기고 런 결과는 바꾸지 않습니다. (#998)

### 동작 변경

- review 그래프는 검토 대상 브랜치가 문서에 추가한 검사 명령을 실행하지 않는다. scope가 검사 명령마다 출처 문서를 내고, 러너는 검토 기준 쪽의 같은 문서에 그대로 있던 명령과 `--check`로 받은 명령만 실행한다. 나머지는 승인 모드와 상관없이 수리 동의 화면과 최종 보고에 "검토 대상 브랜치가 추가한 검사 명령(실행 안 함)"으로 남고, 실행 목록이 비면 그 사실도 보고에 남는다. 필요한 명령은 `--check`로 직접 준다 (#895)
- 생성되는 test-engineer·fe-implementer 지침이 Red 증거로 실패 diff(Expected/Received) 인용을 요구하고, 예측하지 않은 실패(undefined·import 오류·타임아웃·요소 못 찾음)는 Red로 인정하지 않습니다. Red 없이 쓴 컴포넌트·페이지·characterization 테스트는 동작 깨기 편집 1회로 실패를 확인합니다. `frontend-testing`에 두 편집 점검(결정 5, 커버리지는 결정 6으로 이동)을 더했고, 값의 `toBeTruthy` 단언·클래스 조회·라이브러리 인자 단언을 금지합니다. reviewer·fe-architect가 이를 finding으로 냅니다 (#972)
- 화면 검증(`ui_review`)이 기능 지도에 적힌 진입점을 전부 몰고, 하나라도 빠지면 `unverified`로 판정합니다. 성공 표시 대신 저장 값·반대편 화면 재조회와 외부 접속 누출 없음을 관찰로 확인하고, 첫 조작 전과 실패 뒤 Doctor를 돌리며, 실패한 시도의 로그를 정리 전에 증거 폴더로 복사합니다 (#973)
- 자동 병합(issue PR): 생성물 사본과 그 `.ai-harness/harness.json`의 `managed_files` 해시(`content_sha256`·`template_version`)만 함께 고친 PR은 더 이상 `protected_path:.ai-harness/harness.json`으로 막지 않습니다. 기록 해시가 head 파일과 다르면 `manifest_hash_mismatch:<경로>`로 사람에게 넘기고, 파일은 그대로 두고 해시만 바꾼 항목은 `manifest_hash_changed_without_file:<경로>`로 넘기며, 항목 추가·삭제나 `managed_files` 밖 키(`merge_policy`·`git_policy`·`edit_guard`·`harness_version` 등) 변경, 깨진 JSON은 지금처럼 막습니다. (#983)

### 버그 수정

- feature 러너: deliver 세션이 끝난 직후 받은 revise를 수락(exit 0)하고도 버리고 옛 Brief로 publish하던 문제를 고쳤습니다. 수락한 요청은 Brief로 돌아가고, 반영할 수 없으면 revise가 exit 2와 'not applied'로 알립니다. review에 들어설 때 반영되지 않은 요청이 남아 있으면 리뷰·publish 없이 멈추고 그 피드백을 남깁니다. (#966)
- keep-awake: 러너가 없어도 무인 자동화(issue-auto·harvest-auto 등)가 켜져 있고 정기 실행이 등록돼 있으면 덮개를 닫아도 잠들지 않습니다. `keep-awake status`에 자동화 유지 여부 `scheduled`가 붙습니다. (#1012)
  요약: 덮개를 닫아도 무인 자동화가 멈추지 않습니다.

## v0.125.0 (2026-12-10)
### 새 기능

- 보드: Windows(Claude Code의 Git Bash)에서 `board.sh open`으로 보드를 브라우저에 띄우고 세션 보기·내 일정·설정 화면을 씁니다. python은 `python3`→`python`→`py -3` 순으로 찾고(Store 스텁 제외) 권한 훅도 같은 실행 파일을 씁니다. 상주 세션·터미널 보내기는 Windows에서 아직 지원하지 않는다고 안내합니다. (#618)
- 이슈 감시 큐가 `HM_ISSUE_AUTO_CONCURRENCY`(기본 1, 1~4)만큼 이슈를 동시에 처리합니다. `issue-auto.sh configure --concurrency N`이나 보드 설정 '이슈 감시' 묶음의 '동시 실행'에서 바꾸고, `status`가 사용 중인 칸 수(`runner_slots_busy`)를 보입니다. 하루 상한은 모든 칸을 합쳐 세고, 같은 이슈는 두 칸에서 동시에 시작하지 않습니다. 2 이상이면 이 컴퓨터의 부하가 늘고 사용량 한도에 더 빨리 닿으며 같은 저장소 PR끼리 충돌할 수 있습니다. 기본값 1의 동작과 기록은 그대로입니다 (#901)
- `workflow-driver.sh start --base <branch>`로 PR 대상 브랜치를 직접 정할 수 있습니다. (#957)

### 동작 변경

- 그래프 러너를 멈추고(`stop`)·기다리고(`wait`)·잇고(`resume`)·진행을 살피는(`ps`·`watch --once`·`status`) 안내가 워크플로 진입점마다 반복되지 않고 새 관리 파일 `.ai-harness/workflows/runner-control.md` 한 곳에 모였습니다. 각 워크플로 진입점과 생성 워크플로 문서는 이 파일을 가리키고, 패턴 kill 금지 같은 규칙 내용은 그대로입니다. 노드 프롬프트의 테스트 규칙과 Brief의 검증 명령 분할 설명도 겹친 문장을 한 번만 싣습니다 (#962)
- 업데이트 뒤 `/ai-harness:harness-init --sync`를 실행하면 `.ai-harness/workflows/runner-control.md`가 배치되고 진입점 문구가 바뀝니다 (#962)
- 그래프 러너: 노드가 끝난 뒤 그 노드 프로세스 그룹에 남은 프로세스(앱 서버 등)를 감지해 progress.log와 상태 `.leftover_processes`에 남기고, 기록한 그 그룹만 정리합니다. 노드 프롬프트는 작업 순서 대신 결과 조건을 줍니다 — 앱 서버 규칙은 "노드가 끝날 때 띄운 서버 그룹이 남지 않는다"와 `nohup`·`setsid` 금지만 남기고, 화면 작업의 deliver는 Brief 디자인 절의 `design.reuse` 재사용·`design.new`만 생성을 결과로 받으며 feature 리뷰가 diff를 두 목록과 대조해 어긋나면 blocking finding을 냅니다. 화면 다듬기 진단·리뷰는 보는 순서 없이 결함 목록(빈 띠·가로 넘침·잘림)을 찾습니다. harness-init이 만드는 `implement-feature.md`는 slice 크기를 정하지 않고 검증 케이스별 결과와 TDD일 때 Red 실패 증거를, `fix-bug.md`·`investigate.md`는 조사 순서 대신 재현 환경 기록을 요구합니다. (#963)

### 버그 수정

- 그래프 러너 publish가 PR 대상을 `origin/HEAD` 대신 작업 브랜치를 딴 기준 브랜치(develop·release·hotfix)로 정합니다. 작업 브랜치를 딴 기준은 `merge_policy.base`보다 앞서고, 어느 브랜치에서 땄는지 가릴 수 없으면(커밋 없는 새 브랜치 등) 다음 순위로 넘기며 시작 때 기준 브랜치로 따라잡지 않습니다. 운영 브랜치(main·master)가 기준인데 작업 브랜치가 다른 브랜치에서 갈라졌으면 push 전에 멈춥니다. 완료 보고와 상태에 호스트가 답한 PR의 실제 대상 브랜치를 싣고, 의도와 다르면 사람에게 넘깁니다. (#957)
- 자동 harvest가 반복 실패로 포기한 batch가 그 프로젝트의 자동 harvest를 영구히 막던 문제를 고쳤다. 포기한 batch는 실패 횟수·시각과 함께 검토 이력에 `gave_up`으로 남고 큐에서 풀리며, 그 뒤 쌓인 세션은 다음 판정에서 새 batch로 다시 시도된다. 이미 멈춰 있던 큐도 업데이트 뒤 다음 판정에서 풀린다. (#964)
- 보드: Windows에서 보드 서버가 `bash`를 WSL 런처(`System32\bash.exe`)로 불러 세션 목록이 비고 `/status.json`이 빈 응답으로 끊기던 문제를 고쳤습니다. 이제 PATH의 Git Bash `bash.exe`를 씁니다. (#979)
- 계정 자동 전환 뒤 '다른 계정 세션' 확인 창을 처리할 때, 복사를 고르면 이어서 뜨는 두 번째 확인 창(`Continue`/`Go Back`)에서 `Continue`를 골라 넘깁니다. 이 창에 멈춘 세션을 성공으로 기록하던 문제와, 이미 멈춘 터미널을 감시가 찾지 못하던 문제를 고쳤습니다. (#980)

## v0.124.0 (2026-12-09)
### 새 기능

- harness-init이 처음 생성할 때 Spring 설정에서 ChainedTransactionManager가 기본 트랜잭션 매니저로 등록된 함정을 감지하면 `code-conventions.md`에 "트랜잭션" 절을, reviewer 페르소나에 Critical 항목을 넣습니다. 기존 프로젝트는 `--sync` 계획의 `framework_trap` 제안으로 보여 주고, 승인 뒤에만 반영합니다(사람이 고친 절은 다시 제안하지 않습니다) (#886)
- review 수리 동의를 기다리는 실행을 `workflow-driver.sh decline [--run <id>]`로 수리하지 않고 끝낼 수 있다. 그때까지의 finding과 사유를 남기고 user_decision으로 끝난다. 수리 동의 안내에 사용법이 나온다. (#896)
- 이슈 감시 큐가 실행 하나를 마치면 정기 실행을 기다리지 않고 같은 worker가 다음 큐 이슈를 바로 시작합니다. 하루 상한·사용량 한도 휴지·로그인 만료·빈 큐면 잇지 않고 다음 정기 실행이 이어받습니다 (#900)

### 동작 변경

- 화면 검토 노드가 없는 옛 review 그래프에서 화면 파일이 바뀌면 "화면 검토를 하지 않았다"는 review용 문구로 끝난다. (#896)
- review에서 검증 실패로 다시 수리할 때 동의한 finding과 그에 연결된 검사 실패만 고치고, 동의 범위 밖 실패는 보고만 한다. (#896)
- UX 라이팅 린터의 로컬 복사본 드리프트 경고가 `문체` 절에서는 린터가 읽는 `종결 어미:` 줄만 비교합니다 — 저장소별 예외 줄(예외 경로 등)만 다르면 더 이상 경고하지 않고, `말투`·`원칙`·`용어집`·`금지 표현` 절은 전과 같이 절 전체를 비교합니다 (#907)
- release 런은 prepare 때 자른 develop 시점을 릴리스하고, 그 뒤 develop이 움직여도 따라잡기·검사 재실행 없이 끝까지 간다. 보고와 PR 본문에 릴리스 시점 커밋과 빠진 커밋 수가 남는다. 릴리스 뒤 develop이 main으로 ff되지 않으면 main→develop merge commit PR 명령을 안내한다 (#925)

### 버그 수정

- **UX 라이팅 린터가 앞말에 붙은 금지 표현을 찾는다** — `되어졌어요`, `하시겠어요`, `해드릴게요`처럼 어미로 시작하는 금지 표현은 앞 경계 조건 때문에 "저장되어졌어요", "삭제하시겠어요?"에서 잡히지 않았다. 어미·보조 용언으로 시작하는 항목(되어·하시·해드·해주 등)만 앞 경계 없이 찾고, 명사 항목은 용어집·금지 표현·금지어 절 모두 낱말 단위로만 잡는다("슈퍼유저"는 잡지 않는다). (#941)
  요약: "저장되어졌어요"처럼 앞말에 붙은 금지 표현이 이제 잡히고, 화살표 대안이 있으면 "저장됐어요"로 고친 안을 낸다.
- **링크된 git worktree에서도 기획 저장소(`product_repo`)를 찾습니다** — worktree(`<작업 폴더>/worktrees/X-1/acme-web`)에서는 상대 `product_repo.path`(`../acme-product`)가 메인 체크아웃 옆 기획 저장소를 가리키지 못해, 저장소가 있는데도 "없다"는 경고가 나고 UX 라이팅 린터가 정본 대신 로컬 사본으로 판정했습니다. 이제 저장소 루트 기준으로 못 찾으면 메인 worktree 루트 기준으로 한 번 더 찾고, 그렇게 찾았을 때만 `harness-manifest.sh product-repo`의 `path` 줄이 그 절대 경로입니다. `product-repo`·`design-system`·`ux-writing`과 `ux-writing-lint.py`가 같은 해석을 씁니다. (#955)
  요약: worktree에서 작업해도 메인 체크아웃 옆 기획 저장소를 정본으로 읽고, 잘못된 경고가 사라집니다. 메인 체크아웃의 동작은 그대로입니다.

## v0.123.0 (2026-12-09)
### 새 기능

- 보드 하네스 안내에 '운영 팁'이 생겼습니다 — 자동으로 올라온 sync·harvest PR 처리 기준, 이슈 감시 큐(`harness:auto`·`harness:skip`·`harness:retry`, `/harness D1 A`) 사용법, 러너·가드에 막혔을 때 대처를 짧게 보이고 자세한 docs 절로 잇습니다 (#893)

### 버그 수정

- 계정 자동 전환: Orca에서 직접 계정을 바꾼 뒤에도, 다음 실행(5분 안)부터 1시간 동안 쉬던 세션의 '다른 계정 세션' 확인 창을 같은 조직이면 복사 후 계속으로 넘깁니다 (#947)

## v0.122.0 (2026-12-08)
### 새 기능

- handsfree 에서 호출어만 불렀을 때 효과음 대신 말로 대답하게 할 수 있다. `~/.ai-harness/handsfree/config.json` 의 `wake_reply` 에 문장 목록(예: `["네, 말씀하세요", "듣고 있어요"]`)을 적으면 그중 하나를 읽고 다음 말을 기다린다. 비우면 지금처럼 효과음만 낸다 (#931)
- 계정 자동 전환의 "전환 뒤 끊긴 세션 재개"를 켜 두면, 자동 전환 뒤 1시간 동안 쉬던 세션에 뜬 Claude Code의 "다른 계정 세션" 확인 창도 처리한다. 5초마다 `orca terminal list` 한 번으로 창을 찾고, 두 계정의 조직이 같을 때만 그 터미널을 다시 읽어 커서를 확인한 뒤 복사 후 계속을 고른다(문구는 다시 보내지 않음). 조직이 다르거나 모르면 키를 보내지 않고 이력에 이유를 한 번 남긴다. 다음 전환이 오거나 재개를 끄거나 1시간이 지나면 감시가 끝난다. 끄려면 보드 하네스 설정 > 개인의 "전환 뒤 끊긴 세션 재개"를 끈다 (#934)

### 버그 수정

- **UX 라이팅 린터가 조사로 시작하는 금지 표현을 찾는다** — `에 대한`, `를 통해`, `뿐만 아니라`처럼 앞말에 붙어 나오는 금지 표현을 앞 경계 조건 때문에 한 번도 잡지 못했다. `--text`를 여러 번 주면 마지막 값만 보던 것도 모두 검사하게 했다. (#935)
  요약: "결과에 대한 안내"처럼 조사로 붙은 금지 표현이 이제 린터에 잡힌다. 여러 문구는 `--text`를 반복해 넣을 수 있다.

## v0.121.0 (2026-12-08)
### 새 기능

- **더 이어 가지 않는 실행을 `abandon`으로 끝낼 수 있습니다** — `workflow-driver.sh abandon [--run <id>] --reason "<사유>"`가 에이전트를 부르지 않고 실행을 `abandoned`로 표시하고 사유와 시각을 이력에 남깁니다. 실행 폴더와 이력은 그대로 남고, `status`·`ps`·보드는 그 실행을 끝난 것으로 보이며 `resume`·`approve`·`revise`는 거부합니다. 실행 중인 러너는 먼저 `stop`으로 멈춰야 하고, worktree를 이미 지운 실행도 `--run <id>`로 가리킬 수 있습니다. (#431)
- handsfree 읽어 주기를 macOS `say` 대신 다른 명령으로 낼 수 있다. `~/.ai-harness/handsfree/config.json` 의 `tts_command` 에 `say` 와 같은 인자(`-v <목소리> -r <속도> <글>`)를 받는 실행 파일 경로를 적으면 그 명령으로 읽고, 읽는 중 판단과 "조용" 멈춤도 그 명령에 닿는다. 로컬 신경망 TTS 로 바꿀 때 쓴다. 비우면 지금처럼 `say` 다 (#928)

### 버그 수정

- **여러 줄 검사 명령을 줄마다 나눠 돌리지 않는다** — 그래프 러너가 `--check`·review·polish처럼 형식 검사를 거치지 않고 들어온 여러 줄 검사 명령(`if …; then … fi` 등)을 줄마다 따로 `bash -c`로 돌려 문법 오류(exit 2)로 실패하고 repair로 가던 것을 고쳐, 항목 하나를 통째로 한 번 실행하고 결과에 원래 명령 전체를 남깁니다. Brief·release plan의 여러 줄 항목은 지금처럼 승인 전에 거부합니다. (#549)

## 이전 버전

더 오래된 버전 절은 [changelog/archive.md](changelog/archive.md)에 있습니다.
