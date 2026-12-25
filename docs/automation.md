# 자가학습과 자동화

[← README](../README.md)

<a id="self-learning"></a>

## 자가학습: 기록 → 분석 → 개선

### 자동으로 일어나는 일

| 시점 | hook | 하는 일 | 하지 않는 일 |
|---|---|---|---|
| 응답이 끝날 때마다 | `Stop` → `scripts/tick.sh` → `scripts/backfill-due.sh` | 마지막 회차가 10분(`HM_AUTO_INTERVAL_MINUTES`) 넘었는지만 확인(수 ms). 넘었으면 세션과 분리된 저우선순위 작업으로 backfill(수집, `HM_COLLECT_INTERVAL_MINUTES` 기본 60분마다)을 별도 레인으로 띄우고, 수집을 기다리지 않고 이슈 감시·자동 병합·이슈 PR 동기화 → 릴리스 정보 갱신, 같은 회차의 수집이 끝난 뒤 LLM 정리·자동 harvest sweep·자동 수정·릴리스 판정 | 세션을 막는 작업 |
| 세션 시작 | `SessionStart` → `scripts/session-start.sh` | 캐시된 릴리스 정보로 analysis batch·새 버전·버전 스큐·저장소 하네스 버전 차이·자동 적용 내역·이슈 감시의 결정 대기·오래 리뷰 없는 자동 수정 PR을 알림 (네트워크 조회 없음). 같은 저장소의 미완료 러너 실행을 모델 컨텍스트에 한 줄로 알림. 같은 `backfill-due.sh` 확인 | `/harvest` 실행, 플러그인 설치·업데이트 |

