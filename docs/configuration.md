# 설정

[← README](../README.md)

<a id="configuration"></a>

## 설정 (선택)

`~/.ai-harness/config`에 아래 값을 둘 수 있습니다.

```bash
HM_ISSUE_RE="(NJ|JDA)-[0-9]+"   # 기본: [A-Z]{2,}[0-9]*-[0-9]+
HM_HARVEST_SESSION_THRESHOLD=10  # 0이면 세션 수 기준 비활성화
HM_HARVEST_CORRECTION_THRESHOLD=2
HM_HARVEST_CORRECTION_SESSION_THRESHOLD=2
HM_HARVEST_ERROR_THRESHOLD=5
HM_HARVEST_ERROR_SESSION_THRESHOLD=2
HM_HARVEST_GUARD_THRESHOLD=3
HM_HARVEST_GUARD_SESSION_THRESHOLD=2
HM_HARVEST_PERMISSION_THRESHOLD=3
HM_HARVEST_PERMISSION_SESSION_THRESHOLD=2
HM_HARVEST_MAX_BATCH_SESSIONS=50
HM_HARVEST_REMIND_HOURS=24       # 0이면 batch당 한 번만 알림
HM_HARVEST_AUTO=0                # 1이면 batch 생성 시 /harvest를 백그라운드 실행
HM_MEMBER_GUARD=1                # 저장소 밖 세션의 다른 하네스 저장소 코드 편집: 1=사용자 확인, block=차단, 0=끔
HM_DIGEST=0                      # 1이면 일일 backfill 뒤 최근 세션을 LLM으로 정리
HM_DIGEST_DAILY_MAX=20
HM_HARVEST_INSIGHT_THRESHOLD=3
HM_HARVEST_INSIGHT_SESSION_THRESHOLD=2
HM_HARVEST_AUTO_DAILY_MAX=2      # 하루 자동 실행 상한
HM_HARVEST_AUTO_SESSIONS_ONLY=0  # 1이면 세션 수만 넘은 batch도 자동 실행
HM_HARVEST_AUTO_AGENT=auto       # auto(claude 우선)|claude|codex
HM_HARVEST_AUTO_WORKSPACE=1      # 0이면 workspace AGENTS.md 자동 적용 끔
HM_SYNC_AUTO=0                   # 1이면 하네스가 플러그인보다 뒤처진 저장소에 /harness-init --sync를 백그라운드 실행(draft PR)
HM_SYNC_AUTO_DAILY_MAX=6         # 하루 자동 sync 상한
HM_SYNC_AUTO_MERGE=0             # 1이면 검증되는 자동 sync PR을 병합(저장소 설정 불필요)
HM_HARVEST_AUTO_MERGE=0          # 1이면 검증되는 자동 harvest PR을 병합(저장소 설정 불필요)
HM_ISSUE_AUTO_MERGE=0            # 1이면 이슈 감시 큐 merge 단계 PR 중 검증되는 것을 병합(수용 기준·크기·금지 경로·독립 리뷰). 다른 scope와 따로 켬
HM_AUTO_MERGE_HINT=1             # 0이면 자동 sync 병합 켜기 안내(조건을 만족한 sync PR이 30일 3건 이상일 때)를 끔
HM_AUTO_MERGE_METHOD=            # squash|merge|default. 비면 저장소 auto_merge.method, 그것도 없으면 호스트 기본
HM_AUTO_MERGE_SYNC_PARTIAL=      # 1이면 일부 적용 sync PR도 병합(저장소 sync_partial:false면 끔)
HM_AUTO_MERGE_REQUIRE_CI=        # 0이면 CI 없는 저장소도 병합(저장소 require_ci:true면 요구). 실패한 CI는 항상 막음
HM_AUTO_MERGE_WAIT_HOURS=        # CI·상태 확인 대기(기본 72, 최대 336)
HM_AUTO_MERGE_HARVEST_MAX_FILES= # harvest PR 파일 상한(기본 3, 최대 5, 저장소 값이 있으면 작은 쪽)
HM_AUTO_MERGE_HARVEST_MAX_LINES= # harvest PR 줄 상한(기본 40, 최대 100, 저장소 값이 있으면 작은 쪽)
HM_AUTO_MERGE_ISSUE_MAX_FILES=   # issue PR 파일 상한(기본 10, 최대 30, 저장소 값이 있으면 작은 쪽)
HM_AUTO_MERGE_ISSUE_MAX_LINES=   # issue PR 줄 상한(추가+삭제, 기본 300, 최대 1000, 저장소 값이 있으면 작은 쪽)
HM_HARVEST_GLOBAL_DAYS=7         # 전역 지침 분석 주기(일). 0이면 끔
HM_HARVEST_AUTO_BUDGET_USD=5     # 자동 실행 1회 비용 상한 (Claude)
HM_APPROVAL=human               # 승인 게이트: human|auto (기본 human). auto는 모든 저장소에 적용 — 신뢰하는 저장소만 아래 줄로 켜기를 권장
HM_APPROVAL_REPOS=               # 저장소별 승인 모드(<project_id>=human|auto, 쉼표 구분). 전체 설정보다 우선
HM_RUNTIME=                      # 러너 노드 세션의 기본 CLI: claude|codex. 비면 자동 선택(부른 CLI > integrations > 설치된 유일한 CLI). 고른 CLI가 없으면 러너가 멈춤
HM_RUNTIME_REPOS=                # 저장소별 런타임(<project_id>=claude|codex, 쉼표 구분, 예: "acme-api=codex"). 전체 설정보다 우선, --runtime이 가장 우선
HM_DELIVERY_LEVEL=               # 워크플로 자동화 단계 pr|merge|deploy. 비어 있으면 PR까지
HM_DELIVERY_LEVEL_REPOS=         # 저장소별 단계(<project_id>=<단계>, 쉼표 구분)
HM_TARGET_CI=wait                # 병합 뒤 병합 커밋 CI: wait(끝까지 기다림, 기본)|notify(한 번만 읽고 진행 중이면 분리 감시가 실패를 알림)
HM_TARGET_CI_REPOS=              # 저장소별 값(<project_id>=wait|notify, 쉼표 구분). 전체 설정보다 우선
HM_DESKTOP_NOTIFY=1              # 0이면 병합 커밋 CI 감시의 데스크톱 알림을 보내지 않음(progress.log ALERT·상태 alerts는 남김)
HM_AUTOFIX_AUTO=0                # 1이면 monitor 설정이 있는 저장소의 운영 에러를 자동 수정(draft PR)·해결 검증
HM_AUTOFIX_REPOS=                # 자동 수정을 허용할 project_id 목록(쉼표 구분). 비어 있으면 아무 저장소도 돌지 않음
HM_AUTOFIX_INTERVAL_MINUTES=     # 자동 수정 sweep 전용 주기(분). 비면 정기 backfill 주기에 같이 돎. 바꾸면 schedule.sh install
HM_AUTOFIX_BASH_ALLOW=           # 무인 에이전트에 더 허용할 검증 명령 패턴(세미콜론 구분, 예: "./scripts/ci.sh*")
HM_AUTOFIX_DEPLOY_WAIT_DAYS=14   # 병합 커밋이 deploy_branch에 보이기를 기다리는 상한. 넘으면 gave_up
HM_AUTOFIX_DAILY_MAX=3           # 하루 자동 수정 실행 상한. 0 = 하루 0회, 1000 이상 = 제한 없음
HM_AUTOFIX_MAX_ATTEMPTS=2        # 시그니처당 PR 상한. 넘어서 재발하면 gave_up
HM_AUTOFIX_SKIP_COOLDOWN_DAYS=7  # 코드 버그 아님·재현 불가로 넘긴 에러를 다시 볼 때까지
HM_AUTOFIX_BUDGET_USD=10         # 자동 수정 1회 비용 상한. unlimited = 상한 없음(--max-budget-usd 생략)
HM_AUTOFIX_TIMEOUT_MIN=60
HM_ISSUE_AUTO=0                  # 1이면 이슈 감시 큐: tick마다 허용 저장소의 새 이슈 중 허용 작성자·harness:auto 이슈를 무인 처리
HM_ISSUE_AUTO_REPOS=             # 이슈 감시 큐 대상 project_id 목록(쉼표 구분). 비어 있으면 아무 저장소도 돌지 않음
HM_ISSUE_ACTION_REPOS=           # 저장소별 조치 단계(<project_id>=triage|pr|merge, 쉼표 구분). 없으면 pr. merge는 HM_ISSUE_AUTO_MERGE=1일 때만 자동 병합 관문에 넣고, 꺼져 있으면 pr과 같음
HM_ISSUE_AUTO_DAILY_MAX=5        # 하루 시작 상한. 0 = 하루 0회, 1000 이상(unlimited) = 제한 없음
HM_ISSUE_AUTO_BUDGET_USD=10      # 실행당 예산(노드 로그 total_cost_usd 합계, codex는 비용 정보 없음). unlimited = 감시 안 함
HM_ISSUE_AUTO_AUTHORS=           # 허용 작성자(쉼표 구분, GitHub login·Jira accountId). 비면 harness:auto 라벨 이슈만 처리
HM_ISSUE_AUTO_TIMEOUT_MIN=120    # 실행 시간 상한(분). 넘으면 workflow-driver.sh stop --run
HM_ISSUE_VERIFY_CI_GRACE_MINUTES=10 # 자동 병합 뒤 병합 커밋에 CI 실행 기록이 없을 때 통과로 보기까지 기다리는 시간(분)
HM_ISSUE_VERIFY_WAIT_MINUTES=60  # 자동 병합 뒤 target_ci가 끝나기를 기다리는 시간(분). 넘으면 harness:failed(target_ci_timeout)
HM_SENTRY_URL=                   # 자체 호스팅 Sentry 주소(저장소 설정의 base_url은 *.sentry.io만)
HM_EVENT_RETENTION_DAYS=180      # 0이면 일반 이벤트 자동 정리 비활성화
HM_SIGNAL_EVENT_RETENTION_DAYS=365
HM_BACKFILL_INTERVAL_HOURS=6     # 정기 backfill 주기. 0이면 비활성화
HM_IDLE_MINUTES=20               # 이 시간 동안 기록에 시각 찍힌 줄이 없어야 LLM 단계 실행. 0이면 기다리지 않음
HM_IDLE_WAIT_HOURS=4             # 쉬는 시간을 기다리는 최대 시간
HM_LLM_BACKOFF_HOURS=5           # 사용량 한도 실패 뒤 LLM 단계 휴지
HM_UPDATE_CHECK_HOURS=24         # 0이면 매 SessionStart마다 확인
HM_UPDATE_RETRY_MINUTES=15       # 조회 실패 후 첫 재시도 간격. 0이면 백오프 없음
HM_UPDATE_RETRY_MAX_MINUTES=360  # 연속 실패 시 백오프 상한
HM_UPDATE_CONNECT_TIMEOUT=2      # 릴리스 조회 연결 타임아웃(초)
HM_UPDATE_MAX_TIME=5             # 릴리스 조회 전체 타임아웃(초)
HM_DB_SCAN_GUARD=0               # 1이면 DB 스캔 가드 활성화(기본 꺼짐)
HM_STALE_RESET_GUARD=1           # 0이면 stale reset 가드 끔(기본 켬)
HM_PR_DELIVERY_GUARD=1           # 0이면 PR delivery guard 끔(기본 켬, 단계 merge·deploy 저장소의 직접 gh pr create 차단)
HM_BACKGROUND_WATCHDOG=1         # 0이면 백그라운드 Bash 명령에 세션 종료 감시자를 붙이지 않음(Claude Code)
HM_HEAVY_SLOTS=                  # 무거운 명령(빌드·dev 서버·전체 테스트·e2e)의 동시 실행 상한. 비우면 끔(Claude Code)
                                 # 남은 메모리 30% 미만이면 절반, 15% 미만이면 1개. 자리가 없으면 hook이 기다렸다 실행한다
HM_HEAVY_WAIT=540                # 자리를 기다리는 최대 초(최대 580). 넘기면 실행 중인 명령 목록과 함께 거절한다
HM_HEAVY_BG_WAIT=60              # 백그라운드로 띄우는 명령이 자리를 기다리는 최대 초(감시자가 그룹을 찾는 120초 안)
HM_HEAVY_PATTERNS=               # 무거운 명령 판정 정규식(ERE). &&·;·| 등으로 나눈 각 명령의 머리(앞의 VAR=값·env·nohup·sudo·timeout 제외)에 맞춘다.
                                 # 지정하면 기본 패턴을 대신한다. 잘못된 정규식이면 아무것도 맞지 않는다
HM_HEAVY_SLOT_TTL=10800          # 끝났다는 신호가 없는 포그라운드 명령의 자리를 회수하는 초
HM_SETUP_HINT=1                  # 0이면 /setup 안내(첫 세션·카탈로그 추가)를 띄우지 않음. 관리 스킬 갱신은 계속
HM_TEAM_RULES=                   # 팀 규칙 원본(git URL 또는 로컬 경로, skills/<name>.md). 비우면 저장소 표식(team_rules)을 본다
HM_TEAM_RULES_REF=               # git 원본의 브랜치·태그·커밋(비우면 기본 브랜치)
HM_TEAM_RULES_REFRESH_HOURS=24   # git 원본을 백그라운드로 다시 받는 주기. 0이면 받지 않음(/setup team은 항상 받음)
HM_TEAM_RULES_HINT=1             # 0이면 팀 규칙 갱신·미적용 원본 안내를 띄우지 않음
HM_IMPACT_HINT=1                 # 0이면 설치 N일 뒤 /harness-impact 안내(프로젝트당 한 번)를 띄우지 않음
HM_IMPACT_HINT_DAYS=30
```

