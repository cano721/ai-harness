# 설정

[← README](../README.md)

<a id="configuration"></a>

## 설정 (선택)

설정 변수의 `HM_` 접두어는 플러그인의 첫 이름 `harness-metrics`에서 왔고, 지금은 `~/.ai-harness/config`의 설정 변수 전체에 씁니다. `~/.ai-harness/config`(`HM_*`)에는 사람마다 다른 실행 정책(승인 모드·자동화 단계·켜기/끄기·예산 등)을 두고, 팀과 저장소가 함께 지킬 사실(라벨 어휘·기준 브랜치·검사 명령 등)은 저장소 manifest `.ai-harness/harness.json`에 둡니다. 예를 들어 이슈 라벨 어휘는 개인 `HM_*` 설정이 아니라 [`issue_source` 라벨 설정](#issue-source)에 둡니다.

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
HM_WORKFLOW_HINT=1               # 0이면 코드 변경 요청을 워크플로로 시작하라는 안내(모델에게만 보임)를 끔
HM_DIGEST=0                      # 1이면 일일 backfill 뒤 최근 세션을 LLM으로 정리
HM_DIGEST_DAILY_MAX=20
HM_DIGEST_BASELINE_MAX=50        # digest.sh baseline(설치 전 일괄 정리) 한 번에 정리할 세션 상한. 일일 상한과 별도
HM_HARVEST_INSIGHT_THRESHOLD=3
HM_HARVEST_INSIGHT_SESSION_THRESHOLD=2
HM_HARVEST_AUTO_DAILY_MAX=2      # 하루 자동 실행 상한
HM_HARVEST_AUTO_SESSIONS_ONLY=0  # 1이면 세션 수만 넘은 batch도 자동 실행
HM_HARVEST_AUTO_AGENT=auto       # auto(claude 우선)|claude|codex
HM_HARVEST_AUTO_WORKSPACE=1      # 0이면 workspace AGENTS.md 자동 적용 끔
HM_SYNC_AUTO=0                   # 1이면 하네스가 플러그인보다 뒤처진 저장소에 /harness-init --sync를 백그라운드 실행(draft PR)
HM_SYNC_AUTO_DAILY_MAX=6         # 하루 자동 sync 상한
HM_SYNC_FETCH_TTL_MINUTES=60     # 자동 sync가 뒤처진 저장소를 찾을 때 저장소별 git fetch 간격(분)
HM_SYNC_AUTO_MERGE=0             # 1이면 검증되는 자동 sync PR을 병합(저장소 설정 불필요)
HM_HARVEST_AUTO_MERGE=0          # 1이면 검증되는 자동 harvest PR을 병합(저장소 설정 불필요)
HM_ISSUE_AUTO_MERGE=0            # 1이면 이슈 감시 큐 merge 단계 PR 중 검증되는 것을 병합(수용 기준·크기·금지 경로·독립 리뷰). 다른 scope와 따로 켬
HM_AUTO_MERGE_HINT=1             # 0이면 자동 sync 병합 켜기 안내(조건을 만족한 sync PR이 30일 3건 이상일 때)를 끔
HM_AUTO_MERGE_METHOD=            # squash|merge|default. 비면 저장소 auto_merge.method, 그것도 없으면 호스트 기본
HM_AUTO_MERGE_SYNC_PARTIAL=      # 1이면 일부 적용 sync PR도 병합(저장소 sync_partial:false면 끔)
HM_AUTO_MERGE_REQUIRE_CI=        # 0이면 CI 없는 저장소도 병합(저장소 require_ci:true면 요구). 요구하면 CI 없는 PR은 15분 뒤 no_ci로 사람에게. 실패한 CI는 항상 막음
HM_AUTO_MERGE_WAIT_HOURS=        # CI·상태 확인 대기(기본 72, 최대 336)
HM_AUTO_MERGE_LIMIT_WAIT_DAYS=   # 독립 리뷰가 사용량 한도로 막혔을 때 기다리는 최대 일수(기본 7, 1 이상의 정수)
HM_AUTO_MERGE_HARVEST_MAX_FILES= # harvest PR 파일 상한(기본 없음, 저장소 값이 있으면 작은 쪽)
HM_AUTO_MERGE_HARVEST_MAX_LINES= # harvest PR 줄 상한(추가+삭제, 기본 없음, 저장소 값이 있으면 작은 쪽)
HM_AUTO_MERGE_ISSUE_MAX_FILES=   # issue PR 파일 상한(기본 없음, 저장소 값이 있으면 작은 쪽)
HM_AUTO_MERGE_ISSUE_MAX_LINES=   # issue PR 줄 상한(추가+삭제, 기본 없음, 저장소 값이 있으면 작은 쪽)
HM_AUTO_MERGE_REVIEW_BUDGET_USD= # 독립 리뷰 1회 비용 상한(USD). 비면 상한 없음(기본), 숫자면 그 값
HM_AUTO_MERGE_REVIEW_TIMEOUT_SEC= # 독립 리뷰 시간 제한(초). 비면 600 + diff 100줄당 30
HM_HARVEST_GLOBAL_DAYS=7         # 전역 지침 분석 주기(일). 0이면 끔
HM_HARVEST_AUTO_BUDGET_USD=5     # 자동 harvest·sync 1회 비용 상한 (Claude). unlimited면 상한 없음
HM_APPROVAL=human               # 승인 게이트: human|auto (기본 human). auto는 모든 저장소에 적용 — 신뢰하는 저장소만 아래 줄로 켜기를 권장
HM_APPROVAL_REPOS=               # 저장소별 승인 모드(<project_id>=human|auto, 쉼표 구분). 전체 설정보다 우선
HM_RUNTIME=                      # 러너 노드 세션의 기본 CLI: claude|codex. 비면 자동 선택(부른 CLI > integrations > 설치된 유일한 CLI). 고른 CLI가 없으면 러너가 멈춤
HM_RUNTIME_REPOS=                # 저장소별 런타임(<project_id>=claude|codex, 쉼표 구분, 예: "acme-api=codex"). 전체 설정보다 우선, --runtime이 가장 우선
HM_REVIEW_MODEL_CLAUDE=          # 러너 리뷰 노드(feature·bug-fix·general의 review, review 그래프의 inspect·re_review)만 쓸 claude 모델(--model, 예: opus). 비면 기본 모델
HM_REVIEW_EFFORT_CLAUDE=         # 같은 리뷰 노드의 claude effort(--effort, 예: high). 비면 기본값
HM_REVIEW_MODEL_CODEX=           # 같은 리뷰 노드의 codex 모델(-m, 예: gpt-5.6). 비면 기본 모델
HM_REVIEW_EFFORT_CODEX=          # 같은 리뷰 노드의 codex effort(-c model_reasoning_effort=, 예: high). 비면 기본값. 네 값 모두 영문·숫자·._- 등 허용 문자가 아니면 경고하고 무시
HM_DELIVERY_LEVEL=               # 워크플로 자동화 단계 pr|merge|deploy. 비어 있으면 PR까지
HM_DELIVERY_LEVEL_REPOS=         # 저장소별 단계(<project_id>=<단계>, 쉼표 구분)
HM_TARGET_CI=wait                # 병합 뒤 병합 커밋 CI: wait(끝까지 기다림, 기본)|notify(한 번만 읽고 진행 중이면 분리 감시가 실패를 알림)
HM_TARGET_CI_REPOS=              # 저장소별 값(<project_id>=wait|notify, 쉼표 구분). 전체 설정보다 우선
HM_DESKTOP_NOTIFY=1              # 0이면 병합 커밋 CI 감시의 데스크톱 알림을 보내지 않음(progress.log ALERT·상태 alerts는 남김)
HM_FOLLOWUP_ISSUES=off           # 러너가 done에서 남긴 후속 후보(리뷰가 막지 않은 항목 중 동작·데이터·호환성 영향)를 이슈로도 만들지: off(기본)|on(런마다 이슈 하나, GitHub만, 감시 큐 라벨 없음)
HM_FOLLOWUP_ISSUES_REPOS=        # 저장소별 값(<project_id>=off|on, 쉼표 구분). 전체 설정보다 우선
HM_RUNNER_LIMIT_RESUME=1         # 러너 claude 노드가 사용량 한도로 끝나면 리셋 시각까지 기다렸다 같은 노드부터 다시 돎. 0이면 기다리지 않고 incomplete(메시지에 리셋 시각)
HM_RUNNER_LIMIT_FALLBACK_MINUTES=60  # 한도 이벤트·문구에 리셋 시각이 없을 때 기다릴 분
HM_RUNNER_LIMIT_MAX_WAIT_HOURS=192   # 리셋이 이보다 멀면(기본 8일) 기다리지 않고 incomplete
HM_RUNNER_LIMIT_MAX_RETRIES=3    # 한 노드 세션이 한도로 다시 기다리는 횟수 상한. 넘으면 incomplete
HM_RUNNER_LIMIT_ACCOUNT_RETRY=0  # 1이면 한도에 걸린 노드만 계정 자동 전환(account-switch.json)의 다른 계정 폴더로 곧바로 다시 돎. 계정 선택은 바꾸지 않음
HM_ACCOUNT_SWITCH_MOVE_BG=1      # 계정 자동 전환이 자동·직접 전환을 감지하면 다른 계정에 남은 --bg 위임 세션의 러너를 stop → 현재 계정 세션으로 resume. 0이면 끔
HM_ACCOUNT_SWITCH_RELAUNCH=1     # 계정 자동 전환 뒤 실행마다 옛 관리 계정 폴더로 쉬는 대화형 세션을 같은 대화(--resume)로 새 계정 폴더에서 다시 띄움(Orca). 0이면 끔
HM_ACCOUNT_SWITCH_AUTO_NOTICE=1  # 계정 자동 전환 실행기·자체 계정 등록이 .claude.json에 'auto mode를 기본으로?' 권유 창을 본 것으로 표시하는 키를 넣음(#1103). 0이면 끔
HM_RUNNER_LIMIT_MARGIN_SECONDS=120   # 리셋 뒤 여유(초). 테스트용 이음매
HM_RUNNER_LIMIT_POLL_SECONDS=30  # 대기를 나눠 자는 간격(초). 테스트용 이음매
HM_AUTOFIX_AUTO=0                # 1이면 monitor 설정이 있는 저장소의 운영 에러를 이슈 감시 큐로 넘겨 고치고(PR) 해결 검증. 이슈 감시(HM_ISSUE_AUTO)가 꺼져 있어도 이 저장소의 monitor 행만 돎
HM_AUTOFIX_REPOS=                # 자동 수정을 허용할 project_id 목록(쉼표 구분). 비어 있으면 아무 저장소도 돌지 않음
HM_AUTOFIX_REVIEWERS_REPOS=      # 자동 수정 PR의 리뷰어. "<project_id>=<id>|<id>,<project_id>=<id>"(저장소는 쉼표, 리뷰어는 |). GitHub는 login·org/team, Bitbucket은 {uuid}·account ID. 저장소 항목이 없으면 기준 브랜치 harness.json의 autofix.reviewers, 항목이 비어 있으면(<project_id>=) 지정 안 함
HM_AUTOFIX_REVIEW_STALE_DAYS=3   # 리뷰 없는 자동 수정 PR을 지연으로 알리는 기준(일). 0이면 알리지 않음
HM_AUTOFIX_BASH_ALLOW=           # 무인 에이전트에 더 허용할 검증 명령 패턴(세미콜론 구분, 예: "./scripts/ci.sh*")
HM_AUTOFIX_DEPLOY_WAIT_DAYS=14   # 병합 커밋이 deploy_branch에 보이기를 기다리는 상한. 넘으면 gave_up
HM_AUTOFIX_MAX_ATTEMPTS=2        # 시그니처당 PR 상한. 넘어서 재발하면 gave_up
HM_AUTOFIX_SKIP_COOLDOWN_DAYS=7  # 코드 버그 아님·재현 불가로 넘긴 에러를 다시 볼 때까지
HM_AUTOFIX_TIMEOUT_MIN=60        # 시작 기록만 남고 멈춘 시도를 다시 후보로 보는 기준(분의 2배). 실행 시간 제한은 이슈 감시 설정을 따름
# 예전 HM_AUTOFIX_DAILY_MAX·HM_AUTOFIX_BUDGET_USD는 더 읽지 않습니다 — 실행 주기·상한·예산은 이슈 감시 설정(HM_ISSUE_AUTO_*)을 따릅니다.
# 예전 HM_AUTOFIX_INTERVAL_MINUTES는 이미 둔 sweep 전용 주기(schedule.sh install-autofix)에만 쓰이고, 그 sweep은 이제 판정(verify)만 합니다
HM_ISSUE_AUTO=0                  # 1이면 이슈 감시 큐: tick마다 허용 저장소의 새 이슈 중 허용 작성자·harness:auto 이슈를 무인 처리
HM_ISSUE_AUTO_REPOS=             # 이슈 감시 큐 대상 project_id 목록(쉼표 구분). 비어 있으면 아무 저장소도 돌지 않음
HM_ISSUE_ACTION_REPOS=           # 저장소별 조치 단계(<project_id>=triage|pr|merge, 쉼표 구분). 없으면 pr. merge는 HM_ISSUE_AUTO_MERGE=1일 때만 자동 병합 관문에 넣고, 꺼져 있으면 pr과 같음
HM_ISSUE_AUTO_DAILY_MAX=5        # 하루 시작 상한. 0 = 하루 0회, 1000 이상(unlimited) = 제한 없음
HM_ISSUE_AUTO_CONCURRENCY=1      # 동시에 처리할 이슈 수(1~5, 틀리면 1). 칸마다 issue-auto/running(.<n>).lock. 하루 상한은 칸 합계. 2 이상은 로컬 CPU·메모리·clone 디스크 부하, 사용량 한도에 더 빨리 닿음, 같은 저장소 PR끼리 충돌·base sync 증가
HM_ISSUE_AUTO_BUDGET_USD=10      # 실행당 예산(노드 로그 total_cost_usd 합계, codex는 비용 정보 없음). unlimited = 감시 안 함
HM_ISSUE_AUTO_AUTHORS=           # 허용 작성자(쉼표 구분, GitHub login·Jira accountId). 비면 harness:auto 라벨 이슈만 처리
HM_ISSUE_AUTO_TIMEOUT_MIN=120    # 실행 시간 상한(분). 넘으면 workflow-driver.sh stop --run 후 같은 clone에서 한 번 자동 resume, 또 넘으면 failed(clone 보존, harness:retry로 이어 감)
HM_ISSUE_AUTO_NET_RETRY_MAX=3    # 연결 오류(어댑터 연결 실패·stale revert 확인 fetch 실패·publish GitHub 일시 오류·clone·이슈 fetch 실패)로 끝난 실행을 queued로 되돌리는 최대 횟수. 넘으면 failed(network_retry_exhausted). 0 = 재시도 안 함
HM_ISSUE_AUTO_NET_RETRY_MINUTES=30 # 연결 오류 재시도까지 기다리는 시간(분)
HM_ISSUE_AUTO_OVERLAP_MAX_TICKS=3 # 실행 중 런과 바꿀 파일이 겹치는 이슈는 시작을 미룬다. 모든 후보가 겹친 회차가 이만큼 이어지면 가장 오래된 이슈를 그대로 시작. 0 = 겹침 미루기 끔
HM_ISSUE_AUTO_BASE_CI_GATE=1     # 기준 브랜치 최신 CI(gh run list --branch <base>의 최신 headSha)가 실패면 그 저장소의 새 런을 시작하지 않음(skipped base_ci_failed). 실패가 실행기 미배정뿐이면 막지 않고 실패 job만 다시 돌림. 0 = 끔. 진행 중 런·결정 답·병합 게이트는 그대로
HM_ISSUE_AUTO_CONFLICT_SYNC_MAX=2 # 자동 병합 관문이 기준 브랜치 내용 충돌로 탈락시킨 PR을 러너 sync-base로 풀어 보는 PR당 최대 횟수. 넘거나 풀지 못하면 needs-review(conflict_unresolved). 0 = 시도 안 함
HM_ISSUE_AUTO_CI_RERUN_MAX=1      # 관문이 켜진 merge 단계에서 PR을 연 런이 원격 CI 실패(exit 20)로 끝나면 실패 job을 gh run rerun --failed로 다시 돌리는 이슈당 누적 최대 횟수. 통과하면 관문으로, 넘거나 다시 실패하면 needs-review(ci_failed:rerun_<사유>). 0 = 시도 안 함
HM_ISSUE_AUTO_CI_RERUN_WAIT_MINUTES=30 # 실패 job 재실행 결과를 기다리는 시간(분). 넘으면 needs-review(ci_failed:rerun_timeout). 실행기 미배정 재실행은 마지막 재실행 시각부터 재고 넘으면 ci_env_unassigned:rerun_timeout
HM_ISSUE_AUTO_CI_RERUN_POLL_SEC=30 # 실패 job 재실행 결과를 다시 조회하는 간격(초)
HM_ISSUE_AUTO_CI_ENV_RERUN_MAX=2  # CI 실패가 실행기 미배정(runner를 못 받은 cancelled job과 그 때문에 실패한 집계 job)뿐일 때 코드 실패 상한과 따로 다시 돌리는 최대 횟수. 자동 병합 대기열·관문 전은 PR head당, 기준 브랜치는 head 커밋당. PR은 넘으면 needs-review(ci_env_unassigned:rerun_limit), 기준 브랜치는 넘어도 새 런을 막지 않음. 0 = 다시 돌리지 않음
HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=15 # 위 재실행 사이 최소 간격(분). 첫 재실행은 바로 하고, 회차 단위로 기다린다(회차·worker를 막지 않음)
HM_ISSUE_VERIFY_CI_GRACE_MINUTES=10 # 자동 병합 뒤 병합 커밋에 CI 실행 기록이 없을 때 통과로 보기까지 기다리는 시간(분)
HM_ISSUE_VERIFY_WAIT_MINUTES=60  # 자동 병합 뒤 target_ci가 끝나기를 기다리는 시간(분). 넘으면 harness:failed(target_ci_timeout). 실패 job을 다시 돌린 뒤 넘겼으면 병합 커밋을 포함한 뒤이은 기준 브랜치 CI 통과를 먼저 찾는다
HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX=1 # 자동 병합 뒤 target_ci가 실패하면 병합 커밋 CI 실패 job을 gh run rerun --failed로 다시 돌리는 병합 커밋당 최대 횟수. 결과는 다음 회차가 HM_ISSUE_VERIFY_WAIT_MINUTES 안에서 본다. 다시 실패하면 harness:failed(target_ci_failed). 0 = 시도 안 함
HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX=2 # 병합 커밋 CI 실패가 runner 미배정 cancelled job(+그 때문에 실패한 집계 job)뿐일 때(환경 미배정) 코드 실패 상한과 따로 다시 돌리는 병합 커밋당 최대 횟수. 그 뒤에도 같으면 병합 커밋을 포함한 기준 브랜치 CI 통과로 대체한다
HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN=15 # 환경 미배정 다시 실행 사이 최소 간격(분). 회차 단위로 기다린다(회차를 막지 않음)
HM_RELEASE_AUTO=0                # 1이면 정기 실행이 고른 저장소의 미릴리스 변경을 판정해 기록(보류·사람 확인·릴리스 가능). 판정과 기록만 하고 릴리스는 시작하지 않음. LLM 비용 발생(정기 실행은 저장소마다 기본 24시간에 한 번까지)
HM_RELEASE_AUTO_REPOS=           # 릴리스 판정 대상(<project_id>=judge, 쉼표 구분). 비어 있으면 아무 저장소도 돌지 않음. release는 아직 judge로 다루고, 모르는 값은 건너뜀. 태그 방식(release_policy.flow=tag) 저장소만
HM_RELEASE_AUTO_INTERVAL_HOURS=24  # 정기 판정이 저장소마다 모델을 다시 부르기까지 두는 시간. 그동안 새 커밋은 보류(검토 대기)로 남음. 0이면 제한 없음. 직접 부른 judge에는 적용하지 않음
HM_SENTRY_URL=                   # 자체 호스팅 Sentry 주소(저장소 설정의 base_url은 *.sentry.io만)
HM_EVENT_RETENTION_DAYS=180      # 0이면 일반 이벤트 자동 정리 비활성화
HM_SIGNAL_EVENT_RETENTION_DAYS=365
HM_AUTO_INTERVAL_MINUTES=10      # 정기 실행(수집·정리·자동 harvest·자동 수정·이슈 감시) 주기(분). 0이면 비활성화. 예전 HM_BACKFILL_INTERVAL_HOURS는 이 값이 없을 때만 읽음
HM_COLLECT_INTERVAL_MINUTES=60   # 세션 수집(backfill, transcript 전체 스캔) 주기(분). 정기 실행 주기보다 짧으면 그 주기로
HM_IDLE_MINUTES=0                # 0이면 사용자 활동과 상관없이 LLM 단계 실행. 값을 두면 그 시간 동안 기록에 시각 찍힌 줄이 없을 때만 실행
HM_IDLE_WAIT_HOURS=4             # HM_IDLE_MINUTES를 뒀을 때 쉬는 시간을 기다리는 최대 시간
HM_LLM_BACKOFF_HOURS=5           # 사용량 한도 실패 뒤 LLM 단계 휴지(기록에 리셋 시각이 있으면 그 시각까지. 계정 자동 전환이 켜져 있고 쓸 계정이 있으면 쉬지 않음)
HM_UPDATE_CHECK_HOURS=24         # 0이면 매 SessionStart마다 확인
HM_UPDATE_RETRY_MINUTES=15       # 조회 실패 후 첫 재시도 간격. 0이면 백오프 없음
HM_UPDATE_RETRY_MAX_MINUTES=360  # 연속 실패 시 백오프 상한
HM_UPDATE_CONNECT_TIMEOUT=2      # 릴리스 조회 연결 타임아웃(초)
HM_UPDATE_MAX_TIME=5             # 릴리스 조회 전체 타임아웃(초)
HM_DB_SCAN_GUARD=0               # 1이면 DB 스캔 가드 활성화(기본 꺼짐)
HM_STALE_RESET_GUARD=1           # 0이면 stale reset 가드 끔(기본 켬)
HM_PR_DELIVERY_GUARD=1           # 0이면 PR delivery guard 끔(기본 켬, 단계 merge·deploy 저장소의 직접 gh pr create 차단)
HM_QA_CLOSE_GUARD=1              # 0이면 QA close guard 끔(기본 켬, /qa 증거 — ~/.ai-harness/qa/index.json — 없는 이슈 완료 전환 차단).
                                 # 증거 없이 닫을 때는 명령 앞에 HM_QA_SKIP_REASON="<사유>"를 붙인다(qa/skips.jsonl에 기록)
HM_TEST_ACCOUNTS_FILE=           # /test-accounts 계정 파일의 절대 경로. 비우면 현재 폴더에서 위로 .ai-harness/test-accounts/accounts.json을 찾음(--file이 먼저)
HM_TEST_ACCOUNTS_BROWSER_CMD=    # /test-accounts login이 쓸 브라우저 명령. 비우면 ego lite. 비밀번호가 든 JSON을 표준입력으로 받으므로 믿는 명령만 둔다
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
# HM_RUNNER_PANE=0               # 세션 시작에 러너 옆 패널을 자동으로 열지 않음(/runs로는 열림). 기본은 이 프로젝트에 움직이는 런이 있으면 엶
# HM_STATUSLINE_ACCOUNT=0        # 러너 요약 상태 표시줄(runner-statusline.sh on)에 지금 세션의 Claude 계정 이메일 칸을 붙이지 않음. 기본 1(붙임)
```

<a id="keep-awake"></a>

## 덮어도 계속 돌리기 keep-awake (macOS, 선택)

러너가 도는 동안, 그리고 무인 자동화(issue-auto·harvest-auto 등)를 켜 둔 동안 노트북 덮개를 닫아도 잠들지 않게 합니다. `/ai-harness:setup`에서 고르거나 터미널에서 직접 설치합니다. sudo 비밀번호가 필요하므로 에이전트가 대신 실행하지 않습니다.

```bash
bash <plugin>/scripts/setup.sh keep-awake install   # 설치
bash <plugin>/scripts/setup.sh keep-awake status    # 상태 JSON
bash <plugin>/scripts/setup.sh keep-awake remove    # 제거
```

- **왜 pmset인가**: `caffeinate`는 열린 덮개에서의 유휴 잠자기만 막고, 덮개를 닫을 때의 잠자기(외부 모니터 없이)는 막지 못합니다. 이것은 root 권한이 필요한 `pmset -a disablesleep 1`로만 막을 수 있습니다.
- **허용 범위**: `install`이 `/etc/sudoers.d/ai-harness-keep-awake`에 `/usr/bin/pmset -a disablesleep 0`과 `/usr/bin/pmset -a disablesleep 1` 두 명령만 비밀번호 없이 허용하는 규칙을 둡니다. `visudo -cf`로 먼저 검증하고 통과할 때만 0440 root:wheel로 설치합니다. 첫 줄 `# ai-harness:managed keep-awake`가 표식이며, 표식 없는 같은 이름 파일은 건드리지 않습니다.
- **동작**: LaunchAgent `com.ai-harness.keep-awake`가 60초마다(그리고 로그인 때) 살아 있는 러너(`~/.ai-harness/runs`의 `running` 상태이고 프로세스가 살아 있는 실행)를 셉니다. 하나라도 있으면 `disablesleep 1`을 겁니다. 러너가 없어도 무인 자동화 설정(`HM_ISSUE_AUTO`·`HM_HARVEST_AUTO`·`HM_SYNC_AUTO`·`HM_AUTOFIX_AUTO`·`HM_RELEASE_AUTO`·`HM_DIGEST` 중 하나가 `1`)이 켜져 있고 정기 실행 LaunchAgent `com.ai-harness.backfill`이 등록돼 있으면 유지합니다 — 자동화의 새 러너는 이 정기 실행이 띄우므로, 잠들면 덮개를 열 때까지 자동화가 멈추기 때문입니다. 둘 다 아니면 `0`으로 되돌립니다. 반영은 최대 60초 늦습니다. `status` JSON의 `runners`는 살아 있는 러너 수, `scheduled`는 자동화 유지 조건(설정 켬 + 정기 실행 등록)이 맞는지를 보입니다.
- **안전장치**: 배터리가 `HM_KEEP_AWAKE_MIN_BATTERY`(기본 20) % 미만이거나(전원 연결 여부와 무관, 배터리가 없으면 검사하지 않음) `pmset -g therm`에 과열 경고가 기록되면 러너가 돌거나 자동화가 켜져 있어도 되돌리고 다시 켜지 않습니다. ai-harness가 켠 경우에만 `~/.ai-harness/keep-awake/owner.json`에 기록하고 그 기록이 있을 때만 끕니다 — 다른 도구(Amphetamine 등)가 켠 설정은 건드리지 않습니다. 재부팅이나 감시 중단 뒤 로그인하면 남은 기록과 설정을 정리하고, 그때도 러너나 자동화로 유지할 이유가 있으면 새 부팅 기준으로 다시 기록하고 겁니다.
- **로그**: 되돌린 이유는 `~/.ai-harness/keep-awake/log`에 `<시각> release reason=idle|battery|thermal|orphan` 줄로 남습니다(`idle`은 러너도 자동화 유지 조건도 없을 때, `orphan`은 이전 부팅의 기록을 정리했을 때). sudo가 비밀번호를 요구해 실패하면 `sudo-denied` 줄을 남기고 넘어갑니다(러너를 방해하지 않음). LaunchAgent 출력은 `~/.ai-harness/logs/launchd-keep-awake.log`.
- **제거**: `setup.sh keep-awake remove`가 켜 둔 설정을 되돌리고 LaunchAgent와 표식 있는 sudoers 조각을 지웁니다.
- 고르지 않으면 sudoers·LaunchAgent·`pmset` 호출이 전혀 생기지 않습니다. Linux·Windows는 지원하지 않는다는 안내만 냅니다.

<a id="account-switch"></a>

## Claude 계정 자동 전환 (보드 > 하네스 설정 > 개인)

Claude 계정을 여럿 쓰는 경우, 사용량에 따라 Claude 계정을 자동으로 바꿉니다. Orca에 계정을 등록해 쓰면 Orca의 계정을, Orca가 없으면 아래 [자체 계정 제공자](#account-local)에 등록한 계정을 바꿉니다. 기본은 꺼져 있고, 계정 목록과 임계값에는 기본값이 없어 직접 채워야 켤 수 있습니다. `개인` 탭은 늘 보입니다. 지원하는 세션 호스트가 없으면 이 섹션에는 "지원하는 세션 호스트가 없습니다. Orca를 쓰거나 아래에서 자체 계정 제공자를 설치·등록하면 켤 수 있습니다." 안내와 꺼진 상태만 보이고, 저장 요청은 거부됩니다(409, 설정 파일·정기 실행을 만들지 않음).

**지원 범위**: Orca와 자체 계정 제공자 둘입니다. 실행기·보드는 호스트 경계(`scripts/board/account_host.py`의 계정 제공자·세션 제어기 인터페이스)만 보고, Orca를 부르는 코드는 `scripts/board/account_host_orca.py`에, 자체 제공자는 `scripts/board/account_host_local.py`에만 있습니다. 등록 순서대로 처음 감지된 구현 하나만 씁니다 — Orca가 감지되면 Orca를 쓰고 자체 제공자는 계정을 바꾸지 않습니다. 다른 세션 호스트는 같은 모양의 구현(`account_host_<이름>.py`)을 하나 더해 등록하면 지원할 수 있습니다. `python3 scripts/board/account_switch.py detect`가 감지 결과(`{supported, host, capabilities}`)를 냅니다.

| 항목 | 뜻 |
|---|---|
| 자동 전환 | 켜면 LaunchAgent `com.ai-harness.account-switch`가 5분마다 실행기(`scripts/board/account_switch.py`)를 부릅니다. 끄면 등록을 내립니다. 보드 창을 닫아도 돕니다. 켜져 있던 것을 끌 때 지금 계정이 보조 계정이면 기본 계정으로 되돌립니다(기본 계정에 다시 로그인해야 하거나 찾지 못하면 그대로 두고 저장 결과 메시지로 알립니다. 설정은 그대로 저장됩니다) |
| 기본 계정·보조 계정 | `orca account list`의 계정에서 고릅니다. 보조 계정은 위·아래 버튼으로 순서를 정합니다 |
| 전환 임계값(%) | 기본 계정 5시간 사용량이 이 값 이상이면 보조 계정으로 바꿉니다 |
| 보조 계정 사용 임계값(%) | 5시간 사용량이 이 값 미만인 보조 계정을 먼저 고릅니다. 쓰던 보조 계정이 이 값에 닿으면 다음 보조 계정으로 넘어갑니다. 다른 보조 계정도 모두 찼으면 기본 계정 5시간 사용량이 전환 임계값 미만이고 주간 사용량이 주간 사용량 안전선 미만일 때 기본 계정으로 돌아갑니다. 사용량을 모르는 보조 계정은 마지막 순위입니다: 사용량을 알고 여유 있는 계정이 없을 때만 다시 로그인할 필요가 없는 첫 계정으로 옮깁니다. 그래도 옮길 곳이 없으면 그대로 두고 이력에 '건너뜀'을 한 번 남깁니다(같은 상태가 이어지면 다시 남기지 않습니다) |
| 기본 계정 복귀 임계값(%) | 보조 계정을 쓰는 동안 기본 계정 5시간 사용량이 이 값 미만이고 주간 사용량이 주간 사용량 안전선 미만이면 기본 계정으로 돌아갑니다. 전환 임계값보다 작아야 저장됩니다 |
| 주간 사용량 안전선(%) | 주간 사용량(주간과 모델별 주간 한도 중 큰 값)이 이 값 이상인 계정으로는 옮기지 않고, 지금 쓰는 계정이 이 값에 닿으면 5시간 사용량에 여유가 있어도 다른 계정으로 옮깁니다. 비우면 90입니다. 0~100. 켤 때 필수가 아니고, 이 키가 없는 기존 설정도 90으로 봅니다 |
| 최소 유지 시간(분) | 마지막 전환 뒤 이 시간 안에는 어느 방향으로도 바꾸지 않습니다. 사람이 직접 바꾼 것도 포함합니다. 복귀 임계값 근처에서 사용량이 오르내려도 전환이 반복되지 않습니다 |
| 사용량 유효 시간(분) | 마지막 갱신(`updatedAt`) 뒤 이 시간이 지난 사용량은 "알 수 없음"으로 봅니다. 비우면 30분입니다. 5~1440. 켤 때 필수가 아니고, 이 키가 없는 기존 설정도 그대로 씁니다 |
| 작업 중이면 전환 미루기 | 턴이 도는 세션이 있으면 전환을 미룹니다. 처음 미룬 뒤 30분(고정)이 지나면 더 기다리지 않고 바꿉니다. 턴이 도는지는 아래 "바쁜 세션 판단"을 따릅니다 |
| 전환 뒤 끊긴 세션 재개 | 실행기가 바꾼 전환 한 번에, 전환 직전에 턴이 돌던(전환으로 끊긴) Orca 터미널 세션에만 세션마다 많아야 한 번 "이어서 진행해 주세요"를 보냅니다. 전환한 다음 실행부터 1시간 안에 보내고, 전환 전에 이미 쉬던 세션이나 전환 뒤 새로 연 세션에는 보내지 않습니다. 작업 중인 세션, 선택 대화상자·답을 기다리는 세션, 입력창에 쓰던 글이 있는 세션, 전환 대상이 아닌 계정으로 고정된 세션은 건너뛰고 이력에 이유를 남깁니다. 보내기 전이나 보낸 뒤 Claude Code의 "다른 계정 세션" 확인 창(`This session belongs to another account`)이 뜨면, 전환 전·후 계정의 조직(`organizationUuid`)이 같을 때만 `Copy to … and continue`를 고르고, 이어서 두 번째 확인 창(`Copy this session to …?`)이 뜨면 `Continue`를 골라 두 창이 모두 닫힌 것을 확인하고 다시 보냅니다. 조직이 다르거나 모르면 키를 보내지 않고 창을 그대로 둔 채 이유를 남기며, 처리하지 못한 세션은 1시간 안의 다음 실행에서 다시 봅니다 |

- 사용자가 Orca 상태줄에서 손으로 계정을 바꾸면 실행기가 다음 실행(5분 안)에 지난 실행과 다른 계정을 보고 직접 전환으로 기록하고(이력 '직접 전환'), 그때부터 최소 유지 시간 동안 덮어쓰지 않습니다. 설치 후 첫 실행은 기록만 하고 직접 전환으로 보지 않습니다. 직접 전환에는 재개를 보내지 않습니다. 다만 "전환 뒤 끊긴 세션 재개"가 켜져 있으면 감지한 때부터 아래 확인 창 감시를 띄웁니다(감지는 5분 주기 실행 때만 되므로 그 사이 최대 5분은 창이 남을 수 있습니다). 현재 계정이 기본·보조 계정 어느 쪽도 아니면 실행기는 계정을 바꾸지 않습니다.
- 설정은 `~/.ai-harness/account-switch.json`(권한 600)에 둡니다. 계정은 Orca의 ID가 아니라 이메일(없으면 라벨)로 저장하고 실행할 때마다 현재 ID를 다시 찾으므로, 계정을 다시 등록해 ID가 바뀌어도 설정이 유효합니다. 찾지 못한 계정은 건너뛰고 화면과 이력에 알립니다.
- 상태와 이력은 `~/.ai-harness/account-switch/`(`state.json`·`history.jsonl`)에 둡니다. 화면은 최근 10건을 보입니다.
- **전환 뒤 쉬던 세션의 확인 창**: "전환 뒤 끊긴 세션 재개"가 켜진 상태에서 실행기가 자동 전환하면 감시 프로세스(`scripts/board/account_owner_watch.py`) 하나를 띄웁니다. 감시는 전환 뒤(직접 전환이면 감지한 뒤) 다음 전환까지 5초마다 `orca terminal list --json` 한 번으로 터미널 미리보기에 "다른 계정 세션" 확인 창이 보이는지 보고, 창이 보이는 터미널만 `terminal read`로 다시 읽습니다. 재개가 아직 맡지 않은 세션 — 쉬던 세션, 재개가 '세션을 찾지 못함'으로 넘긴 세션, 전환 뒤 1시간이 지나도록 재개를 보내지 못한 세션 — 에 창이 떠 있고 전환 전·후 계정의 조직이 같으면, 커서가 `Copy to … and continue` 줄에 온 것을 확인한 뒤에만 Enter를 보내 복사 후 계속을 고릅니다. 이어서 두 번째 확인 창(`Copy this session to …?`, 기본 선택 `Go Back`)이 뜨거나 처음부터 그 창만 떠 있으면 같은 방법으로 `Continue`를 고르고, 두 창이 모두 닫혀야 성공으로 기록합니다. 재개 문구는 다시 보내지 않습니다. 조직이 다르거나 모르면 키를 보내지 않고, 관리 대상이 아닌 계정 폴더·폴더에 고정된 계정 세션·세션 목록에 없는 터미널은 건드리지 않습니다. 고른 세션마다 이력에 '복사 후 계속'(`owner_copy`, 10초 안에 세션이 다시 작업하지 않으면 '이어지지 않음')을, 건너뛴 세션은 '복사 후 계속 건너뜀'(`owner_copy_skip`)과 이유를 세션·이유마다 한 번 남깁니다. 감시는 보드와 무관하게 돌고(보드를 닫아도 돎), 다음 전환이 오거나 자동 전환·재개 설정을 끄거나 아래 확인 창 끄기를 모든 대상에 켜면 스스로 끝납니다. 시간으로는 끝나지 않습니다. 잠금(`account-switch/owner-watch.lock`)으로 한 번에 하나만 돌고, 처리 기록은 `account-switch/owner-watch.json`(권한 600)에 둡니다. 창 처리에 실패한 터미널은 첫 실패와 마지막 시도(4번째) 때 화면 끝부분(ANSI를 지운 마지막 20줄, 최대 2000자)을 같은 파일의 `failures.<터미널>.first`·`last`(`{at, tail}`)에 남깁니다 — 대화 내용이 섞일 수 있어 보드 이력(`history.jsonl`)에는 싣지 않습니다. 사람이 직접 바꾼 전환도 실행기가 다음 실행(5분 주기)에 감지한 뒤 띄웁니다. 이때 재개 문구는 보내지 않습니다(Orca가 세션을 직접 다시 띄웁니다). 끄려면 "전환 뒤 끊긴 세션 재개"를 끕니다.
- **'다른 계정 세션' 확인 창 끄기(#1046)**: Claude Code는 `settings.json`의 `env`에 `CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1`이 있으면 다른 계정이 시작한 세션에 말을 걸어도 확인 창을 띄우지 않고 같은 세션을 지금 계정으로 이어 갑니다(이슈 작성자가 Claude Code 2.1.341에서 확인한 동작이고, 공식 문서에 없는 변수라 업데이트로 바뀔 수 있습니다). **위험**: 대화 기록이 다른 계정(조직이 다르면 그 조직 관리자)에게 동의 없이 넘어갑니다. 그래서 setup(8-6)과 보드는 위험을 알리고 확인을 받은 뒤에만 켭니다 — 보드 하네스 설정 → 개인의 '다른 계정 세션 확인 창 끄기'는 켤 때 확인 대화를 열고(서버도 확인 없는 켜기를 거부), 등록된 계정의 조직이 모두 같으면 '권장', 섞여 있으면 경고를 보입니다.
  - 명령: `python3 scripts/board/account_switch.py dialog on|off|status`. 대상은 Claude 설정(`~/.claude/settings.json`, `HARNESS_CLAUDE_SETTINGS`로 바꿀 수 있음)과 감지된 호스트의 계정 폴더마다 `settings.json`이고, 같은 실제 파일(심볼릭 링크)은 한 번만 원본에 씁니다. `on`은 이 키 하나만 넣고, `off`는 값이 `1`인 이 키만 지웁니다(그 뒤 `env`가 비면 `env`도 지움). 다른 키·키 순서·들여쓰기·마지막 줄바꿈·권한은 그대로 두고, 없는 파일은 `on`만 권한 600으로 만듭니다. 하나라도 JSON이 깨졌거나 계정 목록을 읽지 못하면 아무 파일도 쓰지 않고 그 경로를 알리며 exit 1입니다. `status`는 `{"state":"on|partial|off","files":[{"path","on","error"?}]}`를 냅니다.
  - 모든 대상이 켜져 있으면(`on`) 전환 뒤 확인 창 감시를 띄우지 않고, 도는 감시도 다음 주기에 끝납니다. 일부만 켜져 있으면(`partial`) 감시는 그대로 돕니다.
  - 되돌리기: `python3 scripts/board/account_switch.py dialog off` 또는 보드에서 끕니다(끌 때는 확인 대화가 없습니다).
- **'auto mode를 기본으로?' 권유 창 막기(#1103)**: 계정 자동 전환으로 아직 창에 답하지 않은 계정 폴더로 넘어가면 Claude Code가 `Make auto mode your default permission mode?` 창을 띄워 무인 세션이 멈춥니다. 창을 띄울지는 `.claude.json`의 `hasSeenAutoDefaultNotice`·`autoDefaultNoticeOnAccount`·`hasSeenAutoDefaultNudge`로 갈리는 것으로 보여, 하네스가 이 세 키를 `true`로 넣습니다. 창에서 "기존 권한 모드 유지"를 고른 것과 같고, 기본 권한 모드(`permissions.defaultMode`)는 바꾸지 않습니다. 공식 문서에 없는 내부 키라 Claude Code 업데이트로 바뀔 수 있고, 실제 Claude Code에서 창이 사라지는지는 아직 확인하지 못했습니다.
  - 넣는 때: 자동 전환이 켜져 있으면 실행기가 매 실행마다 계정 목록을 읽은 직후, 전환을 판단하기 전에 `~/.claude.json`(`HARNESS_CLAUDE_JSON`으로 바꿀 수 있음)과 계정 폴더마다 `.claude.json`을 채웁니다. 그래서 Orca에서 새로 등록한 계정 폴더도 다음 실행에 채워집니다. 자체 계정 제공자는 등록(`account_local.py register`, 보드 등록)할 때 바로 넣습니다. 이미 세 키가 모두 `true`인 파일은 다시 쓰지 않고, 없는 파일은 권한 600으로 만듭니다.
  - 끄기: `~/.ai-harness/config`에 `HM_ACCOUNT_SWITCH_AUTO_NOTICE=0`(config에 없으면 같은 이름의 환경변수, 기본 1).
  - 명령: `python3 scripts/board/account_switch.py notice on|off|status`. 다른 키·키 순서·들여쓰기·마지막 줄바꿈·권한은 그대로 두고, 같은 실제 파일(심볼릭 링크)은 한 번만 씁니다. 하나라도 JSON이 깨졌거나 최상위가 객체가 아니면, 또는 계정 목록을 읽지 못하면 아무 파일도 쓰지 않고 그 경로를 알리며 exit 1입니다(실행기는 전환을 이어 가고 LaunchAgent 로그에 경로를 남기며, 등록은 유지하고 경고만 합니다).
  - 되돌리기: `python3 scripts/board/account_switch.py notice off`(값이 `true`인 `hasSeenAutoDefaultNotice`·`autoDefaultNoticeOnAccount`만 지움) 또는 두 키를 직접 지웁니다. `hasSeenAutoDefaultNudge`는 Claude Code가 스스로 넣는 값이라 남깁니다. 자동으로 다시 넣지 않게 하려면 먼저 `HM_ACCOUNT_SWITCH_AUTO_NOTICE=0`을 둡니다.
  - 한계: Claude Code가 실행 중에 같은 파일을 쓸 수 있어 임시 파일 → rename으로 쓰고, 읽은 뒤 파일이 바뀌었으면 다시 읽어 병합합니다(최대 3회, 그래도 바뀌면 그 파일은 쓰지 않고 알림). 그래도 rename 직전의 아주 짧은 틈에 Claude Code가 쓴 값은 덮일 수 있습니다. Orca 앱에서 사람이 직접 새 계정으로 바꾸고 실행기가 돌기 전에 Claude Code를 띄우면 창이 뜰 수 있습니다.
- **사용량**: `orca account list --json`에서 읽습니다. 지금 계정의 사용량은 `rateLimits.claude`(그 값을 읽은 계정 `usageMetadata.readingAccount.accountId`, 비어 있으면 현재 계정의 것)에서, 나머지 계정은 `rateLimits.inactiveClaudeAccounts[]`에서 읽습니다. 상태(`status`)가 `ok`일 때만 값을 믿고, 사용량은 사용률(`usedPercent`)이 있는 창 — 세션(5시간)·주간과 모델별 주간 한도(`fableWeekly` 등) — 중 큰 값입니다. 창이 없거나 `ok`가 아니면(한도 초과·조회 실패 등), 또는 갱신 시각(`updatedAt`)이 사용량 유효 시간보다 오래됐으면 "알 수 없음"으로 봅니다. 모르는 사용량만으로는 바로 전환하지 않습니다 — 아래 "한도 도달"이거나 보조 계정에서 15분 넘게 이어질 때만 옮깁니다. 옮길 곳으로는 사용량을 알고 여유 있는 계정이 없을 때만, 다시 로그인할 필요가 없는 사용량 모름 보조 계정을 고릅니다. `updatedAt`이 없는 응답은 값을 그대로 믿습니다. 예외는 기본 계정입니다: 보조 계정을 쓰는 동안 기본 계정 사용량을 모르면 리셋 시각(사용량을 정한 창의 `resetsAt`, 응답에 없으면 기본 계정 사용량을 마지막으로 알았을 때의 리셋 시각)이 지났을 때 기본 계정으로 돌아갑니다. 리셋 시각을 하나도 모르면 돌아가지 않습니다. 시각은 ISO 8601 문자열과 epoch 숫자를 모두 받습니다. 다시 로그인해야 하는 계정은 Orca가 주는 표시(`needsSignIn`)로 경고하고 전환 대상에서 뺍니다.
- **한도 도달(#1239)**: 다음 중 하나면 "알 수 없음"이 아니라 한도 도달로 봅니다. 지금 계정이면 다른 계정으로 옮기고, 옮길 곳이나 복귀할 곳으로 고르지 않습니다.
  - Orca 응답의 `status`가 `ok`가 아니지만 마지막 5시간 사용량이 전환 임계값 이상이고 그 창의 리셋 시각이 아직 지나지 않았습니다. 리셋 시각이 없거나 지났거나, 값이 임계값 미만이면 "알 수 없음"입니다.
  - 그 계정의 세션이 사용량 한도 오류로 끝났습니다. 오류보다 새로운 사용량을 읽거나 리셋 시각이 지나면(모르면 5시간 뒤) 풀립니다.
- **한도 오류 때 바로 실행(#1239)**: 세션이 한도 오류로 끝나면 Claude Code의 `StopFailure` hook(`rate_limit`, `scripts/account-limit-hook.sh`)이 다음 5분 실행을 기다리지 않고 실행기를 한 번 띄웁니다. 이 hook이 없는 Claude Code 버전과 Codex에서는 5분 주기로만 판단합니다. 오류에 사용량 한도 문구가 있으면 그 계정을 한도 도달로 기록하고 작업 중 미루기를 건너뜁니다. 문구가 없는 429는 일시적일 수 있어 평소 판단만 한 번 합니다. 최소 유지 시간은 그대로 지킵니다. 지금 계정이 아닌 계정의 세션이거나 오류 직전 60초 안 또는 그 뒤에 이미 전환했으면 아무것도 하지 않으므로, 여러 세션이 함께 걸려도 전환은 한 번입니다.
- **계정 제외(#1239)**: 아래 계정은 후보에서 빼고, 지금 쓰는 보조 계정이면 다음 후보로 옮깁니다(여유 있는 보조 계정 → 전환 임계값 미만인 기본 계정 → 사용량을 모르는 보조 계정). 기본 계정을 쓰는 중에는 제외를 이유로 떠나지 않지만, 로그인 만료가 관찰된 기본 계정으로 복귀하지도 않습니다.
  - 로그인 만료가 관찰된 계정: issue-auto의 인증 대기·만료 기록에 있는 계정 폴더로 찾습니다. 기본 폴더(`~/.claude`)의 기록은 마지막 전환 뒤의 것만 지금 계정의 것으로 봅니다. 계정 폴더가 없는 harvest·autofix의 만료 기록은 마지막 전환 뒤의 것이고 지금 계정의 사용량도 모를 때만 씁니다.
  - 쓰는 동안 사용량을 15분(고정) 넘게 이어서 읽지 못한 보조 계정.
  - 더 새로운 사용량을 읽거나, issue-auto의 만료 기록이 지워지거나, 5시간이 지나면 다시 후보가 됩니다.
- **창별 판정(#1047)**: 위 사용량(창 전체 중 큰 값)은 화면 표시와 러너 한도 재시도에 씁니다. 어느 창이든 한도에 닿으면 막히기 때문입니다. 전환 판정은 사용률(`usedPercent`)이 있는 창을 둘로 나눠 봅니다: 5시간 사용량은 세션 창(`session`)의 값이고, 주간 사용량은 그 밖의 창 — 주간(`weekly`)과 모델별 주간 한도(`fableWeekly` 등) — 중 큰 값입니다. 세 임계값은 5시간 사용량으로, 주간 사용량은 주간 사용량 안전선으로만 판정합니다. 세션 창이 없는 응답과 창을 나눠 주지 않는 자체 계정 제공자는 창 전체 중 큰 값으로 임계값을 판정하고, 주간 사용량을 모르면 안전선으로 거르지 않습니다. 기본 계정 사용량을 모를 때 복귀에 쓰는 리셋 시각은 5시간 창의 `resetsAt`을 먼저 쓰고, 없으면 사용량을 정한 창의 것을 씁니다. 이력의 전환에는 옮기기 전·후 계정의 판정 사용량(`from_usage`·`to_usage`, `{five_hour, weekly}`)을, 건너뜀(옮길 곳 없음·계정 선택 실패)에는 지금 계정의 판정 사용량(`from_usage`)과 후보 보조 계정별 판정 사용량(`candidates`, 이름은 이력과 같이 가림)을 남기고, 모르는 값은 `null`입니다.
- **바쁜 세션 판단**: 미루기와 재개 대상은 `claude agents --json`의 `status`(`busy`면 턴이 도는 중)로 봅니다. 상속한 환경(`CLAUDE_CONFIG_DIR`)으로 한 번, 기본·보조 계정의 폴더마다 한 번씩 부르고 같은 폴더는 한 번만 부릅니다. 이 판단은 세션 호스트와 무관합니다. 명령이 없거나 모두 실패하면 보드가 보는 세션 상태로 판단합니다. 재개는 호스트 터미널에 보내야 하므로 Orca 터미널에 붙은 세션 중 보드 세션 상태가 작업 중이거나 `claude agents`의 busy 항목과 pid·세션 id가 맞는 세션만 대상입니다.
- macOS가 아니면 LaunchAgent를 등록하지 못합니다(`schedule.sh install-account-switch`가 exit 3과 cron 줄을 안내합니다).
- 자체 계정 제공자에서는 "전환 뒤 끊긴 세션 재개"가 동작하지 않습니다(터미널을 모릅니다). 사용량 옆 "(추정)"은 그 계정으로 도는 세션이 없어 마지막 기록과 리셋 시각으로 어림한 값입니다.
- **전환 뒤 위임 세션 옮기기(#1055)**: 실행기가 자동 전환하거나 직접 전환을 감지하면 옮기기 프로세스(`scripts/board/account_bg_move.py`) 하나를 띄웁니다. 기본·보조 계정 폴더와 기본 환경 폴더 가운데 지금 계정 폴더를 뺀 폴더마다 `claude agents --json --all`을 불러 백그라운드(`claude --bg`) 세션을 찾고, 세션을 워크플로 런(`~/.ai-harness/runs`)에 잇습니다 — 런을 띄운 세션(`launched_by`), 이 기능이 앞서 옮긴 기록, 그래도 없으면 세션 작업 폴더가 런 저장소와 같고 옮길 런이 하나뿐이면서 그 런의 러너를 이 세션이 띄웠을 때(러너 프로세스의 조상에 세션 프로세스가 있음). 작업 폴더만 같은 세션에는 잇지 않습니다. 런이 `running`이고 러너가 살아 있으면, 또는 `stopped`이고 세션이 실패로 끝났으면 옮깁니다: 러너를 `workflow-driver.sh stop --run <id>`로 멈추고(프로세스를 이름으로 끄지 않습니다) → 옛 계정 폴더로 `claude stop` → 같은 작업 폴더에서 지금 계정 폴더로 `claude --bg --name <원래 이름>`을 띄워 `runner-control.md`대로 `resume --run <id>`해 멈춘 노드부터 잇게 합니다. 끝난 노드는 다시 돌지 않습니다. 끝난(done·failed·incomplete) 런, 런을 찾지 못한 세션, 지금 계정 폴더의 세션, 대화형 세션은 건드리지 않고, 옮길 것이 없으면 아무 기록도 남기지 않습니다. 옮긴 세션은 이력에 '위임 세션 옮김'(세션 이름·런 id·멈춘 노드·새 세션 id), 옮기지 못한 세션은 '위임 세션 옮기지 못함'과 사유로 남고, 런의 `progress.log`에도 한 줄을 덧붙입니다. 이 기록은 이동마다 바로 쓰고, 상태 잠금을 잡지 못하면 그 이동을 시작하지 않습니다. 같은 런의 같은 사유는 한 번만 남깁니다.
  - **옮기지 않는 경우(#1238)**: 러너를 멈추기 전에 확인합니다 — 저장소 폴더나 러너 스크립트가 없음, `running`인데 러너 프로세스가 없음, 세션 작업 폴더나 런 저장소가 폴더별 계정 고정 규칙에 걸리는데 지금 계정이 그 규칙(묶음) 밖임, 지금 계정의 폴더가 없거나 다시 로그인해야 함, 지금 계정에서 살아 있는 세션이 이미 같은 런을 잇고 있음(손으로 옮긴 경우 포함). 고정 규칙에 걸린 폴더인데 계정 목록을 읽지 못하거나 지금 계정의 세션 목록을 읽지 못해도 옮기지 않습니다. 옮기지 않은 런은 옛 계정에서 그대로 돕니다.
  - **다시 옮기기(#1238)**: 러너를 멈춘 뒤 새 세션을 띄우지 못했거나 옮기는 도중 끊긴 런은 다음 전환 때 다시 옮깁니다. 새 세션이 이미 떠 있으면 하나 더 띄우지 않고, 그 사이 직접 이어 돌리거나 따로 멈춘 런은 건드리지 않습니다.
  - **끄기와 동시 실행**: 재개 토글과 무관하게 돌고, 끄려면 `~/.ai-harness/config`에 `HM_ACCOUNT_SWITCH_MOVE_BG=0`을 넣습니다(config에 없으면 같은 이름의 환경변수, 기본 1). 잠금(`account-switch/bg-move.lock`)으로 한 번에 하나만 돕니다.
- **전환 뒤 쉬는 대화형 세션 다시 띄우기(#1274)**: `orca account select`는 이후 새로 띄우는 에이전트에만 적용되어, 떠 있는 claude는 시작할 때 받은 계정 폴더(`CLAUDE_CONFIG_DIR`)로 계속 돌며 옛 계정 사용량을 씁니다. 그래서 실행기가 자동 전환한 뒤 실행마다(전환한 실행 자체는 빼고, 재개 다음에) 아래를 모두 만족하는 세션을 다시 띄웁니다: Orca 터미널에 붙은 대화형 세션(헤드리스·`--bg` 위임 세션 제외 — 위임 세션은 위 옮기기 몫), 계정 폴더가 기본·보조 계정 폴더이면서 지금 계정 폴더가 아님, 폴더별 계정 고정 규칙에 맞는 계정이 아님, 작업 중·선택 대기·답 대기가 아님, 입력창이 비어 있음. 기본 폴더(`CLAUDE_CONFIG_DIR` 없음)나 관리 대상이 아닌 계정(개인 계정 등)으로 도는 세션은 건드리지 않습니다.
  - **다시 띄우는 법**: Orca CLI에 터미널 재기동 명령이 없어 같은 터미널에 `/exit`를 보내고, 옛 프로세스가 끝난 것을 확인한 뒤에만 `CLAUDE_CONFIG_DIR=<계정 폴더> claude <원래 인자> --resume <세션 id>`를 보냅니다. 원래 인자(권한 모드·effort·plugin-dir 등)는 `ps eww`로 읽고 세션 지정 인자(`--resume`·`--continue`·`--session-id`·`--fork-session`)는 뺍니다. 옛 프로세스가 끝나지 않으면 명령을 보내지 않습니다. 계정 폴더는 작업 폴더에 고정 규칙(묶음 포함)이 있으면 shim이 고르는 계정, 없으면 지금 계정입니다. 다시 띄운 뒤 세션 목록을 다시 읽어 새 프로세스의 계정 폴더가 기대와 다르면 '다시 띄우기 실패'로 남깁니다. '다른 계정 세션' 확인 창은 재개와 같은 규칙(같은 조직만 복사 후 계속)을 따르고 재개 문구는 보내지 않습니다.
  - **이력과 재시도**: 다시 띄운 세션은 '다시 띄움', 건너뛴 세션은 '다시 띄우기 건너뜀'과 사유, 실패는 '다시 띄우기 실패'와 사유로 남깁니다. 같은 세션·같은 사유는 전환마다 한 번만 남기고, 작업 중·입력 중이라 건너뛴 세션은 다음 실행에서 다시 봅니다. 다음 자동 전환이 일어나면 그 전환 기준으로 대상을 다시 정합니다. 상태 표시줄 등으로 직접 전환한 경우는 Orca가 세션을 다시 띄우므로 대상이 아닙니다. 자체 계정 제공자처럼 다시 띄우기를 지원하지 않는 호스트는 '호스트 미지원'을 전환마다 한 번 남깁니다. 한계: `ps`가 공백이 든 인자를 나누지 못하고, Windows에서는 인자를 읽지 못해 건너뜁니다.
  - **끄기**: 재개 토글과 무관하게 돌고, 끄려면 `~/.ai-harness/config`에 `HM_ACCOUNT_SWITCH_RELAUNCH=0`을 넣습니다(config에 없으면 같은 이름의 환경변수, 기본 1).
- **러너 한도 재시도(#781)**: 개인 설정 `HM_RUNNER_LIMIT_ACCOUNT_RETRY=1`이면 그래프 러너의 claude 노드가 사용량 한도로 끝났을 때, 이 설정의 기본·보조 계정 순서에서 아직 시도하지 않았고 다시 로그인할 필요가 없으며 사용량이 100% 미만인 계정 폴더를 골라 그 노드 세션만 `CLAUDE_CONFIG_DIR=<계정 폴더>`로 곧바로 다시 돌립니다. 러너는 `python3 scripts/board/account_switch.py homes`(읽기 전용, `[{name, home, needs_sign_in, usage}]`, 사용량 유효 시간을 넘긴 값은 `usage: null`)로 목록을 읽고, 호스트의 계정 선택은 바꾸지 않습니다. 러너가 물려받은 계정 폴더는 처음부터 시도한 것으로 치고, 다음 노드는 다시 물려받은 환경으로 돕니다. 계정이 둘 미만이거나 설정이 없거나 갈 곳이 없으면 리셋 시각까지 기다리는 기본 동작으로 넘어갑니다. 계정 자동 전환을 켜면 이 설정도 같이 켜는 것을 권장합니다 — 꺼 두면 무인 실행은 쉬지 않고 띄워져도(아래 휴지 판정) 한도에 걸린 노드는 리셋까지 기다립니다.
- **무인 실행 사용량 한도 휴지(#924)**: 계정 자동 전환이 켜져 있고(`account-switch.json`의 `enabled`, `HM_RUNNER_LIMIT_ACCOUNT_RETRY`와 무관) `account_switch.py homes` 목록에 계정이 둘 이상이며 그중 다시 로그인할 필요가 없고 사용량이 100% 미만인 계정이 하나라도 있으면, 최근 사용량 한도 기록이 있어도 무인 실행(issue-auto·harvest·autofix)이 쉬지 않습니다(러너 한도 재시도와 같은 목록·규칙). 쓸 계정이 없거나 꺼져 있으면 가장 최근 한도 기록의 리셋 시각(`resets_at`, 기록 시각 + 192시간 이하일 때)까지, 리셋 시각을 모르면 `HM_LLM_BACKOFF_HOURS`시간 쉽니다.
- **상태 표시줄에 지금 계정 보이기(#912)**: 러너 요약 상태 표시줄(`bash <플러그인>/scripts/runner-statusline.sh on`, setup 8-5b)이 켜져 있으면 지금 세션의 Claude 계정 이메일을 한 칸으로 보입니다. 계정은 `${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json`의 `oauthAccount.emailAddress`에서 읽으므로 계정 폴더를 바꿔 띄운 세션은 그 계정이 보입니다. 순서는 `러너 요약 | 계정 | 원래 출력`(예: `▶ #7 deliver 4m · 1m 전 | user@example.com | <원래 상태 표시줄>`)이고 빈 칸은 빼며, 원래 출력에 같은 이메일이 이미 있으면 계정 칸을 붙이지 않습니다. 파일이나 계정 필드가 없으면 계정 칸 없이 예전과 같은 줄을 냅니다. 통과 모드(정체를 모르는 래퍼 위에서 `off`한 상태)에서는 요약처럼 계정도 내지 않습니다. 끄려면 `~/.ai-harness/config`에 `HM_STATUSLINE_ACCOUNT=0`을 넣습니다(config에 없으면 같은 이름의 환경변수, 기본 1). 보드 하네스 설정 > 개인의 '상태 표시줄에 지금 계정 보이기' 행이 지금 상태와 켜는 명령을 보입니다.

<a id="account-local"></a>

### 자체 계정 제공자 (Orca 없이)

Orca 없이도 계정마다 따로 둔 Claude 설정 폴더(`CLAUDE_CONFIG_DIR`)로 계정을 나눠 자동 전환을 쓸 수 있습니다. Orca가 감지되면 Orca가 우선하고 이 제공자는 쓰이지 않습니다.

1. **설치**: 터미널에서 `bash <플러그인>/scripts/account-local.sh install`을 실행합니다(보드는 명령만 안내합니다).
   - claude 실행 연결(PATH shim) `~/.ai-harness/account-local/bin/claude`를 만들고, 셸 rc(`$SHELL`이 zsh면 `~/.zshrc`, bash면 `~/.bashrc`, 그 밖에는 `~/.profile`)에 `# >>> ai-harness account-local >>>` 표식 블록을 덧붙여 그 폴더를 PATH 앞에 둡니다. 새 터미널부터 적용됩니다.
   - shim은 `CLAUDE_CONFIG_DIR`가 이미 있거나 Orca 터미널(`ORCA_TERMINAL_HANDLE`)이면, 또는 현재 계정이 없으면 손대지 않고 실제 claude를 실행합니다. 그 밖에는 현재 계정 폴더를 `CLAUDE_CONFIG_DIR`로 넣어 실행합니다.
   - 설치 뒤 새 셸에서 `claude`가 이 연결이 아닌 다른 shim·셸 함수·alias로 풀리면 경고만 합니다. 그 설정은 건드리지 않습니다.
   - `~/.claude/settings.json`의 `statusLine` 키 하나만 상태 표시줄 사용량 기록기(`~/.ai-harness/account-local/bin/statusline`)로 바꾸고 원래 명령은 `~/.ai-harness/account-local/statusline.orig`에 보관합니다. 기록기는 원래 상태 표시줄 출력을 바이트 그대로 내고(원래 없었으면 아무것도 내지 않음), 등록한 계정 폴더에서 뜬 세션일 때만 사용량을 기록합니다. 러너 요약(`runner-statusline.sh`)·handsfree 상태 표시줄과 어느 순서로 켜고 꺼도 서로의 원본을 덮지 않습니다.
2. **등록**: 보드 하네스 설정 > 개인의 "자체 계정 제공자"에서 이름을 넣고 [등록]하거나 `python3 <플러그인>/scripts/board/account_local.py register <이름> [--source <원본폴더>] [--share-history]`를 실행합니다. 계정 폴더는 `~/.ai-harness/account-local/homes/<이름>/`에 생깁니다.
   - 원본(기본 `~/.claude`)의 `settings.json`·`CLAUDE.md`·`skills/`·`agents/`·`commands/`·`plugins/`는 심볼릭 링크로 공유합니다.
   - 대화 기록(`projects/`·`todos/` 등)과 로그인(자격 증명)은 계정마다 따로 둡니다. `--share-history`(보드의 "대화 기록 공유", 기본 끔)를 켜면 `projects/`·`todos/`도 링크합니다.
   - 계정 폴더에 이미 있는 파일은 덮지 않고 건너뛰며 건너뛴 경로를 알립니다.
3. **로그인**: 로그인은 대행하지 않습니다. 계정 폴더에 `.credentials.json`이 있거나 `.claude.json`에 `oauthAccount`가 있으면 로그인된 것으로 봅니다. 아니면 "로그인 필요"로 보이고, 안내대로 `CLAUDE_CONFIG_DIR=<계정 폴더> claude`를 실행한 뒤 `/login` 합니다(`account_local.py login <이름>`도 같은 안내를 냅니다).
4. **현재 계정**: 새로 띄우는 claude가 쓸 계정은 `~/.ai-harness/account-local/current.json`(권한 600)입니다. 자동 전환은 이 파일만 바꿉니다. 처음 등록한 계정(보드·CLI 모두)이 현재 계정이 되고, 현재 계정을 해제하면 남은 첫 계정으로 옮깁니다. 손으로 바꾸려면 `account_local.py select <이름>`을 씁니다. 이미 떠 있는 세션은 그대로이고, 다음에 띄우는 claude부터 바뀐 계정을 씁니다.
5. **사용량**: 기록기가 남긴 계정별 5시간·주간 창의 사용률 중 큰 값입니다. 창의 리셋 시각이 지났으면 그 창은 0으로 봅니다. 기록이 10분 넘게 갱신되지 않았으면(그 계정으로 도는 세션이 없음) "(추정)"으로 보이고, 기록이 없으면 "알 수 없음"입니다.
6. **해제·제거**: 보드의 [해제]나 `account_local.py unregister <이름>`은 목록에서만 빼고 계정 폴더는 지우지 않습니다(남은 경로를 알립니다). `bash <플러그인>/scripts/account-local.sh uninstall`은 rc 표식 블록만 정확히 지우고 `statusLine`을 원래 값으로 되돌리며(원래 없었으면 키를 지움) shim을 지웁니다. 설치 뒤 사용자가 `statusLine`을 바꿨거나 모르는 래퍼가 감싸고 있으면 settings를 덮지 않고 경고하며, 기록기는 기록 없이 원래 명령만 넘기는 통과 모드로 남깁니다. `status`는 설치 상태를 보입니다.
- shim이 설치되지 않았으면 계정을 바꿔도 실제 실행에 반영되지 않으므로, 보드는 자동 전환 섹션에 "자체 계정 제공자의 claude 실행 연결(shim)이 설치되지 않아 켤 수 없습니다"를 보이고 저장을 거부합니다(409).
- 테스트 이음매: `HM_ACCOUNT_LOCAL_RC`(rc 파일), `HM_ACCOUNT_LOCAL_SHELL`(설치 뒤 `type claude`를 확인할 셸, 기본 `$SHELL`), `HARNESS_CLAUDE_SETTINGS`(settings 파일).

<a id="account-pin"></a>

### 폴더별 계정 고정

폴더마다 claude를 띄울 계정을 정합니다. 예: 회사 저장소 폴더 아래에서는 업무 계정, 나머지는 자동 전환이 고른 계정. 보드 하네스 설정 > 개인의 "폴더별 계정 고정"에서 켜고 규칙(폴더 경로·계정)을 저장합니다. 기본은 규칙 없음·꺼짐이고, 규칙이 없으면 claude 실행 환경은 지금과 같습니다. Orca와 자체 계정 제공자 모두에서 쓸 수 있고, 계정 제공자가 없으면 섹션에 지원 안 함 안내만 보이며 저장은 거부됩니다(409).

- **규칙**: 폴더는 있는 절대 폴더여야 하고 실경로(`pwd -P`)로 저장합니다. 같은 폴더를 두 번 둘 수 없고 탭·줄바꿈이 든 경로는 거부합니다. 계정은 ID가 아니라 이메일(없으면 라벨)로 저장하므로 계정을 다시 등록해 ID·폴더가 바뀌어도 규칙이 유효합니다. 설정은 `~/.ai-harness/account-pin.json`(권한 600)입니다.
- **계정 묶음 규칙**: 계정 하나(`{"path": "...", "account": "a@example.com"}`) 대신 묶음을 줄 수 있습니다 — `{"path": "...", "accounts": "switch"}`는 자동 전환 설정의 기본·보조 계정(자동 전환을 꺼 둬도 설정값을 씀), `{"path": "...", "accounts": ["a@example.com", "b@example.com"]}`는 목록의 첫 계정을 기본 계정, 나머지를 보조 계정 순서로 봅니다. 한 규칙에 `account`와 `accounts`를 함께 두거나, 빈 목록·같은 계정 두 번은 거부합니다(400). 보드 편집기에서는 계정 칸의 "자동 전환 묶음(기본·보조 계정)"이나 "여러 계정 묶음" 체크박스로 만듭니다. 그 폴더에서는 묶음 안에서만 자동 전환을 따릅니다.
  - **고르는 순서**: ① 활성 계정이 구성원이고 다시 로그인할 필요가 없으면 그 계정 ② 사용량을 알고 전환 임계값(`switch_at`) 미만인 기본 계정 ③ 사용량을 알고 보조 계정 사용 임계값(`secondary_max`) 미만인 첫 보조 계정 ④ 사용량 기준으로 고를 계정이 없으면 다시 로그인할 필요가 없는 기본 계정, 그다음 그런 첫 보조 계정(사용량을 몰라도 됨)을 넣고 경고합니다(보드 배지 "고를 계정 없음 — 대체 계정", shim 실행 때 stderr 한 줄). 임계값은 자동 전환 설정 값을 쓰고, 비어 있으면 90%입니다. 기본 계정이 비었거나 그 폴더를 찾지 못하면 보조 계정만 봅니다. 로그인된 구성원이 하나도 없으면 "다시 로그인 필요"(찾은 구성원이 다시 로그인해야 할 때)나 "계정을 찾지 못함"이 되고, 아래 "상태"처럼 그 폴더에서 claude를 실행하지 않습니다.
  - **직접 준 값**: 묶음 규칙에 걸린 폴더에서는 직접 주거나 물려받은 `CLAUDE_CONFIG_DIR`가 구성원 폴더가 아니면 묶음이 고른 계정으로 바꾸고 stderr에 한 줄 남깁니다. 구성원 폴더면 그대로 둡니다. Orca가 넣은 값도 그 폴더가 있고 쓸 수 있으며 구성원이면 그대로 둡니다(Orca에서 계정을 직접 바꾼 직후 다시 띄운 세션이 캐시 갱신 전 계정으로 돌지 않게). 구성원이 아니면 같은 안내 한 줄과 함께 묶음 계정으로 바꾸고, 폴더가 없거나 쓸 수 없으면 안내 없이 묶음 계정으로 실행합니다. 구성원 비교는 실경로로 하고, macOS(`HM_ACCOUNT_PIN_CASEFOLD=1`)에서는 (ASCII) 대소문자를 가리지 않습니다. 단일 계정 규칙은 아래 우선순위 ①을 그대로 따릅니다.
  - **무인 실행**: issue-auto·harvest·autofix·자동 병합 독립 리뷰는 작업 clone(규칙 폴더 밖)에서 돌아도 원본 저장소 경로를 `HM_ACCOUNT_PIN_PATH`로 넘기고 shim을 PATH 맨 앞에 두어 같은 규칙으로 계정을 정합니다. 러너는 shim이 있으면 노드 세션을 그 shim으로 띄우고, 사용량 한도 계정 재시도(`HM_RUNNER_LIMIT_ACCOUNT_RETRY`)·issue-auto 인증 만료 재시도·자동 병합 다른 계정 리뷰는 고정 규칙의 계정만 고릅니다(`account_switch.py homes --pin-path`: 단일 규칙은 그 계정 하나라 다른 계정으로 재시도하지 않고, 묶음은 구성원, 쓸 수 없는 규칙은 후보 없음).
  - **묶음 밖 전환 안내**: 자동 전환 실행기가 활성 계정이 켜진 묶음 밖으로 직접 바뀐 것을 감지하면 이력에 "묶음 밖 계정"을 남기고, 보드 이 섹션과 세션 시작 안내에 "묶음 규칙을 건 경로는 계속 묶음 계정으로 돈다"고 알립니다. 활성 계정이 묶음 안으로 돌아오면 안내가 사라집니다.
- **적용 범위**: 규칙 폴더와 그 아래 모든 폴더, 그리고 규칙 폴더 안 저장소의 git worktree(규칙 밖에 만든 것도)와 그 하위 폴더입니다. worktree는 `git rev-parse --git-common-dir`의 부모(원본 저장소)에 `--show-prefix`를 붙인 경로로 판정합니다. 이름만 비슷한 형제 폴더(`work`과 `work2`)는 걸리지 않습니다.
- **우선순위**: ① `CLAUDE_CONFIG_DIR`를 직접 준 실행은 바꾸지 않습니다(묶음 규칙은 위 "직접 준 값"을 따릅니다). Orca가 넣은 값(`ORCA_CLAUDE_INJECTED_CONFIG_DIR`와 같은 값)과 자체 계정 제공자 shim이 넣은 값(`HM_ACCOUNT_LOCAL_INJECTED`)만 규칙으로 덮을 수 있고(묶음 규칙에서 Orca가 넣은 구성원 폴더는 위 "직접 준 값"처럼 유지), 그 밖의 비어 있지 않은 값은 직접 준 것으로 봅니다. ② 여러 규칙이 걸리면 가장 긴 폴더의 규칙이 이깁니다. macOS에서는 폴더 경로의 (ASCII) 대소문자를 가리지 않고 비교합니다. ③ 규칙이 자동 전환이 고른 계정(Orca 선택·자체 제공자 현재 계정)보다 우선합니다. ④ 걸리는 규칙이 없으면 지금과 같습니다.
- **상태**: 규칙마다 풀린 계정, "계정을 찾지 못함", "다시 로그인 필요"를 보입니다. 규칙에 걸린 폴더에서 규칙 계정(묶음이면 구성원 전부)을 쓸 수 없으면(찾지 못함·다시 로그인 필요·캐시한 계정 폴더가 사라짐) shim은 활성 계정으로 실행하지 않고, 이유와 해결 방법(그 계정에 다시 로그인하거나 규칙 고치기)을 stderr에 낸 뒤 종료 코드 1로 끝납니다. 이 동안 보드 이 섹션과 세션 시작 안내에 "고정 계정을 쓸 수 없음"과 그 규칙 폴더를 알리고, 규칙이 다시 풀리면 안내가 사라집니다. 직접 준 `CLAUDE_CONFIG_DIR`(우선순위 ①)는 그대로 실행하므로 그 계정 폴더를 직접 지정해 다시 로그인할 수 있습니다. 계정 목록을 읽지 못하면 마지막 캐시를 따릅니다.
- **동작 방식**: 켜면 claude 실행 연결(PATH shim) `~/.ai-harness/account-pin/bin/claude`를 만들고 셸 rc에 `# >>> ai-harness account-pin >>>` 표식 블록을 덧붙입니다(rc 위치는 자체 계정 제공자와 같은 규칙). 새 터미널부터 적용됩니다. shim은 실행마다 캐시 `~/.ai-harness/account-pin/homes.tsv`(`폴더<TAB>계정 폴더`, 묶음 규칙은 지금 고른 계정 폴더)와 묶음 규칙이 있으면 `groups.tsv`(구성원 폴더)·`fallback.tsv`(경고할 규칙), 쓸 수 없는 규칙이 있으면 `blocked.tsv`(`폴더<TAB>상태`)만 읽고, 규칙이 있을 때만 git을 한 번 부릅니다. 묶음을 실행 때 다시 풀지 않습니다. 캐시는 보드에서 저장하거나 이 섹션을 열 때, 자동 전환 실행기가 돌 때(활성 계정 감지·전환 때), `python3 <플러그인>/scripts/board/account_pin.py resolve`를 실행할 때 다시 씁니다. 자체 계정 제공자와 함께 설치해도 서로의 rc 블록을 건드리지 않고, PATH 순서와 상관없이 고정 판정이 먼저 돕니다.
- **자동 전환 재개**: 세션 폴더(원본 저장소 기준 경로 포함)가 단일 계정 규칙에 걸리고 그 세션의 계정 폴더가 규칙 계정이면 "전환 뒤 끊긴 세션 재개"를 보내지 않고 이력에 "폴더에 고정된 계정 세션"으로 남깁니다. 묶음 규칙은 전환을 따라가므로 그 폴더 세션도 다른 세션과 같이 재개합니다. 이미 떠 있는 세션의 계정은 바꾸지 않습니다.
- **셸 함수·alias**: 새 셸에서 `claude`가 이 shim이 아닌 셸 함수·alias·다른 shim으로 풀리면 보드에 경고를 보입니다. 그 설정은 건드리지 않습니다.
- **개인 셸 함수에서 옮기기**: rc에 `claude() { … CLAUDE_CONFIG_DIR=… command claude "$@"; }`처럼 폴더별로 계정을 고르는 함수를 두고 있었다면, 같은 폴더·계정을 규칙으로 저장하고 켠 뒤 rc에서 그 함수를 지우고 새 터미널을 엽니다. 함수가 남아 있으면 shim보다 먼저 불려 경고가 보입니다.
- **끄기·제거**: 보드에서 끄거나 `bash <플러그인>/scripts/account-pin.sh uninstall`을 실행하면 rc 표식 블록만 정확히 지우고(rc가 링크면 링크를 지킴, 설치 때 새로 만든 rc면 지움) shim과 캐시를 지웁니다. 규칙 목록은 꺼짐으로 남겨 다시 켤 때 씁니다. `install`·`status`도 같은 스크립트입니다. 자체 계정 제공자와 함께 썼다면 나중에 설치한 쪽부터 지우면 rc가 설치 전과 바이트 그대로 돌아옵니다.
- 테스트 이음매: `HM_ACCOUNT_PIN_RC`(rc 파일), `HM_ACCOUNT_PIN_SHELL`(`type claude`를 확인할 셸, 기본 `$SHELL`), `HM_ACCOUNT_PIN_CASEFOLD`(`1`이면 경로 대소문자를 접고 `0`이면 가림, 기본은 macOS에서 `1`). `HM_ACCOUNT_PIN_PATH`는 무인 실행이 넘기는 원본 저장소 경로(shim의 세 번째 후보)입니다.

<a id="repo-kind"></a>

## 저장소 종류 (`harness.json`)

정책 문서를 담는 기획 저장소와, 그 정책을 따르는 코드 저장소를 `.ai-harness/harness.json`의 선택 필드로 표시합니다. 필드가 없으면 코드 저장소이고 지금과 똑같이 동작합니다.

```json
// 기획 저장소
"kind": "product",
"code_paths": ["prototype/**", "tools/"],
"code_repos": "workspace"

// 코드 저장소
"product_repo": { "path": "../acme-product", "policy_glob": "policies/**/*.md", "branch": "same-as-code" }

// 두 종류 공통(선택): 디자인 시스템 위치
"design_system": { "rules": "product_repo:design-system/rules.md", "package": "@acme/ui", "tokens": ["src/tokens.css"] }

// 한 저장소가 여러 제품 표면을 다루면(선택): 표면별 규칙·토큰 모드·메뉴·화면 폭
"design_system": {
  "rules": "docs/design-system.md", "package": "@acme/ui", "tokens": ["src/tokens.css"],
  "surfaces": [
    { "id": "admin", "label": "관리자", "aliases": ["backoffice", "어드민"], "rules": "docs/admin.md",
      "package": "@acme/admin-ui", "tokens_mode": "admin", "menu": "prototypes/menu/admin.json", "viewport": "1440x900" },
    { "id": "customer", "label": "고객", "tokens_mode": "light" }
  ]
}

// 두 종류 공통(선택): UX 라이팅 규칙 문서 위치
"ux_writing": { "rules": "product_repo:ux-writing/b2b.md" }

// 두 종류 공통(선택): 저장소 안 스킬 규칙 문서 폴더
"skill_rules": { "dir": "docs/skill-rules" }

// 두 종류 공통(선택): Claude 진입점 위치
"entrypoints": { "claude": "none" }

// 두 종류 공통(선택): 같은 계약을 쓰는 다른 저장소
"related_repos": [{ "name": "acme-api", "path": "../acme-api", "contract_paths": ["src/main/java/com/acme/api/dto"] }]

// 두 종류 공통(선택): 의도된 구성으로 인정한 프레임워크 함정
"framework_traps": { "acknowledged": [{ "id": "chained-transaction-manager", "reason": "여러 데이터소스를 한 트랜잭션으로 묶는 의도된 구성" }] }
```

| 필드 | 어느 저장소 | 값 |
|---|---|---|
| `kind` | 모두 | `"code"`(생략 시 기본) \| `"product"` |
| `code_paths` | `kind:"product"`만 | 코드 규칙을 적용할 경로의 글롭 배열. 빈 문자열·절대 경로·`..` 세그먼트는 쓸 수 없습니다. 맞지 않는 경로는 기획 규칙 대상입니다 |
| `code_repos` | `kind:"product"`만 | `"workspace"`(workspace 멤버 목록) 또는 경로 배열 |
| `product` | `kind:"product"`만 | 기획 저장소 설정(#766): `policy_glob`(필수), `template`·`issue_key`(ERE)·`branch_rule`·`doc_protection`(`{branches, owners}`)·`guards`(`template-check`·`commit-issue-key`·`protected-push`의 부분집합, 생략은 `[]` — 모두 꺼짐). 켠 가드는 필요한 필드(`template`·`issue_key`·`doc_protection.branches`·`owners`)가 있어야 합니다. `node_skills`(#798, `{policy_apply, story}`, 둘 다 선택)는 기획 그래프의 `policy_apply`(기본 `policy-sync`)·`story`(기본 `dev-request`) 노드가 쓸 스킬 이름을 바꿉니다. 값은 스킬 이름 하나이거나 `"<스킬> <인자>"`(#1294, 예: `"issue story-sync"` — 첫 단어가 스킬, 나머지가 그 스킬에 줄 인자)입니다. 그래프 러너가 실행할 때 반영하고, 형식이 틀린 값은 러너가 무시하고 `harness-manifest.sh validate`가 알립니다. 이 필드는 러너가 실행할 때 노드 프롬프트에 적용되고, 그래프 파일(`product-plan-graph.json`)에는 기본값(`policy_apply=policy-sync`, `story=dev-request`)이 그대로 남습니다 |
| `product_repo` | 코드 저장소만 | `path`·`policy_glob`은 빈 문자열이 아닌 문자열로 필수, `branch`는 생략하면 `"same-as-code"`(현재 유일한 값) |
| `design_system` | 모두 | `rules`·`package`·`tokens`·`surfaces` 중 하나 이상을 가진 객체. `rules`는 디자인 규칙 문서의 상대 경로 또는 `product_repo:<기획 저장소 안 상대 경로>`(`product_repo`가 있는 코드 저장소만), `package`는 디자인 시스템 패키지 이름(빈 문자열 불가), `tokens`는 토큰 파일 상대 경로 또는 그 배열(`product_repo:` 접두어 불가). 경로에 앞의 `/`·`..` 세그먼트는 쓸 수 없습니다. `surfaces`(#1033, 선택)는 한 저장소가 다루는 제품 표면의 비어 있지 않은 배열이고, 항목은 `{id, label, aliases, rules, tokens_mode, package, menu, viewport}`입니다. `id`만 필수이고 겹칠 수 없습니다. `rules`는 최상위 `rules`와 같은 규칙, `label`·`tokens_mode`·`package`·`viewport`는 비어 있지 않은 문자열, `aliases`는 비어 있지 않은 문자열 배열, `menu`는 저장소 안 메뉴 데이터 파일(JSON)의 상대 경로입니다(`product_repo:` 접두어 불가, 파일 내용은 검사하지 않음). 빠진 `rules`·`package`는 최상위 값을 물려받고, `tokens`는 표면마다 두지 않고 늘 최상위 값을 씁니다(같은 토큰 파일을 `tokens_mode`로 전환) |
| `ux_writing` | 모두 | UX 라이팅 규칙 문서 위치(#445). `rules`가 꼭 있는 객체이고, `rules` 규칙은 `design_system.rules`와 같습니다 — 상대 경로 또는 `product_repo:<기획 저장소 안 상대 경로>`(`product_repo`가 있는 코드 저장소만), 빈 값·앞의 `/`·`..` 세그먼트는 쓸 수 없습니다. 생략하면 `.ai-harness/docs/ux-writing.md`입니다 |
| `skill_rules` | 모두 | 저장소 안 스킬 규칙 문서 폴더(#1224). `dir`이 꼭 있는 객체이고, `dir`은 저장소 기준 상대 경로입니다(빈 값·앞의 `/`·`..` 세그먼트·`product_repo:` 접두어 불가). 생략하면 `.ai-harness/docs/skill-rules`이고, 파일은 `<폴더>/<스킬>.md`입니다. `/harness-init`·sync는 이 필드를 쓰지 않고 보존합니다 |
| `entrypoints` | 모두 | 하네스 진입점 출력 위치(#799). `{claude: ".claude/commands" \| "none"}` — 생략하거나 `".claude/commands"`면 지금과 같고, `"none"`이면 Claude 진입점(`.claude/commands/*.md`, `/implement-feature` 등)을 만들지 않습니다. 다른 키(`codex` 등)·값은 `validate` 위반입니다 |
| `related_repos` | 모두 | 같은 계약(API·DTO·메시지·DB)을 쓰는 다른 저장소 목록(#970). 원소는 `{name, path, contract_paths}` 객체이고, `name`·`path`는 빈 문자열이 아닌 문자열로 필수, `name`은 겹칠 수 없습니다. `contract_paths`는 선택이고 그 저장소 안 상대 경로 배열입니다(빈 값·앞의 `/`·`..` 세그먼트 불가) |
| `framework_traps` | 모두 | 의도된 구성으로 인정한 프레임워크 함정(#1008). `{acknowledged: [{id, reason}]}` — `id`는 함정 정의 폴더(`scripts/framework-traps/<id>.json`, `HM_FRAMEWORK_TRAPS_DIR`로 바꿀 수 있음)에 있는 이름이어야 하고 겹칠 수 없으며, `reason`은 공백만이 아닌 문자열로 필수입니다. 인정된 함정은 `--sync` 계획이 `framework_trap`으로 제안하지 않고 `acknowledged_traps`에 사유와 함께 보고합니다(보고 표에는 `인정됨(<사유>)`). 이 구성을 바꾸는 변경을 잡는 reviewer 체크는 사람이 둘 수 있고 sync는 그것을 위반으로 보지 않습니다. `/harness-init`·sync는 이 필드를 쓰지 않고 보존합니다 |

- **글롭**: bash 셸 글롭으로 맞춥니다. `*`가 `/`도 넘고(`**`는 `*`와 같습니다), 패턴이 디렉터리(`tools` 또는 `tools/`)면 그 아래 전부가 맞습니다. 경로 앞의 `./`는 떼고 봅니다.
- **`--root` 기본값**: `scripts/harness-manifest.sh`의 모든 하위 명령에서 `--root`는 선택입니다. 생략하면 현재 git 저장소 루트(`git rev-parse --show-toplevel`, 링크된 worktree 안이면 그 worktree 루트)를 쓰고, git 저장소 밖이면 현재 디렉터리를 씁니다(#1059).
- **검증·판정**: `scripts/harness-manifest.sh validate --root <저장소>`는 위반마다 stderr에 `harness.json: <필드>: <이유>` 한 줄을 내고 exit 1, 없으면 아무것도 내지 않고 exit 0입니다. `kind --root <저장소>`는 `code`|`product`, `classify --root <저장소> --path <상대 경로>`는 `code`|`policy`를 냅니다. 이 셋은 형식만 보며 `code_repos`·`product_repo.path`가 실제로 있는지는 보지 않습니다.
- **기획 저장소 연결 읽기**: `scripts/harness-manifest.sh product-repo --root <저장소>`는 `product_repo`가 있으면 `path`·`policy_glob`·`branch`(생략 시 `same-as-code`) 세 줄을 내고, 없거나 기획 저장소면 아무것도 내지 않습니다(exit 0). 상대 `path`는 저장소 루트 기준이고, 거기서 못 찾으면 메인 worktree 루트 기준으로 한 번 더 찾습니다(링크된 git worktree에서 작업할 때, #955). `path` 줄은 적힌 값 그대로이고, 메인 worktree 기준으로 찾았을 때만 찾은 절대 경로입니다. 두 곳 모두 이 PC에 없거나 git 저장소가 아니면 stderr에 `harness.json: product_repo.path: ...` 경고 한 줄만 내고 exit 0으로 진행합니다. manifest가 잘못되면 `validate`와 같은 위반으로 exit 1입니다.
- **기획 저장소 찾기**: `scripts/harness-manifest.sh product-root --root <폴더>`는 기획 스킬이 `<product>`(기획 저장소 루트)를 정하는 한 곳입니다(#1288). 기획 저장소의 절대 경로를 한 줄에 하나씩 냅니다 — `<폴더>`가 `kind: "product"` 저장소이거나 manifest 없이 기본 규칙 폴더(`.ai-harness/docs/skill-rules/`)에 `*.md`를 둔 저장소면 그 폴더, manifest 없는 workspace 루트(`.ai-harness/workspace.json`의 `kind`가 `"workspace"`)면 `members[]` 중 `kind: "product"` 멤버마다(manifest 순서, `kind`가 없는 옛 멤버는 멤버 자신을 같은 기준으로 판정)입니다. 이 PC에 없는 멤버는 stderr 경고 한 줄 뒤 건너뜁니다. 그 밖(코드 저장소 등)이면 아무것도 내지 않고 exit 0이며, 코드 저장소의 연결은 위 `product-repo`가 맡습니다. manifest가 잘못되면 exit 1, `--skill`·`--path`·`--surface`를 함께 주면 usage와 exit 2입니다. 스킬은 한 줄이면 그 경로, 여러 줄이면 사람에게 고르게 하고, workspace 루트에서 멤버로 진행할 때는 그 멤버의 `AGENTS.md`(`CLAUDE.md`)와 규칙 문서를 그 저장소 세션과 똑같이 따르며 쓰기는 멤버 worktree의 작업 브랜치에서 합니다.
- **다른 저장소 읽기**: `scripts/harness-manifest.sh related-repos --root <저장소>`는 `related_repos`의 저장소마다 `repo<TAB><name><TAB><path>` 줄과 이어서 `contract<TAB><name><TAB><contract_path>` 줄을 냅니다. `path`는 `product-repo`와 같은 규칙(절대 경로, 저장소 루트 기준, 못 찾으면 메인 worktree 루트 기준이고 그때만 찾은 절대 경로)으로 해석합니다. 이 PC에 git 저장소로 없는 저장소는 stdout에 내지 않고 stderr에 `harness.json: related_repos.path: <path> is not a git repository on this machine (checked …); continuing without <name>` 한 줄을 낸 뒤 exit 0으로 진행합니다. 필드가 없으면 아무것도 내지 않고(exit 0), manifest가 잘못되면 `validate`와 같은 위반으로 exit 1입니다. 리뷰어(reviewer 페르소나의 "경계 밖 영향" 절)는 이 경로에서 `contract_paths`를 `git -C <path> show <ref>:<file>`로 읽기만 합니다 — 체크아웃·쓰기는 하지 않습니다. `related_repos`가 없거나 경로가 이 PC에 없으면 다른 저장소 위험을 `unproven`으로 표시합니다. `/harness-init`·sync는 이 필드를 묻거나 쓰지 않고 보존하며, sync는 `validate` 위반만 보고합니다.
- **디자인 시스템 위치 읽기**: `scripts/harness-manifest.sh design-system --root <저장소>`는 `design_system`이 있으면 탭으로 구분한 줄을 냅니다 — `rules<TAB>repo<TAB><경로>` 또는 `rules<TAB>product_repo<TAB><기획 저장소 안 경로>`, `package<TAB><이름>`, `tokens<TAB><경로>`(배열이면 원소마다 한 줄). 없으면 아무것도 내지 않습니다(exit 0). `rules`가 `product_repo:`이고 기획 저장소를 `product-repo`와 같은 규칙(저장소 루트 기준, 없으면 메인 worktree 루트 기준)으로 찾지 못하면 같은 `harness.json: product_repo.path: ...` 경고 한 줄만 내고 exit 0으로 진행합니다. 기획 저장소 안 규칙 문서는 `product_repo`의 `branch` 규칙(같은 이름 브랜치, 없으면 기본 브랜치)으로 `git -C <product> show <branch>:<path>`로 읽기만 합니다.
  - `design-system --root <저장소> --surface <id>`는 그 표면의 상속을 풀어 같은 `rules`·`package`·`tokens` 줄을 같은 순서로 내고, 값이 있으면 `tokens_mode<TAB><모드>`·`menu<TAB><경로>`·`viewport<TAB><폭>` 줄을 덧붙입니다. `product_repo:` 경고는 상속을 푼 `rules` 기준입니다. 없는 id면 stderr에 `harness.json: design_system.surfaces: unknown surface "<id>"`를 내고 exit 1, `--surface`를 다른 명령에 붙이거나 값을 비우면 usage와 exit 2입니다. `--surface` 없는 `design-system`은 `surfaces`가 있어도 최상위 값만 내서 출력이 그대로입니다.
  - `scripts/harness-manifest.sh design-surfaces --root <저장소>`는 표면마다 `id<TAB>label<TAB>aliases` 한 줄을 냅니다(aliases는 쉼표로 잇고 없으면 빈 칸, label이 없으면 빈 칸). `surfaces`가 없으면 아무것도 내지 않습니다(exit 0).
  - **메뉴 데이터 파일**(`menu`) 형식은 아래와 같습니다. `label`은 메뉴에 보이는 이름, `link`는 링크 이름(자리 표시 페이지와 화면 이름으로 씀), `children`은 선택이고 한 단계 하위 항목입니다.

    ```json
    { "items": [ { "label": "주문", "link": "orders", "children": [ { "label": "주문 목록", "link": "orders-list" } ] } ] }
    ```
- **디자인 스킬이 읽는 순서**: design-audit·design-screen·design-system-builder는 규칙 문서를 사용자가 준 경로 → `design_system.rules` → `ui.md`·`frontend.md`의 `## 디자인 점검` → `docs/design-system.md`·`DESIGN.md` 순서로 찾고, `tokens`·`package`를 토큰 파일과 공유 컴포넌트를 찾을 위치로 씁니다(`package`는 설치된 의존성, 예: `node_modules/<package>`). manifest와 `## 디자인 점검`의 경로가 다르면 manifest를 쓰고 그 차이를 보고합니다. 기획 저장소가 없다는 경고가 나면 다음 단계로 내려가고 보고서에 적습니다. design-system-builder는 기획 저장소 안 규칙 문서와 `package`를 고치지 않고 변경안을 인계로 남깁니다. `design_system`이 없으면 지금과 같습니다.
  - **표면 판별**: `surfaces`가 있으면 design-screen은 `design-surfaces` 줄의 `label`·`aliases`(와 `id`)로 요청에서 표면을 고르고, 맞는 표면이 없거나 여럿이면 한 번 묻습니다. 고른 표면의 `design-system --surface <id>` 값으로 규칙 문서(`rules`)·토큰 적용(`tokens_mode`, 예: 루트의 `data-mode`)·틀(`package`·`viewport`)을 정하고, 보고서에 표면을 적으며, 다른 표면의 규칙·토큰·틀을 섞지 않습니다. `/prototype-kit`은 표면과 메뉴를 manifest `surfaces`(`menu` 데이터 파일) → `/setup` 팀 규칙 → PRD·사용자 순서로 찾고 쓴 출처를 보고서에 적습니다. `surfaces`가 없으면 두 스킬 모두 지금 경로 그대로입니다.
- **UX 라이팅 규칙 위치 읽기**: `scripts/harness-manifest.sh ux-writing --root <저장소>`는 `ux_writing`이 있으면 `rules<TAB>repo<TAB><경로>` 또는 `rules<TAB>product_repo<TAB><기획 저장소 안 경로>` 한 줄을 내고, 없으면 아무것도 내지 않습니다(exit 0, 기본 경로는 소비처가 정합니다). 기획 저장소를 찾는 규칙(저장소 루트 기준, 없으면 메인 worktree 루트 기준)과 못 찾았을 때의 경고는 `design-system`과 같습니다. `ux-writing-lint.py`도 `product-repo`의 `path` 줄로 기획 저장소를 찾습니다.
- **UX 라이팅 규칙을 읽는 순서**: `scripts/ux-writing-lint.py check`는 `--doc`을 주면 그 경로만 씁니다. 없으면 `ux_writing.rules` → 기본 `.ai-harness/docs/ux-writing.md` 순서입니다. `product_repo:` 문서는 기획 저장소의 같은 이름 브랜치(`origin` 먼저) → 코드 저장소 기준 브랜치와 같은 이름의 브랜치(upstream 추적 설정, 없으면 러너와 같은 갈라진 브랜치 판정 — `develop`·`origin/HEAD` 대상·`main`·`master`·`origin/release/*`·`origin/hotfix/*` 중 가장 가까운 것, #1009) → 기본 브랜치(`origin/HEAD`, 없으면 `HEAD`) 순서로 `git -C <product> show <ref>:<경로>`로 읽기만 하고, 읽은 ref를 출력(`규칙 문서: product_repo:<경로> @ <ref>`, `--json`의 `doc`, 미채점 메시지)에 남깁니다. 기획 저장소가 이 PC에 없으면 로컬 기본 경로 문서로 판정하고, 그것도 없으면 미채점(exit 3)입니다. 기획 저장소는 있는데 그 ref에 문서가 없어도 미채점입니다. 기획 저장소 정본과 로컬 기본 경로 복사본이 함께 있으면 공통 절(말투·원칙·용어집·금지 표현 절 전체와 문체 절의 종결 어미: 줄)이 다를 때 stderr에 경고 한 줄을 내고, 판정은 정본으로 합니다. `ux-writing-audit`·`ux-writing-builder`도 같은 순서를 따르고, builder는 기획 저장소 정본을 쓰는 코드 저장소에 문서나 복사본을 만들지 않고 변경안을 기획 저장소로 인계합니다. 기획 저장소 한 곳에 서비스별 문서(예: `ux-writing/b2b.md`·`ux-writing/b2c.md`)를 두고 코드 저장소마다 하나를 고를 수 있습니다. manifest의 `ux_writing`이 잘못되면 린터는 위반 줄을 stderr에 내고 exit 2입니다.
- <a id="skill-rules"></a>**저장소 안 스킬 규칙(#1224)**: 팀의 정책 경로·양식·식별자 형식·브랜치 갈래 같은 규칙을 저장소 안 `.ai-harness/docs/skill-rules/<스킬>.md`(폴더는 `skill_rules.dir`)에 두면, 개인 설정을 하지 않은 사람도 같은 규칙으로 답을 받습니다.
  - **대상**: `/policy-lookup`·`/policy-sync`·`/policy-code-check`·`/decision-needed`·`/dev-request`·`/testcase-write`·`/meeting-notes`·`/catalog`·`/plan-start`·`/persona-ux-check`·`/qa-board`와 `/issue` story-sync는 기획 저장소의 문서를, `/qa`는 현재 저장소의 문서를 읽습니다. `/setup team`으로 가져오는 팀 규칙의 대상은 여기에 `/prototype-kit`과 카탈로그 스킬을 더한 것입니다.
  - **우선순위**: 값마다 개인 블록 > 저장소 규칙 > 팀 블록 > 스킬 기본값입니다. 개인 블록은 `~/.ai-harness/skills/<스킬>.md`의 `ai-harness:team-rules` 마커 밖, 팀 블록은 마커 안입니다. 규칙 문서를 읽은 스킬은 그 경로와 저장소의 현재 브랜치를 답에 적습니다. 규칙 문서가 없으면 동작은 전과 같습니다.
  - **경계**: 규칙 문서는 스킬 본문의 "바꿀 수 있는 것"(양식·저장 위치·식별자 형식·브랜치 갈래·검사/수집 스크립트 경로 중 해당하는 것)만 바꿉니다. 읽기 전용, 쓰기 전 확인, 운영 브랜치 쓰기 금지, 커밋 금지는 바꿀 수 없습니다. 스크립트는 저장소 안 상대 경로만 받고 사용자 확인 뒤 실행합니다.
  - **미정 항목 위치(#1226)**: `/policy-sync`가 정해지지 않은 내용을 둘 곳을 규칙 문서 `policy-sync.md`에서 정합니다. 정하지 않으면 정책 본문에 `미정`으로 적습니다. 문서를 지정하면 그 문서에 대상 절·질문·출처를 모으고, 정책 본문에는 표기를 남기지 않습니다. 경로는 기획 저장소 안 상대 경로만 받고(앞 `/`·`..` 금지), 잘못되면 본문에 적지 않고 멈춰 알립니다. 예:

    ```markdown
    ## 미정 항목

    - 미정 항목은 `docs/undecided.md`에 적는다. 정책 본문에는 정해진 것만 둔다.
    ```
  - **기본 모드·리포트 기록 위치(#1229)**: `/plan-start`의 기본 모드(`runner` 또는 `conversation`)를 규칙 문서 `plan-start.md`에서 정합니다. 요청에서 사용자가 고른 모드가 먼저이고, 정하지 않으면 `runner`입니다. 대화 모드의 단계별 확인과 러너 모드의 두 승인 게이트는 규칙으로 끌 수 없습니다. `/persona-ux-check`는 리포트 양식과 리포트 기록 위치를 `persona-ux-check.md`에서 받습니다. 기록 위치는 기획 저장소 안 상대 경로만 받고(앞 `/`·`..` 금지, 잘못되면 쓰지 않고 멈춰 알림), 경로와 내용을 보인 뒤 사용자가 확인하면 새 리포트 파일 하나만 씁니다. 커밋하지 않고, 그 밖의 파일은 계속 읽기 전용입니다. 기록 위치가 없으면 답에만 냅니다.
  - **통합 브랜치**: `/policy-lookup`은 규칙이 통합 브랜치를 줄 때만 그 브랜치에서 바뀐 절을 운영 브랜치·모든 릴리즈 브랜치의 내용과 비교해, 어느 릴리즈에도 없는 변경을 "릴리즈 미배정(통합 브랜치에만 있음)"으로 답합니다.
  - `scripts/harness-manifest.sh skill-rules --skill <스킬> --root <저장소>`는 문서가 있으면 `rules<TAB>repo<TAB><저장소 기준 상대 경로>` 한 줄을 내고, 없으면 아무것도 내지 않습니다(둘 다 exit 0). 이 명령만 manifest가 없어도 기본 폴더로 동작합니다. manifest가 잘못되면 exit 1, `--skill`이 없거나 이름에 `a-z`·`0-9`·`-` 밖의 글자가 있으면 usage와 exit 2입니다.
  - `scripts/harness-manifest.sh product --root <저장소>`는 `product`의 `policy_glob`·`template`·`issue_key`·`branch_rule` 중 있는 것만 이 순서로 `<필드><TAB><값>` 줄로 냅니다(값은 원문 그대로). 코드 저장소면 아무것도 내지 않고 exit 0, manifest가 잘못되면 exit 1, 없으면 exit 2입니다. 스킬은 규칙 문서를 찾았는데 그 값이 없을 때만 이 값으로 채웁니다.
- `/harness-init`은 빌드 파일 없이 문서 폴더로 이뤄진 저장소(`scripts/product-scan.sh scan`의 `candidate:true`)를 기획 저장소 후보로 보이고, 사용자가 확정하면 인터뷰 답으로 `kind`·`code_paths`·`code_repos`·`product`를 씁니다. `product_repo`·`design_system`·`ux_writing`·`skill_rules`는 묻거나 쓰지 않고 그대로 보존합니다. sync는 이 필드를 바꾸지 않고 `validate` 위반을 보고만 하며, `kind`·`code_paths`로 관리 생성물을 거릅니다 — 기획 저장소는 `/product-plan`을 받고, 구현 워크플로(implement-feature·fix-bug·investigate·design-polish)는 `code_paths`가 있을 때만 받습니다. `kind`가 없는 코드 저장소의 sync 결과는 그대로입니다.
- **진입점 위치(`entrypoints`)**: 저장소의 `.claude-plugin/plugin.json` `commands`가 `.claude/commands`(또는 `.claude` 전체)를 플러그인으로 내보내면 `/harness-init`이 그 사실(`scripts/existing-assets.sh scan`의 `plugin_exports_claude_commands`)을 보고 진입점 위치를 묻습니다 — `.claude/commands`에 만들면 하네스 진입점이 플러그인 명령으로 함께 배포됩니다. "진입점 없음"을 고르면 manifest에 `"entrypoints": {"claude": "none"}`을 씁니다. 감지되지 않으면 묻지 않고 필드도 쓰지 않습니다. `"none"`이면:
  - `.claude/commands/*` 진입점을 만들지 않고, sync(`harness-sync-state.sh plan`)도 그 경로를 생성·갱신·drift(`approval_required`) 대상으로 보지 않습니다. 이전에 관리하던 진입점은 `orphaned`에 사유 `entrypoints_disabled`로 올라 사용자 확인 뒤 지우고 `forget`(또는 `exclude`)합니다.
  - AGENTS.md 워크플로 표는 Claude 진입점 대신 러너 직접 시작 명령(`bash .ai-harness/workflows/workflow-driver.sh start --workflow <feature|bug-fix|general|investigate|polish|review|plan> --request "<요청>"`, 릴리스는 `start --workflow release --version <x.y.z>`)을 싣습니다. sync의 AGENTS.md 등재 제안은 `/<워크플로>`나 `.ai-harness/workflows/<워크플로>.md`가 있으면 등재로 봅니다.
  - `entrypoints`는 init(인터뷰 답)만 쓰고 sync는 보존합니다. 위치를 바꾸려면 이 필드만 고치고 다음 sync의 orphan 정리를 따릅니다. Codex 진입점(`.agents/skills/*`)과 `.claude/agents`·`.claude/skills`는 영향받지 않습니다.
- **`product_repo`가 생성물에 주는 효과**: 코드 저장소에 `product_repo`가 있으면 `/harness-init`이 만드는 문서가 기획 저장소 정책을 원본으로 삼습니다. `product_repo`가 없으면 생성물은 지금과 같습니다.
- **`product_repo`가 러너에 주는 효과(#1004)**: feature·bug-fix 러너는 start 때 기획 저장소와 읽을 브랜치(같은 이름 브랜치, 없으면 런 기준 브랜치와 같은 이름의 브랜치(#1009), 없으면 `origin/HEAD` 기본 브랜치, 그것도 없으면 기획 저장소의 현재 브랜치)·커밋을 정해 Brief에 근거 정책 절(`policy_refs`: 파일·절 제목·브랜치·커밋, 또는 `none`과 한 줄 이유)을 요구하고, 비어 있으면 승인 전에 다시 요청합니다. review는 그 절과 diff의 값을 대조하고, 정책 쪽 변경이 필요하면 PR 본문의 `## 정책 변경 제안`으로 남깁니다. 기획 저장소가 이 PC에 없으면 그 사실만 Brief에 적고 진행합니다([워크플로](workflows.md) "근거 정책").
  - AGENTS.md Preflight: 작업 기능의 서비스 정책을 같은 이름 브랜치에서 먼저 읽습니다 — `git -C <product> show <branch>:<path>`(`<product>`는 `path`, `<path>`는 `policy_glob`에 맞는 정책 파일, `<branch>`는 현재 코드 브랜치 이름). 기획 저장소에 같은 이름 브랜치가 없으면 코드 저장소 기준 브랜치(upstream 추적 설정, 러너 런이면 런 기준 브랜치)와 같은 이름의 브랜치에서, 그것도 없으면 기획 저장소 기본 브랜치에서 읽고 읽은 브랜치를 남깁니다. 읽기만 하고 기획 저장소에 브랜치를 만들지 않습니다.
  - `domain.md`: 사용자에게 보이는 규칙·값은 적지 않고 정책 절을 가리키며, 구현(클래스·트랜잭션·처리 순서·키 형식)만 적습니다.
  - docs-updater: 코드 변경이 사용자에게 보이는 규칙을 바꾸면 정책 쪽 변경을 제안합니다. 정책 저장소에는 쓰지 않습니다.
  - `product-repo` 경고가 나면 init은 생성 보고에 경고만 싣고 진행합니다. sync는 그 경고와, 기존 AGENTS.md·`domain.md`·docs-updater에 위 문구가 없을 때의 개선 diff를 "보호 파일 후속 조치" 표에 제안만 하고 자동으로 고치지 않습니다(`--apply` 포함).
- **기획 스킬**: 플러그인 스킬 [`/policy-lookup`](skills.md#플러그인에-기본-제공)(정책 질문에 원문 위치와 운영·다음 릴리즈 브랜치 차이로 답함)·[`/policy-code-check`](skills.md#플러그인에-기본-제공)(정책 절마다 연결된 코드 저장소와 대조해 판정 표로 보고, 정책·코드 무수정)·[`/dev-request`](skills.md#플러그인에-기본-제공)(정책 절·PRD·화면·이슈를 코드 저장소 `/implement-feature` 인계문으로 만듦)는 이 절의 필드를 읽습니다. 기획 저장소는 `kind`·`code_repos`(`"workspace"`면 `workspace.json`의 `members[]`), 코드 저장소는 `product-repo` 출력(`path`·`policy_glob`)으로 서로를 찾고, 정책 경로·운영/릴리즈 브랜치 규칙·이슈 키 형식처럼 팀마다 다른 값은 `/setup` 팀 규칙에서 읽습니다. 둘 다 정책 경로를 주지 않으면 `classify`가 `policy`로 판정하는 `*.md`를 정책 문서로 봅니다.
- **기획 스킬 2차**: [`/plan-start`](skills.md#플러그인에-기본-제공)(plan 그래프 시작, 또는 러너 없는 대화 모드)·[`/policy-sync`](skills.md#플러그인에-기본-제공)(정책 변경안, 확인 뒤 작업 브랜치에만 씀)·[`/testcase-write`](skills.md#플러그인에-기본-제공)(출처 붙은 테스트 케이스)·[`/decision-needed`](skills.md#플러그인에-기본-제공)(결정 목록)·[`/meeting-notes`](skills.md#플러그인에-기본-제공)(회의록 정리)·[`/catalog`](skills.md#플러그인에-기본-제공)(기획 문서 색인)·[`/prototype-kit`](skills.md#플러그인에-기본-제공)(`code_paths` 아래 프로토타입 시작 폴더, `design_system` 토큰 사용)도 위와 같은 순서로 이 절의 필드와 `/setup` 팀 규칙을 읽습니다. [`/persona-ux-check`](skills.md#플러그인에-기본-제공)(페르소나별 UX 리포트, 캡처만 쓰는 캡처 모드)·[`/qa-board`](skills.md#플러그인에-기본-제공)(`/qa` 이슈 초안 → 등록된 티켓 단위 검증 보드, 트래커는 [`issue-source.sh`](#issue-source))는 어느 저장소에서나 `/qa` 흐름에서 이어지고, 페르소나·트래커 필드를 `/setup` 팀 규칙에서 읽습니다. 기존 스킬도 이어집니다: `/issue`는 PRD 스토리 카드에서 이슈를 만들고 본문을 맞추며(story-sync), `/design-screen`은 HTML 프로토타입 대상을, `/ux-writing-audit`은 기획 저장소 프로토타입 문구를 다룹니다.

<a id="auto-accept-keys"></a>

## 자동 수용 opt-in (`harness.json`)

`HM_APPROVAL=auto` 실행이 사람을 기다리는 두 게이트를 저장소가 기계 근거로 넘길 수 있게 하는 선택 키입니다. 둘 다 기본은 꺼짐이고, 키가 없으면 지금과 똑같이 멈춥니다. 러너는 `start` 때 읽어 실행의 `.policy`에 고정합니다(`baseline_accept_repair_scope`·`ui_accept_substitute`). 조건과 기록 위치는 [approval auto 게이트](automation.md#approval-auto-gates)에 있습니다(#1010).

```json
"baseline": { "accept_repair_scope": true },
"ui_review": { "accept_substitute": "storybook" }
```

- `baseline.accept_repair_scope`: boolean. `true`일 때만 켜집니다. repair에서 멈춘 실행의 `resume`이 repair 범위 안의 변경만 있으면 `--accept-changes`를 스스로 적용합니다.
- `ui_review.accept_substitute`: 받아들일 대체 렌더 종류. 문자열 하나 또는 문자열 배열이고, 빈 값·다른 타입은 꺼짐입니다. 그 종류의 대체 렌더가 차이 0이면 `ui_unverified` 대신 publish하고 PR 본문에 "실제 앱 미검증 범위"를 적습니다.
- `scripts/harness-manifest.sh validate`는 아직 이 두 키의 타입을 검사하지 않습니다. 틀린 타입은 러너가 꺼짐으로 봅니다.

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
{"source": "github", "exclude_labels": ["blocked", "wip"], "priority_labels": ["p0", "p1"], "state_labels": {"working": "in-progress", "needs-review": "in-review"}}
```

| 출처 | 키 |
|---|---|
| github | `repo`(생략하면 origin), `labels`·`authors`(후보를 거르는 허용 라벨·작성자, 비우면 거르지 않음), `state_label_prefix`(기본 `harness:`) |
| jira | `base_url`(생략하면 `JIRA_BASE_URL`. manifest에 둘 때는 `*.atlassian.net`이나 `JIRA_BASE_URL`과 같은 호스트만), `jql`(후보 검색 범위, candidates에 필수), `acceptance_field`(체크리스트 커스텀 필드, 선택. 설정하면 그 필드만 읽고, 생략하면 표시 이름이 `수용 기준`·`Acceptance`·`Acceptance Criteria`·`완료 기준`인 필드를 자동으로 찾는다 — 수용 기준 계열 먼저, 값이 없으면 `완료 기준`), `state_label_prefix`(기본 `harness-`) |
| command | `command`(저장소 루트 기준 상대 경로. `/`로 시작하거나 `..`가 들면 거부), `hosts`(이 호스트의 이슈 URL을 command로 보냄) |

[이슈 감시 큐](automation.md#issue-auto)의 라벨 설정은 세 출처 모두에 둘 수 있습니다(선택, 키가 없으면 기본값으로 동작). 개인 `HM_ISSUE_AUTO_*` 설정에는 없습니다.

| 키 | 기본값 | 형식 | 뜻 |
|---|---|---|---|
| `exclude_labels` | `["in-progress","in-review","blocked","needs-human"]` | 문자열 배열, `[]`이면 끔 | 이 라벨이 붙은 이슈는 큐에 넣지 않는다 |
| `priority_labels` | `["priority:high"]` | 문자열 배열, `[]`이면 우선순위 없음 | 앞일수록 먼저 꺼낸다. 같은 순위 안은 들어온 순서 |
| `state_labels` | 없음(모두 `<접두어><상태>`) | `{<상태>: <라벨>}` | 상태 라벨 이름 매핑. 지정하지 않은 상태는 `<접두어><상태>` |
| `area_labels` | 없음 | `{<라벨>: [<경로 접두어>, ...]}` | 이 라벨이 붙은 이슈의 예상 범위(겹침 미루기, `HM_ISSUE_AUTO_OVERLAP_MAX_TICKS`). 매핑이 없으면 라벨은 범위에 아무것도 더하지 않는다. 문자열이 아닌 값은 버린다 |

- 형식: 배열 원소와 매핑 값은 비어 있지 않고 쉼표가 없는 문자열이어야 합니다(`gh --add-label`이 쉼표로 나눕니다). `state_labels`의 키는 8개 상태 중 하나여야 하고, 실효 매핑(지정하지 않은 상태의 `<접두어><상태>` 포함)끼리 겹치거나 제어 라벨(`<접두어>auto`·`skip`·`retry`)과 같으면 안 됩니다. manifest는 `harness-manifest.sh validate`가 `harness.json: issue_source.<키>: <이유>`로 알리고(exit 1), 실행 때는 어댑터가 이긴 설정(개인 로컬이든 manifest든)을 같은 규칙으로 검사해 틀리면 모든 동작을 사유 한 줄과 exit 4로 멈춥니다.

- **후보(`candidates --since <ISO> [--by created|updated]`)** 는 `--by` 시각(기본 `created`)이 `--since` 이후인 이슈를 그 시각 오름차순으로 냅니다. GitHub는 검색어 `<by>:>=<since> sort:<by>-asc`로 **오름차순 앞 100건**만 받으므로, 더 있으면 부른 쪽이 커서를 그 페이지의 마지막 시각으로 옮겨 이어 읽습니다. Jira는 `ORDER BY <by> ASC`(페이지를 넘겨 끝까지)입니다. command 출처에는 `--by`를 넘기지 않습니다. 이슈 객체(`fetch`·`candidates`)에는 `created`·`updated`(UTC `YYYY-MM-DDTHH:MM:SSZ`, 없으면 빈 값)가 함께 옵니다. 작성자는 표시용 `author`와 바뀌지 않는 식별자 `author_id`(GitHub login, Jira 보고자 `accountId`, command는 출력의 `author_id`)로 함께 옵니다 — 허용 여부 판정에는 `author_id`를 씁니다.
- **상태(`set_state`)** 는 `queued`·`working`·`pr-open`·`done`·`needs-info`·`needs-decision`·`needs-review`·`failed` 8개입니다. 그 밖의 값은 exit 2입니다. 상태 라벨은 `state_labels[<상태>]`, 없으면 `<접두어><상태>`(GitHub `harness:working`, Jira `harness-working`) 하나만 남기고 다른 상태 라벨(8개 상태 각각의 매핑 이름과 `<접두어><상태>` 이름 모두)은 뗍니다. `queued`·`needs-info`로 바꿀 때는 제어 라벨 `<접두어>retry`도 뗍니다(재판정한 뒤 같은 이슈가 반복해 들어가거나 기준 요청 코멘트가 반복되지 않게). Jira `working`은 statusCategory가 진행 중(indeterminate)인 전환도 함께 합니다. `done`은 라벨만 붙이고 이슈를 닫지 않습니다. 이미 완료된 이슈(GitHub 닫힘, Jira 완료 category)는 `done`일 때만 상태 라벨을 `done` 하나로 맞추고(PR 병합으로 닫힌 이슈에 `needs-review`가 남지 않게), 다른 상태로는 바꾸지 않습니다. GitHub는 붙일 상태 라벨이 저장소에 없으면 붙이기 전에 그 라벨을 만듭니다(`gh label create`, 라벨을 만들 권한이 필요). 이미 있는 라벨의 색·설명은 바꾸지 않습니다. Jira 라벨은 붙일 때 생기므로 따로 만들지 않습니다.
- **선행(`depends_on`)·`status <ref>`**: 이슈 객체(`fetch`·`candidates`)에 선행 이슈 참조 배열 `depends_on`이 옵니다 — GitHub는 본문의 `Depends on #N`·`Blocked by #N`(대소문자 무관, 중복 제거)을 `"#N"`으로, Jira는 이슈 링크 중 "is blocked by"인 이슈 키(candidates 요청 fields에 `issuelinks`를 넣습니다), command 출처는 `[]`입니다. `status <ref>`는 `{"id","source","open":true|false}`를 냅니다(GitHub `gh issue view --json state`가 `CLOSED`면 닫힘, Jira statusCategory가 `done`이면 닫힘). 읽지 못하면(없는 이슈·권한) exit 3, command 출처는 지원하지 않아 exit 5입니다.
- **`close <ref>`**: GitHub 이슈가 열려 있으면 `gh issue close --reason completed`로 닫고 `{"closed":true}`, 이미 닫혔으면 부르지 않고 `{"closed":false,"reason":"already"}`를 냅니다. Jira·command 출처는 완료 전환이 조직 workflow마다 달라 지원하지 않습니다(exit 5). 이슈 감시 큐가 연결 PR 병합을 확인한 뒤 부릅니다 — 기준 브랜치가 기본 브랜치가 아니면 PR 본문의 `Closes #N`이 이슈를 닫지 않기 때문입니다.
- **Jira 자격증명**은 설정 파일에 두지 않습니다. `JIRA_BASE_URL`·`ATLASSIAN_USER`·`ATLASSIAN_API_TOKEN`을 프로세스 환경 → `~/.claude/settings.json`의 `env` → `~/.ai-harness/secrets.env`(`/setup`이 쓰는 파일) 순으로 찾습니다. GitHub는 `gh` 로그인을 씁니다.
- **command 계약**: `<command> <동작> <인자...>`를 저장소 루트에서 실행합니다. `fetch <id>`는 이슈 객체(`created`·`updated`가 있으면 UTC Z로 맞춤), `candidates --since <ISO>`·`comments <id> [--since <ISO>]`는 배열을 JSON으로 냅니다. 빠진 키는 빈 값으로 채웁니다. `set_state`·`comment`·`link_pr`은 종료 코드를 그대로 돌려줍니다. command 설정이면 URL이 아닌 ref는 모두 command로 갑니다.

- **본문·첨부(`body`·`set_body`·`attach`·`set_record`)**: `/issue story-sync`가 씁니다. command·monitor 출처는 넷 다 exit 5입니다.

  | 동작 | GitHub | Jira |
  |---|---|---|
  | `body <ref>` | 원문 본문과 본문 속 지문 기록 | REST v2 본문(wiki markup)·첨부 파일 이름·이슈 속성의 지문 기록 |
  | `set_body <ref> <파일>` | `gh issue edit --body-file` | REST v2 `PUT`(파일 내용은 wiki markup) |
  | `attach <ref> <파일>` | exit 5(첨부 API 없음) | 파일 첨부 |
  | `set_record <ref> <json 파일>` | exit 5(기록은 본문에 담음) | 이슈 속성 `ai-harness.story-sync` |

  `body`는 `{"id","source","url","body","attachments":[이름],"record":{…}|null}`을 냅니다. 본문을 평문으로 바꾸는 `fetch`와 달리 이미지 표기가 남습니다.

<a id="story-sync"></a>

### 스토리 카드 동기화 (`/issue story-sync`)

`skills/issue/scripts/story_sync.py`가 카드·이미지·첨부·정책의 지문과 마지막으로 올린 이슈 본문의 지문을 비교합니다. 바뀐 것이 없으면 쓰지 않고, 트래커에서 사람이 본문을 고쳤거나 올린 첨부를 지웠으면 덮지 않고 `conflict`로 멈춥니다. 지문은 GitHub 이슈 본문 마지막의 숨은 줄(`<!-- ai-harness:story-sync {...} -->`)이나 Jira 이슈 속성에 남고, 경로 대신 해시만 담습니다.

- **쓰기 전 확인**: `plan`이 바뀐 항목·본문 diff·보낼 쓰기와 `plan_id`를 내고, `apply --confirm <plan_id>`만 씁니다. 그 사이 이슈나 원본이 바뀌면 거부합니다.
- **이미지와 첨부**: Jira는 파일과 묶은 폴더(zip)를 올리고 본문에 넣습니다. 바뀐 파일은 새 이름으로 더하고 옛 첨부는 지우지 않습니다. GitHub는 첨부 API가 없어, 이슈 화면에 직접 올린 주소를 넣어야 합니다. 폴더를 묶을 때 심볼릭 링크, 점으로 시작하는 파일·폴더, `node_modules`는 뺍니다. 묶은 파일 안의 내용은 검사하지 않습니다.
- **본문 검사**: 로컬 절대 경로(`/Users/…`·`/home/…`·`C:\Users\…`), `file://`, localhost·루프백·사설 IP 링크는 늘 막습니다. 저장소가 더 막을 것은 [규칙 문서](#skill-rules)(`.ai-harness/docs/skill-rules/issue.md`)에 아래 울타리로 적습니다. 한 줄에 `<이름> <정규식>`이고 `#`으로 시작하는 줄은 설명입니다. 정규식이 틀리거나 규칙 파일이 없으면 올리지 않고 멈춥니다(exit 2).

  ````markdown
  ```story-sync-forbid
  # 공개 이슈에 싣지 않을 것
  internal-doc docs/internal/
  private-wiki https://wiki\.example\.com/
  ```
  ````

- **다른 검사 도구에서**: `python3 -I <플러그인>/skills/issue/scripts/story_sync.py check-body <파일> [--rules <규칙 문서>]... [--format json]`은 트래커를 부르지 않습니다. 위반이 있으면 줄 번호와 규칙 이름을 내고 exit 1입니다.

저장 위치를 바꾸려면 셸 프로파일에 설정합니다.

```bash
export HARNESS_METRICS_DIR="/custom/path"  # 기본: ~/.ai-harness
```
