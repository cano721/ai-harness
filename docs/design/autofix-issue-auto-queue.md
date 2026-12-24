# autofix 무인 실행 기반을 이슈 감시 큐로 합치기

- 상태: 구현 (2026-12-15)
- 범위: `scripts/autofix-auto.sh`, `scripts/autofix-guard.sh`, `scripts/issue-source.sh`, `scripts/issue-auto.sh`, `scripts/backfill-due.sh`, `skills/autofix/`
- 이슈: #1197

## 배경

자동 수정(`/autofix --auto`)과 이슈 감시(`issue-auto.sh`)는 둘 다 "후보를 고르고 → 작업 전용 clone에서 무인으로 고치고 → PR 상태를 따라간다"를 한다. 그런데 실행 기반이 둘이었다. autofix는 자기 lock(`autofix/running.lock`)·하루 상한·실행당 예산·전용 주기·headless `claude -p`를 따로 갖고, 이슈 감시는 슬롯·결정 대기·이어 가기·중복 감지·PR 호스트 실패 처리를 갖는다. 같은 문제를 두 번 풀다 보니 한쪽을 고칠 때마다 다른 쪽이 뒤처졌다.

목표는 **무인 실행 기반을 하나(이슈 감시 큐)로 합치되, autofix에만 있는 것(시그니처 판정, 외부 입력용 guard)은 그대로 두는 것**이다.

결정 번호는 이슈 #1197의 "통합을 막는 점" 1~7을 그대로 따른다: 1 소스와 기록 키, 2 권한 경계(guard), 3 수용 기준 합성, 4 분류 결과, 5 재발 재큐, 6 headless 경로, 7 이전.

## 결정 1. 소스 어댑터 `monitor`와 기록 키

`issue-source.sh`에 로컬 가상 소스 `monitor`를 둔다. 기록 ref는 `monitor:<provider>:<id>`이고 `candidates --source monitor`가 `autofix-auto.sh queue candidates`로 후보를 낸다. 이 소스는 로컬 상태(`~/.ai-harness/autofix/`)만 쓰고 이슈 트래커에는 쓰지 않는다. `close`·`states`·`clear_state`·`status`·`create`는 exit 5(지원 안 함)다. 이슈 감시 쪽에서는 소스를 하나 더 얹을 뿐이라 큐·슬롯·상태 기계를 새로 만들지 않는다.

### 큐는 공유하고 커서는 분리한다

기록 키는 `<project>#monitor:<signature>`이고 이슈 기록(`<project>#<id>`)과 같은 큐·슬롯·동시 실행 한도를 쓴다. 커서만 소스별로 `<project>#monitor`로 둔다 — 이슈 소스의 `updated` 커서에 모니터링 후보가 섞이면 한쪽이 다른 쪽 후보를 건너뛴다.

대상은 허용 목록으로 이미 정해져 있으므로(`HM_AUTOFIX_AUTO=1` + `HM_AUTOFIX_REPOS` + `monitor` 설정) 작성자·`auto` 라벨을 보지 않는다(trusted). 후보 `updated`가 기록의 `seen`과 다르면 끝난 기록(`done`·`failed`·`ignored`)을 같은 키로 다시 큐에 넣는다(재발·재시도·유예 끝). `HM_ISSUE_AUTO`가 꺼져 있어도 `HM_AUTOFIX_AUTO=1`인 저장소면 tick이 monitor 행만 돈다. 후보를 모으기 전에 `autofix-auto.sh verify --project <id>`를 먼저 돌려 `resolved`·`regressed`를 후보에 반영한다(결정 5).

### 큐가 주는 것과 주지 않는 것

