---
name: system-cleanup
description: 개발 PC(macOS·Linux·Windows)의 메모리·스왑·디스크를 점검하고 쌓인 찌꺼기를 정리한다 — 부모가 끝나 혼자 남은 개발 서버·테스트 작업자, 쉬는 Gradle·Kotlin 데몬, 다 쓴 git 워크트리, 큰 빌드·패키지 캐시. 정리는 미리 보기를 보여 주고 확인을 받은 뒤에만 한다. 사용자가 켜면(처음 쓸 때 한 번 묻는다) 하루 한 번 안전한 것만 자동 정리하고, 매시간 수치를 봐서 메모리·디스크가 기준을 넘으면 알림으로 이 스킬을 권한다. "메모리 부족해", "PC/맥 느려", "디스크 정리", "스왑 찼어", "워크트리 정리", "/system-cleanup", "메모리·디스크 부족" 알림을 보고 왔을 때, "자동 정리 뭐 했어?"에 쓴다. 코드·기능 성능 최적화에는 쓰지 않는다.
---

# system-cleanup

경로 표기: 아래 `<스크립트>` = `$ROOT/scripts/system-cleanup/cleanup.py`, `$ROOT` = 이 SKILL.md가 있는 디렉터리의 두 단계 상위(플러그인 루트). python3 표준 라이브러리만 쓴다. 윈도우에서는 `python` 으로 부른다. 사용자 데이터(설정·기록·상태)는 `~/.ai-harness/system-cleanup/`.

## 순서

1. 현황 보고: `python3 <스크립트> report` (1초 남짓) — 판정, 기준 대비 수치와 지난 24시간 추이, 자동 실행이 켜졌는지·마지막/다음 정리, 지난 7일 동안 정리한 것(언제·무엇·크기)·건너뛴 것과 이유·시험 기간에 지웠을 것·보낸 알림·오류, 메모리 사용 현황. "자동 정리 뭐 했어?"에는 이것만 돌려 답한다(`--days N` 으로 기간 조절).
   - 메모리 사용 현황만: `python3 <스크립트> memory` (1초). "메모리 누가 쓰고 있어?", "메모리 현황"에는 이것을 돌려 표 그대로 보여 준다.
     - 구성: 앱 메모리·고정(wired)·압축·파일 캐시·여유와 비율, 스왑. macOS 는 활동 모니터와 같은 계산, Linux 는 /proc/meminfo, 윈도우는 없음.
     - 구분별 합계: 개발 도구·에이전트 / 앱 / 시스템. OS 폴더(/System·/usr/libexec 등)에서 뜬 건 시스템, node·python 으로 뜬 건 개발 도구.
     - 앱별 합계 12개: 헬퍼·렌더러는 바깥 앱(.app)으로, node·python 은 실행한 스크립트·패키지 이름으로 묶는다. 24시간 전(20~28시간 전 기록)보다 늘고 준 양, 새로 뜬 앱, 24시간 전엔 컸는데 지금 없는 앱.
     - macOS 앱별 값은 압축·스왑까지 센 실제 점유량이라 합계가 전체보다 클 수 있다. 보고할 때 이 문장을 빼지 않는다.
2. 후보: `python3 <스크립트> scan` — 30초 안팎(워크트리 크기·git 조회를 6개씩 같이 돌림). 저장소 목록·캐시 크기는 하루 동안 잰 값을 다시 쓴다. 방금 새 저장소를 받았거나 캐시 크기를 새로 보려면 `--fresh`.
3. 보고: 사용자에게는 아래 순서로 빠짐없이 쓴다. 수치를 고르거나 줄여 쓰지 않는다.
   - 판정 한 줄: 정상/부족과 이유, 되찾을 수 있는 양.
   - 지금 상태 표: report 의 "지금 상태" 표 그대로(지금·기준·24시간 범위). 점검 중 값이 바뀌었으면 바뀐 이유(어떤 프로세스가 끝났는지)를 적는다.
   - 메모리 사용 현황: report 의 구성·구분별·앱별 표 그대로. 24시간 사이 크게 늘어난 앱이 있으면 한 줄로 짚는다.
   - 자동 실행: 켜짐 여부, 마지막 점검·정리, 다음 정리, 프로세스·워크트리 시험 기간.
   - 지금까지 한 일: 정리한 것 표(언제·무엇·크기·합계), 건너뜀과 이유, 시험 기간에 지웠을 것 건수·크기, 보낸 알림. 없으면 "없음"이라고 쓴다.
   - 이번에 할 수 있는 것: scan 결과를 네 묶음 표로.
     - 자동 정리 대상: 잃을 게 없는 것. 바로 정리해도 된다고 말한다. 메모리(프로세스)와 디스크(워크트리)를 나눠 적는다.
     - 확인 후 정리: 항목마다 reason 의 "못 넘은 조건"을 그대로 적는다(커밋 안 한 변경 N개·PR이 병합되지 않음·원격에 없는 커밋 N개·무시된 로컬 파일·손댄 지 N시간). 괄호의 "병합 판정"은 막은 이유가 아니라 PR 을 봤는지 git 으로 추정했는지다. 캐시는 다음 빌드가 느려짐.
     - 건드리지 않음: 쓰는 중(프로세스 작업 폴더 / 살아 있는 Claude 세션)·잠긴 워크트리. 이유를 그대로 적는다.
     - 알림만: 메모리 큰 앱과 구분. 닫을지는 사용자가 정한다.