<a id="account-switch"></a>

## Claude 계정 자동 전환 (보드 > 하네스 설정 > 개인)

Orca에 Claude 계정을 여럿 등록해 쓰는 경우, 사용량에 따라 Orca의 Claude 계정을 자동으로 바꿉니다. 기본은 꺼져 있고, 계정 목록과 임계값에는 기본값이 없어 직접 채워야 켤 수 있습니다. `개인` 탭은 늘 보입니다. 지원하는 세션 호스트가 없으면 이 섹션에는 "이 기능은 지금 Orca에서만 동작합니다" 안내와 꺼진 상태만 보이고, 저장 요청은 거부됩니다(409, 설정 파일·정기 실행을 만들지 않음).

**지원 범위**: 지금은 Orca 하나입니다. 실행기·보드는 호스트 경계(`scripts/board/account_host.py`의 계정 제공자·세션 제어기 인터페이스)만 보고, Orca를 부르는 코드는 `scripts/board/account_host_orca.py`에만 있습니다. 다른 세션 호스트는 같은 모양의 구현(`account_host_<이름>.py`)을 하나 더해 등록하면 지원할 수 있고, 감지 결과로 구현을 고릅니다. `python3 scripts/board/account_switch.py detect`가 감지 결과(`{supported, host, capabilities}`)를 냅니다.