중복 감지·결정 대기·이어 가기·슬롯·PR 호스트 연결 실패 처리(`adapter_unreachable`·`auth_wait`)는 이슈 기록과 같은 코드가 한다. 중복 감지(`check_duplicates`)는 **같은 기록 키**에 러너 PR이 둘 이상 열린 경우만 잡는다(`duplicate_prs`). 예외 클래스가 다른 두 시그니처가 같은 근본 원인인 경우(#1195 시나리오)는 기록 키가 달라 `check_duplicates`로는 막히지 않는다 — 아래 #1206 절차가 맡는다.

### 근본 원인이 같은 다른 시그니처(#1206)

같은 기록 키 중복(`check_duplicates`)은 그대로 두고, 다른 시그니처끼리의 중복은 에이전트 판단과 큐 연결로 막는다. 스택·메시지 유사도로 자동 판정하지 않는다.

- **입력**: `queue fetch`가 러너 입력(`--monitor-error`)에 `in_progress`를 싣는다 — 같은 프로젝트 autofix 상태에서 자기를 뺀 `pr_open`·`verifying`·`awaiting_approval` 시그니처를 최근 갱신 순으로 최대 20개, 항목 `{signature, title, pr, summary}`(제목·요약 300자). 러너 본문에는 외부 입력 경고와 함께 `## 진행 중인 다른 자동 수정` 절이 붙는다.
- **보고**: bug-fix Brief가 `duplicate_of`(`{signature, pr}` 또는 null)를 낸다. 진행 중 PR과 근본 원인이 같으면 새 PR을 열지 않고 duplicate로 보고한다. `--monitor-error` 런에서 값이 있으면 러너는 상태 `.duplicate_of`를 남기고 승인·수정 없이 `brief → user_decision`(`duplicate_of_in_progress_fix`)으로 멈춘다(exit 20). Brief는 PR·코드 변경보다 앞이라 중복 수정이 생기기 전에 멈춘다.
- **연결**: worker가 rc 20과 `.duplicate_of`를 보면 `autofix-auto.sh queue mark --state duplicate --duplicate-of <sig> [--pr <url>]`를 부른다. 대상이 같은 프로젝트에서 진행 중일 때만(lock 안에서 확인) 시그니처는 `duplicate`(`duplicate_of:{signature, pr, at}`, 시도 횟수는 되돌림), 기록은 `ignored`(reason `duplicate_of`)가 된다. 에이전트 출력도 외부 입력을 읽은 결과라 믿지 않는다 — 없는·끝난 대상이면 연결하지 않고 기존 결정 대기(`needs-decision`)로 둔다.
- **재큐 금지**: `candidates_for`는 대상이 진행 중이거나 `resolved`인 동안 `duplicate` 시그니처를 후보로 내지 않는다(옛 `linked`와 같은 방식). 대상이 그 밖의 끝 상태(PR 닫힘·포기·재발 등)로 가면 `unlinked`로 다시 낸다 — 연결이 막힘이 되지 않게 하는 최소 처리다.
- **재발 판정**: `verify`가 대상 `resolved`를 보면 연결된 시그니처를 `verifying`으로 옮기고 대상의 `pr`·`merged_at`·`merge_commit`·`deployed_at`을 받는다. 다음 판정부터 자기 meta로 같은 관찰 창 규칙을 돈다(다시 나오면 `regressed`, 조용하면 `resolved`).
- **표시**: `autofix-auto.sh status`는 `duplicate_of`와 역방향 `duplicates`를, `issue-auto.sh status`는 `linked`(`duplicate_of`가 있는 기록)를 낸다. 보드 자동 수정 화면은 중복 배지와 대상 시그니처·PR, 대상 쪽의 연결된 시그니처를 보인다.

다른 저장소 사이의 중복과 bug-fix가 아닌 그래프는 다루지 않는다.

## 결정 2. guard는 유지하고 러너에 넘긴다

에러 본문은 외부 입력이다. 노드 세션의 Bash를 빌드·테스트 명령과 좁은 git 명령으로 줄이고 모니터링 자격증명을 환경에서 뺀다. 이 정의를 `scripts/autofix-guard.sh`로 옮기고(목록은 바꾸지 않았다) `autofix-auto.sh`·`issue-auto.sh`가 source한다. 모니터링 기록만 러너에 `start --workflow bug-fix --guard <파일> --monitor-error <파일>`을 넘기고, 두 파일은 clone 밖(`issue-auto/pending/`)에 둔다. 러너 프로세스 환경에서도 같은 자격증명 목록을 지운다.

### guard를 못 쓰면 띄우지 않는다

| 상황 | 결과 |
|---|---|
| guard를 만들지 못함 | `guard_unavailable` — `failed`, 러너를 띄우지 않음 |
| 러너가 `--guard`·`--monitor-error`를 모름(옛 생성물) | `runner_no_guard` — `failed` |

guard 없이 외부 입력을 노드 세션에 넘기는 경로는 어느 경우에도 만들지 않는다.

## 결정 3. 모니터링 후보의 수용 기준 합성

이슈 감시 triage는 수용 기준이 비어 있으면 기록을 `needs-info`(`no_acceptance`)로 돌리고 작성자가 기준을 채우기를 기다린다. 모니터링 에러에는 사람이 쓴 본문도, 기준을 채워 줄 작성자도 없다. 이대로면 모든 모니터링 후보가 `needs-info`에서 멈추고 한 번도 실행되지 않는다.

그래서 monitor 소스는 수용 기준을 **늘 세 줄로 합성**한다(`autofix-auto.sh`의 `QUEUE_JQ` `acc()`, `candidates`와 `fetch`가 같은 객체를 낸다).

1. 재현 테스트가 수정 전에는 실패하고 수정 뒤에는 통과한다.
2. 프로젝트 검증 명령(테스트·빌드)이 통과한다.
3. 배포 뒤 관찰 창 동안 같은 시그니처의 에러가 다시 나오지 않는다.

세 줄은 지금 autofix가 "고쳤다"고 보는 조건 그대로다. 1·2는 러너 bug-fix 그래프(`reproduce`·`verify` 노드)가, 3은 병합 뒤 `verify`의 관찰 창(결정 5)이 판정한다. 에러 본문에서 기준을 뽑지 않으므로 외부 입력이 완료 조건을 바꾸지 못한다.

**`needs-info` 경로는 바꾸지 않는다.** 그 관문은 이슈 기록의 정상 동작이고, 소스별 예외를 triage에 넣으면 공통 큐에 monitor 전용 분기가 생긴다. 합성이 늘 세 줄을 내므로 monitor 기록은 관문을 그대로 통과하고, 만약 합성이 비게 되는 결함이 생기면 기준 없이 실행되는 대신 같은 관문에서 멈춘다(시그니처는 `failed`, `fails`는 올리지 않음 — 결정 4의 상태 매핑).

거부한 대안:

- **triage에서 `source == "monitor"`면 수용 기준 검사를 건너뛴다**: 공통 triage에 소스 분기가 생기고, 기준 없는 실행을 허용하는 구멍이 된다. 러너 brief의 기준 대응 검사(`issue_acceptance_gap`)도 원문 기준 행을 요구하므로 결국 기준이 필요하다.
- **에러 본문을 보고 LLM이 수용 기준을 쓴다**: 외부 입력(에러 메시지)이 완료 조건을 정하게 되고, 후보 수집마다 LLM 비용이 들며 결과가 실행마다 달라진다.
- **`needs-info`에서 사람이 보드로 기준을 채운다**: 모든 모니터링 에러가 사람 입력을 기다리게 되어 무인 실행의 의미가 없다.

## 결정 4. 분류 결과 매핑

러너가 triage에서 사람 판단(`user_decision`)으로 멈추고 PR이 없으면 `not_code_bug`, reproduce에서 멈추면 `not_reproducible`이다. 이 둘은 사람이 결정할 일이 아니라 "고칠 게 없다"는 판정이므로 이슈 기록은 `ignored`로 큐에서 빼고, 시그니처는 `skipped`(`outcome`에 사유)로 유예 뒤(`HM_AUTOFIX_SKIP_COOLDOWN_DAYS`) 다시 후보가 된다. 그 밖의 PR 없는 사람 판단은 결정 대기(`needs-decision`)로 남는다.

### 상태 매핑

`queue_mark`가 이슈 감시 상태를 시그니처 상태로 옮긴다. 시도 횟수는 `working`으로 처음 들어갈 때 세고, PR 없이 끝나면(되돌림·`failed`·`skipped`) 되돌린다.

| issue-auto 상태 | 시그니처 상태 | 비고 |
|---|---|---|
| `queued` | `queued` | 시도 횟수 되돌림. 후보 캐시가 있으면 제목·provider·baseline 갱신 |
| `working` | `working` | `working`·`awaiting_approval`·`pr_open`이 아닐 때 시도 +1 |
| `needs-review`·`pr-open` | `pr_open` | `fails` 0으로 |
| `needs-decision` | `awaiting_approval` | |
| `done`(PR 있음) | 그대로 | 병합·닫힘은 `verify`가 PR 상태로 `verifying`·`declined` 판정 |
| `done`(PR 없음) | `skipped`(`done_without_pr`) | 시도 되돌림 |
| `failed` | `failed` | `fails` +1, PR이 열려 있으면 그대로 |
| `needs-info` | `failed` | `fails` 올리지 않음 |
| `ignored` | `skipped` | `outcome`=`not_code_bug`·`not_reproducible` |

`verifying`·`resolved`·`regressed`·`gave_up`·`declined`는 큐가 아니라 `verify`(LLM 없음)가 정한다.

## 결정 5. 재발은 같은 키로 재큐하고 verify를 먼저 돌린다

`verify`가 `regressed`로 판정하면 다음 후보 수집에서 같은 키의 끝난 기록이 다시 `queued`가 된다. 본문에 지난 PR 목록과 재발 근거(판정 시각·관찰 시작·건수·마지막 발생·PR)를 싣고 "같은 수정을 반복하지 말고 원인을 다시 본다"를 적는다. 시도 상한(`HM_AUTOFIX_MAX_ATTEMPTS`)을 넘으면 `gave_up`이다. tick은 후보를 모으기 전에 항상 `autofix-auto.sh verify --project`를 돌려, 방금 병합·재발한 시그니처가 같은 회차에 반영되게 한다. 러너 post_merge monitor가 부르는 `track`은 `queue run`이 시그니처에 남긴 실행 ID로 같은 시도를 다시 세지 않는다.

## 결정 6. headless 경로를 두지 않는다: 러너가 있는 저장소만 받는다

| 상황 | 결과 |
|---|---|
| 러너(`workflow-driver.sh`)·`bug-fix-graph.json`이 없음 | `needs_runner` — 큐에 넣지 않고 `source_error`만 기록. headless로 대체하지 않음 |

러너가 없는 저장소는 예전 headless `claude -p` 경로로 대체하지 않고 `needs_runner`로 알리며 `/ai-harness:harness-init`을 안내한다. 이유는 거부한 대안의 "headless 경로 유지"에 적었다.

## 결정 7. 이전(migrate)과 설정 정리

`autofix-auto.sh migrate [--project P] [--apply]`는 진행 중이던 시그니처를 이슈 감시 기록으로 옮긴다. 기본은 미리보기(아무것도 쓰지 않음)이고 `--apply`만 상태 파일을 `state.json.bak-<UTC>`로 백업한 뒤 쓴다.

- `pr_open` → `needs-review`(PR 유지, 이후 동기화가 PR 상태로 정함)
- `awaiting_approval` → `needs-decision`(`run_id`·러너 디렉토리·clone 유지)
- `verifying` → `done`(재발 판정은 `verify`가 이어 감)

이미 기록이 있는 키는 건너뛰어 다시 돌려도 같다. 예전 전용 run lock(죽은 pid)과 pending 파일은 `--apply` 때 지운다. `sweep`은 검증만 하고(`HM_AUTOFIX_AUTO=1`일 때), `notify`는 승인·결정 대기를 알리지 않는다(이슈 감시가 알린다. 리뷰 지연 알림은 #1309에서 더했다). `configure`의 `--interval-minutes`·`--daily-max`·`--budget-usd`는 호출이 깨지지 않게 받기만 하고 쓰지 않는다 — 주기·상한·예산은 이슈 감시 설정을 따른다.

## 거부한 대안

- **공통 무인 실행 라이브러리**: 두 스크립트에서 슬롯·결정 대기·이어 가기·PR 동기화를 뽑아 공유 라이브러리로 만든다. 이슈 감시 코드가 이미 그 전부를 갖고 있고 테스트가 두껍다. 라이브러리화는 그 코드를 옮기고 두 호출부를 동시에 맞추는 큰 변경인데, 소스 하나를 얹는 것만으로 같은 효과를 얻는다. 두 번째 소비자가 생겨도 지금 구조(소스 어댑터)가 그대로 맞는다.
- **autofix가 트래커에 실제 이슈를 만들기(`create`)**: 후보마다 이슈를 만들어 기존 이슈 경로를 그대로 타게 한다. 모니터링 에러마다 외부 시스템에 쓰기가 생기고(권한·중복·정리), 팀 공유 트래커를 에러 잡음으로 채우며, 시그니처 판정(재발·해결)과 이슈 수명이 어긋난다. 그래서 monitor 소스는 로컬 상태만 쓰고 `create`는 exit 5다.
- **모든 무인 실행에 guard 적용**: 이슈 기록도 같은 권한 경계로 돈다. 이슈 본문은 작성자·라벨로 신뢰 범위를 이미 좁혔고 프로젝트가 그 위에서 정한 검증 명령을 쓴다. guard는 Bash를 빌드·테스트와 좁은 git으로 줄이므로 이슈 작업의 정상 흐름을 막고, 이는 이 이슈의 범위 밖 동작 변경이다. 외부 입력이 에러 본문인 모니터링 기록에만 적용한다.
- **headless 경로 유지**: 러너가 없는 저장소는 예전처럼 headless `claude -p`로 고친다. 이 경로가 있으면 전용 lock·하루 상한·예산·전용 주기와 결과 줄 파싱을 계속 유지해야 하고, 합치는 의미가 사라진다. headless는 노드 단위 guard·리뷰 강제·수리 한도가 없는 약한 경로다. 러너가 없으면 `needs_runner`로 알리고 `/ai-harness:harness-init`을 안내한다.
