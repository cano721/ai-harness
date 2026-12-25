# 가드와 수집 데이터

[← README](../README.md)

<a id="db-scan-guard"></a>

## DB 스캔 가드 (opt-in)

스키마 조건 없는 information_schema 조회는 서버의 모든 스키마를 훑어 공유 DB를 멈춰 세울 수 있습니다. `HM_DB_SCAN_GUARD=1`을 [설정](configuration.md#configuration)하면 Claude Code의 Bash 실행 전에 `PreToolUse` hook(`scripts/db-scan-guard.sh`)이 이런 조회를 막습니다. 기본은 꺼져 있습니다.

- 대상: 명령 위치(맨 앞이나 `;`·`&&`·`|` 뒤, 변수 대입·`sudo`·`env` 등은 건너뜀)에 DB 클라이언트(`mysql`·`psql` 등)가 오거나, 인터프리터(`python`·`node` 등)가 드라이버(`pymysql`·`psycopg` 등)를 쓰는 파이프라인. `git commit -m`·`grep`·`echo`·heredoc 문서 작성은 대상이 아닙니다
- 차단: SELECT 범위(구문 `;`, `UNION` 분기, 괄호 안 서브쿼리 `(select …)` 하나하나)가 `VIEWS`·`ROUTINES`·`TRIGGERS`·`EVENTS`·`PARAMETERS`를 읽는데(MySQL 계열은 `TABLES`·`COLUMNS` 등 메타 테이블도 포함), 그 범위의 주석을 지운 WHERE 최상위에 스키마 조건이 없거나 `OR`가 있을 때. 서브쿼리는 가장 안쪽부터 따로 판정하므로 `in (select … from information_schema.triggers)`처럼 끌어온 테이블도 자기 조건이 있어야 합니다
- 스키마 조건: `*_schema =`(또는 `<=>`)의 우변이 문자열 리터럴, `database()`·`schema()`·`current_schema()`, 드라이버 바인드 자리표시(`%s`·`%(name)s`·`?`·`$1`·`:name`)이거나 `*_schema IN (...)`의 목록이 이런 값만 담을 때만 인정합니다. `table_schema = table_schema`처럼 컬럼이나 `IN (select …)` 서브쿼리가 우변이면 조건이 아닙니다. 리터럴 안 텍스트(`like '%table_schema = 1%'`)도 조건이 되지 않습니다
- JOIN: 한 범위에서 대상 테이블을 둘 이상 읽으면(JOIN·콤마 조인) 테이블마다 별칭(또는 테이블 이름)을 붙인 조건이 있어야 합니다 — `from information_schema.columns c join information_schema.tables t … where c.table_schema = 'app' and t.table_schema = 'app'`. 한정자 없는 `table_schema = 'app'`은 테이블이 하나인 범위에서만 인정합니다
- 끄기: 환경변수 `HM_DB_SCAN_GUARD`를 지우거나 `0`으로 줍니다. 단 config에서 `HM_DB_SCAN_GUARD=1`이면 env `=0`으로 끌 수 없습니다 — `hm_load_config`가 config 값으로 환경변수를 덮습니다. 끄려면 config 값을 지우거나 `0`으로 바꿉니다
- 한계: 명령 문자열에 보이는 쿼리만 검사합니다. 스크립트 파일, `bash -c`·`docker exec`·`ssh` 안의 명령은 보지 않습니다. 64KB(65536바이트)를 넘는 명령은 검사하지 않고 통과합니다(fail-open)

<a id="stale-reset-guard"></a>

## stale reset 가드

`git reset --soft <ref>`는 인덱스(옛 트리)를 그대로 두고 브랜치만 옮깁니다. `<ref>`가 그사이 앞서간 기준 브랜치(예: fetch한 `origin/develop`)면 다음 커밋이 그 새 커밋들을 옛 내용으로 되돌립니다. 부모가 최신이라 merge-base 기준 검사로는 보이지 않습니다(#594). Claude Code의 Bash 실행 전에 `PreToolUse` hook(`scripts/stale-reset-guard.sh`)이 이런 reset을 막습니다. 기본으로 켜져 있습니다.

- 판정: 명령 위치의 `git`(전역 옵션 `-C <dir>`·`-c k=v` 등은 건너뜀) `reset --soft <ref>`에서 `<ref>`가 커밋으로 풀리는데 HEAD의 조상이 아니면 막고 `git rebase <ref>`를 안내합니다. `;`·`&&`·`||`·`|`·`&`·줄바꿈으로 이은 명령도 하나씩 봅니다
- 허용: 자기 커밋을 합치는 `git reset --soft $(git merge-base HEAD <ref>)`·merge-base sha·`HEAD~N`, `git rebase`, `--hard`·`--mixed`, 치환(`$(...)`·백틱)이라 정적으로 풀 수 없는 ref, 없는 ref, git 저장소가 아닌 위치, `--` 뒤 경로 인자가 있는 형태. 판정할 수 없으면 통과합니다(fail-open)
- 끄기: `HM_STALE_RESET_GUARD=0`을 [설정](configuration.md#configuration)하거나 환경변수로 줍니다
- 한계: Claude Code의 플러그인 hook이라 Codex 세션은 막지 못합니다. 그래프 러너는 publish 전후와 병합 직전에 [되돌림 검사](workflows.md#merge-policy)로 같은 결과를 잡습니다

<a id="pr-delivery-guard"></a>

## PR delivery guard

개인 자동화 단계가 `merge`·`deploy`인 저장소에서 러너 밖 `gh pr create`로 연 PR은 병합 없이 끝납니다. 병합은 그래프 러너 merge 노드 하나가 맡으므로, Claude Code의 Bash 실행 전에 `PreToolUse` hook(`scripts/pr-delivery-guard.sh`)이 이런 직접 PR 생성을 막고 [review 전달](workflows.md#review-delivery)로 안내합니다. 기본으로 켜져 있습니다.

- 판정: 명령을 따옴표·주석·heredoc을 지켜 `;`·`&&`·`||`·`|`·`&`·줄바꿈 단위로 나누고(`$(…)`·`<(…)` 안은 따로 판정), 조각마다 앞쪽 변수 대입(`FOO=bar`)을 건너뛴 뒤 `gh`(또는 경로로 부른 `*/gh`)와 그 전역 옵션 다음이 `pr create`인 호출을 찾습니다. 한 명령 안의 모든 `gh pr create`를 봅니다. 저장소는 hook 입력의 `tool_input.cwd` → `cwd` → 현재 위치에서 `git rev-parse --show-toplevel`로 구합니다(명령 안의 `cd`는 따라가지 않습니다). 그 저장소에 러너(`.ai-harness/workflows/workflow-driver.sh`)와 `publish` 노드가 있는 review 그래프가 있을 때만 판정합니다 — 이어 갈 경로가 없는 저장소는 막지 않습니다
- 단계: 러너와 같은 규칙입니다. project key는 `.ai-harness/harness.json`의 `project_id` → origin URL 끝 이름(`.git` 제외) → git common dir 이름 → 루트 디렉터리 이름 순, 단계는 `HM_DELIVERY_LEVEL_REPOS`의 `<key>=<값>`(쉼표·공백 구분, 같은 키는 마지막 값) → `HM_DELIVERY_LEVEL` 순입니다. `merge`·`deploy`일 때만 stderr에 `[PR delivery guard]`로 시작하는 안내를 쓰고 exit 2로 막습니다. `pr`·미설정·잘못된 값은 통과합니다
- 안내: 변경을 커밋한 뒤 `/review`로 이어 가면 리뷰·PR·원격 CI·병합·병합 뒤 검증까지 합니다. PR만 필요하면 보드 하네스 설정에서 그 저장소 단계를 `pr`로 바꿉니다
- 통과: 러너·무인 실행이 띄운 세션(`AI_HARNESS_HEADLESS=1` 또는 `HM_INTERNAL_SESSION=1`)은 보지 않습니다 — 러너 publish 노드가 바로 이 명령을 씁니다. `gh pr view`·`gh pr list` 같은 다른 명령도 통과합니다. 예외 두 가지가 더 있습니다. (1) `.ai-harness/harness.json`의 `release_policy`가 정한 동기화 쌍, 곧 릴리스 뒤 `--base <source> --head <base>`(예: `--base develop --head main`)로 여는 PR입니다. 두 값이 모두 명시되고 정확히 같을 때만 통과하며(옵션을 여러 번 주면 마지막 값), 빠진 `base`·`source`는 `main`·`develop`으로 보고, `release_policy` 객체가 없으면 예외도 없습니다. 같은 명령에 다른 `gh pr create`가 하나라도 있으면 막습니다. (2) heredoc 본문과 따옴표 인자 안의 문자열(`echo "gh pr create"`, `cat <<EOF … EOF`)은 실행되지 않으므로 통과합니다. jq가 없거나 입력을 읽지 못하는 등 판정할 수 없으면 통과합니다(fail-open)
- 끄기: `HM_PR_DELIVERY_GUARD=0`을 [설정](configuration.md#configuration)하거나 환경변수로 줍니다
- 한계: Claude Code의 플러그인 hook이라 Codex 세션에는 적용되지 않습니다(Codex 플러그인에는 hook이 없습니다). `gh pr create` 밖의 PR 생성 수단(`hub`·API 직접 호출·Bitbucket)은 보지 않습니다. `bash <<EOF`·`bash -c "…"`처럼 본문이 다른 셸에서 실행되는 형태, heredoc 본문 안의 `$(…)`, 큰따옴표 안 백틱 치환, 64KB를 넘는 명령은 보지 않습니다

<a id="qa-close-guard"></a>

## QA close guard

러너 밖에서 에이전트가 트래커 이슈를 완료로 바꾸기 전에 [`/qa`](skills.md) 증거가 있는지 봅니다. Claude Code의 Bash 실행 전에 `PreToolUse` hook(`scripts/qa-close-guard.sh`)이 판정하고, 기본으로 켜져 있습니다. 러너 런의 같은 확인은 병합 뒤 [`qa` 단계](workflows.md#merge-policy)가 맡습니다(#1317).

- 감지: [PR delivery guard](#pr-delivery-guard)와 같은 렉서로 명령을 나눠, [이슈 소스](configuration.md#issue-source)가 아는 트래커(github·jira)의 완료 전환만 봅니다. `gh issue close <번호|URL> [--repo o/r]`(키 `o/r#N`, `--repo`가 없으면 hook 입력 cwd의 origin에서 저장소를 읽고 네트워크는 쓰지 않음), `issue-source.sh close <ref>`, Jira `/rest/api/<v>/issue/<KEY>/transitions`로 가는 POST(`-X POST` 또는 `-d`·`--data*`·`--json`)입니다. Jira는 본문의 전환 id로 GET `.../transitions`를 한 번(`--max-time 2`, 인증 `ATLASSIAN_USER`·`ATLASSIAN_API_TOKEN` — 환경변수 → `~/.ai-harness/secrets.env`, curl 설정을 stdin으로 넘겨 argv에 싣지 않음) 불러 목표 `to.statusCategory.key`가 `done`일 때만 대상으로 삼습니다. 주소가 `$JIRA_URL/rest/...`처럼 환경변수로 시작하면 hook 프로세스 환경에서 읽습니다
- 증거: `~/.ai-harness/qa/index.json`(`HARNESS_METRICS_DIR`, `qa.py board --issue-key`가 남김)에 그 키 항목이 있고 그 보드 파일이 있으면 통과합니다. 키는 Jira 대문자 `KEY-N`, GitHub 소문자 `owner/repo#N`입니다
- 사유 표식: 명령에 `HM_QA_SKIP_REASON=<사유>`(공백이 아닌 글자가 있는 값)가 있으면 통과시키고 `~/.ai-harness/qa/skips.jsonl`에 `{at, key, reason, command_kind}` 한 줄을 덧붙입니다
- 차단: 둘 다 없으면 stderr 첫 줄이 `[QA guard] `로 시작하는 안내("/qa로 검증하거나, 화면·동작 변경이 없는 이슈면 `HM_QA_SKIP_REASON="<사유>"`를 붙여 다시 시도")와 exit 2로 막습니다. 막을 때는 아무것도 쓰지 않습니다
- 통과: 열기·진행 중 전환·코멘트·`gh issue view` 같은 완료가 아닌 명령, 따옴표·heredoc 안 문자열, 무인 세션(`AI_HARNESS_HEADLESS=1`·`HM_INTERNAL_SESSION=1`), Jira 조회 실패·판정 불가, 64KB를 넘는 명령은 통과합니다(fail-open)
- 끄기: `HM_QA_CLOSE_GUARD=0`을 [설정](configuration.md#configuration)하거나 환경변수로 줍니다
- 한계: Claude Code의 플러그인 hook이라 Codex 세션에는 적용되지 않습니다. Bash 명령만 보므로 MCP·웹 UI로 하는 완료 전환과 `issue-source.sh`가 모르는 트래커(Linear 등), `gh pr merge`의 `Closes #N`으로 이슈가 닫히는 경우는 보지 않습니다

<a id="workflow-hint"></a>

## 워크플로 안내

슬래시 명령을 몰라도 "고쳐줘", "추가해줘" 같은 말로 시작한 코드 변경이 저장소 워크플로를 타게 합니다. Claude Code의 `UserPromptSubmit` hook(`scripts/workflow-hint.sh`)이 요청마다 짧은 안내를 모델에게만 붙입니다. 사용자 입력을 막거나 바꾸지 않습니다. 기본으로 켜져 있습니다.

- 하네스 저장소(현재 위치에서 위로 올라가 `.ai-harness/harness.json`이 있는 폴더): 코드를 바꾸는 요청이면 맞는 워크플로를 Skill로 먼저 부르라고 안내합니다. `.claude/commands/`에 실제로 있는 `implement-feature`·`fix-bug`만 적습니다. 질문·조사, 한두 줄 문구 수정, 이미 진행 중인 워크플로는 빼라고 함께 적습니다. 세션을 이 저장소 밖에서 시작했으면(상위 폴더에서 `cd`나 `/cd`로 들어온 경우) 명령이 로드되지 않았을 수 있으므로, 명령이 없을 때 인계 절차나 `/cd <저장소>`·새 세션으로 옮기는 방법도 알립니다
- 상위 폴더(바로 아래 폴더에 진입점이 있는 하네스 저장소가 하나라도 있음): 그 저장소의 명령이 보이지 않으므로, 그 폴더 `AGENTS.md`의 인계 절차를 따르거나 `/cd <저장소>`·새 세션으로 옮겨 시작하도록 안내합니다
- 붙이지 않음: `/`로 시작한 입력, 작업 알림처럼 `<`로 시작한 입력, 러너·무인 세션(`AI_HARNESS_HEADLESS=1`·`HM_INTERNAL_SESSION=1`), 진입점이 없는 저장소, 하네스와 무관한 폴더, 판정할 수 없는 입력
- 끄기: `HM_WORKFLOW_HINT=0`을 [설정](configuration.md#configuration)합니다. 환경변수로도 끌 수 있지만, 설정 파일에 같은 항목이 있으면 설정 파일 값이 우선합니다
- 한계: 안내일 뿐 강제가 아니라서 모델이 따르지 않을 수 있습니다. Claude Code의 플러그인 hook이라 Codex 세션에는 적용되지 않습니다. 두 단계 이상 아래에 있는 저장소는 찾지 않습니다

<a id="data-retention"></a>

## 수집 데이터와 보관

수집은 `jq` 기반이며 LLM 비용이 들지 않습니다. transcript 전문을 복사하지 않습니다.

- 수집 항목: 세션 메타(토큰·모델·턴), workflow/command 사용, 역할 위임, 하네스 문서 읽기, 편집 파일, bash 명령, MCP 도구, 이슈 키, 오류·가드·권한 거부·컨텍스트 압축 횟수
- Claude와 Codex 모두 위 항목을 관측합니다. Codex는 native function call과 desktop/runtime bridge의 custom tool call을 해석하며, bridge가 경로를 노출하지 않는 편집은 파일별 핫스팟 대신 집계에서 제외될 수 있습니다. 미지원은 0회와 구분하므로, 관측하지 못한 데이터로 삭제 근거를 만들지 않습니다.

| 데이터 | 기본 위치 | 보관 방식 |
|---|---|---|
| 압축 이벤트 | `~/.ai-harness/events/` | 일반 180일, 교정·오류·차단·권한 거부가 있으면 365일 |
| 통계 rollup | `~/.ai-harness/rollups/` | 상세 보관 기간 후 transcript 경로와 교정 문구를 제거해 전환 |
| harvest 큐·검토 이력 | `~/.ai-harness/harvest-queue/` | pending, 현재 batch, 완료 marker, `review-history.jsonl` |
| 자동 수정 상태 | `~/.ai-harness/autofix/` | 시그니처별 진행 상태(PR·배포·관찰·재발)와 판정 기록. 무인 실행 기록은 이슈 감시 상태(`~/.ai-harness/issue-auto/`)에 `<project>#monitor:<signature>` 키로 있고, 노드 세션 권한 경계(guard)의 정의는 `scripts/autofix-guard.sh`다 |
| 릴리스 판정 기록 | `~/.ai-harness/release-auto/` | `runs.jsonl`은 판정마다 시각·저장소·커밋·최신 태그·CI·판정·사유·변경별 근거·비용 한 줄(비밀값과 홈 경로를 가린 뒤, 결과가 같으면 늘지 않음), `backtest.jsonl`은 과거 릴리스 대조 결과. 모델에 넘긴 diff·PR·이슈 본문은 임시 폴더에만 두고 끝나면 지웁니다 |
| 상태 | `~/.ai-harness/health.json`, `update-check.json` | 수집 건강 상태와 릴리스 확인 캐시만 기록 |

상세 이벤트 삭제가 중단되면 원 marker를 유지해 다음 실행에서 재시도합니다. 같은 세션이 실제로 갱신되면 rollup 뒤에도 새 revision을 수집합니다. 프로젝트 ID는 `.ai-harness/harness.json`을 우선하고, 없으면 git origin/common-dir로 정규화해 worktree를 하나의 프로젝트로 묶습니다. 이미 삭제된 worktree는 Codex가 기록한 저장소 URL, 그다음 경로 규칙(`<repo>/feature-NJ-1`, `<repo>/NJ-1-설명` → `<repo>`)으로 판정하고, 한글 등 비ASCII 이름은 NFC로 맞춥니다. 규칙이 바뀌어 재추출된 세션은 이전 프로젝트 큐의 검토 상태를 그대로 가져갑니다.