| 항목 | 뜻 |
|---|---|
| 자동 전환 | 켜면 LaunchAgent `com.ai-harness.account-switch`가 5분마다 실행기(`scripts/board/account_switch.py`)를 부릅니다. 끄면 등록을 내립니다. 보드 창을 닫아도 돕니다 |
| 기본 계정·보조 계정 | `orca account list`의 계정에서 고릅니다. 보조 계정은 위·아래 버튼으로 순서를 정합니다 |
| 전환 임계값(%) | 기본 계정 사용량이 이 값 이상이면 보조 계정으로 바꿉니다 |
| 보조 계정 사용 임계값(%) | 사용량이 이 값 미만인 보조 계정만 고릅니다. 쓰던 보조 계정이 이 값에 닿으면 다음 보조 계정으로 넘어가고, 갈 곳이 없으면 그대로 둡니다 |
| 기본 계정 복귀 임계값(%) | 보조 계정을 쓰는 동안 기본 계정 사용량이 이 값 미만이면 기본 계정으로 돌아갑니다. 전환 임계값보다 작아야 저장됩니다 |
| 최소 유지 시간(분) | 마지막 전환 뒤 이 시간 안에는 어느 방향으로도 바꾸지 않습니다. 복귀 임계값 근처에서 사용량이 오르내려도 전환이 반복되지 않습니다 |
| 작업 중이면 전환 미루기 | 턴이 도는 세션이 있으면 전환을 미룹니다. 처음 미룬 뒤 30분(고정)이 지나면 더 기다리지 않고 바꿉니다. 턴이 도는지는 아래 "바쁜 세션 판단"을 따릅니다 |
| 전환 뒤 끊긴 세션 재개 | 실행기가 바꾼 전환 한 번에, 전환 직전에 턴이 돌던(전환으로 끊긴) Orca 터미널 세션에만 세션마다 많아야 한 번 "이어서 진행해 주세요"를 보냅니다. 전환한 다음 실행부터 1시간 안에 보내고, 전환 전에 이미 쉬던 세션이나 전환 뒤 새로 연 세션에는 보내지 않습니다. 작업 중인 세션, 선택 대화상자·답을 기다리는 세션, 입력창에 쓰던 글이 있는 세션, 전환 대상이 아닌 계정으로 고정된 세션은 건너뛰고 이력에 이유를 남깁니다 |

