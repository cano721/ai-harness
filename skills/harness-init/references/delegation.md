# 인계·대기·정리 절차

workspace 세션(조율 세션)이 멤버 코드 변경을 멤버 세션에 인계하고, 끝날 때까지 기다리고, 뒷정리하는 절차다. 인계하거나, 띄운 세션을 기다리거나 정리하기 전에 읽는다. 핵심 금지는 workspace `AGENTS.md`의 Preflight ③·⑤에도 있다.

이 문서는 workspace가 소유한다. 이 workspace에 맞게 고쳐도 되고, 하네스 동기화는 diff를 보이고 승인받은 뒤에만 바꾼다.

## 원칙

- workspace 세션은 이슈 상태 전환·브랜치/worktree 준비·인계 프롬프트 작성까지만 한다. 구현은 멤버 디렉토리(또는 그 worktree)에서 연 새 세션이나 `/cd <member>`로 옮긴 세션에서 한다.
- **멤버 워크플로를 읽었다고 workspace 세션 구현이 허용되지 않는다** — 읽어도 멤버의 hook·페르소나·권한은 로드되지 않는다. 멤버 세션을 열 방법이 없으면 구현하지 말고 사용자에게 `/cd`나 새 세션을 요청하고 멈춘다.
- 새 세션은 **완료를 알 수 있게** 연다. 이 장치 없이 사용자에게 "끝나면 알려 주겠다"고 하지 않는다. 걸 수 없으면 완료를 자동으로 알 수 없다고 말하고 확인 방법(터미널·PR)을 알려 준다.
- 인계 문구로 멤버 워크플로의 게이트(승인·리뷰)를 덮지 않는다.

## 인계 방식 고르기

