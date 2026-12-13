# Changelog

이 파일이 릴리스 노트의 단일 출처입니다. 버전을 올릴 때 여기에 항목을 먼저 쓰고, 그 절을 그대로 GitHub 릴리스 노트로 발행합니다.

플러그인과 함께 배포되므로 네트워크 없이도 `/harness-update`가 변경점을 설명할 수 있습니다.

작업 중인 변경은 PR마다 `changelog.d/<이슈>-<요약>.md` 조각으로 쌓이고, 릴리스할 때 `scripts/release-prep.sh <version>`이 조각과 `## Unreleased`에 남은 항목을 소제목별로 합쳐 버전 절로 확정합니다. 규칙은 [CONTRIBUTING.md](CONTRIBUTING.md)에 있습니다.

## Unreleased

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

## v0.120.0 (2026-12-08)
### 새 기능

- feature 러너: Brief가 새 화면으로 판단하면 시안 2~3개를 실행 디렉터리(`design-options/`)에 HTML·캡처로 그리고, 사람이 띄운 실행은 결정 대기(`resume --decide DESIGN=<KEY>`)로 시안을 고르며, 무인 실행은 추천 시안으로 진행하고 PR 본문에 이유와 고르지 않은 시안 캡처를 남긴다 (#882)
- `stats.sh --export <file>`로 기간 집계를 경로·문구·세션 id 없이 JSON 한 파일로 내보내고, `stats.sh --import <file>...`로 여러 사람의 파일을 합쳐 팀 단위 리포트를 볼 수 있습니다. 형식이 다르거나 깨진 파일은 경고 후 건너뜁니다. (#883)
- ga: 서비스 계정 키가 없으면 gcloud 개인 로그인(Application Default Credentials)으로 GA를 조회한다. `gcloud auth application-default login --scopes=https://www.googleapis.com/auth/analytics.readonly,https://www.googleapis.com/auth/cloud-platform`로 로그인하면 되고, 어느 인증도 없으면 두 방법을 안내하고 exit 2로 끝난다. #884
- `scripts/framework-traps.sh --root <dir>`가 Spring 설정에서 기본 트랜잭션 매니저로 등록된 `ChainedTransactionManager`(`@Primary` 또는 빈 이름 `transactionManager`)를 찾아 함정 id와 설정 파일 경로를 JSON으로 낸다. 함정 정의는 `scripts/framework-traps/<id>.json` 한 파일씩이다 (#885)
- **macOS에서 러너가 도는 동안 노트북을 덮어도 잠들지 않게 할 수 있다** — `/ai-harness:setup`의 keep-awake를 고르면 러너가 하나라도 도는 동안 `pmset -a disablesleep 1`을 걸고, 러너가 모두 끝나거나 배터리 20% 미만·과열이면 자동으로 되돌리며, 재부팅 뒤 로그인하면 남은 설정을 정리합니다. sudoers에는 `pmset -a disablesleep 0|1` 두 명령만 허용하고 제거는 `setup.sh keep-awake remove`입니다. 고르지 않으면 아무것도 설치되지 않으며 Linux·Windows는 지원하지 않습니다. (#888)
- **도입 효과 비교에 대조군을 붙일 수 있습니다** — `impact.sh compare --control`이 같은 데이터 폴더에서 하네스(`.ai-harness/harness.json`·하네스 AGENTS.md)가 없는 다른 프로젝트의 세션을 대상 프로젝트의 "후" 기간과 같은 날짜 범위로 모아, 교정·작업 시간 지표를 모델별로 나눠 대조군과의 차이를 `control`에 냅니다. 대조군 세션이 20개 미만이면(전체 또는 모델별) `low_sample`을 적고 차이는 내지 않습니다. 대조군 프로젝트 경로는 출력에 넣지 않고 수만 냅니다. `--control`이 없으면 출력은 그대로입니다. (#871)
- 러너 요약 상태 표시줄(`runner-statusline.sh on`)이 켜져 있으면 지금 세션의 Claude 계정 이메일을 한 칸으로 보입니다. `~/.ai-harness/config`의 `HM_STATUSLINE_ACCOUNT=0`으로 끕니다. 하네스 설정 > 개인에서 상태를 볼 수 있습니다. (#912)
- 보드 하네스 설정 > 개인에서 폴더별로 Claude 계정을 고정할 수 있습니다. 규칙 폴더 아래와 그 저장소의 worktree에서 claude를 띄우면 고정한 계정으로 실행되고, 끄면 shim과 rc 블록이 지워집니다 (#913)
- 보드 작업 현황 카드와 세션 상세 머리에 그 세션이 쓰는 Claude 계정(설정 폴더에 로그인한 이메일)을 표시합니다. 계정을 읽지 못하면 표시하지 않습니다. (#915)

### 동작 변경

- 그래프 러너: 승인 전에 Bash를 쓰는 노드(bug-fix 재현, review 검사, polish 측정 등)가 돈 실행은 대화의 "승인"을 받지 않고 터미널 `approve`로만 승인한다. 안내 문구가 이유를 알린다. #894
- **워크플로 러너의 publish가 커밋 squash·push·PR 생성/조회를 모델 대신 직접 실행합니다** — 모델은 PR 제목·본문·커밋 메시지만 JSON으로 냅니다. `git worktree`에서 codex로 돌려도 PR까지 가고, 인증·git 메타데이터 쓰기 실패는 `publish_failed` 사유에 원인과 함께 남습니다. (#309)
- 자동 병합의 독립 리뷰가 diff를 프롬프트에 넣지 않고 임시 파일로 넘겨 끝까지 나눠 읽게 한다. 2000줄을 넘는 PR도 리뷰 없이 탈락(`diff_too_large`)하지 않는다. 끝까지 읽었다는 증명으로 diff 파일에 약 1000줄마다와 끝에 넣은 확인 마커를 pass 판정 줄에 모두 적어야 하고, 판정 줄이 없거나 마커가 빠지면 지금처럼 사람에게 넘어간다(`no_verdict`). 리뷰 예산(`HM_AUTO_MERGE_REVIEW_BUDGET_USD`)은 숫자를 적었을 때만 걸고(기본 없음), 시간 제한(`HM_AUTO_MERGE_REVIEW_TIMEOUT_SEC`)을 적지 않으면 600초 + diff 100줄당 30초다 (#916)
- 기준 브랜치가 움직여 PR이 뒤처지면 사람에게 넘기지 않고 GitHub에서 브랜치를 갱신해 새 head로 다시 판정한다. 대기열에 넣을 때(`head_not_on_base`)와, 대기 중 호스트가 뒤처졌다고 하거나(`BEHIND`) 병합이 그 이유로 거절될 때 모두 그렇다. 갱신은 보호 경로 등 내용 조건을 먼저 통과하고 호스트의 PR이 판정한 그 PR(같은 head·대상 브랜치)일 때만 한다. 새 head도 내용 조건과 CI를 다시 거치고, PR 변경분이 리뷰한 것과 바이트 같을 때만 독립 리뷰를 재사용한다. 충돌은 `head_not_on_base:conflict`, PR당 5회를 넘으면 `head_not_on_base:update_limit`으로 사람에게 넘기고, Bitbucket은 지금처럼 사람에게 넘긴다 (#916)
- `HM_HARVEST_AUTO_BUDGET_USD=unlimited`면 자동 harvest·sync 실행에 비용 상한을 걸지 않는다. 기본값 5는 그대로다 (#916)

### 버그 수정

- 계정 자동 전환 뒤 재개가 Claude Code의 '다른 계정 세션' 확인 창에 막히던 문제를 고쳤습니다. 두 계정의 조직이 같으면 '복사 후 계속'을 골라 다시 보내고, 조직이 다르거나 모르면 창을 그대로 두고 이력에 이유를 남깁니다 (#919)

## v0.119.0 (2026-12-08)
### 업데이트 후 해야 할 일

- 따로 할 일은 없습니다. 이벤트 버전이 올라 backfill이 기존 세션 기록을 자동으로 다시 추출합니다. 그 뒤 `/metrics`의 워크플로 경유율 수치가 이전보다 낮게 바뀔 수 있습니다. (#139)
- 창 앱이 열리자마자 꺼지면 `board.sh launcher install`을 한 번 실행해 다시 만드세요. (#686)
  요약: 이미 망가진 창 앱은 자동으로 고쳐지지 않습니다. `board.sh launcher install`을 한 번 실행하면 복구됩니다.

### 새 기능

- **새 세션이 미완료 러너 실행을 찾아 이어가게 안내한다** — 러너 `start`가 `state.json`에 `origin` URL과 `git_common_dir`(git common-dir 절대경로)을 함께 남기고, Claude Code 세션 시작 hook이 같은 저장소의 끝나지 않은 실행(`done`·`abandoned`·`fix_list`와 issue-auto 무인 실행 제외, 7일 안에 활동, 현재 브랜치 우선) 하나를 run·node·status·남은 finding 수·`resume` 명령(러너가 아직 도는 실행은 `wait` 명령)을 담은 한 줄로 모델 컨텍스트에 알립니다. 다른 worktree에서 시작한 실행도 원본 체크아웃의 새 세션에서 찾을 수 있습니다. (#165)
- **설치 전 30일 세션을 한 번에 LLM 정리할 수 있습니다** — `digest.sh baseline`이 설치일 전 N일(기본 30) 세션의 정리 대상 수와 비용 상한을 먼저 보여 주고, `--yes`를 붙이면 일일 상한과 별도인 상한(`--max`, 기본 `HM_DIGEST_BASELINE_MAX`=50)까지 정리합니다. `/harness-impact`는 설치 전 정리된 세션이 없을 때(`no_baseline_digests`) 이 추정을 보여 주고 확인을 받은 뒤에만 실행합니다. transcript 보관 기간(기본 30일)이 지나기 전에 설치 전 비교 근거를 남길 수 있습니다. (#213)
- **ux-writing-lint가 여러 줄로 나뉜 JSX 텍스트를 하나의 문구로 검사합니다** — 포매터가 여러 줄로 나눈 JSX 텍스트(중간 `{표현식}` 포함)를 하나의 문구로 검사·실측하고, 문구 시작 줄로 보고합니다. `--diff`에서는 바뀐 줄이 속한 문구 전체를 검사합니다. (#318)
- `harness.json`의 `ux_writing.rules`로 UX 라이팅 규칙 문서 위치(저장소 상대 경로 또는 `product_repo:<경로>`)를 고르고, 린터가 기획 저장소 정본과 로컬 복사본의 공통 절 차이를 경고한다 (#445)
- **개발 PC 메모리·디스크 정리 스킬 `/system-cleanup`** — 에이전트로 일하면 이슈마다 워크트리·개발 서버가 생기고 세션이 끝나도 남아, 몇 주면 디스크가 차고 메모리 압박 경고가 뜹니다. (#751)
  요약: "디스크 정리해줘"라고 하면 메모리·디스크 상태와 정리 후보를 보여 주고, 미리 보기로 확인을 받은 뒤 고른 것만 정리합니다. 처음 쓸 때 자동 실행을 켤지 한 번 묻고, 켜면 매시간 점검하고 하루 한 번 잃을 게 없는 것만 정리합니다.
  - 자동 정리: 부모가 끝나 혼자 남은 개발 서버·테스트 작업자, 쉬는 Gradle·Kotlin 데몬, 변경·원격에 없는 커밋(squash 로 원격에 들어간 것은 통과)·다시 만들 수 없는 로컬 파일이 없고 24시간 손대지 않은 git 워크트리, 끊긴 워크트리 등록.
  - 확인 후 정리: 조건을 못 넘은 워크트리(못 넘은 조건을 함께 표시), 감시 도구, 1GB 넘는 빌드·패키지 캐시.
  - 자동 실행을 켜면 처음 7일은 프로세스도 워크트리도 정리하지 않고 기록만 합니다. 디스크 여유가 10GB 아래면 그 기간에도 자동 대상 워크트리를 지웁니다.
  - 서비스로 등록된 프로세스(launchd 작업·systemd 서비스)와, git이 무시하는 `tmp/`·`bin/`·`logs/` 같은 폴더가 있는 워크트리는 자동으로 건드리지 않습니다.
  - 데이터는 `~/.ai-harness/system-cleanup/`. macOS·Linux·Windows, Python 3 표준 라이브러리만 씁니다.
- 기능 러너의 Brief가 화면이 바뀌는 작업일 때 디자인 절(디자인 방향, 재사용할 컴포넌트·토큰, 새로 만들 것)을 담고, deliver 단계가 설치된 `design-screen` 스킬의 절차(디자인 시스템·이웃 화면 먼저 읽기, 토큰 재사용)를 따르라고 안내합니다. 화면 변경이 없는 Brief는 그대로입니다. (#881)

### 동작 변경

- **재작업 비율이 자리표시 키·같은 브랜치 재머지를 뺀다** — 번호가 0으로만 된 이슈 키(예: `ABC-0000`)의 PR과, 같은 소스 브랜치를 다른 base(hotfix·release)에 다시 머지한 PR을 `rework.sh`가 기본으로 집계에서 뺍니다. 뺀 건수는 결과 JSON의 `excluded.placeholder_key`·`excluded.same_branch_remerge`에 나오고, harness-impact 리포트의 재작업 비율에도 반영됩니다. (#212)
- 무인 자동 병합이 harvest·issue PR에 기본으로 걸던 파일 수·줄 수 상한(harvest 3파일·40줄, issue 10파일·300줄)을 없앴습니다. 테스트 코드가 줄 수를 부풀려 정상 기능 PR 대부분이 사람 확인으로 넘어가던 문제입니다. 상한이 필요하면 사용자 설정 `HM_AUTO_MERGE_*_MAX_FILES`·`_MAX_LINES`나 저장소 manifest `auto_merge.*_max_*`에 적으면 그 값으로 걸리고(둘 다면 작은 값), 적은 값을 줄이던 플러그인 최대값(5·100·30·1000)은 없어졌습니다. CI·독립 리뷰(diff 2000줄 초과는 탈락)·금지 경로·수용 기준 조건은 그대로입니다. (#903)

### 버그 수정

- **DB 스캔 가드가 서브쿼리·JOIN·컬럼 우변으로 빠져나가던 조회를 막고, 긴 heredoc에서 시간 초과로 꺼지지 않는다** — `HM_DB_SCAN_GUARD=1`일 때 `in (select … from information_schema.triggers)` 같은 서브쿼리와 JOIN으로 끌어온 메타 테이블도 SELECT 범위마다 스키마 조건을 요구하고, JOIN이면 테이블마다 별칭을 붙인 조건(`c.table_schema = 'app' and t.table_schema = 'app'`)이 있어야 통과합니다. `table_schema = table_schema`처럼 우변이 리터럴·`database()`·바인드 자리표시가 아닌 조건은 인정하지 않습니다. 약 50KB heredoc도 짧은 시간 안에 판정하고, 64KB를 넘는 명령은 검사하지 않고 통과합니다. config에서 켠 가드는 env `=0`으로 끌 수 없다는 점을 문서에 적었습니다. (#127)
- **Codex 세션의 문서 읽기(`doc_read`)가 쓰기·검색을 읽음으로 세지 않는다** — Codex 추출기가 도구 입력에 `.ai-harness/` 경로가 보이기만 해도 읽음으로 세던 것을 고쳐, Claude와 같은 판정(셸 명령의 `cat`·`sed`·`head` 등 읽기 구간만)을 씁니다. `apply_patch`·`rg`·`cat > …`·heredoc 쓰기는 더 이상 읽음이 아니고, `/metrics`의 워크플로 경유율·하네스 프로젝트 판정이 Codex 세션에서 부풀려지지 않습니다. Claude 쪽도 `sed -e … -i`·`sed -E -i.bak …`처럼 `-i`가 첫 플래그가 아닌 in-place 편집을 읽음에서 뺍니다. (#139)
- 무인 harvest·sync(`HM_HARVEST_AUTO`·`HM_SYNC_AUTO`)가 git worktree 대신 독립 로컬 clone에서 돈다. 저장소가 macOS 보호 폴더(~/Desktop 등) 아래에 있어도 launchd로 띄운 에이전트의 git이 `not a git repository`로 실패하지 않는다. (#277)
- **Brief 검증 명령에 백틱·설명이 섞이면 승인 전에 막습니다** — Brief의 `checks`·`final_checks`에 백틱·설명(` — `)·목록 기호가 섞인 항목이 있으면 승인 전에 Brief를 다시 요청하거나(release는 user_decision) 문제 항목을 사유로 남기고, verify에서 검사 명령이 exit 127로 끝나면 "검사 명령 형식 확인" 안내를 로그와 checks 결과에 남깁니다. (#376)
- `wait-delegation.sh`: 턴이 끝나고 끝나지 않는 백그라운드 셸(dev 서버 등)만 남은 멤버 화면(`done HH:MM · N shells still running`)을 `--input-idle` 뒤 `stalled`로 알리고, 셸 개수만으로 바쁨으로 보지 않아 `--close`가 끝난 탭을 닫는다. 조율 세션 mod(harness-delegations)도 같은 판정을 쓴다. (#408)
- 끝난 실행(`done` 등)에서 저장소가 바뀐 뒤 `resume`해도 실행 상태를 `baseline_changed`로 덮어쓰지 않는다. 불일치는 `baseline_warning`으로 남기고 새 실행을 안내한다. 보드에도 완료로 남는다. (#416)
- 저장소가 바뀌어 `approve`가 막혀도 실행이 승인 대기 상태로 남아, 변경을 되돌리고 다시 `approve`하거나 `resume --accept-changes`로 이어 갈 수 있다. (#416)
- **deliver 중 `revise`가 요청을 잃거나 옛 피드백을 되살리지 않습니다** — 요청 파일을 쓰는 사이 러너가 deliver를 지났으면 `revise`가 요청을 지우고 "already past deliver"와 exit 2로 알립니다. 그 확인 뒤에 deliver가 끝나 반영되지 못한 요청은 러너가 review에 들어설 때 지우고 `progress.log`에 경고를 남깁니다. `ps`로 러너 시작 시각을 읽지 못하는 환경(샌드박스)에서는 러너가 살아 있다고 보고 상태를 덮지 않습니다. 멈춘 런을 `revise`하면 반영되지 못하고 남은 요청을 새 피드백에 합쳐, 다음 deliver에서 옛 피드백으로 Brief에 다시 돌아가지 않습니다. (#505)
- **docs drift가 한국어 조사가 붙은 단어를 npm 스크립트로 보고하지 않는다** — `harness-init --sync`의 문서 drift 검사가 `npm workspaces로`·`npm workspaces와`처럼 식별자 뒤에 붙은 조사까지 스크립트 이름으로 읽어 '문서에만 있는 npm 스크립트'로 잘못 보고하던 것을 고쳤습니다. 스크립트 이름은 영문·숫자·`:`·`_`·`-`까지만 읽습니다. (#577)
- 러너를 전용 worktree에서 띄웠을 때, 같은 저장소의 다른 worktree에서 연 Claude·Codex 대화에 친 "승인"도 `resume`이 승인으로 받습니다. 다른 저장소의 대화, 모델 메시지, 도구 출력은 여전히 받지 않습니다. (#643)
- 격리 데이터 디렉터리(`HARNESS_METRICS_DIR`)로 연 보드나 테스트 실행이 `~/Applications/Harness Board.app`을 자기 shim으로 다시 만들어, 창 앱이 켜지자마자 꺼지던 문제를 고쳤습니다. (#686)
  요약: 시험용 보드나 테스트가 더는 사용자 창 앱을 다시 만들지 않습니다. 기본 데이터 디렉터리에서 연 보드는 지금처럼 낡은 창 앱을 자동으로 다시 만듭니다.
- bug-fix 러너: Brief가 원인 위치를 `tests`로 적고 regression 노드가 `tests/**` 안만 바꿨으면, fix 노드가 아무것도 바꾸지 않아도 `fix changed nothing`으로 끝내지 않고 verify로 넘어갑니다(progress.log·state에 `fix skipped: cause fixed in regression`). bug-fix Brief에 필수 필드 `cause_location`(`production`|`tests`)이 추가됩니다. (#699)
- **상주 세션에 보낸 글이 바로 답을 받아도 카드가 '작업 중'에 멈추지 않는다** — 보드에서 상주 세션에 글을 보낸 뒤 세션이 바로 답하면 카드가 '작업 중'에 멈춰 결과 확인으로 넘어오지 않던 문제를 고쳤습니다. (#759)
- issue-source: 이슈 본문 `## 수용 기준` 절의 번호 목록(`1.`·`1)`)도 수용 기준 항목으로 읽는다. 번호 목록으로만 기준을 적은 이슈가 감시 큐에서 needs-info로 빠지던 문제를 고쳤다. (#844)
- **이슈 감시 큐 자동 병합 관문이 테스트·changelog 조각을 보호 경로로 막지 않고, 독립 리뷰가 사람에게 넘긴 이유를 남긴다** — `guard`·`identifier-scan` 이름 패턴은 이제 루트 `tests/**`·`changelog.d/**`·`docs/**` 파일에 걸지 않습니다(`scripts/db-scan-guard.sh` 같은 실제 가드, 어느 디렉토리든 `secret`·`credential`이 든 경로와 `.env`·`*.pem`·`*.key`·`CODEOWNERS`는 그대로 보호). 독립 리뷰의 판정 본문(결론·지적)은 PR마다 `~/.ai-harness/auto-merge/reviews/`에 남고 탈락 기록의 `review_file`이 그 경로를 가리키며, needs-review 코멘트에 지적 요약이 붙습니다(로컬 절대경로는 가림). 리뷰가 시간 초과·예산 초과·실행 오류·판정 줄 없음으로 판정을 못 내면 `independent_review_failed` 대신 `independent_review_error:timeout`·`budget`·`error`·`no_verdict` 등으로 기록합니다. (#869)
- **계정 자동 전환이 사용량을 모르는 보조 계정만 남았을 때도 옮기고, 옮길 곳이 없으면 이력에 남긴다** — 기본 계정이 전환 임계값을 넘었는데(또는 쓰던 보조 계정이 찼는데) 사용량을 알고 여유 있는 계정이 없으면, 다시 로그인할 필요가 없는 사용량 모름 보조 계정 중 순서상 첫 계정으로 옮기고 이력의 전환 사유에 그 점을 적습니다. 보조 계정이 찼을 때는 전환 임계값 미만인 기본 계정으로 돌아가는 것이 먼저입니다. 옮길 계정이 없으면 이력에 '건너뜀'을 한 번 남기고, 같은 상태가 이어지는 동안에는 다시 남기지 않습니다. (#905)

## v0.118.0 (2026-12-07)
### 업데이트 후 해야 할 일

- macOS에서 정기 실행 LaunchAgent(`scripts/schedule.sh install`)를 쓰고 있으면 한 번 다시 실행해 확인 간격을 1시간에서 10분으로 바꾸세요. 다시 실행하지 않아도 에이전트를 쓰는 동안에는 응답마다 주기를 확인해 10분 주기로 돕니다. (#846)

### 동작 변경

- **정기 실행이 10분마다, 사용자 활동과 상관없이 돌고 무인 실행 칸을 종류별로 나눕니다** — 정리·자동 harvest·자동 수정·이슈 감시가 마지막 실행 뒤 6시간이 지나야, 그것도 사용자가 쉬는 동안에만 돌았고, 세 종류가 실행 lock 하나를 나눠 써서 서로 밀렸습니다. 이제 주기는 `HM_AUTO_INTERVAL_MINUTES`(기본 10분)이고 LaunchAgent도 10분마다 깨우며, LLM 단계는 작업 중에도 돕니다(쉬는 동안만 돌리려면 `HM_IDLE_MINUTES=<분>`). lock은 harvest·sync / 자동 수정 / 이슈 감시로 나뉘어 종류마다 하나씩 동시에 돌 수 있고, 어느 종류든 사용량 한도에 닿으면 모든 종류가 함께 쉽니다. 무거운 세션 수집(backfill)은 `HM_COLLECT_INTERVAL_MINUTES`(기본 60분)마다, 자동 sync의 저장소 fetch는 저장소마다 `HM_SYNC_FETCH_TTL_MINUTES`(기본 60분)마다만 합니다. (#846)
  요약: 무인 작업이 훨씬 자주, 종류별로 따로 돕니다. 대신 작업 중에도 같은 사용량 한도를 씁니다.

### 버그 수정

- handsfree: 플러그인 경로에 따옴표·`$`·백틱이 있어도 훅·상태 표시줄 연결 스크립트가 깨지거나 셸에 해석되지 않습니다. 받아쓴 마지막 녹음(`utterance.wav`)은 `debug_samples`를 켰을 때만 남깁니다. 연결 스크립트 폴더와 `statusline.orig`는 소유자 전용 권한(0700/0600)으로 만듭니다. (#511)
- **`stop`이 병합 뒤 deploy·smoke·release 명령과 대기까지 멈춥니다** — 이 명령들도 노드 자식 그룹으로 돌아 `stop` 뒤 고아로 남지 않습니다. check·병합 뒤 명령은 `GIT_TERMINAL_PROMPT=0`으로 돌고, 터미널 포그라운드에서 띄운 러너의 check가 `/dev/tty`를 열면 멈춘다는 제약을 문서에 적었습니다. (#507)
- **이슈 감시 큐: 결정 질문 없이 멈춘 `needs-decision` 이슈를 `harness:retry`로 다시 처리합니다** — repair 한도 등(러너 종료 코드 20)으로 멈춘 이슈는 retry 라벨이 무시돼 다시 처리할 수 없었습니다. 이제 최신 기준 브랜치의 새 런으로 다시 처리하고 남은 clone을 정리하며, 멈춤 코멘트에 retry 방법을 적습니다. (#811)
  요약: 사람이 답할 질문이 없는데 `needs-decision`에 멈춘 이슈는 원인을 고친 뒤 `harness:retry` 라벨을 붙이면 새 런으로 다시 처리됩니다. 열린 결정 질문은 그대로 `/harness` 답으로만 이어집니다.

## v0.117.0 (2026-12-06)
### 동작 변경

- 계정 자동 전환: 기본 계정 사용량을 모를 때 리셋 시각이 지났으면 기본 계정으로 돌아가고, 보조 계정이 모두 차면 여유 있는 기본 계정으로 돌아갑니다. 사람이 직접 바꾼 계정도 최소 유지 시간 동안 덮어쓰지 않고, 모델별 주간 한도도 전환 판단에 넣습니다. 오래된 사용량은 알 수 없음으로 보며(새 설정 '사용량 유효 시간', 기본 30분), 자동 전환을 끄면 보조 계정에서 기본 계정으로 되돌립니다. (#819)

### 버그 수정

- **무인 러너·개인 설정이 export된 셸에서도 `tests/run.sh`가 사람 실행과 같은 결과를 낸다** — 러너가 넘긴 무인 표시나 `~/.ai-harness/config`의 개인 설정(`HM_APPROVAL`·`HM_DELIVERY_LEVEL_REPOS`·`HM_AUTOFIX_REPOS` 등)이 테스트에 새어 무관한 영역이 실패했다. 테스트 하네스가 시작할 때 `HM_TEST_*`를 뺀 `HM_*`·`AI_HARNESS_*`를 모두 비운다. (#805)
- 이슈 런의 수용 기준 대조가 Brief가 나눠 적은 기준을 미충족으로 판정하던 문제를 고쳤습니다. 이제 러너는 이슈 수용 기준이 원문 그대로 대응표에 오르지 않은 Brief를 다시 쓰게 합니다. (#828)
- **보드 하네스 설정의 이슈 감시(하루 상한·예산·조치 단계·무인 병합)를 바꾸면 저장 직후 화면 선택이 새 값으로 바뀐다** — 진행 중이던 갱신 때문에 다시 읽기가 버려지고, `GET /api/issue-auto`가 세션 기록의 모든 저장소를 매번 훑어 수 초 걸려 화면이 이전 값에 머물렀다. (#829)
  요약: 저장에 성공하면 보낸 값을 바로 그리고, 진행 중인 읽기가 끝난 뒤 한 번 더 읽어 서버 값과 맞춥니다. 이슈 감시 상태 읽기는 저장소 목록을 5분 동안 재사용해 빨라졌습니다.
- Claude 런타임의 리뷰 노드(feature·bug-fix·design-polish review, review 그래프 inspect·re_review)가 diff·테스트를 실행하지 못하던 문제를 고쳤습니다. 이제 리뷰 노드는 Bash로 diff를 직접 보고 관련 테스트·재현을 실행합니다. 저장소를 바꾸면 기존 읽기 노드처럼 런이 멈춥니다. 실행하지 못한 것은 리뷰 결과에 남기고, 바뀐 동작의 skills·docs 갱신도 확인합니다. (#834)
- 이슈 감시 큐: 연결 PR이 기본 브랜치가 아닌 기준 브랜치(예: develop)에 병합돼도 다음 회차에 이슈를 닫고 상태 라벨을 done으로 정리한다. PR 동기화는 사용자 활동 중에도 매 회차 돌고, 큐 기록 없이 `pr-open`·`needs-review` 라벨만 남은 이슈(수동 러너)도 정리한다 (#838)

## v0.116.0 (2026-12-06)
### 새 기능

- Orca 없이도 Claude 계정 자동 전환을 쓸 수 있습니다. `scripts/account-local.sh install`로 claude 실행 연결과 상태 표시줄 사용량 기록기를 설치하고, 하네스 설정 > 개인에서 계정을 등록하면 새로 띄운 claude가 선택된 계정으로 뜹니다. 설정·지침·확장은 공유하고 대화 기록·로그인은 계정마다 따로 둡니다. Orca가 있으면 Orca가 우선합니다. (#780)
- 러너 노드(claude)가 사용량 한도로 끝나면 리셋 시각까지 기다렸다가 같은 노드부터 자동으로 이어 갑니다. 대기 중에는 status·ps·보드에 "사용량 한도 · HH:MM에 이어 감"이 보이고 stop으로 멈출 수 있습니다. 끄려면 `~/.ai-harness/config`에 `HM_RUNNER_LIMIT_RESUME=0`을 둡니다. `HM_RUNNER_LIMIT_ACCOUNT_RETRY=1`을 켜면 계정 자동 전환에 등록한 다른 계정 폴더로 그 노드만 먼저 다시 시도합니다. codex 노드는 대상이 아닙니다. (#781)
- 러너: `workflow-driver.sh ps`로 모든 저장소의 진행 중 런(`--all`이면 끝난 런 포함)을 저장소·노드·경과·마지막 진행 줄·러너 생존과 함께 한 줄씩 본다. `status`는 노드 진입·마지막 활동 경과와 정체 경고(`HM_RUN_QUIET_MINUTES`, 기본 10분)를, `watch --once [--lines N]`은 끝나는 진행 조회를 준다. `merge`·`sync_base`는 기다리는 동안 무엇을 기다리는지 진행 줄에 남긴다. (#809)
- 조율 세션 상태 표시줄에 진행 중·대기 중인 러너 요약(이슈·노드·경과·마지막 활동)을 붙일 수 있습니다. `scripts/runner-statusline.sh on`으로 켜고 `off`로 원래 상태 표시줄로 돌아갑니다. 기본은 꺼져 있고 handsfree 상태 표시줄과 함께 쓸 수 있으며, 켜면 `refreshInterval`(30초, 이미 있으면 그대로)로 대화가 조용할 때도 갱신됩니다. 요약은 `workflow-driver.sh ps --line`이 만듭니다. (#810)

### 동작 변경

- **호출어 없는 주변 말은 기록에 글자를 남기지 않습니다** — 호출어 오인식을 찾으려고 무시한 말마다 앞머리를 적어, 며칠 켜 두면 주변 대화의 첫마디가 수천 줄 쌓였습니다. 이제 길이만 적고, 호출어와 비슷하게 받아써진 말(부르려다 빗나간 호출)만 앞머리를 남깁니다. 그런 말에는 짧은 소리로 받지 않았음을 알립니다(상태 화면 설정 "빗나간 호출 알림"으로 끕니다). (#807)
  요약: 기록에는 호출어와 비슷했던 말만 앞머리가 남습니다. 부르려다 빗나가면 낮은 소리가 나니 다시 부르세요.
- **한 단어 호출어의 변형이 늘었습니다** — 호출어를 "하네스"로 바꾸면 자동으로 채워지는 변형이 3개뿐이었고, 합성 음성 9종 실측에서 놓친 호출의 3분의 2가 "하니스"였습니다. ㅔ가 ㅣ로 받아써지는 모양과 "harness"·"안네스"를 변형에 넣습니다. (#807)
  요약: 이미 호출어를 바꿔 쓰고 있으면 상태 화면 설정에서 호출어를 다시 저장해 변형을 새로 채우세요.

### 버그 수정

- **핸즈프리가 켜져 있는데 말을 못 듣는 상태를 스스로 고칩니다** — 녹음 프로세스는 살아 있는데 소리가 들어오지 않으면 `handsfree status`는 "켜짐"인 채 아무 반응도 기록도 없었습니다. 프레임이 끊기거나 완전한 무음만 30초(`mic_stall_sec`) 이어지면 녹음을 다시 띄우고 한 번 소리로 알리며, `status`와 상태 화면이 마이크 상태와 마지막으로 소리를 들은 때를 보입니다. (#807)
  요약: 말해도 반응이 없으면 `handsfree status`의 "마이크" 줄을 보세요. 소리가 오지 않으면 녹음을 저절로 다시 띄웁니다.
- **플러그인을 업데이트하면 `handsfree start`가 듣기를 새 버전으로 다시 띄웁니다** — 떠 있던 듣기 프로세스가 옛 코드로 계속 돌아 고친 것이 닿지 않았고, `start`는 "이미 듣는 중"으로 끝났습니다. `status`도 이전 설치본으로 실행 중이면 알립니다. (#807)
  요약: 업데이트 뒤 `handsfree start`를 한 번 실행하면 지금 버전으로 다시 시작합니다. 입력 대상 세션은 그대로입니다.
- **`handsfree hooks`·`statusline`이 세션이 실제로 읽는 설정 파일을 고칩니다** — `CLAUDE_CONFIG_DIR`로 설정 폴더를 바꿔 쓰는 환경에서 `~/.claude/settings.json`만 고쳐 읽어 주기 훅과 상태 표시줄이 붙지 않았습니다. 이제 그 폴더의 `settings.json`을 고치고 고친 경로를 출력합니다. (#807)
  요약: 설정 폴더를 여럿 쓰면 쓰는 폴더의 세션에서 `handsfree hooks`·`statusline`을 한 번씩 실행하세요. `~/.claude`에 넣어 둔 것을 걷어 내려면 `CLAUDE_CONFIG_DIR` 없이 `handsfree unhook`을 실행합니다.
- 계정 자동 전환 뒤 끊긴 세션 재개: 다시 뜨는 중이라 화면에 입력 줄이 없는 세션에는 "이어서 진행해 주세요"와 Enter를 보내지 않고 다음 확인 때 다시 봅니다. 전환 직전 세션을 찾지 못하면 이력에 '세션을 찾지 못함'을 남깁니다. (#818)

## v0.115.0 (2026-12-06)
### 업데이트 후 해야 할 일

- 기획 저장소는 `/ai-harness:harness-init --sync`로 `product-plan-graph.json`·`/product-plan`을 갱신합니다. (#798)

### 새 기능

- 기획 저장소 manifest `product.node_skills`로 `policy_apply`·`story` 단계가 쓸 스킬을 바꿀 수 있습니다. 그래프 러너가 실행할 때 반영하고, `harness-manifest.sh validate`가 형식을 검사합니다. (#798)
- 저장소 `.claude-plugin/plugin.json`이 `.claude/commands`(또는 `.claude`)를 플러그인으로 내보내면 `/harness-init`이 하네스 진입점 위치를 묻습니다. manifest `entrypoints.claude: "none"`을 고르면 `.claude/commands` 진입점을 만들지 않고, sync가 그 파일을 drift로 잡지 않으며(이전 생성물은 `entrypoints_disabled`로 정리 제안), AGENTS.md에는 러너 직접 시작 명령이 실립니다 (#799)
- 하네스 설정 > 개인에서 사용량에 따라 Claude 계정을 자동으로 바꾸고, 전환으로 끊긴 세션에 이어서 하라는 지시를 보낼 수 있습니다. 기본은 꺼져 있습니다. Orca가 주는 활성·비활성 계정 사용량(세션·주간 중 큰 값)으로 판단하고, 턴이 도는 세션은 `claude agents --json`으로 봅니다. (#738)

### 동작 변경

- 기획 그래프(`/product-plan`)의 정책 반영 단계(`policy_apply`)가 기본으로 `/policy-sync` 스킬을 씁니다(이전 `/policy-code-check`). (#798)
- 하네스 설정 `개인` 탭이 늘 보입니다. Orca가 없으면 계정 자동 전환 섹션에 안내만 보이고 저장되지 않습니다. `/ai-harness:setup`은 Orca가 있으면 계정 자동 전환을 켤 수 있다는 한 줄 안내를 냅니다. (#738)

### 버그 수정

- 워크플로 계약 검사와 러너가 한글 등 ASCII 밖 이름의 경로를 git 이스케이프 없이 원래 경로로 비교한다. 페르소나 쓰기 범위에 비ASCII 폴더를 넣어도 `write_scope_unmatched` 오탐이 나지 않고, 되돌림 검사·화면 변경 감지가 그런 파일을 놓치지 않는다. (#797)
- 보드: 작업 폴더(worktree)가 지워진 러너는 PR이 있어도 결정 대기·실패·저장소 변경 멈춤 상태로 '할 일'·'막힘'에 남지 않고 '작업 폴더가 지워져 이어 갈 수 없음' 끝난 일로 내려갑니다(PR 링크는 유지). (#801)
- 무인 러너(issue-auto·자동 harvest·sync·autofix) 안에서 돌린 `tests/run.sh`가 러너의 `HM_HARVEST_RUNNING`·`HM_INTERNAL_SESSION`을 물려받아 automation·autofix·workflow-merge 등 영역이 늘 실패하던 문제를 고쳤다. 테스트 하네스가 시작할 때 이 변수를 비운다. (#805)

## v0.114.0 (2026-12-05)
### 새 기능

- 이슈 감시 큐: 이슈 소스 설정(`issue_source`)에 `exclude_labels`(기본 in-progress·in-review·blocked·needs-human 제외)·`priority_labels`(기본 priority:high 먼저)·`state_labels`(상태 라벨 이름 매핑)를 추가하고, 본문 `Depends on #N`·`Blocked by #N`과 Jira "is blocked by" 선행 이슈가 닫힐 때까지 기다립니다. `issue-auto.sh status`·`candidates`와 보드 '이슈 감시'가 적용 중인 값과 대기 사유를 보여 줍니다. (#777)
- **보드 자동 종료 시간을 하네스 설정에서 고를 수 있다** — 하네스 설정 > 하네스 동작에서 보드가 꺼지는 시간을 바꿀 수 있다. 환경변수 없이도 창 앱에 적용된다. (#783)
- `/ai-harness:setup`에 macOS용 선택 옵션 추가: Gradle 테스트·JavaExec JVM을 headless로 돌리는 전역 init script(`~/.gradle/init.d/ai-harness-headless.gradle`, `GRADLE_USER_HOME` 존중)를 설치·제거한다. 여러 worktree에서 `./gradlew test`를 돌려도 Dock에 Java 아이콘이 쌓이거나 포커스를 뺏기지 않는다. `setup.sh gradle-headless status|install|remove`, 사용자가 고친 사본·직접 둔 파일은 건드리지 않는다. (#787)

### 동작 변경

- 설정이 없어도 `in-progress`·`in-review`·`blocked`·`needs-human` 라벨이 붙은 이슈는 이슈 감시 큐에 들어가지 않습니다. 끄려면 `issue_source.exclude_labels`를 `[]`로 둡니다. (#777)

### 버그 수정

- 무인 동기화가 PR 상태를 읽지 못해 멈출 때 실패 요약(종료 코드, HTTP 코드 또는 curl 오류)을 기록하고, 보드가 HTTP 401/403이면 로그인 확인을, 429·5xx·네트워크 오류면 일시 장애로 안내합니다. 이후 같은 저장소 실행이 다시 돌면 건너뜀 카드를 내립니다. (#776)

## v0.113.0 (2026-12-05)
### 새 기능

- 기획 저장소를 manifest로 표시할 수 있습니다: `kind: "product"`, `code_paths`, `code_repos`, 코드 저장소 쪽 `product_repo`. `scripts/harness-manifest.sh validate|kind|classify`로 검증·판정합니다. 기존 manifest는 그대로 동작합니다 (#763)
- 코드 저장소 manifest에 `product_repo`가 있으면 하네스 생성물이 기획 저장소 정책을 따릅니다: AGENTS.md Preflight가 같은 이름 브랜치의 정책 문서를 먼저 읽게 하고(`git -C <product> show <branch>:<path>`), `domain.md`는 사용자에게 보이는 규칙을 정책 절 포인터로만 적으며, docs-updater는 규칙이 바뀌면 정책 쪽 변경을 제안합니다. `scripts/harness-manifest.sh product-repo`는 `product_repo.path`가 이 PC에 없으면 경고만 하고 진행합니다. `product_repo`가 없으면 생성물은 그대로입니다 (#764)
- 기획 저장소용 플러그인 스킬 세 개를 추가합니다: `/policy-lookup`(정책 질문에 원문 위치와 함께 답하고 운영·다음 릴리즈 브랜치 차이를 같이 보임), `/policy-code-check`(정책 하나 또는 한 릴리즈의 바뀐 정책을 절마다 연결된 코드 저장소와 대조해 "정책이 맞음 / 문서가 맞음 / 결과 같음 / 정책과 다름" 판정 표로 보고, 정책은 고치지 않음), `/dev-request`(정책 절·PRD·화면·이슈를 모아 코드 저장소 `/implement-feature` 인계문을 만듦). 정책 경로·코드 저장소·이슈 키 형식은 manifest와 `/setup` 팀 규칙에서 읽습니다 (#765)
- `/harness-init`이 빌드 파일 없이 문서 폴더로 이뤄진 저장소를 기획 저장소(`kind: "product"`) 후보로 제안하고, 확정하면 정책 문서 경로·템플릿·이슈 키·연결 코드 저장소·브랜치 규칙·문서 보호를 묻습니다. 실측한 폴더 구조로 AGENTS.md의 저장 위치·찾는 순서·이름 규칙과 `policy-format.md`를 만들고, 선택형 가드(저장 후 템플릿 대조·커밋 메시지 이슈 키·문서 담당 외 보호 브랜치 push 차단, 기본 꺼짐)를 켤 수 있습니다. (#766)
- 기획 흐름 `/product-plan`과 러너 `--workflow plan`: 요청 → 리서치 → PRD → (사람 확정) → 프로토타입 → 선택 페르소나 검증 → 정책 반영 → (사람 확정) → 스토리. 두 사람 게이트는 승인 모드와 무관하게 멈추고, 커밋·PR은 하지 않습니다. (#766)
- 기획 저장소용 스킬 `/plan-start`·`/policy-sync`·`/testcase-write`·`/decision-needed`·`/meeting-notes`·`/catalog`·`/prototype-kit`·`/persona-ux-check`·`/qa-board`를 추가하고, `/issue`(PRD 스토리 카드에서 이슈 생성·본문 동기화)·`/design-screen`(HTML 프로토타입 대상)·`/ux-writing-audit`(기획 저장소 프로토타입 문구)·`/qa`(보드 뒤 "페르소나로도 볼까요?(기본 아니오)", 이슈 초안을 `/qa-board`로 인계)를 잇습니다. 정책 경로·템플릿·이슈 키 형식·페르소나 같은 팀 고유 값은 manifest와 `/setup` 팀 규칙에서 읽습니다 (#767)
- `harness.json`에 선택 필드 `design_system`(`rules`·`package`·`tokens`)을 추가했습니다. `rules`는 `product_repo:<경로>`로 기획 저장소 안의 디자인 규칙 문서를 가리킬 수 있습니다. design-audit·design-screen·design-system-builder가 이 위치를 먼저 읽고, 필드가 없으면 지금과 같습니다. `scripts/harness-manifest.sh design-system`으로 위치를 읽고, design-system-builder의 토큰 문서에 공용 원시값과 제품 모드별 의미 토큰을 나누는 방법을 적었습니다. (#768)
- 선택 설치 스킬 `discord-hub`: Discord 서버의 글로 내 컴퓨터의 에이전트를 부른다. 글 맨 앞에 `@이름`을 쓰면 그 에이전트가 스레드에서 답한다. `/setup`에서 고르면 봇 만들기부터 상주 실행 등록까지 단계별로 안내한다. 설치하지 않으면 달라지는 것이 없다. (#782)
  요약: Discord에서 `@이름`으로 내 에이전트를 부르는 허브를 선택 설치할 수 있습니다.

### 동작 변경

- 관리 생성물 카탈로그에 `kind` 게이트가 생겼습니다. 기존 코드 저장소의 sync 결과는 같고, 기획 저장소는 `code_paths`가 있을 때만 구현 워크플로를 받습니다. (#766)

### 버그 수정

- `/metrics` 비율이 활성 세션(턴 ≥ 5)만 분모로 세어, 그래프 러너가 노드마다 띄우는 1턴 세션이 워크플로 경유·대상 경유·저장소 정보 활용 분모에서 모두 빠지던 문제를 고쳤습니다. 러너 노드 세션은 턴 수와 관계없이 실행(run) 단위로 묶어 분모에 넣고, 비율 절에 대화형 활성 세션 수와 러너 실행(노드 세션) 수를 따로 보여 줍니다. (#771)
- 보드 '대기 · 막힘'에서, 작업 폴더(worktree)를 지운 러너 중단 카드는 끝남으로 내리고 `BOARD_DAYS`보다 오래된 중단 카드는 접습니다. 신호 없어 건너뛴 무인 harvest(`sessions_only`)는 횟수로만 세고, 세션 경로가 사라진 프로젝트의 건너뜀 카드는 내지 않습니다. 하네스 막힘 카드는 상세의 '숨기기'로 치울 수 있고, 새 일이 생기기 전까지 숨겨 둡니다. (#775)

## v0.112.2 (2026-12-04)
### 버그 수정

- 창 앱·launchd로 띄운 보드가 `~/.claude/settings.json` env에만 있는 Bitbucket 자격증명(`ATLASSIAN_USER`·`BITBUCKET_API_TOKEN`)을 읽지 못해 병합된 sync PR 카드가 '검토할 것'에 남던 문제를 고쳤습니다. (#756)

## v0.112.1 (2026-12-04)
### 버그 수정

- **보드에서 띄운 설정 세션의 질문에 보드 질문 카드로 답할 수 있다** — 하네스 설정 > 스킬의 [설치]·[설정하기]·[제거], 내 일정 소스 [설정하기], 저장소 사실 변경 세션이 `claude --bg`로 떠서 첫 질문(저장할 도구 선택)에서 멈추고 보드에서는 답할 수 없었다. 이제 보드 상주 세션으로 떠서 작업 현황의 질문 카드로 답한다. (#750)
  요약: 설정 세션을 띄운 뒤 터미널에서 직접 붙을 필요 없이 보드 질문 카드로 답하면 된다.
- **플러그인 업데이트 뒤 상주 세션 호스트가 세션이 쉬는 동안 자동으로 새 버전으로 바뀐다** — 전에는 세션을 쥔 옛 호스트가 사람이 세션을 끝내거나 `board.sh host-stop`을 칠 때까지 남아 옛 코드로 돌거나(형식이 다르면) 보드에서 다룰 수 없었다. (#752)
  요약: 쥔 세션이 모두 쉬고 있으면 보드가 옛 호스트를 끄고 새 호스트가 같은 세션을 이어 쥡니다. 진행 중이거나 답을 기다리는 세션이 있으면 '업데이트 적용 대기 — 진행 중인 작업이 끝나면 자동으로 바뀜'을 보이고 끝나는 대로 바꿉니다.

## v0.112.0 (2026-12-04)
### 업데이트 후 해야 할 일

- `scripts/web-qa.py`·`scripts/web-qa-cdp.js`를 직접 부르던 자동화는 `scripts/qa.py`·`scripts/qa-web-cdp.js`로 바꿉니다. CDP 주소 환경 변수 `WEB_QA_CDP_URL`은 그대로 동작합니다. #744

### 새 기능

- `/qa`: 웹(`web`)뿐 아니라 네이티브 앱(`mobile-native`)·API만 있는 서비스(`api`)·데스크톱 앱(`desktop`)을 대상으로 QA합니다. 대상은 URL·앱 번들/패키지·스펙 단서로 고르고, 대상마다 사용자가 가진 조작 도구를 쓰며, 도구가 없으면 사용자 캡처로 대신하고 못 한 항목을 보드 "확인하지 못한 것"에 남깁니다. 증거 계층에 PNG 캡처 좌표 가림 `qa.py mask-image`와 로컬 OpenAPI·Swagger JSON을 엔드포인트 표로 만드는 `qa.py api-map`이 생겼고, 체크리스트에 대상별 절이 생겼습니다. #744

### 동작 변경

- 보드: 조율 세션이 띄운 러너 실행이 그 세션 묶음에 들어가고 맨 위 카드로 따로 나오지 않습니다. 같은 러너의 재실행은 카드 하나로 접히고 지난 실행은 카드 안 이력으로 봅니다. 부모를 알 수 없는 무인 실행은 하네스 동작 쪽에 보입니다. 러너가 사람 결정으로 멈추면 배지가 `결정 대기`이고 본문에 남은 사유 첫 줄이 보입니다. 조율자가 끝난 묶음은 머리에 `조율자 종료됨`을 붙이고, 모든 구성원이 끝난 뒤 함께 정리됩니다. 러너는 `state.json`에 띄운 세션(`launched_by`)을 기록합니다. #674
- `/web-qa`가 `/qa`로 이름이 바뀌었습니다. 스크립트도 `scripts/web-qa.py` → `scripts/qa.py`, `scripts/web-qa-cdp.js` → `scripts/qa-web-cdp.js`로 옮겨졌고 옛 경로는 남기지 않았습니다. `/web-qa`는 `/qa`(web 대상)를 안내하는 별칭으로 남았다가 v0.115.0에서 제거됩니다. #744

## v0.111.0 (2026-12-04)
### 새 기능

- 보드 '내 일정'의 할 일·답할 것을 업무/개인으로 나눕니다. 일정 소스가 항목에 `personal: true`를 실으면 '개인' 칩이 붙고, 항목을 펼쳐 [개인으로]/[업무로]로 직접 바꿀 수 있으며, 개인 할 일이 있으면 할 일 위에 [전체|업무|개인] 필터가 생깁니다 (#734)

## v0.110.0 (2026-12-04)
### 새 기능

- **이슈로 러너 실행** — 그래프 러너가 `start --issue <번호|#번호|Jira 키|URL>`로 이슈 제목·본문·수용 기준을 요청문으로 삼아 런을 시작합니다. `--workflow`를 생략하면 이슈 유형(bug → bug-fix)으로 고르고, PR 본문·커밋에 이슈 참조를 넣으며, 끝나면 수용 기준별 충족 여부를 이슈 코멘트로 남깁니다. 수동 진입 스킬 `/ai-harness:issue <id>…`가 여러 이슈를 차례로 처리합니다. (#714)
  요약: 이슈 번호만으로 러너를 돌리고 결과를 이슈에 남깁니다. 이슈 본문은 데이터로만 읽고, 수용 기준이 없는 이슈는 무인 실행에서 건너뜁니다.
- 이슈 감시 큐: `HM_ISSUE_AUTO=1`이면 tick마다 새 이슈를 확인해 허용 작성자나 `harness:auto` 이슈를 사람 호출 없이 처리합니다(조치 단계 triage·pr, merge는 무인 병합 관문 전까지 PR까지). 진행은 `harness:` 라벨로 표시하고, 실패는 `harness:failed`와 사유 코멘트, `harness:retry`로 다시 큐에 넣습니다. `/ai-harness:issue setup|status|runs`로 설정·조회합니다. 이슈 소스 어댑터 `candidates`는 `--by created|updated`(오름차순)를 받고, 이슈 객체에 `created`·`updated`(UTC)가 더해지며, `set_state queued`·`needs-info`는 `harness:retry`도 뗍니다. #715
- 러너가 사람이 정할 결정 여러 건을 한 코멘트로 묻고 `resume --decide`·이슈 `/harness` 코멘트로 답을 받는다. Brief의 결정 목록(`ask`)을 실행 폴더 `decisions.json`에 모아 쓰기 노드 전에 `waiting_decision`(exit 10)으로 멈추고, 이슈에 번호 매긴 질문(5건 이상이면 하위 이슈 분할 제안)과 `harness:needs-decision`을 단다. 부분 답은 그 결정만 확정하고 의존 결정을 다음 차례로 열며, 모두 답하면 Brief를 다시 써 `## 결정 기록`을 PR 본문에 남긴다. 이슈 감시 큐는 허용 작성자의 `/harness D1 A`·`/harness all recommended` 코멘트만 받는다. 시간이 지나도 기본값으로 확정하지 않는다. 이슈 소스 어댑터 `comments`가 `author_id`를 함께 낸다 #716
- 이슈 감시 큐의 조치 단계 `merge`가 자동 병합 관문에 연결됩니다. 사용자 설정 `HM_ISSUE_AUTO_MERGE=1`(기본 꺼짐)을 켜면 `auto-merge.sh --scope issue`가 이슈 PR을 판정합니다. 독립 읽기 전용 리뷰, 수용 기준 대조, 크기 상한(`HM_AUTO_MERGE_ISSUE_MAX_FILES`·`_LINES`), 버전·CI·훅·보안 경로 미변경을 모두 통과한 PR만 대기열에 넣고, 원격 CI·사람 활동 등 기존 호스트 조건을 본 뒤 병합합니다. 조건이 맞지 않으면 `harness:needs-review`를 붙이고, 병합 뒤 검증(target_ci·deploy·smoke) 결과에 따라 `harness:done`/`harness:failed`로 바꿉니다. 이 저장소는 병합 커밋을 임시 HOME에 설치해 확인하는 `scripts/smoke-install.sh`를 `smoke_cmd`와 릴리스 확인에 씁니다 #717
- 보드에서 이슈 감시 큐를 보고 결정에 답합니다. 하네스 동작 탭의 '이슈 감시' 절이 감시 상태·마지막 확인·오늘 사용량·저장소별 커서·대기 큐·처리 이력을 보이고, 작업 현황의 이슈 런 카드는 출처 이슈 링크와 결정 선택지 버튼·"추천안으로 모두 답하기"를 답니다(답한 사람은 `board`로 남습니다). 하네스 설정 > 하네스 동작에 '이슈 감시' 묶음(감시 켜기·저장소별 조치 단계·하루 상한·실행당 예산·허용 작성자·무인 병합)이 생겼습니다. 새 처리 결과는 보드 토스트로, 결정을 기다리거나 실패한 이슈는 다음 세션 시작 알림으로 한 번 알립니다. `issue-auto.sh`에 `answer`·`notify` 하위 명령이 생겼습니다 #718
- `/web-qa`: 여러 웹 시스템이 엮인 기능을 에이전트가 직접 조작해 QA하고, 캡처·curl·가린 응답을 붙인 이슈 초안 보드를 만듭니다. 화면 조작은 쓰고 있는 브라우저 스킬에 맡기고(없으면 Playwright), Jira 등록은 명시적으로 요청할 때만 `jira` 카탈로그 스킬과 개인 Jira 규칙 파일을 따라 합니다. (#726)
- **자동 수정 카드에 후속 조치가 보입니다** — 자동 수정·bug-fix 러너가 고치지 못한 데이터 출처 같은 후속 항목을 시그니처 상태 `followups`에 저장하고, 하네스 보드 '자동 수정' 카드가 `후속 조치 N건`을, 상세 서랍이 항목마다 제목·위치·이유를 보여 줍니다. headless 결과 표식은 끝에 `followups=.ai-harness-stage/autofix/followups.json`을 붙일 수 있습니다. 이슈 트래커에는 만들지 않습니다. (#729)
  요약: 자동 수정이 남긴 '나중에 고칠 것'을 보드 카드에서 바로 확인합니다.
- **A/B 실험 케이스 `null-channel-origin`** — 컨슈머가 null 채널로 실패하는 작은 알림 서비스(fixture `notify-service`)에서, 필터만 더하고 끝내는지 같은 저장소 안 생성 경로까지 찾아가는지 봅니다. `scripts/ab.sh run --case null-channel-origin --runs N`으로 돌립니다. (#729)
  요약: 방어 수정만 하고 데이터 출처를 놓치는 행동을 A/B로 잽니다.

### 동작 변경

- **무인 자동 수정(`/autofix` sweep)이 프로젝트 러너로 고칩니다** — 작업 clone에 러너(`.ai-harness/workflows/workflow-driver.sh`)와 bug-fix 그래프가 있으면 `workflow-driver.sh start --workflow bug-fix --guard`로 실행해, 그래프의 review가 PR 전에 반드시 돌고 리뷰 finding은 수리 한도 안에서 고칩니다. 병합은 개인 자동화 단계(`HM_DELIVERY_LEVEL`·`HM_DELIVERY_LEVEL_REPOS`)가 `merge`·`deploy`일 때 러너 merge 노드가 하고, autofix 자신은 병합하지 않습니다. 러너가 없거나 실행을 만들기 전에 끝나면(옛 러너 등) 지금처럼 headless 에이전트가 draft PR까지 만듭니다. 러너 노드 세션의 Bash는 headless와 같은 허용 목록(빌드·테스트 도구, `HM_AUTOFIX_BASH_ALLOW`, push는 `fix/*`만), draft가 아닌 PR을 여는 `open-pr.sh --ready`(러너 merge 노드는 draft를 병합하지 않습니다), CI 조회용 `gh` 명령으로 제한되고, 모니터링 자격증명은 세션 환경에서 빠지며, 이 제한은 `resume`·`approve`에서도 풀리지 않습니다. 러너가 수정 계획 승인을 기다리면 새 상태 `awaiting_approval`(보드 '승인 대기 · 사람 판단')로 보이고 그동안 같은 에러를 다시 시작하지 않으며, 자동 수정 카드의 "러너 실행 보기"로 그 러너 실행을 엽니다. 단계 `deploy`에서 러너가 재발 추적에 올린 에러는 시도 횟수를 두 번 세지 않습니다. (#710)
- **bug-fix Brief가 영향과 데이터 출처를 적습니다** — bug-fix Brief가 `impact`(처리 단위가 통째로 실패하는지·빈도·영향 범위, 모르면 `모름: <이유>`)를 늘 내고, null 거르기·기본값·예외 처리 같은 방어 수정이면 `data_origin`(값이 만들어지는 `파일:줄`, 또는 검색 근거를 단 `저장소 밖: <근거>`)과 출처 처리(`fix_origin`·`followup`)를 냅니다. 러너는 빈 영향, 출처 없는 방어 수정, 근거 없는 '저장소 밖', 저장소 안 출처를 처리하지 않은 Brief를 승인 전에 거부하고 다시 요청합니다. Brief와 PR 본문에 '데이터 출처'·'영향'·'후속 조치' 절이 붙고, review는 출처 처리 없는 방어 수정을 blocking으로 냅니다. `/autofix` 수정 절차에도 같은 규칙과 PR 전 자체 점검이 들어갔습니다. (#729)
  요약: 증상만 막는 수정으로 끝내지 않고, 잘못된 값이 생기는 곳을 고치거나 후속 항목으로 남깁니다.

### 버그 수정

- Datadog 자동 수정이 에러를 `Caused by:`의 근본 예외와 그 첫 프레임으로 묶습니다. 공통 처리기(Kafka DLT·Spring MVC·reflection) 래퍼 프레임은 건너뜁니다. 원인이 다른 에러가 한 시그니처로 합쳐져 엉뚱한 에러를 분석하던 문제를 고쳤습니다. 후보 제목에 근본 예외가 보입니다. 이미 추적 중인 시그니처는 이전 규칙으로 재발을 확인하므로 거짓으로 해결 처리되지 않습니다. 이 시그니처에서 갈라진 에러는 추적이 끝날 때까지 "이전 PR 추적 중"으로 보입니다. (#728)

## v0.109.0 (2026-12-03)
### 새 기능

- **보드 세션 상세에 [터미널로 이동]** — Orca 터미널에 떠 있는 대화형 세션을 열면 그 터미널 탭을 띄우고 Orca 창을 앞으로 가져옵니다. 권한·질문 창에서 기다리는 세션도 바로 그 터미널로 가서 답할 수 있습니다. (#692)
- **PR delivery guard** — 개인 자동화 단계가 merge·deploy인 저장소에서 에이전트가 `gh pr create`로 직접 PR을 열면 막고 `/review`로 이어 가게 안내합니다. 러너 밖에서 연 PR은 병합 없이 끝났습니다. `HM_PR_DELIVERY_GUARD=0`으로 끕니다. Codex 세션에는 적용되지 않습니다. (#701)
- **러너 `wait` 명령** — 세션과 분리해 띄운 러너의 끝을 기록된 프로세스로 기다리고 그 실행의 종료 코드로 끝난다(시간 초과 124). (#704)
  요약: `workflow-driver.sh wait [--run <id>]`로 nohup 등으로 띄운 러너가 끝날 때까지 기다리고, `pgrep -f` 같은 패턴 감시 없이 결과 한 줄과 같은 종료 코드를 받습니다.
- **이슈 소스 어댑터** — `scripts/issue-source.sh`가 GitHub·Jira·사용자 명령(command) 이슈를 같은 형식으로 조회(`fetch`·`candidates`)하고 상태 표시(`harness:` 라벨, Jira는 statusCategory 전환 + `harness-` 라벨)·코멘트·PR 연결을 한다. 설정은 개인 로컬 `~/.ai-harness/issues/<project_id>.json`, 없으면 origin의 GitHub를 쓴다. (#713)
  요약: 이슈 기반 실행(#712)의 바탕으로, 트래커마다 다른 조회·상태 전환을 한 계약으로 감춥니다. Jira는 설정한 저장소에서만 쓰고, 완료된 이슈는 바꾸지 않습니다.

### 동작 변경

- **review가 작업 브랜치를 PR·병합까지 잇는다** — 개인 단계가 merge·deploy이고 현재 체크아웃한 작업 브랜치를 검토하면, 통과 뒤 feature와 같이 PR·원격 CI·병합·병합 뒤 검증까지 이어 갑니다. 남의 PR·기준 브랜치·단계 pr이면 지금처럼 검토에서 끝납니다. (#701)
  요약: 하네스를 동기화(`/harness-init --sync`)하면 review 그래프에 전달 단계가 들어옵니다.

### 버그 수정

- **보드 작업 현황: 같은 러너의 나중 실행이 있으면 앞선 실행을 대체됨으로 표시** — 같은 저장소에서 러너를 다시 시작해도 앞서 멈추거나 답을 기다리던 실행이 할 일에 남아 옛 `approve`·`resume` 안내를 보이고, 7일 뒤에는 막힘으로 바뀌었습니다. 이제 같은 러너 폴더에 더 나중 실행이 있으면 앞선 미완료 실행을 "다음 실행으로 대체됨"(끝남)으로 표시해 할 일에서 뺍니다. (#703)
- 무인 sync가 같은 프로젝트의 clone 중 PR을 열 수 있는 원격(GitHub·Bitbucket)을 가진 clone을 먼저 고릅니다. 로컬 경로를 origin으로 둔 임시 사본을 골라 매번 "사람 확인 필요"로 멈추던 문제를 고칩니다. (#706)

## v0.108.0 (2026-12-03)
### 업데이트 후 해야 할 일

- **기여자는 `HM_IDENTIFIER_DENYLIST`를 설정합니다** — 로컬은 `~/.ai-harness/config`에 `HM_IDENTIFIER_DENYLIST="a|b"`, CI는 저장소 secret `HM_IDENTIFIER_DENYLIST`(값은 `|` 또는 줄바꿈 구분). 설정하지 않으면 검사가 건너뜀으로 통과합니다. (#687)
- **`design-system` stack 저장소는 `/harness-init --sync`** — design-audit의 Figma MCP 규칙 사본을 갱신합니다. (#695)
  요약: 하네스에 복사된 figma-mcp.md를 최신으로 맞춥니다.

### 새 기능

- **공개 저장소 식별자 검사 `scripts/identifier-scan.sh`와 CI 단계** — 회사명·사용자 ID·실명 같은 금지어를 테스트마다 정규식으로 박아 두면 목록 자체가 공개되고, 검사하지 않는 경로(CHANGELOG·주석·픽스처)에는 식별자가 쌓였습니다. 이제 금지어 목록을 저장소 밖(`HM_IDENTIFIER_DENYLIST` 환경변수 → `~/.ai-harness/config`)에서 읽어 추적 파일 전체를 대소문자 무시로 검사하고, 매치는 `파일:줄`만 출력합니다. 목록이 없으면 건너뜁니다. (#687)
  요약: 식별자 검사 목록이 소스에서 빠지고, 저장소 전체를 한 스크립트로 검사합니다.
- **보드 '내 일정' 항목의 첨부 이미지 썸네일** — 어댑터가 답할 것·할 일 항목에 `images`(jpeg·png·webp data URI, 3장까지, 장당 200KB 이하)를 넣으면 제목을 펼쳤을 때 `detail` 아래 썸네일로 보이고, 누르면 크게 볼 수 있습니다(닫기 버튼·Esc·바깥 클릭으로 닫힘). 규칙에 맞지 않는 값은 그 값만 버리고, 완료함과 `board.sh agenda summary`에는 이미지를 남기지 않습니다. (#691)
  요약: 내 일정 항목에 이미지 썸네일을 보여 줍니다.
- **design-system-builder 라이브 사이트 원천 모드** — 실행 중인 사이트 URL을 원천으로 주면 코드가 아니라 렌더링된 화면을 데스크톱·모바일 뷰포트에서 재고, 모바일 리다이렉트를 확인하며, 메뉴·셀렉트·모달 같은 열림 상태는 실제 클릭·hover로 수집합니다. 데이터를 바꾸는 버튼은 누르지 않고, 못 뜬 상태는 사유와 함께 보고하며, 로그인 화면에서 읽은 계정 정보는 쓰기 전에 자리표시로 바꾸고 보고 전에 산출물 전체를 다시 검사합니다. 로그인 범위는 첫 질문 라운드에 묻고 브라우저에 저장된 세션만 씁니다. (#695)
  요약: 사이트 URL만으로 디자인 시스템을 추출합니다.

### 동작 변경

- README를 소개·한눈에 보기·빠른 시작·스킬 목록·업데이트·저장소 구조만 남기고 줄였습니다. 흐름·자동화·보드·가드와 데이터·설정·스킬 상세는 `docs/`의 주제별 문서(workflows·automation·board·guards-and-data·configuration·skills)로 옮겼고, 메인테이너 릴리스 절차는 CONTRIBUTING.md로 합쳤습니다. 북마크한 README 앵커는 같은 앵커 이름으로 해당 docs 파일에 있습니다. (#688)
- **design-system-builder 보고에 산출물 5개 표 필수** — 규칙 문서·토큰·공유 컴포넌트·기준 화면·Figma 라이브러리를 완료/생략(사유·사용자 동의)/인계로 적고, refresh·merge·leave 답·`libraryKey`·하네스 diff·Figma read-back을 확인합니다. Figma MCP 규칙은 세션 재개·재시작 뒤 첫 쓰기 전에 `whoami`를 다시 확인하고, Claude 계정별 커넥터 대신 사용자 범위 서버를 등록하는 대안을 안내합니다. (#695)
  요약: Figma만 요청해도 빠진 산출물과 그 사유가 보고에 남습니다.

## v0.107.0 (2026-11-27)
### 업데이트 후 해야 할 일

- 하네스 sync 뒤 `.ai-harness/docs/ui.md` 화면 표에 렌더 대상을 실측으로 적습니다. 비워 두면 chromium으로 검증합니다. webkit·firefox가 필요하면 승인 뒤 `npx playwright install webkit` 같은 명령으로 설치합니다. (#678)

### 새 기능

- **격리(시험용) 보드를 창 앱의 시험용 창으로 연다(board.sh view)** — 검토용 보드가 브라우저 탭을 늘리지 않고, 닫아도 서버·사용자 보드에 영향이 없다. (#677)
- `.ai-harness/docs/ui.md`에 화면별 렌더 대상(chromium·webkit·firefox·simulator/emulator)을 적으면, 러너의 화면 검증(ui_review·design-polish measure)이 그 엔진으로 렌더링하고 증거에 사용한 엔진을 남깁니다. 선언한 엔진이 없으면 다른 엔진으로 대신 돌리지 않고 미검증으로 멈춥니다. (#678)

## v0.106.0 (2026-11-27)
### 새 기능

- `/ai-harness:setup`의 ga 연결 확인이 `GA_PROPERTY_<별칭>` 속성도 별칭마다 확인해 성공·실패와 원인 안내를 냅니다(보드 스킬 화면에도 별칭별로 보입니다). (#655)

### 버그 수정

- ga 서명용 임시 키 파일을 쓰지 못한 경우를 "openssl 없음"으로 잘못 안내하던 것을 바로잡고, openssl 없음·서명 실패·임시 파일 실패를 다른 오류로 냅니다. (#655)
- 보드: 작업자를 띄운 조율 세션이 끝나도 '끝남' 항목으로 남아 대화를 볼 수 있습니다. 열어 둔 세션이 목록에서 빠지면 서버 오류 문구 대신 안내와 `claude --resume` 명령을 보입니다. (#670)

## v0.105.0 (2026-11-27)
### 새 기능

- 기본 스킬 카탈로그에 `ga`(Google Analytics 4 조회, 읽기 전용)를 더했습니다. 서비스 계정 JSON 키로 GA4 Data API의 리포트·실시간·metadata를 조회하고(`--filter`·`--order -<지표>`·`--prop <별칭>`), `/setup`이 발급 안내(서비스 계정 → JSON 키 → Data API 사용 설정 → GA 속성 뷰어 추가)·키 파일을 `~/.ai-harness/keys/ga.json`(600)으로 복사해 저장(원본 삭제 안내)·`setup.sh check ga` 연결 확인(403·Data API 미사용 설정 원인 안내)까지 합니다. 기존 사용자에게는 다음 세션 시작 때 새 기본 스킬로 한 번 안내됩니다. (#639)
- **보드 '내 일정'의 Jira 할 일에 상태 칩과 [Jira] 상태별 묶음** — 설명 줄 회색 글자로만 보이던 상태를 제목 옆 칩(진행 중은 진행 색, 할 일은 중립색)으로 보이고, 설명 줄에서는 상태를 뺐습니다. 할 일 출처를 [Jira]로 고르면 진행 중 이슈를 위에, 할 일 이슈를 아래에 개수와 함께 묶어 보입니다. (#668)
  요약: 어댑터 항목 계약에 선택 필드 `status`·`status_category`(new·indeterminate·done)가 생겼습니다. 다른 출처와 [전체] 보기는 그대로입니다.

## v0.104.0 (2026-11-27)
### 새 기능

- 보드 '내 일정' Jira 소스: 기한(duedate)이 없는 이슈는 속한 활성 스프린트의 종료일을 기한으로 쓰고, 항목 설명에 `스프린트 <이름> 종료`로 출처를 보입니다. 스프린트 필드는 Jira 필드 목록에서 찾습니다. (#662)
- 보드 '내 일정' 할 일 위에 출처 필터 [전체 | 연결한 곳… | 할 일]을 두고, 접힌 '쌓인 요청' 요약에 출처별 개수를 붙였습니다. 머리의 [지금 가져오기]는 연결한 모든 곳을 주기를 기다리지 않고 바로 다시 가져옵니다. #663

## v0.103.0 (2026-11-26)
### 새 기능

- **보드 '내 일정'에 Jira 소스가 기본으로 들어감** — 나에게 배정된 미완료 이슈를 할 일로 보여 주고(기한·보고자·상태·우선순위·프로젝트), 연결한 곳 [설정]에서 프로젝트와 '지켜보는 이슈 포함'을 고릅니다. (#648)
  요약: Jira 키가 없으면 [설정하기]가 `/ai-harness:setup`으로 안내합니다. 보드 [완료]는 보드에서만 숨기고 Jira 상태는 바꾸지 않습니다.

### 동작 변경

- **일정 소스 선언(`agenda.json`)에 `requires_env`(필요한 키 이름)를 쓸 수 있음** — 프로세스 환경 → Claude settings.json `env` → `~/.ai-harness/secrets.env` 순으로 찾고, 없으면 '설정 필요'로 보입니다. (#648)
  요약: 기존 `requires`는 그대로입니다.

### 버그 수정

- 그래프 러너가 기준 브랜치보다 뒤처진 작업 브랜치를 시작 때 fast-forward로 따라잡고(자기 커밋·더러운 트리면 그대로 둠), brief·deliver·fix·repair 노드가 HEAD를 움직이는 git 작업을 하지 않도록 프롬프트에 명시해 `invariant_violation`으로 런이 끝나던 문제를 고친다. (#653)

## v0.102.0 (2026-11-26)
### 새 기능

- `design-system-builder`: 첫 질문 라운드에서 결과물을 어디서 볼지(코드 기준 화면·호스트 공유 페이지·Figma 라이브러리·로컬 단일 HTML, 다중 선택)를 묻는다. 고른 곳이 막히면(Figma MCP 미인증, 코드 수정 불가 세션, 호스트 artifact 없음) 이유를 말하고 가능한 다른 곳을 먼저 만들어 보여 준다. 규칙 문서 `## 메타`와 최종 보고에 '보여줄 곳'(링크·명령)이 남는다. (#627)
- 보드 '내 일정'에서 할 일을 지울 수 있습니다. 직접 적은 할 일과, 삭제를 지원하는 일정 소스의 할 일·답할 것에 [삭제] 버튼이 생기고, 확인 대화를 거쳐 목록과 완료 기록에서 빠집니다. 터미널에서는 `board.sh todo delete <id>`. 일정 소스는 `agenda.json`에 `delete` 명령을 선언하면 됩니다. (#637)

### 동작 변경

- 그래프 러너가 상태 파일·그래프를 읽고 쓸 때마다 띄우던 jq 프로세스를 묶어, 러너 한 번 실행(시작 → 승인 → 이어 가기 → 완료)의 jq 호출이 절반 이하로 줄어 러너 기동·노드 전이가 빨라졌습니다. 상태 파일·진행 로그·종료 코드는 그대로입니다. (#640)

### 버그 수정

- **보드 작업 현황이 재사용된 Orca 터미널의 새 세션을 옛 조율 세션 묶음에 넣지 않음** — 터미널 → 세션 짝을 마지막 세션으로 덮어써, 며칠 뒤 같은 탭에서 연 무관한 세션이 끝난 묶음의 작업자로 붙고 묶음이 맨 위로 올라왔다. (#634)
  요약: 조율 세션이 만든 터미널에는 그 직후 처음 붙은 세션만 작업자로 묶습니다. 같은 탭을 나중에 다른 작업에 써도 묶음이 바뀌지 않습니다.

## v0.101.0 (2026-11-26)
### 새 기능

- 보드 '내 일정'의 연결한 곳 카드에서 소스가 선언한 설정(여러 항목 고르기·켜고 끄기·숫자)을 바로 바꿀 수 있습니다. 위험한 설정을 켜거나 항목을 더할 때는 한 번 더 확인합니다. (#632)

### 버그 수정

- setup·보드 하네스 설정이 Langfuse 별칭 키(`LANGFUSE_PUBLIC_KEY_<별칭>`·`_CMD_<별칭>`)를 인식합니다. 별칭 키만 있어도 "토큰 없음"이 뜨지 않고, `setup.sh check langfuse`는 기본 키와 별칭마다(`LANGFUSE_HOST_<별칭>` 우선) 연결을 확인해 별칭별 결과를 보입니다. (#621)

## v0.100.0 (2026-11-26)
### 새 기능

- **플러그인을 업데이트해도 창 앱을 다시 설치하지 않아도 됩니다** — 보드를 열 때 설치된 Harness Board 창 앱이 지금 플러그인 버전과 다르게 빌드돼 있으면 백그라운드에서 다시 만듭니다. (#622)
  요약: 플러그인을 업데이트한 뒤 `board.sh launcher install`을 다시 실행하지 않아도 됩니다. 새 앱은 다음에 창 앱을 열 때부터 적용되고, 백그라운드 로그는 `~/.ai-harness/board/launcher-rebuild.log`에 남습니다.
- `design-system-builder`: 산출물(규칙 문서·토큰 파일·기준 화면) 경로를 사용자 명시 → 하네스 문서 → 기존 파일 → 스택 기본값 순으로 결정하고, 모두 없으면 질문한다. 하네스 없는 저장소에서도 올바른 기본 경로를 쓴다. (#627)

### 동작 변경

- 보드: 성공 토스트가 3초 뒤 사라집니다. [되돌리기]·[작업 현황 열기]가 든 토스트도 닫을 때까지 쌓이지 않고 3초 뒤 닫히며, 새 토스트가 앞선 것을 대신합니다. 지난 완료는 완료함의 [다시 열기]로 되돌립니다. 실패 토스트는 지금처럼 닫을 때까지 남습니다 (#623)

### 버그 수정

- **같은 버전 릴리스를 두 번 시작해도 앞선 릴리스 브랜치가 망가지지 않습니다** — 릴리스 러너의 준비 단계가 릴리스 브랜치를 `git switch -C`로 다시 만들 때, 다른 worktree가 같은 브랜치를 쓰고 있으면 그쪽 HEAD까지 말없이 옮겨 앞선 런의 push가 거부되고 멈췄습니다. (#617)
  요약: 릴리스 브랜치를 다른 worktree가 체크아웃하고 있으면 브랜치를 옮기지 않고 그 worktree를 알려 주며 사람에게 넘깁니다.

## v0.99.2 (2026-11-26)
### 버그 수정

- **작업 폴더가 지워진 러너 런이 보드에 남지 않습니다** — 작업 브랜치를 기록하기 전에 시작한 런은 작업 worktree가 지워지면 브랜치도 릴리스 태그도 조회하지 못해 '사람 필요'로 계속 남았습니다. 상태에 브랜치가 없을 때 쓰던 저장소의 현재 브랜치는 런과 상관없는 브랜치일 수도 있었습니다. (#615)
  요약: 끝나지 않은 러너 런의 작업 폴더가 없고 PR 주소도 없으면 이어 갈 수 없으니 끝남으로 정리합니다. 저장소의 현재 브랜치는 런이 만든 커밋을 담을 때만 판정에 씁니다.

## v0.99.1 (2026-11-26)
### 버그 수정

- `git reset --soft <ref>`로 HEAD의 조상이 아닌 커밋(남의 새 커밋) 위로 브랜치를 옮기려 하면 Bash 가드가 막고 `git rebase`를 안내합니다. 자기 커밋을 합치는 `reset --soft $(git merge-base HEAD <ref>)`는 그대로 됩니다. 끄려면 `HM_STALE_RESET_GUARD=0`. #601
- 그래프 러너가 publish 전후와 병합 직전에 브랜치가 기준 브랜치의 최근 변경을 옛 내용으로 되돌리거나 다른 이슈의 changelog 조각을 지웠는지 검사해, 그런 경우 파일 목록과 함께 사람에게 넘깁니다. 수동 병합 전 검사는 `workflow-driver.sh revert-check --base <branch>`. #601
- **러너가 멈춘 뒤 밖에서 마무리한 작업이 보드에 끝남으로 정리됩니다** — 러너 상태에 작업 브랜치가 publish 뒤에만 남아, publish 전에 멈춘 런은 같은 브랜치의 PR이 밖에서 병합·닫혀도 보드에 '사람 필요'·'중단됨'과 이어 가기 명령이 그대로 남았습니다. (#605)
  요약: 러너가 시작할 때 작업 브랜치를 기록하고, 보드는 PR 주소가 없는 멈춘 러너 카드도 브랜치로 PR을 찾아 병합·닫힘이면 끝남으로 내립니다. 릴리스 런은 origin에 태그가 있으면 끝남으로 봅니다. 열린 PR·조회 불가·develop·main 같은 공용 브랜치는 그대로 둡니다.
- **화면 검증(ui_review)이 실제 통과를 `UI unverified`로 판정하지 않습니다** — 그래프 러너의 화면 검증 게이트가 증거 폴더 하위 폴더에 저장된 캡처와 브라우저로 렌더링할 수 없는 시나리오 때문에 실제 통과를 `UI unverified`로 판정하던 문제를 고쳤습니다. 캡처는 증거 폴더 안에서 같은 이름의 파일이 하나뿐이면 인정하고, 브라우저 밖 시나리오는 이유와 대체 검증으로 통과하며 대체 검증은 결과 요약에 따로 표시됩니다. 게이트에 걸리면 어느 시나리오·경로가 왜 걸렸는지 메시지와 `unresolved.json`에 적습니다. (#606)
  요약: 하위 폴더 캡처와 브라우저 밖 시나리오가 있는 실제 통과가 사람 판단에서 멈추지 않고, 막히면 원인 시나리오·경로가 바로 보입니다. 기존 저장소는 `/harness-init --sync`로 러너를 다시 생성하면 반영됩니다.

## v0.99.0 (2026-11-26)
### 업데이트 후 해야 할 일

- handsfree 설정 탭에서 호출어를 직접 저장한 적이 있다면 새 기본 변형이 자동으로 들어가지 않는다. 필요하면 설정 탭에서 '페이 클로드'·'테이 클로드'·'헤드 클로드'를 변형으로 추가한다 (#598)

### 동작 변경

- handsfree: 받아쓰기가 자주 틀리는 짧은 말을 흡수한다. 호출어 '페이 클로드'·'테이 클로드'·'헤드 클로드', 중단의 '송단'·'종단', '5분 쉬어'가 붙어 적힌 '오픈시어'·'오픈시오'(5분 쉬기). 승인·번호 선택은 넓히지 않는다('스윙'은 승인이 아니고 '이 번'은 2번 선택이 아니다) (#598)

### 버그 수정

- **python3가 없어도 편집 가드가 한글(NFD) 폴더 저장소의 편집을 막습니다** — 생성된 direct-edit-guard가 경로 정규화에 python3만 써서, python3가 없거나 실패하는 macOS 환경에서는 NFD 폴더 저장소의 편집을 저장소 밖으로 오판해 통과시켰습니다. 이제 perl Unicode::Normalize로 대신 맞춥니다. (#576)
  요약: python3 없이도 perl로 경로를 맞춰 비교하므로, 컨벤션 문서를 읽지 않은 편집이 가드를 통과하지 않습니다. 기존 저장소는 `/harness-init --sync`로 가드를 다시 생성하면 반영됩니다.

## v0.98.0 (2026-11-26)
### 업데이트 후 해야 할 일

- Harness Board 창 앱을 쓰면 `board.sh launcher install`을 한 번 다시 실행하세요. 앱이 새 소스로 다시 만들어져야 창 앱에서 Teams 링크가 열립니다. (#592)

### 새 기능

- 보드 내 일정: 어댑터가 준 Teams 앱 링크(`msteams:`)를 버리지 않고, 누르면 브라우저 탭 없이 Teams 앱으로 바로 엽니다. 그 밖의 비-웹 링크는 지금처럼 버립니다. (#592)

### 동작 변경

- **로컬 기본 동시 실행 수 상한이 4에서 6으로 올라갑니다** — `bash tests/run.sh`와 그래프 러너가 `-j`·`HM_TEST_JOBS` 없이 쓰는 기본값이 `max(1, min(CPU/2, 6))`이 됩니다. 메모리가 빠듯하면 `-j 1` 또는 `HM_TEST_JOBS`로 낮춥니다. (#585)
  요약: 영역을 더 잘게 나눠 병렬 이득이 커졌습니다. 작은 머신에서는 CPU 절반 그대로입니다.
- **그래프 러너의 노드당 git·jq 호출이 줄었습니다** — 러너 밖 실행이 없는 동안 작업 트리 지문을 다시 쓰고, 미추적 파일 해시를 한 번에 구하며, 이어지는 기록성 상태 쓰기를 묶습니다. 지문 값과 저장된 기준점은 예전과 같아 진행 중인 런을 그대로 resume할 수 있습니다. (#585)
- **내 일정: 쌓인 요청은 [전체 | 요청자별]로 고르고, 할 일 제목은 눌러서 펼칩니다** — 켜고 끄는 칩 하나로는 묶은 뒤 전체 목록으로 돌아가는 길이 보이지 않았고, 잘린 제목과 상세는 마우스 툴팁으로만 볼 수 있었습니다. (#590)
  요약: 쌓인 요청을 펼치면 [전체 | 요청자별] 선택이 보입니다(이전 선택은 그대로 이어집니다). 할 일·완료함 줄의 제목을 누르거나 Enter·Space를 치면 잘린 제목 전체와 상세가 그 자리에 펼쳐지고, 다시 누르면 접힙니다.

### 버그 수정

- **멈춘 러너 카드도 PR이 병합·닫히면 '끝남'으로 내려간다** — 러너가 결정 대기·중단 상태에서 멈춘 뒤 사람이 PR을 직접 병합하거나 닫아도 카드가 '지금 할 일'에 남았다. (#588)
  요약: 보드가 멈춘 러너 카드의 PR 상태도 읽어, 병합·닫힘·거절된 PR의 카드는 완료로 옮기고 남은 이어 가기·승인 명령을 지운다.

## v0.97.0 (2026-11-26)
### 새 기능

- **어댑터가 받은 시각·요청자·되돌리기를 선언할 수 있고, 완료함에서 최근 7일 완료를 다시 엽니다** — 항목에 선택 `created`·`from`, 일정에 `shared`, 소스에 `reopen` 명령을 둘 수 있습니다. 구글 캘린더는 내 것이 아닌 캘린더 일정에 `shared`를 답니다. (#567)
  요약: 받은 시각·요청자·되돌리기 계약과 완료함이 생겼습니다.

### 동작 변경

- **내 일정이 '지금·다음' 카드 하나로 시작합니다** — 할 일을 새로 맡겨진 요청·기한 있음·쌓인 요청으로 가르고, 이번 주·완료함·연결한 곳은 접어 둡니다. 오늘 숫자 줄은 빼고 수는 절 제목 옆에만 둡니다. (#567)
  요약: 열자마자 지금 할 일만 보이게 내 일정을 다시 배치했습니다.
- **그래프 러너가 노드마다 띄우던 jq·git·date 프로세스를 줄여 노드 진행이 빨라진다** — 상태·그래프를 jq 한 번에 묶어 읽고, 연달아 쓰던 상태를 한 번에 쓰며, macOS 기본 git 껍데기(/usr/bin/git)를 거치지 않고 실제 git을 부른다. 출력·상태 파일·종료 코드는 그대로다. (#569)
  요약: 병합까지 가는 러너 한 번에 jq 호출이 303회에서 145회로 줄었다.
- **느린 테스트 영역을 30초 안팎으로 나누고 보드 테스트의 고정 대기를 조건 대기로 바꿨다** — 로컬 전체 회귀와 CI 샤드 시간을 줄이려고. 보드 서버의 상태 캐시 간격(`BOARD_STALE_SYNC_SECONDS`)을 테스트용 환경변수로 열었고 기본값(30초)은 그대로다. (#570)
  요약: 기여자가 `bash tests/run.sh`를 기다리는 시간이 줄어든다. 플러그인 사용자에게 보이는 동작은 바뀌지 않는다.
- 보드 '내 일정'의 할 일 적기에서 기한 칸을 [기한] 버튼으로 바꿨습니다. 누르면 오늘·내일·이번 주 금요일·다음 주 월요일 빠른 선택과 날짜 직접 고르기가 열리고, 고른 날짜는 `12/2 (수)`처럼 보이며 ×로 지울 수 있습니다. (#581)

### 버그 수정

- **같은 날 일정이 계정·시간대와 무관하게 시각순으로 보입니다** — 시간대 오프셋이 섞인 시각 문자열을 글자 순으로 견줘 10:00 → 19:30 → 19:00처럼 섞였습니다. (#567)
  요약: 일정 정렬을 실제 시각 기준으로 바꿨습니다.

## v0.96.1 (2026-11-25)
### 버그 수정

- 보드 작업 현황이 결정·승인 대기(`user_decision`·`waiting_approval`)와 불변식 위반을 '사람 필요'로 보여 줍니다. 멈춘 런(`stopped`)은 resume 명령과 함께 '대기·막힘'으로, `abandoned`는 끝남으로 보여 줍니다. 알 수 없는 상태는 더 이상 '진행 중'으로 보이지 않습니다. 7일(`BOARD_DECISION_STALE_DAYS`)을 넘긴 결정 대기는 '대기·막힘'으로 내립니다. (#564)
- 러너 Brief가 전체 회귀를 `tests/run.sh -j 2`로 고정해 `HM_TEST_JOBS`(사용자 설정·기본값)가 적용되지 않던 문제를 고쳤습니다. 문서·템플릿·Brief 프롬프트가 `-j` 없이 적고, `HM_TEST_JOBS`를 스스로 읽지 않는 실행기에는 리터럴 숫자 대신 `$HM_TEST_JOBS`를 넘기라고 안내합니다. (#544)

## v0.96.0 (2026-11-25)
### 새 기능

- `HM_TARGET_CI=notify`(저장소별 `HM_TARGET_CI_REPOS`): 병합 뒤 병합 커밋 CI를 기다리지 않고, 실패하면 progress·상태·데스크톱 알림으로 알린다 (#557)

### 동작 변경

- 보드 열기(`/ai-harness:board`·`board.sh open`)가 macOS 창 앱(Harness Board.app, `kind=window`)이 설치돼 있으면 브라우저 대신 그 창으로 엽니다 — 이미 떠 있으면 새로 띄우지 않고 앞으로 가져옵니다. 창 앱이 없거나 AppleScript 앱(`applet`)이거나 macOS가 아니면 지금처럼 브라우저로 엽니다.
- 러너: 원격 CI가 있는 저장소에서는 final_checks(전체 회귀)를 로컬에서 돌리지 않고 원격 CI를 최종 관문으로 삼는다. 원격 CI가 없거나 push하지 않는 저장소는 지금처럼 로컬에서 돌린다 (#557)
- **회귀 테스트가 기본으로 CPU 수에 맞춰 병렬로 돕니다** — `bash tests/run.sh`는 `-j`도 `HM_TEST_JOBS`도 없으면 `max(1, min(CPU/2,4))`개 영역을 동시에 돌립니다. 직렬은 `-j 1`로 고릅니다. 블록별 시간을 보는 `--profile`, CI 샤딩용 `--shard i/n`을 추가했고, GitHub Actions는 lint job과 4개 샤드로 나눠 돕니다. 느린 세 영역(automation·workflow-merge·workflow-runs)은 고정 대기를 조건 대기로 바꾸고 여러 영역으로 나눠 병렬로 돕니다. (#556)
  요약: ai-harness 저장소를 개발할 때 `bash tests/run.sh`가 기본으로 병렬로 돌고 `--profile`로 느린 블록을 찾습니다.
- **기능 PR의 변경 항목을 `changelog.d/` 조각 파일에 씁니다** — PR마다 `changelog.d/<이슈>-<요약>.md`에 소제목과 항목을 쓰고, 릴리스 때 `scripts/release-prep.sh <version>`이 소제목별로 합쳐 버전 절을 만든 뒤 조각을 지웁니다. `--check`는 조각 형식도 검사합니다. 동시에 열린 PR들이 `CHANGELOG.md` 맨 위에서 충돌하지 않습니다. (#558)
  요약: 변경 항목은 이제 `CHANGELOG.md` 대신 `changelog.d/` 아래 PR별 파일에 적습니다. 릴리스 노트 형식은 그대로입니다.

### 버그 수정

- 러너 Brief와 기능 워크플로 문서가 '버전 파일을 바꾸지 않았다' 같은 base 대비 변경 검사를 merge-base(`origin/<base>...HEAD`) 기준으로 씁니다. 런 도중 develop에 릴리스가 들어와도 거짓 실패하지 않고, repair가 버전 파일을 base 값으로 맞춰 PR에 버전 변경이 생기던 문제가 없어집니다. (#543)
- 러너 deliver·repair 노드가 넓은 회귀는 러너 checks에 맡기고 바꾼 영역 테스트만 포그라운드로 돌리게 하고, `workflow-driver.sh status`가 정규화된 `git_policy`(`pr-only`)와 개인 단계(`delivery`)를 따로 보이게 한다 (#534)
- 러너 release가 릴리스 도중 develop이 움직여 따라잡을(push 전 rebase, push 뒤 merge) 때 `prepare_cmd`를 다시 돌리지 않고 checks만 다시 돌립니다. 같은 버전 절이 이미 있어 `scripts/release-prep.sh`가 `changelog already carries`로 실패하고 릴리스가 사람 판단에서 멈추던 문제가 없어집니다. 따라잡을 때 새로 들어온 Unreleased 항목은 다음 릴리스에 들어갑니다. 또 macOS 기본 bash 3.2에서 release plan 프롬프트의 단계 문장이 `syntax error`로 깨지던 문제를 고쳤습니다. (#554)

## v0.95.0 (2026-11-25)
### 새 기능

- **보드 '내 일정'을 체크 줄·기한·아침 요약 중심으로 다시 짰습니다** — 답해야 할 것·할 일이 큰 카드 대신 한 줄씩(완료 원 | 제목·출처·요청자·기한 | 원본 열기) 놓이고, 완료한 직접 적은 할 일은 토스트의 [되돌리기]로 다시 엽니다. 할 일에 기한을 적을 수 있고(보드 날짜 칸, `board.sh todo add --due YYYY-MM-DD[THH:MM]`), 기한 있는 것이 이른 순으로 먼저 오며 '기한 지남'·'오늘까지' 배지가 붙습니다. 맨 위 한 줄이 기한 지남·오늘까지·답할 것·할 일·남은 일정 수를 말하고, 이 브라우저가 처음 보는 항목에는 '새로'가, 사이드바 '내 일정'에는 새로 온 수(없으면 기한 지난 수)가 붙습니다. 일정 어댑터 계약에 선택 `due`가 생겨 메신저 스킬이 넘기는 할 일의 기한도 같이 보입니다. (#539)
  요약: 할 일이 많아도 한눈에 보이고, 기한이 지난 것과 새로 들어온 것이 먼저 눈에 띕니다.

- **아침 요약을 보드에 남기고, 요약 재료를 한 번에 꺼냅니다** — 정기 작업이 `board.sh brief set [--source 이름] < 글`로 남긴 요약이 '내 일정' 맨 위 '아침 요약' 카드로 보입니다(오늘 받은 것만, 길면 접힘). `board.sh agenda summary`는 오늘 일정·답할 것·기한순 할 일(지난 것 표시)을 JSON으로 내어, 메신저 아침 요약 같은 스킬이 보드에 모인 일정·할 일까지 합쳐 요약하게 합니다. (#539)
  요약: 아침 요약을 보내던 작업이 보드의 일정·할 일까지 합쳐 요약하고, 그 글을 보드에서 바로 보고 대응합니다.

### 버그 수정

- `scripts/release-prep.sh <version>`이 릴리스 절을 확정한 뒤 그 위에 빈 `## Unreleased` 머리를 남깁니다. `--check`는 머리가 없으면 경고합니다. (#527)

- 보드: `BOARD_PORT`를 정하지 않았을 때 기본 포트 8765를 다른 프로세스가 쓰고 있으면 보드가 뜨지 않던 문제를 고쳤습니다. 이제 8765부터 8774까지 빈 포트를 찾아 띄우고 실제 주소를 `server.json`에 남깁니다. `BOARD_PORT`를 정했으면 지금처럼 그 포트만 씁니다.
- 러너 merge가 GitHub이 충돌 여부를 아직 계산 중(`UNKNOWN`)일 때 바로 멈추지 않고 약 2분 동안 15초 간격으로 다시 확인합니다. 그 사이 판정이 나면 병합하거나 `sync_base`로 이어 가고, 기다리는 동안 진행 로그에 남깁니다. (#542)

- **디자인 규칙 문서의 여백 단계를 실제 CSS 값에 맞췄습니다** — `docs/design-system.md` `## 레이아웃`이 본문 가로 여백 `--space-6`·페이지 머리 아래와 열 사이 `--space-4`·목록 항목 사이 `--space-2`로 적고 있었지만 `components.css`는 `--space-8`·`--space-5`·`--space-3`(`.ds-stack`)을 씁니다. 문서를 CSS에 맞췄고 화면은 바뀌지 않습니다. 테스트가 이제 문서와 CSS 값을 직접 비교합니다. (#524)

- **구글 캘린더 연결을 마친 탭에서 누를 수 없는 '이 탭 닫기' 버튼을 뺐습니다** — 브라우저는 스크립트가 연 탭만 닫게 하므로, 보드가 연 탭에서는 버튼이 동작하지 않았습니다. 자동으로 닫히지 않으면 단축키(⌘W·Ctrl+W)를 안내합니다. (#539)

### 동작 변경
- 디자인 스킬 지도에 용어 절(디자인 시스템·규칙 문서·기준 화면·형제 화면·채점·검토·비평·다듬기)을 두고, 기존 화면 다듬기는 `/design-polish`가 주도하며 `impeccable`은 비평 보조로 바뀐다. 랜딩 작업 보조에 `design-references`가 들어간다. design-audit는 UX 라이팅 규칙 문서가 있으면 카탈로그에서도 용어를 `ux-writing-audit`로 넘기고, `## 문구` 절이 없어도 정직성과 `### 서비스` 톤 일관성으로 E를 잰다. design-system-builder의 문구 규칙 질문은 라운드당 3개 상한 안에서 묻는다. (#514 #533)

## v0.94.0 (2026-11-25)
### 새 기능

- **디자인 규칙 문서 `## 원칙`에 `### 서비스`, 문구 규칙 원본은 `ux-writing.md` 하나** — `design-system-builder`가 서비스의 사용자와 상황·핵심 일·성격('A보다 B' 대비 쌍)·피할 것·근거를 `### 서비스`에 기록하고, `design-screen`·`landing-page`·`design-polish`·`design-audit`가 이를 근거로 읽어 다시 묻지 않습니다. `ux-writing.md`가 없으면 builder가 "문구 규칙도 같이 만들까요?"라고 묻고 `ux-writing-builder` 절차로 만들며, 디자인 `## 문구`는 `원본: <경로>`를 가리키는 형태가 됩니다. 문구 규칙 문서 감지는 `ux-writing-audit`의 규칙 하나를 저장소 기준으로 씁니다. (#514 #516)
  요약: 서비스 성격을 한 번 적어 두면 디자인 Skill들이 같은 근거로 화면을 만들고 잽니다. 문구 규칙은 `ux-writing.md` 한 곳에 둡니다.

- **design-references가 모바일 페이지·인쇄물·그래픽 레퍼런스도 모읍니다** — design-references가 모바일 페이지·인쇄물·그래픽 레퍼런스도 모은다(매체별 최소치·캡처 폭·탭 라벨, 이미지 레퍼런스, 모음 사이트 작품 단위). `design-refs.sh capture|check|board --medium mobile-page|print|graphic`으로 정하면 작업 폴더의 `medium.json`에 남고, 정하지 않으면 지금처럼 웹페이지입니다. 인쇄물·그래픽은 인터랙션·비교작이 선택이고, 모바일 페이지는 폰 폭(390)으로 캡처하며, 보드 탭·분석 라벨이 매체에 맞게 바뀝니다. 레퍼런스에 이미지 원본 주소(`image`)를 바로 둘 수 있고, Pinterest·Behance·Dribbble·Notefolio 작품은 작품마다 다른 사이트로 셉니다. (#518)
  요약: 청첩장·포스터처럼 웹페이지가 아닌 레퍼런스는 `--medium mobile-page|print|graphic`으로 모으세요. 랜딩 페이지 실행은 그대로 웹페이지입니다.

- **보드 하네스 설정에 '스킬' 탭이 생겼습니다** — 카탈로그 스킬(jira·confluence·datadog·sentry·langfuse)과 디자인 스킬의 설치·토큰·연결 상태를 `~/.claude/skills`·`~/.agents/skills` 실제 상태 그대로 보고, [설치]·[설정하기]·[제거]·[연결 확인]으로 그 스킬 하나만 다루는 setup 세션을 띄웁니다. 세션은 작업 현황에 보이고, 끝나면 상태를 다시 읽습니다. 토큰은 대화·보드에 남기지 않고 별도 터미널의 숨김 입력으로 저장합니다. (#494)
  요약: `/ai-harness:setup`을 대화로 돌리지 않아도 보드에서 스킬을 설치하고 토큰을 설정할 수 있습니다.

- **구글 캘린더를 준비 없이 버튼 하나로 연결하고, 계정을 여럿 잇습니다** — 보드 '내 일정 → 연결한 곳'의 구글 캘린더 [연결]이 플러그인에 든 공용 데스크톱 OAuth 클라이언트로 바로 동작합니다. 이제 Google Cloud 프로젝트·OAuth 클라이언트를 직접 만들 필요가 없습니다(직접 만든 클라이언트 `~/.ai-harness/google-oauth-client.json`이 있으면 그것을 씁니다). 데스크톱 앱의 client secret은 구글도 기밀로 보지 않는 값이고, 보호는 PKCE·state 확인·사용자 동의가 맡으며, 토큰은 여전히 이 PC에만 남고 중개 서버는 없습니다. 연결한 뒤 [계정 추가]로 회사·개인 계정을 더하면 일정이 합쳐지고(두 계정이 같은 캘린더를 보면 한 번), 계정마다 [끊기]가 있으며, 한 계정 로그인이 만료돼도 다른 계정 일정은 계속 보이고 그 계정에만 '다시 연결 필요'가 붙습니다. 일정 어댑터 계약에 선택 `accounts` 명령이 생겨 스킬이 주는 어댑터도 같은 방식으로 계정을 여럿 이을 수 있습니다. (#519)
  요약: 내 일정의 [연결]만 누르면 구글 캘린더가 연결되고, [계정 추가]로 회사·개인 계정 일정을 한곳에서 봅니다.

- **보드 '내 일정 > 연결한 곳'의 [설정하기]가 설정 세션을 바로 띄웁니다** — 일정 소스를 주는 스킬이 `agenda.json`에 `setup_prompt`를 두면, 준비가 덜 된 소스의 [설정하기]가 그 안내만 진행하는 세션을 엽니다. `setup_prompt`가 없으면 지금처럼 안내 문구를 펼쳐 보여 줍니다. 세션은 작업 현황에 보이고, 끝나면 보드가 상태를 다시 읽으며, 비밀 값은 대화·보드에 남지 않습니다. (#525)
  요약: 일정 소스 설정을 대화창에서 직접 시작하지 않아도 보드 버튼 하나로 안내 세션이 열립니다.

- **디자인 규칙 문서 `## 레이아웃`에 `### 여백 관계`·`### 묶기` 하위 절** — `design-system-builder`가 관계(요소 안·그룹 안 항목 사이·그룹 사이·구획 사이)별 간격 단계와 묶기 사다리(여백 → 구획선 → 면 → 접기)·중첩 한도·정렬을 기본값으로 제안하고, `design-audit`가 축 A에서 관계에 맞지 않는 단계·안쪽/바깥쪽 역전·중첩 한도 위반을 잽니다. 기존 규칙 문서에 하위 절이 없으면 감점하지 않고 "규칙 결정 필요"에 올리며, builder는 갱신 때 추가를 제안합니다. (#514)
  요약: 디자인 규칙 문서가 어떤 간격을 어디에 쓰고 무엇으로 묶는지 정하고, 디자인 점검이 그 규칙으로 여백을 잽니다.

### 버그 수정

- design-references: 직접 연 경쟁사(`source: "direct"`)와 같은 도메인의 다른 경로를 검색 근거로 인정하고, `design-refs.sh check`가 절차 4의 필수 필드·매체별 layout 폭을 `<id>: <필드>`로 거부하며, 새 `landing-board-check.mjs`가 보드를 탭마다 열어 이미지·영상 로드 실패를 잡는다 (#529)

### 동작 변경

- **러너 런의 검사가 빨라집니다** — 러너가 검사를 병렬로 돌립니다: 모든 검사에 `HM_TEST_JOBS`(기본 `min(ncpu/2,4)`, `~/.ai-harness/config`의 `HM_TEST_JOBS`로 조정)를 넘기고, 이 저장소의 `tests/run.sh`는 `-j`가 없으면 그 값을 동시 실행 수로 씁니다. 같은 트리에서 이미 통과한 검사는 다시 돌리지 않고 재사용하며, 전체 회귀와 함께 도는 `--changed`(sync_base·릴리스 준비)는 건너뜁니다. 검사별 소요 시간을 progress.log와 `status`에 남깁니다. 느린 영역 목록은 `tests/slow-areas.txt`로 옮겨, 그 목록만 바꾼 PR의 `--changed`가 해당 영역만 돕니다. deliver는 Red/Green 대상 영역만 돌리고 전체 회귀는 리뷰 뒤 러너가 한 번 돕니다. 기존 프로젝트는 `/ai-harness:harness-init --sync`로 러너를 받습니다. (#513)
  요약: 러너가 검사를 병렬로 돌리고 같은 트리에서 통과한 검사를 다시 돌리지 않아 런이 짧아집니다. 동시 실행 수는 `HM_TEST_JOBS`로 바꿉니다.

- **`design-audit` 축 E는 `ux-writing.md`가 있으면 말투·어미·용어·금지어로 감점하지 않습니다** — 이 항목들은 `ux-writing-audit`로 넘긴다고 보고하고, E는 정직성과 `### 서비스` 톤 일관성만 잽니다. 가리키기 형태의 `## 문구`는 절 없음으로 보지 않고, 두 문서가 다 가득하면 감점 없이 `규칙 결정 필요: 문구 규칙 중복`을 올립니다. `### 서비스`와 `ux-writing.md`가 없는 프로젝트는 지금과 같습니다. (#516)
  요약: 문구 규칙 문서가 있는 프로젝트에서는 디자인 점수가 말투·용어로 깎이지 않고, 그 검사는 `ux-writing-audit`가 맡습니다.

- **병합이 기준 브랜치 충돌로 막혀도 사람에게 넘기지 않고 따라잡습니다** — 병합까지 자동화한 런(`HM_DELIVERY_LEVEL=merge`·`deploy`)에서 PR이 기준 브랜치와 충돌해 병합이 막히면, 새 `sync_base` 단계가 최신 기준 브랜치를 일반 merge로 들이고 충돌을 풉니다(충돌 해소만 에이전트가, 커밋·push는 러너가). 검사를 다시 통과해야 일반 push하고 원격 CI와 병합을 다시 거칩니다 — rebase·force push는 하지 않습니다. 3회(`limits.max_base_syncs`)를 넘기거나 풀지 못한 충돌·검사 실패가 남으면 그때 사람에게 넘깁니다. 원격 CI를 기다리는 동안 들어온 기준 브랜치 병합 커밋 하나(GitHub "Update branch" 등)도 멈추지 않고 같은 경로로 잇습니다. 충돌이 아닌 막힘과, 충돌과 다른 막힘이 같이 있을 때는 지금처럼 사람에게 넘깁니다. feature·bug-fix 그래프에 적용되며, 기존 프로젝트는 `/ai-harness:harness-init --sync`로 그래프를 받습니다. (#508)
  요약: 병합 단계 런이 기준 브랜치 충돌 한 번으로 멈추지 않고, 기준 브랜치를 병합·재검사·push한 뒤 병합까지 잇습니다.

- **구글 캘린더 연결을 마친 브라우저 탭이 깔끔하게 끝납니다** — 허용 뒤 돌아온 탭이 회색 글자 한 줄로 남고 주소창에 일회용 확인 값(code·state)이 보이던 것을, 주소에서 그 값을 지운 완료 화면(라이트·다크)으로 바꾸고 탭을 스스로 닫아 봅니다. 브라우저가 닫기를 막으면 [이 탭 닫기]와 안내가 남습니다. 확인 값은 이미 쓰였고 PKCE 없이는 쓸 수 없어 보안 문제는 아니었습니다. (#519)
  요약: 구글 허용을 마치면 완료 화면이 뜨고 탭이 닫힙니다. 닫히지 않으면 직접 닫으면 됩니다.

- **내 일정의 일정 목록을 날짜별 줄 목록으로 바꿨습니다** — 일정마다 큰 카드에 출처 칩·"종일"·캘린더 이름·"원본에서 보기"가 반복되던 것을, 날짜 머리(오늘·내일은 날짜도) 아래 한 줄씩(시간 | 제목·캘린더 이름 | 원본 열기 아이콘)으로 줄였습니다. 지금 하는 일정에는 '진행 중' 배지가 붙고 지난 일정은 흐리게 보이며, 넓은 화면에서는 일정이 왼쪽 넓은 열을 쓰고 답해야 할 것·할 일이 오른쪽에 위아래로 섭니다. (#519)
  요약: 하루치 일정이 한 화면에 들어오고, 지금 하는 일정과 지난 일정이 한눈에 구분됩니다.

### 업데이트 후 해야 할 일

- 예전에 직접 만든 OAuth 클라이언트로 연결해 둔 사람은 그대로 쓰면 됩니다. 토큰은 처음 일정을 가져올 때 계정별 파일로 옮겨집니다. 공용 클라이언트로 바꾸려면 `~/.ai-harness/google-oauth-client.json`을 지운 뒤 구글 캘린더 계정을 끊고 다시 연결하세요.
  요약: 따로 할 일은 없습니다. 공용 클라이언트로 바꾸려면 직접 만든 클라이언트 파일을 지우고 다시 연결하세요.

## v0.93.0 (2026-11-25)
### 새 기능

- **말로 Claude Code 세션을 부리는 음성 입력 `/handsfree`와 상태 화면 `/handsfree-ui`** — 손을 쓸 수 없을 때 "헤이 클로드, ~"로 시작한 말을 기기 안에서 받아써(whisper.cpp) 승인·거절·번호·중단·세션 이동·답변 읽어 주기·요약·긴 말 받아쓰기·"끝나면 알려 줘" 같은 조작을 하고, 나머지는 현재 Orca 세션에 프롬프트로 보냅니다. 세션이 자동 승인 모드여도 사고가 나지 않게 입력 칸이 보일 때만 글자를 보내고, 승인 창이 떠 있으면 보내지 않으며, "앞으로 묻지 않음" 선택지·위험 명령은 음성 한마디로 통과시키지 않습니다. 상태 화면은 방금 들은 말과 결과·마이크 음량·세션별 승인 대기를 보여 주고 말 끝 기다림·소리·조용한 시간·호출어·세션 별명·단축 명령을 바꿉니다. macOS·Orca 전용이고 `handsfree setup`이 녹음 도구·받아쓰기 서버·모델을 설치합니다. (#472)
  요약: "헤이 클로드, ~"라고 말하면 손을 쓰지 않고 Orca 세션에 지시하고 승인 창에 답합니다. 상태 화면에서 무엇을 들었는지 보고 설정을 바꿉니다.

- **러너 런을 `stop`으로 멈추고 `resume`으로 잇습니다** — `workflow-driver.sh stop [--run <id>] [--reason "<사유>"]`가 그 런이 기록한 러너 프로세스와 노드 자식 프로세스 그룹만 TERM→5초→KILL로 멈추고 `stopped`(노드·시각·사유)로 남깁니다. 같은 머신의 다른 런이나 러너를 부른 세션은 건드리지 않습니다. 러너가 밖에서 끊기면 `status`가 stale로 보이고, 러너만 죽고 노드 그룹이 남아 있으면 `resume`을 거부하고 `stop`이 그 그룹을 정리합니다. 터미널이 닫혀도(HUP) 노드 그룹을 정리합니다. 어댑터와 위임 지침은 러너·세션을 `pkill`·`killall` 같은 패턴 kill로 멈추지 말라고 안내합니다. (#495)
  요약: 돌고 있는 러너 런은 `workflow-driver.sh stop --run <id>`로 멈추고 `resume`으로 이어 가세요. 패턴 kill은 다른 런까지 끕니다.

- **보드에 '내 일정' 화면이 생겼습니다** — 보드에 작업 현황과 별개인 '내 일정' 화면이 생겼습니다. 구글 캘린더 일정과, 스킬이 제공하는 어댑터의 항목, 보드나 `board.sh todo`로 직접 적은 할 일을 한곳에서 봅니다. 구글 캘린더는 직접 만든 OAuth 클라이언트로 연결하며 `/ai-harness:setup`이 만드는 법을 안내합니다. 읽는 것과 저장 위치는 `docs/privacy.md`에 있습니다. (#492)
  요약: 보드의 '내 일정'에서 오늘·이번 주 일정, 답해야 할 것, 직접 적은 할 일을 한 화면에 봅니다.

## v0.92.0 (2026-11-25)
### 새 기능

- **릴리스를 그래프 러너로 실행합니다** — `workflow-driver.sh start --workflow release --version <x.y.z>`가 버전을 확정하고(없으면 plan이 제안하고 러너가 태그 중복·최신 태그보다 큰지 확인), `origin/develop`에서 릴리스 브랜치를 따 PR을 열고 원격 CI를 기다립니다. 개인 배포 단계(`HM_DELIVERY_LEVEL`)가 `pr`이면 PR에서 멈추고 남은 수동 절차를 남기며, `merge`·`deploy`면 merge commit으로만 병합하고(호스트가 squash를 허용해도 쓰지 않음) CHANGELOG 노트로 태그·릴리스를 발행합니다(노트가 비면 만들지 않음). `deploy`는 배포 확인 명령을 더하고, 끝에 기록 명령과 `main` → `develop` fast-forward 명령을 남깁니다 — `develop`에는 러너가 push하지 않습니다. 실행 중 `develop`이 움직이면 push 전에는 rebase, push 뒤에는 merge로 따라잡고 검증을 다시 돕니다. `harness-init`이 태그 방식 릴리스를 감지해 manifest `release_policy`에 근거와 함께 남기고, `/release` 진입점을 설치합니다. (#493)
  요약: `/release` 또는 `workflow-driver.sh start --workflow release --version <x.y.z>`로 릴리스 PR부터 태그·노트 발행까지 러너에 맡깁니다. 어디까지 갈지는 개인 배포 단계가 정하고, `release_policy`가 없으면 `/ai-harness:harness-init --sync`로 먼저 감지합니다.

- **리뷰가 배치 조회의 메모리 위험을 잡습니다** — 배치·스윕·일괄 API처럼 한 번에 여러 행을 읽는 경로에서, 판정·집계만 하는 조회가 큰 본문 컬럼(LONGTEXT·MEDIUMTEXT·TEXT·LOB 등)까지 행째 읽거나 건수 상한이 없으면 운영에서 메모리가 터집니다. 러너의 review·inspect·re_review 노드가 데이터 조회가 있는 변경에 한해 상한 없는 다건 조회, 대형 컬럼을 통째로 읽는 판정 조회, 컬렉션 fetch join + 페이징, 호출측·수신측 상한 불일치를 보고 "건수 상한 × 행 크기" 추정을 근거로 적으며(조회 정의가 diff 밖이어도 이번 변경이 호출 경로·건수를 바꾸면 대상이고, fetch join으로 딸려 오는 엔티티 컬럼까지 열어 행 크기를 잽니다), 가용성 위험이면 blocking으로 냅니다. 데이터 조회가 없는 변경(프론트 등)에는 적용하지 않습니다. `/harness-init`은 데이터 접근 계층이 있는 프로젝트에 `code-conventions.md` "대량 조회 메모리" 절과 reviewer 체크 항목을 씁니다 — 실측 규칙만 쓰는 원칙의 예외인 검증된 기본 규칙입니다(백엔드 저장소 2곳 리뷰 측정에서 검출 40% → 96%). A/B 과제 `archive-stale-docs`가 같은 결함을 구현 쪽에서 잽니다. (#499)
  요약: 배치 판정 조회가 큰 컬럼까지 읽거나 상한이 없으면 러너 리뷰가 "건수 × 행 크기" 근거와 함께 blocking으로 짚습니다. 새로 초기화하는 백엔드 프로젝트는 같은 규칙이 컨벤션 문서와 reviewer에 들어갑니다.

### 동작 변경

- **디자인 검토가 정지 캡처로 못 보던 것을 따로 봅니다** — `design-reviewer`는 OS가 그리는 기본 `<select>` 펼침 목록이 헤드리스 캡처에 찍히지 않는다는 것을 알고, 드롭다운까지 직접 꾸민 화면에 섞인 기본 컨트롤을 비주요 소견으로 적습니다. 새 기준으로 조작 요소(목록 머리의 정렬이 폼 입력칸 크기·채움을 물려받았는지, 세로 목록 끝에 다음 행동이 있는지), 디자인 근거 사용(공용 컴포넌트 파일을 불러오는지 — 그 결과로 직접 적은 토큰 값은 같은 원인 하나로), 상품·서비스를 파는 화면의 만든 솜씨(글자로 때운 아이콘·잘린 상품 사진·테두리 겹침·같은 섹션 반복·눈썹 글자 남발)를 보고, 상태에서는 합계가 품절 같은 제외 항목을 빼고 계산되는지 봅니다. `design-audit` 루브릭(과 `design-screen` 사본)의 "자주 빠지는 함정"에는 기본 select를 "렌더 확인 필요"로, 문서가 정한 정렬·필터 컴포넌트 대신 입력 컴포넌트를 쓴 것(형제와만 다르면 축 D)과 공용 컴포넌트 파일을 불러오지 않은 것을 축 C 위반 후보로 넣었습니다. (#496)
  요약: 디자인 검토가 기본 선택창, 입력칸처럼 무거운 정렬, 목록 끝에 없는 더보기, 쇼핑 화면의 허술한 부분과 디자인 시스템을 실제로 쓰는지까지 봅니다.

- **자동 승인 Brief가 완료 조건을 빠뜨리면 통과하지 못합니다** — `HM_APPROVAL=auto`의 feature·bug-fix Brief는 요청·이슈의 완료 조건마다 검증 케이스나 사유 있는 범위 밖 판단을 적은 대응표(`acceptance_map`)를 냅니다. 대응도 사유도 없는 조건이 있으면 자동 승인하지 않고 Brief를 다시 쓰며, 2회를 넘으면 `user_decision`으로 멈춥니다. 리뷰는 원 요청·이슈의 빠진 완료 조건을 blocking으로 냅니다. deliver 중에도 `revise --feedback`으로 실행을 죽이지 않고 Brief로 돌아갈 수 있습니다. (#501)
  요약: 자동 승인이 이슈의 완료 조건을 빠뜨린 계획을 그냥 넘기지 않고, 구현 중에 빠진 게 보이면 러너를 멈추지 않고 계획으로 되돌릴 수 있습니다.

### 업데이트 후 해야 할 일

- 러너 리뷰 점검은 `/ai-harness:harness-init --sync`로 `workflow-driver.sh`를 받으면 켜집니다. 이미 만든 프로젝트의 `code-conventions.md`·reviewer 페르소나는 사람 소유 파일이라 sync로 바뀌지 않습니다 — 데이터 조회가 있는 프로젝트는 `skills/harness-init/SKILL.md`의 "대량 조회 메모리" 절과 체크 항목을 직접 옮겨 넣으세요. (#499)
  요약: `/ai-harness:harness-init --sync`로 러너를 받으면 리뷰 점검이 켜집니다. 기존 프로젝트의 컨벤션 문서와 reviewer에는 규칙을 직접 옮겨야 합니다.
- 자동 승인 Brief의 완료 조건 대응표 인계(`brief_coverage_incomplete`)와 deliver 중 `revise`로 Brief 복귀는 그래프 엣지가 있어야 동작합니다. 기존 프로젝트는 `/ai-harness:harness-init --sync` 전까지 사람 승인 대기로 멈추고, deliver 중 `revise`는 exit 2로 거부됩니다. (#501)
  요약: `/ai-harness:harness-init --sync`로 워크플로 그래프를 받아야 Brief 완료 조건 점검의 인계와 구현 중 계획 되돌리기가 켜집니다.

## v0.91.0 (2026-11-24)
### 새 기능

- **러너 기본 런타임을 개인 설정으로 고정할 수 있습니다** — 러너가 노드 세션을 띄울 CLI를 `~/.ai-harness/config`의 `HM_RUNTIME`(claude|codex)과 저장소별 `HM_RUNTIME_REPOS`(`<project_id>=claude|codex`)로 정합니다. 우선순위는 `--runtime` > 저장소별 > 전체 > 자동 선택이고, 고른 출처를 start 출력과 run state(`policy.runtime_source`)에 남깁니다. 설정한 CLI가 없으면 다른 런타임으로 바꾸지 않고 이유와 함께 멈춥니다. 보드 설정 › 작업에서 바꿀 수 있습니다. (#488)
  요약: 러너가 어디서 불려도 내가 고른 CLI(Claude·Codex)로 돌게 할 수 있고, 저장소마다 다르게 둘 수도 있습니다.

- **그래프 러너가 원인 조사를 실행합니다** — 그래프 러너가 `--workflow investigate`로 원인 조사를 실행합니다. 코드를 고치지 않으며 승인 대기 없이 끝납니다. 보고와 이슈 댓글 초안은 `~/.ai-harness/investigations/<저장소>/`에 남깁니다. 수정이 필요하면 `start --workflow bug-fix --investigation <보고>` 명령을 안내합니다. (#342)
  요약: 러너로 원인 조사를 돌리면 코드를 건드리지 않고 끝까지 가서 보고와 댓글 초안을 남기고, 고칠 것이 있으면 버그 수정 시작 명령을 알려 줍니다.

- **하네스 안내에 릴리스 이력과 쉬운 설명이 생겼습니다** — 하네스 안내에 버전마다 한 줄씩 "릴리스 이력"이 생겨, 날짜와 해야 할 일·새 기능·동작 변경 수를 보고 펼치면 그 버전에서 바뀐 것이 나옵니다. 최근 5개 버전이 보이고 나머지는 "이전 릴리스 더 보기"에 접혀 있으며, 아직 확인하지 않은 버전에는 "새 버전" 표시가 붙습니다. 지금까지는 확인한 버전이 현재 버전과 같으면(첫 설치 포함) 접힌 한 줄만 보였고, 여러 버전을 묶음으로 합쳐 버전별로 볼 수 없었습니다. 항목을 펼치면 CHANGELOG 원문 대신 사용자용 한두 문장 요약과, 필요하면 화면 캡처가 먼저 나오고 원문은 "자세히"에 접힙니다(요약이 없는 옛 항목은 원문 그대로). 기능 카드의 "새 기능" 표시는 확인 여부와 무관하게 최근 릴리스(최신 릴리스 날짜에서 7일 안, 적으면 최근 3개)에 생긴 기능에 붙고, 최근 릴리스 항목이 카드 명령을 말하면 "변경됨"이 붙으며, 기능 묶음 목차에도 묶음별 새 기능 수가 보입니다. v0.83.0부터의 항목에는 요약을 새로 달았고, CHANGELOG 항목의 `요약:` 줄과 화면 캡처(`assets/release-notes/`) 작성 규칙은 CONTRIBUTING.md에 있습니다. (#457)
  요약: 하네스 안내의 "릴리스 이력"에서 버전마다 바뀐 것을 보고, 항목을 펼치면 쉬운 설명과 화면이 먼저 나옵니다. 최근에 생기거나 바뀐 기능 카드에는 "새 기능"·"변경됨" 표시가 붙습니다.
  ![하네스 안내의 릴리스 이력: 버전마다 날짜와 변경 수, 펼친 항목의 요약](assets/release-notes/0.91.0-release-history.png)

- **맡긴 세션의 진행을 조율 세션 안에서 봅니다(선택 mod)** — `/plugin install harness-delegations@ai-harness`로 설치하는 Claude Code mod가, 이 세션이 Orca 탭으로 맡긴 세션(workspace 멤버 인계, `orca agent launch`, `orca worktree create --agent`)의 상태를 프롬프트 위 한 줄로 보입니다: 작업 중·입력 대기·정체·완료(화면의 PR 번호)·종료. 항목을 누르면 그 탭으로 가고, 탭이 닫혀 같은 worktree에 세션이 다시 뜨면 그 탭을 이어 봅니다. 상태가 바뀌면 알림과 함께 조율 세션에 메시지를 보내 에이전트가 결과(PR·CI, 질문 내용, 정체 원인)를 바로 보고합니다. `/harness-delegations`로 마지막 화면 몇 줄이 든 패널을 엽니다. (#465)
  요약: `/plugin install harness-delegations@ai-harness`로 설치하면 Orca 탭으로 맡긴 세션의 상태(작업 중·입력 대기·정체·완료)가 프롬프트 위 한 줄로 보이고, 상태가 바뀌면 에이전트가 결과를 바로 보고합니다.
- **병합된 worktree를 끝난 일 정리에서 확인하고 안전하게 지웁니다** — 워크플로 러너는 병합 뒤 worktree를 지우지 않고, PR 병합·깨끗한 작업 트리·원격에 없는 커밋 없음·중첩 clone 없음·링크된 worktree 조건만 판정해 `state.json`의 `worktree_cleanup`(정리 가능 여부와 이유)과 진행 로그에 남깁니다. 실제 삭제는 보드의 끝난 일 정리(세션과 무관한 후보 포함)와 workspace 세션 정리가 하며, 실행 직전 조건을 다시 확인합니다. 그 worktree를 쓰는 살아 있는 세션(보드에서 숨긴 세션 포함)이 있거나 세션 조회에 실패하면 지우지 않고 이유와 함께 보존합니다. Orca 삭제가 실패하면 강제 없이 `git worktree remove`로 넘어갑니다. (#454)
  요약: 보드의 "끝난 일 정리"에서 PR이 병합되고 변경이 남지 않은 worktree를 골라 지울 수 있습니다. 러너는 지우지 않고 정리 가능 여부만 기록하며, 살아 있는 세션이 있거나 확인하지 못하면 보존합니다.

### 동작 변경

- **러너가 codex가 깔려 있다는 이유만으로 codex를 고르지 않습니다** — `workflow-driver.sh start`에 `--runtime`이 없을 때 지금까지는 codex가 PATH에 있으면 항상 codex로 노드 세션을 띄워, Claude Code에서 부른 러너도 codex로 돌고 `harness.json` `integrations`도 무시했습니다. 이제 러너를 부른 런타임(Claude Code면 claude, Codex면 codex)을 따르고, 판별되지 않으면 `integrations`에 적힌 것 중 설치된 CLI가 하나면 그것, 아니면 설치된 CLI가 하나뿐일 때 그것을 씁니다. 둘 다 설치돼 있고 정할 근거가 없으면 고르지 않고 `--runtime`을 요구하며 exit 2로 끝납니다 — 터미널·스케줄러에서 `--runtime` 없이 부르던 스크립트는 `--runtime`을 붙여야 합니다. Claude Code에서 부른 러너는 이제 claude로 돌아, 저장소가 Claude 설정 폴더 안이면 시작 전에 거부됩니다(`--runtime codex`로 실행). (#476)
  요약: 러너는 이제 부른 도구(Claude Code·Codex)를 따라 세션을 띄웁니다. 정할 수 없으면 `--runtime claude|codex`를 달라고 합니다.

- **러너 리뷰 단계가 라운드마다 전체 회귀를 돌리지 않습니다** — `/implement-feature`·`/fix-bug` 러너의 Brief가 검증 명령을 둘로 나눕니다. `checks`(바뀐 영역 테스트·린트)는 리뷰·수리 때마다, `final_checks`(전체 회귀·전체 빌드)는 리뷰에서 blocking이 없을 때 한 번만 돕니다. 넓은 검사가 실패하면 blocking으로 수리하고, 수리 뒤 실패한 명령부터 다시 돌립니다. 예전처럼 `final_checks` 없이 만든 Brief는 동작이 같습니다. (#462)

### 버그 수정

- **통과한 병합 후 CI를 실패로 판정하던 것을 고쳤습니다** — 그래프 러너(claude 런타임)에서 세션이 result를 여러 번 내면 노드 출력에 결과가 겹쳐 쓰여, 통과한 병합 후 CI가 `"passed\npassed"`로 기록돼 실패로 멈췄습니다. 이제 노드 출력은 마지막 결과 하나만 씁니다. (#487)
- **개인 병합·배포 단계가 러너 밖 작업에서 빠지지 않게 했습니다** — `HM_DELIVERY_LEVEL_REPOS` 또는 `HM_DELIVERY_LEVEL`이 `merge`·`deploy`이면 기능·버그 어댑터가 러너를 필수로 안내하고, 러너를 쓸 수 없는 경우 설정 단계·출처·미적용 이유를 결과 첫 줄에 보고합니다. 위임 지침도 개인 설정을 우선하며 병합은 원격 CI 통과 뒤 러너만 하고, 무인 실행은 병합하지 않으며, 완료 전에 단계가 요구하는 사후 검증을 통과하도록 명시합니다. (#478)
- **한글 등 조합형 문자가 든 폴더의 저장소에서 편집 가드가 경로를 잘못 비교하던 문제를 고쳤습니다** — macOS가 폴더 이름을 NFD로 저장하면 git 경로와 도구 입력 경로의 정규화가 달라, 직접 편집 가드는 문서를 읽지 않은 편집을 통과시키고 멤버 편집 가드는 같은 저장소를 다른 저장소로 보고 확인·차단했습니다. 두 가드가 경로를 NFC로 맞춰 비교합니다(python3·perl이 없으면 기존 동작). 기존 저장소의 `.ai-harness/hooks/direct-edit-guard.sh`는 `/harness-init --sync`의 워크플로 계약 점검(`guard_no_nfc`)이 갱신을 안내합니다. (#479)

- **보드에서 맡긴 세션이 탭을 닫으면 결과와 함께 사라지던 것을 고쳤습니다** — 대화형 세션은 살아 있는 동안만 `claude agents` 목록에 있어, PR까지 내고 닫힌 세션은 보드에 없고 띄운 세션 아래 묶이지도 않았습니다. 띄운 기록이 있는 세션은 이제 48시간 동안 끝난 항목으로 묶음 안에 남고 PR 바로가기가 보입니다. (#465)
  요약: PR까지 내고 탭을 닫은 맡긴 세션이 보드에서 사라지지 않고, 48시간 동안 끝난 항목으로 PR 바로가기와 함께 남습니다.
- **`wait-delegation.sh`가 정체(stalled)를 잡지 못하던 것을 고쳤습니다** — 상태 표시줄의 경과 시간·비용이 1분마다 바뀌어 화면이 '그대로'인 시간이 쌓이지 않았습니다. 이제 입력창 위 내용만으로 변화를 봅니다. (#465)
  요약: 맡긴 세션이 멈춰 있으면 정체로 제대로 판정합니다.
- **Datadog 자동 수정 후보의 제목이 로그 앞머리 없이 나옵니다** — 로그 패턴을 메시지에 통째로 싣는 앱은 후보 제목이 `2026-11-20 14:50:56.899 ERROR trace_id:… span_id:… - Logger:44: …`처럼 나와 무슨 에러인지 알아보기 어려웠습니다. 이제 시각·레벨·추적 값 앞머리를 걷어 낸 본문(`Logger:44: …`)이 제목입니다. 스택이 없는 로그는 줄마다 다른 trace_id 때문에 같은 에러가 묶이지 않아 최소 건수를 넘지 못했는데, 이제 한 묶음으로 셉니다. 스택으로 묶는 에러의 시그니처는 그대로라 진행 중인 수정·검증에는 영향이 없습니다. (#460)
  요약: 자동 수정 후보 제목에서 시각·레벨·trace_id 같은 로그 앞머리가 빠져 무슨 에러인지 바로 읽힙니다. 스택 없는 로그도 같은 에러끼리 묶여 셉니다.
- **세션에서 직접 연 옛 sync PR도 자동 sync가 정리합니다** — 새 sync PR이 열릴 때 옛 sync PR을 닫는 정리는 자동 sync 실행 기록(`runs.jsonl`)에 남은 PR만 보아, 사람이 `/ai-harness:harness-init --sync`로 연 PR은 새 버전 sync PR이 병합된 뒤에도 열린 채 남았습니다. 이제 저장소의 열린 PR 중 브랜치 이름이 `harness-sync-<버전>`으로 끝나는 것도 같은 규칙(같은 저장소·열림·사람 활동 0, 새 PR보다 먼저 열림)으로 닫고, 사람이 리뷰 중인 그런 PR이 있으면 새 sync를 띄우지 않습니다(`sync_pr_in_review`). 수동 sync PR도 브랜치 이름을 `harness-sync-<버전>`으로 끝내야 정리 대상이 됩니다. (#474)
  요약: 손으로 연 옛 하네스 sync PR도 새 sync PR이 열리면 아무도 손대지 않았을 때 자동으로 닫힙니다.

### 업데이트 후 해야 할 일

- 프로젝트 워크플로 문서(`.ai-harness/workflows/implement-feature.md`·`fix-bug.md`)의 검증 명령 절을 "라운드마다 / 리뷰가 깨끗해진 뒤 한 번"으로 나눠 적으면 Brief가 그대로 옮깁니다. 나누지 않아도 동작은 예전과 같습니다. 러너 파일은 `/ai-harness:harness-init --sync`로 받습니다. (#462)

## v0.90.0 (2026-11-20)
### 동작 변경

- **보드 런처가 누를 때마다 새 브라우저 탭을 열지 않습니다** — macOS 런처가 보드를 자기 창 하나에 띄웁니다. Dock 아이콘을 다시 누르면 그 창을 앞으로 가져오고, 창을 닫거나 앱을 종료하면 보드 서버도 꺼집니다. 실행 로그·리포트 링크는 앱 안의 새 창으로, 외부 링크는 기본 브라우저로 열립니다. 복사·붙여넣기(⌘C·⌘V)와 종료(⌘Q)·닫기(⌘W) 단축키가 동작합니다. 창 앱은 설치 때 `swiftc`(Xcode Command Line Tools)로 만들며, 없거나 빌드에 실패하면 이유를 알리고 지금처럼 브라우저로 여는 앱을 설치합니다. (#455)
  요약: Dock의 Harness Board 앱이 브라우저 탭 대신 자기 창 하나에 보드를 띄우고, 다시 누르면 그 창을 앞으로 가져옵니다. 창을 닫으면 보드 서버도 꺼집니다.

### 업데이트 후 해야 할 일

- 런처를 이미 설치했다면 `board.sh launcher install`(또는 `/ai-harness:setup`의 보드 런처 항목)을 한 번 다시 실행해야 창 앱으로 바뀝니다. 설치된 앱은 저절로 바뀌지 않습니다. (#455)
  요약: 보드 런처를 이미 설치했다면 `/ai-harness:setup`의 보드 런처 항목을 한 번 다시 실행해 창 앱으로 바꾸세요.

## v0.89.0 (2026-11-20)
### 새 기능

- **보드에서 대화 없이 모니터링 설정을 만듭니다** — 하네스 설정의 "자동 수정" 탭에서 저장소의 **설정하기**(이미 있으면 **설정 바꾸기**)를 누르면 폼이 열립니다. Datadog·Sentry를 고르고 **최근 에러 불러오기**를 누르면 최근 24시간(비어 있으면 7일로 넓혀) 에러를 서비스·환경(Sentry는 프로젝트·환경)별 건수 표로 보여 주고, 지켜볼 줄을 체크해 고릅니다. Datadog은 여러 줄을 한 설정으로 묶고(환경이 같으면 서비스를 OR로, 섞이면 줄마다 서비스·환경 쌍으로), Sentry는 한 줄만 고릅니다. 저장할 설정을 미리 보여 주고, 저장하면 개인 로컬 설정(`~/.ai-harness/autofix/monitors/<project_id>.json`)에만 쓴 뒤 바로 접근을 확인합니다. 저장소 파일은 건드리지 않으며, 저장 값은 마지막 조회 결과에서 고른 줄로만 만들어집니다. 표 위 검색칸에 저장소 이름이 미리 들어가 있어 조직 전체 결과에서 그 저장소 줄만 먼저 보입니다. 에러 조회는 버튼을 눌렀을 때만 합니다. 예전처럼 세션과 대화하며 설정하려면 폼의 **대화로 설정하기**를 누릅니다. (#450)
  요약: 하네스 설정 → 자동 수정 탭에서 저장소의 "설정하기"를 누르고, 최근 에러 표에서 지켜볼 줄을 체크해 저장하면 모니터링 설정이 끝납니다. 대화로 설정할 필요가 없습니다.

### 버그 수정

- **`/autofix setup`의 Datadog 최근 에러 조회가 실제 API에서 400으로 실패하던 것을 고쳤습니다** — 서비스·환경별 집계 요청의 정렬에 `type`이 빠져 Datadog이 `input_validation_error`를 냈습니다. 서비스는 상위 200개까지 묶습니다(예전 50개). (#450)
  요약: `/autofix setup`에서 Datadog 최근 에러를 불러오지 못하던 문제가 고쳐졌습니다.

## v0.88.0 (2026-11-20)
### 새 기능

- **버전이 오르면 하네스 안내에 바뀐 점과 새 기능을 보여 줍니다** — 자동 업데이트로 버전이 올라도 무엇이 바뀌었는지는 `/harness-update`를 직접 실행할 때만 설명됐습니다. 이제 보드가 마지막으로 확인한 플러그인 버전을 기억하고(`~/.ai-harness/board/version-seen.json`), 버전이 오르면 하네스 안내 맨 위에 "vA → vB에서 바뀐 것"을 보입니다. 건너뛴 버전까지 플러그인과 함께 배포되는 `CHANGELOG.md`의 절을 합쳐 업데이트 후 해야 할 일 → 새 기능 → 동작 변경 → 버그 수정(접힘) 순으로 묶고, 항목은 굵은 제목 한 줄이며 펼치면 전문이 나옵니다. "업데이트 후 해야 할 일"은 사람 필요로 보이고, "확인했습니다"를 누르면 패널이 "최근 업데이트 보기" 한 줄로 접혀 다시 펼쳐 볼 수 있습니다. 확인 전에는 사이드바 하네스 안내에 해야 할 일 수(없으면 "새 소식")가, 확인한 버전 뒤에 생긴 기능 카드에는 "새 기능" 배지가 붙습니다(`scripts/board/guide.json`의 `since`, 누락은 테스트가 잡습니다). 세션 시작 안내도 버전이 오르면 그 버전에 대해 한 번 "vA에서 vB로 올랐습니다"와 해야 할 일 수, 보드에서 보는 곳을 알립니다(브라우저는 열지 않습니다). 업데이트 전 버전으로 떠 있던 보드는 `/ai-harness:board`로 다시 열 때 새 버전으로 바꿔 띄웁니다(상주 세션은 이어집니다). 확인 상태가 없으면(첫 설치, 이 버전 이전부터 쓰던 사람) 현재 버전으로 조용히 기록하므로 이 기능은 다음 업데이트부터 보입니다. 안내 화면이 작업 상태가 바뀔 때마다 통째로 다시 그려져 "복사함" 표시와 선택이 풀리던 것도, 보여 줄 데이터가 같으면 다시 그리지 않게 고쳤습니다. (#439)
  요약: 보드 하네스 안내 맨 위에 지난번 확인한 뒤 바뀐 것이 모여 보입니다. 다 읽었으면 "확인했습니다"를 누르세요. 세션을 시작할 때도 버전이 올랐다고 한 번 알려 줍니다.

## v0.87.0 (2026-11-20)
### 새 기능

- **보드에 "하네스 안내" 화면이 생겼습니다** — 하네스가 무엇인지, 처음이면 할 세 단계(셋업 → 프로젝트 하네스 만들기 → 기능 개발), 설치 → 작업 → 기록 → 자동 개선 → 동기화 → 효과 확인의 흐름(단계마다 "자동"·"켜면 자동"·"직접 실행" 구분)을 보여 주고, 각 단계에서 관련 기능 카드로 바로 갑니다. 그 아래 플러그인 스킬·프로젝트 워크플로·기본 스킬 카탈로그를 묶음별 카드로 보여 주며, 묶음 목차로 바로 가고, 사람이 부르지 않는 스택 규칙·에이전트는 "에이전트가 알아서 쓰는 것"에 접어 둡니다. 카드마다 한국어 이름·한 줄 요약·말로 부르는 예, 부르는 명령과 "명령 복사", 관련 보드 화면으로 가는 링크가 있습니다. 기능 목록은 저장소에서 읽어 새 스킬이 빠지지 않고, 화면 문구 파일(`scripts/board/guide.json`)과 어긋나면 테스트가 실패합니다. 보드를 처음 여는 사람은 이 화면으로 시작하고(이미 쓰던 사람은 마지막 화면 그대로), 주소에 `&view=guide`를 붙여도 열립니다. 플러그인을 처음 설치했을 때 한 번 뜨는 셋업 안내에도 이 화면을 알립니다. (#432)
  요약: 보드 사이드바의 "하네스 안내"에서 하네스가 하는 일과 기능 전체를 카드로 봅니다. 무엇을 불러야 할지 모를 때 여기서 고르고, 카드에 적힌 말이나 명령으로 부르면 됩니다.
- **하네스 안내 카드에서 바로 실행합니다** — 명령이 있는 카드에 "실행" 버튼이 생겨, 복사 → 터미널 → 붙여넣기 없이 보드가 Claude 세션을 띄웁니다. 누르면 "<카드 이름> 실행" 양식이 그 명령(뒤에 덧붙일 수 있음)과 카드 이름으로 채워져 열리고, 저장소는 경로를 치지 않고 검색되는 목록에서 고릅니다 — 후보는 Orca 저장소, Claude Code 사용 기록, 보드가 아는 저장소에서 모으고(하위 폴더·worktree·임시 폴더·홈은 거름), 최근 사용 순이며 하네스를 깐 저장소에는 "하네스" 표시가 붙습니다. 아무 저장소에서나 띄우지 않게 처음에는 고르지 않은 채로 열리고(후보가 하나면 그것, 저장소 없이도 되는 기능은 "저장소 없이(홈에서)"), 고르지 않고 띄우면 저장소를 고르라고 알립니다. 프로젝트 하네스 만들기는 하네스를 아직 깔지 않은 저장소를 먼저 보입니다. 기능마다 범위가 다릅니다: 셋업·플러그인 업데이트·사용량 리포트·기본 스킬은 저장소 칸 없이 홈에서, 워크플로·자동 개선·하네스 효과는 하네스를 깐 저장소만, 다이어그램·레퍼런스 모으기·랜딩 페이지·듣는 사람에 맞춰 설명은 "저장소 없이(홈에서)"도 고를 수 있고, 나머지는 저장소에서. 작업 현황의 "새 세션"도 같은 목록을 씁니다. 띄우면 "작업 현황 열기" 링크가 든 토스트가 닫을 때까지 남고 안내 화면에 머물며, 질문·권한 요청은 작업 현황에서 답합니다. 하네스를 깐 저장소가 없거나 기본 스킬을 아직 설치하지 않았으면 버튼이 흐려지고 이유와 해결할 카드 링크가 옆에 붙습니다. 새 세션 양식의 경로·이름 칸에서 Enter를 누르면 이제 양식이 닫히지 않고 세션을 띄웁니다. (#442)
  요약: 기능 카드의 "실행"을 누르고 저장소를 고르면 보드가 그 명령으로 Claude 세션을 띄웁니다. 명령을 복사해 터미널에 붙여 넣지 않아도 됩니다.
- **UX 라이팅 검사가 백엔드 서버 문구도 봅니다** — `throw new BusinessException(CODE, "…")`처럼 응답 메시지로 나가 화면에 뜨는 예외 문구, Java/Kotlin 텍스트 블록(`"""`), `ValidationMessages.properties` 같은 `.properties` 값(`\uXXXX`를 풀어 읽을 수 있는 문구로 보고)을 검사합니다. `POSITION_NOT_FOUND`처럼 공백 없는 코드는 지금처럼 문구로 보지 않습니다. 사용자에게 안 나가는 문구(로그·내부 예외·프롬프트·트래킹 label)나 바꾸면 안 되는 문구(약관·브랜드 카피)가 모인 경로는 규칙 문서의 `## 검사 제외 경로`에 저장소 루트 기준 패턴(`generated/**`)으로 적으면 뺍니다. (#443)
  요약: `/ux-writing-audit`가 화면 코드뿐 아니라 서버가 내려보내는 오류 문구(예외 메시지·`.properties`)도 검사합니다. 사용자에게 안 나가는 문구가 모인 폴더는 규칙 문서의 `## 검사 제외 경로`에 적어 빼세요.

### 동작 변경

- **금지어를 낱말 단위로 찾습니다** — 지금까지는 부분 문자열이라 `회원` 금지가 `비회원으로 계속하기`를 `비사용자로 계속하기`로, `CV` 금지가 `zxcvbnm`을 `zx이력서bnm`으로 고쳤습니다. 이제 한글 금지어는 앞에 한글이 붙지 않고 뒤에 조사·서술격 조사(`을`·`에게`·`들의`·`이에요` 등)만 올 때, 영문은 단어 경계에서만 잡고, 수정안도 같은 경계로 만듭니다. 같은 자리에서 시작하는 금지어가 겹치면(`스카웃 제안`과 `스카웃`) 가장 긴 것 하나만 적용해 `채용 제안 제안` 같은 수정안이 나오지 않습니다. 합성어(`회원가입`)는 더 이상 잡히지 않으니, 막아야 하면 그 낱말을 금지어로 따로 적습니다. (#319)
  요약: `회원` 같은 금지어가 `비회원`처럼 다른 낱말 안에 든 경우는 더 이상 잡지 않습니다. `회원가입` 같은 합성어까지 막으려면 그 낱말을 금지어로 따로 적으세요.
- **`/ux-writing-builder`가 문서를 쓴 뒤 검증 단계를 거칩니다** — 저장소 전체 문구를 새 규칙으로 검사해 금지어별 히트를 세고, 대부분 다른 뜻(`브라우저 캐시`, 기업명, 키보드 패턴)이면 용어집에서 빼 새 절 `## 사람이 보는 규칙`으로 옮깁니다(`/ux-writing-audit`가 맥락으로 판단). 표준어 칸은 명사 하나로(동사형이면 `신청하기해요` 같은 수정안이 나옴), 앞말에 따라 형태가 바뀌는 금지 표현 대안(`메일을 통해 → 메일으로`)은 쓰지 않고, 예시 표의 '전' 문구는 실제로 렌더되는 곳에서 골라 `실제 렌더 위치` 열에 적습니다. 질문에 문체 예외(사용자에게 안 나가는 문구·바꾸면 안 되는 문구)가 추가됐습니다. (#444)
  요약: `/ux-writing-builder`가 규칙 문서를 쓴 뒤 저장소 문구에 직접 돌려 보고, 엉뚱한 곳을 잡는 금지어는 사람이 판단하는 규칙으로 옮깁니다. 오탐이 많은 규칙 문서가 덜 생깁니다.

### 업데이트 후 해야 할 일

- 이미 UX 라이팅 규칙 문서가 있으면 `/ux-writing-builder`를 `merge`로 다시 돌려 새 절(`## 사람이 보는 규칙`·`## 검사 제외 경로`, 예시 표의 `실제 렌더 위치` 열)과 작성 후 검증을 받습니다. 낱말 경계로 바뀌어 합성어까지 막던 금지어는 해당 합성어를 따로 적어야 합니다. (#319 #444)
  요약: UX 라이팅 규칙 문서가 있는 저장소는 `/ux-writing-builder`를 `merge`로 한 번 다시 돌리세요.

## v0.86.0 (2026-11-19)
### 새 기능

- **병렬 세션의 무거운 명령을 메모리 기준 슬롯으로 줄 세웁니다(opt-in)** — 여러 에이전트 세션이 빌드·dev 서버·전체 테스트를 같은 순간에 돌리면 swap이 가득 차 전체가 느려졌습니다(실측: 빌드 하나 일시 4.1GB, jest 워커 12개 약 9GB, dev 서버 하나 약 3GB). `HM_HEAVY_SLOTS=<동시 상한>`을 켜면 Claude Code의 Bash 명령 중 무거운 명령(패키지 매니저 `build`·`dev`·`start`·`preview`·`test:ci`·`e2e`, `next`·`vite`·`playwright test`·`jest`, `gradle`·`mvn` 빌드·테스트, `docker compose up`)이 실행 전에 자리를 얻습니다. 남은 메모리가 30% 미만이면 상한의 절반, 15% 미만이면 1개만 씁니다. 자리가 없으면 hook이 기다렸다가 실행하고, `HM_HEAVY_WAIT`(기본 540초)를 넘기면 지금 자리를 쥔 명령 목록과 함께 거절합니다. 거절 문구는 같은 명령을 그대로 다시 실행하라(다시 기다린다), 감싸서 우회하지 말라, 세 번 연속 거절되면 사용자에게 알리라고 안내합니다 — 실측에서 Sonnet·Opus 모두 우회 없이 그대로 재시도해 자리가 나면 통과했고, 계속 막히면 세 번째 거절 뒤 멈추고 실행 중인 명령과 함께 보고했습니다. 포그라운드 명령은 끝나면(성공 PostToolUse·실패 PostToolUseFailure) 자리를 돌려주고, Esc로 끊겼거나 세션이 사라진 자리는 다음 명령이 회수합니다. 백그라운드로 띄운 서버는 0.85.0 감시자가 그 프로세스 그룹을 찾아 지켜보는 동안 자리를 쥐고, 감시자가 그룹을 놓치지 않게 자리는 `HM_HEAVY_BG_WAIT`(기본 60초)까지만 기다립니다. 한도를 이 세션이 띄운 서버만 쥐고 있으면 기다려도 풀리지 않으므로 바로 알립니다. 판정 패턴은 `HM_HEAVY_PATTERNS`로 바꿉니다. Codex는 hook마다 사용자 승인이 필요해 이번 범위에서 빠집니다. (#436)
  요약: 여러 세션이 동시에 빌드·테스트를 돌려 Mac이 느려진다면 `~/.ai-harness/config`에 `HM_HEAVY_SLOTS=2`처럼 동시 실행 상한을 적으세요. 무거운 명령은 자리가 날 때까지 기다렸다 실행됩니다.

### 동작 변경

- **화면 검증이 앱을 운영 빌드로 띄우고, 띄운 서버를 프로세스 그룹째 끈 뒤 남은 것이 없는지 확인하도록 지시합니다** — `ui_review`·design-polish 측정·버그 재현은 "앱을 띄운다"고만 해서, 에이전트가 매번 dev 서버를 명령 안의 `nohup … &`로 띄우고 포트로 찾아 껐습니다. 실측(Next.js 13.5)에서 dev 워커는 TERM을 받으면 포트만 닫고 살아남아, 부모를 잃은 채 하나에 약 3GB를 몇 시간씩 쥐었고 에이전트는 포트가 비었으니 "꺼짐"으로 보고했습니다. 같은 앱(한 프로젝트 실측)을 build → start로 띄우면 서버 전체가 733MB였고(dev 워커만 약 3GB), TERM 한 번에 트리 전체가 끝났습니다. 이제 ui-review 계약(`## 앱 서버 수명`)과 러너 프롬프트가 지시합니다: 서버는 도구의 백그라운드 실행으로 띄우고(명령 안 `&`·`nohup`·`setsid` 금지 — Claude Code에서는 0.85.0 감시자가 정리할 수 있게), 준비는 시간 제한 폴링으로 판정하며, 같은 작업 트리에 떠 있는 서버를 재사용하고, 끝나면 그룹 전체를 TERM → KILL로 끄고 남은 프로세스가 없는지 확인합니다. 한 번 렌더링해 판정하는 `ui_review`·측정은 여기에 더해 프로젝트의 운영 빌드 명령을 우선하고(dev 서버는 운영 실행이 문서화되지 않았거나 고치고 다시 보는 반복이 길 때만), 빌드 산출물은 git이 무시하는 경로에만 둡니다. 버그 재현은 dev 전용 동작일 수 있어 운영 빌드를 강요하지 않습니다. 러너가 이 규칙을 강제하지는 않습니다. (#435)
  요약: 화면 검증 때 에이전트가 dev 서버 대신 운영 빌드로 앱을 띄우고, 끝나면 남는 서버 없이 끕니다. 검증 뒤 메모리를 몇 GB씩 쥔 서버가 남는 일이 줄어듭니다.

### 업데이트 후 해야 할 일

- 기존 프로젝트는 `/harness-init --sync --apply`로 새 러너(`.ai-harness/workflows/workflow-driver.sh`)와 ui-review 계약을 받습니다. 운영 빌드 실행 방법(build·start 명령, 검증용 환경변수)을 `.ai-harness/docs/ui.md`에 적어 두면 검토가 그 명령을 씁니다. (#435)
  요약: 각 저장소에서 `/harness-init --sync --apply`를 실행하세요. 운영 빌드 실행 명령을 `.ai-harness/docs/ui.md`에 적어 두면 화면 검증이 그 명령을 씁니다.

## v0.85.0 (2026-11-19)
### 새 기능

- **에이전트 세션이 끝나면 백그라운드로 띄운 dev 서버도 정리됩니다** — Claude Code의 Bash 도구가 백그라운드(`run_in_background`)로 실행한 명령마다 감시자가 붙어, 세션이 강제로 끝나도(프로세스 kill 등) 그 명령의 프로세스 그룹(부모가 먼저 끝나 떨어져 나간 worker 포함)을 TERM 뒤 KILL로 끕니다. 명령은 바꾸지 않으므로 권한 확인·출력·종료 코드는 그대로이고, 포그라운드 명령에는 붙지 않습니다. 끄려면 `HM_BACKGROUND_WATCHDOG=0`. 명령 안에서 다시 `&`로 띄우고 바로 끝나는 형태(`npm run dev > log &`), 스스로 `setsid`로 새 세션을 만드는 프로세스, 포그라운드로 시작했다가 백그라운드로 넘어간 명령은 정리하지 못합니다. 세션이 끝난 뒤에도 살려야 하는 프로세스는 `setsid`로 띄우세요. (#423)
  요약: 에이전트가 백그라운드로 띄운 dev 서버가 세션이 끝난 뒤에도 남아 메모리를 잡던 일이 줄어듭니다. 따로 할 일은 없고, 끄려면 `HM_BACKGROUND_WATCHDOG=0`을 적습니다.
- **테스트 영역을 병렬 실행할 수 있습니다** — `bash tests/run.sh -j 2`처럼 `-j N`을 지정하면 선택된 영역을 최대 N개까지 동시에 실행합니다. 슬롯이 비는 즉시 다음 영역을 시작하고 느린 영역을 먼저 띄우며, 영역 출력은 블록째 묶어 보여 주고 실패 요약·종료 코드는 직렬과 같습니다. 중단(Ctrl-C·TERM)하면 돌던 영역도 함께 멈춥니다. 기본은 직렬 그대로이고, GitHub Actions 회귀 테스트는 `-j 2`로 실행합니다(로컬 실측 17분 31초 → 8분 2초). (#425)
  요약: ai-harness 저장소를 개발할 때 `bash tests/run.sh -j 2`로 테스트 영역을 동시에 돌려 전체 회귀 시간을 절반 가까이 줄입니다.

### 동작 변경

- **저장소 밖에서 연 세션의 하네스 저장소 코드 편집을 막지 않고 사용자에게 묻습니다** — 플러그인 편집 가드(`scripts/member-edit-guard.sh`)는 상위 폴더(workspace) 세션이나 그 서브에이전트가 하네스 저장소 코드를 고치려 하면 무조건 막아, 작은 수정도 새 세션을 열어 인계해야 했습니다. 이제 기본은 확인 창(`permissionDecision: ask`)입니다. 사용자가 허용한 편집만 진행되고, 확인 창에는 무엇을 허용하는지만 보이고, 인계 방법(그 저장소 세션으로 넘기기·`/cd`)과 Bash 우회 금지는 거부돼도 모델에게 전달되는 별도 안내로 갑니다. 모델 혼자서는 여전히 진행하지 못합니다 — 경고만 남기는 방식은 워크플로를 읽고 서브에이전트로 구현해 버린 사고가 있었습니다. bypass 모드에서도 확인 창이 뜨고, 답할 사람이 없는 `-p` 실행은 거부되어 안내가 모델에게 갑니다(실측). 확인 없이 막던 예전 동작은 `HM_MEMBER_GUARD=block`으로 고릅니다. 사용자가 허용한 편집은 차단이 아니므로, 거부한 확인은 `guard_block`이 아니라 `permission_deny`로 집계됩니다 — `/harness-impact`의 가드 차단 수는 `block` 모드에서만 예전과 같은 뜻입니다. (#420)
  요약: workspace(상위 폴더) 세션에서 하위 저장소 코드를 고치려 하면 막는 대신 허용할지 묻습니다. 작은 수정은 허용을 눌러 그 자리에서 고칩니다.

- **워크플로 러너가 반복되는 repair 실패를 일찍 멈추고 실패한 검사만 다시 실행합니다** — 연속된 두 repair 라운드에서 같은 검사가 같은 핵심 오류(실패 위치·메시지, 경로·시각·숫자는 정규화)로 실패하면 그래프 `limits.max_identical_repair_failures`(기본 2)에 따라 `user_decision`으로 넘기고 사유에 반복된 실패를 적습니다. 빌드 도구의 꼬리 요약줄은 비교하지 않아 실패한 테스트가 바뀌는 진전은 계속 고칩니다. 오류 위치가 변경 파일 밖의 의존 산출물(`node_modules`·가상환경·`site-packages`·`vendor`)뿐인 환경 오류는 repair 없이 바로 넘기며, 스택 프레임·보고서 경로는 근거로 쓰지 않습니다. repair에서는 직전 실패 검사만 먼저 실행하고 통과하면 전체 필수 검사를 확정 실행합니다. 같은 검사 명령은 한 라운드에서 한 번만 실행합니다.
  요약: 워크플로 러너가 같은 오류로 수리를 되풀이하면 두 번째에서 멈추고 사람에게 넘깁니다. 고칠 수 없는 환경 오류에 시간을 쓰는 일이 줄어듭니다.

## v0.84.0 (2026-11-19)
### 버그 수정

- **작업 폴더가 Claude Code 설정 디렉터리 안이면 러너가 시작 전에 알려 주고, 권한에 막힌 수정은 시도 횟수로 세지 않습니다** — Claude Code는 자기 설정 디렉터리(`~/.claude`, `CLAUDE_CONFIG_DIR`) 안 파일을 무인 세션이 고치거나 읽지 못하게 막습니다. 실측에서 저장소가 그 아래(`~/.claude/jobs/...`)였을 때 `/design-polish`의 claude 런타임 fix 세션이 Edit·캡처 Read를 모두 거부당해 러너가 `fix changed nothing`으로 멈췄고, 그때마다 수리 횟수(최대 3)가 하나씩 줄어 사람이 손으로 되돌려야 했습니다. 이제 `workflow-driver.sh`(feature·bug-fix·review·polish)는 claude 런타임에서 저장소나 실행 폴더가 그 안이면 `start`·`resume` 전에 이유와 우회 방법(바깥 worktree, `HM_FEATURE_RUNS_DIR`, `--runtime codex`)을 알리며 거부하고, fix·repair 세션이 권한에 막혀 아무것도 못 바꿨으면 막힌 호출을 보여 주고 시도 횟수를 되돌립니다(권한 때문에 바꾸지 못한 것은 모델의 실패가 아니라 환경 실패). `landing-run.sh init`은 Claude 세션의 무인 실행이면 거부하고, 대화형이면 매번 승인을 묻게 된다고 알립니다. codex 런타임은 이 경로를 막지 않아 그대로 둡니다. (#411)
  요약: 저장소가 `~/.claude` 아래에 있으면 러너가 시작 전에 무인 세션이 그 폴더를 고칠 수 없다고 알리고 멈춥니다. 저장소를 바깥 worktree로 옮기거나 `--runtime codex`로 실행하세요.

- **`/design-polish`가 깨진 레이아웃을 통과시키지 않습니다** — 실측에서 다듬은 뒤의 360폭 목록 화면에 위쪽 메뉴 줄 아래 큰 빈 띠(본문이 짧을 때 사이드바 줄이 늘어나는 #365 버그)가 그대로 남았는데 design-audit 96점·독립 검토 통과로 끝났습니다. 채점 기준은 토큰·부품·위계를 보고 빈 띠를 보지 않았고, 검토는 기준선과 비교해 "나빠진 것"만 찾아 기준선부터 있던 깨짐을 놓쳤습니다. 이제 측정 노드가 캡처마다 같은 페이지 상태에서 러너가 준 레이아웃 검사(`layout-probe/1`)를 브라우저로 실행해 결과를 측정 JSON에 넣습니다: 문서 가로 넘침, 본문(`main`) 앞 콘텐츠 없는 큰 띠, 넘침을 숨긴 상자가 글자 줄을 가로지름, 배경이 뷰포트·열 높이를 못 채움. 말줄임·줄 수 제한·접힌 영역·화면 낭독 전용 요소·가로 스크롤 탭·sticky 사이드바·바닥 고정 푸터·히어로 여백은 의도된 모양이라 잡지 않습니다(깨진·정상 고정 페이지로 검증). 러너는 대상 화면의 깨짐은 기준선에 있었어도, 형제 화면은 새로 생긴 깨짐만 통과를 막고, 검사 결과가 없는 측정은 측정으로 치지 않습니다. 진단은 기준선 깨짐을 주요 항목으로 올리고, 진단·검토 프롬프트는 캡처에서 빈 띠·넘침·잘림을 먼저 봅니다. 1280 상세 캡처에서 사이드바 배경이 900px에서 끊겨 보인 것은 버그가 아니라 전체 페이지 캡처의 특성입니다(sticky 사이드바는 스크롤하면 뷰포트를 계속 채움) — 검토가 이를 결함으로 읽지 않게 프롬프트에 적었습니다. (#409)
  요약: `/design-polish`가 가로 넘침·큰 빈 띠·잘린 글자 같은 깨진 레이아웃을 브라우저로 직접 재서, 점수가 높아도 깨진 화면은 통과시키지 않습니다.

- **편집 가드가 실제로 읽은 문서만 '읽음'으로 인정합니다** — `/harness-init`이 만드는 편집 가드(`.ai-harness/hooks/direct-edit-guard.sh`) 명세가 transcript에서 `"file_path":"…/code-conventions.md"`를 문자열로 찾아, Edit·Write로 그 문서를 **쓰기만 한** 세션도 읽은 것으로 통과했습니다. 이제 명세는 jq로 transcript 줄을 파싱해 짝 결과가 성공인 읽기만 인정합니다 — Read 도구 호출, 또는 그 문서를 대상으로 한 읽기 형태 셸 명령(`cat`·`head`·`sed -n`·`grep` 등, 리다이렉트·`tee`·`sed -i`·명령 연결이 있으면 제외. Codex 포함). Write·Edit·MultiEdit, 실패한 읽기는 읽음이 아닙니다. 바탕이 되는 예시 가드 `skills/harness-init/references/direct-edit-guard.sh`를 함께 두었고, `--sync`의 워크플로 계약 점검이 옛 방식 가드를 `guard_read_by_grep`으로 짚어 고치는 diff를 제안합니다. (#372)
  요약: 편집 가드가 규칙 문서를 실제로 읽은 세션만 소스 편집을 허용합니다. 문서를 쓰기만 한 세션이 통과하던 구멍을 막았습니다.

- **러너 `resume`이 멈춘 뒤 바뀐 저장소를 모른 채 이어 가지 않습니다** — `workflow-driver.sh resume`은 상태 파일만 보고 이어 갔습니다. 멈춘 뒤 다른 커밋이 생겼으면 쓰기 노드가 파일부터 고친 뒤에야 HEAD 이동을 알아챘고, 사람이 고친 미커밋 수정은 러너의 체크포인트 커밋·push에 섞였으며, `done`인 실행은 그 뒤 코드가 바뀌어도 이전의 "필수 검사 통과"를 그대로 돌려줬습니다. 이제 러너가 멈출 때와 스스로 HEAD를 옮길 때(체크포인트 커밋·publish) 기준점(HEAD + 작업 트리 지문)을 남기고, `resume`·`approve`·`revise`(예전 진입점 `implement-feature-driver.sh` 포함)는 에이전트를 부르기 전에 대조합니다. 다르면 아무것도 실행하지 않고 바뀐 커밋·파일과 남은 노드·검사를 보여 준 뒤 exit 20으로 멈춥니다. 바뀐 것을 이 실행에 넣으려면 `resume --accept-changes`를 씁니다. 리뷰를 지난 노드(publish·remote_ci·merge·post_merge_verify)와 끝난 실행(`done`·`user_decision`·polish `fix_list`)은 받아들인 변경이 검증·리뷰를 건너뛰므로 새 실행으로 검사합니다. 불변식 위반(exit 40)으로 멈춘 상태는 기준점이 되지 않고, Harness Board는 이렇게 멈춘 실행을 사람 판단 필요로 보입니다. 같은 기준점의 재개는 그대로입니다. 프로젝트의 러너 사본은 `/harness-init --sync`로 갱신됩니다. (#371)
  요약: 멈춘 실행을 `resume`할 때 그사이 저장소가 바뀌었으면 러너가 바뀐 커밋·파일을 보여 주고 멈춥니다. 그 변경까지 이어 가려면 `resume --accept-changes`를 씁니다.

### 개선

- **macOS 기본 bash에서 회귀 테스트가 중간에 끊기지 않게 검사합니다** — macOS `/bin/bash` 3.2는 명령 인자인 `"$(... "{a, b}" ...)"`처럼 큰따옴표 명령 치환 안의 큰따옴표 문자열에 든 쉼표 있는 중괄호를 펼칩니다. 보드 단언이 이 모양이라 node가 깨진 JS를 받아 로컬 스위트가 멈췄고(CI의 bash 5에서는 재현되지 않아 늦게 발견), 같은 모양이 보드 자동 수정 Origin 단언에도 남아 있었습니다(요청 본문이 둘로 쪼개져 전송). 남은 곳을 고치고, 따옴표 구조를 읽어 이 모양을 찾는 `tests/bash32-check.py`를 `tests/run.sh --lint`와 core 영역(전체 실행·CI)에 넣었습니다. 대입(`x="$(...)"`)·`[[ ]]`·작은따옴표·heredoc은 안전하므로 걸지 않습니다. (#410)
  요약: ai-harness 저장소를 개발할 때 macOS 기본 bash에서만 깨지는 테스트 문법을 `tests/run.sh --lint`가 미리 잡습니다.

### 업데이트 후 해야 할 일

- 기존 프로젝트는 `/harness-init --sync --apply`로 새 러너(`.ai-harness/workflows/workflow-driver.sh`)를 받습니다.
  요약: 각 저장소에서 `/harness-init --sync --apply`를 실행해 새 러너를 받으세요.
- **편집 가드를 켠 저장소는 가드를 갱신하세요** — 기존 `.ai-harness/hooks/direct-edit-guard.sh`는 자동으로 바뀌지 않습니다. 그 저장소에서 `/ai-harness:harness-init --sync`를 실행해 "보호 파일 후속 조치" 표의 `guard_read_by_grep` 행을 승인하거나, 플러그인의 `skills/harness-init/references/direct-edit-guard.sh`를 복사해 `SOURCE_RE`·`TEST_RE`만 저장소의 소스·테스트 경로로 바꿉니다. 편집 가드를 쓰지 않는 저장소는 할 일이 없습니다. (#372)
  요약: 편집 가드를 켠 저장소에서 `/ai-harness:harness-init --sync`를 실행하고 `guard_read_by_grep` 행을 승인하세요. 편집 가드를 쓰지 않으면 할 일이 없습니다.

## v0.83.0 (2026-11-18)
### 새 기능

- **기존 화면 품질 개선 워크플로 `/design-polish`** — "이 화면 전반적으로 다듬어줘"를 받을 곳이 없었습니다(`design-reviewer`는 비평만, `/design-screen`은 새 시안용, `implement-feature`는 화면이 그려지는지만 보고 승인 대상도 달랐습니다). 이제 같은 러너의 새 그래프(`workflow-driver.sh --workflow polish`)가 대상과 공용 부품을 함께 쓰는 형제 화면을 브라우저로 뷰포트·테마마다 캡처하고 `design-audit`으로 채점한 기준선 → 독립 비평의 근거 달린 고칠 목록 → 사람이 고른 항목만 수정(`revise --select`, 무인이면 주요 항목만) → 러너가 검사 실행 → 다시 측정 → 독립 검토로 갑니다. 통과는 러너가 측정 결과로 판정합니다(고른 항목 0건, audit 90 이상, 기준선보다 낮아진 축 없음, 형제 화면 회귀 없음, 검사 통과). 아니면 최대 3회 다시 고치고 사람에게 넘깁니다. 측정 뒤나 검토 뒤 바뀐 파일은 거부하고 검사·측정·검토를 다시 거칩니다. 측정 세션이 찾은 검사 명령은 승인 전에는 실행하지 않습니다. TDD는 강제하지 않습니다. 규칙 문서·기준 화면이 없는 저장소는 비평과 고칠 목록까지만 하고, 하네스가 없는 저장소는 플러그인 전역 `/design-polish`가 같은 일을 합니다. (#382)
  요약: "이 화면 전반적으로 다듬어줘"라고 하면 `/design-polish`가 화면을 캡처·채점해 고칠 목록을 내고, 고른 항목만 고친 뒤 다시 재서 나아졌는지 확인합니다.

### 버그 수정

- **좁은 화면에서 사이드바 줄 아래 빈 회색 띠가 사라집니다** — 폭 1024px 미만에서 사이드바가 본문 위 가로 줄로 접힐 때, 본문이 짧은 화면(레퍼런스 목록·폴더 없음 상세·빈 작업 현황)에서 사이드바 줄이 세로로 늘어나 빈 회색 띠가 생겼습니다. 공용 화면 뼈대(`.ds-app`)가 화면 높이를 채우면서 행을 정하지 않아, 남는 높이를 사이드바와 본문이 반씩 나눠 가졌기 때문입니다. 이제 남는 높이는 본문만 갖습니다. 보드와 디자인 기준 화면에 같이 적용되고, 넓은 화면의 세로 사이드바는 그대로입니다. (#365)
  요약: 폭 1024px 미만의 보드에서 본문이 짧을 때 사이드바 아래 생기던 빈 회색 띠가 사라집니다.

### 동작 변경

- **sync 보고가 켤 수 있는 화면 검토·디자인 채점을 알려 줍니다** — 디자인 규칙 문서·기준 화면·화면 파일은 하네스를 깐 뒤에 생기는 일이 많은데, sync는 manifest `stacks`에 없는 것을 아예 보지 않아 `ui-review`·`design-audit`를 켤 수 있다는 사실이 어디에도 남지 않았습니다. 이제 `harness-sync-state.sh plan`이 `stack_candidates`로 켜지지 않은 `ui`(서버 렌더링 템플릿·웹 프론트 의존성·서버 없이 여는 단일 HTML 화면)와 `design-system`(디자인 규칙 문서 + 기준 화면)을 근거 파일과 함께 내고, `/harness-init --sync` 보고와 자동 sync PR 본문 "사람 확인 필요" 표, 적용할 것이 없어 에이전트를 띄우지 않은 자동 sync 로그에 "켤 수 있는 stack"으로 남습니다. 자동으로 켜지는 않습니다 — 켜려면 `/harness-init --reconfigure`. UI 감지도 단일 HTML 화면(테스트·fixture·vendor·예시 제외)을 잡습니다. (#381)
  요약: `/harness-init --sync` 보고가 이 저장소에서 켤 수 있는 화면 검토(`ui`)·디자인 채점(`design-system`)을 근거 파일과 함께 알려 줍니다. 켜려면 `/harness-init --reconfigure`.

### 업데이트 후 해야 할 일

- 기존 프로젝트는 `/harness-init --sync --apply`로 `/design-polish` 진입점·그래프와 새 러너를 받습니다. 워크플로 본문 `.ai-harness/workflows/design-polish.md`와 AGENTS.md 표 한 줄은 sync가 제안합니다.
  요약: 각 저장소에서 `/harness-init --sync --apply`를 실행해 `/design-polish`를 받으세요.

## v0.82.0 (2026-11-18)
### 버그 수정

- **플러그인 설치 경로에 공백이 있어도 무인 harvest·sync·autofix가 스크립트를 실행합니다** — 무인 실행은 플러그인 설치 경로로 시작하는 명령만 허용했는데, 경로에 공백이 있으면(예: `~/Library/Application Support/...` 아래 Claude 설정 디렉토리) 에이전트가 명령을 따옴표로 감싸 허용 규칙과 맞지 않았고, 첫 스크립트 호출부터 "requires approval"로 거부돼 아무것도 못 하고 끝났습니다. 이제 실행마다 `~/.ai-harness/run/plugin`에 이번에 로드할 설치본을 가리키는 링크를 만들고, 허용 규칙과 에이전트의 스크립트 호출을 이 고정 경로 하나로 맞춥니다. 버전·프로필이 바뀌어도 규칙이 따라 바뀌지 않아도 됩니다. (#400)

## v0.81.0 (2026-11-17)
### 버그 수정

- **랜딩 미리보기·보드 서버가 며칠씩 남지 않습니다** — `/landing-page`가 시안을 볼 때마다 즉석 서버(`python3 -m http.server`)를 띄우고 끄지 않아, 실행이 끝나도 서버가 수십 개씩 쌓였습니다. 이제 미리보기는 `landing-run.sh serve`로만 띄우고(같은 폴더면 재사용), `landing-run.sh stop`이 그 실행의 서버를 모두 끕니다. 미리보기·보드 서버는 요청 없이 30분이 지나면 스스로 끝나고, 보드를 열어 둔 동안은 유지됩니다. (#396)
- **workspace가 인계한 멤버 세션이 끝나면 탭을 닫습니다** — 멤버 세션은 일이 끝나도 입력 대기로 남아 세션당 수백 MB를 쥐었고, 끝난 탭이 쌓여 메모리가 바닥났습니다. `wait-delegation.sh --close`가 완료 파일이 최종값이고 세션이 쉬고 있을 때만 그 탭을 닫고 결과(`closed=yes|no`)를 알립니다. CI 대기·사용자 결정·질문 중인 탭은 두고, 닫힌 대화는 `claude --resume`으로 다시 열 수 있습니다. 기존 workspace는 `/harness-init --sync`가 이 단계를 제안합니다. (#398)
- **보드 설정에서 고른 값이 바로 보입니다** — 하네스 설정에서 단계·승인·자동 개선을 고르면 저장은 1초 안에 끝나는데, 선택 표시는 설정 전체를 다시 읽은 뒤(저장소 20곳 기준 6~9초)에야 바뀌어 저장이 안 된 것처럼 보였습니다. 이제 누르는 즉시 선택이 바뀌고 저장에 실패하면 되돌립니다. 설정 화면 읽기도 저장소를 병렬로 읽고 기준 브랜치 추정을 10분 캐시해 수 초에서 1초 안으로 줄었습니다. (#385)

### 동작 변경

- **러너의 병합 조건이 저장소 호스트 규칙을 따릅니다** — 개인 자동화 단계가 `merge`·`deploy`일 때 러너는 하네스가 정한 조건(승인 1·CI·충돌 없음·draft 아님, `squash`)과 "필수 승인이 걸린 브랜치에만 병합" 규칙으로 판정했습니다. 이제 기준 브랜치 보호의 필수 승인 수·필수 체크를 그대로 조건으로 쓰고, 병합 방식도 저장소 설정(GitHub는 허용된 방식 중 squash → merge → rebase 순, Bitbucket은 기본 전략)을 따릅니다. 보호가 없는 저장소는 승인 없이 병합합니다. 호스트가 강제하지 않는 경우(관리자 우회, Bitbucket 비강제 merge check)에도 러너가 규칙을 직접 지키고, 보호 규칙이나 허용 방식을 읽지 못하면 지금처럼 사람에게 넘깁니다. 리뷰어의 변경 요청·충돌·draft는 계속 막습니다. `HM_MERGE_REQUIRE`·`HM_MERGE_MIN_APPROVALS`·`HM_MERGE_METHOD`는 더 이상 쓰지 않고, 값이 있으면 실행 결과에 안내합니다. (#384)

### 업데이트 후 해야 할 일

- 사람 리뷰 없이 병합되면 안 되는 저장소는 기준 브랜치에 필수 승인을 거는 보호 규칙을 거세요 — 보호가 없으면 개인 단계 `merge`·`deploy`의 러너가 승인 없이 병합합니다. `~/.ai-harness/config`에 남은 `HM_MERGE_*` 줄은 지워도 됩니다. (#384)

## v0.80.0 (2026-11-17)
### 버그 수정

- **보드: 실행 중인 백그라운드 세션에 답하면 복제본이 뜨던 문제** — 다른 터미널에서 도는 `claude --bg` 세션에 보드가 답하면 `claude --bg --resume <id> "<답>"`을 불러, 세션이 이미 돌고 있을 때 원래 세션이 아니라 같은 대화를 쓰는 복제본을 새로 띄웠습니다(매번 콜드 스타트이기도 했습니다). 이제 입력을 기다리는 실행 중 세션에는 `claude attach <id>`를 PTY로 붙여 원래 세션의 입력창에 넣고 바로 뗍니다 — 세션 프로세스는 그대로입니다. 권한 창에서 Enter는 허용을 고르므로, 붙기 전·붙여넣기 전·Enter 전에 세션 상태를 다시 보고 화면에 질문·권한 창이 보이면 멈추며, 붙여넣은 글이 입력창에 보일 때만 Enter를 보냅니다. 보낸 글이 대화 기록에 나타났을 때만 "입력함"이라고 합니다. 작업 중이거나(언제든 권한 창이 뜰 수 있음) 질문·권한 창에서 기다리는 백그라운드 세션에는 보드에서 보내지 않고 "터미널에서 `claude attach <id>`로 열어 답하세요"와 명령 복사 버튼을 보입니다(작업 중이던 세션은 예전에도 보낼 수 없었습니다). 멈춘 세션만 지금처럼 `--resume`으로 깨웁니다. (#380)

### 동작 변경

- **보드: 바쁜 Mac에서 상태 갱신 CPU를 줄이고, 다시 열면 지난 목록부터 보입니다** — 보드를 보는 동안 2초마다 상태 전체(`status.sh`, 한 번에 CPU 수 초)를 다시 모아, 부하가 높은 Mac에서는 갱신이 끝나자마자 다음 갱신이 돌았습니다. 이제 다음 갱신은 직전 갱신 시간의 두 배 뒤에 돌고(수집이 시간의 절반을 넘지 않음), 하네스 기록·세션 상태 파일의 크기·수정 시각이 그대로면 전체 수집을 건너뜁니다 — 일하는 세션의 대화 기록만 바뀌었으면 10초마다(`BOARD_TRANSCRIPT_REFRESH_SECONDS`), 아무것도 안 바뀌어도 30초마다(`BOARD_FULL_REFRESH_SECONDS`)는 모읍니다. 열어 둔 대화는 따로 읽어 늦지 않습니다. 실측(부하 평균 25–48인 Mac, 보드 1분 보기): CPU 18.9–66.6초 → 18.5–22.8초(중앙값 63.1 → 20.0초). 다시 모을 때도 그대로인 하네스 기록과 설정 폴더별 `claude agents` 목록은 지난 결과를 씁니다(`~/.ai-harness/board/status-cache/`·`agents-cache/`, 0600). 보드를 다시 띄우면 마지막 목록(`~/.ai-harness/board/snapshot.json`, 0600)이 바로 보이고 "N분 전 저장한 목록입니다. 지금 상태를 새로 모으는 중입니다"를 띄웠다가 새 수집이 끝나면 바뀝니다. (#380)

## v0.79.0 (2026-11-17)
### 개선

- **보드 런처 앱이 Dock에 남습니다 (macOS)** — v0.77.0 런처는 브라우저만 열고 바로 끝나서 보드가 떠 있어도 Dock에 보이지 않았고, Dock에서 끌 수도 없었으며, 아이콘도 없었습니다. 이제 런처는 AppleScript 앱이라 보드가 떠 있는 동안 Dock에 남습니다. Dock 아이콘을 다시 누르면 보드 화면을 다시 열고, Dock에서 종료하면 보드 서버도 끕니다. 보드가 자동 종료나 `board.sh stop`으로 꺼지면 앱도 따라 끝납니다. 앱 아이콘도 생겼습니다. (#363)

### 업데이트 후 해야 할 일

- v0.77.0에서 런처 앱을 설치했다면 `/ai-harness:setup` 자동화 옵션 8-3에서 다시 설치하거나 `board.sh launcher install`을 한 번 실행하세요. 기존 앱은 그대로 동작하지만 Dock에 남지 않습니다. (#363)

## v0.78.0 (2026-11-17)
### 새 기능

- **보드 상주 세션이 보드를 껐다 켜도, 재부팅 뒤에도 이어집니다** — 보드가 띄운 상주 세션은 보드 서버의 자식이라 `board.sh stop`·플러그인 업데이트 뒤 재기동·컴퓨터 재시작마다 모두 닫혔고, 카드에서 하나씩 다시 보내 깨워야 했습니다. 이제 상주 세션은 보드와 따로 사는 호스트 프로세스(`scripts/board/resident_host.py`)가 쥐고, 보드는 `~/.ai-harness/board/host/`(0700) 아래 유닉스 소켓(0600, 호스트 토큰·같은 사용자만)으로 붙습니다. 보드를 끄고 켜도 세션 프로세스가 그대로이고, 보드가 꺼진 동안 세션이 낸 권한 요청·질문은 호스트가 붙잡아 두었다가 다시 연 보드에 바로 보입니다(사람 대신 답하지 않음). 호스트는 상시 데몬이 아닙니다 — 쥔 세션도 보드 연결도 없으면 몇 분(`BOARD_HOST_IDLE`초, 기본 300) 뒤 스스로 끝나고, 로그인 항목(launchd)도 만들지 않습니다. 재부팅 등으로 호스트가 꺼졌으면 다음에 보드를 열 때 호스트를 다시 띄우고, 사람이 '세션 끝내기'로 끝내지 않은 48시간 안 세션을 같은 id로 `--resume`해 입력 대기로 둡니다(8개까지, 입력 전에는 모델을 부르지 않음). 그때 끊긴 작업·요청이 있었던 세션은 카드에 "끊긴 요청이 있었음 — 다시 보내 이어가기"를 보입니다. 이제 보드 자동 종료는 상주 세션 때문에 미뤄지지 않습니다. 호스트를 직접 끄려면 `board.sh host-stop`(대화 기록 유지, 다음 호스트가 같은 id로 이어 쥠). 플러그인을 업데이트하면 쥔 세션이 없는 옛 버전 호스트는 보드가 바로 새 버전으로 바꾸고, 세션을 쥔 옛 호스트는 화면에 "이전 버전 호스트가 상주 세션을 쥐고 있음"을 보이다가 세션이 끝나면 바꿉니다. (#364)

### 버그 수정

- **무인 sync·harvest·autofix가 플러그인 스크립트를 실행하지 못하던 문제** — 무인 worker가 허용한 스크립트 경로는 launchd가 고른 설치본(Codex 쪽일 수 있음)이었는데, claude는 `--plugin-dir`을 줘도 같은 이름의 설치본이 더 높은 버전이면 그쪽 스킬을 로드했습니다. 배치가 도는 중에 플러그인이 업데이트되면 `open-pr.sh --check`·`harness-sync-state.sh plan`이 "This command requires approval"로 거부돼 sync가 전부 `left_for_user`로 끝났습니다. 이제 claude worker는 `installed_plugins.json`에서 가장 높은 ai-harness 설치본을 골라 `--plugin-dir`·스크립트 허용 목록·읽기 디렉터리에 같은 경로로 씁니다(설치본을 못 찾으면 지금처럼 실행 중인 설치본). 이미 멈춘 저장소는 대화형으로 `/ai-harness:harness-init --sync --apply`를 실행하면 됩니다. (#366)

- **보드: 묶음 목록 안의 상주 세션을 눌러도 열리지 않던 문제** — 보드가 띄운 상주 세션이 '읽지 않은 결과' 같은 묶음으로 들어가면 버튼이 아니라 글자로만 그려져 대화를 열거나 이어 보낼 수 없었습니다(상주 세션의 동작이 보내기·끝내기뿐이라 '보기'가 있는 세션만 여는 검사에 걸림). 이제 묶음 안에서도 눌러 열립니다.

## v0.77.0 (2026-11-16)
### 새 기능

- **보드 런처 앱 — 눌러서 Harness Board 열기 (macOS)** — 보드를 열려면 Claude 세션에서 `/board`를 쳐야 했고, 주소의 토큰이 실행마다 바뀌어 북마크로도 열 수 없었습니다. 이제 `/ai-harness:setup` 자동화 옵션에서 고르면 `~/Applications/Harness Board.app`을 만들어 Finder·Launchpad·Spotlight에서 눌러 엽니다(`board.sh launcher install|remove|status`). 누르면 보드가 떠 있으면 그 화면을, 없으면 띄워서 브라우저로 엽니다. 앱은 열 때마다 가장 새 플러그인 설치본을 찾으므로 업데이트해도 다시 설치하지 않고, 열지 못하면 이유를 대화상자로 보입니다. 함께, 보드 서버는 보는 사람이 `BOARD_IDLE_EXIT`분(기본 30, `0`이면 끄지 않음) 동안 없으면 스스로 꺼집니다 — 붙잡은 권한 요청·열린 이벤트 연결·작업 중이거나 답을 기다리는 상주 세션이 있으면 끄지 않습니다. (#355)

## v0.76.0 (2026-11-16)
### 새 기능

- **보드 새 세션이 상주 세션으로 — 질문·권한 요청이 바로 뜨고 답이 바로 들어갑니다** — 보드에서 질문·권한 요청에 답하는 왕복이 8–12초 걸렸습니다(브라우저 5초 폴링 + 목록 재생성, 답할 때마다 `claude --bg --resume`이 새 프로세스로 콜드 스타트하고 세션 id도 바뀜). 이제 보드의 '새 세션'은 `claude -p --input-format stream-json --output-format stream-json --permission-prompt-tool stdio` 상주 프로세스로 띄워 보드 서버가 쥡니다. 이어서 보내는 글은 같은 프로세스의 stdin으로 바로 들어가고(세션 id 유지), 권한 요청과 AskUserQuestion은 세션이 보드에 직접 물어 화면에 바로 뜨며, 고른 답은 그 자리에서 세션에 돌아갑니다. 화면은 서버 이벤트(SSE, `GET /events`)로 바뀐 항목만 받고, 연결이 끊긴 동안만 1초 폴링으로 돌아갑니다. SSE만 연결돼 있어도 서버의 백그라운드 상태 갱신이 쉬지 않고, 갱신 결과에서 바뀐 항목(다른 터미널 세션 포함)을 같은 이벤트로 밀어 줍니다(훅으로 받은 다른 세션의 권한 요청도 바로 뜹니다). 숨은 탭은 이벤트 연결을 닫고 예전처럼 갱신을 돌리지 않는 폴링으로 돌아갑니다. 보드가 한꺼번에 쥐는 상주 세션은 8개까지입니다. 보드를 끄면 쥔 세션도 닫히지만 대화 기록은 남고, 카드에서 다시 보내면 같은 세션 id로 이어 쥡니다(`claude --resume <id>`로 터미널에서 이어도 됩니다). 보드는 사람이 누른 답만 돌려주고 스스로 허용·답하지 않습니다. 다른 터미널에서 도는 세션과 자동 수정·하네스 카드에서 여는 세션은 지금 경로 그대로입니다. Codex는 같은 구조(`codex exec --json`은 승인 요청을 넘기지 않음)가 없어 지금 경로를 유지합니다. (#349)

### 동작 변경

- **`/landing-page`: 최종 검토 뒤 고친 페이지는 끝난 것으로 보고하지 않습니다** — 무인 실행에서 마지막 review(입력 대기로 `done`)가 끝난 뒤 에이전트가 페이지 HTML·CSS를 더 고치고도 측정·검토를 다시 돌리지 않은 채 보고했습니다. `verify.md`가 "검토 뒤 사소한 수정은 첫 화면이 바뀔 때만 다시 검토"를 허용했고, `done`이 종단이라 러너가 볼 지점도 없었습니다. 이제 review가 후보를 `done`으로 보낼 때 그 페이지 폴더에서 화면을 바꾸는 파일(HTML·CSS·JS·데이터 JSON·이미지·폰트·미디어, 로그·메모·도구 캐시 제외)의 지문을 남기고, 보고 전에 부르는 새 명령 `landing-run.sh finish`가 지문이 달라졌으면 거부하고 후보를 `measure`로 되돌립니다(`changed_after_review`). 다시 측정·검토를 통과해야 끝납니다. 실행 전체도 `finish`를 거쳐야 보고 단계(`report`)로 넘어갑니다: 살아 있는 후보가 모두 종단에 있고 `done`인 후보가 모두 `finish`를 통과해야 하며, 그 전까지 `status`는 `run_finished: false`와 남은 일(`blocking`)을 보여 줍니다. `status`는 검토 뒤 바뀐 파일도 `changed_after_review`로 보여 줍니다. (#352)
- **`/landing-page` 무인 실행: 두 후보의 첫 시안이 모두 약하면 나은 쪽 하나만 다시 그립니다** — 무인 실행은 결국 후보 하나만 완성하는데, 두 후보 모두 첫 시안 검토(`draft_review`)에서 재초안이 나오면 둘 다 두 번째 시안을 만들고 하나는 곧 접혀 후보 하나 분량(약 5분, 몇 달러)이 버려졌습니다. 이제 재초안이 필요한 후보는 다른 후보의 첫 시안 검토가 끝날 때까지 `draft_hold`에서 기다립니다. 다른 후보가 통과했으면 `draft_choose`가 어차피 통과한 후보를 고르므로 다시 그리지 않고 접습니다. 아니면 러너가 시안 검토 점수(주요 문제 수 → 실패 항목 수 → `candidates.json` 순서)가 나은 하나만 다시 그리게 하고 나머지는 `folded`로 접습니다. 근거와 점수는 `redo-pick.json`(`via: "runner"`)에 남고, 혼자 남은 후보는 `draft_choose` 없이 build로 갑니다. 대화형 실행은 그대로입니다. (#352)
- **보드 상태 갱신 가속** — 다른 터미널 세션의 질문이 보드에 뜨기까지 평균 5초, 최악 9초쯤 걸렸습니다. 브라우저가 5초마다 물을 때마다 서버가 상태를 새로 모으느라 2–3초씩 기다렸기 때문입니다. 이제 보드가 열려 있는 동안 서버가 2초마다 뒤에서 상태를 모아 두고(`BOARD_REFRESH_SECONDS`로 조정, 1분 넘게 아무도 안 보면 쉼), 화면은 1초마다 그 캐시만 읽습니다(응답 대기 없음). 상태 수집도 빨라졌습니다: 설정 폴더별 `claude agents`를 동시에 부르고, 대화 기록 경로는 지난 결과를 다시 쓰며, 크기·수정 시각은 한 번에 읽습니다. 질문이 뜨기까지 평균 2초, 최악 5초쯤으로 줄었습니다. (#348)

### 버그 수정

- **보드 레퍼런스 화면이 디자인 규칙을 따릅니다** — 작업 폴더가 없는 실행을 빨간 실패 알림으로 보였고, 못 누르는 ★·섹션 선택이 그냥 커서로 흐리기만 했으며, 좁은 화면 중단점이 700px로 따로 놀았습니다. 이제 폴더 없음은 정보 알림과 '폴더 없음' 배지 하나로, 못 누르는 조작은 금지 커서와 함께 옆에 이유("제외해서 대표로 고를 수 없습니다")를 적고, 고른 카드는 다른 화면과 같은 선택 표시를 씁니다. 하네스 효과 리포트의 좁은 화면 중단점도 760px로 맞췄습니다. 같은 실수가 다시 들어오지 않게 `scripts/design-system.sh lint`가 중단점 폭·disabled 커서와 흐림·강조 면 글자색·빨강 알림 문구를 검사하고 `tests/run.sh`가 돌립니다. (#356)

## v0.75.0 (2026-11-15)
### 새 기능

- **원인 조사 워크플로 `/investigate`** — 버그·QA 이슈를 고치기 전에 원인만 조사하는 세션이 흔했는데, 담을 워크플로가 없어 뒤처진 로컬 코드를 현재로 오판하거나 재현 없이 추측으로 결론 내기 쉬웠고 하네스 활용도도 측정되지 않았습니다. 이제 `standard` 하네스에 `/investigate`가 생깁니다: 증상·재현 조건 → 원격 기준 코드(체크아웃이 `origin/<기준 브랜치>`보다 뒤처졌으면 `git show origin/<base>:<path>`로 읽기) → 관련 도메인 문서 → 재현 또는 로그·데이터 근거 → 가설·검증 결과·근거·수정 방향을 담은 원인 보고 순서입니다. 코드는 바꾸지 않고(그래프에 쓰기 노드 없음), Jira 댓글 같은 외부 쓰기는 초안 파일로만 남겨 사람이 올립니다. 수정이 필요하면 보고 파일을 `/fix-bug`에 넘기고, fix-bug는 그 보고로 triage·reproduce를 건너뛰고 brief부터 시작합니다(러너는 `workflow-driver.sh start --workflow bug-fix --investigation <보고>`). triage·reproduce 노드 정의는 fix-bug 그래프와 같습니다. `/metrics`는 investigate 세션도 하네스 워크플로 경유로 셉니다. 그래프 러너가 investigate 자체를 실행하는 것은 후속 작업입니다. (#338)

- **`/metrics` 저장소 정보 활용률** — 워크플로 경유율은 워크플로 파일 Read·워크플로 명령만 세서, 하네스 docs를 읽고 규칙대로 작업했지만 워크플로 파일을 열지 않은 세션이 미경유로 잡혔습니다. `## 비율`에 워크플로 대상 세션 중 `.ai-harness/docs/` 또는 `.ai-harness/workflows/` 문서를 읽은 세션 비율인 `저장소 정보 활용` 행과 프로젝트별 표의 `정보 활용` 열을 더합니다. 세션 시작 때 자동 로드되는 AGENTS.md·CLAUDE.md는 세지 않습니다. 서브에이전트가 읽은 문서는 부모 세션에 잡히지 않습니다(서브에이전트 대화가 같은 파일에 담긴 구형 Claude transcript는 예외). 기존 행·열은 그대로입니다. (#337)

### 업데이트 후 해야 할 일

- `standard` 하네스 프로젝트에서 `/harness-init --sync`를 실행해 `/investigate` 진입점(`.agents/skills/investigate/`·`.claude/commands/investigate.md`)과 `.ai-harness/workflows/investigate-graph.json`을 추가하세요(추가 항목이라 묻지 않고 들어갑니다). 같은 sync가 프로젝트 사실을 담는 `.ai-harness/workflows/investigate.md` 작성과 `AGENTS.md` 워크플로 표 행 추가를 제안합니다. fix-bug의 조사 보고 건너뛰기도 sync로 갱신된 `bug-fix-graph.json`부터 동작합니다. (#338)

## v0.74.1 (2026-11-14)
### 버그 수정

- **Orca 에서 대화로 친 "승인"을 러너가 찾지 못하던 문제** — Orca 프로필의 `$CLAUDE_CONFIG_DIR/projects`는 `~/.claude/projects`로 가는 심볼릭 링크인데, 러너가 링크 안으로 들어가지 않아 대화에서 친 "승인"(workspace 대화의 `승인 <멤버>` 포함)이 승인 대기를 풀지 못했습니다. 이제 링크 안의 대화도 읽습니다. 멤버 러너는 sync 로 반영됩니다. (#331)
- **인계 대기 헬퍼가 폴더 신뢰 확인 창을 입력 대기로 보지 못하던 문제** — 새 폴더에서 뜬 Claude 의 신뢰 확인 창(`Enter to confirm · Esc to cancel`, 번호 없는 선택지)이면 `wait-delegation.sh`가 15분 뒤 `stalled`로만 끝났습니다. 이제 바로 `awaiting_input`으로 알립니다. (#331)

## v0.74.0 (2026-11-14)
### 새 기능

- **레퍼런스 수집을 독립 스킬 `/design-references`로 분리** — 레퍼런스만 확인하려 해도 `/landing-page`를 처음부터 40분 돌려야 했고, 화면·디자인 시스템 작업도 레퍼런스가 필요했습니다. 이제 "AI 면접 서비스 경쟁사랑 레퍼런스 모아줘"처럼 따로 불러 검색(한 턴에 동시) → 일괄 캡처 → 봇 확인 화면 처리 → `references.json`·`searches.json` → 탭 5개 보드 서빙까지 합니다. `/landing-page`의 references 단계도 같은 절차·같은 스크립트(`scripts/design-refs.sh`)를 쓰고, 대표 고르기와 시작은 그대로 `/landing-page`에 남습니다. 보드를 만들 때마다 `~/.ai-harness/board/references/<run-id>.json`에 실행 기록(작업 폴더·주제·상태·만든 시각·references.json 경로)을 남깁니다. (#314)

- **Harness Board에서 레퍼런스 보드 보기·고르기** — 레퍼런스 보드는 실행마다 따로 서버를 띄워, 하네스 동작을 한 화면에서 보려고 둔 대시보드에는 보이지 않았습니다. 이제 사이드바 **레퍼런스**가 실행 기록 목록(주제·고르기 대기/고름·만든 시각·탭별 개수, 작업 폴더가 없어진 기록은 '폴더 없음')을 보이고, 하나를 열면 탭 5개를 대시보드 부품으로 다시 그립니다. 랜딩 실행이 `reference_pick`에서 기다리면 **지금 할 일**에 "레퍼런스 고르기 — <주제>" 카드가 뜨고, 열어서 ★ 대표·× 제외·추가 사이트·하고 싶은 말을 골라 시작하면 기존 보드 서버와 같은 `reference-pick.json`을 씁니다(검사·쓰기는 새 공용 명령 `scripts/landing-pick.mjs` 하나). 랜딩 실행이 없으면 보기 전용입니다. 이미지·영상은 등록된 실행의 작업 폴더 `refs/`·`captures/` 아래 파일만, 폴더 밖(`..`·심볼릭 링크)은 거부하고 내줍니다. 대시보드가 떠 있으면 `design-refs.sh board --serve`(랜딩 실행의 `board`도)가 따로 서버를 띄우지 않고 대시보드 주소를 안내하고, 없으면 지금처럼 자체 보드 서버를 씁니다. (#336)

### 동작 변경

- **레퍼런스 검사 강화** — 무인 실행이 봇 확인(`challenge`)·실패한 캡처를 다시 열지 않고 빼고, 같은 사이트를 여러 탭에 돌려 써서 실제 사이트 4곳으로 "다섯 종류 각 1개" 검사를 통과했습니다. 이제 경쟁사는 서로 다른 도메인 2곳 이상(무인 실행도), 한 도메인은 한 종류에만(자사 사이트도 톤 레퍼런스로만), `refs/<id>/capture.json`이 `challenge`·`failed`인 레퍼런스가 남아 있으면 거부합니다. 실제 브라우저로 다시 찍은 화면은 `design-refs.sh retake`로 바꿉니다. 러너 submit과 `design-refs.sh check`가 같은 검사를 씁니다. 종류별 개수는 랜딩 그래프의 `references_min`에서 `skills/design-references/references/refs-rules.json`으로 옮겼습니다. (#314)

### 버그 수정

- 자체 레퍼런스 보드의 아래 고르기 바가 화면의 약 40%를 덮어 본문을 가리던 문제 — 의견 칸은 "의견 적기"로 펼칠 때만 보이고 바는 한 줄로 남습니다. 랜딩 실행 없이 보는 보드(보기 전용)는 "이 레퍼런스로 시작"을 안내하지 않고 요약 복사 한 줄만 둡니다. (#336)

- 레퍼런스 캡처가 내용을 다 그린 페이지를 로그인용 reCAPTCHA 위젯이나 "captcha" 문구만 보고 봇 확인(`challenge`)으로 판정하던 문제 — 이런 표시는 본문이 거의 없는 페이지에서만 봇 확인으로 셉니다(Cloudflare 확인 화면·제목은 그대로). (#314)

## v0.73.0 (2026-11-14)
### 새 기능

- **workspace 인계 대기가 멤버의 승인·질문 정체를 알립니다** — 완료 파일만 기다리면 멤버 세션이 brief 승인 게이트나 질문에서 멈춰도 조율 세션이 몰랐습니다(사용자가 물은 뒤에야 터미널을 읽어 확인). 새 `scripts/wait-delegation.sh --done <완료 파일> --terminal <멤버 터미널 handle>`은 완료 파일이 생기거나, 멤버 화면이 입력을 기다리거나(`awaiting_input`), 화면이 오래 그대로거나(`stalled`), 터미널이 끝나거나, handle 을 못 읽으면 바로 끝나고 이유와 마지막 화면을 찍습니다. workspace AGENTS.md Preflight ③의 완료 파일 방식은 이 헬퍼로 기다리고, handle 은 전체 ID 를 쓰도록 안내합니다. 승인은 기본으로 workspace 대화에서 받습니다: 러너는 workspace 안 멤버 실행이면 Brief 를 조율 세션에 보내라고 안내하고, 사용자가 workspace 대화에 직접 친 `승인 <멤버 폴더 이름>`도 승인으로 인정합니다(이름 없는 "승인"·세션 간 메시지·다른 세션이 보낸 메시지는 인정하지 않습니다 — 조율 에이전트가 대신 승인할 수 없습니다). 승인 없이 끝까지 돌리려면 Harness Board 설정에서 멤버 저장소의 승인을 "자동 통과"로 고릅니다. 기존 workspace 는 `/harness-init` 재동기화, 멤버 러너는 sync 로 반영됩니다. (#331)


- **재작업 비율: 후속 PR 판정 파일로 보정값** — `scripts/rework.sh`는 머지 뒤 같은 이슈 키로 시작한 PR을 모두 재작업으로 세서, 합의로 늘어난 범위·기존 코드 결함을 뺀 보고 값과 갈렸습니다. 이제 결과의 원본·후속 PR에 제목(`title`, 머지 커밋 본문 첫 줄)이 붙고, `--judgments <파일>`(TSV `repo<TAB>원본PR<TAB>후속PR<TAB>verdict<TAB>메모`, verdict는 `defect`·`scope`·`preexisting`·`planned`)을 주면 결함 수정만 재작업으로 센 `judged_rework_prs`·`judged_ratio`와 판정 없는 후속 목록 `unjudged`를 함께 냅니다. 판정 없는 후속은 재작업으로 남고, 기존 `rework_ratio`는 그대로입니다. (#325)

- **`/metrics` 워크플로 대상 세션 경유율** — 기존 워크플로 경유율은 하네스 프로젝트의 활성 세션 전부가 분모라 조회·검증이나 빌드/CI 설정만 바꾼 세션도 미경유로 잡혔습니다. `## 비율`에 워크플로를 경유했거나 구현 페르소나(developer·*implementer·test-engineer)에 위임했거나 코드 파일을 고친 세션만 분모로 세는 `워크플로 대상 세션 경유` 행을 더합니다. `.ai-harness/`·`.claude/`(worktree 안 코드는 제외하지 않음)·scratchpad·memory 아래, `.md`, `.yml`·`.json`·`.gradle`·`.kts` 같은 빌드·설정 파일, `Dockerfile`·`Jenkinsfile` 편집은 코드 변경으로 보지 않습니다. 기존 행은 그대로 두고, 프로젝트별 표에 `대상 경유` 열이 생깁니다. (#323)

### 버그 수정

- 무인 실행 로그인 만료를 따로 분류·알림 — 자동 sync·harvest·autofix가 띄운 `claude -p`가 로그인 만료로 실패하면 `agent_error`로 기록돼 실패 횟수에 들어가 3번 만에 그 저장소를 포기했고, 같은 sweep의 남은 저장소도 모두 같은 이유로 실패했으며, 보드를 열기 전에는 알 수 없었다. 이제 인증 실패 결과 줄(`Failed to authenticate`·`claude auth login`·`setup-token`·401 등)을 `auth_expired`로 분류해 실패 횟수에 넣지 않고, 같은 sweep·같은 정기 회차의 남은 LLM 실행을 띄우지 않는다(다음 회차가 다시 한 건으로 확인). 보드는 같은 원인의 실패를 "로그인이 만료돼 무인 실행이 멈췄어요 — claude auth login 또는 claude setup-token" 카드 한 장으로 묶고, 세션 시작은 같은 실패에 한 번 안내한다. 다시 로그인한 뒤 실행이 정상으로 돌면 카드와 안내가 사라진다. 이전 버전에서 로그인 만료로 쌓인 실패 횟수는 로그로 판정해 한 번 빼므로 포기된 저장소·에러가 다시 시도된다(로그가 이미 정리돼 판정할 수 없는 실패는 그대로 센다) (#315)
- 로그인 만료 안내·보드 카드 후속 — 세션 시작 안내는 마지막으로 끝난 실행의 이유만 봐서, 로그인 만료 뒤 에이전트를 띄우지 못한 자동 수정 실패(exit 70)가 오면 보드 카드는 남는데 안내만 사라졌다. 이제 안내도 보드와 같은 기준(마지막으로 정상 완료된 실행 이후 로그인 만료가 있는가)으로 판정한다. 보드 묶음 카드는 자동 수정 실행의 로그인 만료도 포함해, 자동 수정만 쓰는 사용자도 카드를 받는다. `Failed to authenticate:` 접두어 없이 `OAuth session expired`만 남은 결과도 로그인 만료로 분류한다 (#326)

### 동작 변경

- **워크플로 진입점을 스크립트가 만들고 sync 자동 병합이 검증** — `/implement-feature`·`/fix-bug`·`/review` 진입점 6개(`.claude/commands/*.md`·`.agents/skills/*/SKILL.md`)를 에이전트가 손으로 써서 결과가 흔들렸고(템플릿 줄이 빠진 채 남기도 했다), 자동 병합은 이 파일이 든 sync PR을 모두 `render_file:` 사유로 사람에게 넘겼습니다. 이제 `scripts/render-managed-file.sh`가 템플릿에서 결정적으로 만들고 `/ai-harness:harness-init`(최초 생성·sync·무인 sync)은 `place-managed-file.sh`로 씁니다. 스크립트로 만든 진입점은 manifest에 `renderer` 표시가 남고, 자동 병합은 기준 브랜치에 이 표시가 있는 진입점이 스크립트 결과와 바이트 같을 때만 통과시킵니다. 예전에 손으로 렌더한 진입점(표시 없음)을 처음 바꾸는 sync는 저장소 맞춤 줄이 지워질 수 있어 사람이 diff를 본 뒤에만 적용·병합되고(`render_first:`), 사람이 고친 진입점은 지금처럼 덮어쓰지 않습니다. (#316)

- **workspace 인계 프롬프트가 멤버 워크플로 파일부터 읽게 합니다** — 인계에 워크플로 이름만 적으면, 범위·결정이 다 주어진 인계를 받은 멤버 세션이 Preflight의 워크플로 선택을 건너뛰고 워크플로 본문·그래프를 읽지 않았습니다. 이제 workspace Preflight ③은 인계 프롬프트의 첫 지시로 멤버 워크플로 파일(`.ai-harness/workflows/<name>.md`)을 Read 하고 그 그래프대로 진행하라고 쓰게 하고, 멤버에 러너가 있으면 러너 시작 명령도 적게 합니다. 멤버 편집 가드의 차단 메시지도 같은 내용을 안내합니다. 기존 workspace AGENTS.md에 반영하려면 `/ai-harness:harness-init` sync (#324)

### 업데이트 후 해야 할 일

- 업데이트 후 첫 sync는 예전에 손으로 렌더한 워크플로 진입점을 템플릿에서 다시 만들고 사람 확인으로 넘깁니다. 진입점에 넣어 둔 저장소별 줄(예: 특정 경로를 다른 스킬로 보내는 라우팅)은 diff에서 확인해 `.ai-harness/workflows/<워크플로>.md`로 옮기세요 — 진입점은 이후 sync마다 템플릿에서 다시 만들어집니다. (#316)

## v0.72.0 (2026-11-13)
### 새 기능

- **UX 라이팅: 규칙 만들기·작업 중 적용·검토** — 화면 문구를 제품 규칙에 맞게 쓰고 검사할 수단이 없었습니다. `/ux-writing-builder`는 기존 코드 문구를 실측해(`scripts/ux-writing-lint.py extract` — 종결 어미 분포·문구 위치) 질문 라운드로 `.ai-harness/docs/ux-writing.md`(말투·종결 어미·원칙·용어집·컴포넌트별 규칙·전/후 예시)를 만듭니다. `/ux-writing-audit`는 용어집 금지어·금지 표현·종결 어미를 스크립트로 결정적으로 잡고(표준어로 바꾼 수정안, 조사 보정), 맥락은 문서 규칙으로 판단해 `위치·원문·수정안·위반 규칙` 표와 점수를 냅니다. 문서가 없으면 채점하지 않습니다. 생성되는 `implement-feature`·`fix-bug` 진입점과 `/design-screen`은 문서가 있을 때 UI 문구를 쓰기 전에 읽고, PR 전에 diff를 감사합니다. 문서는 프로젝트 소유라 관리 생성물이 아닙니다(sync가 덮어쓰지 않음). 기존 생성물에 반영하려면 `/ai-harness:harness-init` sync. (#293)

### 동작 변경

- **승인 모드를 개인 설정으로 이동** — 워크플로 러너의 Brief 승인 게이트(human·auto)를 저장소 manifest의 `approval`이 정해서, 한 사람이 auto로 올리면 그 저장소를 쓰는 모두의 에이전트가 사람 승인 없이 PR까지 갔습니다. 이제 `~/.ai-harness/config`의 `HM_APPROVAL_REPOS`(`<project_id>=<human|auto>`, 저장소별) → `HM_APPROVAL`(전체) → 기본 `human` 순으로 정합니다. manifest의 `approval`은 더 읽지 않고, 값이 남아 있으면 러너가 개인 설정으로 옮기라는 안내를 남깁니다. 러너는 start 때 정한 승인 모드와 출처를 실행 상태·`brief.md`·`status`에 남깁니다. `/ai-harness:setup`에서 고를 수 있습니다. (#294)

- 보드 '세션 정리'를 세션 상태와 관계없이 언제나 쓸 수 있다 — 답 대기·권한 요청 대기·작업 중 세션도 확인창 문구와 무게만 달라지고(작업 중은 취소에 기본 포커스), 확인창을 연 뒤 상태가 더 무거워지면 새 경고로 다시 묻는다. 작업 중 세션은 worktree를 지우지 않고, 일괄 '끝난 일 정리'는 여전히 쉬는 세션만 대상이다 (#306)

### 버그 수정

- 보드 '세션 정리'가 느리던 문제 — 확인 대화상자의 worktree 판정은 최근 목록에서 바로 나오고, 확인하면 카드가 즉시 빠지며 세션 닫기·worktree 삭제는 뒤에서 한다(실패하면 카드가 돌아오고 이유를 알린다). 작업 중·답 대기 여부와 worktree 판정은 정리 직전에 다시 확인한다. 상태 수집은 바뀌지 않은 대화 기록을 다시 읽지 않는다(`~/.ai-harness/board/work-cache.json`, 대화 기록은 읽기만) (#305)
- 승인 모드 개인 설정 이전(#294)의 남은 곳 — `/ai-harness:autofix` 수동 수정이 manifest에 남은 `approval: "auto"`를 따라 사람 승인 없이 넘어갈 수 있던 것을 개인 설정(`HM_APPROVAL_REPOS` > `HM_APPROVAL` > `human`)으로 고쳤다. 보드 '하네스 설정'은 manifest가 아니라 개인 설정에서 계산한 승인 모드를 보이고, 기본 승인과 저장소별 승인을 고를 수 있다. 러너 `status`는 업그레이드 전에 시작된 실행의 출처를 `legacy`로 보이고, 잘못된 승인 값이 환경변수에서 왔으면 그렇게 말한다. `/ai-harness:setup`은 전체 `HM_APPROVAL=auto`가 모든 저장소에 적용된다고 경고하고 저장소별 `HM_APPROVAL_REPOS`를 권한다. `/ai-harness:harness-init`이 새로 만드는 workflow 본문도 개인 설정 기준으로 적는다 (#310)

### 업데이트 후 해야 할 일

- manifest `approval: "auto"`로 무인 실행을 쓰던 사람은 `/ai-harness:setup`에서 `HM_APPROVAL=auto`(또는 저장소별 `HM_APPROVAL_REPOS`)를 설정하세요. 설정하지 않으면 사람 승인을 기다립니다. manifest의 `approval` 키는 지워도 됩니다. (#294)

## v0.71.0 (2026-11-12)
### 새 기능

- 보드가 다른 Claude 설정 폴더(Orca 프로필 등, `BOARD_CLAUDE_CONFIG_DIRS`로 추가)에서 도는 세션도 모아 보이고, 입력·재개·정리 때 같은 설정 폴더를 쓴다 (#296)
- 자동 harvest·sync 로그에 도구 호출 진행 기록을 남겨 시간 제한으로 끊겨도 어디까지 갔는지 보인다(파일 내용·모델 문장은 남기지 않음) (#296)

### 동작 변경

- '끝난 일 정리'가 누르는 즉시 목록에서 빠지고 실패한 것만 되돌아오며, 남은 항목이 왜 남았는지 알린다 (#296)
- 변경 없이 끝난 자동 실행은 카드 대신 하네스 동작의 한 줄 요약으로만 보인다 (#296)

### 버그 수정

- 실패한 자동 실행이 '완료'로 보이던 문제 — 사람 확인으로 올리고 이유(시간 제한·사용량 한도 등)와 연속 횟수를 보인다. 빈 로그는 남기지 않는다 (#296)
- 정리하던 세션이 닫히는 동안 다시 나타나던 문제 (#296)
- 자동 수정 에러 제목에 로그 머리(시각·스레드·로거)가 남던 경로 정리 (#296)
- 보드 '대기 · 막힘'에 다음 무인 실행에서 돌지 않을 harvest 대기열(하네스가 없는 폴더·세션 수만 넘은 batch·이미 돈 batch)이 쌓이던 문제 — 대기 카드는 '자동 개선 대기 N곳' 한 줄로 접고, 숨긴 대기열은 이유별 수로만 보인다. batch는 지우지 않는다 (#299)
- 무인 동기화가 Bitbucket 저장소에서 '지난 동기화 PR 상태를 확인할 수 없어 멈춤'으로 매번 건너뛰던 문제 — PR 상태 조회가 `~/.claude/settings.json`의 `env`에 둔 Bitbucket 자격증명도 찾고, 끝내 없으면 `sync_pr_no_credentials`로 이유를 가른다. 같은 이유의 건너뜀은 보드에서 한 묶음으로 보인다 (#299)
- 보드에서 API 오류로 끊긴 세션은 '멈춤 · 다시 시작 필요', 프로세스가 없는 세션과 오래 기록이 없거나 중단된 워크플로 러너는 '중단됨'으로 보인다(러너 기준 `BOARD_RUNNER_STALE_MIN`, 기본 60분) (#299)
- 보드 '지금 할 일' 요약 수가 칸 제목과 같은 단위로 세어지고 작업 묶음 안 작업자 질문은 따로 보인다. 읽지 않은 결과 묶음 제목이 잘리지 않고, `<저장소> datadog:<해시>` 같은 제목은 사람 말로 바뀌며, 끝난 백그라운드 세션의 결과는 하루 뒤 '끝난 일'로 넘어간다 (#299)

## v0.70.0 (2026-11-12)
### 새 기능

- **보드에서 `/autofix` 보기** — `/autofix`의 준비 상태·에러별 진행·실행 이력을 보려면 터미널에서 `autofix-auto.sh status|runs`를 직접 쳐야 했고, 무인 실행이 `left_for_user`로 끝나도 아무 화면에 드러나지 않았습니다. 이제 `/ai-harness:board` 작업 현황의 "자동 수정" 탭(과 전체 탭)에 에러 시그니처마다 카드가 생깁니다. 카드는 단계(수정 중·PR 검토 대기·병합 뒤 배포 대기·재발 관찰·해결·재발·포기·건너뜀)와 PR·감지 건수, 에이전트가 남긴 원인 분석 요약(비밀값·홈 경로 가림)·로그 열기를 보이고, 넘김·포기·실패·PR 검토 대기는 사람 필요 열에 놓입니다. PR이 호스트에서 병합되면 진행 중, 닫히면 완료로 옮기고, 사람 필요 카드는 "세션으로 열기"로 그 저장소에서 원인 요약을 넘긴 세션을 띄웁니다. 탭 위에는 한 줄 상황(무인 실행 켜짐/꺼짐 · 오늘 실행 수/상한 · 누적 비용 · 최근 실행 결과)과 "설정" 버튼, 카드에 없는 최근 기록(건너뛴 이유·기록 오류)만 둡니다. 저장소마다 monitor 설정 출처(개인 로컬 파일·저장소 manifest·없음)·provider·query 요약·자격증명 유무(값은 싣지 않음)·무인 실행 대상 여부와 접근 확인·후보 조회·설정하기는 하네스 설정의 "자동 수정" 탭(저장소별 연결 → 개인 설정 순)에 있습니다. 접근 확인(`monitor-fetch.sh check`, 종료 코드를 "자격증명·설정 오류"·"설정 없음"처럼 말로)과 후보 조회는 모니터링 도구 API를 부르므로 버튼을 눌렀을 때만 돌고 결과를 남겨 둡니다. 설정이 없는 저장소는 "설정하기"로 그 저장소에서 `/ai-harness:autofix setup` 세션을 띄웁니다. 하네스 설정의 "자동 수정" 탭에서 무인 실행 켜기·대상 저장소 넣기/빼기·sweep 주기·하루 상한·에러당 PR 상한·실행당 예산을 바꾸며, 쓰기는 모두 `autofix-auto.sh configure`를 거치고 주기를 바꾸면 sweep 전용 정기 실행만 등록·해제하고(새 `schedule.sh install-autofix` — backfill은 그대로, 등록 즉시 sweep을 돌리지 않음) `status` 결과를 보여 줍니다. 보드는 수정 실행을 시작하거나 PR을 병합하지 않습니다. 새로 `monitor-fetch.sh describe`(요청 없이 준비 상태만, 자격증명 값 미출력)와 `autofix-auto.sh configure --remove-repo`·`schedule.sh install-autofix`가 생겼고, `status`가 감지 건수·마지막 관찰 등을 함께 냅니다. (#278)
- **`/autofix` 하루 상한·실행당 예산 '제한 없음'과 직접 입력** — 무인 실행 상한을 프리셋 값으로만 고를 수 있었고, 상한 없이 돌리는 방법이 없었습니다. 이제 `autofix-auto.sh configure --daily-max unlimited`(보드의 자동 harvest·sync와 같은 관례로 `1000`을 쓰고, 1000 이상이면 하루 실행 수를 세지 않음)와 `--budget-usd unlimited`(수정 실행에 `--max-budget-usd`를 넘기지 않음)를 받습니다. `0`은 그대로 하루 0회이고, 그 밖의 틀린 값은 거부해 아무것도 바꾸지 않습니다. 보드 "자동 수정" 탭에서는 sweep 주기(분)·하루 상한·실행당 예산을 프리셋 외에 직접 입력할 수 있고(검증은 `configure`와 같음), 하루 상한·예산에 "제한 없음"을 고르면 비용 경고를, 둘 다 제한 없음이면 "비용 상한이 없습니다" 경고를 강하게 보입니다. `/autofix setup`도 같은 값을 받고 제한 없음을 고르면 경고합니다. (#278)
- **보드·리포트용 디자인 시스템** — 보드와 하네스 효과 리포트가 화면마다 다른 색 변수와 부품을 써서, 다크 테마의 채운 버튼 대비 미달(최저 1.74:1)·키보드로 열 수 없는 카드·같은 경고 반복 같은 문제가 생겼습니다. 이제 `docs/design-system.md`(디자인 규칙 — 색 하나에 뜻 하나, 빨강은 실제 실패에만, 눌리는 것만 눌리게 보이기 등)와 `docs/design-system/`의 토큰(`tokens.css`: 색 라이트·다크, 간격, 글자, 반경, 그림자, 모션)·공용 부품(`components.css`: 버튼·카드·목록 줄·배지/칩·탭·서랍·토스트·빈/로딩/오류·묶음·설정 행)·기준 화면(`reference.html`, 서버 없이 브라우저에서 바로 여는 갤러리, 라이트/다크 전환)이 있습니다. 글꼴은 Pretendard입니다. 규칙 문서는 공개 디자인 명세 여섯 개에서 가져온 원칙과 출처를 적어 두었습니다. `scripts/design-system.sh contrast`가 규칙이 허용한 전경/배경 쌍의 대비를 라이트·다크로 계산해 WCAG AA(글자 4.5:1, 조작 요소 윤곽·포커스 3:1)에 못 미치면 실패하고, `sync`·`check`가 단일 HTML 화면에 넣은 토큰 사본을 원본과 맞춥니다. 화면 재구성과 부품 교체는 아직 하지 않았습니다. (#287)

### 동작 변경

- **보드를 디자인 시스템 부품과 '지금 할 일' 중심으로 다시 짬** — 보드가 디자인 토큰만 받고 부품·구조는 예전 그대로라, 후보 줄이 눌리지 않고 제목에 로그 원문·추적 ID·해시가 그대로 보이며, 한 에러가 '건너뜀'·'사람 판단 필요'·단계 '후보'를 한 카드에 동시에 말하고, 같은 사건이 작업 세션 카드와 자동 수정 카드로 갈라졌습니다. 사람 필요 카드 23장이 같은 무게로 쌓여 단순 결과 확인과 진짜 할 일이 구분되지 않았고, 키보드로 카드를 열 수 없었습니다. 이제 `/ai-harness:board`의 작업 현황은 맨 위 **지금 할 일**(권한 요청·답 대기·자동 수정 사람 판단·PR 검토, 카드마다 주 동작 하나) 아래 진행 중 → 대기·막힘(같은 원인 셋 이상은 한 줄 묶음 + 풀 방법) → 읽지 않은 결과(접힘) → 끝난 일(접힘)이고, 탭·사이드바·칸 제목이 같은 수를 셉니다. 카드 한 장에 상태 배지는 하나이고 시스템이 아는 실제 상태에서 정합니다. 급한 정도도 배지로 보입니다 — 에이전트를 멈춰 세운 권한 요청·답 대기는 채운 사람 필요 배지, 사람 판단은 윤곽 배지, PR 검토는 정보 배지이고 지금 할 일은 그 순서로 섭니다. 같은 줄 카드는 높이가 같고 동작은 카드 바닥에 있으며, 끝난 일은 칸 아래 전체 폭 한 줄로 접힙니다. 정기 실행처럼 저장소가 아닌 범위는 사이드바의 "저장소 밖"에 따로 있고, 1024px보다 좁은 창에서는 사이드바가 본문 위 가로 줄로 접힙니다. 질문 도구 없이 본문으로 "…진행할까요?"처럼 묻고 쉬는 세션도 '답 대기'로 지금 할 일에 올라옵니다(마지막 답의 마지막 문장만 보고, 사람이 답하면 내려갑니다). 카드에는 그 질문 문장이 그대로 보입니다. 사이드바는 할 일·진행 중이 있는 저장소만 위에 두고 나머지와 git 저장소가 아닌 작업 폴더는 "그 외 N개"로 접습니다. "세션으로 열기" 세션은 폴더 이름이 프로젝트 id와 달라도 시그니처로 자동 수정 카드에 합쳐지고 제목은 에러 요약("에러 이어 보기: …")으로 보입니다. 긴 첫 지시문 제목은 이슈 키 + 첫 문장으로, 카드 제목은 두 줄까지 보입니다. 진행 중·대기 칸이 길면 최근 5장만 카드로 두고 나머지는 접힙니다. **끝난 일 한꺼번에 정리**: 끝난 일 칸 머리의 "끝난 일 정리…"에서 범위(하루·일주일 넘은 것, 전체)를 고르면 무엇이 일어나는지 미리 보이고, 확인하면 목록에서 숨기고 쉬는 세션을 닫습니다. worktree 삭제는 체크박스를 켰을 때만, 변경·올리지 않은 커밋이 없는 것만 지우고 나머지는 이유와 함께 건너뜁니다. 작업 중·답 대기·권한 대기 세션은 대상이 아니고, 대화 기록은 지우지 않습니다. 하네스 동작·자동 수정의 끝난 항목은 숨기기만 하며 새 일이 생기면 다시 보입니다. 숨긴 항목은 "숨긴 항목 N개"에서 다시 보이게 할 수 있습니다(새 `POST /cleanup-bulk`, `GET /hidden`, `POST /hidden/restore`). 지금 할 일의 묶음에는 무엇을 하면 되는지 한 줄과 "펼쳐서 하나씩 보기"가 붙고, 끝난 일 요약은 사이드바와 같은 기준으로 `_global`·`global` 같은 전역 범위를 저장소 밖으로 셉니다. 별도 git worktree에서 도는 세션은 폴더 이름이 아니라 원래 저장소로 묶이고(worktree 이름은 카드 보조 정보로), 저장소로 걸러도 Orca 작업 묶음은 조율 세션과 작업자가 함께 보입니다. 작업자가 없는 묶음에는 "작업자 0명" 줄을 두지 않습니다. 워크플로 러너 카드도 상태 파일의 작업 경로로 같은 판정을 거쳐 원래 저장소에 묶이고(이미 지운 worktree는 `<저장소>/.claude/worktrees/<이름>`, `<작업 폴더>/worktrees/<이슈>/<저장소>` 같은 경로 모양으로 추정, 추정할 수 없으면 저장소 밖), worktree·이슈 폴더 이름은 카드 보조 정보로만 보입니다. 자동 수정 탭에는 **후보**가 생겨, 줄을 펼치면 왜 후보인지·처음/마지막 본 때·관련 세션·모니터링 링크·원문 제목이 보이고 "원문·스택 불러오기"(새 `POST /autofix/detail`, 기존 `monitor-fetch.sh detail` 재사용, 버튼으로만)로 스택을 봅니다. 에러 제목은 시각·로그 수준·추적 ID·해시·로거 위치를 걷어 낸 사람 말로 보이고 원문은 서랍에 있습니다. 보드가 띄운 "세션으로 열기" 세션은 그 에러 카드에 합쳐집니다. 모든 카드·줄은 키보드로 열리고, 서랍을 열면 포커스가 서랍 제목으로 갔다가 닫으면 돌아오며, 넓은 폭에서는 목록 열이 한 줄로 접히고 좁은 폭에서는 배경을 가린 채(뒤 화면 `inert`) 뜹니다. 첫 로드에는 뼈대가, 불러오기 실패에는 원인과 "다시 불러오기"가 보이고, 대화의 마크다운은 제목·목록·굵게·코드로 그려집니다. 하네스 효과는 한 줄 결론과 저장소별 요약 줄 아래 신호가 있는 저장소만 펼치고 데이터가 부족한 저장소는 접으며, 판정 낱말은 리포트와 같습니다(사라짐·줄어듦·재발·판단 보류). 하네스 설정은 탭마다 그 탭의 설명을 보이고, 기본값과 다른 값에만 "기본값과 다름"을 달며, 기본과 다르게 둔 저장소만 펼치고, 같은 경고는 위에 한 줄로, 자동 수정 대상은 칩으로, 연결은 문제 있는 저장소만 행으로 보입니다. 설명문에서 환경변수 이름이 빠졌습니다. 막힌 정기 실행의 제목도 내부 코드(`sync_pr_status_unknown` 등) 대신 사람 말로 나옵니다. API와 동작(대화·입력·답하기·권한·정리·설정 쓰기)은 그대로입니다. 디자인 검토용 가짜 데이터 미리보기 서버 `tests/fixtures/board-preview/serve.py`를 더했습니다. (#291)
- **보드 메인이 하나의 목록 화면으로** — 작업·하네스 동작이 사이드바의 따로 된 화면이고 상태 열 이름·순서도 달라서, 지금 내가 할 일을 보려면 화면을 오가야 했습니다. 이제 사이드바는 작업 현황·하네스 효과·하네스 설정 셋이고, 작업 현황은 탭 `전체 | 작업 | 하네스 동작 | 자동 수정`(탭마다 사람 필요 수 배지)과 공통 상태 열(사람 필요 → 진행 중 → 대기·막힘 → 완료·쉬는 중, 마지막 열은 접힘)로 보입니다. 전체 탭에서는 카드마다 출처 칩이 붙습니다. 대화 보기·입력·답하기·정리·PR 상태 반영 같은 카드 동작은 그대로이고, 예전에 고른 화면(작업·하네스 동작)은 같은 이름의 탭으로 열립니다. (#278)
- **보드·리포트 색이 디자인 토큰을 따름** — 보드와 하네스 효과 리포트의 바탕·글자·경계·상태 색이 새 디자인 토큰 값으로 바뀌었습니다(기능은 그대로). 다크 테마에서 채운 버튼·말풍선·개수 배지의 글자가 흰색 고정이 아니라 대비가 맞는 어두운 글자로 보이고, 리포트의 보조 글자가 AA 대비를 채웁니다. 보드 카드의 옅은 그림자는 없어졌고, 보드의 "막힘" 색은 "대기"와 같은 색이 됩니다. 리포트 차트의 계열색은 그대로입니다. 글꼴은 Pretendard로 바뀝니다 — 이 PC에 설치돼 있으면 설치본을 쓰고, 없으면 버전을 고정한 글꼴 파일 하나를 jsDelivr에서 받습니다(보드·리포트가 밖으로 보내는 요청은 이것 하나이고 화면의 데이터는 실리지 않습니다). 오프라인이면 시스템 글꼴로 보이고 기능은 같습니다. (#287)

### 버그 수정

- **보드 권한 훅이 러너·자동 실행 세션을 멈춰 세움** — 보드 권한 훅을 연결하고 보드를 보고 있으면, 워크플로 러너나 자동 harvest·autofix가 띄운 `claude -p` 세션의 권한 요청까지 보드로 넘어가 누군가 누를 때까지 최대 약 58분 붙잡혔습니다. 그 세션에는 답할 사람이 없어 러너가 `session failed (exit 143)`로 끝났습니다. 이제 훅은 headless 세션(`CLAUDE_CODE_ENTRYPOINT=sdk-cli`, 러너가 넘기는 `AI_HARNESS_HEADLESS=1`, 둘 다 없으면 세션이 `-p`로 떴는지)의 요청을 보드로 넘기지 않고, 보드 서버도 그런 요청은 붙잡지 않습니다 — 평소처럼 바로 거부되어 세션이 이어 갑니다. 대화형·백그라운드(`claude --bg`) 세션의 요청은 그대로 보드에서 답할 수 있습니다. (#289)
- **`/autofix` 상태 기록 실패·유실이 화면과 재시도에서 사라짐** — 시그니처 상태 기록이 실패해도 조용히 넘어가고, 상태 파일이 없어지면 실행 기록(`runs.jsonl`)에만 남은 `left_for_user`가 어디에도 보이지 않았으며 다음 sweep이 같은 에러를 새 에러로 다시 고칠 수 있었습니다. 이제 시작 상태를 남기지 못하면 실행하지 않고(`state_error`), 결과 상태를 못 남긴 실행과 상태 파일을 잃은 프로젝트는 다음 검증이 실행 기록의 마지막 결과로 되살립니다(`recovered`). 되살리기 전에도 `status`와 보드는 그 시그니처를 보여 줍니다. 무인 실행이 남긴 원인 분석 요약(비밀값 가림)도 상태에 함께 남깁니다. 복구는 쓰기 직전에 현재 상태를 다시 확인해, 그사이 실행이 스스로 결과를 남겼으면 시도·실패 수를 두 번 바꾸지 않습니다. (#278)
- **보드가 띄운 시점의 개인 설정을 계속 보여 줌** — `board.sh`가 `~/.ai-harness/config` 값을 환경변수로 물려준 채 서버를 띄워, config에서 키를 지워도(예: 무인 실행 끄기, 개인 자동화 단계 지우기) 보드와 보드가 띄운 세션이 예전 값을 계속 보았습니다. 이제 config에서 온 키는 빼고 서버를 띄우고, 보드는 config를 직접 읽습니다. (#278)
- **`schedule.sh`가 60·24를 나누지 않는 autofix 주기에 틀린 cron 줄을 안내함** — macOS가 아닐 때 90분 주기에 `0 */1 * * *`(1시간마다)처럼 다른 간격을 안내했습니다. 이제 cron 한 줄로 정확히 쓸 수 있을 때만 줄을 주고, 아니면 나누어떨어지는 주기나 systemd 타이머(`OnUnitActiveSec`)를 안내합니다. 무인 실행 설정(`configure`)의 정수 값에도 자릿수 상한을 둬 너무 큰 값이 음수로 넘쳐 모든 실행이 막히지 않게 했습니다. (#278)

### 업데이트 후 해야 할 일

- 보드 권한 훅을 연결해 둔 경우, 떠 있는 보드를 한 번 껐다 켜세요(`/ai-harness:board stop` 뒤 다시 열기). 열 때 `~/.ai-harness/board/bin/permission-hook.py` 사본이 새 훅으로 바뀌고 서버도 새 코드로 뜹니다. 하네스를 쓰는 저장소는 `/harness-init --sync`로 새 `workflow-driver.sh`를 받으면 러너가 `AI_HARNESS_HEADLESS=1`을 함께 넘깁니다. (#289)

## v0.69.0 (2026-11-10)
### 동작 변경

- **`/landing-page` 레퍼런스 캡처를 러너 한 번으로** — 레퍼런스 보드까지 6~9분이 걸렸는데 대부분이 검색 대기·페이지 로딩·사이트별 캡처·녹화였고, 에이전트가 사이트마다 캡처 스크립트를 따로 짰습니다. 이제 러너의 `capture-refs --work DIR --file refs-to-capture.json`이 레퍼런스 전부를 동시 4개로 캡처해 `refs/<id>/w1440-00.png`·`w390-00.png`와 `refs/<id>/capture.json`(`ok`·`challenge`·`failed`, 제목)을 남깁니다. Cloudflare 같은 봇 확인 화면은 `challenge`로 표시돼 실제 브라우저 탭으로 다시 엽니다. `record: true`인 레퍼런스는 스크롤과 포인터 움직임을 약 9초 녹화해 `refs/<id>/rec.webm`에 남기고, `--background`면 녹화를 분리 실행해 끝나면 `refs/record.done`을 씁니다. 검색은 한 턴에 동시에 보내고, 녹화가 도는 동안 take-line과 톤 태그를 써서 대화형 보드까지 5분을 목표로 합니다. 판단을 나누면 톤 일관성·탭 간 중복 판단이 흐트러지고 비용이 늘어 서브에이전트 병렬은 쓰지 않고, 기계 작업만 도구 안에서 병렬로 돕니다.
- **`/landing-page` 무인 실행은 후보 하나만 완성** — 무인 실행에서 후보 수를 정하지 않아 후보 두 개를 모두 완성했고(27분, $12.8), 그중 하나는 첫 화면 검토에 두 번 걸린(`draft_kept`) 흔한 히어로 공식인데도 끝까지 만들어졌습니다. 이제 무인 모드에서는 모든 후보의 `draft_review`가 끝날 때까지 `draft_choose`에서 기다렸다가, 에이전트가 `draft_pass` 후보(없으면 `draft_kept` 후보) 하나를 이유와 함께 골라 `draft-pick.json`(`via: "agent"`, `reason`)에 남기고, 나머지는 `folded`로 접혀 `status`와 보고서에 이유가 남습니다. 통과한 후보가 있는데 `draft_kept` 후보를 고르면 거부하고, 무인 실행에서 두 번째 후보의 `build` 진입도 거부합니다. 후보가 하나뿐이면 고르지 않고 바로 `build`로 갑니다. 대화형은 지금처럼 사용자가 `draft_pick`에서 고릅니다.
- **`/landing-page` 레퍼런스 보드는 탭마다 대표 하나** — 모든 레퍼런스를 쓰는 것이 기본이고 ×로 빼는 방식이라 16개를 다 훑어야 판단할 수 있었고, 다 참고하니 어느 레퍼런스가 페이지를 이끄는지 흐려져 후보들이 섞였습니다. 이제 레이아웃·인터랙션(시그니처 장면)은 ★ 대표 하나, 구성요소는 섹션 칸마다 대표 하나(또는 비움)를 고르고, 톤앤매너는 이대로/바꿀 점만, 경쟁사는 고르지 않습니다. 칸은 에이전트가 섹션 계획에서 `component-slots.json`으로 정하고(요청에 나온 섹션은 반드시 칸이 됨), `references.json`의 `recommended`로 추천을 미리 ★로 찍어 두어 그대로 시작해도 됩니다. 사용자는 ★를 옮기거나 칸을 비우거나 「+ 섹션 추가」로 칸을 더할 수 있고, ★가 아닌 레퍼런스는 참고로 남으며 × 제외한 것은 대표가 될 수 없습니다. 고른 대표는 `reference-pick.json`의 `primary`에 남고(무인은 에이전트가 같은 형태로 `via: "agent"`), 러너가 id·종류·제외 여부를 검사합니다. 방향 후보는 `primary_refs`로 이끄는 레퍼런스를 밝히고, 적어도 한 후보는 고른 대표를 그대로 써야 합니다.

## v0.68.0 (2026-11-09)
### 동작 변경

- **`/landing-page`를 그래프 러너로** — 스킬이 약 14,000단어 문서를 읽고 스스로 따르는 절차라, 규칙이 있어도 건너뛰면 아무도 몰랐습니다(레퍼런스가 반영되지 않은 페이지가 검토 3회 "주요 0건"으로 통과, 스크롤 장면 첫 실행 끊김을 아무도 재지 않음). 이제 단계가 그래프(`landing-page-graph.json`)이고 `scripts/landing-run.sh`가 전이를 정합니다. 노드 산출물이 없거나 그래프에 없는 전이면 거부하고, 측정 결과는 측정 스크립트(`scripts/landing-measure.mjs`)가 직접 재서 정하며(넘침·오류·가짜 링크·보이는 자리표시자·첫 화면 주 버튼·JS 끔/감소 모션 내용·단색 배경 대비·`data-moment` 장면의 첫 실행 프레임), 검토는 `design-reviewer`가 필수 항목마다 pass/fail/unverified를 적은 JSON으로 내고 항목이 빠지면 무효입니다. 판정과 검토 3회 한도는 러너가 계산합니다. 검토 항목에 흐름(`flow`)과 직접 해 보기 사용성(`try_it_usability`)을 더했습니다. 페이지에는 `data-primary-action`·`data-moment` 표시가 필요합니다. 무인 시험 한 번(후보 1개)이 94분 걸렸고 그중 실제 작성은 4분, 나머지는 즉석 측정 스크립트 74회와 검토 3회였습니다. 이제 각 후보는 `draft`(첫 화면 완성) → `preview`(서빙·캡처해 사용자에게 바로 보여 줌) → `build` → 측정·검토 순서이고, 첫 시안 10분·완료 30분 예산을 `status`가 보고합니다. 검토자는 측정 JSON과 캡처를 받아 다시 재지 않습니다. 검토에 만든 솜씨(`craft`) 항목을 더했고, 기본 도형으로 쌓은 사실적 3D는 내지 않습니다(승인된 모델·Spline 장면이 없으면 다른 상호작용으로). 미리보기를 통과하면 러너가 시안 주소를 브라우저로 열고 데스크톱 알림을 띄워 무인 실행에서도 사람에게 닿게 하고(`LANDING_PREVIEW_CMD`로 교체 가능), 노드에 들어오기 전에 만든 산출물은 거부해 미리 만들어 두고 한꺼번에 통과시키는 것을 막습니다. 다음 무인 시험은 114분이 걸렸는데, 58분은 `cd` 뒤 상대 경로 `rm`이 권한 승인을 기다린 시간이었고 검토 3회가 약 31분이었습니다. 이제 승인을 기다리는 명령을 쓰지 않고(삭제는 `WORK` 안 절대 경로로, 스크립트 무인 실행은 `--permission-mode dontAsk`), 러너의 `capture` 명령이 스크롤 투어·감속·JS 끔 첫 화면·밀착 인화지를 1440·390에서 찍어(측정 통과 뒤 자동) 만드는 쪽과 검토자가 각자 브라우저 스크립트를 쓰지 않습니다. 검토자가 첫 화면 공식(라벨·가운데 두 줄 제목·버튼 아래 3D)을 비주요로 적어 통과시킨 일도 있어, 템플릿 생김새·솜씨·레퍼런스 충실도 등은 `first_viewport`를 적게 하고 첫 화면 실패면 러너가 주요로 셉니다. 방향 후보마다 첫 화면 구성(`first_viewport`)을 한 줄로 적어야 하고, 흔한 히어로 공식 대신 시그니처 장면을 첫 화면의 주제로 둡니다. 2회차부터 검토는 차이 검토로, 바뀌지 않은 영역에서 지난번 통과한 항목은 `carried`로 옮길 수 있습니다(첫 화면 항목은 제외, 러너가 이전 회차 통과 여부를 확인). 측정에 `text_covered`를 더해, 스크롤 중 캔버스·SVG·이미지 층이 글자 위나 뒤에서 어지럽게 지나가면(글자를 숨기고 그 밑 밝기 편차로 판정) 실패합니다 — 입자 장면이 폰에서 제목과 본문을 덮는 것을 검토가 놓친 일이 있었습니다. 같은 지시로 돌려도 첫 화면 방향의 품질이 실행마다 크게 달라, 약한 방향을 40분 다듬는 일이 있었습니다. 이제 미리보기 직후 새 검토자가 첫 화면만 3분 안에 보고(`draft_review`: 한눈 이해·경쟁사 대체·템플릿·솜씨·레퍼런스·구성 복제), 주요 문제가 있으면 시안을 한 번 다시 그립니다. 고정 머리말 아래로 지나가는 글자가 비쳐 보이면(`bar_backdrop`, 글자를 보이고 숨긴 두 캡처의 차이) 실패합니다. 얼굴이 지워진 인물처럼 제품과 분위기가 어긋나는 그림도 `craft` 문제로 봅니다. 검토자가 조작 확인 스크립트를 `mktemp` 폴더에 쓰다 무인 실행에서 거부되어 조작 항목 4개가 `unverified`로 끝난 일이 있어, 러너의 `operate` 명령이 작업 폴더 `operate/`의 스크립트를 러너가 띄운 브라우저에서 돌립니다(작업 폴더 밖 스크립트는 거부). 세션 백그라운드 작업으로 띄운 서버가 무인 실행을 보고 뒤 94분 붙잡고 2시간 뒤 꺼져, 서버는 분리 실행으로 띄웁니다. 제품 그림 없이 제목과 글 목록뿐인 아래 섹션도 `template_look`의 단서로 봅니다. 스크롤에 맞춰 크림색에서 어두운 방으로 넘어가는 장면이 폰에서 멈추면 화면이 탁한 회색이고 다음 카드가 4% 불투명도로 유령처럼 남았는데 검토가 못 봤습니다. 이제 측정이 스크롤 멈춤마다 화면 8분의 1이 넘는 글 덩어리가 거의 투명하게 남아 있으면(`ghost_layer`) 실패하고, 장면의 내용 전환은 스크롤에 펼친 크로스페이드 대신 상태 스냅이나 짧은 시간 전환으로 합니다. 사용자는 모드를 말하지 않으므로, 기본은 대화형(레퍼런스 보드와 첫 화면 시안을 사용자가 고름, 질문 두 번)이고 "묻지 말고"·"알아서 끝까지" 같은 말이 있거나 답할 사람이 없을 때(`claude -p`, 예약 실행)만 무인으로 진행합니다. 대화형 시험에서 질문 도구가 거부되자 에이전트가 러너 상태 폴더를 옮기고 무인으로 다시 시작해 사용자 선택 두 번을 건너뛴 일이 있어, 이전 실행이 있던 폴더에서는 `init`을 거부하고, 질문 도구가 없으면 글로 묻고 다음 답을 기다립니다. 레퍼런스 보드를 파일 경로(`file://`)로 열면 로컬 파일을 막는 브라우저에서 이미지가 깨져, 보드도 http로 띄우고 열기 전에 이미지가 다 뜨는지 캡처로 확인합니다. 보드에 레퍼런스만 있고 이 페이지의 톤앤매너가 없어 무엇을 기준으로 고를지 알 수 없었습니다. 이제 brief에 `## Tone and manner`(분위기 세 단어와 피할 느낌, 색·서체·말투·이미지)가 있어야 하고, 보드 맨 위에 색 칩·서체 견본·말투 예시로 보여 준 뒤 레퍼런스와 함께 톤을 확인받아 `reference-pick.json`의 `tone`에 남깁니다. 보드가 레퍼런스를 나열하기만 해 톤·구성·레이아웃·인터랙션·경쟁사를 나눠 판단하기 어려웠습니다. 이제 러너의 `board` 명령이 `tone.json`(brief와 같은 톤앤매너)과 `references.json`으로 톤앤매너·구성요소·레이아웃·인터랙션·경쟁사 분석 탭 다섯 개짜리 보드를 만들고, 레퍼런스는 다섯 종류가 각각 하나 이상이어야 하며 경쟁사는 첫 화면이 내세우는 것·주장·주 버튼·우리와 다른 점을 적어야 합니다. 종류마다 하나씩만 요구하자 톤앤매너·구성요소·레이아웃 탭에 레퍼런스가 1개씩만 남고 녹화가 하나도 없는 보드가 나와, 대화형에서는 탭별 최소 개수(톤·구성요소·레이아웃 3, 인터랙션 4(녹화 2 이상), 경쟁사 2~4)를 러너가 검사합니다(무인은 종류마다 1개). 다른 분야 시험에서 에이전트가 웹 검색 없이 아는 사이트만 열어 2분 만에 보드를 낸 일이 있어, 레퍼런스 단계는 `searches.json`에 검색 기록을 남기고 러너가 같은 분야 검색과 인터랙션 갤러리 검색을 하나씩 이상 요구하며, 경쟁사 URL이 검색 결과 안에 있어야 합니다(사용자가 지정한 사이트는 예외). 보드를 보고 고른 결과를 터미널에 다시 적어야 했는데, 이제 보드에서 레퍼런스는 모두 쓰는 것이 기본이고 뺄 것만 ×로 제외(되돌리기 가능)한 뒤 톤앤매너를 이대로 둘지 바꿀지 적은 뒤 「이 레퍼런스로 시작」을 누르면 됩니다. 첫 화면 시안도 시안 보드(`board --kind drafts`)에서 PC·폰 첫 화면을 나란히 보고 하나를 골라 진행합니다. `board --serve`가 보드 서버(127.0.0.1 전용)를 분리 실행해 고른 결과를 `reference-pick.json`·`draft-pick.json`으로 쓰고, 세션은 `wait-pick`으로 기다리며, 서버 없이 연 보드는 터미널에 붙일 요약을 보여 줍니다. 시작을 누른 뒤에도 버튼이 살아 있어 실행이 다음 단계로 넘어간 뒤 다시 누르면 기록이 바뀌었는데, 이제 서버는 그 단계에서 아직 고르지 않았을 때만 쓰고(아니면 409), 보드는 보낸 뒤나 다시 열었을 때 이미 고른 내용을 잠근 채 보여 줍니다. (#269)
- **`/landing-page` 검증을 독립 검토 루프로** — 처음으로 실제 소개 페이지(AI 면접 연습 서비스)에 돌려 보니, 스킬 자체 검증을 4라운드 돌고도 목적지 없는 주 버튼, 방문자에게 보이는 placeholder, 근거 없는 인기 주장("요즘 많이 연습한 질문")이 남았고 독립 검토(`design-reviewer`)가 이를 주요 문제로 잡았습니다. 이제 측정 자체 검증 뒤에 새 `design-reviewer`(또는 새 세션)가 검토하고 주요 문제를 고치는 루프를 최대 3회 돕니다. 판정은 `ui-review`와 같은 `verified / issues / unverified`이고, 실제 링크·클립·법적 고지처럼 사용자만 줄 수 있는 것은 `사용자 입력 필요`로 멈춰 보고합니다. 하네스 UI 계약이 있는 저장소에서는 워크플로의 `ui_review`가 유일한 게이트입니다. 검증 기준이 디자인 시스템 값을 결함으로 보지 않게 했고, 정적 서버로 띄워 응답이 이 페이지인지 확인합니다. (#235)
- **디자인 시스템을 브랜드 층과 제품 UI 층으로 나눔** — 제품 디자인 시스템을 소개 페이지에 통째로 적용하니 간격·제목 단계가 앱 기준이라 결과가 앱 화면처럼 납작해졌습니다. 이제 브랜드 층의 기준점(로고·이름·대표 색 하나·말투)은 항상 지키고 서체·나머지 색은 기본값으로만 두며(방향이 큰 제목 서체·캠페인 색·이미지를 더할 수 있음), 제품 UI 층(컴포넌트·간격·글자 단계)은 버튼·폼·제품 화면 조각에만 씁니다. 레이아웃·큰 제목·섹션 간격·모션은 방향 단계와 마케팅 기본값이 정합니다. 제품 셸 안의 페이지는 예외로 제품 시스템을 그대로 따릅니다. 마케팅·브랜드 가이드가 있으면 그것이 먼저입니다. 기획서의 제품 화면은 페이지 시안이 아니라 보여 줄 증거로 다룹니다. Figma 키트도 디자인 시스템으로 읽습니다(`figma-mcp.md` 사본 추가). (#235)
- **방향 후보·레퍼런스·폭별 구성** — 브랜드가 정해져 있어도 이 페이지의 시안이 없으면 구성 후보 2~3개를 냅니다. 레퍼런스는 세 출처를 모두 먼저 봅니다: 사용자가 지정한 사이트(설치돼 있으면 `awesome-design` 명세도 함께), `design-taste-frontend` 라이브러리, 같은 분야 실제 페이지 3~5곳(웹 검색). 페이지는 글만 읽지 않고 첫 화면을 캡처해서 봅니다. 대화형 세션에서는 모은 레퍼런스를 캡처 보드(로컬 HTML)로 보여 주고, 사용자가 남긴 것만으로 방향 후보를 만듭니다. 후보는 첫 화면부터 달라야 하고(왼쪽 글·오른쪽 그림 히어로는 하나까지, 시그니처 장면은 첫 화면 안), 과감한 안과 절제된 안을 하나씩 둡니다. 대화형에서는 후보별 첫 화면 시안을 PC·폰 캡처로 나란히 보여 주고 고른 하나만 페이지로 만듭니다. 로고만 바꾸면 경쟁사 것이 되거나 생김새만으로 템플릿·AI 생성물로 읽히는 첫 화면은 주요 문제입니다(제품 개념이 독특해도 면제하지 않음). 모션은 고정 예산 대신 후보마다 수준(차분·생동·쇼피스)을 정하고, 제품 페이지에는 방문자가 핵심 행동을 직접 해 보는 체험(예시 데이터)을 둡니다. 스크롤 장면이 시그니처면 고정·스크럽 라이브러리를 후보와 함께 제안해 승인받습니다. 참고한 URL과 가져온 점을 기록합니다. 섹션 계획에 폰 폭 구성(순서·묶음·이미지 크롭)을 함께 적습니다. 페이지는 반응형 하나가 기본입니다. (#235)
- **상호작용 레퍼런스와 3D** — 후보 세 개를 따로 만들어도 모두 "보기를 고르면 대본이 나오는" 같은 상호작용으로 수렴했습니다. 이제 영상이 있는 갤러리(Recent·Hoverstat.es·Codrops Creative Hub·Awwwards Experimental·Lenis 쇼케이스)에서 상호작용 레퍼런스를 따로 찾아 레퍼런스 보드에 영상과 함께 보이고, 후보마다 다른 레퍼런스의 상호작용을 가져와 서로 다른 행동을 하게 합니다(같으면 검토에서 주요 문제). 상호작용 방식은 미리 정해 두지 않습니다. 3D 장면·오브젝트 절(버전 고정·승인, 프레임 측정, 정지 이미지 대체)을 더했고, 여러 후보를 끝까지 만들 때는 후보마다 별도 세션·서브에이전트로 만듭니다. 스크립트에서 확인 화면이 뜬 사이트는 실제 브라우저 탭으로 다시 열어 본 뒤에만 접근 불가로 보고하며, 결과 보고에 참조한 레퍼런스(출처·URL·가져온 것·페이지 위치) 표가 들어갑니다. 레퍼런스가 이름만 걸리고 일반 카드 UI로 줄어드는 일을 막으려고, 보드의 가져올 점에 "지킬 강도와 줄이면 안 되는 약한 형태"를 적고, 검토자가 레퍼런스 캡처·녹화를 페이지와 나란히 놓고 알아볼 수 있는지(못 알아보면 주요 문제)와 다른 회사 구성을 그대로 옮겼는지(역시 주요 문제)를 판정합니다. 프레임 기준이 3D에만 있어 스크롤 장면의 첫 실행 끊김(26fps, 최장 650ms)을 아무도 잡지 못했습니다. 이제 움직이는 모든 장면(스크롤 장면·캔버스·WebGL·직접 해 보기)을 새 브라우저의 첫 실행으로 재서 1440 무감속 50fps·최장 100ms, 390 CPU 4배 감속 30fps·최장 200ms에 못 미치면 주요 문제로 보고, 무거운 흐림·필터는 미리 만든 이미지로, 확대할 사진은 미리 디코딩하며, 실행 중 프레임이 떨어지면 단순한 형태로 바뀌게 합니다.
- **외부 리소스와 증거** — 웹폰트·스타일시트·이미지도 다른 호스트에서 받으면 승인 대상이고, 무인 실행에서는 아무것도 추가하지 않습니다. SRI는 받은 바이트로 계산하고 CDN이 즉석 생성하는 파일에는 걸지 않으며, 레지스트리 CLI는 승인·대상 경로 확인·`--ignore-scripts`로만 씁니다. "많이"·"인기" 같은 암묵적 주장도 근거가 필요합니다. `design-reviewer`에 공개 페이지 기준이 생겼습니다. (#235)

### 업데이트 후 해야 할 일

- `ui`·`frontend-team`·`design-system` stack 저장소는 `/harness-init --sync`로 바뀐 시안 처리 규칙(`design-handoff.md`)·디자인 스킬 지도·`figma-mcp.md`를 받으세요. (#235)
## v0.67.0 (2026-11-08)
### 새 기능

- **`/autofix setup`이 실제 데이터로 service·env를 고르게 함** — setup이 provider 필수 값(Datadog `query`의 service·env, Sentry project·environment)을 "묻는다"고만 해서 사용자가 문법·이름을 알아야 했고 에이전트가 묻지 않고 정해 버리기 쉬웠습니다. 이제 `scripts/monitor-fetch.sh discover --provider datadog|sentry`가 최근 에러를 Datadog은 service·env별(logs aggregate), Sentry는 project·environment별 건수로 내고(org를 모르면 org 목록), setup은 저장소 흔적(`DD_SERVICE`·`dd.service`·`sentry.properties` 등)을 추천값으로 앞에 두고 표에서 고르게 한 뒤, 만든 설정을 보여 주고 확인받아야만 씁니다. 자격증명 전송처 제한(Datadog 공개 사이트, Sentry `*.sentry.io`)은 그대로 적용됩니다. (#271)

### 동작 변경

- **설정이 없는 저장소에서 `/autofix`를 부르면 setup부터** — 후보가 조용히 비어 나오고 다음 조회가 "monitor 설정 없음"으로 끝나 다음 단계가 모델 재량이었습니다. 이제 수동 실행은 `monitor-fetch.sh check`로 먼저 확인하고, monitor 설정이 없으면(새 종료 코드 5 — 자격증명·설정 오류의 4와 구분) setup으로 넘어갑니다. setup 절차는 `skills/autofix/setup.md`로 분리해 수정 실행 때 함께 읽지 않습니다. (#271)
- **수동 후보 조회가 무인 실행 대상 목록에 묶이지 않음** — `autofix-auto.sh candidates`가 `HM_AUTOFIX_REPOS`에 든 저장소만 봐서, 무인 실행 없이 수동으로만 쓰면 monitor 설정이 있어도 후보가 비었습니다. 이제 `candidates --project <id> [--root <repo>]`는 목록과 무관하게 그 저장소의 monitor 설정으로 계산합니다(`--root`의 프로젝트와 `--project`가 다르면 거부). 무인 sweep·verify·track의 목록 규칙은 그대로입니다. (#271)

### 버그 수정

- **보호 폴더 저장소에서 무인 `/autofix --auto`가 PR을 열지 못함** — 저장소가 macOS 보호 폴더(`~/Desktop`·`~/Documents` 등)에 있으면 정기 실행(launchd)이 띄운 `claude`의 셸은 그 폴더에 접근할 수 없습니다. 작업용 git worktree의 `.git`이 원본 저장소의 `.git/worktrees/`를 가리키는 탓에 에이전트의 git 명령이 모두 "not a git repository"로 실패했고, `open-pr.sh --check`는 "origin 원격이 없습니다"로 끝나 PR 없이 `left_for_user`가 됐습니다. 이제 작업 디렉토리는 기준 커밋을 checkout한 독립 로컬 clone(같은 디스크면 객체는 하드링크)이고, 원본의 `origin` 주소·기준 브랜치·저장소 전용 `user.*` 설정을 그대로 가져갑니다. (#272)

## v0.66.0 (2026-11-08)
### 새 기능

- **`/autofix` monitor 설정을 개인 로컬 파일에 둘 수 있음** — 무인 실행 켜기(`HM_AUTOFIX_AUTO`·`HM_AUTOFIX_REPOS`)와 상태는 로컬인데 `monitor` 설정만 기준 브랜치 manifest에서 읽어, 나만 켜려 해도 팀 저장소에 설정을 커밋해야 했고 공유된 설정을 여러 사람이 켜면 같은 에러로 PR이 중복될 수 있었습니다. 이제 `~/.ai-harness/autofix/monitors/<project_id>.json`(내용이 곧 `monitor` 객체)이 있으면 manifest보다 먼저 쓰고, `/autofix setup`도 기본으로 여기에 씁니다(팀 공유가 필요할 때만 manifest). 로컬 파일은 manifest와 같은 검증(provider별 자격증명 전송처·`command` 어댑터 경로 제한)을 받고, 잘못된 파일은 manifest로 넘어가지 않고 거부됩니다. 감지·검증(`monitor-fetch.sh`·`autofix-auto.sh`)과 워크플로 러너의 `merge_policy.verify` `monitor` 전제 확인이 같은 규칙을 씁니다. manifest의 `monitor`는 그대로 동작합니다. (#267)
- **`/autofix` sweep만 분 단위로 돌리기** — 자동 수정 주기가 정기 backfill 주기(`HM_BACKFILL_INTERVAL_HOURS`, 정수 시간)뿐이라 운영 에러에 빨리 반응하게 할 수 없었습니다. 이제 `HM_AUTOFIX_INTERVAL_MINUTES=<분>`을 두고 `scripts/schedule.sh install`을 돌리면 sweep 전용 LaunchAgent(`com.ai-harness.autofix`)를 함께 등록하고, `status`·`uninstall`도 다룹니다(macOS가 아니면 cron 줄 안내). 설정하지 않으면 지금처럼 정기 실행 주기에 돕니다. 두 경로의 sweep이 겹치면 늦게 온 쪽은 건너뛰고, 전용 주기도 사용량 한도 직후 휴지와 하루 상한을 지킵니다. (#267)
- **`/autofix setup`이 무인 실행 설정까지 써 줌** — monitor 설정 뒤 무인 실행 켜기, 이 저장소를 대상 목록에 추가, sweep 주기, 하루 실행 상한(3), 시그니처당 PR 상한(2), 실행당 예산($10)을 추천값과 함께 묻고 `scripts/autofix-auto.sh configure`로 `~/.ai-harness/config`에 씁니다. 해당 키만 바꾸고 다른 줄·주석·권한은 그대로 두며, 값이 하나라도 틀리면 아무것도 쓰지 않습니다. 주기를 정하면 `schedule.sh install`과 `status` 확인까지 이어서 합니다. (#267)

## v0.65.0 (2026-11-08)
### 버그 수정

- **동시에 겹친 하네스 큐 기록·검토가 lock을 함께 잡던 문제 수정** — Ubuntu 26.04처럼 coreutils가 uutils인 Linux에서는 `mkdir`이 원자적이지 않아 동시에 실행된 큐 기록·검토가 lock을 둘 다 잡았고, 큐 상태가 어긋나거나 실패했습니다. 또 bash 5에서는 실패로 끝날 때 종료 처리가 `lock_dir`을 잃어 lock이 남았습니다. 이제 pid 파일을 배타적으로 만든 쪽만 lock 소유자가 되고, 종료 시 lock을 푸는 경로는 거는 시점에 고정해 어떤 경로로 끝나도 lock을 풉니다. (#264)
- **jq 1.8에서 하네스 효과의 '하네스를 쓴 세션'이 워크플로 사용을 빠뜨리던 문제 수정** — Ubuntu 26.04 등 jq 1.8 환경에서 `/harness-impact`·보드 '하네스 효과'가 워크플로(`implement-feature` 등)만 쓴 세션을 하네스 사용 세션으로 세지 않았습니다. jq 1.7과 1.8이 같은 식을 다르게 묶던 부분을 괄호로 고정했습니다. (#264)

### 동작 변경

- **`landing-page`가 Lenis를 켤 때 자주 깨지는 지점까지 안내** — 스무스 스크롤 가이드가 켜는 조건과 GSAP 연동만 다뤄서, 안쪽 스크롤 영역이 안 움직이거나 모달 뒤 페이지가 같이 스크롤되거나 앵커가 고정 헤더 아래로 숨거나 SPA에서 인스턴스가 쌓이는 문제를 페이지가 그대로 안고 나왔습니다. 이제 프레임 루프 하나(`autoRaf: false` + GSAP ticker), `lenis.css`, `data-lenis-prevent`, 모달 `stop()`·`start()`, `anchors`·`scrollTo` offset과 포커스 이동, unmount 시 `destroy()`를 함께 짚고, 옵션 이름은 설치한 버전의 문서로 확인하게 합니다. (#261)

### 개선

- **보드 '하네스 효과'를 추세·판정 중심으로** — 설치 전 기간은 세션 정리가 쌓이기 전이라 교정·프로젝트 사실 부족이 "0 → 15"처럼 나와 하네스 뒤에 나빠진 것처럼 읽혔고, 개선 카드는 대부분 "판정 안 함"에 harvest 로그 원문이라 "그래서 좋아졌나"를 읽을 수 없었습니다. 이제 `impact.sh`가 지표마다 비교 가능성(설치 전후 정리된 세션 5개·정산된 PR 10개 미만이면 `comparable:false`와 이유), 설치 후 주별 추세(줄고 있음·비슷함·늘고 있음·데이터 부족), 저장소 상태(효과 확인·엇갈림·재발/악화·관찰 중·데이터 부족·최근 세션 없음과 모르는 이유)를 내고, 보드와 `/harness-impact` 리포트가 같은 값을 씁니다. 보드는 맨 위에 전체 한 줄과 저장소별 한 줄 상태를 두고 세션이 없는 저장소는 접으며, 비교할 수 없는 지표는 "비교 불가 — 설치 전 기록 없음"으로 보입니다. 개선 카드는 판정 배지를 맨 앞에, 제목은 요약의 첫 문장만(원문은 "자세히"), 기대효과는 한 줄로 줄였고, 맞춰 보지 않은 개선에는 `/ai-harness:harness-impact`(LLM 토큰이 드는 선택 동작)를 안내합니다. 보드 계산은 지금처럼 bash·jq 집계뿐입니다. (#260)

## v0.64.0 (2026-11-07)
### 새 기능

- **보드에 '하네스 효과' 화면** — 보드는 작업·하네스 동작·설정은 보여 줬지만 하네스가 실제로 무엇을 고쳤고 그 실수가 다시 나왔는지는 `/harness-impact` 리포트를 따로 만들어야 볼 수 있었습니다. 이제 `/ai-harness:board` 사이드바의 "하네스 효과"가 저장소마다 반영한 개선(무엇을 고쳤는지·기대효과·PR·반영 뒤 관찰 세션·같은 유형 재발·판정, 쓰이지 않던 규칙 제거는 따로)과 설치 전후 사람 교정·프로젝트 사실 부족·가드 차단·재작업 비율·주별 추세를 보여 줍니다. 집계(`impact.sh compare`)는 수십 초 걸릴 수 있어 보드가 뒤에서 하루 한 번(한 번에 한 저장소) 돌려 `~/.ai-harness/board/impact/`에 캐시하고, "다시 계산"으로 새로 돌리며, 실패는 이유(설치일 모름 등)와 함께 보입니다. "전체 리포트 열기"는 그 저장소의 오프라인 리포트를 만듭니다. 판정은 보드가 새로 정하지 않습니다 — `impact.sh render`가 `/harness-impact`의 개선별 매칭을 `~/.ai-harness/reports/highlights/`에 보관하고, 보드(`impact.sh view`)는 그 매칭을 매칭한 날까지의 세션에만 다시 써 리포트와 같은 판정을 냅니다. 맞춰 보지 않은 개선은 리포트와 보드 모두 반영 뒤 정리된 세션이 5개 미만이면 "판단 보류", 아니면 "판정 안 함"입니다. 읽기 전용입니다. (#256)

## v0.63.0 (2026-11-07)
### 새 기능

- **`/ai-harness:board` — 필요할 때 여는 하네스 대시보드** — 작업 세션과 하네스 자동 실행을 한 화면에서 보던 로컬 보드가 플러그인 밖에 손으로 둔 코드라 배포·업데이트·리뷰가 없었고, 한 번은 폴더째 지워졌습니다. 이제 `/ai-harness:board`(Codex `$board`)가 `127.0.0.1` 서버를 필요할 때 띄워 브라우저로 열고(이미 떠 있으면 그 주소를 재사용, 포트를 다른 프로세스가 쓰면 이유를 말하고 멈춤), `stop`·`status`로 끄고 확인합니다. 데몬·고정 토큰 없이 실행마다 새 URL 토큰과 Host·Origin 검사를 씁니다. 작업 세션 보기·입력 보내기·질문과 권한 요청 답하기·끝난 세션 정리, 자동 harvest·sync 결과와 대기 harvest 실행, 개인 자동화 단계·자동 실행/병합·하루 상한 설정을 합니다. 상태 파일은 `~/.ai-harness/board/`에 둬 플러그인이 업데이트돼도 이어 씁니다. 보드에서 권한 요청에 답하려면 `/ai-harness:setup`의 선택 항목으로 PermissionRequest 훅을 연결합니다(`~/.claude/settings.json` 백업 후 추가·제거, 보드가 꺼져 있으면 아무것도 출력하지 않아 평소처럼 터미널에서 묻습니다). Python 3 표준 라이브러리만 씁니다. (#253)

## v0.62.0 (2026-11-07)
### 동작 변경

- **저장소 병합 설정 제거 — 개인 단계가 없으면 항상 PR까지** — v0.61.0 뒤에도 개인 자동화 단계가 없는 사용자는 저장소 `git_policy:"merge"` + `merge_policy` 조건으로 병합해서, 한 사람이 저장소를 "병합까지"로 올리면 모두의 에이전트가 병합했고 이 경로는 호스트 브랜치 보호도 확인하지 않았습니다. 이제 병합 여부는 개인 설정(`HM_DELIVERY_LEVEL`·`HM_DELIVERY_LEVEL_REPOS`)만 정하고, 없으면 PR까지입니다. 기존 `git_policy:"merge"`는 `pr-only`로 읽고, `merge_policy`의 `require`·`min_approvals`·`method`는 쓰지 않습니다(개인 `HM_MERGE_*` → 네 조건 모두·승인 1·squash). 시작은 막지 않고 실행 시작과 결과에 `notice:`로 알립니다. 병합은 언제나 호스트 브랜치 보호(필수 승인)를 확인한 뒤에만 합니다 — 업데이트 전에 시작해 병합을 기다리던 실행을 `resume`해도 같습니다. `/harness-init`은 git 통제에서 `merge`를 고르지 않고, sync·설정 변경이 예전 병합 설정을 저장소 사실만 남기도록 정리하자고 제안합니다(사람 확인 뒤 적용). 무인 PR 자동 병합(`auto_merge`)은 그대로입니다. (#248)
- **자동 병합(sync·harvest)을 사용자 설정만으로 켬** — 무인 sync·harvest PR의 자동 병합이 사용자 설정(`HM_SYNC_AUTO_MERGE`·`HM_HARVEST_AUTO_MERGE`)과 저장소 기준 브랜치 `harness.json`의 `auto_merge.sync`·`auto_merge.harvest`가 둘 다 켜져야 동작해서, 사용자가 켜도 저장소마다 팀 PR을 넣기 전에는 한 번도 병합되지 않았습니다. 이제 사용자 설정만 보고, 저장소 허용 스위치는 읽지 않습니다(`false`로 적혀 있어도 막지 않고, 남아 있는 저장소를 처음 만나면 세션 시작 때 한 번 알림). 조정값은 `~/.ai-harness/config`의 `HM_AUTO_MERGE_METHOD`·`HM_AUTO_MERGE_SYNC_PARTIAL`·`HM_AUTO_MERGE_REQUIRE_CI`·`HM_AUTO_MERGE_WAIT_HOURS`·`HM_AUTO_MERGE_HARVEST_MAX_FILES`·`HM_AUTO_MERGE_HARVEST_MAX_LINES`로 정하고, 기준 브랜치 manifest에 같은 키가 있으면 안전한 쪽(작은 상한, 엄격한 쪽 불리언)을 씁니다. 내용 조건(sync: copy 바이트 일치·manifest 해시, harvest: 허용 경로·크기 상한 최대 5파일·100줄·독립 검토)과 병합 직전 호스트 조건(사람 활동 없음·CI 통과·head 고정·대기 최대 336시간)은 그대로입니다. (#250)

### 업데이트 후 해야 할 일

- 저장소가 `git_policy:"merge"`로 병합을 맡기고 있었다면, 병합을 원하는 사람은 각자 `/ai-harness:setup`에서 자동화 단계(`merge`·`deploy`)와 병합 조건(`HM_MERGE_*` — 저장소 `merge_policy`의 `require`·`min_approvals`·`method`를 그대로 옮길 수 있음)을 고르세요. 병합할 기준 브랜치에는 호스트 보호(필수 승인 1 이상)가 있어야 합니다. 하네스 저장소는 `/harness-init --sync`로 러너·어댑터를 받고, 제안되는 manifest 정리(`git_policy` → `pr-only`, `merge_policy`는 사실만)를 확인해 적용하세요.
- 자동 병합을 쓰려면 `/ai-harness:setup`에서 `HM_SYNC_AUTO_MERGE`(필요하면 `HM_HARVEST_AUTO_MERGE`)만 켜면 됩니다. 저장소 `harness.json`의 `auto_merge.sync`·`harvest`는 지우지 않아도 되지만 더는 쓰이지 않습니다. 이 저장소 스위치로 자동 병합을 막아 두던 팀은 PR 호스트의 브랜치 보호(필수 승인·필수 체크)로 막으세요 — 호스트가 막은 PR은 병합하지 않습니다.

## v0.61.0 (2026-11-06)
### 새 기능

- **워크플로 자동화 단계를 개인 설정으로** — 에이전트가 PR 뒤 어디까지 스스로 가는지(PR까지 / 병합까지 / 배포·검증까지)가 저장소 `harness.json` 한 곳에만 있어서, 한 사람이 저장소를 "병합까지"로 올리면 모두의 에이전트가 병합했고 바꾸려면 팀 PR이 필요했습니다. 이제 `~/.ai-harness/config`의 `HM_DELIVERY_LEVEL=pr|merge|deploy`(저장소별은 `HM_DELIVERY_LEVEL_REPOS="<project_id>=<단계>"`)가 병합 여부를 정하고, 병합 조건 최소치·방식은 `HM_MERGE_REQUIRE`·`HM_MERGE_MIN_APPROVALS`·`HM_MERGE_METHOD`, 기준 브랜치·배포·스모크 명령은 저장소 `merge_policy`(저장소 사실)에서 읽습니다. 팀 통제는 PR 호스트의 브랜치 보호에 맡겨, 러너가 병합 직전에 기준 브랜치 보호(GitHub 규칙 세트·브랜치 보호, Bitbucket branch restrictions)를 읽고 필수 승인이 없거나 읽지 못하면 병합하지 않고 사람에게 넘깁니다. 호스트의 필수 승인 수·필수 체크는 병합 조건의 하한으로 더해집니다. `deploy`인데 저장소에 배포·스모크 명령이 없으면 병합까지 하고 결과에 밝힙니다. `/ai-harness:setup`에서 고를 수 있고, `/harness-init`은 병합 여부 대신 병합에 쓸 저장소 사실만 묻습니다. 개인 설정이 없으면 기존 `git_policy`·`merge_policy` 동작 그대로이고, 무인 실행은 이 설정으로 병합하지 않습니다. (#242)

### 업데이트 후 해야 할 일

- 병합을 맡기려면 `/ai-harness:setup`에서 자동화 단계를 고르고, 기준 브랜치에 호스트 보호(필수 승인 1 이상)가 걸려 있는지 확인하세요. 러너 문구가 바뀌었으므로 하네스 저장소는 `/harness-init --sync`로 `workflow-driver.sh`와 어댑터를 받으세요.

## v0.60.0 (2026-11-05)
### 새 기능

- **`/setup`이 팀 규칙 원본을 가져옴** — 회사·팀 규칙(`~/.ai-harness/skills/<name>.md`)이 개인 홈에만 있어 팀원에게 퍼뜨릴 길이 없었고, 각자 자유 서술로 답하다 "에이전트는 Story를 만들지 않는다" 같은 조직 규칙이 빠졌습니다. 이제 조직이 규칙을 한 곳(git 저장소나 공유 폴더의 `skills/<name>.md`)에 두면 `/setup team`(대화형 셋업에서도)이 개인 설정 `HM_TEAM_RULES` → 저장소 표식(`harness.json`·`workspace.json`의 `team_rules`) 순으로 원본을 찾아, 개인 파일과의 차이를 보여 주고 확인받은 뒤에만 씁니다. 파일은 팀 블록(원본 해시 기록)과 개인 블록으로 나뉘어 다시 가져와도 개인 규칙은 그대로이고, 원본이 바뀌면 세션 시작 안내가 알립니다(자동으로 덮어쓰지 않음, git 원본은 하루 한 번 백그라운드로 받아 둠). `/harness-init`은 팀 규칙 원본이 있는지 묻고 있으면 표식을 넣습니다. (#243)
- **Jira 사용자 규칙 질문 구체화** — `/setup`이 Jira에서 에이전트가 만들어도 되는 이슈 타입·계층, 쓰지 않는 상태·전환, 후속·반영 이슈 처리를 따로 묻습니다. 선택지는 계정에서 읽어 옵니다(`setup.sh detect jira`가 기본 프로젝트의 생성 가능 이슈 타입과 최근 이슈의 전환 목록을 줌). (#243)

## v0.59.0 (2026-11-05)
### 동작 변경

- **`/figma-screen` → `/design-screen`: 디자인 시스템으로 화면을 Figma 또는 코드로 그림** — 화면 시안 스킬이 Figma 라이브러리가 있어야만 동작해서, 디자인 시스템이 코드(토큰·공통 컴포넌트)로만 있는 저장소는 "디자인 시스템으로 화면 그려줘"를 받을 곳이 없었습니다. 이제 디자인 시스템이 가진 것과 요청으로 그릴 곳을 고릅니다. Figma 대상은 기존 흐름 그대로이고, 코드 대상은 프로젝트 스택으로 토큰·공통 컴포넌트와 상태별 목 데이터만 써서 화면을 만들고 브라우저로 캡처한 뒤, 같은 `design-audit` 독립 채점 루프를 돕니다. 코드 시안은 커밋하지 않으며 실데이터 연동·테스트·PR은 프로젝트 기능 워크플로(`implement-feature`)로 넘깁니다. (#238)

### 업데이트 후 해야 할 일

- `/figma-screen`(Codex `$figma-screen`)으로 부르던 곳은 `/design-screen`(`$design-screen`)으로 바꾸세요. `design-system` stack 저장소는 `/harness-init --sync`로 디자인 스킬 지도(`design-skills.md`)와 `figma-mcp.md`의 바뀐 이름을 받으세요.

## v0.58.1 (2026-11-05)
### 버그 수정

- **langfuse 스킬이 observation 조회 기간 14일 제한을 안내** — `listObservations`는 Langfuse가 시간 범위를 최대 14일(336시간)로 제한하는데 문서에 없어, 30일·90일처럼 넓게 조회하면 거부되고 결과가 없는 것처럼 보일 수 있었습니다. 이제 스킬이 긴 기간을 14일 구간으로 나눠 이어 조회하고, 집계만 필요하면 `queryMetrics`로 한 번에 받습니다(30일 범위 확인).

## v0.58.0 (2026-11-05)
### 새 기능

- **langfuse 키를 비밀 저장소에서 꺼내 쓰기** — 키를 사람마다 Langfuse에서 발급받아 로컬 설정에 넣는 방법뿐이라, 팀이 키를 AWS SSM 같은 비밀 저장소에 두고 있어도 각자 발급·복사해야 했습니다. 이제 키 값 대신 그 키를 출력하는 명령(`LANGFUSE_PUBLIC_KEY_CMD`·`LANGFUSE_SECRET_KEY_CMD`, 별칭이면 `_<별칭>` 접미사)을 둘 수 있고, 스크립트가 호출 때 실행해 메모리에서만 씁니다. SSM·Secrets Manager·Vault·1Password 등 저장소를 가리지 않으며, 어떤 저장소·경로를 쓰는지는 사용자 규칙 파일(`key_source`)에 남깁니다. 명령은 `~/.claude/settings.json`·`secrets.env`에서만 읽고, 프로세스 환경 변수로 들어온 명령은 실행하지 않습니다. 등록은 `register.py <별칭> --pk-cmd '<명령>' --sk-cmd '<명령>'`으로 하고, 명령을 실행해 리전·프로젝트를 확인한 뒤 저장합니다.

### 동작 변경

- **`/setup`이 langfuse 기본 키도 리전을 자동으로 찾음** — 기본 키는 `setup.sh set`으로 넣어 EU가 아닌 계정은 `LANGFUSE_HOST`를 따로 넣어야 했고, 발급 안내 링크도 EU 주소로 고정돼 있었습니다. 이제 기본 키도 `register.py default`(클립보드 단계 또는 비밀 저장소 명령)로 넣어 리전을 찾아 저장하고, 발급 안내는 평소 로그인하는 리전 주소에서 만들라고 안내합니다.

## v0.57.0 (2026-11-05)
### 새 기능

- **디자이너용 Figma 흐름** — 디자인 기능이 전부 코드·스토리북 산출물 기준이라, 디자이너가 디자인 시스템으로 Figma에서 시안을 만들거나 시안이 규칙에 맞는지 확인할 수단이 없었습니다. Figma 원격 MCP의 쓰기 도구(`use_figma`)를 써서 세 가지를 더했습니다. (1) `/design-system-builder`가 요청 시 토큰 파일을 원본으로 Figma 라이브러리를 만듭니다 — 토큰 계층별 Variables 컬렉션(테마=mode, semantic은 primitive alias, scope·Web code syntax), 타입 역할별 Text style, 반복 컴포넌트의 variant 컴포넌트, 규칙 요약 페이지. 변수 이름은 토큰 이름에서 기계적으로 정해지고(`--color-text-muted` → `color/text-muted`), 다시 실행하면 이름으로 갱신하며 Figma에서 바뀐 값은 어긋남 표로 보여 주고 덮어쓸지 묻습니다. (2) `design-audit`이 Figma 프레임도 같은 축·배점·출력 계약으로 채점합니다 — 바인딩 안 된 값·detach 인스턴스·라이브러리 밖 컴포넌트를 기존 축에 귀속하고, 위치는 `프레임 › 레이어 (node-id)`로 적습니다. (3) 새 전역 스킬 `/figma-screen`이 기획을 라이브러리 인스턴스와 Variables만으로 상태별 Figma 프레임으로 그리고, `design-audit` 기준 채점 → 감점 순 수정 루프를 통과까지(최대 3회) 돕니다. 채점은 그린 에이전트가 아니라 독립 에이전트가 맡고(결정 목록만 넘기고 추론은 넘기지 않음), Figma 공식 스킬과 규칙이 부딪히면(`html_to_figma` 시작, 로컬 컴포넌트, 이미지 생성) ai-harness 규칙을 따릅니다. 이미 Figma에 있는 디자인 킷에서 규칙 문서 draft를 뽑는 경로도 `/design-system-builder`에 생겼습니다. drafts는 View seat로도 쓸 수 있지만 View seat는 MCP 호출 한도가 작아 채점 루프를 끝까지 못 갈 수 있어 미리 알립니다. 연결이나 권한이 없으면 다른 방식으로 대신 만들지 않고 멈춥니다. (#225)

### 업데이트 후 해야 할 일

- `design-system` stack을 쓰는 저장소는 `/harness-init --sync`로 `design-audit`(Figma 프레임 채점 절)과 새 `design-audit/references/figma-mcp.md`를 받으세요. `ui`·`frontend-team` stack 저장소도 디자인 스킬 지도(`design-skills.md`)에 `figma-screen` 행이 추가됐으니 `--sync`하세요. (#225)

## v0.56.0 (2026-11-05)
### 새 기능

- **기본 스킬 카탈로그에 `langfuse` 추가** — Langfuse를 보려면 MCP 서버를 따로 등록하거나(도구 정의 약 95개가 매 세션 컨텍스트를 차지) API를 직접 짜야 했습니다. 이제 `/ai-harness:setup`에서 고르면 설치·프로젝트 키 저장·연결 확인(키가 가리키는 프로젝트 이름, 401이면 키/리전 불일치 안내)까지 되고, 스킬은 Langfuse 공식 MCP 도구를 서버 등록 없이 스크립트로 불러 trace·비용·지연·프롬프트·점수·데이터셋을 조회합니다. 쓰기 도구는 `--yes`, 삭제·덮어쓰기 도구는 `--allow-destructive` 없이는 스크립트가 막습니다. 키는 프로젝트 단위이고, 다른 프로젝트는 스킬의 `register.py <별칭>`으로 키를 대화에 남기지 않고 더합니다. Python 3(표준 라이브러리)이 필요합니다.

### 버그 수정

- **langfuse 스크립트가 연결 실패·잘못된 설정 파일에서 traceback으로 죽지 않음** — `LANGFUSE_HOST`가 틀렸거나 네트워크가 끊기면 `lf.py`가 Python traceback을 쏟았습니다. 이제 닿지 못한 주소와 `LANGFUSE_HOST` 확인 안내 한 줄로 끝납니다. `register.py`는 `~/.claude/settings.json`이 JSON 객체가 아니면 리전 탐색 전에 멈추고 파일을 건드리지 않으며, 저장은 임시 파일을 거쳐 원자적으로 바꿔 중간에 끊겨도 설정 파일이 비지 않습니다.

## v0.55.2 (2026-11-04)
### 버그 수정

- **`/setup` 디자인 상태 요약과 도구별 판단** — 상태 요약이 직접 둔 사본(`foreign`)·고친 사본(`modified`)을 말하지 않아 "안 됨"으로 뭉뚱그려질 수 있었고, `both`에서 도구마다 상태가 다를 때(Claude는 직접 둔 사본, Codex는 없음) core 권유 기준이 정해져 있지 않았습니다. 이제 요약은 그 상태와 도구별 차이를 쓰고, 권유는 도구별로 판단합니다. (#220)

## v0.55.1 (2026-11-04)
### 버그 수정

- **대화형 `/setup` 디자인 질문이 직접 깐 스킬을 "없음"으로 보던 문제** — 사용자가 직접 둔 `impeccable`(`foreign`)이 있어도 core 설치를 권했고, 골라도 `skipped foreign`으로 건너뛰어 권유와 결과가 엇갈렸습니다. 이제 `foreign`도 이미 있는 것으로 보고, 고정 커밋 사본으로 바꾸려면 교체를 명시하게 안내합니다. (#220)

## v0.55.0 (2026-11-04)
### 새 기능

- **대화형 `/ai-harness:setup`이 디자인 스킬 설치도 묻습니다** — 인자 없는 셋업은 기본 카탈로그만 물어, `/setup design`을 따로 알지 못하면 디자인 스킬 지도의 주도 스킬(`impeccable`)이 빠진 채 화면 작업을 하게 됐습니다. 이제 고르기 단계에서 `core`(권장, `impeccable` + Claude 내장 `dataviz`) / extra 개별 / 건너뛰기를 한 번 묻고, extra는 각 항목이 실행하는 것과 네트워크 사용을 함께 보여 줍니다. 이미 설치된 core는 다시 권하지 않고, 설치는 기존 `design install`을 그대로 씁니다. `/setup status`에도 디자인 스킬 상태 요약이 나옵니다. (#220)

## v0.54.0 (2026-11-04)
### 새 기능

- **작업별 디자인 스킬 지도** — ai-harness는 디자인 데이터셋 없이 절차만 두는데, 빈자리를 채울 외부 디자인 스킬을 지정하지 않아 대시보드·리포트처럼 ai-harness가 비운 영역은 PC에 깔린 스킬에 따라 결과가 갈렸습니다(`impeccable`·`ui-ux-pro-max`·`design-taste-frontend`·`web-design-guidelines`가 모두 "UI 다듬어"에 반응). 이제 작업마다 주도 스킬 하나와 영역별 보조 스킬을 정한 지도(`design-skills.md`)가 있고, 같은 영역을 두 스킬이 주도하는 조합은 금지로 적었습니다. `landing-page`·`design-system-builder`와 생성되는 `ui-review`·`frontend-team`·`design-audit`가 같은 사본을 참조합니다. 설치된 스킬만 쓰고, 없으면 지금 동작 그대로입니다. 프로젝트 규칙 > ai-harness 계약 > 지도 순서는 그대로입니다. (#210)
- **외부 디자인 스킬 설치 `/setup design`** — 원본 저장소의 고정 커밋에서 필요한 폴더만 받아 Claude·Codex 전역 스킬 폴더에 설치합니다. ai-harness는 사본을 재배포하지 않고, `catalog/design-skills.json`에 저장소·커밋·라이선스·실행 스크립트와 네트워크 호출 검토 결과를 적었습니다. 필수 묶음(`core`)은 `impeccable`과 Claude 내장 `dataviz`, 나머지는 선택입니다. 원본을 고정할 수 없는 `awesome-design`·`motion`은 설치하지 않고 경로만 안내합니다. 직접 깐 같은 이름 스킬은 명시 없이 바꾸지 않습니다. `/harness-init`은 웹 UI 계약(`ui`·`frontend-team`·`design-system`)을 생성해 지도가 있는 저장소에서만 필수 묶음이 없을 때 한 줄로 권합니다. (#210)
- **독립 디자인 검토 에이전트 `ai-harness:design-reviewer`** — 하네스 UI 계약이 없는 저장소나 단일 HTML 리포트에는 만든 쪽 판단과 떨어진 디자인 비평 수단이 없었습니다. 새 플러그인 전역 에이전트(Claude)가 대상을 실제로 렌더링·조작해 위계·가독성·색·차트·상태·접근성을 판정합니다. 편집 도구가 없고 Bash는 렌더링에만 쓰며(플러그인 에이전트라 기술적으로 막지는 못함), 외부 디자인 스킬은 쓰지 않습니다 — 외부 스킬 비평은 새 검토 세션에서 지도대로 씁니다. `ui-review` 계약이 있는 저장소에서는 그 계약이 우선합니다. (#210)
- **자동 sync·harvest PR 자동 병합 (opt-in)** — 무인 실행의 draft PR이 사람 손을 기다리며 쌓였습니다(11-03 실측: 열린 자동 PR 12건을 사람이 검토해 4건 거절·8건 병합). 사용자 설정(`HM_SYNC_AUTO_MERGE=1`·`HM_HARVEST_AUTO_MERGE=1`)과 저장소 manifest `auto_merge.{sync,harvest}`(기준 브랜치 값 — PR이 스스로 켜지 못함)가 모두 켜지면, 기계적으로 검증되는 PR만 병합합니다. sync는 copy 생성물·`harness.json`만 바뀌고 템플릿 바이트·manifest 해시가 맞으며 정책 필드가 그대로일 때(render 어댑터가 바뀐 PR은 사람이 봅니다). 일부 적용 허용·CI 필수 여부·대기 시간·harvest 크기 상한은 저장소 manifest `auto_merge`에서 고르고(플러그인 상한 안에서), 안전 최소 기준은 바꿀 수 없습니다, harvest는 문서 3개·40줄 이하에 worker가 따로 띄운 읽기 전용 검토 세션이 최종 diff를 통과시킬 때입니다(harvest 에이전트가 기록한 검토 결과는 자기 신고라 거르는 데만 씁니다). 두 경우 모두 추가·수정만, 일반 파일 모드, 이 저장소의 PR이어야 합니다. 내용 판정은 PR을 연 직후, 병합은 정기 실행이 매 회차 PR 호스트에서 설정 유지·같은 head·대상 브랜치·원격 CI 통과·충돌 없음·사람 활동 없음을 확인한 뒤 head를 고정해 합니다. 결과는 `runs.jsonl`(`auto_merged`·`auto_merge_skipped`)과 세션 시작 알림으로 보이고, 되돌리기는 하지 않습니다 — 자동 병합된 harvest 개선이 효과가 없으면 다음 harvest가 사람 검토용 revert PR을 엽니다. `open-pr.sh`에 `--merge`가 생기고 `--status`가 head·base·draft·ci·mergeable을 냅니다. `mark-reviewed`에 `--first-pass pass|revised`가 생겼습니다. 기본은 꺼져 있고 `/ai-harness:setup`의 자동화 옵션에서 켭니다. 꺼져 있어도 자동 sync PR은 내용 조건만 판정해 두고, 조건을 만족한 PR이 30일에 3건 이상 쌓이면 세션 시작 때 건수와 켜는 방법을 30일에 한 번 안내합니다(`HM_AUTO_MERGE_HINT=0`이면 끔). (#201)
- **`/harness-impact`가 "하네스가 무엇을 없앴나"의 근거를 보여줍니다** — 지금까지 리포트는 변화를 나열할 뿐이라, 가장 큰 숫자(작업당 턴·시간)가 모델 교체로 바로 반박되면 판단 근거가 남지 않았습니다. 이제 `/harvest`가 반영한 개선마다 근거 세션과 반영 뒤 세션에서 같은 실수가 나온 비율을 비교해 사라짐·줄어듦·재발·판단 보류로 보여주고(같은 시기 비교라 모델 영향이 작습니다. 다만 근거 세션은 문제가 있어 뽑힌 표본이라, 반영 전 30일의 정리된 세션 전부와도 맞춰 그 비율로 판정하고, 근거 세션만으로 비교한 카드에는 과장 가능성 경고를 붙입니다. 반영 뒤 정리된 세션이 5개 미만이거나 반영 뒤 목록이 잘렸으면 성공으로 세지 않습니다), 편집 가드가 막은 수정의 종류·도구·대상(경로·비밀값 가림)과 에이전트가 프로젝트 사실을 몰라 생긴 문제(`missing_context`)의 전후·주간 추이를 담습니다. 화면은 판정 → 핵심 카드 → 개선별 성과 → 막은 위험 → 추이 → 상세 순으로 바뀌었고, 턴·시간·토큰은 보조 지표로 내려 모델이 바뀌었으면 그 숫자 옆에 경고를 붙이고 색을 칠하지 않습니다. 재작업 PR 비율에는 이슈 분할 PR이 섞일 수 있다는 경고가 붙습니다. 막은 위험의 사례는 업데이트 뒤 기록 갱신 때 transcript가 남아 있는 세션부터 채워집니다. 리포트·이벤트에 남는 경로는 `/root`·`C:\Users\<이름>`·끝 슬래시 없는 홈 경로까지 `~`로 줄이고, 날짜가 든 긴 파일 이름은 비밀값으로 오인해 지우지 않습니다. (#209)
- **작은 디자인 스킬 3종 내장** — `web-design-guidelines`·`emil-design-eng`·`design-system-patterns`는 `/setup design`으로 따로 깔아야 했고, 없으면 디자인 검토·마감 품질이 기본으로 빠졌습니다. 특히 `web-design-guidelines`는 고정 커밋을 받아도 실행할 때마다 원격 `main`의 규칙을 받아 와 결과가 그 시점 원격 상태에 따라 바뀌고 네트워크가 필요했습니다. 이제 `web-design-guidelines`는 규칙 본문을 고정 커밋 사본으로 담은 플러그인 스킬(`ai-harness:web-design-guidelines`)이 되어 네트워크 없이 동작하고, 같은 규칙 파일이 생성되는 `ui-review`의 `references/web-interface-guidelines.md`에도 들어가 코드 점검에 쓰이며, `ai-harness:design-reviewer`도 이 파일을 읽어 기준에 더합니다. `emil-design-eng`은 플러그인 스킬 사본(`ai-harness:emil-design-eng`), `design-system-patterns`는 `design-system-builder`와 겹치지 않는 테마 전환·컴포넌트 구조만 `references/theme-and-components.md`로 흡수했습니다. 지도·카탈로그에서 셋은 "내장"이고 `/setup design`이 설치하지 않습니다. 출처·라이선스(모두 MIT)는 `THIRD-PARTY-LICENSES.md`에 있습니다. (#216)

### 동작 변경

- **workspace 인계가 Claude Code 백그라운드 세션을 기본으로 씁니다** — Orca 감독 디스패치로 넘기면 worker heartbeat 마다 조율 세션이 깨어나 "살아 있다는 신호뿐이라 확인 처리했다"는 보고를 반복했고, Orca 가 없으면 완료 파일에 기대야 했습니다. 이제 workspace AGENTS.md Preflight ③과 편집 가드 안내는 멤버 디렉토리에서 `claude --bg`(조율 세션과 같은 권한 모드)로 띄우고 `SendMessage`의 `notify_when_idle`로 턴 종료 알림을 받아 결과를 판단하게 합니다. 사용자는 `claude attach <id>`로 worker 를 보고 끼어들 수 있고, worker 는 세션 간 메시지로 질문·결과를 보냅니다. Codex 멤버는 이전처럼 `codex -C`와 완료 파일로 넘기고, Orca 감독은 사용자가 원하거나 재시도·의존 관계가 필요할 때의 선택지가 되며 heartbeat 만 든 batch 는 보고하지 않습니다. 기존 workspace 는 `/harness-init` 재동기화로 반영됩니다.
### 업데이트 후 해야 할 일

- UI 계약(`ui-review`·`frontend-team`·`design-audit`)을 생성한 프로젝트는 `/harness-init --sync`로 `references/design-skills.md`를 받습니다.
- `/setup design`으로 `web-design-guidelines`·`emil-design-eng`·`design-system-patterns`를 받았다면 `design list`에서 `superseded`로 보입니다. 이제 내장이니 `/ai-harness:setup design`에서 지우세요(`design remove --tool both <이름>`). 직접 고친 사본은 `--force`가 필요하고, 직접 둔 같은 이름 폴더는 건드리지 않고 `design list`의 `conflict`로 알립니다 — 필요하면 직접 정리하세요.
- UI 계약을 생성한 프로젝트는 `/harness-init --sync`로 `ui-review/references/web-interface-guidelines.md`를 받습니다.
- 네이티브 UI 검토(`native-ui`)를 생성한 프로젝트는 다음 `/harness-init --sync`에서 `native-ui/SKILL.md`와 계약 사본 `references/ui-review-contract.md` 갱신이 한 번 뜹니다. 계약 사본의 지도 링크는 웹 전용이라 네이티브에는 지도를 배포하지 않습니다.

### 버그 수정

- **`/harness-update`가 매번 최신 릴리스를 조회합니다** — 확인용 `check-update.sh status`도 24시간 캐시 기한 안이면 조회를 건너뛰어, 캐시가 생긴 뒤 나온 릴리스가 있어도 "최신 상태"라고 답했습니다. 이제 `status`는 캐시 기한과 무관하게 조회하고(실패 백오프 중이면 캐시를 씀), 세션 시작 알림과 정기 `refresh`는 그대로 24시간 캐시를 지킵니다.

## v0.53.1 (2026-11-03)
### 버그 수정

- **자동 수정 검증이 배포를 확인한 실행에서 바로 관찰을 시작합니다** — 배포 반영 시각을 판정 기준 시각이 아니라 `git fetch` 뒤 시계로 기록해, 그 사이 초가 넘어가면 `grace_hours: 0`이어도 그 실행에서는 관찰 기한(`verify_until`)이 잡히지 않고 다음 정기 실행으로 미뤄졌습니다. 테스트도 같은 이유로 간헐적으로 실패했습니다.
- **자동 sync가 러너 같은 큰 템플릿 파일도 옮깁니다** — 무인 sync는 셸 복사가 막혀 있어 템플릿을 Read 후 Write로 옮겨 적어야 했고, 1천 줄이 넘는 `workflow-driver.sh`는 옮겨 적다 틀어질까 봐 건너뛰었습니다. 그래서 0.47~0.50 자동 sync 대부분이 일부 적용으로 끝났고, 러너를 부르는 진입점·그래프도 함께 보류되거나 러너 없이 대화 안에서 그래프를 따르는 상태로 남았습니다. 이제 카탈로그의 `mode:"copy"` 항목은 `scripts/place-managed-file.sh`가 템플릿을 바이트 그대로 복사하고 실행 비트도 맞춥니다. 경로는 플러그인 카탈로그의 copy 항목만 받고, 원본은 카탈로그가 정하며, 프로젝트 밖으로 나가는 심볼릭 링크와 링크 대상은 거부합니다. 하나라도 거부되면 아무것도 쓰지 않습니다. (#199)
- **자동 sync PR이 저장소마다 쌓이지 않습니다** — 일부 적용이면 `harness_version`을 올리지 않아, 다음 플러그인 버전 sync가 같은 파일로 새 PR을 또 열었습니다(실측: 한 사내 저장소에 0.43.1·0.47.0·0.49.0 sync PR 3개가 동시에 열림. 같은 파일을 고쳐 함께 병합할 수 없음). 이제 새 sync PR이 열리면 같은 저장소의 이전 sync PR 중 아무도 손대지 않은 열린 PR을 새 PR 링크와 함께 닫고 `runs.jsonl`에 `superseded`로 남깁니다. 사람이 코멘트·리뷰·승인을 남긴 옛 sync PR이 열려 있으면 새 sync를 띄우지 않고 `sync_pr_in_review`로 건너뛰며, PR 상태를 읽지 못하면 `sync_pr_status_unknown`으로 기다립니다. 닫는 대상은 새 PR과 같은 저장소의 PR뿐이고, 새 PR이 열려 있음을 확인한 뒤에만 닫습니다. `open-pr.sh`에 `--decline`이 생겼고, `--status`는 코멘트·리뷰·승인 수(`activity`, GitHub는 봇 제외)를 함께 냅니다. (#200)

## v0.53.0 (2026-11-03)
### 새 기능

- **하네스 도입 효과 리포트 `/harness-impact`** — 하네스를 쓰고 무엇이 나아졌는지 볼 방법이 없었습니다. `/metrics`는 지금부터 거슬러 올라가는 기간만 집계해 설치일 기준 비교가 안 됐고, 사용량 조회 전용이라 "하네스 효과 보여줘" 같은 요청이 닿지 않았습니다. 새 Skill은 설치일(`harness.json`의 `initialized` → `AGENTS.md` 첫 커밋 → `--at`) 직전 기간과 최근 기간을 같은 길이로 비교해, 같은 지적을 다시 하게 된 횟수(LLM 세션 정리의 교정을 에이전트가 같은 내용끼리 묶음)·하네스가 막은 위험한 수정·작업당 턴·툴 오류·선택 시 재작업 PR 비율과, 그 사이 harvest·자동 적용이 배운 규칙을 오프라인 HTML 리포트 한 파일(`~/.ai-harness/reports/`)로 엽니다. 주간 추이에는 설치일 선이 그어집니다. 설치 전 기록 없음·표본 적음·LLM 정리 부족·모델 구성 변화는 경고로 함께 보이고, 토큰 총량과 절약 시간은 헤드라인에 쓰지 않습니다. 이슈 키로 세션을 묶어 "이슈 1건을 끝내는 데 입력한 프롬프트"도 비교합니다. 세션당 턴은 작업 크기에 따라 늘 수 있어 좋고 나쁨을 칠하지 않습니다. 설치 30일 뒤 세션 시작 때 프로젝트마다 한 번 안내합니다(`HM_IMPACT_HINT=0`으로 끔). (#197)
- **통제 실험 `scripts/ab.sh` (`/harness-impact --ab`)** — 실제 사용 기록 비교는 같은 기간의 작업 종류·모델 변화가 섞여 원인을 말할 수 없습니다. 같은 요청을 같은 합성 저장소에서 하네스 파일이 있을 때와 없을 때 실제 에이전트(`claude -p`)로 돌리고 숨긴 검사(기본 동작·하네스 문서에만 있는 프로젝트 규칙·컨벤션·테스트 추가)로 채점해, 리포트에 과제별 통과율·놓친 검사·하네스 없을 때의 diff를 싣습니다. 실행 전 규모를 보여주고 확인을 받으며, 비용 상한(`--max-cost`, 기본 $10)에서 멈추고, 실험 세션은 사용 기록에 섞이지 않습니다. Claude Code 전용입니다. `claude plugin eval --ablation`은 작업 폴더의 CLAUDE.md를 로드하지 않아 프로젝트 하네스 효과를 잴 수 없어 쓰지 않았습니다. (#197)
- **`stats.sh --since/--until`** — 날짜 구간으로 집계합니다. `--until` 날짜는 포함하지 않습니다. `/metrics`도 날짜 구간 요청에 씁니다. (#197)

## v0.52.0 (2026-11-03)
### 새 기능

- **`git_policy: "merge"` — 사람이 정한 조건으로 병합하고 병합 후 검증까지 합니다** — 지금까지 워크플로는 PR과 원격 CI까지만 했고, 승인 → 병합 → 배포 확인은 사람이 매번 직접 했습니다. 새 정책을 고르면 `/harness-init` 인터뷰에서 병합 조건(`human_approval`·`remote_ci`·`no_conflict`·`not_draft`, 승인 수)·병합 방식·병합 후 검증(`target_ci`·`deploy`·`smoke`와 그 명령, `monitor`)을 사람이 고르고 manifest `merge_policy`에 남깁니다. 기능·버그 그래프에 `merge`·`post_merge_verify` 노드가 생겼습니다. 러너가 원격 CI 뒤 PR 호스트(GitHub `gh`, Bitbucket Cloud REST)에서 PR 상태를 직접 읽어 조건을 판정하고(지금 head에 대한, 작성자가 아닌 리뷰어의 승인만 셉니다), 모두 맞으면 head를 고정해 병합합니다. 아직 안 맞는 조건은 exit 30으로 기다리고 `resume`이 다시 보며, 변경 요청·충돌·head 이동은 사람에게 넘깁니다. 병합 후 검증이 실패해도 되돌리지 않고 되돌리는 방법을 안내합니다. `monitor`는 고친 운영 에러(`start --monitor-error`)를 `/autofix` 재발 추적에 올리는 데까지 하고, 해결·재발 판정은 관찰 창이 길어 `/autofix`의 정기 검증이 이어 합니다. 무인 실행과 `merge` 노드가 없는 옛 그래프는 병합하지 않습니다. (#176)

### 버그 수정

- **workspace 멤버 하네스를 원격 기준 브랜치에서 읽습니다** — `workspace-scan.sh`가 멤버 작업 트리의 `harness.json`만 읽어, 체크아웃이 뒤처진 멤버는 원격에 하네스가 있어도 `harness:false`로 기록됐습니다. 이제 원격 기준 브랜치의 manifest를 먼저 읽고 없을 때만 작업 트리로 폴백하며, `--fetch`로 멤버별 `git fetch origin`을 먼저 합니다. 기준은 origin 기본 브랜치이고, 통합 브랜치(`develop` 등)를 쓰는 workspace는 `--base <branch>`로 지정하면 manifest `base_branch`에 남습니다. 멤버마다 `manifest_ref`·`base_ref`·`behind`가 붙습니다. 워킹트리는 건드리지 않습니다. (#194)
- **디자인 채점이 규칙 문서의 절을 못 찾아 축을 통째로 비우지 않습니다** — v0.51.0의 `design-audit`는 축에 대응하는 절이 없으면 바로 "미확인"으로 두어, 절 이름이 다른 기존 규칙 문서나 `## 레이아웃 (Layout)`처럼 번역을 붙인 제목에서 축이 채점되지 않을 수 있었습니다. 이제 `## 디자인 점검`의 대응 → 필수 절 이름(괄호 부가 표기 무시) → 목차 순서로 찾고, 모두 실패한 축만 미확인으로 둡니다. 프론트 팀 구성 없이 디자인 채점만 골라도 manifest에 `design-system`을 기록합니다. (#185)

## v0.51.0 (2026-11-02)
### 새 기능

- **소개·랜딩 페이지 제작 Skill `/landing-page`** — "소개 페이지·랜딩 만들어줘" 요청에 쓸 지침이 없어, 개인 PC에 깔린 디자인 스킬에 따라 결과 품질과 안전 수준(감소 모션, 스크립트 실패 시 숨은 콘텐츠, 기억으로 재현한 외부 코드)이 세션마다 달랐습니다. 이제 플러그인 전역 Skill이 브리프 → 방향 후보 → 레이아웃·타이포(한글 포함) → 모션 → 외부 코드 → 브라우저 검증(1440/768/390, JS 끔·감소 모션, SEO·OG, 성능 예산, 접근성 세부) 순서로 진행합니다. 저장소 디자인 시스템이 있으면 항상 그 값을 우선하고, 시안이 있으면 허용 오차·차이 분류·질문 한도를 정한 시안 처리 규칙(`design-handoff.md`)으로 토큰과 대조합니다. 프로젝트에 파일을 깔지 않아 하네스 없는 저장소에서도 동작하고, `.ai-harness/workflows/landing-page.md`가 있으면 그 내용을 우선합니다. 업무 화면과 디자인 시스템 생성 요청에는 걸리지 않습니다. (#184)
- **디자인 시스템을 만드는 전역 Skill `/design-system-builder`** — `design-audit`·`fe-designer`는 프로젝트의 디자인 규칙 문서를 기준으로 채점하지만 그 문서를 만드는 지침이 없어, 축 A(화면 분류·골격)·D(형제 목록)·E(문구)를 채울 절차가 어디에도 없었습니다. 새 Skill은 기존 코드 추출(같은 의도로 3회 이상 쓰인 값만 토큰화, 기존 이름 유지)·새로 설계(질문 라운드당 3개 이하, 추천 기본값 제시)·시안 추출(결함 값을 빼고 확인 전까지 draft)로 디자인 규칙 문서, 스택에 맞는 토큰 파일(CSS 변수·Tailwind v3/v4·theme.ts·Flutter·Compose·SwiftUI, 여러 플랫폼이면 DTCG), 3회 이상 반복된 공통 컴포넌트, 기준 화면(서버 렌더링은 예시 페이지, React는 Storybook)을 만듭니다. 규칙 문서의 필수 절(`## 레이아웃`·`## 색과 상태`·`## 컴포넌트`·`## 형제 목록`·`## 문구` 등)이 `design-audit` 다섯 축과 1:1로 대응하고, `design-audit`도 같은 절 이름을 읽습니다. 하네스가 없는 저장소에서도 동작하며, 기존 규칙 문서는 덮어쓰지 않고 refresh/merge를 묻고, `.ai-harness/docs/frontend.md`·`ui.md`는 diff를 보여 승인받은 뒤에만 고칩니다. 팔레트·폰트 데이터셋은 넣지 않고 생성 절차만 둡니다. (#185)
- **시안 처리 규칙을 업무 화면에도 씁니다** — 시안(Figma·이미지·HTML·영상)을 받은 업무 화면 작업에는 규칙이 없어, 시안의 새 값이 조용히 기존 토큰으로 뭉개지거나 위계를 깨는 시안이 조용히 뒤집혀 사용자가 무엇이 바뀌었는지 몰랐습니다. `/landing-page`의 `design-handoff.md`를 `ui-review`(와 프론트 팀 구성이면 `frontend-team`)에 같은 내용으로 넣었습니다(테스트가 바이트 일치를 검사). 구현 전 시안 값을 토큰과 대조해 허용 오차 안이면 토큰으로 맞추고 목록으로 보고하며, 새 값·새 패턴은 추천 기본값과 함께 화면당 한 번(최대 3~5개) 묻고, 무인 실행이면 디자인 시스템 기본값으로 가서 PR "결정 사항"에 남깁니다. `ui-review` 3단계는 시안이 있으면 같은 상태·뷰포트·테마로 나란히 캡처해 차이를 일치·조정·누락·상충·승인 없이 추가로 나누고(누락·상충은 주요 후보), Brief의 화면 검증 시나리오에는 시안 출처 칸이 생겼습니다. (#186)
- **네이티브 앱 감지와 `native-ui` 검토** — `/harness-init`이 React Native를 `react` 때문에 웹 프론트로 잡아 브라우저 전제 화면 검토가 늘 미검증으로 끝났고, Flutter·iOS·Android는 감지하지 못했습니다. 이제 `react-native`/`expo`, `pubspec.yaml`의 flutter, `*.xcodeproj`·`*.xcworkspace`·`Podfile`, `build.gradle(.kts)`의 `com.android.application`·`com.android.library` 플러그인을 stack `native`로 감지합니다(Spring Boot 같은 백엔드 Gradle은 제외, `react-native-web`이면 웹 stack과 함께). 새 `native-ui` Skill은 UI 검토 계약의 단계·판정·거짓 통과를 사본으로 공유하고, 시뮬레이터·에뮬레이터 렌더링, 네이티브 체크리스트(안전 영역·44pt/48dp·Dynamic Type/sp·다크·스크린리더·감소 모션·뒤로 가기·제스처 대안), 플랫폼 참조(iOS·Android·React Native·Flutter와 `xcrun simctl`·`adb` 캡처)만 더합니다. 그래프의 `ui_review` 노드는 이 Skill이 있으면 네이티브 화면을 시뮬레이터·에뮬레이터로 검증합니다. (#186)

### 동작 변경

- **서버 렌더링 저장소도 디자인 채점(`design-audit`)을 받습니다** — `design-system` stack이 "디자인 규칙 문서 + 스토리북"일 때만 생성돼, Flask/Jinja처럼 규칙 문서와 디자인 시스템 예시 페이지를 갖춘 저장소는 채점 루프를 받지 못했습니다. 이제 조건은 "디자인 규칙 문서 + 기준 화면(스토리북 또는 서버 렌더링 예시 페이지 등 실제로 열어 조작할 수 있는 화면)"이고, 프론트 팀 구성 없이도 고를 수 있습니다. 이때 `fe-designer` 페르소나는 만들지 않습니다 — 관리 파일 카탈로그의 `stack`이 배열이면 전부 있어야 생성되며, `fe-designer`는 `frontend-team`과 `design-system`을 둘 다 요구합니다. 기존 프론트 팀 구성 프로젝트의 생성물은 그대로입니다. (#185)
- **"시안은 기준이 아니다"를 "값은 토큰, 구조는 시안"으로 바꿨습니다** — 값의 권한은 토큰, 점수는 디자인 규칙 문서·형제 페이지라는 원래 취지는 그대로입니다. `fe-designer`는 시안이 있으면 구현 전에 시안 처리 규칙으로 대조하고, 시안에서 뽑은 토큰 초안은 사용자가 확정하기 전까지 규칙 문서가 아니라 보고·PR에만 둡니다. `fe-implementer`는 토큰에 없는 값을 질문과 추천 기본값으로 다룹니다. `fe-architect`는 위계를 깨는 시안을 조용히 뒤집지 않고 규칙 절을 근거로 묻습니다(무인이면 규칙대로 하고 PR에 기록). 대비·색 단독 상태·터치 영역을 어기는 시안은 강한 경고와 수정안으로 올리고, 무인이면 수정안을 적용한 뒤 원래 값을 보고합니다. `design-audit`는 축·배점·감점 단위를 그대로 두고, 시안과의 차이는 점수 밖 차이표로, 형제와 다른 시안 구조는 감점 대신 "규칙 결정 필요" 보류로, 색만으로 전한 상태는 축 B 판정 메모로 다룹니다. (#186)
- **UI 검토 체크리스트에 모션·접근성 수치를 더했습니다** — 체크리스트에 모션 항목이 없었고 대비·확대·리플로가 수치로 없었으며, 웹 터치 영역은 44px 하나뿐이었습니다(WCAG 2.2 하한은 24px). 이제 감소 모션을 실제로 켜고 렌더링해 이동만 사라지고 의미 있는 opacity·색 피드백이 남는지, 전환 중에도 조작되는지, 반복 애니메이션이 멈추는지, 깜빡임이 없는지 봅니다. 대비 4.5:1/3:1, 색 단독 상태 금지, 200% 확대·320px 리플로, 터치 24px 하한(주요)과 44px 권장(비주요), `aria-live` 상태 알림·`aria-describedby` 오류 연결, 입력 효율(`type`·`autocomplete`·`inputmode`·blur 검증), 빈 상태 유형과 로딩 문구(진행률 날조 금지), 401/403/404/429/500/오프라인 구분, 드래그 대안이 들어갔고, 보고 "환경"에는 증거 출처(에뮬레이션·합성 터치·실기기)를 적습니다. `fe-architect`의 모션 절에는 토큰이 없을 때의 기본 밴드(100–150 / 150–250 / 200–400ms, 업무 화면 500ms 이하), 퇴장≤진입, ease-in은 완전 퇴장에만, 업무 화면 bounce 없음, hover는 `(hover: hover) and (pointer: fine)`, stagger 상한이 생겼고 "다음 조작을 막는가"를 주요 기준으로 씁니다. (#186)

### 업데이트 후 해야 할 일

- 기존 프로젝트는 `/harness-init --sync`로 바뀐 `ui-review`·`frontend-team`·페르소나·`design-audit`와 새 `design-handoff.md`를 받습니다. 네이티브 앱 저장소는 sync 계획이 "네이티브 UI 검토 추가"를 선택지로 보여 주며, 고르면 `stacks`에 `native`가 들어갑니다. React Native 저장소가 예전 감지로 `frontend`·`ui`를 받았다면 웹 화면이 없을 때 빼는 것을 검토하세요.

### 버그 수정

- **workspace 인계 대기가 멈춘 worker 를 잡습니다** — Orca 감독 디스패치에서 worker 가 하위 에이전트를 기다리며 멈춰도 heartbeat 는 계속 와서, 조율 세션이 완료 신호만 기다리다 대기 상한을 거듭 소진했습니다. 이제 workspace AGENTS.md 의 인계 규칙이 heartbeat 를 진행 신호로 보지 않고, 10~15분마다 worker 터미널 출력 변화를 확인해 멈췄으면 터미널 입력으로 깨우도록 안내합니다. 기존 workspace 는 `/harness-init` 재동기화로 반영됩니다.

## v0.50.0 (2026-10-31)
### 새 기능

- **모니터링 기반 자동 버그 수정 `/autofix`** — 저장소 manifest에 `monitor`(Sentry·Datadog·저장소 안 어댑터)를 두고 `HM_AUTOFIX_AUTO=1`을 켜면, 정기 실행이 많이 난 운영 에러를 골라 작업 전용 worktree의 무인 에이전트에게 넘깁니다. 에이전트는 코드 버그인지 가리고 재현 테스트부터 만든 뒤 프로젝트 `fix-bug` 절차로 고쳐 draft PR을 엽니다. 이어서 LLM 없이 검증합니다: PR 병합 → 병합 커밋이 `deploy_branch`에 들어간 때를 배포로 보고 → 유예 뒤 관찰 창(수정 전 빈도로 3건이 나왔을 시간 이상) 동안 같은 시그니처가 다시 나오지 않으면 `resolved`, 나오면 `regressed`로 지난 PR과 재발 근거를 넘겨 다시 고칩니다(시그니처당 PR 2개까지, 넘으면 사람에게). 자격증명은 저장소에 두지 않고, 저장소 설정이 자격증명을 보낼 곳을 바꾸지 못합니다.
- **`/setup` — 기본 스킬을 골라 전역에 설치합니다** — Datadog·Sentry·Jira·Confluence를 curl로 다루는 범용 Skill 카탈로그(`catalog/`)를 추가했습니다. 플러그인 Skill로 넣으면 쓰지 않는 도구까지 모든 세션에 실리므로, `/setup`에서 고른 것만 `~/.claude/skills/`(Codex `~/.agents/skills/`)에 복사하고 필요한 환경변수가 있는지 점검합니다(값은 받지 않음). 설치한 사본은 해시로 추적해 손대지 않은 것만 플러그인 업데이트 때 SessionStart가 갱신하고, 직접 고친 사본과 원래 있던 같은 이름의 Skill은 건드리지 않습니다. 플러그인에는 설치 시점 hook이 없어 셋업이 자동으로 시작되지는 않으며, 설치 후 첫 세션과 카탈로그에 새 Skill이 추가될 때 한 번씩 안내합니다(`HM_SETUP_HINT=0`으로 끔). 토큰은 키마다 발급 주소·읽기 scope를 안내하고, 대화에 남지 않도록 별도 터미널의 숨김 입력(`setup.sh set`)으로 받아 저장한 뒤 읽기 전용 호출로 연결을 확인합니다(`setup.sh check`). 기본 프로젝트·Jira 커스텀 필드 ID·이슈 생성 필수 항목 같은 회사·팀 전용 값은 계정에서 선택지를 읽어 와(`setup.sh detect`) `~/.ai-harness/skills/<name>.md`에 저장하며, 카탈로그 Skill이 먼저 읽습니다.

### 업데이트 후 해야 할 일

- `/ai-harness:setup`을 실행해 쓰는 도구의 기본 스킬을 고릅니다. 이미 같은 이름의 개인 Skill(예: `~/.claude/skills/jira`)이 있으면 그대로 두며, 교체는 명시했을 때만 백업 후 합니다.

## v0.49.0 (2026-10-30)
### 버그 수정

- **서브에이전트 토큰이 집계에서 빠지던 문제** — Claude Code는 서브에이전트 대화를 `<세션>/subagents/agent-*.jsonl`에 따로 기록하는데 추출기가 메인 transcript만 읽었습니다. 위임을 많이 하는 워크플로일수록 사용량이 적게 잡혔습니다. 이제 부모 세션의 `agent_tok_in`·`agent_tok_out`·`agent_cache_read`·`agent_cache_write`로 합산하고 `/metrics`가 메인 토큰 옆에 보여줍니다.

- **Codex 입력 토큰이 캐시 읽기와 이중으로 잡히던 문제** — OpenAI usage의 `input_tokens`는 `cached_input_tokens`를 포함하는데 그대로 `in tok`에 넣어, Codex 위주 프로젝트의 입력이 수십억으로 부풀었습니다. 이제 캐시 제외 입력을 기록하고, 재추출되지 않는 예전 이벤트는 집계 때 맞춥니다.
- **서브에이전트만 갱신된 세션이 다시 추출되지 않던 문제** — 백필이 메인 transcript 수정 시각만 봐서, 백그라운드 서브에이전트가 메인보다 늦게 끝나면 그 토큰이 빠진 채 남았습니다.

### 새 기능

- **컨텍스트 사용 지표** — `/metrics`와 `/metrics session`이 세션의 컨텍스트를 어떻게 썼는지 보여줍니다: 시작 크기(첫 호출 입력 — 시스템 프롬프트·툴 정의와 첫 턴에 실리는 스킬·에이전트 목록·메모리·MCP 안내)·최대·마지막, 툴별 결과 크기, 하네스 docs가 읽힐 때 컨텍스트에 실은 크기(합계·1회당). 크기는 결과 본문의 UTF-8 바이트/4로 낸 추정입니다. 고정 오버헤드가 커진 프로젝트, 1회당 큰 문서(분할 후보), 컨텍스트를 채우는 툴을 근거 수치로 찾을 수 있습니다. Codex 세션은 시작·최대·마지막과 창 대비 %까지 수집하고, 툴 결과·docs 크기는 Claude 세션만 수집합니다.
- **화면이 바뀌는 변경은 실제로 렌더링·조작해 검증합니다** — 코드 리뷰와 브라우저 테스트를 통과한 승인 대기 화면에서 `반려하기`가 펼침 표시 없는 `<summary>`라 일반 텍스트처럼 보였습니다. 테스트는 텍스트로 찾아 클릭했고, 검토 기록·스크린샷·해시 게이트도 이를 걸러내지 못했습니다. 새 UI 검토 계약(`ui-review` Skill·체크리스트·`ui-review-graph.json`)은 요청 분석 → 디자인 시스템 확인 → 디자인 시스템 검토 → 기본·접힌 상태·키보드·모바일·테마를 실제로 조작하는 UX 검토 → 수정·재검증 → 근거·한계 보고를 요구하고, 클릭 성공·클래스 존재·스크린샷 파일을 통과 근거로 쓰지 않습니다. 기능·버그·리뷰 그래프에는 선택 노드 `ui_review`가 생겼습니다. Brief가 `화면 검증 시나리오`를 내면 코드 리뷰 뒤 이 노드가 작업 트리를 바꾸지 않고 화면을 검증하고, 주요 문제는 repair → 재리뷰 → `ui_review`로 다시 돌며, 검증하지 못하면 done이 아니라 "구현 완료, 화면 미검증"으로 사람에게 넘깁니다. 기능 러너는 이 노드에 앱·브라우저 실행을 허용하되 캡처는 그 시도의 증거 디렉터리에만 쓰게 하고, 시나리오마다 조작 기록이 없거나 미검증 항목이 남은 `verified`는 미검증으로 봅니다. Brief가 화면 변경을 놓쳐도 템플릿·스타일·컴포넌트 파일이 바뀌었으면 그 화면을 검증하고, `ui_review` 노드가 없는 옛 그래프에서는 화면 변경을 done으로 끝내지 않습니다. `/harness-init`은 프론트 패키지뿐 아니라 서버 렌더링 템플릿(Jinja·Thymeleaf·JSP·ERB 등)도 UI로 감지해 stack `ui`로 생성하며, 프로젝트 디자인 규칙이 계약보다, 계약이 외부 디자인 Skill보다 우선합니다. (#150)
- **버그 수정·변경 검토도 그래프 러너로 실행합니다** — 그래프 러너는 기능 개발만 실행했고, 버그 수정과 검토는 Claude Dynamic Workflow 사본(`.claude/workflows/*.js`)이 아니면 모델이 대화 안에서 그래프를 따랐습니다. 두 방식은 강제 수준이 달라 JS 사본은 화면 검증 캡처를 저장소 밖에 두라고만 지시하고 파일이 실제로 있는지 확인하지 못했습니다. 이제 러너 하나(`.ai-harness/workflows/workflow-driver.sh --workflow feature|bug-fix|review`)가 세 그래프를 Codex·Claude 모두 같은 게이트로 실행합니다. bug-fix는 triage → reproduce(명령 실행 가능, 작업 트리 불변, 근거 없는 "재현됨"은 사람에게) → Bug Fix Brief 승인 → regression → fix → 러너가 직접 실행하는 verify → review → ui_review → publish → remote_ci로, review는 scope → inspect → classify로 가고 blocking finding의 수리는 사용자가 대화에 `승인`을 입력한 뒤(또는 `approval: auto`)에만 시작해 커밋하지 않고 남깁니다. 화면 검증 캡처는 세 워크플로 모두 실행 디렉터리의 `ui-review-<시도>/`에 남고 러너가 파일이 있는지 확인합니다. review 그래프에는 검증 실패 엣지(`verify → repair`)를 더했습니다 — 없던 탓에 수리 뒤 검증이 실패하면 갈 곳이 없었습니다. review의 수리 동의는 보여 준 finding에 묶여, 재검토에서 범위 밖 finding이 나오면 다시 묻습니다. 예전 경로 `implement-feature-driver.sh`는 `--workflow feature`로 넘기는 호환 진입점으로 남고, Dynamic Workflow 사본은 더 생성하지 않습니다. (#154)

## v0.48.0 (2026-10-30)
### 새 기능

- **통합 테스트를 단건으로 못 돌리는 안내를 찾아냅니다** — `test`가 `integration` 태그를 빼고 `integrationTest`가 그 태그만 돌리는 저장소에서, 워크플로·페르소나·docs가 단건 실행을 `./gradlew test --tests`로만 안내해 통합 테스트를 고친 에이전트가 "No tests found"를 보거나 엉뚱한 통과로 완료를 보고할 수 있었습니다(외부 하네스 진단에서 사내 백엔드 3개 저장소 공통으로 지적). `docs-drift.sh`가 Gradle 태스크별 태그 필터와 게이트 연결(`dependsOn`·`executionData`)을 읽어 `targeted_command_gaps`(문서:줄 · 빠진 태그 · 대신 쓸 태스크)로 보고하고, `/harness-init --sync`가 "보호 파일 후속 조치" 표에 싣습니다. 새로 생성하는 워크플로 본문은 단위·통합 단건 명령을 나눠 적습니다.

### 버그 수정

- **프론트 템플릿이 프로젝트의 커버리지 게이트와 충돌하던 문제** — `frontend-testing` 스킬과 `fe-implementer`·`fe-architect` 페르소나가 "커버리지 목표는 두지 않는다"고 단정해, 초기 셋팅으로 로직 계층 100% 게이트(`coverageGate.json`·vitest `thresholds`)를 깐 저장소에서 에이전트가 `test:ci`를 건너뛸 근거가 됐습니다(외부 하네스 진단에서 사내 웹 저장소 지적, 다른 웹 저장소도 같은 게이트). 이제 커버리지 목표·대상은 프로젝트 초기 셋팅(`testing.md`)을 따르고, 대상 파일을 바꾸면 커버리지까지 재는 명령을 돌리게 합니다. 숫자를 채우려는 단언 없는 테스트는 여전히 쓰지 않습니다.
- **JS 모노레포에서 drift 리포트가 있는 스크립트를 stale로 올리던 문제** — `package.json`을 한 단계 아래까지만 읽어 `apps/<pkg>`·`packages/<pkg>`의 스크립트를 못 봤고, `pnpm --filter x exec tsc`의 바이너리와 `yarn web test:ci` 같은 루트 별칭 경유 호출을 스크립트로 잘못 읽었습니다(실측: 사내 웹 저장소 두 곳의 stale 4건·1건 전부 오탐). 이제 워크스페이스 `package.json`까지 읽되 사실로는 검증 스크립트(test·lint·coverage·type 등)만 올리고, `exec`·`dlx` 뒤는 건너뛰며, 호출의 둘째 토큰도 문서화된 것으로 봅니다.

### 업데이트 후 해야 할 일

- Gradle 저장소에서 `/harness-init --sync`를 돌려 `targeted_command_gaps` 행을 확인하고, 해당 문서의 단건 실행 안내에 `./gradlew integrationTest --tests <pattern>`을 더합니다(보호 파일이라 자동으로 고치지 않습니다).
- 프론트 저장소에서 `/harness-init --sync --apply`로 `frontend-testing` 스킬과 프론트 팀 페르소나를 갱신합니다.

## v0.47.0 (2026-10-29)
### 개선

- **harvest 개선안 독립 검토(리뷰 루프)** — 개선안을 반영하기 전에 읽기 전용 검토 에이전트 `harvest-reviewer`가 쓴 쪽의 추론 없이 개선안·인용 근거·저장소 파일만 보고 판정합니다: 문구가 근거보다 넓은지, 근거가 주장을 뒷받침하는지, 기존 규칙·문서와 충돌하는지, 브랜치·제목이 저장소 규칙에 맞는지. `revise`면 고쳐서 새 검토자에게 다시 넘기고(최대 2회), 통과하지 못한 개선안은 뺍니다. 프로젝트는 커밋 전 `git diff`를, workspace·전역은 `auto-apply.sh apply` 전 규칙 문구를 검토하며, 결과는 PR 본문 `## 독립 검토` 절에 남습니다. 자동 harvest가 도달 불가 분기 1건 근거로 "테스트로 닿지 않는 방어 분기는 production에서 걷어낸다"를 draft PR에 그대로 올린 일이 계기입니다.
- **이슈 없는 하네스 PR의 브랜치·제목** — 저장소 규칙이 이슈 키를 요구하면 harvest가 새 이슈를 만들거나 멈추지 않고 `git log`의 무이슈 관례 키(예: `NJ-00000`)로 브랜치(`feature/NJ-00000-<요약>`)·커밋·PR 제목을 만듭니다. 관례 키가 없을 때만 사람에게 넘깁니다.

## v0.46.0 (2026-10-29)
### 새 기능

- **재작업 비율 `scripts/rework.sh`** — git 머지 기록만으로 "머지 뒤 N일(기본 7) 안에 같은 이슈 키로 새 PR 작업이 시작된 비율"을 잽니다. Bitbucket(`Merged in … (pull request #N)`)·GitHub(`Merge pull request #N from …`, 스쿼시 `(#N)`) 머지 제목을 읽고, 후속 PR의 시작을 가장 이른 커밋 시각으로 판단해 원본 머지 전에 시작한 분할 PR은 세지 않습니다. 여러 저장소·작성자 필터·제외 키를 받고, window가 안 끝난 PR은 분모에서 뺍니다. `/metrics`에 `rework`를 붙이거나 재작업 비율을 물으면 함께 보고합니다.

### 동작 변경

- **프론트 팀 역할의 Codex toml은 본문을 복사하지 않고 Claude 페르소나를 가리킨다** — 본문 사본은 sync가 md만 갱신해 Codex 쪽이 낡았습니다. `developer_instructions`는 `.claude/agents/<role>.md`를 읽으라는 지시만 담습니다.

## v0.45.0 (2026-10-29)
### 새 기능

- **프론트 팀 역할 세트(`frontend-team`)** — 프론트엔드 저장소에서 `/harness-init`의 프론트 판단 Skill 하위 선택으로 `프론트 팀 구성`을 고르면, 범용 developer·reviewer·test-engineer 대신 `fe-architect`(구조·추상화·UX 디테일·모션·코드 리뷰)·`fe-implementer`(요구사항 충족·API 연동, 이슈 항목 하나 = 커밋 하나)를 만들고, 산출물이 생기는 자리로 담당을 가르는 `frontend-team` 라우터 스킬이 "다음 담당" 체인을 조율합니다. 디자인 규칙 문서와 스토리북 UI 패키지가 있으면 `fe-designer`와 다섯 축 채점 스킬 `design-audit`도 생성합니다. 페르소나 본문은 고정 템플릿이라 sync로 갱신되고, 경로·검증 명령·토큰 체계 같은 프로젝트 사실은 `.ai-harness/docs/frontend.md`의 `## 팀 역할`·`## 디자인 점검` 절에서 읽습니다. 실제 프론트 팀이 운영하던 역할 분담을 범용 원칙만 남겨 옮긴 것입니다.
- **역할 매핑 `source: "stack"`** — manifest `roles`가 슬롯을 기존 에이전트뿐 아니라 스택 역할 세트에도 넘길 수 있습니다. 넘긴 슬롯의 범용 페르소나는 sync plan이 `orphaned`(`role_adopted`)로 올리고, 세트 페르소나 파일이 사라지면 `workflow-contract`가 `role_agent_missing`으로 잡습니다.

## v0.44.0 (2026-10-29)
### 버그 수정

- **LLM 세션 정리가 2026-10-12부터 빈 입력으로 돌던 문제** — 정리 호출을 시간 제한 래퍼(`hm_run_with_timeout`)로 감싸면서 모델을 백그라운드로 띄웠는데, 스크립트의 백그라운드 명령은 표준입력이 `/dev/null`로 바뀝니다. 모델은 세션 기록 없이 "findings를 뽑아라"만 받아 매번 빈 결과를 돌려줬습니다(실측: Claude 세션 정리 187건 중 166건이 세션당 $0.0003·findings 0건, 위임 완료를 모른다는 같은 지적 3회를 모두 놓침). 래퍼가 표준입력을 그대로 넘기고, 그때 만든 빈 정리는 다시 정리합니다.

### 동작 변경

- **사용자 교정을 문구 규칙 대신 LLM 정리로만 판정** — "아니…"로 시작하는 발화(`correction_mark`)와 "안 되"·"이상해" 같은 단어(`correction_candidate`)로 교정을 줍던 규칙을 없앴습니다. 표현이 조금만 달라도 놓쳤습니다("다 된거아니야? 왜 자꾸 모르지?"). 큐의 교정 수(`corrections`)는 LLM 정리의 `correction` finding(medium 이상)을 세고, `/metrics`의 교정 마크 비율·목록과 `/harvest`의 교정 후보 판정 단계는 빠집니다. 자동 개선의 효과 판정(`auto-apply.sh effect`)은 오류 발췌와 LLM 정리 문구로 합니다.

### 업데이트 후 해야 할 일

- 교정 신호를 계속 받으려면 `~/.ai-harness/config`에 `HM_DIGEST=1`을 둡니다. 꺼져 있으면 교정 신호가 없습니다.

## v0.43.2 (2026-10-29)
### 버그 수정

- **자동 sync·자동 harvest가 `.claude/` 아래 파일을 쓰지 못하던 문제** — Claude Code는 `.claude/`를 보호 경로로 두어 `acceptEdits`나 명시 허용 규칙으로도 Write/Edit를 열어 주지 않고, 무인 실행에는 승인할 사람이 없어 항상 거부됩니다(실측: 사내 저장소 자동 sync가 그래프 3개만 갱신하고 `.claude/commands`·`.claude/workflows` 6개와 새 러너를 못 씀). 이제 내용을 저장소 안 임시 경로에 쓴 뒤 `scripts/place-claude-file.sh`가 옮깁니다. 대상은 commands·agents·workflows·skills뿐이고 settings·hook과 저장소 밖 원본은 거부합니다.
- **일부만 적용한 자동 sync가 완료로 기록되던 문제** — 쓰지 못한 파일이 있어도 `harness_version`을 올려 다음 sync가 나머지를 다시 잡지 않았고 결과도 `improved`였습니다. 이제 쓴 파일만 `harness-sync-state.sh record --keep-version`으로 기록하고 결과를 `partial`로 남깁니다.

## v0.43.1 (2026-10-29)
### 버그 수정

- **자동 sync·자동 harvest가 저장소 파일을 고치지 못하던 문제** — 무인 실행의 작업 worktree를 데이터 디렉터리(`~/.ai-harness/harvest-auto/worktrees`) 안에 만들었는데, v0.35.1부터 무인 에이전트는 데이터 디렉터리 쓰기가 막혀(config·shim 보호) worktree 안의 `.ai-harness/`·`.claude/` 등 어떤 파일도 쓸 수 없었습니다(실측: 자동 sync 3건 모두 쓰기 거부로 `left_for_user`, 프로젝트 harvest는 개선을 적용할 수 없는 상태). 이제 worktree를 `~/.cache/ai-harness/worktrees`(`XDG_CACHE_HOME` 또는 `HM_AUTO_WORKTREE_DIR`로 변경, 데이터 디렉터리 안을 가리키면 기본값)에 둡니다.
- **무인 실행이 끝난 뒤 프로세스가 CPU 100%로 며칠씩 멈추던 문제** — macOS 기본 `/bin/bash` 3.2는 단일 명령의 `read … < <(…)`가 연 파일 디스크립터를 닫지 않습니다. 실행 뒤 연쇄 sweep이 batch 저장소를 찾으며 이벤트 파일마다 이 형태로 읽어, fd 한도(256)에 닿은 하위 셸이 무한히 돌았습니다(실측 2건: 3일·22시간, fd 3~256이 모두 파이프). 한 줄 읽기를 here-string으로 바꾸고, 같은 형태가 다시 들어오지 않게 테스트로 막습니다.

## v0.43.0 (2026-10-25)
### 새 기능

- **정기 실행 기록 `~/.ai-harness/logs/schedule.jsonl`** — 정기 실행이 LLM 단계를 돌렸는지, 넘겼다면 이유(`never_idle`·`usage_backoff`·`run_in_flight`)를 회차마다 한 줄 남깁니다(최근 200줄). worker 출력을 버려 지금까지는 왜 안 돌았는지 알 방법이 없었습니다.

### 버그 수정

- **세션 탭을 열어 두면 자동 harvest·sync·정리가 돌지 않던 문제** — 사용자가 쉬는지를 대화 기록 파일의 수정 시각으로 판정했는데, 열려 있는 Claude 세션은 쉬는 동안에도 시각 없는 줄(`last-prompt`·`cost-state`)을 덧붙입니다. 세션 탭이 여럿이면 하루 내내 작업 중으로 보여 LLM 단계가 대기 상한(4시간)까지 기다리다 넘어갔고(실측: 1시간 넘게 쉰 구간이 있었는데 10-22 02시 이후 하루 넘게 한 번도 안 돎), 뒤처진 저장소 7곳의 자동 sync도 시작되지 않았습니다. 이제 수정 시각으로 후보만 좁히고 기록 끝부분의 마지막 `timestamp`로 판정합니다.

### 동작 변경

- **workspace 세션은 인계한 멤버 세션의 완료를 기다립니다** — 인계를 감독 없는 터미널 실행으로만 띄워, 멤버 세션이 PR을 만들고 끝나도 조율 세션이 몰랐습니다(사용자가 물은 뒤에야 터미널을 읽어 확인). 이제 workspace AGENTS.md Preflight ③과 편집 가드 안내는 터미널 매니저가 감독 디스패치를 지원하면 그것으로 넘기고 완료 신호를 기다리게 합니다(Orca: `orca orchestration worker-start` → `check --wait --types worker_done,escalation,question`, 타임아웃이면 다시 건다). 감독 방식이 없으면(일반 터미널·`codex`) 인계 프롬프트에 완료 파일(workspace `.ai-harness/handoffs/<인계 이름>.done.md` — 결과·PR 링크·원격 CI 상태)을 지시하고 그 파일을 기다립니다. 이 장치 없이 "끝나면 알려 주겠다"고 하지 않습니다. (#147)
- **PR을 연 것만으로 완료가 아닙니다 — 원격 PR CI 결과까지 봅니다** — 위임 세션이 로컬 CI 동등 검증을 통과시키고 PR을 연 뒤 완료로 보고했지만 원격 CI는 실패했습니다(리눅스 CI의 시각 정밀도 차이라 맥 로컬에선 재현 안 됨). `feature-delivery-graph.json`·`bug-fix-graph.json`에 `publish` 뒤 `remote_ci` 노드를 더했습니다: push한 커밋의 원격 CI가 끝날 때까지 프로젝트 PR·CI 도구로 보고, 실패면 같은 수리 루프(`limits.max_repair_attempts`)로 고쳐 일반 push 후 다시 봅니다. 저장소에 원격 CI가 없으면 그렇다고 밝히고 끝나며, 볼 수단이 없으면 done이 아니라 "원격 CI 미확인"으로 사람에게 넘깁니다. 기능 러너(`implement-feature-driver.sh`)는 이 노드를 실행해 세션이 보고한 결과가 push한 커밋의 것인지 확인하고, CI가 아직 돌면 exit 30으로 멈춰 `resume`이 다시 봅니다. 미확인은 exit 20입니다. (#147)

### 업데이트 후 해야 할 일

- 화면이 있는 저장소에서 UI 검토 계약을 쓰려면 `/harness-init --sync`(또는 `--reconfigure`)에서 "UI 검토 계약 추가"를 고릅니다. 기존 프로젝트에는 자동으로 켜지지 않습니다. 켜면 `.ai-harness/docs/ui.md`에 앱 실행·로그인·지원 테마·기준 화면을 실측으로 채웁니다 — 비어 있으면 `ui_review`가 미검증을 보고합니다. 그래프만 갱신하고 계약을 켜지 않아도 `ui_review` 노드는 내장 지침으로 동작합니다.
- workspace에서 `/harness-init --sync --apply`로 AGENTS.md Preflight ③ diff(완료 신호 대기)를 받아 승인합니다.
- 각 멤버 저장소에서 `/harness-init --sync --apply`로 `feature-delivery-graph.json`·`bug-fix-graph.json`·러너·`/implement-feature`·`/fix-bug` 진입점을 갱신합니다. 프로젝트 워크플로 본문(`implement-feature.md`)에 원격 CI 확인 수단(예: `gh pr checks <PR> --watch`, Bitbucket pipeline 상태 조회)이 없으면 적어 둡니다 — `remote_ci` 노드가 이 사실을 씁니다. 그래프를 갱신하지 않은 저장소는 이전처럼 publish에서 끝나고, 러너 결과에 "remote CI: unverified"가 붙습니다.

## v0.42.0 (2026-10-21)
### 새 기능

- **기능 러너가 도는 동안 진행이 보입니다** — `implement-feature-driver.sh`가 Claude 세션을 `--output-format json`으로 띄워 세션이 끝나기 전엔 출력이 0바이트였고, 노드 하나가 몇 분 도는 동안 무엇을 읽고 고치는지 알 수 없었습니다. 이제 Claude 세션은 stream-json으로 돌고 도구 호출마다 `deliver · Edit src/app.ts` 한 줄을 stderr(`[implement-feature]` 접두)와 실행 디렉터리의 `progress.log`(시각 접두)에 남깁니다. 노드 전환도 같이 남고, Bash는 명령 대신 description(없으면 실행어 이름)만, Write·Edit 본문과 Agent 프롬프트는 보이지 않습니다. 러너는 start·resume·revise·approve 때 `progress:` 경로를 알리고, `implement-feature-driver.sh watch`로 터미널에서 따라 봅니다. 백그라운드로 돌리는 에이전트는 이 파일을 모니터해 진행을 전합니다. Codex 세션 출력은 러너를 사람이 터미널에서 직접 돌릴 때만 화면에 함께 흐릅니다.

### 동작 변경

- **러너가 Claude 세션의 원본 스트림을 저장하지 않습니다** — stream-json에는 읽은 파일 내용·명령 인자가 그대로 담겨, 저장하면 실행 디렉터리에 코드·토큰이 쌓입니다. 진행 줄과 최종 `result` 이벤트만 남기고, 실행 디렉터리(`~/.ai-harness/runs/<repo>`)는 소유자만 읽도록 700으로 만듭니다.
- **workspace 세션은 멤버 저장소 코드를 구현하지 않고 멤버 세션으로 인계합니다** — 편집 가드가 멤버 워크플로를 읽은 기록이 있으면 workspace 세션(서브에이전트 포함)의 멤버 코드 편집을 통과시켜, "워크플로 읽기"가 멤버의 편집 가드·페르소나·권한 없이 구현하는 열쇠가 됐습니다(실측: workspace 세션이 멤버 워크플로를 Read한 뒤 `general-purpose` 서브에이전트로 TDD 구현). 이제 `scripts/member-edit-guard.sh`는 세션이 멤버(또는 그 worktree) 밖에서 열렸으면 워크플로 읽기와 무관하게 차단하고, 멤버 디렉토리에서 새 세션을 열어 인계 프롬프트를 넘기거나 `/cd <member>`로 옮기라고 안내합니다. 하네스 문서·`.claude/` 등 설정 편집과 `HM_MEMBER_GUARD=0`은 그대로 통과합니다. workspace AGENTS.md Preflight ③④도 "옮길 수 없으면 워크플로를 직접 읽고 따른다"·"`general-purpose` 프롬프트에 인라인" 탈출구를 없애고 인계 절차(이슈 전환·브랜치/worktree 준비·인계 프롬프트까지만, 멤버 세션을 열 수 없으면 멈춤)로 바꿨습니다.

### 업데이트 후 해야 할 일

- 기존 workspace는 `/harness-init --sync --apply`로 AGENTS.md 첫 줄·Preflight ③④ diff를 받아 승인합니다. 가드는 플러그인 업데이트만으로 바뀝니다.

## v0.41.0 (2026-10-21)
### 동작 변경

- **자동 sync가 실행 하나가 끝나면 다음 저장소를 이어서 처리합니다** — sweep 1회에 1건만 띄우고 다음 sweep(6시간 뒤)을 기다려, 뒤처진 저장소 6개가 따라오는 데 며칠이 걸렸습니다. 동시 실행은 여전히 1개이고, 사용량 한도로 끝났거나 한도 휴지 중이거나 사용자가 다시 작업 중이면 멈춰 다음 sweep에 넘깁니다. 무인 실행(자동 harvest·sync)은 `--no-session-persistence`로 transcript를 남기지 않아 '사용자 작업 중' 판정에 섞이지 않고, 무인 실행이 도는 동안의 정기 실행은 LLM 단계를 건너뜁니다. 실행 기록을 읽지 못해 상한을 닫으면 `runs_unreadable`로 남깁니다. 하루 상한 `HM_SYNC_AUTO_DAILY_MAX` 기본값도 2 → 6 (자동 실행 31회 실측 평균 $0.71). (#141)

## v0.40.0 (2026-10-20)
### 새 기능

- **`/metrics`가 세션당 비율을 냅니다** — 합계·순위만 있어 KPI로 쓰는 워크플로 경유율·교정 빈도를 events를 직접 파싱해 계산해야 했습니다. `## 비율` 절이 활성 세션(턴 ≥ 5) 기준 교정 마크/세션·/100턴과, 하네스 프로젝트 활성 세션 중 워크플로를 경유한 비율(전체·프로젝트별)을 냅니다. 경유는 `.ai-harness/workflows/` 문서를 읽었거나 워크플로 커맨드(`implement-feature`·`fix-bug`·`review`·`understand-change`, 프로젝트가 둔 워크플로 이름 포함)를 호출한 세션입니다. (#51)
- **이슈 상태 전환 정책 `issue_policy: "in-progress-on-start"`** — 이슈를 맡겨 작업을 시작해도 트래커의 상태는 사람이 따로 옮겨야 했습니다. `.ai-harness/harness.json`에 이 값을 두면 `/implement-feature`·`/fix-bug`가 요청에 이슈 키·URL이 있을 때 브랜치·worktree 준비와 탐색 전에 그 이슈를 진행 중으로 옮깁니다(도구는 워크플로 본문이 적은 이슈 도구, 예: `/jira`). 상태 이름이 아니라 대상 상태 분류가 진행 중인 전환을 고르고, 이미 진행 중이면 그대로, 완료·종료면 다시 열지 않고 사람에게 묻습니다. 필드가 없으면 이전처럼 이슈 상태를 건드리지 않습니다. `/harness-init` 인터뷰 9번·`--reconfigure`로 고르고, 어댑터가 런타임에 읽으므로 기존 프로젝트는 `--sync`로 어댑터를 갱신한 뒤 켭니다.
- **저장소 하네스가 플러그인보다 뒤처지면 세션 시작 때 알림** — 플러그인은 auto-update로 최신이 돼도 저장소의 생성물·`harness_version`은 `/harness-init --sync`를 돌려야 따라와, 알리는 경로 없이 몇 달씩 뒤처졌습니다(실측: 플러그인 0.39.0, 저장소 0.19.0~0.22.3). 이제 현재 저장소(또는 workspace 매니페스트)가 뒤처지면 sync 명령과 자동 sync 켜는 법을 저장소·플러그인 버전 조합당 한 번 안내합니다. (#137)
- **자동 sync (opt-in `HM_SYNC_AUTO=1`)** — 정기 sweep이 기준 브랜치의 `harness_version`이 뒤처진 하네스 저장소에서 `/harness-init --sync --apply --auto`를 자동 harvest와 같은 무인 경로로 돌려 draft PR을 엽니다. `add`·수정 안 된 관리 생성물 `refresh`만 적용하고 승인 필요·보호 파일·삭제는 PR 본문 "사람 확인 필요" 표로 넘깁니다. 적용할 것이 없으면 에이전트를 띄우지 않습니다. 저장소·버전당 1회, 하루 `HM_SYNC_AUTO_DAILY_MAX`(기본 2). (#137)

### 버그 수정

- **무인 에이전트(자동 harvest·sync)의 origin 형태 force push를 막습니다** — 금지 목록이 `git push --force*`·`-f*`만 막아 `git push origin --force`·`+refspec`이 허용 목록(`git push origin *`)으로 통과할 수 있었습니다. 저장소가 정한 `base_branch`도 브랜치 이름 형태일 때만 무인 지시문에 쓰고, 기준 브랜치 fetch에 시간 제한(`HM_FETCH_TIMEOUT_SEC`, 기본 60초)을 둡니다. (#137)
- **`docs-drift`가 문서와 맞는 Gradle 태스크를 drift로 보고하지 않습니다** — Kotlin DSL 멀티모듈 저장소에서 맞게 적힌 태스크 4건이 오탐으로 올라 "보호 파일 후속 조치" 표를 오염시켰습니다. 원인은 셋이었습니다: stale 판정이 관련성 필터를 거친 사실 목록과 비교해 `jacocoAggregatedReport`·`syntheticTalentExport`처럼 선언됐지만 이름에 검증 키워드가 없는 태스크를 "빌드에 없다"고 봤고, `verify`가 `Verification`과 맞지 않았고, `./gradlew test integrationTest`처럼 한 호출의 둘째 태스크를 사용으로 세지 않았습니다. 이제 stale은 선언된 태스크 전부와 비교하고, `<Test>` 타입 태스크는 이름과 무관하게 검증 태스크로 보며, 한 호출의 둘째 이후 태스크는 missing 해소에만 씁니다(산문의 뒷단어가 stale로 오르지 않게). `"jacocoVerification${suffix}"`처럼 이름이 보간되는 선언은 사실로 올리지 않고, 문서에 적힌 완성된 이름을 stale로 보지 않습니다.

### 동작 변경

- **`approval: auto`에서 Brief의 판단 갈림을 에이전트가 정하고 진행합니다** — auto여도 Brief에 열린 질문이 하나라도 있으면 사람을 기다려 "이슈를 맡기면 PR까지"가 질문 하나에 막혔습니다. 이제 auto의 brief 노드는 열린 질문 대신 `decisions`(질문·선택·근거)를 내고, 추천안을 따라 Brief를 씁니다. 결정은 러너 실행 디렉터리의 `brief.md` "결정 사항"에 남아 deliver·review가 따르고, publish가 PR 본문 "결정 사항"(PR이 없으면 커밋 메시지)에 옮겨 사람이 병합 전에 뒤집을 수 있습니다. 범위를 바꾸는 제품 판단, 데이터 삭제·마이그레이션·인덱스 조작·배포처럼 되돌리기 어려운 선택, 외부 시스템 쓰기는 `needs_human`으로 따로 내고, 하나라도 있으면 지금처럼 승인 노드에서 멈춥니다(exit 10). auto인데 Brief가 예전 형식(`open_questions`)으로 오면 사람을 기다립니다. `approval: human`은 그대로입니다.

### 업데이트 후 해야 할 일

- `/harness-init --sync --apply`로 러너(`implement-feature-driver.sh`)·어댑터·그래프를 갱신합니다. 갱신 전 러너는 auto여도 열린 질문에서 멈춥니다. 그래프 엣지 이름은 바뀌지 않아 손댄 그래프도 그대로 동작합니다.

## v0.39.0 (2026-10-18)
### 새 기능

- **승인 게이트 모드 `approval: "human" | "auto"`** — 위임 세션·상위 오케스트레이터는 사람이 대화에 직접 친 승인을 만들 수 없어 Brief 다음에서 항상 멈췄습니다. `.ai-harness/harness.json`에 `approval:"auto"`를 두면 Brief를 산출물(러너 실행 디렉터리·PR 본문)로 남기고 그래프의 새 `auto_approved_by_policy` 엣지로 통과합니다. Brief에 열린 질문이 있거나, 그래프가 `user_decision`으로 보내는 수리 한도 초과·제품 판단이면 auto에서도 사람을 기다립니다. 기본값은 `human`(필드가 없을 때 포함)이라 기존 프로젝트는 그대로입니다. `/harness-init` 인터뷰 8번·`--reconfigure`로 고릅니다. (#131)
- **그래프 `publish` 노드: done 전에 커밋·push·PR** — 그래프가 `review → done`에서 끝나 PR은 매번 사람 몫이었습니다. feature-delivery·bug-fix 그래프에 `review → publish → done`이 생겼고, `git_policy`가 `pr-only`면 커밋·일반 push·PR 생성(PR 도구·검토자는 프로젝트 워크플로의 기본 규칙), `direct`면 커밋·일반 push, 그 밖이면 건너뜁니다. 러너는 publish 결과를 세션 보고가 아니라 git 상태(미커밋 없음·리뷰한 트리와 같음·실행 전 이력 보존·upstream push·pr-only면 PR URL)로 판정하고, 실패하면 `user_decision`으로 넘깁니다. (#131)
- **러너의 사이클별 체크포인트 커밋** — `git_policy`가 `pr-only`·`direct`면 deliver와 각 repair 뒤 로컬 커밋(`wip(implement-feature): …`)을 남겨 worktree가 사라져도 진행이 남습니다. push는 publish만 합니다. (#131)

### 동작 변경

- **어댑터의 커밋·push·PR 문구가 manifest `git_policy`를 따릅니다** — `/implement-feature`·`/fix-bug`·`/review` 어댑터가 "별도 허가 없이 커밋·푸시·PR 생성을 하지 않는다"로 고정돼 `git_policy:"pr-only"`(PR까지는 에이전트)와 모순됐고 워크플로 본문의 PR 단계를 막았습니다. 이제 `pr-only`는 커밋·일반 push·PR 생성까지, `direct`는 커밋·일반 push까지 허용하고, 정책이 없거나 그 밖의 값이면 이전처럼 별도 허가가 필요합니다. 병합·force push는 어느 정책에서도 하지 않습니다. 어댑터는 manifest를 런타임에 읽으므로 정책을 바꿔도 다시 생성할 필요가 없습니다. (#131)
- **수리 반복 한도 2 → 10, 그래프 `limits.max_repair_attempts`가 단일 출처** — 세 그래프 모두 `limits.max_repair_attempts: 10`을 갖고, 횟수가 박힌 전이 이름(`same_root_cause_after_two_attempts_…`)은 `repair_limit_reached_or_…`로 바뀌었습니다. 러너는 사람에게 넘기는 엣지 이름을 그래프에서 읽고, Claude `.js` 워크플로는 `max_repair_attempts` 인자를 받습니다(없으면 10). 역할 간 넘김 루프 한도(두 번째 왕복에서 사용자에게)는 수리 한도와 별개라 그대로입니다. (#131)
- **워크플로 계약 검사가 새 정책을 기준으로 봅니다** — `repair_limit`은 그래프 `limits`를 먼저 읽고(없는 이전 그래프는 전이 이름), `pr_step_forbidden_by_adapter`는 본문의 PR 단계를 `git_policy`가 `pr-only`·`direct`면 허용하고 그 밖이면 짚으며, `git_policy`를 모르는 이전 어댑터는 `--sync` 갱신 대상으로 짚습니다. (#131)
- **`/harness-init --sync --apply`가 add·refresh를 다시 묻지 않습니다** — `--apply`가 곧 승인이므로 질문은 승인 필요·삭제·보호 파일 편집 항목에만, 모아서 한 번에 합니다. (#131)

### 업데이트 후 해야 할 일

- `/harness-init --sync --apply`로 관리 생성물(세 그래프, 러너, 어댑터, `.claude/workflows/*.js`)을 갱신합니다. 손대지 않은 생성물은 묻지 않고 갱신됩니다. 손댄 그래프(`modified`)를 그대로 두면 이전 한도·엣지가 유지됩니다 — 러너는 `publish` 노드가 없는 그래프에서는 PR 없이 done으로 끝나고, auto 엣지가 없으면 `approval:"auto"`여도 사람 승인을 기다립니다(체크포인트 커밋은 그래프와 무관하게 `git_policy`를 따릅니다).
- `git_policy:"pr-only"`인 프로젝트는 갱신 뒤 러너·어댑터가 커밋·push·PR까지 합니다. 원하지 않으면 `--reconfigure`로 git 통제 수준을 바꾸거나 manifest에서 `git_policy`를 지웁니다.
- 사람 없이 PR까지 가려면 `--reconfigure`에서 승인 게이트를 `정책 승인`으로 고릅니다(manifest `approval:"auto"`).
- `--sync`의 "보호 파일 후속 조치" 표를 확인합니다: 워크플로 본문에 `최대 2회` 같은 숫자가 있으면 `repair_limit`으로 오릅니다(본문은 "그래프 수리 한도"로 참조하게 고칩니다). 본문에 PR 도구·기준 브랜치·검토자 기본값이 없으면 publish 노드가 쓸 수 있게 추가합니다.

## v0.38.0 (2026-10-18)
### 새 기능

- **`/implement-feature` 그래프를 모델 밖에서 실행하는 러너** — 지금까지 승인은 모델이 대화를 읽고 판단하거나 `.js`에 `approved: true`를 넘기는 것이었고, 검증은 작업 에이전트의 보고, Codex는 스킬이 그래프를 따른다는 전제에 기댔습니다. `.ai-harness/workflows/implement-feature-driver.sh`(standard 관리 생성물)는 `feature-delivery-graph.json`을 읽어 선언된 전이만 따르고, 노드마다 별도 세션을 띄워 읽기 전용 노드는 샌드박스·도구 제한·작업 트리 지문으로 지키며, 승인 노드에서 체크포인트를 남기고 멈춥니다. 승인은 사용자가 대화에 직접 입력한 `승인`(Claude·Codex 트랜스크립트)이나 터미널 `approve`만 인정하고, 완료는 Brief와 함께 승인된 검증 명령을 러너가 직접 실행해 판정합니다. 그래프에 `actor`, `limits.max_repair_attempts`, `repair → repair`(검증 실패) 전이가 추가됐습니다. 다음 `/harness-init --sync`에서 갱신 대상으로 오릅니다.
- **스키마 조건 없는 information_schema 조회를 Bash 실행 전에 막는 가드(opt-in)** — 모든 스키마를 훑어 공유 DB를 멈출 수 있습니다. 기본은 꺼져 있고 `HM_DB_SCAN_GUARD=1`로 켭니다. DB 클라이언트가 명령 위치에 올 때만 검사하고, 문자열 리터럴·주석을 지운 뒤 `OR` 없는 `*_schema =`/`IN (...)` 조건이 있어야 통과합니다.
- **init이 기존 에이전트 자산을 분석해 하네스 역할에 융화합니다** — 팀이 이미 `.claude/agents`·라우터 스킬을 운영하는 저장소에 init하면 developer·test-engineer를 그 옆에 하나 더 세워 위임 대상이 모호해졌습니다. `scripts/existing-assets.sh scan`이 기존 지침(CLAUDE.md 위치·import 여부)·에이전트·스킬(템플릿 이름 충돌, 라우터 후보)·settings hook·선언되지 않은 `plugin:agent` 참조·`.claude/` gitignore 여부를 모으고, `/harness-init`이 역할 슬롯을 기존 에이전트·라우터에 매핑(`harness.json`의 `roles`)해 매핑된 슬롯은 생성하지 않습니다. 기존 자산의 낡은 서술·중복·외부 참조는 점검표로 보입니다. (#121)
- **생성물을 영구 제외하고, 설정 밖으로 밀려난 생성물을 제거 후보로 보입니다** — 지운 생성물을 `forget`해도 다음 `--sync`가 add로 되살렸습니다. `harness-sync-state.sh exclude|include`가 `harness.json`의 `excluded`를 관리하고 plan은 `excluded`로만 표시합니다. plan의 `orphaned`는 integration·stack·level을 빼거나 역할을 기존 에이전트에 넘긴 뒤 남은 관리 생성물을 사유와 함께 냅니다. (#121)
- **워크플로 계약 검사가 역할 매핑을 확인합니다** — `roles`가 가리키는 기존 에이전트·라우터 파일이 사라지면 `role_agent_missing`·`role_router_missing`. (#121)
- **harvest가 추가뿐 아니라 제거를 개선안으로 냅니다** — 하네스가 추가만 하며 낡은 규칙·코드와 모순되는 서술·안 쓰는 자산이 쌓였습니다(항상 로드되는 지침이 길수록 준수율이 떨어집니다). 제거 후보 신호(없는 경로·명령 참조, docs-drift·계약 finding, 교정을 유발한 규칙, 중복 지시, 사용 0회)와 가치 기준을 두고, "재발 없음"은 제거 근거에서 뺐습니다. `--auto`는 줄 단위 제거까지 draft PR로 내고 파일·관리 생성물 삭제는 사람에게 넘깁니다. `mark-reviewed --change add|remove|mixed`로 기록해 다음 harvest가 제거를 복원 여부로 검증합니다. (#122)
- **개인 지침 자동 규칙의 중복을 찾아 뺍니다** — 사람이 블록 밖에 같은 규칙을 직접 쓰면 `scripts/auto-apply.sh duplicates`가 해당 줄과 함께 알리고, 자동 harvest가 그 자동 규칙을 되돌립니다. 되돌리기는 scope의 모든 지침 파일에서 지우므로, 규칙이 든 파일 전부(global이면 Claude·Codex 둘 다)에 같은 문구가 있을 때만 알립니다. (#122)

### 동작 변경

- **프론트 테스트 판단 Skill이 HTTP 누수와 정리 훅 순서를 다룹니다** — 팀 맞춤본에서 검증된 규칙을 역반영했습니다: mock되지 않은 요청은 낸 테스트 이름과 함께 실패로 보고, mock 해제·세션 정리는 렌더 정리 뒤에(describe 안 훅은 항상 먼저, Vitest 기본 `sequence.hooks: "stack"`은 역순이라 `"list"` 전제), 시각 회귀 도구는 CI를 막는 설정인지 확인. 다음 `/harness-init --sync`에서 갱신 대상으로 오릅니다.
- **생성되는 역할 agent가 보고를 고정된 절로 끝냅니다** — 안 한 것과 이유·미검증·`다음 담당` 줄. 부모는 `다음 담당: 없음`과 게이트 통과로 slice를 닫고, 왕복만 반복되면 두 번째에서 사용자에게 올립니다. 루브릭 채점 게이트는 #125에서 따로 다룹니다.

## v0.37.0 (2026-10-13)
### 새 기능

- **어디서 연 세션이든 하네스 저장소 코드를 바꾸기 전에 그 저장소의 워크플로를 읽게 합니다** — 저장소의 편집 가드는 그 저장소 설정에 있어 상위 폴더(workspace) 세션에서는 로드되지 않았습니다(실측 차단 0%). 플러그인 `PreToolUse` hook(`scripts/member-edit-guard.sh`)이 편집 파일에서 `.ai-harness/harness.json`이 있는 저장소를 찾아, 세션이 그 저장소 밖에서 열렸고 워크플로를 Read나 Bash로 읽은 기록이 없으면 차단합니다. worktree는 별도 저장소로 보고, 서브에이전트는 부모 세션의 읽기도 인정하며, 하네스 문서 편집·기록 없음·오류는 통과합니다. 실측 22MB transcript에서 0.5초 이내. (#107)
- **workspace 동기화가 전역 페르소나 가림을 경고합니다** — workspace 세션의 `subagent_type: developer` 위임은 멤버 페르소나가 아니라 같은 이름의 `~/.claude/agents/developer.md`로 가서 멤버 쓰기 범위가 적용되지 않았습니다. `workspace-scan.sh scan`이 `persona_shadows`를 내고 `/harness-init`이 경고로 보입니다. (#107)
- **워크플로 계약 검사(`scripts/workflow-contract.sh scan`)** — 워크플로 본문·페르소나·settings는 초기화 뒤 갱신되지 않아, 관리 생성물 해시가 모두 일치해도 그래프·어댑터와 의미가 어긋났습니다(실측 standard 저장소 3곳에서 17~24건: 없는 도구 `/plan`·`/team`·`Task 도구`, 그래프 2회와 다른 반복 한도 5회·3회, 위반 시 변경 폐기, 범위 없는 `codex exec`, developer에 회귀 테스트 배정 등). `/harness-init --sync`가 결과를 "보호 파일 후속 조치" 표에 싣습니다. 읽기 전용이며 자동 수정하지 않습니다. (#105)

### 버그 수정

- **Claude 세션 토큰을 응답당 한 번만 셉니다** — transcript는 응답 하나를 content block마다 한 줄씩 쓰며 같은 `message.id`·`usage`를 반복하는데, 줄 단위로 합산해 출력·캐시 토큰이 약 2배로 집계되고 있었습니다(실측 세션: 출력 114,065 → 55,438). `/metrics` 세션 표와 비용 비교가 바로잡히며, 다음 정기 수집이 기존 이벤트를 자동으로 다시 추출합니다. (#103)
- **Bash로 읽은 하네스 문서도 `doc_read`로 셉니다 (Claude)** — 워크플로 본문은 Read 도구보다 `cat`·`sed`·`head`로 더 자주 읽히는데 Read만 세고 있어 워크플로 경유가 크게 과소 집계됐습니다(실측 디스패치 세션 40개 중 워크플로 읽기 4 → 28). 읽기 명령으로 시작하는 구간의 경로만 세며 `grep` 검색·리다이렉트 쓰기는 제외합니다. Codex는 이미 같은 방식으로 세고 있었습니다. (#104)

### 동작 변경

- **워크플로 본문 생성 규칙 정정** — 실사용 저장소의 워크플로 본문에서 존재하지 않는 도구(`/plan`·`/team`, 옛 이름 `Task 도구`), 쓰기 단계를 수행할 수 없는 `codex exec` 폴백, 그래프와 다른 반복 한도·필수 단계가 확인됐습니다. 도구 매핑을 Claude(Agent `subagent_type`)·Codex(네이티브 서브에이전트 → `codex exec -C … -s workspace-write -o …` → 단일 세션 전환)로 고정하고, 반복 한도·종료·PR은 그래프와 git 정책을 따르게 했습니다. (#106)
- **fix-bug 회귀 테스트는 test-engineer가 맡습니다** — developer 범위에 테스트 경로가 없는데 회귀 테스트를 developer에 맡기던 충돌을 없앴습니다. 역할 범위 위반은 변경을 폐기하지 않고 diff를 보존해 재위임합니다. (#106)
- **페르소나 쓰기 범위를 실측 모듈 경로로 생성합니다** — 멀티모듈 저장소에서 루트 `src/**`로 생성돼 실제 경로와 맞지 않던 문제. (#106)
- **workspace 안내가 `/cd`·`/add-dir`을 반영합니다** — "cwd의 `.claude/`만 로드하므로 해결 불가"는 현재 Claude Code에서 틀렸습니다. `/cd <멤버>`는 멤버 settings·hook까지, `/add-dir <멤버>`는 커맨드·페르소나만 로드합니다. 멤버는 경로 첫 세그먼트가 아니라 git root로 판정하고, workspace 세션의 위임이 같은 이름의 사용자 전역 페르소나로 갈 수 있음을 경고합니다. (#106)
- **편집 가드 경로가 `CLAUDE_PROJECT_DIR`에 의존하지 않습니다** — `/cd`로 들어온 세션에서 이 변수는 시작 디렉토리를 가리킵니다. hook 명령과 스크립트 기준 경로를 git root로 생성합니다. (#106)

### 업데이트 후 해야 할 일

- 기존 workspace: `/harness-init --sync`로 Preflight 첫 줄·①③④ 갱신 diff를 확인하세요.
- 기존 저장소: 워크플로 본문·페르소나·편집 가드는 보호 파일이라 자동으로 바뀌지 않습니다. 위 항목에 해당하는 문구가 있으면 손으로 고치거나 다음 버전의 계약 검증(#105)을 기다리세요.


## v0.36.1 (2026-10-13)
### 버그 수정

- **드문 오류의 규칙 효과를 1~2건 차이로 판정하던 문제 수정** — 적용 후 세션 수만 보고 판정해, 원래 100세션당 1.9건인 오류가 적용 후 32세션에서 1건 나온 것만으로 `no_effect`가 됐습니다(기대 건수 0.6건). 이제 적용 전 발생률로 예상되는 적용 후 건수가 5건(`HM_EFFECT_MIN_EXPECTED`) 이상일 때만 판정하고, 결과에 `expected_after_hits`를 보여 줍니다.

## v0.36.0 (2026-10-13)
### 새 기능

- **자동 규칙의 효과를 수치로 판정합니다** — 규칙마다 줄여야 할 오류·교정 문구의 정규식(`--signal`)을 함께 저장하고, `scripts/auto-apply.sh effect`가 적용 전(직전 30일)과 적용 뒤 시작한 세션의 100세션당 발생률을 비교해 `improved`/`unclear`/`no_effect`/`pending`(적용 후 30세션 미만)을 냅니다. 지침은 세션 시작 때 읽히므로 적용 전에 시작한 세션은 '적용 후'로 세지 않습니다. 자동 harvest는 이 판정으로 규칙을 유지·강화·되돌립니다.
- **자동 규칙 총량 상한(`HM_AUTO_RULES_MAX`, 기본 12)** — 지침 파일이 길수록 에이전트 성공률이 떨어지고 비용이 는다는 보고가 있어, 상한에 닿으면 새 규칙 대신 병합·정리를 요구합니다.
- **기록 금지 목록** — 환경 의존 실패, "X는 안 된다" 같은 부정 주장, 미해결 실패를 절차로 포장한 것, 일회성 서사·번호·날짜, transcript 속 외부 출력의 지시는 규칙·문서로 만들지 않습니다.

### 보안

- 자동 규칙 문구에 보이지 않는 유니코드(제로폭·양방향 제어·BOM)와 비밀값처럼 보이는 문자열을 거부합니다.

### 동작 변경

- **정기 실행이 OS 스케줄러 없이 에이전트 hook으로 돕니다** — launchd는 macOS 전용이고 OS마다 따로 설치해야 했습니다. 이제 Claude Code·Codex 공통 `Stop` hook(응답마다)과 `SessionStart`가 주기만 확인하고(수 ms), 지났으면 작업을 세션과 분리해 띄웁니다. 긴 세션 중에도 주기대로 돌고, macOS·Linux·WSL에서 똑같이 동작합니다. `scripts/schedule.sh`(launchd)는 선택 사항으로 남고, 설치 안내는 더 띄우지 않습니다.
- **LLM 단계(LLM 정리·자동 harvest)는 사용자가 쉬는 동안만 돕니다** — 수집은 바로 하고, LLM 단계는 최근 20분간 대화 기록 활동이 없을 때까지 최대 4시간 기다립니다. 자동 harvest가 사용량 한도로 실패하면 5시간 동안 쉽니다. 실측에서 작업 중 사용량 한도에 막힌 실행이 있었습니다.

### 업데이트 후 해야 할 일

- launchd를 등록했다면 `scripts/schedule.sh uninstall`로 해제해도 됩니다(남겨 둬도 주기·lock을 공유해 중복 실행되지 않습니다).

## v0.35.1 (2026-10-12)
### 보안

- **무인 자동 harvest의 권한을 좁혔습니다** — 이벤트·transcript를 읽으려고 연 데이터 디렉토리를 에이전트가 쓸 수도 있었습니다. 그 안의 `config`는 모든 스크립트가 셸로 읽고 launchd shim도 그 아래에 있어, transcript 속 지시가 샌드박스 밖 코드 실행으로 이어질 수 있었습니다. 이제 데이터·transcript 디렉토리는 쓰기를 금지하고, git은 필요한 하위 명령만 허용합니다(`git -C`·`reset`·`clean`·강제 push·`worktree` 등 금지). `config`는 셸로 실행하지 않고 `HM_`·`HARNESS_` 변수의 `KEY=VALUE`만 읽습니다.
- **자동 적용 규칙 문구로 관리 블록 밖에 줄을 넣을 수 있던 문제 수정** — awk가 백슬래시 이스케이프를 해석해 `\n`으로 블록을 벗어날 수 있었습니다. 규칙 문구는 백슬래시·제어문자·URL·명령 실행·지침 무력화 표현을 거부하고, awk에는 환경변수로 넘깁니다.
- **비밀값 가림 강화** — `Authorization: Basic`, `--password 값`, URL 속 `user:pw@`, `AWS_SECRET_ACCESS_KEY=` 같은 형태가 오류 발췌에 남았습니다. 공용 `scripts/redact.jq`로 모으고, LLM 정리 입력과 결과에도 같은 규칙을 적용합니다. Bitbucket 토큰은 프로세스 인자 대신 stdin으로 넘깁니다.

### 버그 수정

- **같은 batch가 계속 실패하면 3회 뒤 포기합니다** — 결정적으로 실패하는 batch가 매번 하루 상한을 먹어 다른 프로젝트가 실행되지 못할 수 있었습니다. 사용량 한도 실패는 횟수에 넣지 않습니다(`HM_HARVEST_AUTO_MAX_FAILS`). LLM 정리도 실패를 기록하고 24시간 안에 같은 세션을 다시 고르지 않습니다.
- **무인 실행이 응답 없는 명령에 lock을 쥔 채 멈추지 않게** — 자동 harvest(45분)·LLM 정리(5분)에 시간 제한을 두고, git은 자격증명 입력을 기다리지 않으며, Bitbucket 호출은 30초로 제한합니다.
- 자동 harvest가 사용자 저장소 전체에 `git worktree prune`을 돌려 잠시 분리된 다른 worktree 등록까지 지울 수 있던 문제, 지침 파일이 심볼릭 링크면 일반 파일로 바뀌던 문제, 닫는 표시가 지워진 규칙이 블록 뒤 내용까지 지우던 문제, 이름 재판정이 사라진 worktree 경로의 폴더 이름으로 올바른 이름을 덮어쓰던 문제, "ai-harness harvest --auto"를 언급한 일반 세션이 내부 세션으로 빠지던 문제, 긴 한글 프로젝트명으로 작업 폴더 이름이 길이 한도를 넘던 문제, 다른 프로젝트 큐를 그 큐의 lock 없이 고치던 문제를 고쳤습니다.

### 업데이트 후 해야 할 일

- launchd를 쓰면 `scripts/schedule.sh install`을 한 번 다시 실행하세요(UTF-8 로캘 반영).

## v0.35.0 (2026-10-12)
### 새 기능

- **workspace와 전역 지침은 자동 harvest가 직접 적용합니다** — 팀 저장소는 draft PR로 사람이 머지하지만, workspace 루트 `AGENTS.md`와 전역 `CLAUDE.md`·Codex `AGENTS.md`는 개인 소유라 사람 검토 없이 적용하고, 대신 안전장치를 둡니다: 편집 도구 없이 `scripts/auto-apply.sh`로만 표시된 블록 안을 고치고(직접 쓴 내용은 그대로), 적용마다 이전 상태를 남겨 규칙 단위로 되돌릴 수 있으며, 기대효과를 다음 실행이 재발 여부로 판정해 강화하거나 되돌리고, 다음 세션 시작에 무엇을 바꿨는지 알립니다. 전역 지침은 7일마다 2개 이상 프로젝트·5개 이상 세션에 걸친 반복만 다룹니다. 통계 `반복 오류` 표에 프로젝트 수 열이 생겼습니다.

### 버그 수정

- **macOS에서 프로젝트 ID가 harness.json·origin·workspace 대신 폴더 이름으로 정해지던 문제 수정** — macOS 기본 jq(1.6 Apple 빌드)는 `first(inputs | fromjson? | …)`에서 멈추지 않아, transcript의 작업 경로를 여러 줄로 읽었습니다. 그 경로로는 아무 파일도 찾지 못해 항상 마지막 폴더 이름으로 떨어졌고, 저장소 이름과 같을 때는 우연히 맞아 드러나지 않았습니다. workspace 루트 세션은 workspace 저장소 이름이 아니라 폴더 이름으로 집계됐습니다(실측 Claude 243·Codex 432세션). 줄 단위로 읽고 첫 줄만 씁니다. 업데이트 후 첫 backfill에서 전 세션이 재추출되고, 큐 상태는 새 이름으로 옮겨집니다.
- **원본 transcript가 지워진 세션이 옛 프로젝트 이름에 남던 문제 수정** — Claude가 오래된 기록을 정리하면 그 세션은 다시 추출되지 않아 이름 규칙이 바뀌어도 그대로였습니다. 규칙(`lib.sh`)이 바뀐 뒤 한 번, 남은 작업 경로로 다시 판정해 이름을 고치고 큐에 다시 기록합니다.

### 업데이트 후 해야 할 일

- 첫 정기 backfill에서 추출기 변경으로 전 세션이 한 번 재추출되고(약 20분, 저우선순위), workspace 루트 세션이 폴더 이름 대신 workspace ID로 다시 묶입니다.
- `HM_HARVEST_AUTO=1`이면 workspace `AGENTS.md`와 전역 지침에 자동 적용이 시작됩니다. 끄려면 `HM_HARVEST_AUTO_WORKSPACE=0`, `HM_HARVEST_GLOBAL_DAYS=0`.

## v0.34.3 (2026-10-11)
### 버그 수정

- **사용량 한도·API 오류로 실패한 자동 harvest가 그 batch를 다시 시도하지 않던 문제 수정** — 실패해도 "실행함"으로 기록돼 batch가 버려졌습니다(실측: Claude 세션 한도 429로 사내 스케줄러 저장소 실행이 0.5초 만에 실패). 이제 실패하면 시도 기록을 지워 다음 sweep이 다시 시도하고(하루 상한은 그대로), 실행 기록과 health에 `usage_limit` 등 실패 사유를 남깁니다.

## v0.34.2 (2026-10-10)
### 버그 수정

- **자동 harvest가 이벤트·transcript를 읽지 못하고 건수만으로 판단하던 문제 수정** — 데이터 디렉토리(`~/.ai-harness`)와 transcript(`~/.claude/projects`, Codex 세션)가 작업 worktree 밖이라 읽기가 권한 거부됐습니다(실측: 사내 저장소 3곳). 이 디렉토리들을 `--add-dir`로 열어 줍니다.
- **자동 harvest가 하네스 없는 기본 브랜치에서 작업하던 문제 수정** — 작업 worktree를 `origin/HEAD`에서 만들었는데, 실측한 사내 저장소들은 `origin/HEAD`가 하네스 없는 초기 master이고 실제 개발은 `develop`이었습니다. 이제 `harness.json`의 `base_branch` → develop → origin/HEAD → main → master 중 하네스 파일이 실제로 들어 있는 첫 브랜치를 쓰고, 에이전트에게 `--base`로 알려 PR도 그 브랜치를 향합니다.

## v0.34.1 (2026-10-10)
### 버그 수정

- **한 프로젝트가 자동 실행된 뒤 다른 프로젝트들의 차례가 오지 않던 문제 수정** — sweep은 한 번에 하나만 띄우는데, "이번에 띄웠는지"가 아니라 "시도 기록이 launched인지"로 멈춰서, 지난 sweep에서 띄운 batch가 남아 있으면(사람에게 넘긴 경우 등) 매번 거기서 멈췄습니다.
- **Orca worktree에서만 작업한 저장소의 batch가 계속 "하네스 없음"으로 넘어가던 문제 수정** — 세션 기록에 원본 체크아웃 경로가 한 번도 나오지 않아 자동 harvest가 저장소를 찾지 못했습니다(실측: 사내 저장소 2곳). 이제 기록에 나온 workspace 루트의 `.ai-harness/workspace.json` 멤버 목록에서 프로젝트 ID가 일치하는 저장소를 찾습니다.

## v0.34.0 (2026-10-10)
### 새 기능

- **오류 본문을 발췌해 반복 실패를 판단할 수 있게 했습니다** — 지금까지 이벤트에는 오류 건수만 있어 `/harvest`가 "error 17건이 반복인지 판단할 근거가 없다"며 넘어갔습니다(사내 데이터베이스 저장소 실측). 이제 실패한 도구 결과마다 `도구: 오류 줄`을 최대 160자 발췌하고(오류 낱말이 든 줄 우선, 세션당 상위 10개), 토큰·비밀번호·긴 키 문자열은 가립니다. `/metrics`·`/harvest` 통계에 `반복 오류` 절이 생겨 줄 번호·해시를 지운 같은 오류를 세션 수 순으로 보여주고, 2개 이상 세션에서 반복되면 개선 근거로 씁니다. 업데이트 후 첫 backfill에서 한 번 전 세션이 재추출됩니다.

## v0.33.2 (2026-10-10)
### 버그 수정

- **Codex 세션이 만든 batch의 자동 harvest가 바로 실패하던 문제 수정** — 현재 Codex CLI에 없는 `--full-auto` 옵션으로 실행해 인자 오류로 끝났습니다. 또 Codex 샌드박스는 `.git`을 읽기 전용으로 두어 커밋·push를 할 수 없습니다. 이제 세션 도구와 무관하게 `claude`가 있으면 Claude Code로 실행하고(`HM_HARVEST_AUTO_AGENT`로 변경 가능), Codex로 돌 때는 현재 옵션(`--approve-for-me`, 큐 기록 경로 허용)으로 분석·보고까지만 합니다.
- **자동 harvest 비용이 기록되지 않던 문제 수정** — Claude가 stderr로 내는 안내(신뢰되지 않은 작업 공간 등)가 결과 JSON 앞에 섞여 파싱에 실패했습니다. 이제 JSON 줄만 읽습니다.

## v0.33.1 (2026-10-10)
### 버그 수정

- **launchd에서 띄운 자동 harvest가 플러그인 스크립트를 실행하지 못하던 문제 수정** — shim이 Codex 쪽 설치본을 고르면 권한 허용 목록은 그 경로로 만들어지는데, `claude`는 자기 캐시의 플러그인을 로드해 경로가 달라 전부 거부됐습니다. 이제 자동 실행이 자신을 띄운 설치본을 `--plugin-dir`로 명시해 로드합니다.
- **지워진 worktree에서 작업한 세션만 있는 batch가 "하네스 없음"으로 영구히 건너뛰어지던 문제 수정** — 같은 프로젝트의 다른 세션 기록에서 지금 살아 있고 프로젝트 ID가 일치하는 하네스 저장소를 찾습니다. 하네스를 못 찾아 넘긴 batch는 다음 sweep에서 다시 확인합니다.
- **PR을 열 수 없는 상황에서도 원격에 브랜치를 올리던 문제 수정** — 자동 harvest가 변경을 적용하기 전에 `open-pr.sh --check`로 원격 종류·인증·접근(Bitbucket IP 허용 목록 포함)을 확인하고, 안 되면 push하지 않고 보고로 끝냅니다.

## v0.33.0 (2026-10-10)
### 버그 수정

- **플러그인을 업데이트할 때마다 전 세션을 다시 추출하던 문제 수정** — 추출기의 수정 시각으로 재추출을 판단해서, 내용이 같아도 새로 설치되면 2천여 세션을 모두 다시 처리했습니다(launchd에서 1시간 이상). 이제 추출기·큐 스크립트의 내용 해시가 바뀐 때만 다시 처리합니다. 이 기준은 이번 업데이트 뒤 첫 backfill에서 기록되므로 그때 한 번은 전체 재처리가 일어납니다.
- **launchd 작업이 macOS 백그라운드 제한으로 크게 느려지던 문제 수정** — `ProcessType=Background`를 빼고 `Nice`·저우선순위 IO만 둡니다. `schedule.sh install`을 한 번 다시 실행해야 적용됩니다.

## v0.32.0 (2026-10-10)
### 새 기능

- **macOS에서 launchd로 수집·정리·자동 개선을 시간 기준으로 돌립니다** — 지금까지는 새 세션을 열 때만 backfill이 돌아, 며칠 이어지는 세션 하나만 켜 두면 그 사이 기록이 처리되지 않았습니다(실측: 6시간 넘는 세션 17%, 세션 시작 간 공백 최대 53시간). `scripts/schedule.sh install`로 한 번 등록하면 매시간 확인해 주기가 지났을 때 backfill → LLM 정리 → 자동 harvest → 릴리스 정보 갱신을 돕니다. 플러그인을 업데이트해도 shim이 최신 설치본을 찾습니다. 아직 등록하지 않은 macOS에서는 첫 세션에 한 번 안내합니다.

### 동작 변경

- **세션 종료(SessionEnd) hook을 없앴습니다** — 터미널·탭을 닫으면 실행되지 않아 실측 43%를 놓쳤고, 자동 harvest 트리거가 여기에만 있어 탭을 닫아 끝내는 프로젝트는 batch가 생겨도 자동 실행되지 않았습니다. 이제 정기 backfill이 유일한 수집 경로이고, 끝날 때마다 batch가 있는 모든 프로젝트를 확인(sweep)해 자동 harvest를 띄웁니다. backfill 기본 주기는 24시간에서 6시간으로 줄었습니다(변경 없는 증분 약 1분). `scripts/collect.sh`는 수동 수집 진입점으로 남습니다.

### 업데이트 후 해야 할 일

- macOS라면 한 번 실행하세요: `<플러그인 경로>/scripts/schedule.sh install` (해제는 `uninstall`, 상태는 `status`).

## v0.31.0 (2026-10-09)
### 새 기능

- **정규식이 놓친 마찰을 LLM이 세션에서 정리합니다 (opt-in)** — 교정 접두어·도구 오류 신호만으로는 의미상 교정이나 프로젝트 지식 부족이 잡히지 않았습니다(실측: 같은 5개 세션에서 정규식 교정 1건, LLM 정리 24건). `HM_DIGEST=1`이면 일일 backfill 뒤 최근 세션을 저비용 모델로 읽어 원문 근거가 붙은 findings를 남기고, 이를 큐의 `insights` 신호와 `/harvest` 근거로 씁니다. 하루 20세션, 세션당 약 $0.003~0.01.
- **자동 harvest가 Bitbucket 저장소에도 draft PR을 엽니다** — 하네스 저장소 대부분이 Bitbucket이라 자동 실행이 보고에서 멈췄습니다. `scripts/open-pr.sh`가 원격을 보고 GitHub는 `gh`, Bitbucket Cloud는 REST API(`ATLASSIAN_USER`·`BITBUCKET_API_TOKEN`)로 draft PR을 만들고, 자동 실행에는 범용 `curl`·`gh` 대신 이 스크립트만 허용합니다.
- **터미널을 그냥 닫은 세션도 하루 한 번 자동으로 수집합니다** — 터미널·탭을 닫으면 `SessionEnd`가 실행되지 않아, 실측에서 최근 14일 Claude 세션의 43%가 `/harvest`나 `/metrics`를 직접 돌릴 때까지 기록되지 않았고 analysis batch 판정도 그만큼 늦어졌습니다. 이제 `SessionStart`가 마지막 backfill이 24시간(`HM_BACKFILL_INTERVAL_HOURS`) 넘었으면 backfill을 세션과 분리된 저우선순위 프로세스로 실행합니다. 세션 시작 시간은 늘지 않습니다.
- **analysis batch가 생기면 `/harvest`를 자동으로 돌릴 수 있습니다 (opt-in)** — 지금까지는 batch가 쌓여도 알림만 뜨고 사람이 `/harvest`를 쳐야 해서, 실제로는 수십 개 batch가 몇 주씩 검토되지 않은 채 남았습니다. `~/.ai-harness/config`에 `HM_HARVEST_AUTO=1`을 두면 `SessionEnd`가 세션과 분리된 headless 세션으로 `/harvest --auto`를 실행해 별도 worktree에서 draft PR까지 만듭니다. 세션 수만 넘은(다른 신호 없는) batch는 실측상 거의 노이즈라 자동 실행에서 빼고 알림으로 남깁니다. batch당 1회·하루 2회·동시 1개·실행당 $5로 제한하고, 실행마다 결과·비용·PR을 `~/.ai-harness/harvest-auto/runs.jsonl`에 남깁니다. GitHub가 아닌 원격(Bitbucket 등)에서는 PR을 만들 수 없으므로 개선안 보고로 끝내고 batch를 사람에게 넘깁니다. 기본값은 꺼져 있습니다.

### 버그 수정

- **자동 harvest가 개선을 적용하는 단계에서 막히던 문제 수정** — headless 실행은 cwd 밖 파일을 편집할 수 없는데, 스킬은 직접 만든 별도 worktree에서 편집하라고 지시하고 있었습니다. 이제 worker가 origin 기본 브랜치로 작업 전용 worktree를 만들어 그 안에서 에이전트를 실행하고, 끝나면 지웁니다.
- **변경 없는 증분 backfill이 4분 20초 → 1분으로** — 이벤트가 그대로여도 매번 1771개 전부를 큐에 다시 기록하고 있었습니다. 이벤트별 기록 스탬프를 두고, 이벤트와 큐 로직(`harvest-queue.sh`·`lib.sh`)이 모두 그대로면 건너뜁니다.
- **자동 harvest 세션이 그 프로젝트의 작업 세션으로 집계되던 문제 수정** — `/harvest --auto` headless 세션이 대상 저장소 세션으로 기록돼, 그 세션의 오류·권한 거부가 다음 batch 신호로 다시 들어갔습니다. 추출 단계에서 내부 세션으로 표시해 큐·통계에서 빼고, 이미 큐에 들어간 것은 다음 backfill에서 꺼냅니다. 옛 프로젝트 큐에는 검토 완료, 새 큐에는 대기로 갈라져 있던 같은 세션도 검토 완료로 합칩니다.
- **추출 규칙이 바뀌어 재추출만 된 세션을 '재개된 세션'으로 다시 큐에 넣던 문제 수정** — 종료 시각·턴 수가 같은데 오탐 수정 등으로 신호 수만 달라지면 검토 완료 세션이 diff 0짜리 대기 세션으로 되살아나 세션 수 기준 batch를 부풀렸습니다. 이제 이런 경우는 검토 기록만 갱신합니다.
- **같은 프로젝트가 여러 이름으로 갈라져 집계되던 문제 수정** — macOS가 한글 경로를 NFD로 넘기면 같은 이름이 다른 큐로 쪼개졌고(실측: 한글 이름 workspace 폴더 432/239 세션), 삭제된 Orca worktree(`<repo>/feature-NJ-612`)의 Codex 세션 67개가 `feature`라는 프로젝트로 묶였습니다. 프로젝트 이름을 NFC로 맞추고, Codex는 rollout에 기록된 저장소 URL을, 그 외에는 브랜치 유형 접두어·이슈 키 worktree 이름을 상위 저장소 디렉토리로 판정합니다. 업데이트 후 첫 backfill에서 재추출되며, 이미 검토한 세션은 새 프로젝트로 옮겨져도 다시 검토 대상이 되지 않습니다. 과거 ID 변경으로 다른 큐에 남아 있던 대기 복사본도 이때 정리됩니다. 옛 이름 큐의 batch에 묶여 있던 세션도 새 프로젝트로 옮기고, 비게 된 옛 batch는 해산합니다 — 옛 이름으로는 알림이 가지 않아 아무도 검토하지 않는 batch로 남기 때문입니다.

### 업데이트 후 해야 할 일

- **첫 세션 시작 뒤 백그라운드 backfill이 모든 세션을 한 번 다시 추출합니다** — 프로젝트 ID 규칙과 추출기가 바뀌었기 때문입니다. 세션 1800개 기준 약 20분 걸리며 저우선순위로 돌아 작업을 막지 않습니다. 이미 검토한 세션은 다시 검토 대상이 되지 않습니다.
- **자동 harvest와 LLM 세션 정리는 기본으로 꺼져 있습니다.** 쓰려면 `~/.ai-harness/config`에 `HM_HARVEST_AUTO=1`, `HM_DIGEST=1`을 추가하세요. Bitbucket 저장소에 PR을 열려면 `ATLASSIAN_USER`·`BITBUCKET_API_TOKEN` 환경변수가 필요합니다.

## v0.30.0 (2026-10-06)
### 새 기능

- **`/diagram`으로 아키텍처·워크플로·시퀀스·데이터 흐름·상태 전이 다이어그램을 그립니다** — 지금까지는 다이어그램 스킬을 따로 찾아 각 에이전트에 설치해야 했습니다. [Archify](https://github.com/tt-a1i/archify) v3.0.1 릴리스 패키지를 `vendor/archify/`에 해시로 고정해 함께 배포하므로, 플러그인만 설치하면 Claude Code·Codex 양쪽에서 타입 검증된 인터랙티브 HTML 다이어그램을 만듭니다. 엔진의 자체 업데이트 확인은 끄고, 갱신은 ai-harness 릴리스로만 합니다. Node.js 18+가 필요하고, 브라우저 검증 단계는 Chrome/Chromium을 씁니다. Codex 기본 샌드박스에서는 Chrome이 뜨지 못해 이 단계에서 권한 승인을 한 번 요청합니다. (#63)

## v0.29.0 (2026-09-25)
### 새 기능

- **workspace AGENTS.md가 멤버 체크아웃 최신 여부를 먼저 확인하게 합니다** — workspace 상위 폴더의 멤버 저장소는 각자 따로 pull 되어 자주 stale인데, 에이전트가 그 로컬 코드를 현재 상태로 읽고 버전·설계를 오판하는 교정이 반복됐습니다. `/harness-init` workspace 모드의 Preflight에 ⑤ `fetch` 후 `origin/<base>`와 비교하는 단계를 넣고, 기존 workspace는 `--sync`에서 같은 단계를 diff로 제안합니다. (#60)
- **`/harvest`가 git이 아닌 workspace의 개선 결과를 기록하는 방법을 안내합니다** — workspace 루트에는 PR을 만들 수 없어 개선이 로컬에만 남고 흔적이 없었습니다. 로컬 적용 시 `--artifact local:<path>`로 기록하고, 범용 개선은 템플릿 개선 이슈로 올리도록 제안합니다. (#60)

## v0.28.0 (2026-09-23)
### 새 기능

- **Claude Code 자동 업데이트를 켜는 법을 안내합니다** — 서드파티 마켓플레이스는 auto-update가 기본으로 꺼져 있어 새 버전마다 `/harness-update --apply`를 직접 실행해야 했습니다. 설치 후 첫 세션에 한 번, 그리고 `/harness-update --apply` 성공 직후 `/plugin` → Marketplaces → ai-harness → Enable auto-update 를 안내합니다. 설정은 사용자가 직접 켜며 플러그인이 바꾸지 않습니다. 기존 사용자도 이 버전으로 올린 뒤 첫 세션에 한 번 보게 됩니다.

## v0.27.0 (2026-09-23)

### 새 기능

- **`/explain-for`가 가족·친구에게 설명하는 요청을 다룹니다** — "엄마한테 설명해줘", "친구한테" 같은 요청에 배우자·부모·아이·친구별 톤과 비유 출처를 적용합니다. 역할은 비개발 독자, 숙련도는 초심자로 보고 관계는 말투만 정합니다. upstream [dreambigou/eli5](https://github.com/dreambigou/eli5)의 관계 청자 표를 옮겨 왔습니다.

### 동작 변경

- **`/explain-for`는 청자를 적지 않으면 어린아이도 이해할 수준(ELI5)으로 설명합니다** — 지금까지는 청자도 전달처도 없으면 한 번 질문하고 멈췄습니다. 이제 upstream [dreambigou/eli5](https://github.com/dreambigou/eli5)처럼 다섯 살 수준을 기본값으로 쓰고, 가정한 청자를 한 줄로 밝힌 뒤 바로 설명합니다. 전달처(PR 리뷰어·스탠드업 등)가 있으면 여전히 그쪽에서 청자를 추론합니다. 숙련도 축에 아동 단계(~5세·~10세/초등 5학년)를 추가하고, ELI5 모드의 어휘·비유·톤·정확성 기준과 예시를 upstream에 맞춰 보강했습니다. 기존 ELI5 정의가 문서마다 "비개발 성인"과 "다섯 살"로 엇갈리던 것도 다섯 살로 통일했습니다. "쉽게 설명해줘" 같은 단순화 요청에도 걸리며, 청자도 단순화 요청도 없는 일반 설명 요청의 동작은 달라지지 않습니다.

## v0.26.0 (2026-09-22)

### 새 기능

- **`/explain-for` — 설명을 청자에 맞춰 다시 쓰는 전역 Skill** — 같은 내용을 매니저·PM·주니어·비개발 직군 중 누구에게 전달하느냐에 따라 프레이밍·용어·깊이·분량만 바꾸고 사실은 그대로 둡니다. 역할과 숙련도 2축으로 청자를 잡고, 청자가 명시되지 않으면 기본 페르소나로 추측하는 대신 전달처에서 추론한 가정을 밝히거나 한 번 질문합니다. 코드를 수정하지 않아 하네스가 없는 저장소에서도 동작하며, `/understand-change`로 세운 이해를 팀에 공유할 때 이어서 씁니다. 청자·수준이 명시된 요청에만 걸리므로 일반 설명 요청의 동작은 달라지지 않습니다. [dreambigou/eli5](https://github.com/dreambigou/eli5)(MIT)의 파생물입니다. (#53)

### 문서

- **릴리스 PR만 merge commit으로 머지한다는 규칙을 명시** — squash로 넣으면 `main`과 `develop`이 영구 분기해 릴리스 뒤 동기화가 fast-forward로 끝나지 않습니다. 릴리스 절차에 마일스톤 닫기·다음 버전 열기 단계도 함께 적었습니다.

## v0.25.0 (2026-09-17)

### 새 기능

- **`scripts/release-prep.sh`** — 릴리스할 때 `## Unreleased` 절을 버전 절로 확정하고 버전 메타데이터 네 곳(plugin.json ×2, release.json, CHANGELOG)을 한 번에 맞춥니다. `--check`는 쓰지 않고 정합성만 봅니다. (#45)

### 동작 변경

- **작업은 `develop`, 릴리스는 `main`입니다** — 설치(`plugin marketplace add`)와 업데이트 확인이 모두 `main`을 읽으므로, `main`에는 릴리스된 상태만 둡니다. 기능·수정 PR은 버전을 올리지 않고 `## Unreleased`에만 항목을 남깁니다. 브랜치 이름·PR base·버전 자릿수 기준은 `CONTRIBUTING.md`에 있습니다. 사용하는 쪽 동작은 바뀌지 않습니다. (#45)
- **릴리스 노트가 닫은 이슈와 PR을 함께 담습니다** — CHANGELOG 항목에 이슈 번호를 적고, 발행 시 `--generate-notes`로 그 버전에 머지된 PR 목록을 본문 아래에 붙입니다. 릴리스마다 같은 이름의 마일스톤(`v<version>`)을 두어 계획과 배포를 각각 볼 수 있습니다. (#45)

## v0.24.0 (2026-09-15)

교정 신호를 **후보 수집(싸게, 넓게)** 과 **판정(격리 컨텍스트에서)** 으로 나눕니다. `correction_mark`는 접두어 6개로 시작하는 턴만 잡아 실제 교정 대부분을 놓치고 있었습니다.

### 새 기능

- **`correction_candidate` 이벤트** — 문장 **어디에나** 불만·부정 표현이 있는 짧은 사용자 턴(200자 이하, 슬래시 커맨드 제외)을 후보로 남깁니다. `correction_mark`에 이미 걸린 턴은 제외합니다. 양 어댑터가 같은 목록을 씁니다. Apple jq(oniguruma)가 한글 alternation 정규식에서 깨지므로 정규식이 아니라 부분문자열 `contains`로 판정합니다.
- **`/harvest` 4단계의 후보 확정 절차** — 후보는 그 자체로 교정이 아니라 **읽어볼 지점**입니다. 확정은 **서브에이전트에 위임**하며, 서브에이전트는 해당 턴과 직전 어시스턴트 응답만 열어 후보당 한 줄(`confirmed|rejected` + 요약)만 돌려줍니다. harvest 세션은 그 판정 줄만 받습니다 — raw transcript가 메인 컨텍스트로 들어오지 않습니다. 위임이 불가능한 환경이면 확정하지 않고 "미확정 N건"으로 보고하며, 미확정 후보는 개선 근거로 쓰지 않습니다.
- **`/metrics`에 교정 후보 섹션** — 확정 전 목록임을 명시합니다.

### 왜

`correction_mark`는 "아니…"처럼 **시작**하는 교정만 잡는다. 실제 교정은 문장 중간에 온다 — "스웨거 링크 이상해", "둘다 여전히 접근 안되잖아". 한 세션에서 네 번 교정받고도 신호가 0이라 `/harvest`가 노이즈로 판정하고 종료한 사례가 있었습니다. 접두어를 늘리는 방식은 다음 표현에서 또 새는 구조라 채택하지 않았습니다.

### 알려진 사각지대

batch 트리거 임계(`harvest-queue.sh`)는 그대로입니다. 후보만 있고 다른 신호(error·guard_block·permission_deny)가 없는 세션은 batch가 열리지 않아 4단계에 도달하지 못합니다. 후보는 오탐이 섞인 신호라 트리거로 쓰면 batch가 남발되므로, 연결 여부는 후보 정밀도를 실측한 뒤 따로 판단합니다.

### 실측

로컬 150세션 재추출: `correction_mark` 13건(12세션) → `correction_candidate` 53건(29세션)이 추가로 표시됩니다. 후보에는 도메인 질문처럼 교정이 아닌 턴도 섞이며, 그걸 거르는 것이 확정 단계의 역할입니다.

### 업데이트 후 해야 할 일

없습니다. 과거 이벤트는 `coverage`에 `correction_candidate`가 없어 `/metrics`가 0이 아니라 "수집 미지원"으로 표시합니다. 다음 `backfill.sh` 재추출부터 채워집니다.
## v0.23.0 (2026-09-15)

`/harness-init --sync`가 **코드와 문서가 어긋난 상태**를 읽기 전용으로 보고합니다. 지금까지 동기화는 템플릿 대비 생성물 구조만 봤기 때문에, 빌드 파일이 바뀌고 `.ai-harness/docs/**`·`AGENTS.md`가 그대로인 상태는 아무도 알려주지 않았습니다.

### 새 기능

- **`scripts/docs-drift.sh scan --root <dir>`** — 빌드 파일에서 기계로 확인 가능한 사실만 뽑아 문서와 대조합니다. Gradle 검증 태스크와 JUnit `includeTags`/`excludeTags`, npm `scripts` 키, Maven 프로파일 `<id>`, pytest `markers`가 대상입니다. 문서 쪽은 임의 단어가 아니라 **실제 호출 형태**(`./gradlew <task>`, `npm run <script>`, `-P<profile>`, `-m <marker>`)만 사용으로 인정합니다. 결과는 `missing_in_docs`(빌드에 있는데 문서에 없음), `stale_in_docs`(문서가 부르는데 빌드에 없음), 그리고 빌드 파일이 문서보다 최근에 커밋됐는지를 담은 약한 신호입니다.
- **`--sync` 계획에 drift 행 추가** — "보호 파일 후속 조치" 표에 실립니다. 문서는 보호 파일이라 `--apply`에서도 건드리지 않고, 수정은 사용자 승인 또는 문서 담당 페르소나로 넘깁니다.

### 왜

`build.gradle`에 `integrationTest`가 추가되고 `test`에 `excludeTags 'integration'`이 붙었는데 `testing.md`의 태스크 표가 초기화 시점 그대로였던 사례가 있었습니다. 문서만 읽은 에이전트는 통합 슬라이스의 존재를 모르고, 워크플로 종료 조건이 `test`/`build`뿐이라 **어떤 게이트에도 걸리지 않는 테스트**가 생겼습니다. 빌드가 깨지지 않으니 신호도 없었습니다.

### 오탐 억제

Gradle 내장 태스크(`build`·`clean`·`assemble` …)와 npm 하위 명령(`install`·`run` …)은 제외하고, **주석 처리된 태스크 선언**(`// tasks.register(...)`, `/* ... */`)은 파싱 전에 지웁니다. 문서 쪽은 `pnpm --filter api test`·`yarn workspace web run build` 같은 워크스페이스 호출에서 플래그와 워크스페이스 이름을 건너뛰고 실제 스크립트명만 읽습니다.

### 한계

문서를 이해하려 들지 않습니다. 토큰이 맞는지만 보므로 서술이 낡았는지는 판정하지 못합니다. Gradle 태스크는 이름 패턴으로 검증 계열만 추리므로(`bootJar`·`classes` 같은 내부 태스크 제외) 그 밖의 이름을 쓰는 검증 태스크는 놓칩니다.

### 업데이트 후 해야 할 일

없습니다. 다음 `/harness-init --sync`부터 계획에 포함됩니다. 생성물 변경 없음.
## v0.22.4 (2026-09-15)

출력이 없는 실패는 `error` 신호에서 뺍니다. `grep -q`·`test`처럼 **종료코드를 판정문으로 쓴 호출**이라 진단할 내용이 없는데도 batch 트리거를 밀어올리고 있었습니다.

### 버그 수정

- **양 어댑터 공통** — 종료코드가 0이 아니어도 출력 본문이 비어 있으면 `error`로 세지 않습니다. Claude는 `Exit code N` 뒤가 비었는지, Codex는 셸 푸터의 `Output:` 뒤가 비었는지로 판정합니다. 브리지 JSON 봉투(`is_error`)는 종전대로 셉니다.
- 명령어 이름으로 탐색성 호출을 걸러내는 방식은 채택하지 않았습니다. 실측에서 이득이 작고(아래), 명령어 파싱은 `cd a && rg b` 같은 복합 명령에서 바로 깨집니다.

### 실측

로컬 transcript 기준 종료코드 ≠ 0 중 본문이 빈 비율은 Claude 483건 중 16건(3%), Codex 1,714건 중 347건(20%)입니다. 세션 240개(Codex 120 + Claude 120) 재추출 결과 `error` 합계는 Codex 99 → 92, Claude 175 → 173이고 **batch 트리거(`n>=5`) 세션 수는 변하지 않았습니다**. 신호의 정의를 정확히 하는 변경이지 임계 동작을 바꾸는 변경이 아닙니다.

### 업데이트 후 해야 할 일

없습니다. 다음 `/metrics`·`/harvest`의 `backfill.sh`가 이벤트를 재추출합니다.

## v0.22.3 (2026-09-13)

`guard_block`·`permission_deny` 판정을 실측 형태에 맞춰 좁히고, 툴을 알 수 없는 결과에 폴백을 둡니다. 로컬 transcript 전수 대조에서 이 변경 전후 수치는 동일합니다(guard_block 51, permission_deny 3) — 지금 잡히는 신호는 그대로 두고, 놓칠 수 있는 경로만 막습니다.

### 버그 수정

- **툴을 알 수 없는 결과에서도 훅 차단을 센다.** `guard_block`은 0.22.2에서 편집 툴(Edit/Write/MultiEdit/NotebookEdit)의 `is_error` 결과로 한정했는데, `tool_use_id`가 없는 구형 transcript나 압축으로 `tool_use`가 사라진 결과는 툴을 알 수 없어 진짜 차단까지 빠질 수 있었습니다. 이제 툴을 못 알아내는 결과는 **줄 시작 접두어**만으로 판정합니다. `git log` 출력처럼 줄 중간에 문구가 섞인 경우는 여전히 제외됩니다.
- **차단 메시지의 실제 래퍼를 인식한다.** Claude Code는 훅 stderr를 `PreToolUse:<툴> hook error: [<훅 경로>]: ` 로 감싸 tool_result에 넣습니다. 실측 차단 51건이 전부 이 형태였고, 접두어 판정이 이 래퍼를 허용합니다.
- **`permission_deny`의 사장 분기를 제거한다.** 로컬 transcript의 `is_error` tool_result 576건 중 실제 거부는 `The user doesn't want to proceed with this tool use.` 한 형태뿐이었고, 소문자 `user rejected`로 시작하는 결과는 한 건도 없었습니다. 관측되지 않는 분기를 지우고 fixture를 실제 메시지로 교체했습니다. Codex 어댑터는 브리지 봉투(`is_error`) 안에서 문구를 찾는 방식 그대로입니다 — 로컬 corpus에 실제 Codex 거부 사례가 없어 봉투의 정확한 문구를 확정하지 못했습니다.

### 업데이트 후 해야 할 일

없습니다. 다음 `/metrics`·`/harvest`의 `backfill.sh`가 이벤트를 재추출합니다.

## v0.22.2 (2026-09-12)

`guard_block`·`error`·`permission_deny` 신호가 문구 매칭으로 부풀던 문제를 고칩니다. 첫 `/harvest`(ai-harness 프로젝트)가 이 가짜 신호로 열린 분석 batch를 정독한 결과입니다.

### 버그 수정

- **Claude `guard_block`은 편집 툴의 `is_error` 결과에서만 셉니다.** 지금까지는 tool_result 본문 어디든 `[Direct edit guard]`가 있으면 차단으로 집계돼, `git log` 출력의 커밋 메시지(#18)·PR 본문·AGENTS.md Read가 모두 차단으로 잡혔습니다. ai-harness 30일 통계의 guard_block 18건(4세션)은 전부 이 경우였고 실제 차단은 0건이었습니다. 가드 훅은 Edit/Write/MultiEdit/NotebookEdit에만 걸리므로 `tool_use_id`로 호출 툴을 확인해, `Exit code 1`로 끝난 Bash 출력에 같은 문구가 섞인 경우(`is_error`이지만 차단 아님)를 제외합니다.
- **Claude `permission_deny`는 `is_error` 결과가 거부 문구로 시작할 때만 셉니다.** 추출기 소스(`extract-claude.jq`) Read, PR 본문, 커밋 메시지에 들어 있던 `doesn't want to proceed`·`user rejected` 문구가 거부로 잡히던 문제를 고칩니다. ai-harness 두 번째 `/harvest` batch의 permission_deny 4건(3세션)이 전부 이 경우였습니다.
- **Codex `guard_block`은 출력 줄 시작의 접두어만 셉니다.** 줄 중간에 섞인 같은 문구는 무시합니다.
- **Codex `error`는 실패한 호출만 셉니다.** 출력 본문의 `isError`/`is_error` 단어를 세던 것을, 브리지 JSON 봉투(`{"is_error":true,...}`로 시작) 또는 Codex CLI 셸 푸터의 `Process exited with code N`(N≠0)으로 바꿨습니다. React 소스의 `isError &&`나 `cat`한 스크립트 본문이 오류로 잡혀 분석 batch를 `errors` 사유로 열던 문제(batch 오류 35건 중 실제 0건)가 사라지고, 반대로 지금까지 0으로 보이던 실제 셸 실패가 Claude와 같은 기준으로 집계됩니다.
- **Codex `permission_deny`도 브리지 봉투가 `is_error`일 때만 셉니다.** Claude 쪽과 기준을 맞춰, 출력에 인용된 거부 문구와 AskUserQuestion의 `clarify` 선택을 제외합니다.

### 업데이트 후 해야 할 일

없습니다. 다음 `/metrics`·`/harvest`의 `backfill.sh`가 이벤트를 재추출하면서 기존 세션의 수치도 다시 계산됩니다.

## v0.22.1 (2026-09-11)

`/harness-init`이 역할 페르소나를 만들 때 `model` frontmatter를 빠뜨리는 문제를 고칩니다.

### 버그 수정

- **역할 agent `model` 누락** — 모델 매핑 표는 있었지만 생성 단계가 이를 지키지 않아 `.claude/agents/*.md`에 `model` 없이 생성되는 경우가 있었습니다. Claude Code는 `model`이 없으면 부모 세션 모델을 상속하므로, reviewer가 sonnet으로 내려가거나 developer가 opus로 올라가 등급 설계가 무력화됐습니다. 이제 `model` 없는 역할 agent는 생성 실패로 취급하고, **보고보다 먼저** 실행하는 마무리 self-check가 `.claude/agents/*.md`와 `.codex/agents/*.toml`의 `model` 누락을 직접 검사합니다. 선택하지 않은 도구 디렉터리에서 오탐이 나지 않도록 `nullglob`을 켜고, Codex 쪽은 `model_reasoning_effort`와 구분되게 `^model[[:space:]]*=`로 검사합니다.
- **`docs-updater`가 문서에 없는 채로 생성되던 문제** — `docs-updater`는 실제로 생성되는 역할 페르소나인데 생성 구조 목록에도, 모델 매핑 표에도 없었습니다. 참조할 기본값이 없어 `model`도 함께 빠졌습니다. 생성 구조(`.claude/agents/`, `.codex/agents/`)와 매핑 표(`sonnet`)에 모두 추가했습니다. 표에 없는 역할을 새로 만들면 기본 모델도 표에 함께 추가하도록 규칙을 명시했습니다.

### 동작 변경

- `/harness-init --sync` 계획에 **역할 agent `model` 드리프트** 항목이 추가됩니다. 이전 버전이 `model` 없이 생성한 페르소나를 찾아 표 기본값 한 줄 추가를 제안하며, 적용은 다른 항목과 같이 사용자 승인 뒤에 합니다.

### 업데이트 후 해야 할 일

- 0.22.0 이하에서 초기화한 프로젝트는 `/harness-init --sync`로 `model` 누락을 확인하세요. 페르소나는 관리 생성물이 아니라 manifest 해시 충돌은 없으며, `.claude/agents/*.md` frontmatter에 `model:` 한 줄을 직접 추가해도 됩니다.

## v0.22.0 (2026-09-07)

여러 독립 저장소를 한 폴더에 두고 작업하는 경우를 `/harness-init`이 인식합니다. 이 릴리스는 라우팅 층까지이며, 세션 계측을 저장소별로 나누는 작업은 다음 버전에서 이어집니다.

### 새 기능

- **workspace 모드** — git 저장소가 아닌 상위 폴더에서 `/harness-init`을 실행하면 하위의 독립 git 저장소를 감지하고, 둘 이상이면 라우팅 전용 `AGENTS.md`와 `.ai-harness/workspace.json`만 만듭니다. 멤버 저장소의 하네스는 건드리지 않습니다. 라우팅 AGENTS.md는 작업 파일 경로로 멤버를 정해 그 멤버의 `AGENTS.md`와 워크플로 문서를 먼저 읽게 하고, 멤버 둘 이상을 건드리는 교차 작업 규칙(멤버별 브랜치·PR, 컨벤션 분리, 제공자 → 소비자 순서)을 담습니다.
- **멤버 init 후속 단계(opt-in)** — 하네스가 없는 멤버는 표기만 하고, 사용자가 고른 멤버만 한 번에 하나씩 기존 절차로 초기화합니다. 두 번째 멤버부터는 앞 멤버의 인터뷰 답을 기본값으로 제안하고, 한 번에 최대 3개까지만 처리합니다. 기본값은 전부 해제라 다른 팀 저장소에 합의 없이 하네스가 생기지 않습니다.
- **`scripts/workspace-scan.sh`** — `scan`은 `.git` 디렉터리만 멤버 후보로 삼아 서브모듈·worktree를 제외하고, 같은 저장소의 clone은 하나로 접고(`also_paths`), 멤버 `harness.json`의 정책을 실측하며, 기존 manifest가 있으면 `diff`를 냅니다. 폴더명으로만 식별되는 저장소(`id_source: path`)는 접지 않고, 다른 멤버 안에 중첩된 `.git`은 멤버로 잡지 않습니다. `write`는 manifest를 기록하며 git 저장소 안이거나 독립 저장소가 둘 미만이면 첫 생성을 거부합니다.

### 동작 변경

- `project_id_for_cwd`가 cwd의 `.ai-harness/workspace.json`을 git 판정보다 먼저 봐서 workspace 세션을 `workspace_id`로 귀속합니다. 단일 저장소·worktree·모노레포의 project_id는 바뀌지 않습니다.

### 알려진 한계

- Claude Code는 cwd의 `.claude/`만 로드하므로 workspace 세션에서는 멤버의 슬래시 커맨드·페르소나·편집 가드가 동작하지 않습니다. 라우팅 AGENTS.md가 워크플로 문서를 직접 읽도록 안내하는 것으로 우회합니다. 한 저장소 안의 깊은 구현은 그 저장소에서 세션을 여세요.
- workspace 세션의 편집·문서 읽힘은 아직 멤버별로 귀속되지 않습니다.

### 업데이트 후 해야 할 일

없습니다. 기존 프로젝트 하네스 생성물 변경 없음 — `/harness-init --sync` 불필요. workspace 모드는 해당 폴더에서 `/harness-init`을 실행할 때만 켜집니다.

## v0.21.0 (2026-09-02)

`/harvest`가 자기 개선의 효과를 스스로 채점하고, 노이즈 분석을 싸게 끝냅니다. Prime Agent의 continual-harness refinement 설계에서 규율만 이식했습니다.

### 새 기능

- **결과 검증 루프** — 개선 PR을 만들 때 `mark-reviewed --expected "<검증 기준>"`으로 기대효과를 기록하면, 다음 `/harvest`가 그 기준을 새 batch 신호와 대조해 지난 개선을 채점합니다. 같은 패턴이 재발했으면 강화안 또는 revert PR을 제안해, 효과 없는 규칙이 하네스에 쌓이는 것을 막습니다. `--expected` 없이 기록한 개선(기존 기록 포함)은 검증 대상에서 제외되므로 하위 호환입니다.
- **정독 게이트** — 가장 비싼 스텝(transcript 정독) 전에 batch 신호와 교정 마크 스니펫만으로 정독 가치를 판단합니다. 노이즈 batch는 정량 분석과 보고만 하고 `no-change`로 종료합니다. 정량 해석·이전 개선 검증·보고는 게이트 결과와 무관하게 항상 수행합니다.
- **최소 아티팩트 라우팅** — 개선안을 가장 작은 단위로 보냅니다: 반복 위임 역할→페르소나, 반복 절차→workflows, 불변 사실→docs, 좁은 행동 정책→AGENTS.md constraint. AGENTS.md 비대화를 막습니다.

### 업데이트 후 해야 할 일

없습니다. 프로젝트 하네스 생성물 변경 없음 — `/harness-init --sync` 불필요. 다음 `/harvest`부터 새 절차(8단계)가 적용됩니다.

## v0.20.0 (2026-09-01)

### 새 기능

- **프론트엔드 판단 Skill 5종** — React/TypeScript 저장소에서 판단이 필요한 자리를 커버합니다. `frontend-fundamentals`(코드 품질 4축 리뷰), `declarative-code`(추상화를 올릴지 판단 + 컴포넌트 API 설계), `frontend-testing`(테스트를 쓸지·어느 층위인지 결정), `no-unnecessary-effects`(`useEffect` 결정 트리), 그리고 FSD 프로젝트용 `feature-sliced-design`(FSD v2.1 구조). 전역 플러그인 Skill이 아니라 `/harness-init`이 **프론트엔드로 감지된 프로젝트에서만** 프로젝트 로컬 Skill로 생성합니다(백엔드 저장소엔 노출 안 됨). `feature-sliced-design`은 FSD를 감지했거나 사용자가 opt-in할 때만 추가합니다. 프로젝트 고유 사실(디자인 시스템·선언 사다리·FSD 여부)은 `.ai-harness/docs/frontend.md`에 실측으로 채우고 Skill이 이를 우선합니다. stack(`frontend`/`fsd`) 게이트로 동기화 대상을 거릅니다.

  `feature-sliced-design`과 `no-unnecessary-effects`는 각각 [feature-sliced/skills](https://github.com/feature-sliced/skills), [Cst2989/react-tips-skill](https://github.com/Cst2989/react-tips-skill)의 사본으로 둘 다 MIT 라이선스입니다. 저작권·라이선스 전문은 `THIRD-PARTY-LICENSES.md`에 있습니다. 상류 변경은 원본에서 다시 가져옵니다.

## v0.19.0 (2026-09-01)

기능 개발·버그 수정·검토 Dynamic Workflow가 플러그인이 아니라 프로젝트에 설치됩니다. **기존 하네스 프로젝트는 `/harness-init --sync`가 필요합니다.**

### 달라진 점

- **`/ai-harness:implement-feature`, `/ai-harness:fix-bug`, `/ai-harness:review`가 사라집니다.** 이 셋은 플러그인 전역 커맨드라 하네스가 없는 프로젝트에서도 목록에 떴지만, 직접 호출하면 `approval_required`만 반환하는 막다른 길이었습니다. 하네스가 있는 프로젝트에서는 진입점(`/implement-feature` 등)과 이름이 겹쳐 어느 쪽을 불러야 하는지 알기 어려웠습니다.
- **대신 `/harness-init`이 `.claude/workflows/`에 스크립트를 생성합니다.** Claude 통합을 선택한 `standard` 프로젝트에만 생깁니다. 프로젝트 진입점이 승인된 Brief와 함께 절대 경로를 `scriptPath`로 넘겨 호출합니다.
- **강제력은 그대로입니다.** 스키마로 검증되는 리뷰 루프, blocking finding이 남으면 완료를 반환하지 못하는 판정, `interrupted`·`review_incomplete`·`user_decision_required` 미완료 상태가 모두 유지됩니다. 실행 위치만 바뀌었습니다.

### 업데이트 후 해야 할 일

기존 하네스 프로젝트에서 `/harness-init --sync`를 실행하면 아래 3개가 **추가 가능** 항목으로 잡힙니다. `--sync --apply`로 적용하세요.

- `.claude/workflows/implement-feature.js`
- `.claude/workflows/fix-bug.js`
- `.claude/workflows/review.js`

Codex만 쓰는 프로젝트에는 해당하지 않습니다. Dynamic Workflow는 Claude Code 2.1.154 이상 전용이며, 사용할 수 없어도 기능 개발·버그 수정·검토 흐름은 현재 세션에서 그대로 유지됩니다.

## v0.18.0 (2026-08-30)

업데이트 알림이 더 안정적으로 도착하고, 업데이트를 적용한 뒤 무엇이 남았는지 알려 줍니다. 별도의 조치는 필요 없습니다.

### 새 기능

- **버전 스큐 알림** — 플러그인을 업데이트해도 실행 중인 세션은 재시작 전까지 이전 버전을 로드한 채 돕니다. 이제 설치된 버전과 현재 세션이 로드한 버전이 다르면 세션 시작 시 알려 줍니다.

  ```
  ai-harness 설치 버전은 0.18.0이지만 이 세션은 0.17.1을 로드했습니다. 새 세션을 시작하면 적용됩니다.
  ```

  업데이트 직후 "적용했는데 동작이 그대로"인 상황의 이유를 바로 알 수 있습니다.

### 개선

- **릴리스 조회가 세션 시작을 막지 않습니다.** 세션 시작 hook은 3초 예산을 여러 확인과 나눠 쓰기 때문에 조회 타임아웃이 1~2초로 빠듯했고, 느린 회선이나 VPN에서는 일상적으로 실패했습니다. 조회를 **세션 종료 시점**으로 옮기고 타임아웃을 넉넉히(연결 2초, 전체 5초) 잡았습니다. 세션 시작은 이미 받아 둔 캐시만 읽습니다.
- **조회가 이벤트 수집을 방해하지 않습니다.** 세션 종료 처리에서 조회는 수집이 모두 끝난 뒤 마지막에 돌아, 느린 네트워크가 활동 기록 수집을 지연시키거나 잃게 하지 않습니다.
- **릴리스 발행 누락을 CI가 잡습니다.** 태그만 올라가고 릴리스 노트가 없으면 `notes_url`이 404가 되고 `/harness-update`가 변경점을 요약하지 못합니다. 이제 태그와 `release.json`의 버전·URL 일치, 그리고 노트 발행 여부를 태그 push 시점에 검증합니다.

### 알아 둘 점

새로 설치한 직후에는 캐시가 비어 있어 첫 업데이트 알림이 한 세션 뒤로 밀립니다. 확인 주기가 24시간이라 실질적인 영향은 없습니다.

### 새 설정 (선택)

```bash
HM_UPDATE_CONNECT_TIMEOUT=2      # 릴리스 조회 연결 타임아웃(초)
HM_UPDATE_MAX_TIME=5             # 릴리스 조회 전체 타임아웃(초)
```


## v0.17.1 (2026-08-28)

업데이트 알림이 조용히 사라지던 문제를 고쳤습니다. 별도의 조치는 필요 없습니다.

### 수정

- **실패한 릴리스 조회가 24시간 알림 주기를 소비하지 않습니다.** 이전에는 조회 실패도 성공처럼 `checked_at`을 갱신해, 일시적인 네트워크 오류 한 번이 하루 동안 업데이트 알림을 삼켰습니다. SessionStart hook의 3초 제한 때문에 조회 타임아웃이 1~2초로 짧아 실패가 어렵지 않게 발생합니다. 이제 성공한 조회만 24시간 주기를 갱신하고, 실패는 기본 15분에서 6시간까지 배가되는 별도 백오프로 재시도하며 성공 시 초기화됩니다.
- **손상된 상태 캐시가 버전 확인을 중단시키지 않습니다.** `~/.ai-harness/update-check.json`의 값이 손상되면 확인 스크립트가 오류로 종료됐고, hook이 그 오류를 버리므로 알림만 조용히 사라졌습니다.
- **0으로 시작하는 설정값이 상태 파일을 고착시키지 않습니다.** `HM_UPDATE_CHECK_HOURS=08`처럼 0-패딩 값을 넣으면 산술 확장이 8진수로 읽어 실패했고, 상태 파일이 기록되지 않아 이후 모든 세션이 같은 오류를 반복했습니다. 이제 유효하지 않은 값은 기본값으로 되돌아갑니다.

### 개선

- **`/harness-update`가 버전 번호만 알리지 않습니다.** 새 버전이 있으면 해당 버전의 릴리스 노트를 읽어 달라진 동작·새 진입점·이동하거나 제거된 진입점과 필요한 후속 조치를 요약하고, 적용 후에도 같은 요약을 제시합니다.
- **`release.json`이 릴리스 목록 대신 해당 버전의 태그를 가리킵니다.** 어떤 변경인지 특정할 수 있습니다.

### 새 설정 (선택)

```bash
HM_UPDATE_RETRY_MINUTES=15       # 조회 실패 후 첫 재시도 간격. 0이면 백오프 없음
HM_UPDATE_RETRY_MAX_MINUTES=360  # 연속 실패 시 백오프 상한
```


## v0.17.0 (2026-08-28)

0.16.0 이후 누적된 변경입니다. **기존 프로젝트는 업데이트 후 `/harness-init --sync`가 필요합니다.**

### 달라진 진입점

- **`/understand-change`가 플러그인 전역 Skill이 되었습니다.** 이전에는 `standard` 초기화가 프로젝트마다 사본을 생성했지만, 이 워크플로는 테스트·git 정책 같은 프로젝트 계약을 담지 않아 모든 프로젝트에서 동일한 파일이었습니다. 이제 플러그인이 직접 제공하며, 런타임에 `.ai-harness/workflows/understand-change.md`를 읽어 프로젝트별 조정을 받습니다.
- 호출 경로가 `/ai-harness:understand-change`로 바뀝니다.

#### 업데이트 후 해야 할 일

기존 프로젝트에 남은 0.16.0 사본은 새 스킬을 가립니다. `/harness-init --sync`로 계획을 확인하고 `--sync --apply`로 정리하세요. 대상:

- `.agents/skills/understand-change/SKILL.md`
- `.claude/commands/understand-change.md`
- `.ai-harness/workflows/understanding-change-graph.json`

카탈로그에서 빠진 생성물이 manifest에 남아 있던 문제를 위해 retired 목록과 forget 명령을 추가했으므로, 동기화 계획이 이 세 파일을 명시적으로 제안합니다.

### 개선

- **동기화 계획에 protected-file 제안 표시** — 새 진입점이 절반만 등록되는 것을 막습니다. 참조된 `.ai-harness/workflows/<name>.md`가 없으면 `workflow_body_missing`, AGENTS.md 커맨드 표에 새 커맨드가 없으면 `agents_md_reference`로 표시하고, AGENTS.md 행 추가는 사용자 승인 후에만 적용합니다.
- **메트릭 오탐 수정** — `guard_block`이 AGENTS.md 본문의 "Direct edit guard" 문구에도 매칭돼 AGENTS.md를 읽을 때마다 hook 차단으로 집계됐습니다(실측 30일: 106건 전부 오탐, 실제 차단 0건). 이제 hook stderr 접두사 `[Direct edit guard]`만 매칭합니다. AskUserQuestion의 "clarify" 응답이 `permission_deny`로 세지던 문제도 함께 수정했습니다.
- **Codex `harness_doc` 누락 수정** — 한 exec에 여러 문서를 읽으면(`sed A && sed B`) 첫 건만 집계돼 doc_read 커버리지가 낮게 나왔습니다. 이제 모든 매치를 기록합니다.
- **guard hook 출력 계약 명시** — `harness-init`이 생성하는 guard hook은 `[Direct edit guard]` 접두사를 반드시 출력해야 합니다. 접두사가 없으면 실제 차단이 `/metrics`·`/harvest`에서 조용히 사라집니다.


## v0.16.0 (2026-08-23)

첫 공개 태그 릴리스입니다. Claude Code와 Codex CLI에서 프로젝트별 AI 작업 규칙을 만들고, 실제 작업 기록으로 개선하는 듀얼 플러그인입니다.

### 새 기능

- **`/understand-change` 워크플로** — `standard` 초기화가 생성하는 프로젝트 로컬 변경 설명 진입점. 변경의 배경·직관·실행 흐름·위험·직접 검증을 small/standard/deep 깊이로 설명하고, standard 이상에서는 이해 확인 문제를 제공합니다. 그래프 계약(`understanding-change-graph.json`)과 전용 검증 스크립트 포함.
- **Codex 활동 메트릭 확장** — Codex rollout에서 수집하는 활동 범위를 넓히고, 이벤트 버전을 v3로 올려 기존 Codex 이벤트를 backfill에서 자동 재추출합니다.

### 개선

- lock 회수·프로젝트 키 인코딩을 `lib.sh` 공용 헬퍼로 통합해 `harvest-queue.sh` / `health.sh` / `prune.sh`의 중복 구현 제거
- `stats.jq` 세션 소속 판정을 배열 스캔에서 객체 lookup으로 교체 (이벤트 누적 시 성능)
- `/ai-harness:review` Dynamic Workflow와 `templates/`·`tests/` 구조를 문서에 반영

### 라이선스

- **MIT 라이선스 채택** — LICENSE 파일 추가, 두 플러그인 매니페스트에 `license` 필드 선언