- 사용자가 Orca 상태줄에서 손으로 계정을 바꾼 경우에는 재개를 보내지 않습니다. 현재 계정이 기본·보조 계정 어느 쪽도 아니면 실행기는 계정을 바꾸지 않습니다.
- 설정은 `~/.ai-harness/account-switch.json`(권한 600)에 둡니다. 계정은 Orca의 ID가 아니라 이메일(없으면 라벨)로 저장하고 실행할 때마다 현재 ID를 다시 찾으므로, 계정을 다시 등록해 ID가 바뀌어도 설정이 유효합니다. 찾지 못한 계정은 건너뛰고 화면과 이력에 알립니다.
- 상태와 이력은 `~/.ai-harness/account-switch/`(`state.json`·`history.jsonl`)에 둡니다. 화면은 최근 10건을 보입니다.
- **사용량**: `orca account list --json`에서 읽습니다. 지금 계정의 사용량은 `rateLimits.claude`(그 값을 읽은 계정 `usageMetadata.readingAccount.accountId`, 비어 있으면 현재 계정의 것)에서, 나머지 계정은 `rateLimits.inactiveClaudeAccounts[]`에서 읽습니다. 상태(`status`)가 `ok`일 때만 값을 믿고, 사용량은 세션(5시간)·주간 사용률 중 큰 값입니다. 둘 다 없거나 `ok`가 아니면(한도 초과·조회 실패 등) "알 수 없음"으로 보이고, 그 계정 때문에는 전환하지 않습니다(옮길 곳으로도 고르지 않습니다). 다시 로그인해야 하는 계정은 Orca가 주는 표시(`needsSignIn`)로 경고하고 전환 대상에서 뺍니다.
- **바쁜 세션 판단**: 미루기와 재개 대상은 `claude agents --json`의 `status`(`busy`면 턴이 도는 중)로 봅니다. 상속한 환경(`CLAUDE_CONFIG_DIR`)으로 한 번, 기본·보조 계정의 폴더마다 한 번씩 부르고 같은 폴더는 한 번만 부릅니다. 이 판단은 세션 호스트와 무관합니다. 명령이 없거나 모두 실패하면 보드가 보는 세션 상태로 판단합니다. 재개는 호스트 터미널에 보내야 하므로 Orca 터미널에 붙은 세션 중 보드 세션 상태가 작업 중이거나 `claude agents`의 busy 항목과 pid·세션 id가 맞는 세션만 대상입니다.
- macOS가 아니면 LaunchAgent를 등록하지 못합니다(`schedule.sh install-account-switch`가 exit 3과 cron 줄을 안내합니다).