4. 정리: 사용자가 고른 것만, 미리 보기 → 확답 → `--yes` 순서로.
   - 먼저 `--yes` 없이 돌린다 — 아무것도 지우거나 끄지 않고 할 일만 찍는다. 그 목록을 그대로 보여 주고 확답을 받는다.
   - 확답을 받으면 같은 명령에 `--yes` 를 붙여 다시 돌린다. 확답 없이 `--yes` 를 붙이지 않는다.
   - 자동 대상 전부: `clean --auto` — 시험 기간(`process_mode`·`worktree_mode` dry-run) 중이면 그 대상은 기록만 한다("기록만 (시험 기간)"). 시험 기간에 지우거나 끄려면 사용자가 고른 것만 `--ids` 로.
   - 고른 것: `clean --ids <id>,<id>` (id 는 scan 출력). 고른 항목만 다시 판정하므로 몇 초면 끝난다.
   - 확인 후 정리 항목은 지우기 전에 이유(원격에 없는 커밋 수 등)를 다시 말하고 확답을 받는다. 되돌릴 수 없다.
   - 정리 전후 수치가 출력된다. 그대로 보고하고, 끝나면 `report` 를 다시 돌려 "지금 상태"와 "한 일"이 바뀐 것을 보여 준다.
5. 자동 실행 묻기: report 의 "예약"이 `꺼짐 — 아직 묻지 않음` 이면 보고 끝에 한 번만 묻는다 — "매시간 점검하고 하루 한 번 잃을 게 없는 것만 정리하도록 켤까요? 처음 7일은 정리하지 않고 기록만 합니다."
   - 켜자고 하면 `install`. 아니라고 하면 `uninstall` — 등록된 게 없어도 "사용자가 끔"을 기록해 다음부터 묻지 않는다.
   - `꺼짐 — 사용자가 끔` 이면 묻지 않는다. 사용자가 먼저 켜 달라고 할 때만 `install`.

## 판정 기준 (스크립트가 적용)

| 대상 | 자동 정리 조건 |
|---|---|
| 개발 프로세스 (`dev_process_patterns`: next·vite·jest-worker·webpack·esbuild·turbo·storybook·gradle 테스트 작업자·uvicorn --reload·남은 MCP 서버·Playwright/Puppeteer 브라우저 등, 명령줄 앞부분에만 맞춤. java 는 클래스패스·옵션을 건너뛴 메인 클래스·`-jar` 파일에만) | 부모 끝남(유닉스 ppid 1·systemd/init, 윈도우 부모 pid 없음), 서비스 관리자가 띄운 것 아님(macOS `launchctl list` 의 작업, Linux systemd `.service` 유닛), **자식까지 포함해** TCP 소켓 0개·쉬는 중(누적·최근 2초 CPU 1% 미만), 1시간 넘게 떠 있음. 포트·서비스 조회가 실패하면 그 회차는 프로세스를 건드리지 않는다 |
| 감시 도구 (`watch_patterns`: tsc --watch·--watch·vitest·nodemon·ts-node-dev·dotnet watch·cargo watch) | 자동 정리 안 함. 위 조건 + 12시간이면 **확인 후 정리**로만 보여 준다(파일 변경을 기다리며 쉬는 게 정상이라) |
| 빌드 데몬 (`daemon_patterns`: Gradle·Kotlin) | 1시간 넘게 떠 있음, 맺어진 TCP 연결 없음(빌드 클라이언트가 붙어 있지 않음), 최근 2초 CPU 1% 미만. 끄기 직전에 다시 확인. 다른 빌드가 돌아도 그 빌드와 연결 안 된 데몬은 정리 |
| git 워크트리 | 아래 조건을 모두 넘을 때. 하나라도 못 넘으면 확인 후 정리로 가고 reason 에 못 넘은 조건이 찍힌다 |
| 끊긴 워크트리 등록 | 폴더가 없어진 등록 (`git worktree prune`) |

워크트리 조건 — 판정은 보드의 worktree 삭제와 같은 모듈(`scripts/lib/worktree_safety.py`)이 한다. 같은 워크트리면 손 뗀 시간·쓰는 중 말고는 결과와 이유가 같다.