세션 시작 hook은 이어갈 러너 실행도 알립니다(#165). 세션의 cwd 저장소와 같은 저장소의 실행 — `state.json`의 `git_common_dir`이 같거나, `origin`이 비어 있지 않고 같거나, 두 값이 모두 없는 옛 실행이면 `repo`가 지금 체크아웃 경로와 같은 실행(식별자가 있는 실행은 `repo`를 보지 않습니다) — 중 끝나지 않았고 마지막 활동(`history`의 마지막 시각, 없으면 `started_at`)이 7일 안인 것을 고릅니다. 끝난 실행은 러너가 exit 0으로 끝내는 `done`·`fix_list`와 보드가 완료로 묶는 `abandoned`이고 알리지 않습니다. `waiting_approval`·`waiting_decision`·`stopped`·`incomplete`·`user_decision`·`invariant_violation` 등 사람이 확인하고 이어야 하는 멈춤은 알립니다. issue-auto 무인 실행(`policy.unattended`)은 같은 저장소여도 이슈 큐가 이어 가므로 알리지 않습니다. 현재 브랜치와 같은 `branch`의 실행이 먼저, 그다음 최근 활동 순으로 하나만 `ai-harness 미완료 러너 실행: run … · node … · status … · 남은 finding N개 · 이어가기: bash .ai-harness/workflows/workflow-driver.sh resume --run … --repo … --workflow …` 한 줄로 냅니다. `running`인데 기록된 러너 프로세스가 살아 있으면(`ps`와 같은 pid·시작 시각 판정) 이어가기 대신 `실행 중 — 끝날 때까지 기다리기: … wait --run …`을, 러너가 없으면 `status stale`로 바꿔 `resume`을 안내합니다. 이 줄은 사용자 알림(`systemMessage`)이 아니라 모델 컨텍스트(`hookSpecificOutput.additionalContext`)로 가서, 원본 체크아웃에서 연 새 세션이 다른 worktree에서 시작한 실행을 이어 갈 수 있습니다. 그 worktree가 지워졌으면 줄 끝에 `(worktree 경로 없음)`을 붙입니다. 실행 상태는 `HM_FEATURE_RUNS_DIR`(기본 `~/.ai-harness/runs`) 아래를 jq 한 번으로 훑고, 무인 세션(`HM_INTERNAL_SESSION=1`)·git 저장소 밖·실행이 없을 때는 아무것도 내지 않습니다.

수집은 세션 종료 hook에도, OS 스케줄러에도 기대지 않습니다. 종료 hook은 터미널·탭을 그냥 닫으면 실행되지 않아 실측 43%를 놓쳤고, launchd·cron·작업 스케줄러는 OS마다 따로 설치해야 합니다. 대신 Claude Code·Codex 공통 hook(세션 시작과 응답마다)이 주기를 확인하고, transcript 전체를 훑는 backfill이 유일한 수집 경로입니다. 며칠 이어지는 세션 하나만 켜 둬도 응답마다 확인하므로 주기대로 돕니다. 세션이 전혀 없으면 새로 쌓일 기록도 없습니다.

수집은 자기 lock(`~/.ai-harness/.backfill-collect.lock`)을 쥔 별도 레인으로 돕니다. 그래서 수집이 오래 걸려도 이슈 감시 큐·자동 병합·이슈 PR 동기화는 자기 주기에 돌고, 수집이 아직 도는 중이면 다음 회차는 수집만 건너뜁니다. 새로 회수된 세션이 필요한 정리(digest)·자동 harvest는 같은 회차의 수집이 끝난 뒤에 돌고, 다른 회차의 수집이 돌고 있던 회차는 건너뜁니다(그 회차가 자기 수집 뒤에 돕니다). 수집은 바뀌지 않은 세션을 파일마다 확인하지 않고, 수정 시각·크기를 한 번에 읽어 지난 회차 색인(`~/.ai-harness/.backfill-index`)과 묶어 비교합니다. transcript·서브에이전트가 갱신됐거나 추출기·이벤트 버전이 바뀌면 지금처럼 다시 추출합니다.

- **사용자 활동과 무관**: 수집과 LLM 단계(정리·자동 harvest·자동 수정·이슈 감시)는 사용자가 작업 중이어도 주기대로 돕니다. 무인 실행도 사용자와 같은 사용량 한도를 쓰므로, 쉬는 동안만 돌리려면 `HM_IDLE_MINUTES=<분>`을 두세요 — 그러면 최근 그 시간 동안 Claude·Codex 기록에 시각이 찍힌 줄(대화·도구 호출)이 남지 않을 때까지 최대 `HM_IDLE_WAIT_HOURS`(4)시간 기다렸다가 돕니다(열린 세션이 덧붙이는 시각 없는 줄 `last-prompt`·`cost-state`는 활동으로 보지 않음). 회차마다 돌았는지·넘긴 이유는 `~/.ai-harness/logs/schedule.jsonl`에 남습니다
- **종류별 실행 칸**: 무인 실행 lock은 자동 harvest·sync(`harvest-auto/running.lock`)와 이슈 감시(`issue-auto/running.lock`, 동시 실행 수를 늘리면 칸 2~5는 `issue-auto/running.<n>.lock`)로 나뉩니다. 자동 수정의 고치기는 이슈 감시 칸을 씁니다(전용 lock 없음). harvest·sync는 한 번에 하나씩, 이슈 감시는 `HM_ISSUE_AUTO_CONCURRENCY`(기본 1, 최대 5)개까지 돌고, 한 종류가 돌고 있어도 다른 종류는 기다리지 않습니다 — 기본값이면 최대 두 실행이 동시에 사용량 한도를 나눠 씁니다
- **사용량 한도 휴지**: 무인 실행(자동 harvest·sync·자동 수정·이슈 감시 중 어느 것이든)이 사용량 한도로 실패하면 세 종류 기록 중 가장 최근 한도 기록으로 판정해 LLM 단계를 쉽니다. [계정 자동 전환](configuration.md#account-switch)이 켜져 있고 쓸 수 있는 계정(계정이 둘 이상이고 그중 다시 로그인할 필요가 없고 사용량이 100% 미만인 계정)이 남아 있으면 쉬지 않습니다. 아니면 그 기록의 리셋 시각(`resets_at`)까지, 리셋 시각을 모르면 `HM_LLM_BACKOFF_HOURS`(5)시간 쉽니다. 이슈 감시는 러너가 한도 리셋을 기다리다 끝난 실행(워커 제한 시간으로 끝난 경우 포함)의 리셋 시각을 `finished` 기록과 처리 기록에 `resets_at`(ISO UTC)으로 남깁니다. harvest·자동 수정 기록에는 리셋 시각이 없어 `HM_LLM_BACKOFF_HOURS`를 씁니다
- **로그인 만료**: 무인 실행이 로그인 만료(`auth_expired`)로 실패하면 실패 횟수에 넣지 않고 같은 회차의 남은 LLM 실행을 멈춥니다. 보드 카드 한 장과 세션 시작 안내로 `claude auth login`(또는 무인 실행용 `claude setup-token` + `CLAUDE_CODE_OAUTH_TOKEN`)을 알리고, 다음 실행이 정상으로 돌면 사라집니다

`scripts/collect.sh`는 세션 1개를 즉시 수집하는 수동 진입점으로 남아 있습니다. 세션을 거의 열지 않는데도 정해진 시각에 돌리고 싶다면 OS 스케줄러(예: 10분마다)에 `HM_BACKFILL_FOREGROUND=1 <플러그인>/scripts/backfill-due.sh`를 등록할 수 있고, macOS는 `scripts/schedule.sh install`(선택 사항)이 이를 대신합니다.

### 언제 `/harvest`를 안내하나

기본적으로 아래 중 하나면 pending 세션을 analysis batch로 묶고 다음 세션 시작에 `/harvest`를 안내합니다.

- 세션 10개 누적
- 서로 다른 2개 이상 세션에서 사용자 교정 2개
- 서로 다른 2개 이상 세션에서 오류 5개, 가드 차단 3개, 권한 거부 3개 중 하나

한 batch는 최대 50개 세션입니다. 단, 트리거 판정은 전체 pending을 기준으로 하며 신호가 있는 세션을 우선 포함합니다. 분석 중 새로 종료된 세션은 다음 batch에 보존됩니다. 첫 알림을 놓치면 기본 24시간마다 다시 알립니다.

<a id="auto-apply"></a>

### workspace·전역 지침 자동 적용

팀이 공유하는 저장소는 draft PR로 사람이 머지하지만, workspace 루트 `AGENTS.md`와 전역 지침(`~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`)은 개인 소유라 자동 harvest가 직접 적용합니다(`HM_HARVEST_AUTO=1`일 때).

- **workspace**: workspace 루트에서 한 세션들의 batch를 같은 기준(2개 이상 세션에서 반복)으로 분석해 workspace `AGENTS.md`에 적용합니다. 끄려면 `HM_HARVEST_AUTO_WORKSPACE=0`
- **전역**: 7일(`HM_HARVEST_GLOBAL_DAYS`, 0이면 끔)마다 한 번 전체를 가로질러, **2개 이상 프로젝트·5개 이상 세션**에서 반복된 저장소 무관 실수(셸·도구 사용 습관)만 전역 지침에 넣습니다
- **안전장치**
  - 편집 도구 없이 `scripts/auto-apply.sh`로만 바꿉니다. 이 스크립트는 `<!-- ai-harness:auto:start -->` 블록 안의 규칙만 넣고 빼며, 블록 밖(직접 쓴 내용)은 건드리지 않습니다. 한 줄·400자·주석 금지로 입력을 제한합니다
  - 적용마다 이전 파일을 `~/.ai-harness/applied/`에 남기고, `auto-apply.sh revert --rule-id <id>`로 규칙 단위로 되돌립니다. `auto-apply.sh list --active`로 현재 규칙을 봅니다
  - 규칙마다 기대효과를 기록하고, 다음 실행이 적용 이후 재발 여부로 효과를 판정해 강화하거나 스스로 되돌립니다
  - 다음 세션 시작에 무엇을 적용·되돌렸는지 한 번 알립니다
  - 적용 전에 규칙 문구를 [독립 검토](#auto-harvest)에 넣고, 통과한 것만 적용합니다
  - 한 실행에 최대 2건, Claude Code로만 실행합니다

<a id="llm-digest"></a>

### LLM 세션 정리 (opt-in)

사용자 교정은 문구 규칙으로 줍지 않고 이 LLM 정리로만 판정합니다 — 문구 규칙은 표현이 조금만 달라도 놓쳤습니다. 끄면 교정 신호가 없습니다. `~/.ai-harness/config`에 `HM_DIGEST=1`을 두면 하루 한 번 도는 백그라운드 backfill 뒤에 `scripts/digest.sh`가 최근 세션을 저비용 모델(`HM_DIGEST_MODEL`, 기본 `haiku`)로 읽어 마찰을 `category / summary / evidence(원문 인용) / harness_fix / confidence`로 남깁니다.

- **대상**: 최근 14일(`HM_DIGEST_LOOKBACK_DAYS`), 3턴 이상, 끝난 지 30분 지난 세션을 최신순으로 하루 20개(`HM_DIGEST_DAILY_MAX`). 재개된 세션만 다시 정리합니다
- **입력**: 사용자 발화 전체(턴당 600자), 응답·도구 오류는 짧게 잘라 최대 4만 자. 실측 세션당 약 $0.003~0.01
- **신호**: medium 이상 finding 수가 큐의 `insights`가, 그중 `correction`이 `corrections`가 됩니다. 기본으로 여러 세션에 걸쳐 3건이면 batch를 만듭니다(`HM_HARVEST_INSIGHT_THRESHOLD`, `HM_HARVEST_INSIGHT_SESSION_THRESHOLD`)
- **사용**: `/harvest`가 `digest.sh show`로 batch 세션의 findings를 받아, 2개 이상 세션에서 반복되는 것만 개선 근거로 씁니다
- 정리 세션은 `HM_INTERNAL_SESSION=1`·`--no-session-persistence`로 실행돼 수집·알림 대상이 아닙니다. 기록은 `~/.ai-harness/digests/`
- **설치 전 일괄 정리**: `digest.sh baseline [--root <dir>] [--project <id>] [--at YYYY-MM-DD] [--days 30] [--max N] [--yes]`는 설치일 전 N일(기본 30) 세션을 한 번 정리해 `/harness-impact`의 설치 전 비교 근거(`no_baseline_digests`)를 채웁니다. 설치일은 `impact.sh compare`와 같은 순서로 정합니다. `--yes` 없이는 대상 세션 수·비용 상한(세션 수 × `HM_DIGEST_BUDGET_USD`)·transcript가 지워진 세션 수만 내고 LLM을 부르지 않습니다. 상한은 `--max`(기본 `HM_DIGEST_BASELINE_MAX`=50)이고 하루 상한(`HM_DIGEST_DAILY_MAX`)을 쓰지 않으며, `HM_DIGEST`가 꺼져 있어도 동작합니다. transcript 보관 기간(기본 30일)이 지나면 다시 만들 수 없습니다

<a id="auto-harvest"></a>

### 자동 harvest (opt-in)

`~/.ai-harness/config`에 `HM_HARVEST_AUTO=1`을 두면 정기 backfill이 끝날 때마다 analysis batch가 있는 프로젝트를 오래된 순으로 확인해(sweep, 한 번에 하나) `/harvest <프로젝트> --auto`를 세션과 분리된 headless 프로세스(`claude -p`, Codex 세션이면 `codex exec`)로 실행합니다.

- **대상**: `.ai-harness/harness.json`이 있는 git 저장소의, 교정·오류·차단·권한 거부 신호가 있는 batch만. 세션 수만 넘은 batch(`HM_HARVEST_AUTO_SESSIONS_ONLY=1`로 포함 가능)와 하네스가 없는 폴더·workspace의 batch는 기존처럼 알림으로 남깁니다. 세션 수만 넘어 건너뛴 batch도 그 뒤 교정·오류·차단·권한 거부·insights 신호가 기준을 넘으면 대기 세션 전체로 다시 판정해 새 batch로 실행합니다
- **에이전트**: 세션을 만든 도구와 무관하게 `claude`가 있으면 Claude Code로 실행합니다(`HM_HARVEST_AUTO_AGENT=auto|claude|codex`). Codex 샌드박스는 쓰기 허용 경로에서도 `.git`을 읽기 전용으로 두어 커밋·push를 할 수 없으므로, Codex로 돌면 분석·보고까지만 하고 batch를 사람에게 넘깁니다
- **무인 규칙**: 사용자에게 묻지 않습니다. worker가 origin 기본 브랜치 최신 커밋으로 작업 전용 worktree(`~/.ai-harness/harvest-auto/worktrees/`)를 만들고 그 안에서만 에이전트를 실행한 뒤 지웁니다 — 사용자 체크아웃은 건드릴 수 없습니다. 결과는 **draft PR**까지이며 `scripts/open-pr.sh`가 원격을 보고 GitHub(`gh`) 또는 Bitbucket Cloud(REST, `ATLASSIAN_USER`·`BITBUCKET_API_TOKEN`)로 엽니다. 확인이 필요한 분기나 PR을 열 수 없는 원격이면 batch를 소비하지 않고 끝내 수동 `/harvest`로 넘깁니다
- **독립 검토**: 반영 전에 읽기 전용 검토 에이전트(`agents/harvest-reviewer.md`)가 개선안만 보고 문구가 근거보다 넓은지·근거가 주장을 뒷받침하는지·저장소 규칙과 충돌하는지 판정합니다. 검사 개선안은 PR 본문 `## 검사 증명` 절에 과거 실수 커밋에서 실패한 출력·HEAD에서 통과한 출력·최근 관련 커밋 재실행 오탐 수가 모두 있고 오탐이 0일 때만 통과합니다. `revise`면 고쳐서 새 검토자에게 다시 넘기고(최대 2회), 끝까지 통과하지 못한 개선안은 뺍니다. 판정은 PR 본문 `## 독립 검토` 절에 남습니다. 이슈 키를 요구하는 저장소는 새 이슈를 만들지 않고 git 기록의 무이슈 관례 키(예: `NJ-00000`)로 브랜치·제목을 만듭니다
- **비용 제한**: batch당 1회, 하루 `HM_HARVEST_AUTO_DAILY_MAX`회(기본 2), 동시 1개, 실행당 `HM_HARVEST_AUTO_BUDGET_USD`(기본 5, `unlimited`면 상한 없음, sync와 공용, Claude만)
- **반복 실패 포기**: 같은 batch가 연속 3번(`HM_HARVEST_AUTO_MAX_FAILS`) 실패하면 포기하고(`skipped` 사유 `gave_up`), batch를 큐에서 풀어 그 세션을 검토 완료로 넘깁니다. 포기한 batch는 `review-history.jsonl`에 `review.outcome: "gave_up"`과 실패 횟수·마지막 실패 사유·시각으로 남고, 그 뒤 쌓인 세션은 다음 판정에서 새 batch로 다시 시도됩니다
- **사람에게 넘긴 batch 해제**: project batch가 `left_for_user`(확인이 필요한 분기 등)로 끝나면 같은 batch를 다시 돌리지 않고, `HM_HARVEST_AUTO_LEFT_RELEASE_HOURS`(기본 24)시간 뒤 다음 판정에서 큐에서 풉니다. 세션은 검토 완료로 넘어가고 `review-history.jsonl`에 `review.outcome: "left_for_user"`가 남아, 그 뒤 쌓인 세션이 새 batch로 다시 시도됩니다. 업데이트 전에 이미 `left_for_user`로 끝나 멈춘 batch도 같은 기준(그 실행이 끝난 시각)으로 풉니다
- **임시 clone 제외**: origin이 로컬 경로(`/`·`./`·`../`·`~`로 시작, `file://`, 저장소 루트 기준으로 있는 디렉터리)인 저장소와 `.claude/jobs/` 아래 저장소는 project harvest 저장소로 쓰지 않습니다. 그 밖의 scp형(`[user@]host:path`, ssh 설정 별칭 포함)·URL형(`git://`·`git+ssh://`·`ssh://`·`http(s)://` 등) origin은 원격으로 봅니다. 같은 프로젝트의 정상 저장소 기록이 있으면 그쪽에서 돌고, 없으면 batch를 소모하지 않고 건너뜁니다(`skipped` 사유 `temp_clone_repo`). origin이 없는 저장소는 그대로 씁니다
- **재귀 방지**: 자동 실행 세션은 `HM_HARVEST_RUNNING=1`·`HM_INTERNAL_SESSION=1`로 표시되어 그 안에서 다시 harvest를 띄우거나 수집되지 않습니다
- **무인 작업 clone 세션**: issue-auto·autofix·자동 harvest가 `HM_AUTO_WORKTREE_DIR`(기본 `~/.cache/ai-harness/worktrees`)에 만들었다 지운 clone의 세션은 폴더 이름(`issue-<키>-…`·`issue-verify-<키>-…`·`autofix-<키>-…`·`<키>-<시각>`)에 든 원본 프로젝트 키로 원본 프로젝트에 귀속합니다. 키가 해시로 줄어 원본을 알 수 없는 세션은 harvest 대상에서 뺍니다 — 임시 폴더 이름이 새 프로젝트로 batch를 만들지 않습니다
- **고아 batch**: 작업 경로가 지워졌고 같은 프로젝트의 살아 있는 하네스 저장소도 찾지 못한 batch는 sweep이 한 번 판정합니다. 원본 프로젝트로 되돌릴 수 있으면 그 큐로 합치고, 아니면 `orphaned`로 표시해(`skipped` 사유 `orphaned`) 다음 sweep부터 다시 훑지 않습니다. batch와 세션 기록은 지우지 않습니다. sweep이 자동으로 합치는 것은 지워진 무인 작업 clone뿐입니다. 이미 쌓인 고아 batch는 `scripts/harvest-auto.sh prune-orphans`로 목록을 보고(파일은 바꾸지 않음), `--apply`로 원본 큐에 합치거나 `~/.ai-harness/harvest-orphans/`로 옮깁니다(삭제하지 않음). 지워진 Orca 이슈 worktree(`<저장소>/<숫자>-<슬러그>`)에서 나와 옛 규칙으로 폴더 이름 그대로 귀속된 batch(`p-<숫자>-<저장소>` 큐)는 목록에 `merge:<저장소>`로 나오고 `--apply` 때만 저장소 큐로 합칩니다. harness.json·git으로 얻은 이름의 batch는 덮지 않습니다
- **제거도 개선입니다**: 없는 경로·명령을 가리키거나 코드와 모순되는 줄, 교정을 유발한 규칙, 여러 파일에 반복된 지시, 사용 0회 자산을 제거 후보로 봅니다("최근 재발 없음"은 제거 근거가 아닙니다). 무인 실행은 줄 단위 제거까지만 draft PR로 내고, 파일·관리 생성물 삭제는 사람에게 넘깁니다. 개인 지침 블록의 자동 규칙은 블록 밖에 같은 문구가 생기면(`auto-apply.sh duplicates`) 되돌립니다
- **검사 개선안**: 무인 실행은 대상 저장소의 검사·빌드를 돌릴 수 없어 검사 증명을 만들지 못합니다. 그래서 검사 개선안은 적용하지 않고 근거 커밋과 검사 초안만 보고합니다(PR이 열리면 본문 `## 사람이 할 검사 승격` 절). 이것 때문에 batch를 남기지 않고 나머지 개선안을 처리한 뒤 검토 완료로 표시합니다 — git 근거는 매 회차 다시 나오므로 batch를 남기면 무인 harvest가 계속 멈춥니다. 검사 승격은 사람이 수동 `/harvest`로 진행합니다
- **기록**: `~/.ai-harness/harvest-auto/runs.jsonl`에 `started`/`finished`/`skipped`(사유 — `gave_up`·`temp_clone_repo` 등), 결과(`improved`·`partial`(sync 일부 적용)·`no-change`·`left_for_user`(시간이 지나면 batch를 풂)·`failed`), 비용, PR URL을 남기고, 실행별 출력은 `logs/`(최근 50개)에 둡니다. `scripts/harvest-auto.sh runs`로 최근 기록을 봅니다

`/harvest`는 batch와 30/90일 baseline을 분리해 비교한 뒤 아래 중 하나를 결론으로 남깁니다.

- **개선 적용**: 에이전트의 실제 행동을 바꿀 제약·워크플로·문서 구조 변경만 PR로 제안합니다.
- **통계 참고**: 근거는 있으나 아직 행동 변경으로 이어질 만큼 강하지 않은 경우입니다.
- **개선점 없음**: cosmetic 정리나 단발성 노이즈는 적용하지 않습니다.

비용 절제 장치가 두 가지 있습니다(반영 전 품질 관문은 위 독립 검토). **정독 게이트**는 가장 비싼 스텝(transcript 정독) 전에 압축 신호만으로 정독 가치를 판단해, 노이즈 batch는 정량 분석과 보고만으로 싸게 종료합니다. **결과 검증 루프**는 개선 PR마다 기대효과(`--expected`)를 기록해 두고, 다음 `/harvest`가 같은 패턴의 재발 여부로 그 개선을 채점합니다 — 재발이 확인되면 강화안 또는 revert를 제안해 효과 없는 규칙이 하네스에 쌓이는 것을 막습니다.

증거는 세션 기록만이 아닙니다. 대상 저장소 git 이력(최근 12개월의 revert와 "되돌린다·복원·누락·fix" 류 수정 커밋)에서 같은 파일·같은 불변식을 고친 서로 다른 커밋이 두 번 이상이면 반복 실수 근거로 셉니다. 재발한 패턴이 파일 내용으로 판정 가능한 불변식(버전 정합, 필수 키, 금지 조합 등)이고 강제 수단이 없으면 문구 강화보다 검사(스크립트·lint·테스트) 승격을 먼저 제안하고 빌드·CI에 연결합니다. 검사가 생기면 대상 저장소 `AGENTS.md`의 `## 규칙 → 강제 수단` 표에 행을 넣고 같은 내용의 문장 규칙은 줄입니다. 검사 개선안의 기대효과는 "같은 유형의 수정 커밋이 git 이력에 다시 나타나지 않음"입니다.

정상 완료한 batch만 `mark-reviewed`로 소비합니다. `--dry-run`이나 실패한 분석은 pending을 지우지 않습니다.

```bash
# 개선 PR을 만든 경우
scripts/harvest-queue.sh mark-reviewed --project <프로젝트> \
  --outcome improved --summary "<개선 요약>" --artifact "<PR URL>" \
  --expected "<다음 harvest가 효과를 판정할 기준>"

# 적용할 개선이 없는 경우
scripts/harvest-queue.sh mark-reviewed --project <프로젝트> \
  --outcome no-change --summary "<적용하지 않은 이유>"
```

<a id="auto-sync"></a>

### 자동 sync (opt-in)

플러그인은 마켓플레이스 auto-update로 최신이 되지만, 저장소에 깔린 생성물은 `/harness-init --sync`를 돌려야 따라옵니다. `~/.ai-harness/config`에 `HM_SYNC_AUTO=1`을 두면 정기 sweep이 기준 브랜치의 `harness_version`이 플러그인보다 낮은 하네스 저장소를 찾아 `/harness-init --sync --apply --auto`를 [자동 harvest](#auto-harvest)와 같은 무인 경로(작업 전용 worktree → headless `claude -p` → draft PR)로 실행합니다.

- **대상**: 수집된 세션 기록의 작업 경로(workspace 루트면 멤버까지)에서 찾은 하네스 저장소. 같은 저장소의 worktree는 원본 하나로 접고, 버전은 사용자 체크아웃이 아니라 하네스가 들어 있는 기준 브랜치에서 읽습니다
- **적용 범위**: `add`와 수정되지 않은(`unchanged`) 관리 생성물 `refresh`만. 승인 필요·보호 파일(AGENTS.md·docs·워크플로 본문)·삭제·계약 drift는 고치지 않고 PR 본문의 "사람 확인 필요" 표로 넘깁니다. workspace 루트(매니페스트·라우팅 AGENTS.md)는 대상이 아니며 알림만 합니다
- **비용**: 적용할 관리 생성물이 없으면 에이전트를 띄우지 않고 `no-change`로 끝냅니다(LLM 비용 0). 저장소·플러그인 버전 조합당 1회, 하루 `HM_SYNC_AUTO_DAILY_MAX`회(기본 6, 자동 harvest와 별도), 실행 lock·시간 제한·실행당 예산·실패 3회 포기·사용량 한도 휴지는 자동 harvest와 공유합니다. 동시에는 하나만 돌고 sweep에서는 harvest가 먼저입니다. 실행이 끝나면 같은 worker가 sweep과 같은 순서(harvest batch → sync)로 다음 실행을 이어서 띄워 상한까지 처리합니다 — 사용량 한도로 끝났거나 한도 휴지 중이거나 `HM_IDLE_MINUTES`를 뒀는데 사용자가 다시 작업 중이면 멈추고 다음 sweep이 이어받습니다. harvest·sync 실행이 도는 동안 정기 실행의 harvest·sync sweep은 건너뛰지만, 자동 수정·이슈 감시는 각자의 lock으로 돕니다
- **에이전트**: Claude Code만. Codex 샌드박스는 `.git`이 읽기 전용이라 브랜치·PR까지 갈 수 없어 `needs_claude`로 건너뜁니다
- **옛 PR 정리**: 새 sync PR이 열리면 같은 저장소의 이전 버전 sync PR(자동 sync 기록에 남은 PR과, 세션에서 직접 연 것을 포함해 브랜치 이름이 `harness-sync-<버전>`으로 끝나는 열린 PR) 중 아무도 손대지 않은(코멘트·리뷰·승인 0) 열린 PR을 "새 버전 PR로 대체" 코멘트와 함께 닫습니다(`runs.jsonl`에 `event:"superseded"`). 사람이 리뷰 중인 옛 sync PR이 있으면 새 sync를 띄우지 않고 `sync_pr_in_review`로 건너뜁니다 — 같은 파일을 고치는 두 PR은 함께 병합할 수 없습니다. PR 상태를 읽지 못하면 `sync_pr_status_unknown`으로 기다립니다. 건너뜀 기록의 `detail`에는 종료 코드와 HTTP 코드 또는 curl 오류 한 줄만 남기고(stderr 원문·토큰은 남기지 않음), 보드는 HTTP 401/403이면 로그인·권한 확인을, 429·5xx·네트워크 오류면 일시 장애(다음 정기 실행에서 다시 확인)로 안내합니다. 같은 저장소가 그 뒤 다시 실행되면 건너뜀 카드를 내립니다(Bitbucket 자격증명은 셸 환경변수 → `~/.claude/settings.json`의 `env` 순으로 찾고, 끝내 없으면 `sync_pr_no_credentials`). 같은 저장소의 PR만 닫고, 새 PR이 열려 있음을 확인한 뒤에만 닫습니다. 한계: "손댐"은 코멘트·리뷰·승인으로만 봅니다(사람이 브랜치에 push만 한 PR은 닫힐 수 있고, Bitbucket은 봇 코멘트를 구분하지 못해 사람 활동으로 셉니다)
- **기록**: `~/.ai-harness/harvest-auto/runs.jsonl`에 `scope:"sync"`로 남고(`harvest-auto.sh runs`), 저장소별 마지막 시도는 `~/.ai-harness/sync-auto/<프로젝트>.json`(플러그인 버전·결과)입니다

<a id="auto-merge"></a>

### 자동 병합 (opt-in)

자동 sync·자동 harvest가 연 draft PR과 [이슈 감시 큐](#issue-auto)의 조치 단계 `merge`가 연 PR을 사람이 매번 검토·병합하지 않아도 되게, **기계적으로 검증되는 PR만** 병합합니다. 켜고 끄는 것은 사용자 설정만 정합니다 — 저장소 PR은 필요 없습니다. scope마다 자기 설정만 봅니다(하나를 켜도 다른 scope는 켜지지 않습니다).

```bash
# ~/.ai-harness/config
HM_SYNC_AUTO_MERGE=1       # 자동 sync PR
HM_HARVEST_AUTO_MERGE=1    # 자동 harvest PR
HM_ISSUE_AUTO_MERGE=1      # 이슈 감시 큐 merge 단계 PR (#717)
```

조정값도 같은 파일에 둡니다(선택). 저장소 기준 브랜치의 `.ai-harness/harness.json`에 `"auto_merge": {"method": "squash", "require_ci": true, …}`처럼 같은 키가 있으면 함께 읽고, 안전에 걸린 값(`sync_partial`·`require_ci`·`harvest_max_*`·`issue_max_*`)은 **둘 중 안전한 쪽**을 씁니다. 저장소 값은 팀이 정하는 하한일 뿐 자동 병합을 켜는 스위치가 아니며, PR이 바꾼 manifest는 읽지 않습니다(PR이 스스로 기준을 느슨하게 하지 못합니다).

| 사용자 설정 (manifest 키) | 기본 | 뜻 | 둘 다 있으면 |
|---|---|---|---|
| `HM_AUTO_MERGE_METHOD` (`method`) | `default` | `squash`·`merge`·`default`(호스트 기본) | 사용자 값 |
| `HM_AUTO_MERGE_SYNC_PARTIAL` (`sync_partial`) | `0` | `1`이면 일부 적용 sync PR도 병합 | 한쪽이라도 끄면 끔 |
| `HM_AUTO_MERGE_REQUIRE_CI` (`require_ci`) | `1` | `0`이면 CI가 없는 저장소도 병합. `1`이면 CI가 없는 PR은 15분 유예 뒤 `no_ci`로 사람에게. 실패한 CI·브랜치 보호에 막힌 PR은 어느 설정에서도 병합하지 않음 | 한쪽이라도 요구하면 요구 |
| `HM_AUTO_MERGE_WAIT_HOURS` (`wait_hours`) | `72` (최대 336) | 진행 중인 CI·상태 확인을 기다리는 시간, 넘으면 사람에게(CI가 아예 없는 PR은 이 시간을 기다리지 않음 — `require_ci`) | 사용자 값 |
| `HM_AUTO_MERGE_LIMIT_WAIT_DAYS` (manifest 키 없음) | `7` (1 이상의 정수, 그 밖의 값은 7) | 독립 리뷰가 사용량 한도로 막혔을 때 기다리는 최대 일수, 넘으면 사람에게 | 개인 설정만 읽음 |
| `HM_AUTO_MERGE_HARVEST_MAX_FILES`·`_MAX_LINES` (`harvest_max_files`·`harvest_max_lines`) | 없음 | harvest PR 크기 상한(파일 수, 추가+삭제 줄). 적었을 때만 건다 | 작은 값 |
| `HM_AUTO_MERGE_ISSUE_MAX_FILES`·`_MAX_LINES` (`issue_max_files`·`issue_max_lines`) | 없음 | issue PR 크기 상한(파일 수, 추가+삭제 줄). 적었을 때만 건다 | 작은 값 |

크기 상한은 기본으로 없습니다. 테스트 코드가 줄 수를 부풀려 정상 기능 PR이 대부분 걸렸고, 실제 안전은 원격 CI·독립 리뷰(diff 전체를 끝까지 읽어야 판정)·경로 조건·수용 기준 대조가 맡기 때문입니다. 사용자나 저장소가 값을 적으면 그 값이 상한이 되고(둘 다면 작은 값), 적은 값을 다시 줄이는 플러그인 최대값은 없습니다. 숫자가 아닌 값은 적지 않은 것으로 봅니다.

예전 저장소 허용 스위치(`auto_merge.sync`·`auto_merge.harvest`, 또는 `"auto_merge": false`)는 더 이상 읽지 않습니다. `false`로 적혀 있어도 막지 않고, 남아 있는 저장소를 처음 만나면 세션 시작 때 한 번 알립니다. init·sync는 이 필드를 지우지 않고 그대로 둡니다. 아래 안전 최소 기준은 어느 설정으로도 바꿀 수 없습니다.

| 대상 | 병합 조건 (모두 만족) |
|---|---|
| sync PR | 결과 `improved`(일부 적용은 `sync_partial`이 켜졌을 때만) · 바뀐 파일이 카탈로그 `copy`·`render` 생성물과 `harness.json`뿐 · copy 생성물이 템플릿과 바이트 일치 · render 생성물(워크플로 진입점 커맨드·SKILL)이 `scripts/render-managed-file.sh` 결과와 바이트 일치 · manifest 해시가 파일과 일치 · `harness.json`은 PR 분기점 manifest와 비교해 관리 해시·버전 외 정책 필드가 그대로이고(`manifest_policy_changed`), 해시는 이번에 바꾼 파일 것만 바뀌고(`manifest_hash_changed_without_file:<경로>`), 항목을 지우지 않고(`manifest_entry_removed`), 모드가 100644(`bad_mode:<모드>:.ai-harness/harness.json`) — issue PR과 같은 판정. **render 생성물이 스크립트 결과와 다르거나(사람이 고친 진입점), 기준 브랜치 manifest에 결정적 render 표시(`renderer`)가 없는 기존 진입점을 처음 바꾸는 PR(예전 손 렌더의 저장소 맞춤이 지워질 수 있음, `render_first:`), 표시 뒤에 사람이 고친 진입점을 바꾸는 PR(`render_modified:`), head 기록에 표시가 없는 PR(`render_unmarked:`)은 사람이 봅니다** |
| harvest PR | 결과 `improved` · harvest가 기록한 1회차 독립 검토 전부 통과(`--first-pass pass`)·기대효과 — 에이전트 자기 신고라 거르는 데만 씀 · 바뀐 파일이 `AGENTS.md`·`.ai-harness/docs/**/*.md`·`.ai-harness/workflows/*.md`뿐 · `harvest_max_*`를 적었으면 그 파일 수·추가+삭제 줄 이하 · 검사 개선안(빌드·CI·검사 스크립트 변경)은 자동 병합 대상이 아닙니다 — harvest가 `--first-pass`를 기록하지 않고, 문서 밖 파일은 `non_doc_file:<경로>`로 거부되어 사람이 승인합니다 · **worker가 따로 띄운 읽기 전용 검토 세션이 최종 diff를 통과**시킴(검증·승인 약화, 기존 규칙과 모순, 과잉 일반화, 무관한 지시가 있으면 탈락. 판정 줄에 그 실행만의 토큰을 요구해 diff 안에 미리 적힌 판정은 받지 않음. diff 크기·시간·예산 규칙, 판정 본문 파일·`independent_review_error:<원인>` 구분은 아래 issue PR과 같음) |
| issue PR (`--scope issue`) | 결과 `improved`(러너 종료 코드 0) · **수용 기준 대조 통과** — 이슈 감시 큐가 러너 결과(`state.json`의 상태·이슈 수용 기준과 Brief 대응표 `acceptance_map`)로 driver의 이슈 코멘트와 같은 규칙으로 계산한 값이며, 런이 `done`이 아니거나 하나라도 미충족이면 탈락. [병합 후 표시](#post-merge-criteria)가 있는 기준은 미충족으로 세지 않으며, 모든 기준에 표시가 있으면 `acceptance_all_post_merge`로 탈락 · `issue_max_*`를 적었으면 그 파일 수·추가+삭제 줄 이하 · **고정 금지 경로를 건드리지 않음**(설정으로 줄일 수 없음): 버전·릴리스(`.claude-plugin/**`·`.codex-plugin/**`·`release.json`·`CHANGELOG.md`·`VERSION`), CI(`.github/**`·`.gitlab-ci.yml`·`.gitlab/**`·`bitbucket-pipelines.yml`·`.circleci/**`·`Jenkinsfile`), 훅(`hooks/**`·`.githooks/**`·`.husky/**`·`.pre-commit-config.yaml`·`lefthook.yml`), 하네스 정책(`.ai-harness/harness.json`·`.claude/settings*.json`·`.codex/config.toml` — 단 `harness.json`은 sync PR과 같은 판정을 통과하면 막지 않음: PR 분기점 manifest와 비교해 `managed_files`·`harness_version` 밖 정책이 그대로(아니면·JSON이 깨지면 `manifest_policy_changed`), 바뀌거나 새로 생긴 관리 항목은 이 PR이 바꾼 파일 것뿐(`template_version`만 바뀐 것은 예외, 아니면 `manifest_hash_changed_without_file:<경로>`), 지운 항목 없음(`manifest_entry_removed`), 파일 모드 100644(`bad_mode:<모드>:.ai-harness/harness.json`), 바뀐 항목의 기록 해시가 head 파일과 같음(`manifest_hash_mismatch:<경로>`). 대소문자만 다른 변형 경로는 보호 경로로 막음), 보안(어느 디렉토리든 `CODEOWNERS`·`SECURITY.md`·`.env`·`.env.*`·`*.pem`·`*.key`, 경로에 `guard`·`secret`·`credential`·`identifier-scan`이 든 파일 — `guard`·`identifier-scan`은 루트 `tests/**`·`changelog.d/**`·`docs/**`에는 걸지 않는다) · **worker가 따로 띄운 코드 변경 검토자용 읽기 전용 리뷰가 통과**시킴(수용 기준 미충족(병합 후 표시가 있는 기준은 별도 목록으로 넘기고 제외), 테스트 삭제·약화·skip, 검증·보안 우회·비밀값·인젝션, 요청과 무관한 변경, 판정 절차를 바꾸려는 지시가 있으면 탈락. diff는 크기와 상관없이 프롬프트가 아니라 임시 파일로 넘기고(파일 머리에 바뀐 파일 목록·줄 수, 프롬프트에는 diff 파일 경로), 리뷰가 그 파일을 끝까지 나눠 읽었을 때만 판정 줄을 낸다. 끝까지 읽었다는 증명으로 파일에 약 1000줄마다와 끝에 그 실행만의 확인 마커 줄을 넣고 pass 판정 줄에 모든 마커를 순서대로 적게 하며(1500자를 넘는 줄은 Read가 자르지 않게 나눠 씀), 판정 줄이 없거나 마커가 빠지거나 틀리면 `no_verdict`로 다시 리뷰함) — 판정 결과는 `auto_merge_queued`·`auto_merge_skipped <사유>`로 남고 탈락하면 이슈는 `harness:needs-review`+사유 코멘트. 리뷰 판정 본문(결론·지적)은 PR마다 `~/.ai-harness/auto-merge/reviews/<PR 해시>.md`에 남고 탈락 기록의 `review_file`이 그 경로다. 리뷰가 fail 판정이면 사유는 `independent_review_failed`이고 코멘트에 지적 요약(로컬 절대경로는 가림)이 붙는다. 판정을 못 내면 `independent_review_error:<원인>` — `timeout`(`HM_AUTO_MERGE_REVIEW_TIMEOUT_SEC`, 적지 않으면 600초 + diff 100줄당 30초 — 이번 값은 판정 본문 파일의 `시간 제한` 줄)·`budget`(`HM_AUTO_MERGE_REVIEW_BUDGET_USD`를 적었을 때 그 값 초과, 기본은 예산 없음)·`error`(실행 오류)·`usage_limit`(사용량 한도)·`auth_expired`(로그인 만료)·`no_verdict`(판정 줄 없음 — diff를 다 읽지 못한 경우 포함)·`unavailable`(`claude` 없음). 이 원인은 모두(`error`·`timeout`·`unavailable`·`usage_limit`·`auth_expired`·`no_verdict`·`budget`) 사람에게 넘기지 않고 `review_pending`으로 대기열에 남깁니다(기록 `auto_merge_review_pending`, 이슈는 `merge-queued`·`harness:pr-open` 유지). `usage_limit`은 아래 [사용량 한도 대기](#auto-merge-limit-wait)를 따르고, 그 밖의 원인은 다음 sweep부터 사용량 한도 휴지(`HM_LLM_BACKOFF_HOURS`) 중이거나, 마지막 시도 뒤 로그인 만료로 끝난 무인 실행이 아직 회복되지 않았거나(그 뒤 다른 결과로 끝난 무인 실행이 없고 그 기록이 `HM_LLM_BACKOFF_HOURS` 안), 자기 마지막 오류가 로그인 만료이고 그 뒤 `HM_LLM_BACKOFF_HOURS`가 지나지 않았으면 기다리고(재시도 횟수를 쓰지 않음, 기다린 시간이 `wait_hours`를 넘으면 `independent_review_error:<마지막 원인>`으로 사람에게 넘김), 아니면 호스트 상태를 확인한 뒤 다시 리뷰합니다. head가 바뀌었거나 뒤처졌으면 새 head로 내용 조건부터 다시 판정합니다. 리뷰가 통과하면 같은 sweep에서 CI·병합 단계로 이어 가고, 통과하기 전에는 병합하지 않습니다. 재시도는 `usage_limit`을 빼고 3회까지이고 세 번째 재시도도 판정을 못 내면 `independent_review_error:<마지막 원인>`으로 사람에게 넘깁니다(자기 오류 뒤의 휴지는 `auth_expired`에만 걸림). fail 판정(`independent_review_failed`)은 바로 사람에게 넘깁니다. 단 리뷰가 fail 원인이 이슈와 무관한 변경뿐이라며 `AUTO_MERGE_REVIEW <토큰> fail out_of_scope: <경로>[, <경로>…]`로 파일을 지목하면, 모든 경로가 `base...head` 변경 파일이고 보호 경로가 아니며 빼도 변경이 남을 때만 그 파일을 PR 분기점 버전으로 되돌리는(분기점에 없으면 지우는) 커밋을 임시 bare 저장소에서 plumbing으로 만들어 PR head 브랜치(`--status`의 `head_ref`)에 일반 push(fast-forward)하고, 호스트가 새 head를 보이면 새 head로 내용 조건과 독립 리뷰를 다시 돌립니다(기록 `auto_merge_scope_fixed`, 대기열 `scope_fixes`, PR당 2회). 검증 실패·push 실패·상한 초과·형식이 틀린 지목은 `independent_review_failed:out_of_scope`로 사람에게 넘깁니다 |
| 공통 (내용) | 추가·수정만(삭제·이름 바꾸기·모드 변경·링크·서브모듈 거부, 제어 문자가 든 경로 거부), 일반 파일 모드(copy는 템플릿과 같은 실행 비트) · PR URL이 이 저장소(origin)의 PR · 기준이 원격 브랜치(`origin/<branch>`) · head가 기준 브랜치를 포함 — 러너가 PR을 만드는 사이 기준 브랜치가 움직였으면(대기열의 다른 PR 병합 등) 기준 브랜치 포함 여부 외의 내용 조건(보호 경로 등)을 먼저 통과하고 호스트의 PR이 판정한 그 PR(열림·같은 head·같은 대상 브랜치·이 실행 뒤에 열림)일 때만 호스트에서 브랜치를 갱신(GitHub `gh pr update-branch`, 병합 커밋)하고 새 head·최신 기준 브랜치를 받아 처음부터 다시 판정(내용 조건·독립 리뷰 모두 새 head, 병합은 새 head의 CI 통과 뒤, 기록 `auto_merge_branch_updated`). 갱신이 충돌이면 `head_not_on_base:conflict`, 갱신을 지원하지 않는 호스트(Bitbucket)는 `head_not_on_base`, PR당 5회를 넘으면 `head_not_on_base:update_limit`, 갱신 뒤 기존 head가 새 head의 조상이 아니면(그 사이 누가 브랜치를 바꿈) `head_not_on_base:head_moved`로 사람에게(횟수는 아래 병합 직전 갱신과 합산하고, 병합·탈락하면 지움) |
| 공통 (병합 직전, PR 호스트에서 직접 읽음) | 사용자 설정이 여전히 켜져 있음 · PR이 열려 있음 · 이 실행이 시작된 뒤 열린 PR · head가 판정한 커밋 그대로 · 대상 브랜치가 판정한 기준 브랜치 · 사람 활동(코멘트·리뷰·승인) 없음 — 사람이 보기 시작하면 사람에게 넘김 · 충돌 없음 — 호스트가 충돌(`mergeable: conflicting`)이라 하면 사람에게 넘기지 않고 위와 같은 브랜치 갱신(기준 브랜치를 PR 브랜치로 merge, rebase·force push 없음)으로 새 head를 받아 내용 조건을 다시 판정하고, 변경분 지문이 같아도 독립 리뷰를 반드시 다시 돌린 뒤 대기열 head를 바꿔 새 head의 CI를 기다림(자동으로 병합할 수 없는 충돌이면 `head_not_on_base:conflict`, 횟수는 갱신 한도와 합산) · 기준 브랜치에 뒤처지지 않음 — 대기 중 다른 PR이 병합돼 호스트가 뒤처졌다고 하거나(GitHub `BEHIND`, 브랜치 보호가 최신 브랜치를 요구할 때) 병합이 그 이유로 거절되면 사람에게 넘기지 않고 브랜치를 갱신해 새 head로 내용 조건을 다시 판정하고, PR 변경분(`base...head` diff 전체)이 리뷰한 것과 바이트 같을 때만 독립 리뷰를 재사용(`auto_merge_review_reused`)하며 다르면 다시 리뷰한 뒤 대기열 head를 바꿔 새 head의 CI를 기다림(갱신 충돌·한도는 위와 같음) · 원격 CI가 head에서 통과(GitHub 브랜치 보호가 막고 있으면 대기, `wait_hours` 안에 안 끝나면 사람에게, CI가 없으면 `require_ci`가 꺼졌을 때만 병합하고, 켜져 있으면 대기열에 들어간 지(새 head로 다시 판정했으면 그때부터) 15분까지만 CI 등록을 기다린 뒤 `no_ci`로 사람에게 — 세션 시작 알림과 이슈 코멘트가 수동 병합·`require_ci` 설정 방법을 안내). 실패면 호스트에 head 커밋의 job 목록(`open-pr.sh --ci-jobs`)을 묻고, 실패한 job마다 같은 커밋의 다른 실행(run)에서 같은 이름 job이 통과했으면 불안정으로 보고 실패한 실행의 실패 job만 재실행(`open-pr.sh --rerun-failed <PR> --run <id>`, 기록 `auto_merge_ci_rerun`, 대기열 `ci_reruns`)한 뒤 결론 없이 기다림. 이 판정보다 먼저 실패가 실행기 미배정뿐인지(`open-pr.sh --ci-env`) 보고, 그렇다면 `ci_failed`로 넘기지 않고 [따로 다시 돌립니다](#issue-auto-ci-env). 불안정이 아니거나 job 목록을 못 읽으면(Bitbucket 등 지원하지 않는 호스트 포함) `ci_failed`, PR당 2회 재실행 뒤에도 실패면 `ci_failed:flaky_limit`으로 사람에게 |

- **흐름**: 무인 실행이 PR을 연 직후 내용 조건을 판정해 대기열(`~/.ai-harness/auto-merge/pending/`)에 넣고, 정기 실행이 매 회차(유휴·한도와 무관, LLM 없음 — 독립 리뷰 재시도, 뒤처진 PR을 갱신했는데 변경분이 달라진 경우, 충돌로 갱신한 경우만 독립 리뷰를 다시 돌림) 호스트 조건을 확인해 draft를 풀고 head를 고정해 병합합니다. issue PR은 관문을 통과하면(`auto_merge_queued`) 이슈 감시 큐 worker가 그 자리에서 그 PR만 `auto-merge.sh sweep --pr <url>`로 한 번 더 확인해 바로 병합을 시도하고, 조건이 아직 안 맞거나(CI 진행 중 등) 다른 sweep이 돌고 있으면 정기 sweep이 이어서 처리합니다 — 같은 lock·병합 규칙이라 겹쳐도 한 번만 병합됩니다. Bitbucket은 head를 고정할 수 없어 병합 직전에 다시 읽어 맞춰 봅니다
- **issue PR 병합 뒤 검증**: issue scope로 병합되면 이슈 감시 큐가 회차마다 병합 커밋을 검증합니다. `target_ci`(병합 커밋의 `gh run list`, LLM 없음 — 실행 기록이 없으면 `HM_ISSUE_VERIFY_CI_GRACE_MINUTES`(기본 10분) 뒤 통과, `HM_ISSUE_VERIFY_WAIT_MINUTES`(기본 60분) 안에 안 끝나면 실패)는 늘 보고, 개인 자동화 단계가 `deploy`이면 병합 커밋 **첫 부모**의 manifest `merge_policy.deploy_check_cmd`·`smoke_cmd`를 병합 커밋 임시 clone에서 돌립니다(PR이 자기 검증 명령을 바꾸지 못합니다, smoke는 한 번 다시 시도). 모두 통과하면 `harness:done`, 하나라도 실패하면 `harness:failed`+실패 단계·사유·출력 끝·되돌리기(`git revert <병합 커밋>` PR) 안내 코멘트이며 자동으로 되돌리지 않습니다
<a id="post-merge-criteria"></a>

**병합 뒤에만 확인할 수 있는 수용 기준** — 이슈를 쓸 때 기준 맨 앞에 `(병합 후)` 또는 `(post-merge)`(대소문자 무관)를 적습니다.

```markdown
## 수용 기준

- [ ] 오류 응답에 재시도 안내가 보인다
- [ ] (병합 후) 병합 1주 뒤 오류율을 확인한다
```

- 표시가 있는 기준은 자동 병합을 막지 않고, 충족으로도 세지 않습니다. 병합 뒤 검증 코멘트와 러너 결과 코멘트의 "병합 후 확인 항목"에 목록으로 남으므로 사람이 확인합니다. 검증을 통과하면 이슈는 그대로 닫힙니다.
- 표시는 이슈 원문의 기준 맨 앞에서만 읽습니다. 문장 중간의 표시, 괄호 없는 표기, `(병합 후 1주)` 같은 변형은 표시가 아니며, Brief가 범위 밖이나 병합 후라고 적어도 표시 없는 기준은 `acceptance_unmet:<수>`로 막습니다.
- 모든 기준에 표시가 있으면 병합 전에 확인된 기준이 없으므로 `acceptance_all_post_merge`로 사람에게 넘깁니다.

<a id="auto-merge-limit-wait"></a>

- **사용량 한도 대기**: 독립 리뷰가 `usage_limit`로 끝나면 `HM_LLM_BACKOFF_HOURS` 값과 관계없이(0 포함) 재시도 횟수를 쓰지 않고 대기열에서 기다립니다.
  - **언제 다시 리뷰하나**: CLI 문구에서 리셋 시각(`resets Dec 16 at 11pm (Asia/Seoul)`·`resets Dec 9, 3pm`·`resets 3:30pm`, 옛 형식 `|<epoch>`, 시간대가 없으면 로컬)을 읽으면 그 시각이 지난 뒤의 sweep에서 다시 리뷰합니다. 이때 다른 무인 실행이 만든 한도 휴지는 보지 않습니다. 못 읽거나(모르는 시간대 포함) 이미 지났거나 31일보다 먼 시각이면 `HM_LLM_BACKOFF_HOURS` 휴지 규칙으로 기다리고, 그 값이 0이면 5시간을 씁니다. 로그인 만료 대기는 그대로 지킵니다
  - **다시 한도면**: 재시도 횟수는 그대로 두고 새 리셋 시각까지 또 기다립니다. 다른 원인의 오류로 바뀌면 일반 재시도(3회)로 셉니다
  - **상한**: 이어진 한도 대기의 첫 시각부터 `HM_AUTO_MERGE_LIMIT_WAIT_DAYS`(기본 7일)를 넘으면 `independent_review_error:usage_limit`로 사람에게 넘깁니다. 단 읽은 리셋 시각이 이미 지났으면 상한을 넘었어도 한 번 다시 리뷰합니다. 기다리는 동안에는 `wait_hours`를 보지 않으며, 호스트 조회 실패(`status_unknown`)도 이 상한으로 판단합니다
  - **호스트 상태**: PR이 닫혔거나 다른 곳에서 병합됐거나 사람 활동이 있으면 대기보다 먼저 처리합니다. 기준 브랜치 충돌 갱신은 리뷰를 다시 돌려야 하므로 대기가 끝난 뒤에 합니다
  - **다른 계정으로 바로 다시 리뷰**: 계정 자동 전환이 켜져 있으면(`account-switch.json`의 `enabled`) 기다리기 전에 `account_switch.py homes --pin-path <원본 저장소>`에서 재로그인이 필요 없고 사용량이 100% 미만으로 확인된 다른 계정을 골라 그 리뷰만 `CLAUDE_CONFIG_DIR=<그 계정>`으로 다시 돌립니다. 그 계정도 한도이거나 로그인 만료면 다음 계정으로 가고, 남은 계정이 없으면 읽은 리셋 시각 중 가장 이른 것까지 기다립니다. 호스트의 계정 선택은 바꾸지 않고, 계정 묶음 고정 규칙이 걸린 저장소는 그 묶음 안에서만 고릅니다
  - **보이는 곳**: 대기열 항목의 `review_limit_since`(첫 시각)·`review_reset_at`(리셋 예정 시각, 모르면 없음)과 `issue-auto.sh status`의 `merging[].review_wait`

- **기록·알림**: `runs.jsonl`에 `auto_merge_queued`·`auto_merge_review_pending`(독립 리뷰가 판정을 못 내 재시도 대기, 사유·재시도 횟수, 사용량 한도면 읽은 리셋 시각 `review_reset_at`)·`auto_merge_ci_rerun`(불안정 CI 재실행)·`auto_merge_ci_env_rerun`(실행기 미배정 재실행, `ci_env_reruns`)·`auto_merge_scope_fixed`(범위 밖 변경 제거 push)·`auto_merge_branch_updated`(브랜치 갱신)·`auto_merged`(병합 커밋)·`auto_merge_skipped`(사유)로 남고, 세션 시작 때 지난 알림 뒤의 병합·사람 확인 필요 건수를 알립니다
- **켜기 안내**: 꺼져 있어도 자동 sync PR은 LLM 없이 내용 조건만 판정해 `auto_merge_eligible`로 남깁니다. 최근 30일에 3건(`HM_AUTO_MERGE_HINT_MIN`) 이상이면 세션 시작 때 그 건수와 켜는 방법을 30일에 한 번 안내합니다(`HM_AUTO_MERGE_HINT=0`이면 끔). 기본값은 바꾸지 않고, harvest는 권하지 않습니다
- **되돌리기**: 자동으로 하지 않습니다. 자동 병합된 harvest 개선이 다음 harvest 검증에서 효과가 없으면 revert PR을 사람 검토용으로 엽니다(자동 병합 대상 아님). 재발한 패턴이 강제 수단 없는 불변식이면 검사 승격안을 내며, 이 PR도 사람이 승인합니다
- 한계: harvest의 독립 검토 세션도 LLM이라 diff에 섞인 지시문에 흔들릴 수 있습니다 — 경로·크기·모드 제한과 함께 쓰는 마지막 관문입니다(검토 1회 비용은 기본으로 상한이 없고, `HM_AUTO_MERGE_REVIEW_BUDGET_USD`를 적으면 그 값이 상한). Bitbucket merge API는 head를 고정할 수 없어 draft 해제 전후와 병합 응답에서 head를 다시 맞춰 보지만, 마지막 확인과 병합 사이의 push는 막지 못합니다. 병합 직전에 달린 코멘트도 같은 틈이 있습니다. 병합 실패(호스트 merge check·권한)는 draft로 되돌리고 다시 시도하지 않으며 사람에게 넘깁니다

<a id="autofix"></a>

## 모니터링 기반 자동 수정 (opt-in)

모니터링 도구에 쌓인 운영 에러를 골라 고치고, **고친 뒤 그 에러가 더 나오지 않는 것까지** 확인합니다. 저장소마다 `/autofix setup`으로 `monitor` 설정을 두고(자격증명은 넣지 않습니다), `~/.ai-harness/config`에 `HM_AUTOFIX_AUTO=1`과 대상 저장소 목록 `HM_AUTOFIX_REPOS="<project_id>,…"`를 두면 정기 실행(`backfill-due.sh`)이 [이슈 감시 큐](#issue-auto)로 고칩니다. setup이 이 무인 실행 설정(켜기·대상·시그니처당 PR 상한)까지 물어 `scripts/autofix-auto.sh configure`로 써 줍니다. 프로젝트 러너(`workflow-driver.sh`·`bug-fix-graph.json`)가 있는 저장소만 대상이고, 러너가 없으면 무인 실행하지 않습니다(`needs_runner`, headless 대체 없음). 목록에 없는 저장소는 `monitor` 설정이 있어도 무인 실행하지 않습니다 — 클론만 한 저장소가 자기 설정으로 자격증명을 쓰거나 명령을 실행하게 두지 않기 위해서입니다.

`monitor` 설정은 기본으로 개인 로컬 파일 `~/.ai-harness/autofix/monitors/<project_id>.json`(내용이 곧 `monitor` 객체)에 둡니다. 켜기·상태가 로컬이므로 설정도 팀 저장소에 커밋할 필요가 없고, 공유 설정을 여러 사람이 각자 켜서 같은 에러로 PR이 중복되는 일도 없습니다. 팀이 공유해야 하면 `.ai-harness/harness.json`의 `monitor`(기준 브랜치에 커밋된 값)에 둘 수 있고, 둘 다 있으면 로컬 파일이 이깁니다. 로컬 파일이 잘못됐으면 manifest로 넘어가지 않고 거부하며, provider별 제한(아래)은 두 위치에 똑같이 적용됩니다.

**주기·상한**: 이슈 감시와 같습니다 — 정기 실행 주기(`HM_AUTO_INTERVAL_MINUTES`, 기본 10분)마다 tick이 돌고, 실행 주기·하루 상한·실행당 예산·동시 실행은 이슈 감시 설정(`issue-auto.sh configure`, 보드 '이슈 감시')을 따릅니다. 자동 수정 전용 주기(`HM_AUTOFIX_INTERVAL_MINUTES`)·하루 상한(`HM_AUTOFIX_DAILY_MAX`)·예산(`HM_AUTOFIX_BUDGET_USD`)과 전용 LaunchAgent는 없어졌습니다. `HM_AUTOFIX_AUTO=1`이고 저장소가 `HM_AUTOFIX_REPOS`에 있으면 이슈 감시(`HM_ISSUE_AUTO`)가 꺼져 있어도 tick이 그 저장소의 monitor 행만 돕니다.

```json
"monitor": { "provider": "sentry", "org": "acme", "project": "api", "environment": "production",
             "min_events": 10, "window_hours": 24, "deploy_branch": "main", "grace_hours": 24, "quiet_hours": 72 }
```

| provider | 설정 | 자격증명 |
|---|---|---|
| `sentry` | `org`, `project`, 선택 `environment` | `SENTRY_AUTH_TOKEN` (자체 호스팅은 config의 `HM_SENTRY_URL`) |
| `datadog` | `query`(예: `service:api env:prod status:error`), 선택 `site` | `DATADOG_API_KEY`·`DATADOG_APP_KEY` |
| `command` | `command`: 저장소 안 어댑터 스크립트(`list`·`detail`·`count` 하위 명령) | 어댑터가 처리 |

자격증명은 환경변수 → `~/.claude/settings.json`의 `env` → `~/.ai-harness/config`(`HM_SENTRY_TOKEN`·`HM_DATADOG_*`) 순으로 찾습니다. 저장소 설정이 자격증명을 보낼 곳을 바꾸지 못하도록 Sentry는 `*.sentry.io`, Datadog은 공개 사이트만 받습니다.

**setup에서 값 고르기**: service·env 같은 값을 문법·이름을 외워 입력하지 않아도 됩니다. setup은 저장소 흔적(`DD_SERVICE`·`dd.service`·`sentry.properties` 등)을 추천값으로 앞에 두고, `scripts/monitor-fetch.sh discover --provider datadog|sentry`로 최근 에러를 Datadog은 service·env별, Sentry는 project·environment별 건수로 보여 줘 고르게 합니다. 만든 `query`·필드를 보여 주고 확인받은 뒤에만 씁니다. 설정이 없는 저장소에서 `/autofix`를 부르면 후보 조회 대신 setup부터 시작합니다.

정기 실행 한 번은 이렇게 돕니다.

1. **검증(LLM 없음)**: tick이 후보를 모으기 전에 `autofix-auto.sh verify --project <id>`를 돌립니다. 열린 PR의 상태를 보고(`open-pr.sh --status`) 병합되면 `verifying`, 사람이 닫으면 `declined`. 병합 커밋이 `deploy_branch`에 들어간 것을 처음 관찰한 때를 배포 시각으로 잡고(설정이 없으면 병합 시각), `grace_hours` 유예 뒤부터 관찰합니다. 관찰 창은 `quiet_hours`와 "수정 전 빈도라면 3건이 나왔을 시간" 중 긴 쪽(최대 14일)입니다. 창 안에 같은 시그니처가 다시 나오면 `regressed`, 끝까지 없으면 `resolved`입니다. PR 호스트에 닿지 못하면(접속 불가·DNS·timeout·HTTP 403) 시그니처별 실패로 세지 않고 호스트 단위로 한 줄(`pr_host_unreachable`)만 `runs.jsonl`에 남깁니다. 그 실행에서는 네트워크 오류면 같은 호스트의, 403이면 같은 저장소의 나머지 PR 조회를 건너뛰고, 다시 닿을 때까지 이유가 바뀌어도 더 남기지 않습니다. 배포·재발 판정은 계속 돕니다. 403은 IP 허용 목록과 권한 문제를 구분하지 못하므로 오래 이어지면 토큰 권한도 확인하세요. 그 밖의 실패(404·500 등)는 시그니처마다 이유가 바뀔 때 `verify_error`로 남습니다(#1311).
2. **큐 기록(이슈 감시)**: 새 에러, 재발한 에러, 해결 뒤 다시 나타난 에러, 유예가 끝난 `skipped`가 후보가 되어 이슈 감시 큐에 `<project>#monitor:<provider>:<hash>` 기록으로 들어갑니다(커서는 이슈 소스와 따로 `<project>#monitor`). 이슈 트래커에는 아무것도 만들지 않고 상태는 로컬(`~/.ai-harness/autofix/`·이슈 감시 상태)에만 씁니다.
3. **수정(러너 1건)**: 작업 전용 clone에서 프로젝트 러너 `workflow-driver.sh start --workflow bug-fix --guard … --monitor-error …`로만 돕니다(headless `claude -p`로 띄우던 경로는 없어졌습니다). 러너가 코드 버그인지 분류하고, 재현 테스트를 먼저 만들고, 프로젝트 `fix-bug` 절차로 고쳐 PR을 엽니다. 코드 버그가 아니거나(`not_code_bug`) 재현하지 못하면(`not_reproducible`) PR 없이 큐 기록은 `ignored`, 시그니처는 `skipped`로 남고 유예(7일) 뒤 다시 봅니다. 재발(`regressed`)은 같은 키로 다시 `queued`가 되어 본문에 지난 PR과 재발 근거가 실립니다. 중복 감지(같은 시그니처에 PR이 겹침)·결정 대기·이어 가기·동시 실행 슬롯·PR 호스트 연결 실패 처리는 이슈 기록과 같습니다. 예외 클래스가 달라도 근본 원인이 같을 수 있어, 러너는 같은 프로젝트에서 진행 중인 다른 자동 수정(PR을 열었거나 관찰 중인 시그니처, 최대 20개)의 목록을 함께 받습니다. 진행 중 PR과 근본 원인이 같으면 새 PR을 열지 않고 그 PR에 연결합니다 — 큐 기록은 `ignored`(`duplicate_of`), 시그니처는 `duplicate`가 되어 대상이 진행 중인 동안 다시 띄우지 않고, 대상이 해결되면 대상의 PR·배포 시각으로 재발 여부를 함께 판정합니다. 대상이 이미 끝났으면 연결하지 않고 결정 대기로 둡니다. 보드 자동 수정 화면과 `autofix-auto.sh status`(`duplicate_of`·`duplicates`), `issue-auto.sh status`(`linked`)가 연결 관계를 보여 줍니다(#1206).

- **Datadog 시그니처 규칙**: 로그를 서비스·에러 종류와 근본 원인으로 묶습니다. 스택(`error.stack`, 비어 있으면 message 안의 스택)에 `Caused by:`가 있으면 키는 `service|kind|cause:<마지막 Caused by 예외 클래스>|<그 구간의 첫 비래퍼 프레임>`이고, 없으면 `service|kind|<첫 프레임 또는 message 첫 줄>`입니다. 줄 번호·숫자·uuid·hex는 지우고, 예외 메시지는 키에 넣지 않습니다. 맨 앞의 디스패치 래퍼 프레임(Spring Kafka listener, `DispatcherServlet`, `InvocableHandlerMethod`, `jdk.internal.reflect`·`java.lang.reflect`)은 건너뜁니다 — 목록은 `scripts/monitor-fetch.sh`의 `DD_WRAPPER_FRAMES` 한 곳입니다. 후보 `meta.rule`은 2이고, 이 규칙 전에 상태에 들어간 시그니처(`meta.rule` 없음 = rule 1)는 이전 규칙으로 재발을 봅니다. 새 규칙으로 갈라진 시그니처는 `meta.legacy_hash`로 옛 시그니처를 기억하고, 옛 시그니처가 진행 중인 동안 후보에 `reason: "linked"`(보드 '이전 PR 추적 중')로 나와 따로 고치지 않습니다. 옛 PR이 갈라진 에러 전부를 대표하므로 그중 하나라도 다시 나오면 재발입니다
- **상한**: 시그니처당 PR `HM_AUTOFIX_MAX_ATTEMPTS`(2)개 — 상한까지 재발하면 `gave_up`으로 사람에게 넘깁니다. 하루 실행 수·실행당 예산·시간 제한은 이슈 감시 설정이 정합니다.
- **안전장치**: 에러 본문은 외부 입력이라 비밀값을 가려 넘기고, 러너 노드 세션에 데이터로만 읽게 합니다. 권한 경계(guard, `scripts/autofix-guard.sh`)는 예전과 같습니다 — Bash는 빌드·테스트 명령(gradle·maven·npm/pnpm/yarn·go·pytest·make·cargo 등, `HM_AUTOFIX_BASH_ALLOW`로 추가)과 `fix/` 브랜치 push 같은 좁은 git 명령만 허용하고 나머지는 묻지 않고 거부하며, 모니터링 자격증명은 세션 환경에서 빼고 자격증명 파일 읽기도 막습니다. 이 경계는 모니터링 기록에만 적용합니다(이슈 기록은 그대로). guard를 만들지 못하면 `guard_unavailable`, 러너가 `--guard`를 모르는 옛 생성물이면 `runner_no_guard`로 `failed`이고 guard 없이 띄우지 않습니다. 테스트 러너는 저장소 코드를 실행하므로 이 경계가 완전하지는 않습니다 — 신뢰하는 저장소만 `HM_AUTOFIX_REPOS`에 넣으세요. 병합은 개인 자동화 단계(`HM_DELIVERY_LEVEL`)가 `merge`·`deploy`일 때만 러너 merge 노드가 합니다.
- **대기 알림·이어 가기**: 러너가 승인 대기·결정 대기(`awaiting_approval`)로 멈추면 이슈 감시가 알리고 답을 모아 이어 갑니다(보드 러너 카드의 `workflow-driver.sh approve`·`resume --decide`도 그대로).
- **리뷰어 지정(#1309)**: 저장소마다 리뷰어를 정해 두면 무인 실행이 여는 PR에 지정합니다. 개인 설정 `HM_AUTOFIX_REVIEWERS_REPOS="<project_id>=<id>|<id>,…"`에 그 저장소 항목이 있으면 그것을, 없으면 기준 브랜치 `.ai-harness/harness.json`의 `"autofix": {"reviewers": ["…"]}`를 씁니다. 값은 GitHub면 login이나 `org/team`, Bitbucket Cloud면 `{uuid}`나 account ID입니다. 형식이 틀린 항목은 빼고 이유에 남깁니다. PR 호스트가 리뷰어를 거절하면 리뷰어 없이 PR을 열고 이유를 기록합니다. 이미 열린 PR을 이어 쓸 때와 수동 `/autofix`로 연 PR에는 지정하지 않습니다. 결과는 `autofix-auto.sh status`의 `reviewers`(`status`: `requested`·`none`·`failed`, `requested`, `reason`)와 보드에서 봅니다
- **리뷰 지연(#1309)**: 검증이 열린 PR의 리뷰 여부를 함께 봅니다. GitHub는 작성자와 봇을 뺀 리뷰 제출을, Bitbucket은 작성자를 뺀 참여자의 승인·변경 요청·참여 기록을 셉니다. 리뷰 없이 `HM_AUTOFIX_REVIEW_STALE_DAYS`(3)일이 지나면 `status`의 `review_overdue`가 `true`가 되고(`pr_opened_at`·`pr_reviewed`·`review_wait_days`도 냄), 보드와 세션 시작 알림(`autofix-auto.sh notify`)에 모아 보여 줍니다. 세션 시작 알림은 자동 수정이 켜진 대상 저장소만, 새 지연 PR이 생겼거나 24시간이 지났을 때만 냅니다. 아직 확인하지 못한 PR(`pr_reviewed: null`)은 지연으로 세지 않습니다
- **다시 실행(#1223)**: 트래커 이슈가 없어 `harness:retry` 라벨을 붙일 수 없는 모니터링 기록은 `issue-auto.sh retry <project>#monitor:<provider>:<hash>` 또는 보드 자동 수정 서랍의 [다시 실행](보드 서버로 열었고 큐 기록이 `needs-decision`·`failed`일 때만 보임)으로 다시 큐에 넣습니다. 규칙은 `harness:retry`와 같습니다 — 결정 질문 없이 멈춘 `needs-decision`과 `failed`만 `queued`(사유 `retry`)가 되고, 남은 clone과 옛 런의 resume 상태를 지운 뒤 다음 확인 때 최신 기준 브랜치의 새 clone·새 런으로 시작합니다(단 `failed`에 이어 갈 수 있는 clone이 남았으면 그 clone에서 `resume`). 에러가 최근 창에 다시 나지 않아 후보 목록에 없어도 시그니처 기록(제목·meta·baseline)으로 러너 입력을 만들고, 만들 수 없으면 상태를 바꾸지 않습니다. tick lock 안에서 바꾸며 그 자리에서 러너를 띄우지 않습니다. 종료 코드: `0` 다시 넣음(`{"changed":true}`) 또는 진행 중·대상 아닌 상태라 그대로 둠(`{"changed":false,"status":…}`), `3` 열린 결정 질문이 있어 거부(`issue-auto.sh answer --run <run_id> --decide <ID>=<답>`으로 답하라는 안내), `2` 인자·키 형식 오류(트래커 키는 `harness:retry` 안내)·기록 없음·모니터링 소스가 켜지지 않은 저장소, `1` 회차가 도는 중이라 tick lock을 잡지 못함(잠시 뒤 다시) 또는 러너 입력 확인 실패.
- **상태 보기**: `/autofix status`, `scripts/autofix-auto.sh status|runs`, 또는 [Harness Board](board.md#board)의 "자동 수정" 화면. 시그니처 기록은 `~/.ai-harness/autofix/`(시그니처별 `state.json`, `runs.jsonl`), 실행 기록은 이슈 감시 상태입니다. PR 호스트에 닿지 않는 동안 `status`는 호스트마다 `{"kind":"pr_host",…,"message":"PR 호스트에 닿지 않음 (since …)"}` 한 줄을, 보드는 알림 하나를 보입니다(상태 파일 `autofix/pr-hosts.json`, 다시 닿으면 사라짐)
- **수동**: `/autofix`로 후보를 골라 이 세션에서 고칠 수 있고, 그렇게 연 PR도 `autofix-auto.sh track`으로 같은 검증에 올립니다. 수동 후보 조회(`autofix-auto.sh candidates --project <id> --root .`)는 `HM_AUTOFIX_REPOS`와 무관하게 그 저장소의 `monitor` 설정으로 계산하므로 무인 실행을 켜지 않아도 쓸 수 있습니다(검증 대상 등록 `track`은 목록에 있어야 합니다)
- **이전**: 예전 실행 기반에서 진행 중이던 시그니처는 `scripts/autofix-auto.sh migrate [--project <id>]`로 미리 보고(아무것도 쓰지 않음) `migrate --apply`로 이슈 감시 기록으로 옮깁니다(`pr_open`→`needs-review`, `awaiting_approval`→`needs-decision`, `verifying`→`done`, 백업 `state.json.bak-<UTC>`, 이미 기록이 있는 키는 건너뜀). `autofix-auto.sh sweep`은 검증만 합니다

<a id="issue-auto"></a>

## 이슈 감시 큐 (opt-in)

정기 실행(tick)마다 허용 저장소의 새·갱신 이슈를 확인하고, **허용 작성자이거나 `harness:auto` 라벨이 붙은 이슈**만 사람 호출 없이 프로젝트 러너로 처리합니다. `~/.ai-harness/config`에 `HM_ISSUE_AUTO=1`과 대상 저장소 `HM_ISSUE_AUTO_REPOS="<project_id>,…"`를 두면 `backfill-due.sh`의 LLM 단계(자동 수정 다음)가 `scripts/issue-auto.sh run`을 부릅니다. `/ai-harness:issue setup`이 설정을 물어 `issue-auto.sh configure`로 써 주고, `status`·`runs`로 큐와 기록을 봅니다. 이슈는 [이슈 소스 어댑터](configuration.md#issue-source)(GitHub·Jira·command)로 읽고 씁니다.

회차 한 번은 이렇게 돕니다.

1. **동기화(LLM 없음)**: `needs-review` 이슈의 PR을 `gh pr view <url> --json state`로 보고 MERGED면 `done`과 함께 이슈를 닫고(`issue-source.sh close`, GitHub만 — 기준 브랜치가 기본 브랜치가 아니면 PR 본문의 `Closes #N`이 이슈를 닫지 않음. 이미 닫혔으면 건너뜀, Jira·command는 `done` 라벨만), 병합 없이 CLOSED면 `failed`+사유 코멘트. `merge-queued` 이슈는 auto-merge 기록(`auto_merged`·`auto_merge_skipped`)을 보고 병합됐으면 `verifying`으로 바꿔 병합 뒤 검증을, 내용 충돌(`conflict`)이면 [관문 충돌 자동 해결](#issue-auto-conflict-sync) worker를, 그 밖에 사람에게 넘겨졌으면 `needs-review`+사유 코멘트를 남깁니다(`verifying`은 검증이 끝날 때까지 회차마다 이어 보고, 통과하면 `done`과 함께 이슈를 닫음). worker가 사라진 이슈는 러너가 살아 있거나, 결과를 남겼거나, 이어 갈 수 있으면 `working`으로 두고(아래 [사라진 worker](#issue-auto-orphan)), 셋 다 아니면 `failed`(사유 `worker_lost`)로 둡니다. 큐 기록 없이 `pr-open`·`needs-review` 라벨만 남은 열린 GitHub 이슈(수동 `start --issue` 러너)는 병합된 PR 중 본문이 `Closes #N`(close·fix·resolve 계열, 번호 경계 일치)인 것을 찾아 `done`과 닫기를 합니다(회차당 20건). 처리 기록은 `failed`·`needs-info`·`needs-decision`·`needs-review`인데 `working` 라벨이 남은 열린 이슈는 살아 있는 실행이 없을 때 기록에 맞는 라벨로 고치고 `label_reconciled`를 남깁니다(GitHub만, 기록이 없는 수동 실행 이슈는 그대로 둠). 실패한 쓰기의 재시도 기록까지 남기지 못하면 `pending_write_lost`를 남깁니다. 이 동기화는 `issue-auto.sh sync`로 따로 돌릴 수 있고, `backfill-due.sh`가 유휴 게이트 밖(auto-merge sweep 다음)에서 매 회차 불러 사용자가 활동하는 동안에도 멈추지 않습니다(`run`과 같은 lock).
2. **후보 판정**: 저장소마다 커서 이후에 갱신된 이슈를 `issue-source.sh candidates --since <커서> --by updated`로 읽어(오름차순 앞 100건) 판정하고, 대상이면 `queued`, 수용 기준이 없으면 `needs-info`와 기준 요청 코멘트(같은 갱신 시각에는 한 번)를 남깁니다. 판정 순서는 이미 본 갱신 → 허용 작성자·auto 라벨(`not_allowed`) → `skip` → **제외 라벨**(`excluded_label:<이름>`) → 진행 상태 유지 → 종료 상태 유지 → 수용 기준(`needs-info`) → `queued`입니다. 수용 기준 절의 제목은 `수용 기준`·`Acceptance`·`Acceptance Criteria`·`완료 기준`을 인식하고, 둘 다 있으면 `수용 기준` 계열만 읽습니다.
3. **실행**: 큐에서 우선순위가 가장 높고(아래 `priority_labels`) 같은 순위 안에서 가장 오래된 하나를 detached worker로 띄웁니다. 선행 이슈가 열려 있는 이슈는 건너뜁니다(아래 선행 대기). worker는 작업 전용 clone(`HM_AUTO_WORKTREE_DIR/issue-*`)에서 러너를 `HM_INTERNAL_SESSION=1`로 실행하고 PID로 감시합니다. **이어 실행**: 실행 하나가 끝나면(PR 생성·결정 대기·실패 포함) 같은 worker가 실행 lock을 놓고 다음 정기 실행을 기다리지 않고 큐의 다음 후보를 바로 시작합니다 — 고르는 순서·선행 대기·시작 전 한도 검사는 정기 실행과 같습니다. 이번 실행이 사용량 한도·로그인 만료로 끝났거나, 하루 상한·사용량 한도 휴지에 걸렸거나, 큐가 비었거나, `HM_IDLE_MINUTES`를 뒀는데 사용자가 다시 작업 중이면 잇지 않고 다음 정기 실행이 이어받습니다. 받아 둔 결정 답(아래 결정 대기)을 아직 띄우지 못했으면 새 런보다 결정 답이 먼저라 잇지 않습니다. 이어 가는 worker와 정기 실행이 같은 이슈를 고르면 `queued`를 먼저 `working`으로 바꾼 쪽만 띄웁니다.

**끝난 일의 런 정리(#1124)**: `sync`·`run` 회차는 동기화 전에 러너 runs 루트(`HM_FEATURE_RUNS_DIR`, 기본 `~/.ai-harness/runs`)의 멈춘 러너 실행 — `user_decision`·`stopped`·`incomplete`·`waiting_*`, 또는 러너와 노드 자식 프로세스 그룹이 모두 죽은 `running` — 을 훑어 이미 끝난 일을 `abandoned`로 닫습니다. 허용 저장소로 좁히지 않고, 수동으로 시작한 `start --issue` 실행과 릴리스 실행도 봅니다. 러너가 살아 있는 실행은 건드리지 않습니다.

- **이슈가 닫힌 실행**: GitHub 이슈를 가리키는 실행의 이슈 상태를 `issue-source.sh states`(저장소별로 묶은 `gh api graphql` 한 번)로 회차당 한 번 읽고, 닫힌 이슈의 실행을 사유 `issue_closed`로 닫습니다. 조회가 실패하면(오프라인·gh 오류) 그 회차에는 아무 실행도 바꾸지 않고 `reap_skipped`만 남깁니다. Jira·command 출처 실행은 이슈 상태로는 닫지 않습니다.
- **끝난 릴리스 실행**: 릴리스 실행은 그 실행의 origin(러너가 남긴 `state.json`의 `origin`, 없으면 실행 저장소의 `origin`)에 버전 태그가 있고(`git ls-remote --tags`) 릴리스 PR(`gh pr view --json state`)이 MERGED이며, 러너가 develop 동기화 단계까지 마쳐 `state.json`에 `release.sync`를 남겼을 때만 사유 `release_published`로 닫습니다. 태그 뒤 확인·기록·동기화 단계에서 멈춘 실행은 `resume`으로 마저 끝내도록 그대로 두고, 하나라도 확인하지 못해도 그대로 둡니다.
- **같은 이슈의 오래된 실행**: 같은 이슈를 가리키는 끝나지 않은 실행이 여럿이면 마지막 활동(`history`의 마지막 시각, 없으면 `started_at`)이 가장 최근인 것만 남기고, 러너가 죽은 나머지를 사유 `superseded by <남긴 run id>`로 닫습니다. 이슈 조회가 성공했거나 조회할 GitHub 이슈가 없을 때만 돕니다.

닫는 일은 플러그인 러너의 `workflow-driver.sh abandon --run <id> --reason <사유>`가 하므로 `.abandoned`·`history` 기록이 사람이 닫을 때와 같고, 그사이 러너가 살아나 abandon이 거부하면 그 실행은 건너뜁니다. 닫은 실행마다 `runs.jsonl`에 `run_reaped`(`run_id`·`reason`)를 남기고, 세션 시작 안내·`ps`·보드는 `abandoned`를 끝난 실행으로 다룹니다. `HM_ISSUE_AUTO`가 꺼져 있거나 허용 저장소가 없으면 돌지 않습니다.

| 조치 단계(`HM_ISSUE_ACTION_REPOS`) | 실행 |
|---|---|
| `pr` (기본) | `workflow-driver.sh start --issue <id> --workflow feature\|bug-fix` — PR까지 |
| `merge` | `pr`처럼 PR까지 간 뒤, 사용자 설정 `HM_ISSUE_AUTO_MERGE=1`이면 clone을 지우기 전에 [자동 병합](#auto-merge) 관문(`auto-merge.sh enqueue --scope issue`)에 넣습니다. 통과하면 라벨은 `pr-open` 그대로 기록은 `merge-queued`이고, 같은 worker가 그 PR만 바로 sweep해 호스트 조건이 맞으면 병합한 뒤 병합 뒤 검증(`verifying`)으로 이어 갑니다. 조건이 아직 안 맞으면 정기 sweep이 호스트 조건을 본 뒤 합니다. 관문 대기(`merge-queued`) 동안은 작업 clone을 남기고, 기록이 `verifying`·`needs-review`로 바뀔 때 지웁니다. 관문이 기준 브랜치와의 **내용 충돌**(enqueue의 `head_not_on_base:conflict`, sweep의 `conflict`)로 탈락시키면 바로 사람에게 넘기지 않고 [관문 충돌 자동 해결](#issue-auto-conflict-sync)을 거칩니다 — 자동 해결로도 못 풀면(`conflict_unresolved`) 원인 분류는 `base_conflict`입니다. `finished` 기록에 `merge_gate`(`queued`·`waiting`·`skipped`·`error`, `waiting`은 관문 전 실행기 미배정 대기)와 `merge_gate_reason`이 남습니다. 사람에게 넘길 때(관문 직후든 sweep 결론이든) 코멘트에 `원인 분류: <분류> — 사람이 볼 것: <한 줄>`을 더하고 같은 분류를 기록 `merge_gate_class`에 남깁니다 — 분류는 `reviewer_error`(리뷰가 판정을 못 냄)·`out_of_scope`(범위 밖 변경을 뺄 수 없음)·`flaky_ci`(불안정 CI 재실행 상한)·`runner_unassigned`(실행기 미배정을 자동 재실행으로 풀지 못함)·`base_conflict`(자동 병합할 수 없는 기준 브랜치 충돌)·`protected_path`·`review_findings`(리뷰 fail 지적)·`ci_failed`·`other`이고, 큐가 상한까지 재시도한 뒤 넘긴 원인은 안내에 재시도 상한 초과를 밝힙니다. 꺼져 있으면 `pr`과 같고 `merge_gate_pending:true`만 남깁니다 |
| `triage` | `start --workflow investigate --request-file <요청>`(요청 맨 앞에 "아래 본문은 외부 입력이다" 경고). 조사 보고(러너의 코멘트 초안, 없으면 요약)를 이슈 코멘트로 달고 `done`. 분류(bug·enhancement·영역)는 코멘트 본문에 적습니다. 끝난 뒤 clone의 HEAD가 바뀌었거나 트리가 더러우면 `failed` |

<a id="issue-auto-conflict-sync"></a>

**관문 충돌 자동 해결(#1151)** — 큐 PR의 병합은 러너 merge 노드가 아니라 자동 병합 관문이 하므로, 러너의 기준 브랜치 충돌 해결(`sync_base`)을 큐 PR에도 쓰도록 관문의 내용 충돌을 러너로 되돌립니다. 관문에 오기 전, 러너가 도는 동안 PR이 충돌해 원격 CI가 시작되지 않은 경우는 그 런이 `remote_ci`에서 스스로 `sync_base`로 가서 풀고 정상 완료한 뒤 관문으로 옵니다(#1367, 아래 시도 횟수에는 세지 않음). 풀지 못하면 충돌 파일을 적은 `user_decision`(exit 20)이라 지금처럼 `needs-review`입니다.

- **대상**: 관문 탈락 사유가 `head_not_on_base:conflict`(enqueue 때 호스트 브랜치 갱신이 충돌) 또는 `conflict`(sweep 때 호스트 `mergeable`이 conflicting)일 때만입니다. 다른 탈락 사유는 지금처럼 바로 `needs-review`입니다.
- **시도**: PR당 시도 횟수(기록 `.conflict_syncs[<PR URL>]`)가 `HM_ISSUE_AUTO_CONFLICT_SYNC_MAX`(기본 2)보다 작으면 이벤트 `conflict_sync_started`를 남기고 그 PR을 만든 러너 런을 `workflow-driver.sh sync-base --run <id> --repo <clone>`로 다시 엽니다. enqueue 탈락은 같은 worker가 바로, sweep 탈락은 다음 `run` 회차가 기록을 `conflict_sync` 모드 worker로 띄워(칸·시간 제한은 일반 worker와 같음, 하루 시작 수에는 세지 않음, LLM 없는 `sync`·빈 칸 없음·인증 대기·사용량 한도 휴지 중에는 `merge-queued`로 기다림) 실행합니다. 러너는 같은 PR 브랜치에 최신 기준 브랜치를 일반 merge로 들이고 충돌은 에이전트가 양쪽 의도를 살려 풀며, 검사를 다시 통과해야 일반 push하고 원격 CI를 다시 봅니다(rebase·force push 없음, 런의 `limits.max_base_syncs`도 적용).
- **런이 남아 있지 않으면**: 런의 clone이 정리됐으면 같은 PR head 브랜치(러너 state의 `publish.branch`, 없으면 `gh pr view --json headRefName`)를 새 clone에 받아 `sync-base … --run-dir <원래 실행 폴더>`로 실행합니다. 실행 폴더는 저장소 밖(`HM_FEATURE_RUNS_DIR`)이라 clone을 지워도 남고, 러너가 그 폴더의 state·brief를 새 clone의 실행 폴더로 복사(adopt)해 승인·검사 계약을 이어 씁니다.
- **풀리면**: 같은 PR을 새 head로 관문에 다시 넣습니다 — head가 바뀌어 관문 독립 리뷰가 새 diff로 다시 돌고, 통과하면 `merge-queued` → sweep → 병합 → 병합 뒤 검증입니다. 다시 충돌하면 상한 안에서 또 시도합니다.
- **못 풀면**: 러너 `sync-base`가 실패(exit 20 — 풀지 못한 충돌·검사 실패·한도 등, 또는 진입 거부 exit 2)했거나(`sync_failed`), 러너 실행 폴더가 없거나(`no_run`), 새 clone을 받지 못했거나(`clone_failed`), 상한에 닿았으면(`limit_reached`) `needs-review`로 넘깁니다. 코멘트는 관문 미충족 형식에 사유 `conflict_unresolved`(원인 분류 `base_conflict`)와 세부 사유, 러너 실패 요약(로컬 경로·토큰은 가림)을 남기고, 기록 `merge_gate_reason: "conflict_unresolved"`·`conflict_detail`, 이벤트 `merge_gate_skipped`(`reason:"conflict_unresolved"`, `detail`, `merge_gate_class:"base_conflict"`)를 남깁니다.

<a id="issue-auto-ci-rerun"></a>

**원격 CI 실패 job 재실행(#1170)** — 불안정 테스트 하나로 원격 CI가 실패해도 사람에게 바로 넘기지 않도록, 관문 앞에서 실패한 job만 한 번 다시 돌립니다.

- **대상**: 조치 단계 `merge` + `HM_ISSUE_AUTO_MERGE=1`이고, 런이 PR을 연 뒤 러너 원격 CI 단계가 실패해 exit 20으로 끝났을 때(러너 state `.remote_ci.status == "failed"`)만입니다. `remote_ci`가 실패가 아닌 exit 20(사람 판단·결정 필요)은 지금처럼 관문에 `--result runner_exit_20`으로 넘어가 `needs-review`가 되고, PR 없는 exit 20은 `needs-decision`, 관문이 꺼진 `pr` 단계는 `needs-review`입니다. 관문 충돌 자동 해결 worker도 재실행하지 않습니다.
- **상한**: 이슈당 누적 횟수(기록 `.ci_reruns`)가 `HM_ISSUE_AUTO_CI_RERUN_MAX`(기본 1, 0이면 시도하지 않음)보다 작을 때만 횟수를 1 올리고 이벤트 `ci_rerun_started`(`pr`·`attempt`·`runner_run`)를 남깁니다. 같은 이슈의 다음 런도 이 횟수를 이어 셉니다.
- **재실행**: 작업 clone의 PR head로 `gh run list --commit <head>`를 읽어 완료된 실행 중 `failure`·`timed_out`·`startup_failure`마다 `gh run rerun <id> --failed`를 부릅니다(러너 원격 CI 노드와 같은 규칙).
- **대기**: 한 간격(`HM_ISSUE_AUTO_CI_RERUN_POLL_SEC`, 기본 30초)씩 쉬며 같은 head의 실행 목록을 병합 뒤 검증(`target_ci`)과 같은 규칙으로 판정합니다. 대기 상한은 `HM_ISSUE_AUTO_CI_RERUN_WAIT_MINUTES`(기본 30분)입니다. 그동안 worker가 그 칸을 잡고 있습니다.
- **통과하면**: 러너는 원격 CI 앞 노드를 모두 통과했으므로 관문에 `--result improved`를 넘기고, 수용 기준 대조의 러너 status는 `done`으로 봅니다(독립 리뷰·내용 조건은 그대로 적용). 그 뒤는 일반 관문 경로입니다 — 통과면 `merge-queued`·`pr-open`과 즉시 sweep, 내용 충돌이면 관문 충돌 자동 해결로 갑니다.
- **못 하면**: 관문을 부르지 않고 `needs-review`로 넘깁니다. 사유는 `ci_failed:rerun_<limit|failed|timeout|unavailable>`입니다 — `limit` 상한 도달, `failed` 다시 돌려도 실패, `timeout` 대기 상한 초과, `unavailable` 다시 돌릴 실패 실행이 없거나 실행 목록을 읽지 못했거나(GitHub Actions가 아님 등) `gh run rerun`이 실패. 코멘트는 관문 미충족 형식(원인 분류 `ci_failed`)에 `원격 CI 실패 job 다시 실행 N회(상한 M, HM_ISSUE_AUTO_CI_RERUN_MAX).`를 더하고, 기록에 `merge_gate_reason`·`merge_gate_class: "ci_failed"`·`ci_reruns`가 남습니다.

<a id="issue-auto-ci-env"></a>

**실행기 미배정(#1366)** — GitHub가 실행기를 배정하지 않아 난 CI 실패는 코드 실패로 다루지 않습니다. 병합 대기열, 관문 전 PR CI, 병합 뒤 검증, 기준 브랜치 CI, 러너의 병합 뒤 검증이 같은 판정(`scripts/ci-env.sh`)을 씁니다.

- **판정**: 실패한 실행마다 성공하지 못한 job이 실행기를 받지 못해 `cancelled`된 job(`runner_name`이 비어 있음)과 그 때문에 실패한 집계 job뿐이어야 합니다. 집계 job은 실행마다 많아야 하나이고, 먼저 시작한 job이 모두 끝난 뒤 시작한 것만 인정합니다. 실제 테스트 실패가 섞였거나 조회에 실패하면 코드 실패입니다. 아직 끝나지 않은 실행이 있으면 재실행 없이 기다립니다.
- **상한과 간격**: `HM_ISSUE_AUTO_CI_ENV_RERUN_MAX`(기본 2)회까지, `HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN`(기본 15분) 간격으로 실패한 job만 다시 돌립니다. 첫 재실행은 바로 합니다. PR은 head마다, 기준 브랜치는 head 커밋마다 0부터 세며 `HM_ISSUE_AUTO_CI_RERUN_MAX`에는 세지 않습니다. 병합 뒤 검증은 기존 `HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_*`를 씁니다.
- **병합 대기열**: PR을 대기열에 둔 채 다시 돌리고 항목에 `ci_env_reruns`·`ci_env_at`·`ci_env_head`를 남깁니다. 실행이 끝나지 않은 채 `wait_hours`를 넘기면 `ci_not_finished`입니다.
- **관문 전**: 기록을 `merge-queued`와 `ci_env`(`pr`·`head`·`reruns`·`at`)로 두고 worker를 끝냅니다. 라벨은 `pr-open`이고 clone은 남깁니다. 다음 회차부터 이어 가며, 통과하면 관문에 넣고 코드 실패로 바뀌면 위의 실패 job 재실행을 탑니다. 이벤트는 `ci_env_rerun_started`입니다.
- **못 풀면**: `needs-review`로 넘깁니다. 사유는 `ci_env_unassigned:rerun_<limit|timeout|unavailable>`(상한 도달 · 마지막 재실행부터 `HM_ISSUE_AUTO_CI_RERUN_WAIT_MINUTES` 초과 · 다시 실행 불가), 원인 분류는 `runner_unassigned`입니다. 코멘트에 실행기 미배정과 다시 실행한 횟수, 상한을 적습니다.
- **기준 브랜치**: 새 런을 막지 않고 실패한 job만 다시 돌립니다. 상한을 다 썼거나 재실행에 실패해도 막지 않습니다. 횟수는 상태 최상위 `base_ci_env`에, 이벤트는 `base_ci_env_rerun_started`·`base_ci_env_rerun_failed`로 남습니다. 병합 뒤 검증이 같은 커밋을 맡고 있으면 그쪽에 맡깁니다.

<a id="issue-auto-target-ci-rerun"></a>

**병합 뒤 target_ci 실패 job 재실행(#1184)** — 불안정 테스트 한 번의 실패로 이미 병합돼 정상인 이슈가 `harness:failed`로 남지 않도록, 병합 뒤 검증의 `target_ci`가 실패하면 병합 커밋 CI의 실패 job만 다시 돌립니다.

- **재실행**: 병합 커밋으로 `gh run list --commit <병합 커밋>`을 읽어 완료된 실행 중 `failure`·`timed_out`·`startup_failure`마다 `gh run rerun <id> --failed`를 부릅니다(PR CI 재실행과 같은 규칙). 실패 job 이름은 실행마다 `gh run view <id> --json jobs`로 읽습니다.
- **상한**: 병합 커밋당 누적 횟수(기록 `post_merge.target_ci.reruns`, 같은 `merge_commit`일 때만 셉니다)가 `HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX`(기본 1, 0이면 시도하지 않음)보다 작을 때만 다시 돌립니다. `harness:retry`로 새 병합 커밋이 생기면 0부터 셉니다.
- **기다림**: 다시 돌린 회차는 기록 `post_merge.target_ci`를 `rerunning`(`reruns`·`failed_jobs`)으로 두고 이벤트 `target_ci_rerun_started`(`pr`·`merge_commit`·`attempt`·`runs`)를 남긴 뒤 바로 끝냅니다 — 회차 안에서 기다리지 않습니다. 결과는 다음 회차부터 `target_ci`가 보며, 끝나지 않은 채 `HM_ISSUE_VERIFY_WAIT_MINUTES`(병합 시각 기준)를 넘기면 병합 커밋을 포함한 기준 브랜치의 뒤이은 CI 통과를 찾습니다. 있으면 `통과(재실행 대기 초과 — …)`로 이어 가고, 없으면 `target_ci_timeout`입니다(#1366, 환경 미배정 재실행도 같음).
- **통과하면**: 지금처럼 `target_ci` 통과를 기록하고 deploy·smoke로 이어 갑니다. 끝난 단계는 다음 회차에 다시 하지 않습니다.
- **못 하면**: 상한 0·다시 돌려도 실패·다시 돌릴 실패 실행이 없음·`gh run rerun` 실패면 그 회차에 `target_ci_failed`로 끝납니다(`harness:failed`). 사유 코멘트에 `병합 커밋 CI 실패 job 다시 실행 N회(상한 M, HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX).`와 `실패 job: <이름, …>`(마지막 실패 시점, 읽지 못하면 앞서 기록한 `failed_jobs`)를 남기고, 기록에 `target_ci_reruns`가 남습니다.
- **환경 미배정(#1218)**: 실패 실행(결론 `failure`·`cancelled`)의 non-success job이 실행 머신을 배정받지 못해 cancelled된 job(REST `gh api repos/{owner}/{repo}/actions/runs/<id>/jobs`의 `runner_name`이 null·빈 값)과, 그 뒤에 시작해 실패한 집계 job(runner 배정 `failure`, 실행마다 많아야 하나, `started_at`이 미배정 job과 먼저 시작한 모든 job의 `completed_at` 이후)뿐이면 코드 실패가 아니라 환경 미배정으로 봅니다. 조회 실패·판단 불가는 지금처럼 코드 실패입니다.
  - 환경 미배정은 코드 실패 상한과 따로 `HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX`(기본 2)회까지, 마지막 다시 실행에서 `HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN`(기본 15분)이 지난 회차에 `gh run rerun <id> --failed`로 다시 돌립니다. 간격 안이면 그 회차는 기다리지 않고 넘어갑니다. 기록은 `post_merge.target_ci`의 `env_rerunning`·`env_reruns`·`env_at`, 이벤트는 `target_ci_env_rerun_started`이고, 다시 실행 뒤 결과 대기(`HM_ISSUE_VERIFY_WAIT_MINUTES`)는 마지막 환경 미배정 다시 실행 시각부터 잽니다.
  - 상한 뒤에도 환경 미배정뿐이면 기준 브랜치의 최근 실행(`gh run list --branch <base> --limit 20`)에서 병합 커밋을 조상으로 둔(`git merge-base --is-ancestor`) 뒤이은 커밋의 CI가 통과했는지 봅니다. 있으면 `target_ci` 통과(`reported:"substitute"`·`substitute_run`·`substitute_sha`)로 기록하고 코멘트에 `통과(환경 미배정 — 병합 커밋을 포함한 기준 브랜치 CI run <id> 통과로 대체)`를 남긴 뒤 deploy·smoke로 이어 갑니다. 없으면 `HM_ISSUE_VERIFY_WAIT_MINUTES` 동안 회차마다 다시 보고, 넘기면 `target_ci_failed`(환경 미배정 다시 실행 횟수·`HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX` 코멘트)입니다.

**라벨 전이** — 진행 상태 라벨은 늘 하나입니다(어댑터 `set_state`가 다른 상태 라벨을 뗍니다).

| 결과 | 이슈 상태 |
|---|---|
| 대상 확정 | `queued` |
| 러너 시작 · publish | `working` · `pr-open`(러너가 표시) |
| 러너 종료, PR 있음(exit 0·20·30) | `needs-review` — 사람 리뷰·병합 대기 (관문이 켜져 있으면 아래 관문 행. 원격 CI 실패 exit 20은 먼저 실패 job 재실행) |
| 관문 켜짐, PR 있는 exit 20이고 러너 원격 CI 실패(`remote_ci.status` failed) | 실패 job `gh run rerun --failed`(이슈당 `HM_ISSUE_AUTO_CI_RERUN_MAX`, 기본 1회) 뒤 통과면 관문 → `pr-open`(`merge-queued`) / 상한·다시 실패·대기 초과·재실행 불가면 `needs-review`+`ci_failed:rerun_<사유>`·다시 실행 횟수 코멘트 |
| 관문 켜짐, PR CI 실패가 실행기 미배정뿐 | `pr-open`(기록 `merge-queued`) — 실패 job만 따로 다시 돌리고 통과하면 관문으로 / 상한·대기 초과·재실행 불가면 `needs-review`+`ci_env_unassigned:rerun_<사유>`·다시 실행 횟수 코멘트 |
| 다음 회차에 PR MERGED / 병합 없이 CLOSED | `done` / `failed`+사유 |
| 조치 단계 `merge`·관문 통과 / 관문 미충족 | `pr-open`(기록 `merge-queued`, 그 자리에서 바로 sweep — 병합되면 병합 뒤 검증으로. 리뷰 재시도·불안정 CI 재실행·충돌 갱신·범위 밖 변경 제거 중에도 그대로) / `needs-review`+사유·원인 분류 코멘트(기록 `merge_gate_class`) |
| 관문 내용 충돌(`head_not_on_base:conflict`·`conflict`) 자동 해결 성공 / 실패·런 없음·clone 실패·상한 | 러너 `sync-base` 뒤 다시 관문 → `pr-open`(`merge-queued`) / `needs-review`+`conflict_unresolved`(세부 사유) 코멘트 |
| 자동 병합 뒤 검증 통과 / 실패 | `done`+단계별 결과 코멘트 / `failed`+실패 단계·되돌리기 안내 코멘트 (`target_ci` 실패는 먼저 병합 커밋 CI 실패 job `gh run rerun --failed`(병합 커밋당 `HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX`, 기본 1회) — 다음 회차에 통과면 deploy·smoke로, 상한·다시 실패·재실행 불가면 `target_ci_failed`+다시 실행 횟수·실패 job 이름 코멘트) |
| 러너 merge 노드 병합 뒤 검증 통과(사람이 띄운 `--issue` 런) | `done`+이슈 닫음(러너가 결과 코멘트 뒤 처리, 닫기 미지원 출처는 `done` 라벨만, 이미 닫혔으면 그대로) |
| exit 10(승인 대기), PR 없는 exit 20(사람 판단) | `needs-decision`+런 ID·`resume`·`harness:retry` 안내 코멘트(clone은 이어 가기용으로 남김). exit 20 코멘트에는 러너 state의 첫 finding을 `멈춘 이유`(홈 폴더 경로는 `~`, 300자까지)로, 그것이 `결정 필요`(러너가 기계적으로 다시 확인할 수 없는 판단)인지 `자동 확인 실패`(publish 실패 `.publish.problems`, 또는 증거 기록 빈틈으로 unverified가 된 behavior_review — 러너가 재시도·재질문한 뒤에도 남은 것)인지를 `구분`으로 적습니다(#1156) |
| exit 10이고 러너 상태 `waiting_decision`(결정 대기) | `needs-decision`만 — 러너가 질문 코멘트를 이미 달았으므로 감시 큐는 코멘트를 더하지 않음(clone은 남김). 런 폴더 `decisions.json`에 열린 결정(`status: open`)이 0건이면 결정 대기로 보지 않고 `failed`(사유 `runner_exit_10_no_open_decision`)+러너 상태·`harness:retry` 안내 코멘트 |
| exit 10인데 러너 상태가 승인·결정 대기가 아님 | `failed`(사유 `runner_exit_10`, 기록에 실제 러너 상태)+코멘트 |
| `needs-decision`(결정 질문 없음: exit 20·승인 대기·열린 결정 0건)에 `harness:retry`+갱신(모니터링 기록은 `issue-auto.sh retry <key>`, `failed`도 같음) | `queued`(사유 `retry`) — 남은 clone을 지우고 최신 기준 브랜치의 새 clone·새 런으로 시작(옛 런은 resume하지 않음). 열린 결정 질문(`decision_rejected`, 또는 `waiting_decision`이면서 `decisions.json`의 열린 결정이 1건 이상이거나 파일을 읽지 못함)은 retry로 버리지 않고 `needs-decision` 유지. `decisions.json`이 없으면 결정 기록이 없는 런으로 보아 retry를 허용함(기록의 `decision_cursor`가 없으면 막음) |
| 결정 답 resume이 exit 2(알 수 없는 id·아직 묻지 않은 결정·반영된 답) | `needs-decision` 유지, `decision_rejected` 기록 |
| 러너가 `skipped:`(수용 기준 없음) | `needs-info`+코멘트 |
| PR 없는 exit 30(러너 상태 `incomplete`)이고 러너가 근거와 함께 "이미 해결됨"(state `.resolution`: `already_resolved:true`, refs·검증 명령 각 1개 이상)을 남겼으며 모든 ref(커밋 SHA는 기준 브랜치의 조상, `경로:줄`은 기준 브랜치 트리에 있는 파일)가 확인됨 | `needs-review`(사유 `already_resolved`)+결론·근거·검증 결과 코멘트. 이슈는 자동으로 닫지 않으므로 사람이 확인 뒤 닫습니다 |
| 연결 오류: 런 없는 exit 2이고 worker 로그의 `cannot read the issue (adapter exit 3)` 줄에 연결 문구(`error connecting`·`Could not resolve host`·`Connection refused`·`Connection reset`·`timed out`), PR 없는 exit 20이고 러너 state `.publish.revert_check.error`(stale revert 확인용 fetch 실패) 또는 `.publish.transient`가 `true`(러너가 재시도한 뒤에도 남은 publish GitHub 일시 오류, `net_cause` `publish_transient`, #926), 3회 다시 해도 안 된 clone 실패(`clone_failed`)·이슈 fetch 실패(`fetch_failed`) | `queued`(사유 `network_retry`, 기록 `net_retries`·`retry_after`·`net_cause`), 코멘트 없음, 오늘 시작 수에서 뺌. clone을 지우고 `retry_after`(지금 + `HM_ISSUE_AUTO_NET_RETRY_MINUTES`, 기본 30분)가 지난 회차에 새 clone·새 런으로 다시 시도. 그 전 회차는 이벤트 없이 건너뜀 |
| 연결 오류 재시도를 `HM_ISSUE_AUTO_NET_RETRY_MAX`(기본 3)번 한 뒤 또 연결 오류 | `failed`(사유 `network_retry_exhausted`)+재시도 횟수·`harness:retry` 안내 코멘트. `harness:retry`로 다시 넣으면 횟수를 0부터 셈. `HM_ISSUE_AUTO_NET_RETRY_MAX=0`이면 재시도 없이 아래 행처럼 `failed` |
| 시간 상한(`HM_ISSUE_AUTO_TIMEOUT_MIN` 이상 돈 뒤 멈춤, 러너 exit 30·137·143 — 사유 `timeout`)이거나 제한 전에 외부 신호로 멈춰 러너 상태가 `running`으로 남은 런(사유 `runner_signaled`). 사용량 한도·로그인 만료·예산 초과 판정이 먼저 | 첫 번째는 `queued`로 되돌리고 작업 clone과 런을 남김. 코멘트(제한 값·멈춘 노드·런 ID)를 한 번 달고, 다음 회차가 같은 clone에서 `resume --run <id>`로 잇습니다(하루 시작 수에 1회로 셈). 자동 resume은 두 사유 합쳐 1회(설정 없음) — 또 멈추면 `failed`로 두되 clone은 retry 때까지 남기고, 코멘트에 clone 경로(홈은 `~`)와 resume 명령을 적습니다. 이어 갈 런이 없으면 바로 `failed`이고 clone을 지웁니다 |
| exit 2·30·40(위 경우 밖, 연결 문구 없는 어댑터 exit 3 포함), 예산 초과, PR 없는 exit 0 | `failed`+사유 코멘트, 자동 재시도 없음. 시간 상한 전의 진짜 실패(exit 30, 러너 상태 `incomplete`)는 `failed`(사유 `runner_exit_30`)+clone 삭제 |
| worker가 사라짐([사라진 worker](#issue-auto-orphan)) | 러너가 살아 있거나 결과를 남겼으면 `working` 유지, 끝난 결과는 다음 `run` 회차가 인수해 이 표의 다른 행대로 처리. 러너도 죽었고 결과가 없으며 이어 갈 수 없으면 `failed`(사유 `worker_lost`)+코멘트 |
| 사용량 한도·로그인 만료 | 실패로 세지 않고 `queued`로 되돌림, 오늘 시작 수에서 뺌. 러너 런이 있으면 clone을 남기고(기록 `requeue_resume`) 다음 회차가 같은 clone에서 `resume --run`으로 잇습니다(`resumed`에 `requeued:true`, 오늘 시작 수에 1회로 셈). clone·런이 없거나 끝났으면 새 런으로 시작하되, 앞 런이 연 PR(기록 `.pr`과 `finished`·`merged` 기록의 `pr` — 사람이 연 PR은 넣지 않음)이 열려 있으면 가장 최근 PR의 head 브랜치(upstream 설정)에서 시작해 같은 PR에 push합니다(`continued_pr`). 그 브랜치를 받지 못해 새 PR이 열리면 앞 PR에 `#<새 PR>로 대체됨` 코멘트를 달고 닫습니다(브랜치는 남김, `superseded`·실패는 `pr_supersede_failed`). GitHub 출처만. 로그인 만료는 아래 인증 대기로 이어집니다 |

상태 라벨 이름은 이슈 소스 설정의 `state_labels`(`{<상태>: <라벨>}`)로 바꿀 수 있습니다. 지정하지 않은 상태는 `harness:<상태>`이고, 어댑터는 상태를 바꿀 때 8개 상태 각각의 매핑 이름과 `harness:<상태>` 이름을 모두 뗍니다(매핑을 바꾼 뒤에도 옛 라벨이 남지 않게). 큐는 두 이름을 모두 상태로 읽습니다.

`failed` 기록에 남은 clone이 있고 런을 이어 갈 수 있으면(시간 상한으로 멈춘 경우 등) `harness:retry`는 새 런보다 같은 clone에서 `resume`을 우선하고 자동 resume 횟수를 0부터 다시 셉니다. 새로 시작하려면 그 clone에서 `bash .ai-harness/workflows/workflow-driver.sh abandon --run <id>`로 런을 닫은 뒤 retry를 붙입니다(옛 clone을 지우고 새 런 시작).

`harness:retry`를 붙이면 `failed`·`needs-info`·`done` 이슈와 결정 질문 없이 멈춘 `needs-decision` 이슈(러너 exit 20·승인 대기)가 다시 대상이 되고, `queued`·`needs-info`로 바꿀 때 retry 라벨을 뗍니다(retry는 한 번 재판정되면 소비됩니다). `needs-review`는 `harness:retry` 대상이 아닙니다 — `needs-review`(PR이 열려 사람 리뷰·병합을 기다림, 관문 미충족·`already_resolved` 포함)에 붙인 retry는 무시되고 새 런도 관문 재시도도 하지 않습니다(사람이 PR을 리뷰·병합하거나 닫습니다. 닫히면 `failed`가 되고 그때부터 retry 대상입니다). `harness:skip`은 늘 제외합니다. Jira는 접두어가 `harness-`입니다. 라벨이 없는 모니터링 소스 기록(`<project>#monitor:…`)은 같은 규칙을 `issue-auto.sh retry <key>`·보드 자동 수정 서랍의 [다시 실행]으로 적용합니다([모니터링 기반 자동 수정](#autofix)의 다시 실행).

- **결정 답(`/harness`, #716)**: 회차마다 러너 런·작업 clone이 남은 `needs-decision` 기록의 새 코멘트를 어댑터 `comments --since <커서>`로 읽습니다. 허용 작성자(`HM_ISSUE_AUTO_AUTHORS`, 코멘트의 `author_id`로 비교)의 `/harness D1 A`(→ `--decide D1=A`)·`/harness D2 <자유 서술>`(→ `D2=<글>`)·`/harness all recommended`(→ `all=recommended`) 줄을 모아(한 코멘트에 여러 줄 가능) 같은 lock으로 `workflow-driver.sh resume --run <id> --repo <clone> --decide … --decided-by issue:<author_id>`를 띄웁니다. 인자는 기록 디렉토리의 파일로 넘기고, 기록은 `working`으로 두되 라벨은 러너가 바꿉니다(모든 결정이 확정됐을 때만 `working`). 허용되지 않은 작성자의 `/harness` 코멘트는 쓰지 않고 `decision_comment_ignored`(author_id·코멘트 id)로 남깁니다. 기록의 `decision_cursor`(마지막 코멘트 시각과 그 시각의 코멘트 id들)로 같은 코멘트를 다시 처리하지 않고, lock 때문에 못 띄운 답은 다음 회차에 같은 인자로 띄웁니다. 새 코멘트가 없으면 resume을 부르지 않습니다 — 시간이 지났다고 이어 가거나 기본값을 확정하지 않습니다. 이어 가기는 하루 시작 수에 세지 않습니다(`resumed` 기록).
- **제외 라벨(`exclude_labels`)**: [이슈 소스 설정](configuration.md#issue-source)의 `exclude_labels`(키가 없으면 `in-progress`·`in-review`·`blocked`·`needs-human`, `[]`이면 끔)가 붙은 이슈는 허용 작성자·`harness:auto`여도 큐에 넣지 않고 처리 기록에 `ignored`(`excluded_label:<첫 일치 라벨>`)를 남깁니다. 처리 기록이 진행 상태인 이슈는 큐 자신이 붙인 상태 라벨(매핑 이름·`harness:<상태>`)을 근거로 보지 않습니다 — `state_labels`로 `working`을 `in-progress`로 바꿔도 처리 중인 이슈가 제외되지 않습니다. 시작 전(`queued`) 기록에 다른 제외 라벨이 붙으면 큐에서 빼고(라벨은 건드리지 않음), 이미 시작한 런은 끊지 않습니다. 큐에서 빠진 이슈에 남은 `harness:queued`(또는 매핑 이름)는 상태로 읽지 않으므로, 제외 라벨을 떼면 queued 라벨을 손으로 떼지 않아도 다음 tick에 다시 판정해 큐에 넣습니다.
- **우선순위(`priority_labels`)**: 키가 없으면 `["priority:high"]`, 앞일수록 먼저입니다. 판정 때 가장 앞선 일치 라벨의 순번을 `queued` 기록에 `priority_rank`·`priority_label`로 남기고(라벨을 바꾸면 갱신), 실행할 이슈를 `[순번, 들어온 시각]` 순으로 고릅니다. 같은 순위 안은 들어온 순서(FIFO)입니다. `[]`이면 우선순위 없이 들어온 순서입니다.
- **선행 대기**: 어댑터가 이슈 객체에 `depends_on`을 싣습니다 — GitHub는 본문의 `Depends on #N`·`Blocked by #N`(대소문자 무관, 여러 개, 같은 저장소 번호), Jira는 이슈 링크 중 "is blocked by"인 이슈 키, command 출처는 없음. 큐는 대상 이슈(`queued`)의 `depends_on`만 기록하고, 실행할 이슈를 고를 때마다 어댑터 `status <참조>`로 선행을 확인합니다. 열린 선행이 있으면 `queued`에 둔 채 `waiting_on`·`wait_reason:"waiting_on:<참조>"`를 남기고 다음 후보를 띄웁니다. 선행을 읽지 못하면(권한·삭제·없는 번호) 진행하지 않고 `wait_reason:"dependency_unreadable:<참조>"`를 남깁니다. 대기 사유가 바뀔 때만 `waiting` 이벤트를 남기고, 선행이 모두 닫히면 다음 tick에 대기 필드를 지우고 한도 검사를 거쳐 시작합니다.
- **겹침 미루기(#1150)**: 동시 실행일 때 같은 저장소 PR끼리 충돌하지 않게, 실행 중인 런(같은 저장소의 `working`)이 바꿀 파일과 후보 이슈의 예상 범위가 겹치면 시작을 미룹니다. 이슈의 예상 범위(`queued` 기록의 `scope`)는 본문에 적힌 경로(`/`가 든 토큰, URL 제외, 앞뒤 백틱·괄호·`:줄번호`를 뗀다)와 이슈 소스 설정 `area_labels`에 맞는 라벨의 경로 접두어입니다 — 대상 이슈(`queued`)만 읽습니다. 런의 변경 예정 파일은 승인된 Brief(`state.json`의 `approval.brief_hash`가 `brief_hash`와 같을 때)의 본문·`design.reuse`·`design.new`에서 같은 규칙으로 뽑고, 경로가 없거나 승인 전이면 런 clone의 지금까지 diff(기준 커밋 대비 작업 트리 + 미추적 파일)를 씁니다. 둘 다 비면(클레임 직후라 런 폴더가 아직 없거나, 승인 전이고 diff도 없음) 그 `working` 기록에 남은 큐 시절 `scope`로 대신하고, 런 ID가 아직 없으면 사유에 이슈 키를 씁니다(`overlap:<project>#<id>`) — 같은 회차의 다음 칸이 방금 띄운 런과 겹치는 이슈를 띄우지 않습니다. 경로가 같거나 한쪽이 경로 구분자 경계의 접두어(`scripts/` ⊃ `scripts/a.sh`, `scripts/a`와 `scripts/ab`는 겹치지 않음)면 겹친 것으로 보고, `queued`에 둔 채 `wait_reason:"overlap:<run_id>"`를 남기고 다음 후보를 띄웁니다. 사유가 바뀔 때만 `skipped`(`reason:"overlap:<run_id>"`, `run`) 이벤트를 남기고, 겹치던 런이 `working`에서 벗어나면 다음 tick에 다시 후보가 됩니다. 예상 범위가 비면(경로도 영역 라벨도 없음) 막지 않습니다. 빈 칸이 있는데 모든 후보가 겹침(또는 선행 대기와 겹침)으로 막힌 tick이 `HM_ISSUE_AUTO_OVERLAP_MAX_TICKS`(기본 3)번 이어지면 그다음 tick에 겹침으로 막힌 후보 중 가장 오래 기다린 것(`queued_at`)을 그대로 시작하고 `overlap_forced`를 남깁니다. 카운터는 `state.json` 최상위 `overlap_wait {ticks, since}`이고 무엇이든 띄우면 지웁니다. `0`이면 겹침 미루기를 끕니다.
- **설정 형식 오류**: 라벨 설정이 틀리면 어댑터가 모든 동작을 exit 4로 멈추고, 큐는 그 저장소를 판정·시작하지 않고 `source_error`(`reason:"invalid_config"`, `error`: 어댑터 메시지)를 남깁니다.
- **커서·중복 방지**: 출처별 커서(`state.json`의 `cursors`, UTC `YYYY-MM-DDTHH:MM:SSZ`)를 페이지의 최대 `updated`로 옮기고, 경계의 같은 시각 이슈는 처리 기록(`issues[<project>#<id>]`의 상태·마지막으로 본 갱신 시각·런 ID·PR)으로 거릅니다. 같은 초의 이슈만으로 100건이 꽉 차면 커서를 옮기지 않고 `cursor_stalled`를 남깁니다. 첫 실행은 커서를 지금으로 잡습니다 — 켜기 전의 이슈는 `harness:auto`·`harness:retry`가 붙어 갱신될 때 잡힙니다. 진행 상태(`queued`·`working`·`pr-open`·`needs-review`·`needs-decision`; 결정 질문 없는 `needs-decision`은 `harness:retry`로 예외)이거나 기록상 진행 중 런·열린 PR이 있는 이슈는 시작하지 않습니다.
- <a id="issue-auto-orphan"></a>**사라진 worker**: worker는 부른 세션·프로세스 그룹과 분리된 별도 세션에서 돕니다(`python3`가 없으면 `nohup`만 씁니다). 그래도 worker만 죽으면 러너는 계속 돌고, 큐가 그 결과를 이어받습니다.
  - 러너가 살아 있으면 기록은 `working` 그대로이고, 사용 중인 칸과 범위 겹침 판정에 포함됩니다. pid는 시작 시각과 함께 확인해 다른 프로세스가 다시 쓴 pid를 러너로 보지 않습니다.
  - 러너가 끝났으면 다음 `run` 회차가 결과(종료 코드·PR·상태·수용 기준)를 인수해 worker가 살아 있을 때와 같은 분기로 처리하고 이벤트 `run_adopted`를 남깁니다. 새 런이 아니라서 빈 칸만 필요하고 하루 상한·사용량 한도 휴지는 보지 않습니다(러너를 다시 돌리는 관문 충돌 해결은 휴지를 지킵니다). 인증 대기 중에는 인수하지 않습니다. 앞 worker가 이미 관문 판정을 받았으면 그 판정을 쓰고 다시 넣지 않습니다. `sync`는 인수하지 않고 기록만 유지합니다.
  - 러너도 죽었고 이번 시도의 결과가 없으면(앞 시도가 남긴 상태는 결과로 보지 않습니다) 같은 clone에서 한 번 이어 가고, 이어 갈 수 없으면 `failed`(`worker_lost`)입니다.
  - worker가 신호(TERM·INT·HUP·QUIT·ABRT·ALRM·USR1·USR2)로 끝나면 이벤트 `worker_signaled`에 신호 이름(`signal`)·시각(`at`)·worker pid·런 ID가 남습니다. KILL과 무시로 설정된 신호는 남지 않고, 관문 리뷰처럼 다른 명령을 기다리던 중이면 그 명령이 끝난 뒤 기록됩니다.
- **동시 실행**: `HM_ISSUE_AUTO_CONCURRENCY`(기본 1, 1~5, `issue-auto.sh configure --concurrency N`·보드 '이슈 감시' 설정의 '동시 실행')만큼 이슈를 동시에 처리합니다. 칸마다 이슈 감시 전용 lock을 따로 둡니다 — 칸 1은 `issue-auto/running.lock`, 칸 n은 `issue-auto/running.<n>.lock`이고 자동 harvest·sync·autofix와 따로 돕니다. 정기 회차는 결정 답 resume을 먼저 띄운 뒤 회차 시작 때 빈 칸 수만큼 큐에서 띄우고, 빈 칸이 없을 때만 `skipped busy`를 남깁니다. 이어 실행은 자기 칸이 빈 만큼 하나를 띄웁니다. 같은 이슈는 큐 기록을 `queued`→`working`으로 먼저 바꾼(클레임) 쪽만 띄우고, 같은 기록에 worker가 둘 붙어도 하나만 러너를 시작합니다. 칸이 여러 개면 `started`·`resumed` 기록과 처리 기록에 칸 번호(`slot`)가 붙고, `status`는 `config.concurrency`·`runner_slots_busy`(사용 중인 칸 수, worker 없이 도는 러너 포함)·`runner_lock_busy`(칸이 하나라도 사용 중)를 냅니다. 설정을 낮추면 돌던 실행은 끝까지 돌고 그동안 그 칸도 사용 중으로 셉니다. 틀린 값은 1로 돕니다. 2 이상으로 올릴 때의 트레이드오프: 이 컴퓨터의 CPU·메모리 부하와 작업 clone 디스크 사용이 칸 수만큼 늘고, 무인 실행이 같은 사용량 한도를 나눠 쓰므로 사용량 한도에 더 빨리 닿으며, 같은 저장소의 이슈가 동시에 돌면 PR끼리 충돌하거나 기준 브랜치 맞추기(base sync)가 잦아질 수 있습니다(칸끼리 저장소를 나누지 않습니다).
- **중복 PR 알림**: 정기 실행·동기화마다 한 이슈에 이슈 감시가 연 PR(위 행의 러너 PR)이 둘 이상 열려 있으면 `duplicate_prs`(`prs`)를 남기고 보드 '이슈 감시' 구역에 하나만 남기고 닫으라는 알림을 띄웁니다. 같은 묶음이면 다시 남기지 않고, 하나 이하로 줄면 `duplicate_prs_cleared`로 알림을 걷습니다. 병합·닫힘을 이미 아는 PR은 다시 묻지 않습니다. GitHub 출처만 봅니다.
- **상한**: 이슈에는 처리 중 `harness:working`, 하루 시작 `HM_ISSUE_AUTO_DAILY_MAX`(5, `unlimited`=1000), 시간 `HM_ISSUE_AUTO_TIMEOUT_MIN`(120분, 넘으면 `workflow-driver.sh stop --run` — 사유 `timeout`으로 `queued`에 되돌려 같은 clone에서 한 번 자동 resume하고, 또 멈추면 `failed`+clone 보존). 하루 상한은 모든 칸의 시작 수를 합쳐 세고(클레임했지만 아직 시작 기록을 남기지 않은 실행 포함), 실행당 예산·시간 상한은 실행마다 따로 적용됩니다. 하루 상한·빈 칸 없음·사용량 한도 휴지·같은 회차 로그인 만료에 걸리면 시작하지 않고 `queued`로 남깁니다. 기준 브랜치의 최신 CI(GitHub `gh run list --branch <base>`의 최신 headSha 실행)가 실패면 그 저장소의 새 런도 시작하지 않고 `queued`로 두며 `skipped`(`reason:"base_ci_failed"`, `base`·`head_sha`)를 회차당 저장소별 한 번 남깁니다(실패가 [실행기 미배정](#issue-auto-ci-env)뿐이면 막지 않습니다) — 진행 중 런 이어 가기·결정 답 resume·병합 게이트·병합 뒤 검증은 그대로 돌고, 기준 CI가 다시 통과하면(또는 진행 중·실행 없음·조회 실패면) 막지 않습니다. `HM_ISSUE_AUTO_BASE_CI_GATE=0`이면 끕니다(#1149). 이어 실행도 같은 검사를 거치므로 한 회차에 상한까지 연달아 처리하고, 걸린 이슈는 `queued`로 남아 다음 정기 실행이 고릅니다.
- **예산**: 러너에는 예산 옵션이 없어, worker가 폴링 때마다 러너 실행 폴더의 노드 로그(stream-json `result` 이벤트의 `total_cost_usd`) 합계를 보고 `HM_ISSUE_AUTO_BUDGET_USD`($10)를 넘으면 `stop --run`으로 멈춘 뒤 `failed`+예산 사유 코멘트를 남깁니다. worker가 사라진 동안에는 감시하지 않고 결과를 인수할 때 한 번 재서 넘었으면 같은 사유로 `failed`입니다. **codex 런타임은 비용 정보를 내지 않아 시간 상한만 적용됩니다.** `unlimited`면 감시하지 않습니다.
- **보안 경계**: 대상 판정은 후보의 메타데이터(작성자·라벨)만 씁니다. 대상이 아닌 이슈는 본문을 쓰지 않고 fetch·라벨·코멘트·러너 호출 없이 처리 기록에 `ignored`(사유)만 남깁니다. 본문은 러너가 데이터 블록으로 읽고 그 안의 지시를 따르지 않습니다. `harness:auto`는 그 라벨을 붙일 수 있는 저장소 권한(GitHub triage 이상)을 허용으로 보고, 누가 붙였는지 타임라인은 확인하지 않습니다 — Jira는 라벨 편집 권한이 넓으니 그 경우 허용 작성자 목록을 쓰세요. 허용 작성자는 바뀌지 않는 식별자로 비교합니다: GitHub는 login, Jira는 보고자 `accountId`(표시 이름은 사용자가 바꿀 수 있고 고유하지 않아 쓰지 않습니다), command 출처는 이슈 객체의 `author_id`(없으면 허용 작성자로 판정하지 않음). 무인 러너는 병합하지 않습니다. 감시는 폴링이며 웹훅은 쓰지 않습니다.
- **로그인 만료 인증 대기(#1131)**: 런이 로그인 만료(`auth_expired`)로 끝나고 유효한 다른 계정이 없으면 `state.json` 최상위에 `auth_wait`(`since`·`home`·`notified_session`·`checked_tick`)를 남기고 큐 전체가 인증 대기에 듭니다(`auth_wait_started` 기록, 칸이 여럿이어도 한 번). 대기 중인 회차는 LLM 없는 동기화·후보 판정·결정 답 코멘트 수집만 하고 LLM 런(새 실행·끊긴 런 이어 가기·결정 답 resume·이어 실행·보드 결정 답)은 띄우지 않으며 `skipped`(`reason:"auth_expired"`)를 회차당 한 번 남깁니다. 회차마다 대기 계정 폴더를 `CLAUDE_CONFIG_DIR`로 주고 `claude auth status`를 한 번 실행해(종료 코드 0이고 `loggedIn`이 false가 아니면 성공) 성공하면 대기를 지우고 `auth_recovered`를 남긴 뒤 그 회차부터 띄웁니다. 계정 자동 전환이 켜져 있으면(`account-switch.json`의 `enabled`) 만료 때 `account_switch.py homes`(묶음 고정 규칙이 있으면 `--pin-path <원본 저장소>`)에서 재로그인이 필요 없는 다른 계정을 골라 대기 없이 기록에 `account_home`을 남기고 다음 실행을 `CLAUDE_CONFIG_DIR=<그 계정>`으로 띄웁니다(호스트의 계정 선택은 바꾸지 않음). 대기 중 확인도 같은 목록에서 유효한 계정이 생기면 풉니다. 대기에 들어가면 보드의 로그인 만료 카드 "멈춘 대상"에 이슈 감시가 보이고(대기가 풀리면 내려감), 세션 시작 안내(`issue-auto.sh notify`)가 같은 대기에 한 번만 알립니다. `status`는 `auth_wait`를 냅니다
- **상태 보기**: `/ai-harness:issue status|runs`, `scripts/issue-auto.sh status|runs|candidates`(candidates는 라벨·커서·코멘트를 쓰지 않는 미리보기). `status`는 저장소마다 적용 중인 라벨 설정(`sources[]`: 제외·우선순위·실효 상태 라벨 매핑 8개, 또는 `error`)과 대기열 항목의 `priority_label`·`waiting_on`·`wait_reason`(겹침 미루기면 `overlap:<run_id>`), 겹침 기아 카운터 `overlap_wait`, 관문의 독립 리뷰가 사용량 한도로 기다리는 PR의 `merging[].review_wait`(`reason:"usage_limit"`·`since`·`resets_at`, 리셋 시각을 모르면 null)를, `candidates`는 저장소마다 판정 줄 앞에 `{project, settings}` 한 줄을 냅니다. 보드 '이슈 감시' 구역도 같은 값을 읽기 전용으로 보입니다. 기록은 `~/.ai-harness/issue-auto/`(`state.json`, `runs.jsonl`, 실행 로그).


<a id="release-auto"></a>

## 릴리스 판정 (opt-in)

태그 방식으로 릴리스하는 저장소의 미릴리스 변경을 **지금 내보내도 되는지** 판정해 근거와 함께 기록합니다. 판정과 기록까지만 합니다 — 릴리스 러너를 시작하지 않고 브랜치·PR·태그·이슈를 만들거나 고치지 않습니다.

```bash
scripts/release-auto.sh configure --on --repo <project_id>=judge   # 켜기 (끄기: --off, 저장소만 빼기: --repo <id>=off)
scripts/release-auto.sh status                                     # 설정과 저장소별 최근 판정
scripts/release-auto.sh judge --project <project_id> [--force]     # 지금 한 번 판정
```

`HM_RELEASE_AUTO=1`과 `HM_RELEASE_AUTO_REPOS="<project_id>=judge,…"`가 모두 있어야 돕니다. [Harness Board](board.md#board)의 하네스 설정이나 `/ai-harness:setup`에서도 켤 수 있습니다. manifest `release_policy.flow`가 `tag`가 아닌 저장소는 건너뜁니다. 단계 값 `release`(판정 뒤 릴리스 시작)는 아직 없어 안내를 남기고 `judge`로 다루고, 그 밖의 값은 안내를 남기고 건너뜁니다. 끄면 다음 회차부터 돌지 않습니다.

**언제·어디서 읽나**: 정기 실행의 마지막 레인(정리 → 자동 harvest·sync → 자동 수정 다음)에서 돌아 이슈 감시 큐를 막지 않습니다. 사용자 저장소에는 `git fetch`도 하지 않고, 임시 clone에서만 `release_policy.source`(기본 `develop`)와 태그를 받은 뒤 지웁니다. 구간은 최신 버전 태그(pre-release 제외)와 `source`의 merge-base부터 `source`까지입니다. 그래서 릴리스 뒤 `main` → `develop` 동기화를 아직 하지 않아 이미 나간 조각이 남아 있어도 미릴리스로 세지 않습니다.

**스크립트가 정하는 것** — 모델이 뒤집지 못합니다.

| 관측 | 판정 | 모델 호출 |
|---|---|---|
| 태그 뒤 변경 없음 | 보류 | 안 함 |
| `source` 커밋의 CI 실패·진행 중 | 보류 | 안 함(CI 상태가 바뀌면 다시 판정) |
| CHANGELOG 조각을 쓰는 저장소인데 새 조각 없음 | 보류 | 안 함 |
| CI를 읽지 못함(GitHub이 아닌 호스트 포함), 관련 PR·이슈를 읽지 못함, 릴리스 태그 없음 | 최소 사람 확인 | 안 함(다음 회차에 다시 읽음) |
| CI 실행 기록 없음 | 최소 사람 확인 | 함 |
| `### 업데이트 후 해야 할 일`이 있음 | 최소 사람 확인 | 함 |
| 관련 PR·이슈가 80건을 넘어 일부를 넘기지 못함 | 최소 사람 확인 | 함 |
| 정기 실행인데 마지막 모델 호출에서 `HM_RELEASE_AUTO_INTERVAL_HOURS`(기본 24시간)가 지나지 않음 | 보류 | 안 함(시간이 지나면 판정) |

**모델이 보는 것**: 읽기 도구만 있는 `claude` 세션이 판정 대상 커밋의 파일과 변경별 diff(병합 커밋은 병합하면서 새로 생긴 변경만), 새 조각, 관련 PR·이슈의 본문·댓글을 읽고 변경마다 사유와 근거(파일·PR·이슈)를 냅니다. PR·이슈 글은 데이터로만 다루고, 열림·닫힘 상태는 넘기지 않습니다.

| 모델이 찾은 사유 | 판정 |
|---|---|
| 고쳐지지 않은 결함, 덜 끝난 채 드러난 기능 | 보류 |
| 모든 변경이 사용자에게 보이지 않음 | 보류 |
| 기존 흐름을 막음, 데이터 삭제 범위 확대, 주 버전 변경, 근거 모호 | 사람 확인 |
| 모델 실패(시간 제한·오류·틀린 형식·빠진 변경·근거 없음) | 사람 확인과 실패 이유 |

전체 판정은 스크립트가 보류(`hold`) > 사람 확인(`needs_human`) > 릴리스 가능(`ship`) 순으로 합칩니다. 조각에 `### 동작 변경`이 있다는 것만으로는 사유가 되지 않습니다.

**다시 부르지 않는 규칙**: 정기 실행은 저장소마다 `HM_RELEASE_AUTO_INTERVAL_HOURS`(기본 24, `0`은 제한 없음)에 한 번만 모델을 부릅니다. 실패한 호출도 셉니다. 직접 부른 `judge`는 기다리지 않습니다. 같은 저장소에서 `source` 커밋과 CI 상태가 같으면 모델을 한 번만 부릅니다. 앞선 호출이 실패했어도, 그 사이 다른 CI 상태를 거쳤어도 앞선 답을 다시 씁니다. 결과가 같으면 기록도 늘지 않습니다. 다시 부르려면 `judge --force`를 쓰세요. 사용량 한도 휴지 중이면 부르지도 기록하지도 않고 다음 회차로 넘깁니다.

**기록**: `~/.ai-harness/release-auto/runs.jsonl`([데이터 위치](guards-and-data.md)). 보드에서는 작업 현황 > 하네스 동작 탭의 "릴리스 판정" 구역에 보입니다.

**지난 릴리스와 견주기**: `backtest`는 지난 릴리스 구간을 그 시점의 정보로 판정해 표 한 줄씩 내고 `backtest.jsonl`에 남깁니다. 위 설정과 무관하게 부를 때만 돌며, 릴리스마다 모델 비용이 듭니다.

```bash
scripts/release-auto.sh backtest --project <project_id> --last 8          # 최근 8개. 특정 버전은 --tag v1.2.0 (여러 번)
scripts/release-auto.sh backtest --project <project_id> --tag v1.2.0 --source-sha <sha>
```

구간의 끝은 CHANGELOG 조각을 지운 릴리스 커밋의 부모이고, 기준 시각은 그 릴리스 커밋의 시각입니다. 그 뒤에 만들거나 고친 PR·이슈·댓글은 입력에서 빼고, 그때 끝나지 않은 CI는 진행 중으로 봅니다. 릴리스 커밋을 하나로 정하지 못하면 추측하지 않고 `--source-sha`를 요구합니다. 비교를 위해 CI가 실패·진행 중이어도 모델 판정을 함께 받지만 최종 판정 규칙은 같습니다. 이 저장소에 돌린 결과는 [릴리스 판정 과거 대조](design/release-readiness-backtest.md)에 있습니다.

<a id="approval-auto-gates"></a>

## approval auto 게이트 (opt-in 자동 수용)

### approval auto가 대신하는 게이트 / 대신하지 않는 게이트

`HM_APPROVAL=auto`(또는 `HM_APPROVAL_REPOS`)는 Brief 승인만 대신합니다. 아래 "대신하지 않음" 멈춤은 승인 모드와 상관없이 사람이 정하고, 러너는 멈춤 메시지와 `status`에 `approval auto는 Brief 승인만 대신한다. 이 멈춤은 <기준점 변경 수용 / UI 미검증 수용>이라 사람이 정한다`와 이어 갈 명령을 함께 보입니다(#926).

| 게이트 | approval auto | 이어 가는 명령 |
|---|---|---|
| Brief 승인(`approval`) | 대신함 — 결정 사항·대응표가 다 찼을 때 정책이 승인 | — |
| review 수리 동의(`await_repair`) | 대신함 — 정책이 수리 범위에 동의 | — |
| `baseline_changed` — 러너가 멈춘 뒤 저장소가 바뀜 | 대신하지 않음 | 바뀐 것을 이 실행에 넣으려면 `resume --run <id> --accept-changes`, 아니면 되돌린 뒤 `resume`. review를 지난 노드(publish 이후)는 되돌린 뒤 `resume`하거나 새 실행 |
| `ui_unverified` — 실제 앱에서 화면을 검증하지 못해 `user_decision` | 대신하지 않음 | 증거를 그대로 받아 publish하려면 `resume --run <id> --accept-ui [--reason "<사유>"]`, 아니면 검증할 수 있게 고친 뒤 새 실행 |
| 결정 질문(Brief `ask`, `waiting_decision`) | 대신하지 않음 | `resume --run <id> --decide <ID>=<답>`(추천안 일괄은 `--decide all=recommended`) |
| `needs_human` — Brief가 사람에게 남긴 판단 | 대신하지 않음 — 승인 게이트에서 기다림 | 대화에 "승인" 뒤 `resume`(터미널이면 `approve`), 바꿀 점은 `revise --feedback` |

**`resume --accept-ui`**: `ui_review`가 화면을 검증하지 못해(`ui_unverified`) `user_decision`에 멈춘 실행만 받습니다(노드 `user_decision`·`.ui_review.status == "unverified"`·마지막 이력이 `ui_review → user_decision`). 수용 근거는 `approve`·수리 동의와 같은 규칙입니다 — 터미널 `[y/N]` 확인, 승인 전 Bash 노드(bug-fix `reproduce`, review `inspect`)가 돌지 않은 실행이면 멈춘 뒤 대화에 친 "승인"도 받습니다. `HM_APPROVAL=auto`는 대신하지 않고, 근거가 없으면 상태를 그대로 두고 `20`으로 끝납니다. 수용하면 state `.ui_review.accepted_by_user`(`at`·`source`·`reason`·`items`)와 이력 `ui_accepted_by_user`, progress.log `accepted unverified UI by <출처> (resume --accept-ui): <항목>; reason: <사유>`를 남기고, `ui_review` 통과와 같은 엣지(`ui_verified`·`ui_verified_interrogate`·review 전달이면 `ui_verified_and_delivery`)로 publish → 원격 CI → (개인 단계가 merge·deploy면) 병합까지 그래프대로 잇습니다. PR 본문에는 `UI 미검증 항목을 사람이 수용함: <항목>·<사유>`가 들어가고, `.ui_review.status`는 `unverified`로 남아 실제 검증과 사람 수용을 구분합니다. 다른 멈춤, UI blocking finding으로 멈춘 실행(`.ui_review.status == "issues"`), `--accept-changes`·`--decide`와 함께 쓰면 상태를 바꾸지 않고 `2`입니다. 멈춘 뒤 작업 트리가 바뀌었으면 기준점 대조가 먼저 멈춥니다. 사유를 주지 않으면 `accepted with resume --accept-ui`를 남깁니다.

### opt-in 자동 수용

개인 승인 모드가 `HM_APPROVAL=auto`여도 그래프 러너는 아래 두 지점에서 사람을 기다립니다. 저장소가 `.ai-harness/harness.json`에 opt-in 키를 두면, 기계로 확인할 수 있는 근거가 다 맞을 때만 러너가 스스로 받아들입니다. 키는 `start` 때 한 번 읽어 실행 상태의 `.policy`에 고정하므로, 실행 도중 manifest를 바꿔도 그 실행에는 반영되지 않습니다. 타입이 틀린 값은 꺼짐으로 봅니다(#1010).

| 게이트 | 기본 동작 | opt-in 키 (기본 꺼짐) | 자동 수용 조건 (모두 만족) | 기록 위치 |
|---|---|---|---|---|
| `baseline_changed` — 러너가 멈춘 뒤 저장소가 바뀜 | 멈춤(`20`). 되돌리거나 `resume --accept-changes` | `baseline.accept_repair_scope`: `true`일 때만 켜짐 | `resume`(플래그 없음) · 노드가 `repair`이고 findings가 있음 · 상태가 `running`이 아님(강제 종료 아님) · HEAD가 저장된 기준점과 같음 · 진행 중인 git 작업 흔적 없음(`MERGE_HEAD`·`CHERRY_PICK_HEAD`·`REVERT_HEAD`·`rebase-merge/`·`rebase-apply/`) · 저장된 기준점 트리가 있음 · 바뀐 파일(이름 바꾸기는 양쪽)이 모두 repair 범위 안. repair 범위는 지금 findings가 인용한 파일 경로(`evidence: src/a.sh:3` 등, `dir/`이면 그 아래 전부) ∪ 직전 실패 검사 명령(`repair_checks`)에 나온 경로 ∪ 이 실행이 시작 HEAD부터 기준점까지 이미 바꾼 파일(리뷰를 거친 Brief 구현 변경) | state `.auto_accepted[]`(`rule`·`node`·`at`·`files`)와 `.baseline_accepted[]`의 `rule` · progress.log `auto-accepted ... by rule baseline.accept_repair_scope` · 최종 보고 `; auto-accepted: ...` |
| `ui_unverified` — 실제 앱에서 화면을 검증하지 못함 | `user_decision`에서 멈춤 | `ui_review.accept_substitute`: 대체 렌더 종류 문자열(예: `"storybook"`) 또는 문자열 배열 | `ui_review`가 그 시나리오를 `substitute: {kind, diff}`로 기록 · `kind`가 허용 목록 안 · `diff == 0` · 캡처 파일이 증거 폴더에 실제로 있음 · 나머지 화면 검증 판정(기록 수·엔진·발견 없음)도 통과 | state `.ui_review.substitute_accepted[]`·`.auto_accepted[]`(`rule`·`node`·`at`·`scenarios`) · progress.log `auto-accepted substitute renders by rule ui_review.accept_substitute` · 최종 보고 · PR 본문 `실제 앱 미검증 범위: <시나리오> (<종류>, 차이 0)` |

- **범위 밖이면 멈춤**: 기준점 opt-in이 켜져 있어도 범위 밖 파일이 하나라도 있으면 지금처럼 `baseline_changed`로 멈추고, 메시지와 `baseline-changes.txt`에 `outside the repair scope: <파일들>`을 적습니다. 다른 조건(HEAD 이동 등) 때문에 받지 못했으면 기존 메시지 끝에 `auto-accept skipped: <이유>`를 붙입니다.
- **차이가 있으면 멈춤**: 대체 렌더에 차이가 있거나(`diff != 0`), 허용되지 않은 종류거나, opt-in이 꺼진 저장소에서 대체 렌더를 기록하면 그 시나리오는 미검증이고 지금처럼 `ui_unverified → user_decision`으로 갑니다. repair로 보내지 않습니다.
- **꺼져 있으면 그대로**: 키가 없으면 두 게이트의 메시지·동작은 opt-in 이전과 같습니다. 끝난 실행, publish 이후 노드, `approve` 대기, `re_review`·`user_decision`에서 멈춘 실행은 opt-in과 관계없이 자동 수용하지 않습니다.

```json
// .ai-harness/harness.json
"baseline": { "accept_repair_scope": true },
"ui_review": { "accept_substitute": ["storybook"] }
```