<a id="issue-source"></a>

## 이슈 소스 (`scripts/issue-source.sh`)

이슈 기반 실행이 GitHub·Jira·사용자 명령(command) 이슈를 같은 형식으로 읽고 상태를 표시할 때 쓰는 설정입니다. 아래 순서로 처음 찾은 것 하나를 씁니다(autofix monitor 설정과 같은 우선순위).

1. 개인 로컬 파일 `~/.ai-harness/issues/<project_id>.json` — 저장소에 커밋하지 않습니다. 파일이 있는데 JSON 객체가 아니거나 `source`가 없으면 다음 단계로 넘어가지 않고 실패합니다(exit 4).
2. 기준 브랜치 `.ai-harness/harness.json`의 `issue_source`.
3. 둘 다 없으면 `origin`이 GitHub(`github.com` 또는 `GH_HOST`)일 때 그 저장소를 GitHub 소스로 씁니다. 아니면 설정 없음(exit 5)입니다.

Jira는 1이나 2에 `"source": "jira"`가 있을 때만 씁니다. 키 형식(`ABC-123`)만으로는 Jira를 부르지 않습니다. `project_id`는 manifest의 `project_id`, 없으면 저장소 이름입니다.

```json
{"source": "github", "repo": "acme/svc", "labels": ["auto"], "authors": ["alice"], "state_label_prefix": "harness:"}
{"source": "jira", "base_url": "https://acme.atlassian.net", "jql": "project = ABC AND labels = auto", "acceptance_field": "customfield_10100"}
{"source": "command", "command": "scripts/tracker.sh", "hosts": ["tracker.example.com"]}
```