| 상황 | 방식 |
|---|---|
| 조율 세션과 멤버가 모두 Claude Code (기본) | [Claude Code 백그라운드 세션](#claude-code-백그라운드-세션-기본) |
| Codex 멤버, Codex 조율 세션, 또는 `claude --bg`·`SendMessage`를 쓸 수 없음 | [완료 파일](#완료-파일-codex-또는-백그라운드-세션을-쓸-수-없을-때) |
| 사용자가 Orca 감독을 요청함 | [Orca 감독 디스패치](#orca-감독-디스패치-사용자가-요청했을-때만) |

## 인계 프롬프트

- 이슈·범위·base 브랜치·이미 정한 결정·진행 방식을 담는다.
- 화면 작업은 상태별 동선 표(상태, 보이는 것, 다음 행동)를 먼저 쓴다. 표가 없으면 빈 상태·실패·완료 뒤의 화면을 멤버 세션이 추측한다.
- 공유 enum·계약에 값을 더하는 인계는 최신 base에서 소비처를 점검하는 일을 범위에 넣는다. 새 값을 모르는 소비처는 제공자 쪽 테스트에 드러나지 않는다.
- 진행 방식의 **첫 지시**는 멤버 워크플로 파일(`.ai-harness/workflows/<name>.md`)을 Read 하고 그 그래프대로 진행하라는 것이다(예: "먼저 `.ai-harness/workflows/implement-feature.md` 를 Read 하고 그 그래프대로 진행한다"). 워크플로 이름만 적으면 범위·결정이 다 주어진 인계를 받은 멤버 세션이 할 일이 정해졌다고 보고 Preflight 의 워크플로 선택을 건너뛴다 — 본문·그래프를 읽지 않아 게이트·리뷰 루프가 빠진다.
- 멤버에 러너가 있으면 러너 시작 명령(`bash .ai-harness/workflows/workflow-driver.sh start --workflow feature|bug-fix|review|investigate --request "<요청>"`)도 함께 적는다.
- 실행 중인 러너를 멈추거나 기다리거나 이어 갈 때는 멤버의 `.ai-harness/workflows/runner-control.md`를 따르라고 적는다 — stop·wait 전에 그 파일을 Read한다.
- 더 이어 가지 않는 런은 `workflow-driver.sh abandon [--run <id>] [--reason "<사유>"]`(사유 없으면 `manual`)로 끝낸다 — 에이전트를 부르지 않고 `abandoned`로 표시하며(실행 중이면 `stop` 먼저) 그 뒤 `resume`·`approve`·`revise`는 거부된다.
- 아래 "승인 중계"의 안내와, 고른 방식의 완료 보고 지시(조율 세션 이름 또는 완료 파일 경로)를 적는다.

프롬프트를 만든 뒤 고른 방식으로 새 세션을 열어 넘기거나 사용자에게 `/cd <member>`를 요청한다.

## 승인 중계

**승인은 기본으로 workspace 대화에서 받는다.**

- 인계 프롬프트에 "러너가 승인 대기(Brief)에 닿으면 터미널에서 기다리지 말고 Brief 경로·요약·확인이 필요한 점을 조율 세션에 보내고 답을 기다린다"를 적는다(러너도 workspace 안 멤버 실행이면 같은 안내를 찍는다).
- 조율 세션은 Brief를 받으면 사용자에게 요약을 보여 주고 workspace 대화에 `승인 <멤버 폴더 이름>`(worktree면 그 폴더 이름)을 직접 입력해 달라고 한다. 러너는 사람이 친 메시지만 승인으로 인정하므로(세션 간 메시지·`AskUserQuestion` 답은 아니다) 조율 세션이 대신 승인하지 않는다.
- 멤버 이름이 없는 "승인"은 여러 멤버가 기다릴 때 어느 Brief인지 알 수 없어 인정되지 않는다.
- 입력되면 worker 에 `resume`을, 바꿀 점이면 그 내용으로 `revise --feedback`을 하라고 보낸다.
- 승인 없이 끝까지 돌리고 싶은 멤버는 사용자가 Harness Board 설정(저장소별 승인 "자동 통과", `HM_APPROVAL_REPOS`)에서 고른다 — 에이전트가 인계 때 바꾸지 않는다.

## Claude Code 백그라운드 세션 (기본)

### 띄우기

- 멤버 디렉토리(또는 그 worktree)에서 `claude --bg -n <인계 이름> "<인계>"`로 띄운다. 인계 이름은 겹치지 않게 `<이슈 키>-<member>`처럼 짓는다.
- 권한 모드는 조율 세션과 맞춘다(bypass면 `--dangerously-skip-permissions`, 아니면 `--permission-mode <같은 모드>`, 모르면 사용자에게 묻는다) — 모드가 다르면 세션 간 메시지가 상대 쪽 사용자 승인 대기로 붙잡혔다가 만료된다.
- 승인을 묻는 모드(default)면 worker 도 승인 창에서 멈추므로, 사용자에게 `claude attach <id>`로 승인하라고 알린다.
- 멤버 cwd에서 뜨므로 멤버의 AGENTS.md·hook·페르소나·권한이 로드되고, 조율 세션과 따로 살아 있어 사용자가 `claude agents`·`claude attach <id>`로 보고 끼어들 수 있다.
- 인계 프롬프트에 조율 세션 이름(`ListAgents` 머리글의 "This session is <이름>")을 적고, 막히면 `SendMessage`로 그 세션에 묻고 끝나면 결과·PR 링크·원격 CI 상태를 보내라고 지시한다.

### 기다리기

- 띄운 뒤 `SendMessage`(to: 인계 이름, `notify_when_idle: true`, 메시지 없이 — 구독만 하고 worker 를 방해하지 않는다)로 턴 종료 알림을 구독하고 턴을 끝내 기다린다. `ListAgents`·`SendMessage`가 목록에 없으면 deferred 도구이니 `ToolSearch`로 불러온다.
- 알림은 worker 가 **턴을 끝낼 때마다** 한 번 오며 완료를 뜻하지 않는다 — 하위 에이전트를 기다리려고 턴을 끝내도 온다. 알림 요약·worker 의 메시지·대화 기록(`claude agents --json --all`이 주는 `sessionId`·`state`(`working`/`done`))으로 끝났는지 판단하고, 아니면 질문에 답하거나 다시 구독한다.
- heartbeat·ack 가 없으므로 중간 보고는 사용자에게 의미 있는 변화(완료·실패·질문·멈춤)만 전한다.
- 띄운 뒤 1~2분이 지나도 대화 기록이 생기지 않고 `working`에 머물면 백그라운드 서비스가 낡은 상태일 수 있으니 `claude respawn <id>`로 그 세션만 재시작한다(`--all`은 사용자의 다른 백그라운드 세션까지 재시작하므로 쓰지 않는다).
- 그래도 기록이 안 생기거나 `claude --bg`·`SendMessage`를 쓸 수 없는 환경이면 아래 완료 파일 방식으로 넘어간다.

### 정리

끝나면 `claude stop <id>`로 정리한다.

## Orca 감독 디스패치 (사용자가 요청했을 때만)

사용자가 Orca 감독을 요청한 경우에만 쓴다. 재시도·의존 관계 관리가 필요해 보이면 먼저 사용자에게 제안하고 확인을 받는다.

1. `orca orchestration run-create`
2. `orca orchestration worker-start --spec "<인계>" --worktree path:<member 또는 worktree> --agent claude|codex`
3. `orca orchestration check --wait --types worker_done,escalation,question`

버전에 맞는 사용법은 `orca skills get orchestration`으로 본다.

- 이 대기는 heartbeat 에도 반환되므로 heartbeat 면 다시 걸고, heartbeat 를 진행 신호로 보지 않는다 — worker 가 하위 에이전트를 기다리며 멈춰도 heartbeat 는 계속 온다. heartbeat 만 든 batch 는 사용자에게 보고하지 않고 ack 한 뒤 다시 건다.
- 대기 중 10~15분마다 `orca terminal read` 로 worker 터미널 출력이 바뀌었는지 보고, 그대로면 `orca terminal send --text "<상태 보고·진행 지시>" --enter` 로 깨운다(`orchestration send` 는 유휴 세션을 깨우지 않는다).
- 대기 상한(타임아웃)만 믿고 다시 거는 것을 반복하지 않는다.

## 완료 파일 (Codex 또는 백그라운드 세션을 쓸 수 없을 때)

### 띄우기

- Codex 멤버는 새 터미널 탭에서 `codex -C <member> "<인계>"`로 띄우고 아래 완료 파일 방식으로 기다린다.
- 인계 프롬프트 끝에 **완료 파일**을 지시한다: 성공·실패와 무관하게 끝날 때 workspace의 `.ai-harness/handoffs/<인계 이름>.done.md`(절대 경로로 적는다)에 결과·PR 링크·원격 CI 상태를 쓰게 하고, workspace 세션은 그 파일이 생길 때까지 기다린다.

### 기다리기

- 플러그인의 `scripts/wait-delegation.sh --done <완료 파일> --terminal <멤버 터미널 전체 handle> --close`를 백그라운드로 걸어 기다린다. 완료 파일·입력 대기(`awaiting_input`)·화면 정체(`stalled`)·터미널 종료·handle 불가 중 하나면 바로 끝나고 이유와 마지막 화면을 찍는다.
- 이 경로는 worker 가 조율 세션에 메시지를 보낼 수 없으므로 승인 대기는 `awaiting_input`으로 알아챈다. `awaiting_input`이면 사용자에게 바로 승인·답이 필요하다고 알리고, 승인은 "승인 중계"와 같이 `승인 <멤버>`로 받는다.
- 파일만 보는 대기 루프(`[ -f <done> ]` 폴링)는 쓰지 않는다 — 멤버가 승인·질문(특히 `approval: human` 멤버의 brief 승인 게이트)에서 멈춰도 알림이 오지 않는다.
- handle 은 `orca agent launch`·`orca terminal list`가 준 전체 ID(`term_<uuid>`)를 그대로 적는다 — 짧은 접두어는 `terminal_handle_stale`로 읽기에 실패한다.
- 기다리는 쪽은 workspace 세션이다 — 대기가 타임아웃으로 끝나면 결과를 받을 때까지 다시 건다.

### 끝난 탭 닫기

- **끝난 멤버 탭은 닫는다** — 대화형 세션은 일이 끝나도 입력 대기로 남아 세션당 수백 MB를 쥐고, 쌓이면 메모리가 바닥난다.
- `--close`는 완료 뒤 완료 파일이 최종값인지(미확인·진행 중·`user_decision`이면 두고), 화면이 일하는 중·질문 중이 아닌지 확인하고 닫은 뒤 `closed=yes|no`와 이유를 찍는다.
- `closed=no`면 이유대로 처리한다(`done_file_pending`·`busy`는 다시 걸고, `user_decision`·`awaiting_input`은 사용자에게 그 탭을 알린다).
- 사용자가 그 탭에서 이어 갈 일이 있으면 `--close`를 빼고, 대화는 `claude --resume`으로 다시 열 수 있다고 알린다.
- 닫기는 문서 규칙이 아니라 이 옵션으로 한다 — 며칠 켜 둔 조율 세션은 세션 시작 뒤에 추가된 규칙을 읽지 못한다.

## 완료 판정

인계 세션의 완료는 PR을 연 시점이 아니라 원격 PR CI 결과까지다(멤버 워크플로의 publish 이후 단계). 완료 신호·파일의 CI 상태가 미확인이면 사용자에게도 미확인으로 전한다.

완료 보고를 받으면 PR 호스트 API로 대상 브랜치를 조회해 인계한 base와 대조한다(GitHub는 `gh pr view <PR> --json baseRefName`). 다르면 완료로 전하지 않고 멤버 세션에 대상 브랜치를 고치라고 보낸다. 조회할 수 없으면 대상 브랜치를 미확인으로 전한다.

## 병합된 worktree 정리

아래 조건을 **모두** 만족하는 worktree만 정리한다. 조건을 확인할 수 없거나 하나라도 맞지 않으면 그대로 두고 이유를 기록한다.

1. 각 멤버의 `git worktree list --porcelain` 결과 중 링크된 worktree(`git -C <worktree> rev-parse --absolute-git-dir`이 `--git-common-dir`과 다름)다. 첫 항목인 멤버 원본 체크아웃은 그 브랜치의 PR이 `MERGED`여도 지우지 않는다.
2. `claude agents --json --all`·`orca worktree ps --json`으로 확인해 현재 workspace 세션이나 다른 살아 있는 세션이 쓰지 않는다.
3. PR 호스트에서 해당 브랜치의 PR이 `MERGED`다.
4. 실행 직전에 `git -C <worktree> status --porcelain`이 비어 있다.
5. 실행 직전에 `git -C <worktree> log HEAD --not --remotes`(즉 `git log HEAD --not --remotes`)도 비어 있다.
6. 중첩 clone(`.git`)이 없다.

Orca가 있으면 `orca worktree rm --delete-branch --worktree path:<worktree> --json`, 없으면 `git worktree remove <worktree>` 뒤 `git -C <repo> branch -d <branch>`를 쓴다. `-f`·`-D`를 쓰지 않는다.