| 조건 | 넘는 기준 | 못 넘으면 reason |
|---|---|---|
| 원본 아님 | `git worktree` 로 만든 연결된 워크트리. 원본 저장소는 막는다 | worktree가 아니라 원본 저장소 |
| 중첩 clone | 안에 다른 git 저장소가 없음 | 중첩 clone이 있어 보존함 |
| 변경 | `git status` 변경 0개 | 커밋 안 한 변경 N개 |
| 병합 | PR 호스트(GitHub 는 `gh`, Bitbucket 은 API)에 먼저 묻는다. 병합된 PR 이 지금 HEAD 를 포함하면 통과, 병합된 PR 이 없거나 HEAD 에 그 PR 에 없는 커밋이 있으면 막는다 | PR이 병합되지 않음 / 병합된 PR에 없는 커밋이 있음 |
| 원격 커밋 | PR 을 확인할 수 없을 때만(gh·인증 없음, 네트워크 오류, detached HEAD 등) git 으로 추정하고 그 사실을 reason 에 남긴다. 원격에 없는 커밋 0개면 통과. 있어도 그 내용이 이미 원격 브랜치에 들어갔으면 통과(squash 머지 판정: 같은 이름 원격 브랜치, 90일 안에 커밋된 main·master·develop·release/*·hotfix/* 에 HEAD 를 합쳐 봐 결과가 그대로면 들어간 것. git 2.38 이상에서만 — 그 전이면 경고 한 번 남기고 판정을 건너뛴다) | 원격에 없는 커밋 N개 / 원격 비교 실패 |
| 로컬 파일 | git 이 무시하지만 다시 만들 수 없는 파일 0개(.env.local·로컬 설정·메모 등). 빌드 산출물(build·dist·target·.next 등)·점으로 시작하는 도구 캐시(.cache·.pytest_cache·.eslintcache 등)·node_modules·.yarn/cache(Yarn berry, `yarn install` 로 다시 받음)·__ENV.js·next-env.d.ts 는 다시 만들 수 있어 제외. 직접 만든 파일이 들어 있기도 한 tmp·bin·out·logs·obj 와 .idea·.vscode 는 막는 쪽. 더 뺄 것은 설정 `regen_extra` | 무시된 로컬 파일 이름들 |
| 손 뗀 시간 | 마지막 git 작업 뒤 24시간(`worktree_idle_hours`) | 손댄 지 N시간 |
| 쓰는 중 아님 | 그 폴더를 작업 폴더로 쓰는 프로세스 없음, 살아 있는 Claude 세션이 그 경로로 도구를 부른 적 없음, 잠기지 않음 | 건드리지 않음 묶음으로 |
| 조회 성공 | git 상태·무시 파일·작업 폴더 조회가 모두 성공(실패를 "깨끗함"으로 보지 않는다). 새 파일은 git 설정과 무관하게 센다. 윈도우는 작업 폴더를 조회할 수 없어 워크트리를 자동으로 지우지 않는다 | git 상태 조회 실패 / 작업 폴더 조회 실패 |

- git 추정의 squash 판정은 보수적이다. 머지 뒤 원격에서 같은 줄을 또 고쳤으면 합칠 때 충돌해 "원격에 없는 커밋"으로 남는다. 워크트리를 지워도 브랜치는 저장소에 남으므로 커밋은 사라지지 않는다(detached HEAD 는 예외).
- 앞의 조건(원본 아님·중첩 clone·변경·로컬 파일)에서 막힌 워크트리는 PR 을 묻지 않는다. Bitbucket 인증값(`ATLASSIAN_USER`·`BITBUCKET_API_TOKEN`)은 환경변수 → Claude 설정(`~/.claude/settings.json`)의 `env` 순으로 찾는다.
- 지울 때는 Orca CLI 가 있으면 `orca worktree rm`, 없거나 실패하면 `git worktree remove` 를 쓴다. 강제 옵션은 쓰지 않고 로컬 브랜치는 남긴다. 지우면 log 에 브랜치·HEAD 해시·무엇으로 병합을 판정했는지(`merge`: pr·git)·squash 로 들어간 원격 브랜치를 남긴다.

- 확인 후 정리: 조건을 못 넘은 워크트리, 감시 도구, 1GB 넘는 캐시(Gradle·Maven·npm·Yarn·pnpm·pip·Playwright·Homebrew·Xcode DerivedData·휴지통). 캐시마다 지우면 어떻게 되는지가 reason 에 있다 — Maven 저장소·휴지통은 되돌릴 수 없다고 반드시 말한다. 캐시는 폴더 안 내용만 비우고, 설정 `caches` 에 루트·홈·홈의 상위 폴더를 적어도 비우지 않는다.
- 절대 안 건드림: 패턴에 안 맞는 프로세스(보안 프로그램·일반 앱 등 — 패턴 목록이 비면 아무것도 안 끈다), 쓰는 중인 워크트리, `git worktree lock` 한 워크트리.
- 정리 직전 다시 확인: pid 가 다른 프로세스로 바뀌었거나 다시 일하면, 워크트리에 그 사이 변경·커밋이 생기거나 쓰기 시작하면, 캐시는 그 캐시를 쓰는 도구(빌드·설치·IDE)가 떠 있으면 건너뛰고 `skip` 으로 기록한다. 결과의 "건너뜀: 이유" 를 그대로 보고한다.
- 예약 실행과 직접 실행은 잠금(`run.lock`)으로 겹치지 않는다. "다른 정리가 도는 중"이면 1~3분 뒤 다시.
- 워크트리를 찾는 곳: 설정 `roots` 가 비면 Claude 가 작업한 프로젝트 경로(`.claude.json` 의 projects)와 임시 폴더 아래 4단계까지.

## 자동 실행

- 등록: `python3 <스크립트> install` (macOS launchd `com.user.system-cleanup` · Linux systemd 사용자 타이머, 없으면 crontab · Windows 작업 스케줄러 `system-cleanup`). 해제: `uninstall`. 예약 실행은 플러그인 경로가 아니라 `~/.ai-harness/system-cleanup/bin/` 의 사본(`cleanup.py` 와 판정 모듈 `worktree_safety.py` 한 벌)을 부른다(플러그인 업데이트로 옛 경로가 지워져도 끊기지 않게). 업데이트 뒤 스킬을 한 번 쓰면 사본이 새 판으로 맞춰진다.
- 1시간마다 `watch`: 매번은 수치만 본다(1초 미만). 기준을 넘으면 프로세스 자동 대상만 바로 정리하고(2시간에 한 번), 그래도 넘으면 "메모리·디스크 부족 — /system-cleanup" 알림(2시간에 한 번).
- 기준: 메모리 여유 20% 미만, 디스크 여유 40GB 미만, 그리고 macOS 는 OS 의 메모리 압박 단계가 경고 이상(스왑 비율은 맥에서 늘 높아 쓰지 않음), Linux·Windows 는 스왑 75% 이상.
- 마지막 정리(`state.json` 의 `last_cleanup_at`)로부터 24시간(`cleanup_every_hours`)이 지났을 때만 후보를 찾고 자동 대상을 정리한다 → 정리했으면 알림("N건 정리, X 확보").
- 사용자가 켤 때만 등록된다. 플러그인 설치나 스킬 사용만으로는 등록하지 않는다(위 5번에서 한 번 묻는다).
- 처음 설치하면 7일 동안 프로세스도 워크트리도 정리하지 않고 "했을 것"만 기록한다(`process_dry_run_until`·`worktree_dry_run_until`). 그 기록으로 오탐이 없는지 본 뒤 자동 정리가 시작된다.
- 긴급 정리: 디스크 여유가 10GB(`emergency_disk_free_gb`, 0 이면 끔) 아래면 하루를 기다리지 않고, install 이 정한 시험 기간이어도 자동 대상 워크트리를 지운다(2시간에 한 번). 기한 없이 `worktree_mode: dry-run` 으로 둔 것은 사용자가 끈 것으로 보고 넘지 않는다. 확인 후 정리 항목은 여전히 건드리지 않는다. log 에 `emergency` 로 남는다.
- 설정 `~/.ai-harness/system-cleanup/config.json`: `process_mode`·`worktree_mode`(`auto`|`dry-run`), `process_dry_run_until`·`worktree_dry_run_until`(epoch), `schedule_declined`(uninstall 이 남김, 다시 묻지 않음), `thresholds`, `interval_min`(기본 60), `cleanup_every_hours`(기본 24), `roots`·`extra_roots`, `emergency_disk_free_gb`(기본 10), `regen_extra`(다시 만들 수 있는 무시 파일 정규식), `landed_branch_patterns`·`landed_branch_days`(squash 판정에 볼 원격 브랜치 — `regen_extra` 와 함께 보드도 이 값을 읽는다), `scan_cache_hours`(기본 24), `scan_workers`(기본 6), `dev_process_patterns`·`watch_patterns`·`daemon_patterns`, `caches`([이름, 경로, 지우면 어떻게 되나, 쓰는 도구 패턴들]). 적은 키만 기본값을 덮는다. `interval_min` 을 바꾸면 `install` 을 다시 부른다.
- 기록 `~/.ai-harness/system-cleanup/log.jsonl`(clean·would-clean·skip·notify·warn·error, 5MB 넘으면 `.1` 로 넘김), 마지막 점검과 7일치 매시간 수치(`history`, 앱별 메모리 상위 15개 포함)는 `state.json`. "자동 정리 뭐 했어?"에는 `report` 를 돌려 답한다 — log.jsonl 을 직접 훑지 않는다.