| 출처 | 키 |
|---|---|
| github | `repo`(생략하면 origin), `labels`·`authors`(후보를 거르는 허용 라벨·작성자, 비우면 거르지 않음), `state_label_prefix`(기본 `harness:`) |
| jira | `base_url`(생략하면 `JIRA_BASE_URL`. manifest에 둘 때는 `*.atlassian.net`이나 `JIRA_BASE_URL`과 같은 호스트만), `jql`(후보 검색 범위, candidates에 필수), `acceptance_field`(체크리스트 커스텀 필드, 선택), `state_label_prefix`(기본 `harness-`) |
| command | `command`(저장소 루트 기준 상대 경로. `/`로 시작하거나 `..`가 들면 거부), `hosts`(이 호스트의 이슈 URL을 command로 보냄) |

- **후보(`candidates --since <ISO> [--by created|updated]`)** 는 `--by` 시각(기본 `created`)이 `--since` 이후인 이슈를 그 시각 오름차순으로 냅니다. GitHub는 검색어 `<by>:>=<since> sort:<by>-asc`로 **오름차순 앞 100건**만 받으므로, 더 있으면 부른 쪽이 커서를 그 페이지의 마지막 시각으로 옮겨 이어 읽습니다. Jira는 `ORDER BY <by> ASC`(페이지를 넘겨 끝까지)입니다. command 출처에는 `--by`를 넘기지 않습니다. 이슈 객체(`fetch`·`candidates`)에는 `created`·`updated`(UTC `YYYY-MM-DDTHH:MM:SSZ`, 없으면 빈 값)가 함께 옵니다. 작성자는 표시용 `author`와 바뀌지 않는 식별자 `author_id`(GitHub login, Jira 보고자 `accountId`, command는 출력의 `author_id`)로 함께 옵니다 — 허용 여부 판정에는 `author_id`를 씁니다.
- **상태(`set_state`)** 는 `queued`·`working`·`pr-open`·`done`·`needs-info`·`needs-decision`·`needs-review`·`failed` 8개입니다. 그 밖의 값은 exit 2입니다. 상태 라벨은 `<접두어><상태>`(GitHub `harness:working`, Jira `harness-working`) 하나만 남기고 같은 접두어의 다른 상태 라벨은 뗍니다. `queued`·`needs-info`로 바꿀 때는 제어 라벨 `<접두어>retry`도 뗍니다(재판정한 뒤 같은 이슈가 반복해 들어가거나 기준 요청 코멘트가 반복되지 않게). Jira `working`은 statusCategory가 진행 중(indeterminate)인 전환도 함께 합니다. `done`은 라벨만 붙이고 이슈를 닫지 않습니다. 이미 완료된 이슈(GitHub 닫힘, Jira 완료 category)는 `done`일 때만 상태 라벨을 `done` 하나로 맞추고(PR 병합으로 닫힌 이슈에 `needs-review`가 남지 않게), 다른 상태로는 바꾸지 않습니다. GitHub는 붙일 상태 라벨이 저장소에 없으면 붙이기 전에 그 라벨을 만듭니다(`gh label create`, 라벨을 만들 권한이 필요). 이미 있는 라벨의 색·설명은 바꾸지 않습니다. Jira 라벨은 붙일 때 생기므로 따로 만들지 않습니다.
- **Jira 자격증명**은 설정 파일에 두지 않습니다. `JIRA_BASE_URL`·`ATLASSIAN_USER`·`ATLASSIAN_API_TOKEN`을 프로세스 환경 → `~/.claude/settings.json`의 `env` → `~/.ai-harness/secrets.env`(`/setup`이 쓰는 파일) 순으로 찾습니다. GitHub는 `gh` 로그인을 씁니다.
- **command 계약**: `<command> <동작> <인자...>`를 저장소 루트에서 실행합니다. `fetch <id>`는 이슈 객체(`created`·`updated`가 있으면 UTC Z로 맞춤), `candidates --since <ISO>`·`comments <id> [--since <ISO>]`는 배열을 JSON으로 냅니다. 빠진 키는 빈 값으로 채웁니다. `set_state`·`comment`·`link_pr`은 종료 코드를 그대로 돌려줍니다. command 설정이면 URL이 아닌 ref는 모두 command로 갑니다.

저장 위치를 바꾸려면 셸 프로파일에 설정합니다.

```bash
export HARNESS_METRICS_DIR="/custom/path"  # 기본: ~/.ai-harness
```
