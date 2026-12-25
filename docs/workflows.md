# 작업 흐름

[← README](../README.md)

<a id="project-sync"></a>

## 기존 프로젝트 하네스 업데이트

플러그인 업데이트와 프로젝트 하네스 업데이트는 분리됩니다.

```text
/harness-update --apply          # 플러그인·hook·템플릿 업데이트
프로젝트 루트에서
/harness-init --sync             # 변경 계획만 확인 (파일 변경 없음)
/harness-init --sync --apply     # 안전한 생성물 동기화
```

저장소 하네스(`harness.json`의 `harness_version`)가 플러그인보다 뒤처져 있으면 세션 시작 때 한 번 알립니다(저장소·플러그인 버전 조합당 1회, workspace 루트는 `workspace.json` 기준). 사람이 돌리지 않아도 따라오게 하려면 [자동 sync](automation.md#auto-sync)를 켭니다.

`harness-init`은 [`managed-files.json`](../templates/managed-files.json)을 단일 출처로 사용해 현재 수준·도구 통합에 필요한 관리 생성물을 결정하고, `harness.json`의 `managed_files`에 저장된 마지막 생성 해시와 현재 파일을 비교합니다.

| 파일 상태 | `--sync --apply` 동작 |
|---|---|
| 새 파일 | graph, 로컬 Skill/command, agent 설정 같은 관리 생성물을 추가 |
| `unchanged` | 이전 생성 뒤 수정되지 않은 관리 파일만 최신 템플릿으로 갱신 |
| `modified` | 현재 파일과 제안 변경의 diff를 보여 주고 파일별 승인 뒤 갱신 |
| `untracked` | 이전 버전에 해시 이력이 없는 기존 파일. 자동 덮어쓰기 없이 diff와 승인을 요구 |
| 보호됨 | `AGENTS.md`, `.ai-harness/docs/`, 사람이 작성한 workflow 본문. 자동 갱신하지 않고 개선 제안만 표시 |
| `excluded` | 사용자가 뺀 생성물(`harness-sync-state.sh exclude`). 다시 추가하지 않음. 되돌리기는 `include` |
| `orphaned` | 설정에서 integration·stack을 빼거나 역할을 기존 에이전트에 넘겨 더는 생성하지 않는 파일. 확인 뒤 삭제 |

처음 `managed_files`를 지원하는 버전으로 동기화하는 기존 프로젝트는, 기존 파일을 `untracked`로 안전하게 취급합니다. 따라서 기존 프로젝트 지식이나 사용자 수정이 자동으로 사라지지 않습니다. 설정 자체를 바꾸려면 `/harness-init --reconfigure`를 사용하고, 인자 없이 실행하면 동기화·설정 변경·둘 다 중 선택할 수 있습니다.

<a id="repo-kind"></a>
기획 저장소와 그 저장소를 따르는 코드 저장소는 manifest의 선택 필드로 표시합니다. init은 문서 폴더로 이뤄진 저장소(`scripts/product-scan.sh scan`의 후보)를 사용자가 기획 저장소로 확정하면 인터뷰 답으로 `kind`·`code_paths`·`code_repos`·`product`를 쓰고, sync는 이 필드를 바꾸지 않은 채 `scripts/harness-manifest.sh validate`로 형식 위반만 보고하며 `kind`·`code_paths`로 관리 생성물을 거릅니다(기획 저장소는 `/product-plan`, 구현 워크플로는 `code_paths`가 있을 때만). 형식·판정 규칙은 [설정 › 저장소 종류](configuration.md#repo-kind)에 있습니다.

| 무엇 | 어디 | 누가 |
|---|---|---|
| 저장소 종류: `kind` | `harness.json` `kind`: `code`(생략 시) \| `product` | 팀(PR) |
| 기획 저장소 안에서 코드 규칙을 적용할 경로 | `harness.json` `code_paths`(글롭 배열, `kind:"product"` 전용) | 팀(PR) |
| 기획 저장소와 연결된 코드 저장소 | `harness.json` `code_repos`: `"workspace"` \| 경로 배열(`kind:"product"` 전용) | 팀(PR) |
| 코드 저장소가 따르는 기획 저장소 | `harness.json` `product_repo`: `{path, policy_glob, branch:"same-as-code"}`(코드 저장소 전용). 있으면 Preflight가 같은 이름 브랜치의 정책을 먼저 읽고, `domain.md`는 정책 절 포인터와 구현만 적으며, docs-updater가 정책 쪽 변경을 제안한다. feature·bug-fix 러너는 Brief에 근거 정책 절(`policy_refs`)을 요구하고 review가 diff의 값을 정책 절과 대조한다(아래 "근거 정책" 행). 경로가 이 PC에 없으면 경고만 한다(`harness-manifest.sh product-repo`, [설정](configuration.md#repo-kind)) | 팀(PR) |
| 디자인 시스템 위치: `design_system` | `harness.json` `design_system`: `{rules, package, tokens, surfaces}`(두 종류 공통, `surfaces`는 제품 표면별 값 — `design-system --surface <id>`·`design-surfaces`). `rules`는 상대 경로 또는 `product_repo:<경로>`(기획 저장소 안 문서). 있으면 design-audit·design-screen·design-system-builder가 `## 디자인 점검`보다 먼저 이 위치를 읽는다(`harness-manifest.sh design-system`, [설정](configuration.md#repo-kind)) | 팀(PR) |
| UX 라이팅 규칙 위치: `ux_writing` | `harness.json` `ux_writing`: `{rules}`(두 종류 공통). `rules`는 상대 경로 또는 `product_repo:<경로>`(기획 저장소 안 문서), 생략하면 `.ai-harness/docs/ux-writing.md`. `ux-writing-lint.py`·ux-writing-audit·ux-writing-builder와 `implement-feature`·`fix-bug` 진입점(UI 문구를 쓸 때)이 이 위치를 읽는다(`harness-manifest.sh ux-writing`, [설정](configuration.md#repo-kind)) | 팀(PR) |
| 하네스 진입점 위치: `entrypoints` | `harness.json` `entrypoints`: `{claude: ".claude/commands" \| "none"}`(두 종류 공통). `"none"`이면 `.claude/commands/*` 진입점을 만들지 않고 sync가 drift로 잡지 않으며(이전 생성물은 `entrypoints_disabled` orphan), AGENTS.md에 러너 직접 시작 명령(`workflow-driver.sh start --workflow ...`)을 싣는다. `.claude-plugin/plugin.json`이 `.claude/commands`를 내보낼 때 init이 묻는다([설정](configuration.md#repo-kind)) | 팀(PR) |
| 같은 계약을 쓰는 다른 저장소: `related_repos` | `harness.json` `related_repos`: `[{name, path, contract_paths}]`(두 종류 공통, `contract_paths`는 선택). 있으면 reviewer가 경계 밖 영향을 볼 때 그 저장소의 계약 경로를 `git -C <path> show <ref>:<file>`로 읽기만 하고, 없거나 경로가 이 PC에 없으면 그 위험을 `unproven`으로 표시한다(`harness-manifest.sh related-repos`, [설정](configuration.md#repo-kind)) | 팀(PR) |

<a id="feature-delivery"></a>

## 기능 개발 흐름: `/implement-feature`

이것은 플러그인 기본 Skill이 아니라 `standard` 초기화가 만든 프로젝트 로컬 Skill/command입니다. 프로젝트의 기존 규칙을 우선하며, 아래 전달 흐름으로 기능 개발을 일관되게 수행합니다.

```mermaid
stateDiagram-v2
    [*] --> discover
    discover --> brief
    brief --> approval
    approval --> brief: 범위 변경 또는 미승인
    approval --> deliver: 명시적 승인 또는 HM_APPROVAL auto
    deliver --> review
    review --> publish: blocking finding 없음
    review --> repair: blocking finding 있음
    repair --> review: 검증 통과
    repair --> user_decision: 그래프 수리 한도 도달·제품 판단 필요
    publish --> done: git_policy대로 커밋·push·PR (허용 안 되면 건너뜀)
    publish --> user_decision: push·PR 실패
    publish --> merge: 개인 단계 merge·deploy, 원격 CI 통과 뒤
    merge --> post_merge_verify: 병합 조건 충족·병합
    merge --> sync_base: 기준 브랜치 충돌만으로 막힘
    publish --> sync_base: 원격 CI가 기준 브랜치 충돌로 시작되지 않음
    done --> sync_base: sync-base 명령(바깥 병합 게이트가 base 충돌 보고)
    merge --> user_decision: 변경 요청·head 이동 등
    sync_base --> remote_ci: base 병합·검사 재통과·일반 push
    sync_base --> user_decision: 한도·풀지 못한 충돌·검사 실패
    post_merge_verify --> done: 병합 후 검증 통과
    post_merge_verify --> user_decision: 병합 후 검증 실패 (되돌리지 않음)
```

1. **계획** — 범위·비범위·검증 케이스·예상 변경 파일·검증 계획을 `Implementation Brief`로 제시합니다. 명시 승인 전에는 코드나 테스트 파일을 수정하지 않습니다. 개인 설정이 `HM_APPROVAL=auto`면 판단이 갈리는 점을 추천안으로 정해 근거와 함께 Brief·PR 본문의 "결정 사항"에 남기고, 사람만 정할 수 있는 것이 없으면 바로 진행합니다. 화면이 바뀌는 작업(Brief의 `ui_scenarios`가 있음)이면 Brief에 `## 디자인` 절(디자인 방향, 재사용할 컴포넌트·토큰, 새로 만들 것)을 더하고, 화면 변경이 없으면 이 절이 없습니다. 이웃 화면이 없는 새 화면이면 Brief가 시안 2~3개와 추천·추천 이유를 내고, 승인 전에 `design_options` 노드가 시안마다 HTML과 캡처를 실행 디렉터리(`design-options/`, 저장소 밖)에 그려 `## 디자인 시안` 절에 경로를 남깁니다. 사람이 띄운 실행은 결정 대기로 멈춰 시안을 고르게 하고(`resume --decide DESIGN=<KEY>`), 무인 실행은 추천 시안으로 진행하며 선택 이유와 고르지 않은 시안 캡처를 PR 본문 "디자인 시안" 절에 남깁니다. 캡처가 빠지면 사람 판단(`user_decision`)으로 끝납니다.
2. **구현** — 승인된 검증 케이스마다 결과를 남깁니다. 화면이 바뀌는 작업이면 설치된 `design-screen` 스킬을 안내하고(스킬이 없으면 안내만 빠집니다), 결과가 Brief 디자인 절의 재사용 목록(`design.reuse`)을 쓰고 새로 만들 것(`design.new`)만 새로 만들었는지 리뷰가 diff로 대조합니다. TDD 강제 프로젝트에서는 Red 실패 증거(새 테스트가 구현 전에 실패한 출력)를 남기고 Red → Green → Refactor를 지키고, 그 외에는 프로젝트 테스트 정책을 따릅니다.
3. **검토 루프** — acceptance case와 diff를 검토합니다. blocking finding은 원인별 수정 → targeted/전체 검증 → 재검토로 해소를 확인합니다. 그래프의 수리 한도(`limits.max_repair_attempts`, 기본 10)에 이르거나 제품 결정이 필요하면 추측하지 않고 사용자에게 넘깁니다.
4. **PR** — `git_policy`가 `pr-only`면 커밋·일반 push·PR 생성까지 하고(PR 도구·검토자는 프로젝트 워크플로의 기본 규칙), `direct`면 커밋·일반 push까지 합니다. force push는 어느 정책에서도 하지 않고, 병합은 [개인 자동화 단계](#delivery-level)가 `merge`·`deploy`일 때 러너만 합니다(아래 [병합](#merge-policy)). 정책이 없으면 이전처럼 커밋하지 않고 끝납니다.

같은 대화 안에 승인된 동일 범위의 Brief가 있으면 재승인 없이 구현을 이어갑니다. explorer, test-engineer, developer, reviewer 역할이 설정된 경우에만 독립적인 작업을 위임하며, 작은 작업은 단일 세션에서 동일한 순서를 지킵니다.

### Codex와 Claude 실행 방식

생성에 쓰는 [기능 개발 템플릿의 그래프 계약](../templates/implement-feature/references/feature-delivery-graph.json)은 노드, 전이, 쓰기 허용 시점, 종료 조건을 한곳에서 정의합니다.

| 도구 | 실행 방식 |
|---|---|
| 그래프 러너 (Codex·Claude 공통) | 러너가 있으면 진입점이 대화 안에서 `start` → `revise` → 사용자가 `승인` 입력 → `resume`으로 그래프를 실행합니다(`HM_APPROVAL=auto`면 `start` 한 번으로 PR까지). 승인 전에 Bash를 쓰는 노드가 돈 실행(bug-fix 재현·review 검사·polish 측정·plan PRD 초안 등)은 대화의 `승인`을 받지 않고 터미널 `approve`로만 승인합니다(아래 [터미널 전용 승인](#terminal-only-approval)). 기능 개발·버그 수정·저장소 정리·변경 검토가 같은 러너와 같은 게이트를 씁니다. 아래 [그래프 러너](#feature-driver)를 보세요. |
| 러너가 없을 때 | skill/command와 역할 agent(또는 단일 세션의 단계 경계)가 현재 세션에서 같은 그래프 계약을 따릅니다. |

예전에 Claude용으로 생성하던 Dynamic Workflow 사본(`.claude/workflows/*.js`)은 러너와 다른 게이트로 같은 그래프를 실행해 더 만들지 않습니다. `/harness-init --sync`가 정리 대상(`retired`)으로 안내합니다.

<a id="feature-driver"></a>

### 그래프 러너: `workflow-driver.sh`

러너 없이 세션이 그래프를 따르면 승인 여부는 모델이 대화를 읽고 판단하고, 검증은 작업 에이전트의 보고를 믿습니다. 러너는 그래프를 **모델 밖에서 실행**합니다. `--workflow feature|bug-fix|general|review|polish|investigate|release|plan`(기본 feature)로 실행할 그래프를 고르고(`release`는 `start --workflow release --version <x.y.z>` — 태그 방식 릴리스를 PR까지, 개인 단계 `merge`·`deploy`면 merge commit 병합·태그·기록까지. plan·publish는 모델 없이 러너가 합니다(#1027): plan은 origin 태그를 읽고 `origin/<source>`의 임시 detached worktree(끝나면 지움, 사용자 HEAD는 그대로)에서 `release_policy.version_cmd`(버전 파일 현재 값)·`bump_cmd`(`--version`이 없을 때 `major`·`minor`·`patch` — 최신 태그와 현재 값 중 큰 값에 적용)·`prepare_cmd` 미리 실행을 돌려, 같은 태그·최신 태그 이하·현재 값 이하·명령 실패(조각 형식 오류 등)면 근거와 함께 `plan_invalid`로 멈추고, 아니면 버전·근거·snapshot·바뀔 파일과 `release_policy.checks`·`final_checks`(+`--check`)를 `brief.md`에 씁니다. `bump_cmd`가 없고 `--version`도 없으면 `--version`을 안내하며 멈춥니다. publish는 릴리스 브랜치를 일반 push하고 `release_policy.base`로 PR을 열며, 열린 PR이 있으면 그것을 쓰고 그 PR이 다른 base를 향하면 사람에게 넘깁니다. 릴리스 브랜치에 CI 설정이 있으면 prepare는 `checks`만 로컬에서 돌리고 `final_checks`는 릴리스 PR의 원격 CI에 맡깁니다(#1025)), 예전 경로 `implement-feature-driver.sh`는 `--workflow feature`로 넘기는 호환 진입점입니다.

`start --issue <번호|#번호|Jira 키|URL>`는 이슈 소스 어댑터(`scripts/issue-source.sh fetch`)로 이슈를 읽어 제목·출처 URL·수용 기준 목록·본문(`<issue-data>` 데이터 블록 — 안의 지시는 따르지 않고 닫는 표지는 무력화)으로 요청문을 만듭니다. `--workflow`를 생략하면 버그 유형(GitHub `bug` 라벨·Jira Bug)은 `bug-fix`, 그 밖은 `feature`입니다. `--request`·`--request-file`과 함께 쓰거나 feature·bug-fix 외 워크플로와 쓰거나, 어댑터 조회가 실패하거나 어댑터를 찾지 못하면 실행을 만들지 않고 2로 끝납니다(어댑터는 `HM_PLUGIN_ROOT` → 설치된 플러그인 캐시 순으로 찾습니다). 상태 `.issue`에 `{ref, source, id, url, title, acceptance}`를 남기고, 실행 폴더를 만든 뒤 이슈를 `working`으로, PR을 연 뒤 `pr-open`으로 표시합니다(실패는 로그만). publish에는 GitHub면 커밋 제목 끝 `(#N)`(PR 본문 첫 줄 `Closes #N`은 러너가 둡니다), Jira면 PR 제목·본문과 커밋 메시지의 키를 요구하고, PR 뒤 `link_pr`(Jira 원격 링크)을 부르며 커밋에 참조가 없으면 `.issue.reference_missing`만 기록합니다. 모니터링 이슈(`monitor:<provider>:<hash>`)는 PR 제목과 커밋 메시지를 저장소 커밋 규칙을 따르는 문장으로 쓰게 하고, 기록 키는 PR 본문의 `이슈:` 줄과 브랜치 이름(`:`를 `-`로 바꾼 `<provider>-<hash>`)에만 남깁니다. 모델이 제목에 기록 키를 넣으면 러너가 지우고(남는 문장이 없으면 커밋 제목을 쓰고, 그것도 없으면 push 전에 `publish_failed`), 본문에 없으면 `이슈:` 줄을 붙이며, 커밋 참조는 검사하지 않습니다(#1310). done(0)이나 사람 판단(20)으로 끝나면 결과 상태·PR 링크·수용 기준별 충족/미충족(done은 Brief 대응표의 `covered_by`가 있으면 충족, 범위 밖 사유이거나 대응표에 없으면 미충족, 그 밖은 모두 미충족과 종료 사유. 이슈 원문에 [병합 후 표시](automation.md#post-merge-criteria)가 있는 기준은 런 상태와 상관없이 "병합 후 확인")·"남은 항목"·"병합 후 확인 항목"(표시가 있는 기준이 있을 때만)을 이슈에 코멘트로 한 번 남깁니다(`.issue.commented_at`으로 중복 방지). 러너 merge 노드로 병합하고 병합 뒤 검증까지 통과해 done으로 끝나면, 코멘트 뒤 이슈를 `done`으로 바꾸고 어댑터 `close`로 닫습니다 — 기본이 아닌 브랜치(`develop` 등) 병합은 `Closes #N`이 닫지 않기 때문입니다. 이미 닫힌 이슈는 성공으로 보고, 닫기를 지원하지 않는 출처(Jira·command, 어댑터 exit 5)는 `done` 라벨만 남깁니다. 두 경우 모두 `.issue.closed_at`으로 다시 닫지 않으며, 그 밖 실패는 progress.log에 한 줄만 남기고 런 결과는 바꾸지 않습니다(#998). 대조는 공백만 정규화한 완전 일치이므로, Brief 프롬프트는 이슈 수용 기준마다 원문 그대로인 대응표 행을 요구하고(세부 행 추가는 허용) brief 노드는 승인 모드와 상관없이 원문 행이 없는 기준이 있으면 빠진 기준을 피드백으로 Brief를 다시 쓰게 하며, 다시 쓰기 한도(`max_brief_rewrites`)를 넘으면 `incomplete`로 끝냅니다(#828). 수용 기준이 없는 이슈는 대화형이면 `warning: issue <ref> has no acceptance criteria`를 내고 계속하며, 무인 실행(`HM_INTERNAL_SESSION=1`)은 실행을 만들지 않고 `skipped: …`을 출력한 뒤 0으로 끝납니다. feature·bug-fix의 `--request`·`--request-file`에 같은 저장소 이슈 참조(맨 앞의 `#N` 또는 GitHub 이슈 URL 하나)가 있으면 같은 fetch로 본문을 읽어, `요청 원문:` 아래 원래 문장 뒤에 위와 같은 이슈 요청문을 붙여 discover·Brief에 넣습니다(#967). 상태는 `.issue`가 아니라 `.request_issue`에 남고, 수용 기준 원문 복사 지시·원문 누락 거부는 `--issue`와 같지만 이슈 쓰기(상태 라벨·결과 코멘트)는 하지 않습니다. 이슈 소스가 없거나 github가 아니거나 URL이 다른 저장소면 같은 저장소 이슈인지 판정할 수 없어 읽지 않고 stderr에 `request mentions <ref>: not read (<이유>)`를 남긴 채 요청문 그대로 진행합니다. 읽을 대상인데 조회가 실패하면 `start --request <ref>: cannot read the issue (adapter exit N): <이유>`와 함께 실행을 만들지 않고 2로 끝납니다. 플러그인 수동 진입 [`/ai-harness:issue <id>…`](skills.md)가 이슈마다 worktree를 만들고 러너를 분리해 띄워 `wait`로 기다리며 여러 이슈를 차례로 처리합니다.

**결정 묻기(#716)**: feature·bug-fix Brief는 사람만 정할 수 있는 선택지형 결정을 `ask` 목록(`{id, question, options:[{key,text}], recommended, rationale, depends_on}`, 없으면 `[]`)으로 냅니다. 러너는 그것을 실행 폴더의 `decisions.json`에 모읍니다 — 항목마다 `round`·`status`(`open` 지금 묻는다 · `answered` · `deferred` 의존 결정의 답을 기다림, 표에서는 "나중에 물음")·`answer`·`answered_by`·`answered_at`(그리고 승인으로 반영됐다는 러너 표시 `applied`). 의존이 모두 답된 미답 결정은 현재 최대 round+1로 열리고(처음은 1), 이미 답한 id는 다시 쓴 Brief가 같은 id를 내도 다시 묻지 않습니다. 결정이 없는 런은 파일을 만들지 않습니다. 답이 안 된 결정이 남으면 approval 노드 맨 앞에서 승인 모드와 상관없이 **`waiting_decision`**(exit 10)으로 멈춥니다 — 쓰기 노드 전이라 그래프 불변식은 그대로입니다. 대기에 처음 들어가거나 새 round가 열릴 때 질문 본문(번호 매긴 열린 결정·옵션·추천 ★과 근거, 확정·대기·나중에 물음 상태 표, 답하는 법, "시간이 지나도 기본값으로 확정하지 않음")을 stdout·`progress.log`에 내고, 이슈 런이면 이슈에 코멘트로 달고 `needs-decision`으로 표시합니다. 답이 안 된 결정이 5건 이상이면 질문 대신 "하위 이슈 분할 제안"(결정마다 하위 이슈 후보와 추천안)을 답니다. 코멘트는 고치지 않고 새로 답니다. `status`·`wait`도 결정 표와 `resume --decide` 안내를 보입니다.

답은 `resume --decide <ID>=<KEY|답>`(여러 번)으로 줍니다. KEY가 옵션 key와 같으면(대소문자 무시) 그 옵션, 아니면 자유 서술 답이고, `all=recommended`는 지금 열린 결정 중 추천안이 있는 것 전부입니다(명시한 ID가 우선). `--decided-by <출처>`(기본 `terminal`, 이슈 감시는 `issue:<author_id>`)가 `answered_by`에 남습니다. resume이 아닌 명령의 `--decide`, `=` 없는 값, 알 수 없는 id(가능한 id를 보임), 아직 묻지 않은 결정, 결정 대기가 아닌 런은 2로 거부하고 `decisions.json`을 바꾸지 않습니다. 아직 반영되지 않은 답은 나중 답이 덮고, 승인으로 반영된(`applied`) 답은 2로 거부하며 `revise --feedback`으로 Brief를 다시 승인받으라고 안내합니다. 답을 반영해 결정이 남으면 다시 묻고 10, 모두 답하면 이슈를 `working`으로 돌리고 답 요약을 피드백으로 approval → brief(`brief_changed_or_not_approved`)로 돌아가 Brief를 다시 씁니다. 다시 쓴 Brief는 `## 결정 기록`(결정마다 질문 → 답 — 근거 · 답한 곳 · 시각)을 담아 기존 승인 게이트를 다시 탑니다(auto는 정책, human은 승인 대기). publish는 이 절을 PR 본문 "결정 기록" 절로 옮깁니다. `--decide` 없는 resume은 결정 대기를 바꾸지 않고 10으로 끝납니다 — 시간이 지나도 기본값·추천안으로 확정하지 않습니다. 대기 중 일부 답만으로 쓰기 작업(테스트 작성 등)을 미리 하지는 않습니다.

```text
대화                                   러너 (.ai-harness/workflows/workflow-driver.sh --workflow feature)
/implement-feature 요청  ──────────▶  start   discover → brief  (읽기 전용 세션)
Brief·검증 명령을 보여 줌  ◀──────────           approval에서 체크포인트 후 멈춤 (exit 10)
"X는 빼줘"               ──────────▶  revise  approval → brief → approval
"승인"                   ──────────▶  resume  트랜스크립트에서 사용자 메시지 확인
                                               deliver → review ⇄ repair → publish → remote_ci → done / user_decision
                                               (remote_ci 실패 → repair → … → publish로 다시 push)
"Y가 빠졌다" (deliver 중) ─────────▶  revise  deliver → brief → approval (brief_revised, 실행 중이면 그 세션이 끝난 뒤)
"검사 명령이 틀렸다" (수리 한도 멈춤) ─▶  revise  user_decision → brief → approval (brief_revised, 지금 작업 트리에서 이어 감)
```

`HM_APPROVAL=auto`면 approval에서 멈추지 않고(Brief의 `needs_human`이 있거나 완료 조건 대응표가 비면 멈춤) `start` 한 번이 publish까지 갑니다.

<a id="terminal-only-approval"></a>
**터미널 전용 승인(#894)**: 대화의 `승인`은 대화 기록 파일(`$CLAUDE_CONFIG_DIR/projects/**/*.jsonl`, `$CODEX_HOME/sessions`)에서 읽습니다. 승인 전에 Bash가 열리는 노드(그래프에서 `write`이거나 `commands`·`network`·`browser`가 true인 노드 — bug-fix `reproduce`, review `inspect`, polish `measure`, plan `prd` 등)는 OS 샌드박스 없이 돌아 이 파일에 "승인"을 꾸며 쓸 수 있습니다. 그래서 러너는 그런 노드를 현재 Brief·게이트 승인 전에 띄울 때 실행 상태에 `.pre_approval_bash = {node, at}`를 남기고(노드 이름이 아니라 그래프의 도구 열로 판정, 한 번 남으면 지우지 않음), 표시가 있는 실행의 Brief 승인·수리 동의(review)·plan 게이트·workspace 멤버 승인(`승인 <멤버>`)에서 대화 기록을 읽지 않습니다. 이때 안내는 `이 실행은 터미널에서 approve로만 승인할 수 있다: 승인 전에 Bash를 쓰는 노드(<node>)가 돌아 대화 기록을 바꿀 수 있었다`로 바뀌고, 대기 중에 `resume`하면 `대화에 입력한 "승인"은 무시했다 (터미널에서 approve)`를 함께 냅니다. 사람이 자기 터미널에서 `approve`를 실행해 `y`로 답하면(`.approval.source = "terminal"`) 그 터미널에서 실행이 이어집니다. 터미널이 없는 `approve`는 이유를 알리고 10으로 끝납니다. `HM_APPROVAL=auto`의 정책 승인은 그대로이고, 승인 전에 Bash 노드가 없는 실행(feature의 discover·brief)은 지금처럼 대화 기록 승인을 받습니다. `resume --accept-ui`(UI 미검증 수용, #926)도 같은 규칙입니다: 터미널 `[y/N]`을 받고, 표시가 없는 실행이면 멈춘 시각 뒤 대화에 친 "승인"도 받으며, 표시가 있는 실행은 터미널만 받습니다. `HM_APPROVAL=auto`는 이 수용을 대신하지 않습니다.

deliver 중에 Brief가 요청의 조건을 빠뜨린 것을 알면 `revise --feedback "<빠진 점>"`으로 Brief로 돌아갑니다(그래프의 `deliver → brief` `brief_revised` 엣지). 러너가 deliver를 실행 중이면 러너를 멈추지 않고 실행 디렉터리에 `revise-request.json`만 남기고 0으로 끝나며, 러너는 그 deliver 세션이 끝나면 review로 가지 않고 Brief로 돌아갑니다. 요청 파일을 쓰는 사이 러너가 deliver를 이미 지났거나 deliver 세션을 끝내고 요청 수령을 마감했으면 `revise`는 요청을 회수하고 `not applied` 메시지와 함께 2로 끝납니다 — 그 요청은 반영되지 않았습니다. 러너의 요청 가져가기와 `revise`의 회수는 한쪽만 이기므로 0으로 끝난 `revise`는 반드시 Brief로 돌아갑니다. 그래도 review에 들어설 때 반영되지 않은 요청이 남아 있으면 러너는 리뷰·publish 없이 미완료(30)로 멈추고 `was not applied`와 피드백을 남깁니다. 다시 `resume`하면 그 피드백 없이 review를 이어 갑니다. `ps`로 러너의 시작 시각을 읽지 못하는 환경(샌드박스)에서는 프로세스가 살아 있으면 실행 중인 러너로 보고 상태를 덮지 않습니다. 러너가 멈춰 있으면 바로 Brief를 다시 만듭니다. 이때 반영되지 못하고 남은 `revise-request.json`이 있으면 그 피드백을 새 피드백 앞에 합치고 파일을 지워, 다음 deliver에서 옛 피드백으로 Brief에 다시 돌아가지 않습니다. deliver가 만든 변경은 되돌리지 않고 남기며(git_policy가 허용하면 체크포인트), 새 Brief는 그 변경을 보고 다시 승인을 받아야 쓰기 노드로 갑니다.

수리가 사람 판단(`user_decision`, 20)으로 넘긴 멈춤에서도 `revise --feedback "<바꿀 점>"`을 받습니다(그래프의 `user_decision → brief` `brief_revised` 엣지, #1301). 수리 한도, 같은 검사 실패 반복, 제품 판단, 검사 명령 재작성 한도가 여기에 듭니다. 런을 버리지 않고 피드백으로 Brief와 검사 명령을 고치며, 새 Brief는 평소 승인 모드로 다시 승인을 받고 지금 작업 트리에서 이어 갑니다. 고친 것이 검사 명령뿐이면 deliver가 아무것도 바꾸지 않아도 이미 만든 변경으로 review에 갑니다. 수리 횟수(`attempts`)는 누적으로 남고 한도는 revise한 뒤의 횟수로 셉니다. 멈출 때의 리뷰 출력과 검사 기록은 실행 디렉터리에 `review-<n>.revised-<k>`(넓은 검사는 `final-<n>.revised-<k>`)로 남습니다. 다른 노드에서 온 `user_decision`(UI·동작 미검증, publish 실패, 병합 차단, 원격 CI)과 이 엣지가 없는 그래프는 2로 거부하고 상태를 바꾸지 않습니다. `--check`로 준 명령은 Brief마다 다시 합쳐지므로 revise로 뺄 수 없습니다 — 그 명령이 틀렸으면 새 런을 시작합니다.

노드 세션을 띄울 CLI는 `--runtime claude|codex` > `~/.ai-harness/config`의 저장소별 `HM_RUNTIME_REPOS`(`<project_id>=claude|codex`) > 전체 `HM_RUNTIME`(`claude|codex`) > 자동 선택 순으로 정합니다. 개인 설정은 터미널·스케줄러·보드·자동 실행 어디서 불러도 적용되고(부른 런타임보다 앞섭니다), 설정이 고른 CLI가 설치돼 있지 않으면 다른 런타임으로 바꾸지 않고 이유와 함께 멈춥니다(exit 2). 고른 런타임과 출처는 start 출력(`runtime <rt> (<출처>)`)과 run state의 `policy.runtime_source`(`flag`·`HM_RUNTIME_REPOS:<id>`·`HM_RUNTIME`·`default`)에 남고, resume은 start 때의 런타임을 그대로 씁니다. 보드 설정 › 작업에서도 바꿀 수 있습니다. 자동 선택은 러너를 부른 런타임(Claude Code면 claude, Codex면 codex)을 따르고, 판별되지 않으면(터미널에서 직접 실행했거나 한쪽이 다른 쪽 안에서 돌아 신호가 둘 다 있을 때) `harness.json` `integrations`에 적힌 것 중 설치된 CLI가 하나면 그것(나열 순서는 우선순위가 아닙니다), 아니면 설치된 CLI가 하나뿐일 때 그것을 씁니다. 그래도 정할 수 없으면 고르지 않고 `--runtime`을 요구하며 끝납니다(exit 2). Claude Code에서 부르면 기본이 claude이므로, 저장소나 실행 폴더가 Claude 설정 폴더 안이면 시작 전에 거부되고 `--runtime codex`를 안내합니다.

| 워크플로 | 러너가 실행하는 흐름 |
|---|---|
| `feature` | discover → brief → approval → deliver → review(러너가 검증 명령 실행) ⇄ repair → behavior_review → ui_review → (interrogate, 선택) → publish → remote_ci. behavior_review는 Brief에 `behavior_checks`가 있을 때만, ui_review는 `ui_scenarios`가 있을 때만 거치고, interrogate는 켜졌을 때만 거칩니다 |
| `bug-fix` | triage → reproduce → brief → approval → regression → fix → verify(러너가 검증 명령 실행) → review ⇄ repair → behavior_review → ui_review → (interrogate, 선택) → publish → remote_ci(behavior_review·ui_review는 feature와 같이 해당할 때만). reproduce는 명령을 실행할 수 있지만 작업 트리를 바꾸면 멈추고, 메모·로그는 실행 디렉터리의 `reproduce/`에 남깁니다. 재현도 안전한 관측 계획도 없으면(근거 없는 "재현됨" 포함) 승인 전에 사람에게 넘깁니다. fix가 아무것도 바꾸지 않으면 `fix changed nothing`으로 멈추지만(비교 기준은 regression이 끝난 뒤 fix가 처음 시작할 때의 지문 state `.fix_start_fingerprint`라, 고친 뒤 멈춘 fix를 `resume`해 더 바꾸지 않아도 verify로 갑니다, #1247. 이때 fix가 근거와 함께 낸 "이미 해결됨" 판정은 state `.resolution`에 남깁니다 — feature deliver도 같습니다, #850), 승인된 Brief의 `cause_location`이 `tests`이고 regression 노드가 바꾼 경로가 모두 `tests/**` 안이면 원인이 이미 고쳐진 것으로 보고 verify로 넘어갑니다(state `.fix_skipped`·progress.log `fix skipped: cause fixed in regression`) |
| `general` | discover(옮기거나 지울 이름 목록 → 러너가 `git grep`으로 참조 전수표) → brief → approval → deliver → verify(러너가 검증 명령과 잔존 참조 검사 실행) → review ⇄ repair → ui_review → publish → remote_ci(ui_review는 `ui_scenarios`가 있을 때만). 새 동작이나 결함 수정이 섞인 요청은 승인 모드와 상관없이 brief에서 멈추고(exit 20) `feature`·`bug-fix` 시작 명령을 냅니다. `--issue`는 받지 않습니다 |
| `review` | scope(검토 기준 커밋·검증 명령) → inspect → classify → done. blocking finding이 있으면 수리 범위(finding·검증 명령)를 보여 주고 멈춥니다(exit 10). 사용자가 대화에 `승인`을 입력하면(또는 `HM_APPROVAL=auto`) repair → verify → re_review ⇄ repair로 이어 가고, 수리는 커밋하지 않고 작업 트리에 남깁니다. scope는 검증 명령마다 출처 문서(`source`, 저장소 루트 기준 경로)를 내고, 러너는 검토 기준(`diff_base`) 쪽의 같은 문서에 독립된 명령(줄 또는 인라인 백틱 구간과 완전 일치)으로 이미 있던 명령과 `--check` 명령만 실행합니다. 검토 대상 브랜치가 추가한 명령·출처가 비었거나 저장소 밖을 가리키는 명령·기준에 없는 문서의 명령은 승인 모드와 상관없이 실행하지 않고, 수리 동의 화면과 최종 보고에 "검토 대상 브랜치가 추가한 검사 명령(실행 안 함)"으로 남깁니다. 실행 목록이 비면 지금처럼 진행하고 그 사실을 보고에 남깁니다(#895). 동의는 보여 준 finding에 묶여, 재검토·화면 검증에서 범위 밖 finding이 나오면 그 finding을 보여 주고 다시 묻습니다. 검증 실패로 다시 수리할 때 repair는 동의한 finding과 그것을 고치다 생긴 검사 실패만 고치고, 동의 범위 밖 실패는 출력에 보고만 합니다(#896). 수리하지 않으려면 `decline [--run <id>] [--reason "<사유>"]` — 수리 없이 그때까지의 finding을 `unresolved.json`에 남기고 사유와 함께 `user_decision`(exit 20)으로 끝납니다. 터미널이 필요 없어 [터미널 전용 승인](#terminal-only-approval) 실행에서도 쓰고, 수리 동의 대기가 아닌 실행에는 상태를 바꾸지 않고 exit 2입니다. 화면 검토 노드(`ui_review`)가 없는 옛 review 그래프에서 화면 파일이 바뀌면 화면을 검토하지 않았다는 review용 문구로 `user_decision`에 끝납니다. 제품 판단이 필요한 finding은 바로 `user_decision`. 개인 단계가 `merge`·`deploy`이고 검토 대상이 현재 작업 브랜치면 통과 뒤 publish → remote_ci → merge → post_merge_verify로 이어 갑니다([review 전달](#review-delivery)) |

| 그래프 개념 | 러너가 하는 일 |
|---|---|
| 노드 | `write:false` 노드는 Codex `-s read-only` / Claude `--tools Read,Grep,Glob --strict-mcp-config` 세션으로 띄우고, 세션 전후 작업 트리 지문(diff + 미추적 파일)이 다르면 멈춥니다. 전후 지문은 캐시 없이 새로 구하고, 멈출 때 메시지(`read-only node '<node>' changed the working tree: ...`)에는 그 노드가 시작한 트리와 비교해 달라진 파일(앞 10개)만 나오며, 실행 디렉터리 `readonly-violation-<node>/`에 전후 지문·지문 입력(HEAD, `git diff HEAD --binary`, 미추적 파일 이름·해시)·HEAD·트리·변경 목록을 남깁니다(#1247). `commands:true` 읽기 노드(reproduce, 리뷰 계열인 feature·bug-fix·design-polish의 review와 review 그래프의 inspect·re_review)는 테스트·재현을 직접 돌리도록 Claude `--tools Read,Grep,Glob,Bash`(guard 실행이면 guard 허용 목록) / Codex `-s workspace-write`로 띄우고, 산출물은 실행 디렉터리의 노드 증거 디렉터리(`<label>/`)에 남기며, 작업 트리가 바뀌면 같은 지문 비교가 세션이 끝난 뒤 런을 멈춥니다(미리 막지는 못하고 `.git`의 브랜치·태그·stash는 지문에 없습니다). 그래서 이 노드들은 Claude에서 git 상태를 바꾸는 명령(commit·checkout·reset·stash·branch·push 등)과 gh 쓰기(pr merge·comment·create, api 쓰기 등)를 `--disallowedTools`로 미리 거부하고(네트워크 노드 제외, guard 실행이면 허용 목록보다 우선), 기준 비교는 `git show <base>:<path>`나 저장소 밖 임시 `git worktree`로 하게 합니다. 리뷰 세션은 diff를 직접 보고 관련 테스트·재현을 실행해 판정하며, 실행하지 못한 것과 이유를 결과에 남기고 바뀐 동작을 설명하는 skills·docs 갱신도 확인합니다. 리뷰 계열 노드(feature·bug-fix·design-polish의 review, review 그래프의 inspect·re_review)는 blocking finding마다 재현 증거(재현 명령과 출력 요약, 또는 `file:line`; 실행하지 못했으면 그 이유)를 `{finding, evidence}`로 내고, 이슈·요청·PR 본문에 적힌 계약(우선순위·순서·상태 이름·출력 형식)을 항목별로 코드와 대조하며, diff가 새로 부르거나 출력을 새로 읽는 바깥 스크립트·도구는 열거나 실행해 실제 출력 계약(필드·형식)을 확인합니다. 증명하지 못한 우려는 blocking으로 올리지 않고 `unproven_concerns`("미증명 우려")에 남깁니다. 러너는 evidence가 비었거나 옛 문자열 항목인 blocking finding이 하나라도 있으면 finding을 받지 않고, 출력을 `<label>.no-evidence-<k>.out`로 남긴 뒤 `[runner] review rejected: blocking findings without evidence: …` 피드백과 함께 같은 노드를 다시 돌립니다(한도 `limits.max_evidence_rewrites`, 기본 2 — 넘으면 `incomplete`). 받은 finding은 상태 `.findings`에 `"<finding> (evidence: <evidence>)"` 문자열로 들어가 repair 프롬프트·`unresolved.json`·PR 본문이 그대로 쓰고, `unproven_concerns`는 `.unproven_concerns`(polish는 `.polish_review.unproven_concerns`)에 남습니다(#968). review·inspect·re_review는 바뀐 함수·분기마다 놓치기 쉬운 결함 유형(러너 상수 `REVIEW_ATTEMPTS_RULE`이 단일 출처)에서 맞는 공격을 골라 실제로 실행하고 `attempts`에 `{attempt, result}`로 남깁니다. 해당하지 않는 유형은 이유를 적습니다. finding이 0개여도 두 필드가 모두 채워진 항목이 하나도 없으면 러너가 출력을 `<label>.no-attempts-<k>.out`(증거도 없으면 `<label>.no-evidence-<k>.out`)로 남기고 같은 한도 안에서 다시 요청합니다. 시도 목록은 런 폴더의 리뷰 출력 파일에만 남고, 상태의 `.attempts`는 수리 횟수입니다. 결함 수정이면 리뷰 기준 커밋의 `git blame`으로 찾은 원인 커밋의 diff를 읽고 같은 결함이 다른 입력 경로로 다시 날 수 있는지도 봅니다(bug-fix review는 항상, 나머지는 대상이 결함 수정일 때) (#1325). polish review는 regressions·new_findings 항목 안에 증거(캡처 쌍·명령 출력·`file:line`)를 적고, 판정은 지금처럼 측정 결과로 합니다. 쓰기 노드는 현재 Brief가 승인된 경우에만 실행합니다 |
| 엣지 | 노드가 낸 결과와 같은 `when`을 가진 전이만 따릅니다. 저장소 그래프에 없는 전이는 `invariant_violation`입니다. 그래프를 고치면 러너 동작이 바뀝니다 |
| human 노드 | `actor:"human"`인 approval에서 멈춥니다. 승인은 Brief를 보여 준 뒤 사용자가 대화에 직접 입력한 `승인`/`approve`(Claude·Codex 트랜스크립트의 사용자 메시지)나 터미널의 `approve`만 인정합니다. 러너 저장소뿐 아니라 같은 저장소(같은 `git --git-common-dir`)의 다른 worktree에서 연 대화의 사용자 메시지도 승인으로 받습니다. 도구 출력·모델 메시지는 해당하지 않고, Brief나 검증 명령이 바뀌면 이전 승인은 무효입니다 |
| 정책 승인 | 개인 설정이 `HM_APPROVAL=auto`면 brief 노드는 열린 질문 대신 `decisions`(`{question, choice, rationale}` — 추천안과 근거)와 `needs_human`(범위를 바꾸는 제품 판단, 데이터 삭제·마이그레이션·인덱스 조작·배포처럼 되돌리기 어려운 선택, 외부 시스템 쓰기)을 냅니다. `needs_human`이 비어 있으면 `auto_approved_by_policy` 엣지로 통과하고 근거(`source:"auto-policy"`, Brief 파일)를 남깁니다. `decisions`는 실행 디렉터리 `brief.md`의 "결정 사항"으로 남아 deliver·review가 따르고, publish가 PR 본문(PR이 없으면 커밋 메시지)에 그대로 옮깁니다. `needs_human`이 있거나 Brief가 예전 형식(`open_questions`)으로 오면 사람을 기다립니다. 프로젝트 그래프에서 이 엣지를 지우면 auto여도 사람을 기다립니다. feature·bug-fix Brief는 요청과 요청이 인용·링크한 이슈의 완료 조건을 항목마다 `acceptance_map`(`{criterion, covered_by, out_of_scope_reason}`)으로 내고, `brief.md`의 "완료 조건 대응"에 남습니다. auto에서 대응표가 비었거나 대응(`covered_by`)도 범위 밖 사유도 없는 조건이 있으면 승인하지 않고 그 조건을 적어 Brief를 다시 쓰게 하며, 그래프 `limits.max_brief_rewrites`(기본 2)를 넘으면 `brief_coverage_incomplete` 엣지로 `user_decision`에 넘깁니다(엣지가 없는 예전 그래프는 사람 승인을 기다립니다). review는 승인된 Brief와 함께 원 요청의 완료 조건과 대조해, Brief가 사유와 함께 범위 밖으로 두지 않은 빠진 조건을 blocking으로 냅니다. 대응표에는 요청·이슈의 완료 조건만 넣고, 떠오른 추가 작업은 비범위(후속 후보)나 `decisions`에만 남깁니다. 요청의 핵심 낱말이 두 갈래로 읽히고 요청·이슈 본문·프로젝트 문서로도 정해지지 않으면 auto는 `decisions`로 고르지 않고 `needs_human`에, human은 `open_questions`에 넣습니다. Brief는 요청(과 읽은 이슈)을 원문 문장 인용(`> `)과 함께 다시 진술한 `restatement`와, 나도 모델도 아닌 외부 증거 `external_evidence`(`[{evidence, check}]`)도 냅니다. `brief.md`·PR 본문(direct는 커밋 메시지)에 "원문 근거 재진술"과 check가 빈 증거의 "검증하지 못한 증거" 절이 붙고, check가 있는데 `checks`에 같은 명령이 없으면 러너가 승인 전에 거부해 다시 요청합니다. 두 필드가 없는 예전 Brief도 받고, release plan에는 두 필드가 없습니다(#967). bug-fix Brief는 `impact`(처리 단위 통째 실패 여부·빈도·영향 범위, 모르면 `모름: <이유>`)·`defensive_fix`(null·빈 값 거르기·기본값 대체·예외 처리 추가)·`data_origin`(방어 수정이면 값이 만들어지는 `파일:줄` 또는 근거를 단 `저장소 밖: <근거>`와 이유)·`origin_action`(`fix_origin`|`followup`|`none`)·`followups`(`{title, location, reason}`)·`cause_location`(`production`|`tests` — 원인이 `tests/**` 자체라 regression 변경만으로 해소될 때만 `tests`)을 더 냅니다. 러너는 빈 `impact`, 출처 없는 방어 수정, 근거 없는 `저장소 밖:`, 저장소 안 출처의 `none`, 빈 `followup`을 승인 전에 거부하고 `limits.max_brief_rewrites`까지 다시 요청한 뒤 넘으면 incomplete로 끝냅니다. bug-fix Brief는 `duplicate_of`(`{signature, pr}` 또는 null)도 냅니다 — 모니터링 에러 런(`start --monitor-error`)에서 진행 중인 다른 자동 수정과 근본 원인이 같으면 러너가 상태 `.duplicate_of`를 남기고 승인·수정 없이 `brief → user_decision`(`duplicate_of_in_progress_fix`, exit 20)으로 멈추고, `--monitor-error`가 없는 런은 이 값을 무시합니다(#1206). `brief.md`(곧 PR 본문)에 "데이터 출처"·"영향"·"원인 위치"·"후속 조치" 절이 붙고, bug-fix review는 저장소 안 출처의 방어 수정만 있고 diff에 출처 수정·재현 테스트도 Brief의 후속 항목도 없으면, 또는 `fix_origin`인데 diff가 출처를 고치지 않았으면 blocking으로 냅니다. 승인 모드는 `HM_APPROVAL_REPOS` > `HM_APPROVAL` > 기본 `human`으로 정하고, run state의 출처를 실행 끝까지 유지합니다. manifest의 기존 `approval`은 무시하며 러너가 개인 설정으로 옮기라는 notice를 남깁니다 |
| 근거 정책(#1004) | 코드 저장소 `harness.json`에 `product_repo`가 있는 feature·bug-fix 런만 해당합니다. 러너가 start 때 기획 저장소를 #955 규칙(상대 경로는 저장소 루트, 없으면 메인 worktree 루트 기준)으로 찾고, 같은 이름 브랜치(로컬 → `origin/<브랜치>`) → 런 기준 브랜치(`.policy.base.branch`, 로컬 → `origin/<브랜치>`, 기획 저장소 기본 브랜치와 같은 이름이면 건너뜀, #1009) → `origin/HEAD` 기본 브랜치 → 기획 저장소의 현재 브랜치 순으로 읽을 브랜치와 커밋을 정해 상태 `.policy.product`에 남깁니다. 단, 코드 저장소의 start HEAD가 detached이거나 런 기준 브랜치(`merge_policy.base`를 포함한 런 기준)와 같으면 작업 브랜치가 아직 없는 것이므로 같은 이름·기준 브랜치 단계를 건너뛰고 기획 저장소의 기본(운영) 브랜치 `origin/HEAD`를 읽어 `fallback`을 `start`로 남기고, `origin/HEAD`가 없으면 현재 브랜치를 읽습니다(#1060). Brief·review 프롬프트의 `git -C <기획 저장소>` 명령에는 경로를 작은따옴표로 감싸 넣어 공백이 든 경로도 그대로 실행됩니다. 기획 저장소에는 읽기만 합니다(브랜치 생성·checkout·fetch 없음). Brief는 `policy_refs`(`{none_reason, refs:[{file, section, branch, commit}]}`)를 내고, `policy_refs`가 없거나 `refs`가 비었는데 `none_reason`도 비었거나 항목의 file·section이 비면 승인 전에 다시 요청하며(`limits.max_brief_rewrites`, 넘으면 `incomplete`) 진행 로그에 `the brief was rejected (... policy_refs ...)`를 남깁니다. `brief.md`의 `## 근거 정책` 절 맨 앞에 러너가 읽은 브랜치·커밋과 기준 브랜치로 읽었는지(`같은 이름 브랜치 <b> 없음 → 기준 브랜치 <base>로 읽음`)나 기본 브랜치로 떨어졌는지(`같은 이름 브랜치 <b> 없음 → 기본 브랜치 <default>로 떨어짐`), 시작 HEAD 때문에 기본 브랜치를 읽었는지(`시작 HEAD <b>가 기준 브랜치이거나 detached라 같은 이름 대신 기본 브랜치 <default>로 읽음`)를 적고, 이어서 인용한 절 목록이나 `none — <이유>`를 적습니다. 기획 저장소가 이 PC에 없으면 그 사실만 적고 막지 않습니다. review는 이 절과 diff의 값(한도·금액·기간·상태 이름·노출 조건)을 대조해 어긋나면 blocking finding으로 내고, 정책 쪽을 바꿔야 하면 finding 대신 `policy_proposals`로 내며, publish가 그것을 PR 본문(direct면 커밋 메시지)의 `## 정책 변경 제안` 절로, Brief의 `## 근거 정책` 절과 함께 옮깁니다. `product_repo`가 없으면 스키마·프롬프트·`brief.md`·PR 본문은 그대로입니다 |
| UX 라이팅 점검(#1005) | UX 라이팅 규칙(`harness.json` `ux_writing` 키 또는 `.ai-harness/docs/ux-writing.md`)이 있고 화면이 없는 저장소의 feature·bug-fix 런만 해당합니다. review 라운드마다(repair 뒤 재리뷰 포함) agent review 전에 러너가 `ux-writing-lint.py check --diff <start_head> --json`을 돌려 diff의 추가·변경 문구(API 오류·검증 메시지·푸시·메일 등 서버가 내보내는 문구)를 보고, 결정적 위반(용어집·금지 표현·종결 어미)을 `ux-writing: <위치> "<원문>" → <수정안> (<규칙>) (evidence: ...)` blocking finding으로 합쳐 repair로 보냅니다. review 프롬프트에는 같은 위반을 다시 내지 말라는 한 줄이 붙습니다. 결과는 상태 `.ux_writing`(`{scored, violations, reason, doc}`)과 PR 본문 `## UX 라이팅 점검` 절(`결정적 위반 N건 (규칙 문서 <경로>)` 또는 `미채점: <사유>`)에 남습니다. 규칙 문서가 없거나(lint exit 3) 린터·python3를 찾지 못하거나 린터가 실패하면 런을 막지 않고 미채점으로 남깁니다. 대상 파일은 규칙 문서의 `## 검사 대상 경로`·`## 검사 제외 경로` 절을 따릅니다. `stacks`에 `ui`가 있거나 런에 `ui_scenarios`가 있으면 문구는 `ui_review`(design-audit 문구 축)가 보므로 건너뛰고, 규칙이 없는 저장소는 로그 한 줄 말고는 그대로입니다 |
| 화면 검증 판정 | `ui_review`가 `verified`를 보고해도 시나리오마다 기록(캡처 또는 렌더링할 수 없는 이유와 대체 검증, 렌더 엔진)이 있고 캡처 파일이 증거 폴더에 실제로 있어야 publish로 갑니다. 기준 목록은 Brief(review는 리뷰)가 준 `ui_scenarios`이고, 기록 수가 그보다 적으면 `ui_unverified`(사람 판단)입니다. Brief가 시나리오를 비웠는데 화면 파일이 바뀌어 러너가 파일마다 시나리오를 넣고 `ui_review`를 강제로 돌렸으면(상태 `ui_scenarios_forced`) 기준 목록은 `ui_review`가 기록한 시나리오입니다 — 파일 수와 개수를 비교하지 않고, 하나도 기록하지 않았을 때만 `forced ui_review recorded no scenarios`로 멈춥니다. 멈춘 사유에는 기준 목록의 출처(`basis: brief`·`basis: ui_review`)와 어긋난 항목(기록 없는 Brief 시나리오 이름, `<시나리오>: <경로>: <이유>` 형식의 증거 파일)을 남깁니다(#952). 저장소 manifest `ui_review.accept_substitute`(예: `"storybook"`, 기본 꺼짐)가 켜져 있으면 `ui_review`가 실제 앱 대신 그 종류의 대체 렌더로 검증한 시나리오를 `substitute: {kind, diff}`로 기록할 수 있고, 허용 종류·차이 0·캡처가 모두 맞을 때만 그 시나리오를 통과로 봅니다. 그때는 렌더 엔진 목록에서 빼고 `.ui_review.substitute_accepted`·`.auto_accepted`에 남기며 PR 본문에 `실제 앱 미검증 범위: <시나리오> (<종류>, 차이 0)`을 붙입니다. 차이가 있거나 허용되지 않은 종류, 꺼진 상태의 대체 렌더는 지금처럼 `ui_unverified`입니다(#1010). `ui_unverified`로 멈춘 실행은 멈춤 메시지와 `status`가 `approval auto는 Brief 승인만 대신한다. 이 멈춤은 UI 미검증 수용이라 사람이 정한다`와 `resume --run <id> --accept-ui [--reason "<사유>"]`를 보이고, 사람이 그 명령으로 증거를 수용하면 `ui_review` 통과 엣지로 publish부터 그래프대로 잇습니다. `.ui_review.status`는 `unverified`로 남고 수용은 `.ui_review.accepted_by_user`·progress.log·PR 본문(`UI 미검증 항목을 사람이 수용함: <항목>·<사유>`)에 남습니다. UI blocking finding(`issues`)으로 멈춘 실행은 받지 않습니다. `ui_review`가 blocking finding을 내면 보고한 status가 `unverified`·`verified`여도 러너가 `issues`로 다뤄 repair로 보냅니다(#926, [approval auto 게이트](automation.md#approval-auto-gates)) |
| 화면 밖 동작 검증(#974) | feature·bug-fix Brief는 HTTP 응답·CLI 출력·종료 코드·저장 값이 바뀌는 진입점마다 `behavior_checks` 항목(`id`·`kind`(`http`|`cli`)·`feature_id`(`.ai-harness/docs/features/` 기능 지도 ID, 없으면 빈 값)·`command`·`expect`·`side_effect_check`(없으면 `none: <이유>`))을 내고, `brief.md`의 `## 화면 밖 동작 검증` 절로 승인받습니다. 항목이 있으면 blocking 없는 review 뒤(`no_blocking_findings_behavior_affected`) 읽기 노드 `behavior_review`(`write:false`·`network:true`·`commands:true`)가 `.ai-harness/docs/ui.md`의 앱 실행 방법으로 앱을 띄우고 `## Doctor`를 돌린 뒤 진입점을 모두 몹니다. 모든 단계는 플러그인 헬퍼 `scripts/behavior-probe.sh`(`start`·`doctor`·`http`·`cli`·`stop`)를 쓰고, 증거(요청·응답 헤더·본문·status, 명령·stdout·stderr·종료 코드, 저장 값 재조회 `<id>.stored`)는 실행 디렉터리 `behavior-review-<시도>/<id>/`에 남습니다. 헬퍼는 루프백(`localhost`·`127.x`·`[::1]`)이 아닌 URL을 보내지 않고 exit 2이며, 띄운 앱은 자기 프로세스 그룹이라 `stop`(TERM → 유예 → KILL)으로 끄고 노드가 끝날 때 러너가 남은 그룹을 한 번 더 끕니다. 그룹을 벗어난 프로세스도(#1302) 노드 시작 뒤 생겼고 pid 1에 입양됐으며 작업 폴더가 런 저장소 아래이면 러너가 기록한 pid만 TERM → 유예 → KILL로 끄고 progress.log와 상태 `leftover_processes`(`pid`·`node`·`label`·`cleaned`)에 남깁니다 — 노드 시작 전부터 있던 프로세스와 작업 폴더가 저장소 밖인 프로세스는 건드리지 않습니다. `verified`는 Brief의 `id`마다 기록·종료 코드(또는 status)·부수효과 관찰(`none:`이 아니면)·실제로 있는 증거 파일이 있을 때만 받아들여 publish(화면 시나리오도 있으면 `behavior_verified_ui_affected`로 ui_review, interrogate가 켜졌으면 `behavior_verified_interrogate`로 interrogate)로 갑니다. blocking이 있는 `issues`는 repair → review → behavior_review를 다시 거칩니다. 증거로 적은 경로가 증거 폴더 안의 비어 있지 않은 폴더면 그 안의 파일을 증거로 받고(빈 폴더는 `empty directory`로 구분해 막습니다), 적힌 파일이 없고 같은 폴더에 mktemp 접미어(`.` 뒤 영숫자 4~12자)만 붙은 파일이 하나 있으면 러너가 적힌 이름으로 rename해 통과시킵니다(#1156). 헬퍼가 그 검사의 기록(cli: `command.txt`·`exit_code`, http: `status`)을 다 남겼으면 없는 경로 하나 때문에 막지 않고 verified 요약에 `evidence paths not found, helper record used: …`로만 남깁니다 — 증거 폴더 밖·`..` 경로는 기록이 있어도 막습니다. 그 밖에 `verified`인데 적힌 증거 파일만 없으면(경로 오기) 사람에게 넘기기 전에 같은 시도에서 빠진 경로와 증거 폴더의 실제 파일 목록을 주고 한 번 더 묻고(한도 `limits.max_behavior_evidence_retries`, 기본 1, 앞 증거는 지우지 않고 앞 출력은 `behavior-review-<시도>.missing-evidence-<k>.out`에 남깁니다), 그래도 없으면 빠진 경로마다 같은 접두어의 실제 파일(`missing (nearest: …)`)을 finding에 붙입니다. 몰지 못했거나 기록·증거가 빠졌거나 헬퍼를 찾지 못하면(`HM_PLUGIN_ROOT` → 설치된 플러그인 순, 이때는 세션을 띄우지 않습니다) 빠진 id·경로를 finding에 남기고 `implementation done, behavior unverified`로 user_decision에 넘깁니다. behavior_review가 없는 옛 그래프에서 `behavior_checks`가 있으면 publish하지 않고 같은 문구와 `/harness-init --sync` 안내로 사람에게 넘깁니다. 완료 요약에는 `; behavior: verified — …`가 붙습니다. `behavior_checks`가 비면 흐름은 그대로입니다 |
| interrogate(선택, #969) | feature·bug-fix 그래프의 읽기 노드입니다. 기본은 꺼져 있고 manifest `interrogate`가 `always`이거나, `risky`이고 승인한 Brief가 위험 경로(러너·git·병합·데이터 삭제)를 건드린다고 표시했을 때(`interrogate.enabled`)만 켭니다 — 판정은 승인 때 한 번 해서 state `interrogate.on`에 남깁니다. 켜진 런은 review(화면 밖 동작 검증이나 화면 시나리오가 있으면 behavior_review·ui_review)가 통과한 뒤 publish 앞에서 관점 2~3개를 러너가 결정적으로 고릅니다(Brief `decisions` 앞의 최대 2개, diff 경로 목록 하나, 모자라면 기준 커밋 대비 회귀 — `$RUN/interrogate/<회차>/perspectives.json`). 관점마다 작업 트리 밖 사본(`git worktree add --detach $RUN/interrogate/<회차>/p<i>`에 검토한 트리를 펼친 것)을 cwd로 한 읽기 전용(명령 허용) 세션이 시나리오를 새로 만들어 돌리고 `{title, command, output, required}` finding을 냅니다. 러너는 finding마다 그 사본을 검토한 트리로 되돌린 뒤 명령을 `bash -c`로 다시 실행하고(시간 한도 `HM_INTERROGATE_TIMEOUT_SECONDS`, 기본 300초), 사본·저장소·실행 디렉터리 경로와 CR·줄 끝 공백·앞뒤 빈 줄만 정규화한 출력이 같을 때만 재현된 finding으로 repair에 보냅니다(feature는 repair → review, bug-fix는 repair → verify → review를 거쳐 interrogate를 다시 돕니다). guard 허용 목록 밖 명령은 다시 실행하지 않습니다. 재현되지 않은 finding은 `$RUN/interrogate/unproven.md`에 쌓여 PR 본문 `## 미증명 우려`(non-blocking) 절로 실립니다. interrogate는 런마다 최대 `limits.max_interrogations`(기본 2)번 돌고, 출력 형식이 틀리거나 마지막 회차에도 재현된 finding이 남으면 `user_decision`입니다. 한도에 닿은 뒤의 리뷰(원격 CI 실패 수리 뒤 등)는 interrogate 없이 publish로 갑니다. 메인 작업 트리는 지문 비교가 지키고(바뀌면 런이 멈춥니다), 관점 사본은 노드가 끝날 때 어떻게 끝나든 지웁니다. 꺼져 있거나 노드가 없는 예전 그래프면 review·behavior_review·ui_review는 예전처럼 publish로 갑니다 |
| 리뷰에서 남은 항목(#1326) | review·inspect·re_review는 `non_blocking_findings`·`unproven_concerns`를 `{text, path, symbol, impact}`로 냅니다. `impact`는 `none`·`behavior`·`data`·`compatibility`이고, 옛 문자열 항목은 `none`으로 받습니다. 마지막 리뷰의 항목이 state `.review_notes`에 남고, publish에서 러너가 PR 본문(`direct`면 커밋 메시지)에 `## 리뷰에서 남은 항목` 절(`### Non-blocking`·`### 증명하지 못한 우려`)로 붙입니다. ui_review의 non-blocking도 함께 싣고, 항목이 없으면 절을 만들지 않습니다. 이미 열린 PR로 다시 publish하면 본문은 그대로 두고, 절이 새로 생겼거나 달라졌을 때만 PR 코멘트로 한 번 남깁니다(gh·Bitbucket. guard `pr_tool`은 코멘트를 달지 못해 결과에 알립니다). 코멘트 실패는 런을 막지 않습니다 |
| 후속 후보(#1326) | 런이 `done`이면 `impact`가 `none`이 아닌 항목을 `~/.ai-harness/followups/<project_id>/<run_id>.json`에 저장하고 종료 메시지에 `; follow-ups: N (…)`을 붙입니다(전체는 progress.log). 종료 코드는 그대로입니다. 무인 실행의 열린 후보는 보드 '결정 필요' 카드로도 보입니다. `workflow-driver.sh followups [--json]`이 이 프로젝트의 열린 항목을 내고 `followups --close <run_id>/<항목>`·`--reopen <run_id>/<항목>`으로 상태를 바꿉니다(없는 ID는 `2`). 같은 파일을 바꾼 다음 런의 리뷰는 열린 항목을 최신순 최대 20개 데이터로 받고, 리뷰가 해결됐다고 답한 항목(`resolved_followups`)은 그 런이 `done`일 때 닫힙니다(`closed_by`에 런 ID). 개인 설정 `HM_FOLLOWUP_ISSUES=on`(기본 `off`, 저장소별 `HM_FOLLOWUP_ISSUES_REPOS`가 우선, 그 밖의 값이면 `start`가 `2`)이면 런마다 이슈 하나로도 만듭니다. 이슈 소스가 GitHub일 때만 되고 감시 큐 라벨은 붙이지 않으며, 실패하면 후보를 그대로 둡니다 |
| git | `git_policy`가 `pr-only`·`direct`(예전 값 `merge`는 `pr-only`로 읽음)면 deliver와 각 repair 뒤 로컬 체크포인트 커밋(`wip(<워크플로>): …`, bug-fix는 regression·fix 뒤에도)을 남기고, `publish`에서는 러너가 squash·push·PR을 실행하고 모델은 제목·본문만 냅니다(#309). 세션은 그래프의 `write`와 상관없이 읽기 전용(Codex `-s read-only`, Claude `Read,Grep,Glob`)으로 떠 프로젝트 규칙대로 브랜치 이름·커밋 메시지·PR 제목·본문·마일스톤을 JSON으로 내고, 러너가 모델 밖에서 (a) 브랜치 이름이 올바르고 base가 아니며 guard `branch_prefix`를 지키는지 보고(어기면 push 없이 `publish_failed`), (b) HEAD가 detached·base 위·아직 push하지 않은 다른 이름의 브랜치면 같은 커밋에서 그 이름으로 브랜치를 만들고(upstream이 있는 작업 브랜치는 그대로), (c) 남은 변경을 커밋하고 (d) 기준점(`start_head`, 그 뒤에 있고 HEAD의 조상인 upstream이면 upstream)..HEAD가 러너 체크포인트(병합 커밋 아님)로만 이뤄졌을 때만 그것을 커밋 메시지 한 커밋으로 합치고(HEAD는 새 커밋을 만든 뒤 `update-ref` 한 번으로만 옮깁니다), (e) `git push -u origin <branch>`로 일반 push한 뒤(원격에 HEAD의 조상이 아닌 같은 이름 브랜치가 있으면, 그 브랜치에 열린 PR이 없을 때만 로컬 브랜치를 `<branch>-2`…`-9` 중 push할 수 있는 첫 이름으로 바꿔 push하고 열린 PR이 있으면 그 번호를 사유에 적어 `publish_failed` — 원격 브랜치를 지우거나 force push하지 않습니다), pr-only면 열린 PR을 찾아 그 URL을 쓰거나 새로 엽니다 — guard `pr_tool`이 있으면 그 도구(`--list-open`·`--ready`, 대상 확인은 `--status`), origin이 `bitbucket.org`면 REST API, 그 밖은 `gh pr list --head`·`gh pr create --base --head --title --body-file [--milestone]`(`--milestone`은 그 이름의 열린 마일스톤이 있을 때만 붙이고, 없거나 조회가 실패하면 빼고 엽니다). 이렇게 우회한 사실(`milestone '<이름>' not found; opened without it` 등)은 progress.log와 `.publish.notes`에 남고 종료 메시지·이슈 결과 코멘트에 `; publish: …`로 붙습니다. PR 본문(`$RUN/pr-body.md`, 저장소 밖)은 GitHub 이슈 런이면 첫 줄에 `Closes #N`(모델 본문에서 앞뒤 공백을 빼면 그것뿐인 줄은 뺌)과 빈 줄을 두고, 그 뒤 모델 본문과 brief의 `## 결정 사항`·`## 결정 기록` 절을 원문 그대로 붙인 것이고(#1023), direct는 PR 없이 두 절을 마지막 커밋 메시지 본문에 넣습니다. 단계(switch·commit·squash·push·PR lookup·PR create)가 실패하면 stderr를 `$RUN/publish-git.log`에 남기고 `.findings`·`.publish.problems`에 단계와 원인(`authentication`·`git metadata write`·`transient`·`other`, 예: `push failed (authentication): …`)을 적어 `publish_failed`로 갑니다. GitHub 일시 오류(`transient`: GraphQL `Something went wrong`·HTTP 5xx·rate limit·연결 끊김·시간 초과)는 실패로 치기 전에 `HM_PUBLISH_RETRIES`(기본 3)번까지 `HM_PUBLISH_RETRY_SECONDS`(기본 10초, 매번 두 배) 간격으로 다시 하고, PR 생성은 다시 하기 전에 열린 PR을 조회해 실패 응답 뒤 PR이 이미 생겼으면 그것을 씁니다(중복 PR 없음). 한도를 넘겨도 일시 오류면 `.publish.transient`를 `true`로 남겨 이슈 감시 큐가 사람 판단 대신 자동 재시도로 받습니다(#926). 이미 만든 로컬 커밋은 되돌리지 않습니다. 러너는 결과를 세션 보고가 아니라 git 상태로 판정합니다: 미커밋 없음, 커밋된 트리 = 리뷰한 트리, 실행 전 이력 보존, fork 지점 유지·base 되돌림 없음, upstream에 push됨, pr-only면 PR URL. PR 대상은 런 기준 브랜치(아래 [기준 브랜치](#run-base))이고, 러너는 PR을 찾거나 만든 뒤 호스트가 답한 실제 대상(`gh pr list --json url,baseRefName`·새로 만든 PR은 `gh pr view --json baseRefName`, Bitbucket은 응답의 `destination.branch.name`, guard `pr_tool`은 PR을 찾거나 만든 뒤 `--status <PR URL>`의 `base` — `open-pr.sh --list-open`은 `{url, head}`만 냅니다)을 state `.publish.base`(의도)·`.publish.destination`(실제)에 남기고 완료 보고에 `PR: <url> → <대상>`으로 씁니다. 실제 대상이 런 기준과 다르면(이미 열려 있던 PR 포함) 두 값을 적어 `publish_failed`로 사람에게 넘기고, 대상을 알 수 없으면(대상 조회가 실패했거나 `pr_tool --status`가 `base`를 주지 않음) 막지 않고 `→ <기준> (destination not verified)`로 적습니다. 되돌림 검사(#601)는 런 기준 브랜치를 새로 가져와, 브랜치가 그 최근 변경을 옛 내용으로 되돌렸거나(파일이 base에서 마지막으로 바뀌기 직전 내용과 같고 지금 base와 다름) base에 최근 추가된 다른 이슈의 `changelog.d/<이슈>-*.md`를 지웠는지 봅니다. 리뷰한 HEAD에서 걸리면 세션을 띄우지 않고 push하지 않으며, push 뒤에도 다시 보고, 어느 쪽이든 `publish_failed`(사람 판단)와 파일 목록(`.publish.revert_check`)을 남깁니다. base를 정할 수 없거나 원격에 없으면 건너뛴 사유만 남기고, 원격을 읽지 못하면 막습니다. 러너 밖 수동 병합 전에는 `workflow-driver.sh revert-check --base <branch>`로 같은 검사를 합니다(exit 1이면 되돌림). 그 밖의 정책이면 커밋하지 않고 publish를 건너뜁니다 |
| 원격 CI | push했으면 `remote_ci` 노드(읽기 + 네트워크 — Codex는 read-only sandbox가 네트워크를 열 수 없어 workspace-write + 지문 비교, Claude는 `Read,Grep,Glob,Bash`)가 프로젝트 PR·CI 도구로 그 커밋의 원격 CI가 끝날 때까지 봅니다. 로컬에서 같은 명령이 통과해도 원격 CI를 대신하지 못합니다(OS·DB 정밀도 차이). `failed`는 실패 체크·로그를 finding으로 repair에 넘기고 같은 수리 한도 안에서 다시 push·확인합니다. 단 실패 원문이 환경 신호(HTTP 403·429, 패키지 저장소 형식 `403  Forbidden`·`429  Too Many Requests`·`Failed to fetch`, rate limit, DNS·이름 해석 실패(`Temporary failure resolving`), 연결 거부·끊김·`Could not connect to`·`Unable to connect`, 다운로드 실패, 러너 할당 실패)뿐이고 이번 변경 경로(기준 브랜치와의 merge-base부터 바뀐 파일 이름)가 원문에 하나도 없으면 코드를 고치지 않습니다: 러너가 GitHub `gh run rerun <id> --failed`로 실패 job만 다시 돌리고 `remote_ci`를 다시 보며(`remote_ci_environment_rerun`), push한 head마다 `limits.max_remote_ci_reruns`(기본 2)를 넘거나 GitHub가 아니거나 재실행이 실패하면 `environment_failure`로 `user_decision`에 넘깁니다(상태 `.remote_ci.environment_failure`, 이슈 런은 결과 코멘트에 "원격 CI 실패 원문" 절). deliver·repair 지시는 이슈 범위가 아니면 CI 설정·워크플로·테스트 인프라를 고쳐 실패를 우회하지 말라고 못박습니다(#1149). 판정이 빗나가도 같은 실패를 repair로 되풀이하지 않습니다(#1198): 직전 관찰과 head가 같고 실패 run(`gh run list --commit <head>`의 id·attempt, 읽을 수 없으면 실패 원문)도 같으면 — repair가 커밋을 만들지 못해 publish가 push하지 않은 경우 — 또는 그 head에서 이미 재실행했으면 repair로 보내지 않고 위와 같이 실패 job만 다시 돌리며, 상한을 넘기면 `environment_failure`로 멈추고 사유에 실패 job과 재실행 횟수를 적습니다(상태 `.remote_ci_seen`). 같은 head에서 `remote_ci → repair` 바퀴는 `limits.max_remote_ci_repairs`(기본 2, 그래프에 키를 넣어 바꿈)까지이고, 넘으면 head·바퀴 수·실패 job을 적고 `user_decision`으로 멈춥니다(상태 `.remote_ci_repairs`). repair가 커밋을 만들어 head가 바뀌면 지금처럼 push하고 새 CI를 봅니다. `none`(원격 CI 없음 — 저장소에 CI 설정 파일이 있으면 믿지 않음)·`passed`는 done, `unverified`(볼 수단 없음)와 다른 커밋의 결과는 `user_decision`, `pending`(약 60분 뒤에도 진행 중)은 `30`으로 멈춰 `resume`이 다시 봅니다. 단 feature·bug-fix에서 PR이 기준 브랜치와 충돌해 CI가 시작되지 않은 것이 확인되면 멈추지 않고 `sync_base`로 갑니다(아래 기준 브랜치 충돌, #1367). **원격 CI가 최종 관문**입니다: feature·bug-fix·general·release 런이 push하고(`git_policy` `pr-only`·`direct`, 개인 단계 merge·deploy 포함) 저장소에 CI 설정 파일이 있으면 시작 때 `policy.final_gate`를 `remote_ci`로 고정하고, Brief의 `final_checks`(전체 회귀 같은 넓은 검사)를 로컬에서 돌리지 않습니다(`sync_base`도 `checks`만 다시 돕니다). 미룬 검사는 progress.log의 `final checks left to remote CI:`, 상태 `final_gate`, PR 본문의 "Final checks left to remote CI"에 남습니다. 같은 런에서 `checks`에 영역 이름을 적은 `tests/run.sh` 검사(예: `bash tests/run.sh core`)가 있으면, 공용 파일 하나로 수십 영역까지 넓어지는 `bash tests/run.sh --changed`도 로컬에서 돌리지 않고 원격 CI에 맡깁니다 — progress.log의 `check left to remote CI`, 상태 `checks_left_to_ci`, PR 본문의 "Checks left to remote CI"에 남습니다. 영역 이름 검사가 없으면 러너가 이번 변경에 든 영역 파일(`tests/<영역>.sh`, `run`·`lib*` 제외)로 `bash tests/run.sh <영역...>` 검사를 만들어 로컬에서 돌리고 `--changed`는 똑같이 원격 CI에 맡깁니다 — progress.log의 `area check added by the driver`, 상태 `auto_area_check`, `checks.json`의 `source: changed_test_areas`에 남습니다(#1231). 바뀐 영역 파일도 없으면 `--changed`가 유일한 테스트 근거라 로컬에서 돕니다(#1065). 원격 CI가 없거나 push하지 않는 런은 지금처럼 리뷰가 깨끗해진 뒤 로컬에서 한 번 돕니다(`local`). release 런도 같은 관문을 씁니다(#1025): prepare가 딴 릴리스 브랜치의 CI 설정으로 `policy.final_gate`를 확정하고, `remote_ci`면 `final_checks`를 릴리스 PR의 원격 CI에 맡기며(같은 문구를 `status`·완료 보고에도 남김), `local`이면 prepare에서 돌립니다. `checks`는 `--changed`까지 늘 로컬에서 돌고, 릴리스 PR의 CI 실패는 수리하지 않고 병합·태그 없이 사람에게 넘깁니다. 노드가 도는 동안 push한 원격 브랜치가 움직이면 `40`입니다. `remote_ci`가 없는 이전 프로젝트 그래프는 publish에서 done이 되지만 결과에 "remote CI: unverified"를 밝힙니다 |
| 체크포인트 | 노드마다 `state.json`에 현재 노드·이력·승인 근거를 남기고, `resume`이 멈춘 노드부터 이어 갑니다. 상태는 저장소 밖 `~/.ai-harness/runs/`에 둡니다. 러너가 멈출 때(그리고 체크포인트 커밋·publish가 HEAD를 옮길 때) 기준점(HEAD + 작업 트리 지문)도 남기고, `resume`·`approve`·`revise`는 에이전트를 부르기 전에 그 기준점과 지금을 대조합니다. 멈춘 뒤 커밋이나 미커밋 수정이 생겼으면 아무것도 실행하지 않고 바뀐 커밋·파일과 남은 노드·검사를 보여 준 뒤 `20`으로 멈춥니다(실행 디렉터리 `baseline-changes.txt`). 되돌린 뒤 `resume`하거나, 바뀐 것을 이 실행에 넣을 때만 `resume --accept-changes`로 기준점을 옮깁니다(러너가 강제 종료돼 기준점을 남기지 못했으면 바뀐 것이 러너의 하다 만 작업일 수 있다고 안내합니다). 저장소 manifest `baseline.accept_repair_scope`가 `true`면(기본 꺼짐) repair에서 멈춘 실행의 `resume`이 HEAD 이동·진행 중인 git 작업(merge·rebase·cherry-pick·revert) 흔적 없이 바뀐 파일이 모두 repair 범위(findings가 인용한 경로, 직전 실패 검사 명령의 경로, 이 실행이 이미 바꾼 파일) 안일 때 `--accept-changes`를 스스로 적용하고, 범위 밖 파일이 있으면 `outside the repair scope: <파일>`로 멈춥니다(#1010, [approval auto 게이트](automation.md#approval-auto-gates)). 불변식 위반(`40`)으로 멈춘 상태는 기준점이 되지 않습니다. 리뷰를 지난 노드(publish·remote_ci·merge·post_merge_verify)와 끝난 실행(`done`·`user_decision`·polish `fix_list`)은 받아들인 변경이 검증·리뷰를 건너뛰므로 `--accept-changes`도 거부하고(`20`) 새 실행으로 검사하라고 안내합니다. 끝난 실행은 기록된 상태(`done` 등)와 결과를 그대로 두고 불일치만 `state.json`의 `baseline_warning`에 남기며(`status`와 보드가 보여 줍니다), 성공(`0`)을 다시 돌려주지는 않습니다. `approve`가 불일치로 막히면 실행은 승인 대기로 남아, 되돌린 뒤 다시 `approve`하거나 `resume --accept-changes`로 이어 갑니다. 경고는 기준점이 다시 맞거나 변경을 받아들이면 지워집니다. `baseline_changed` 멈춤·기준점 경고는 `approval auto는 Brief 승인만 대신한다. 이 멈춤은 기준점 변경 수용이라 사람이 정한다`를 붙이고, `status`도 같은 문장과 이어 갈 명령(`resume --accept-changes` 또는 되돌린 뒤 `resume`, review를 지났으면 되돌린 뒤 `resume`)을 보입니다. `resume --accept-ui`는 `ui_unverified` 멈춤만 이어 가며 `--accept-changes`와 함께 쓰지 않습니다(#926) |
| 띄운 쪽 | `start`는 `state.json`에 `launched_by`를 한 번 남깁니다: Claude 세션 안이면 `{runtime:"claude", session_id:<CLAUDE_CODE_SESSION_ID>}`, Codex면 `{runtime:"codex", session_id:<CODEX_THREAD_ID>}`, 세션 변수 없이 터미널(stdin·stdout이 TTY)에서 띄우면 `{human:true}`, 무인 실행(`HM_INTERNAL_SESSION=1`)과 그 밖은 키를 두지 않습니다. `resume`과 노드 세션은 바꾸지 않습니다. 보드는 이 값으로 러너를 띄운 세션 묶음에 넣습니다 |
| 저장소 식별자 | `start`는 `state.json`에 `branch`(체크아웃한 브랜치, 분리된 HEAD면 null)와 함께 `origin`(`git remote get-url origin`, 없으면 null)과 `git_common_dir`(`git rev-parse --path-format=absolute --git-common-dir`의 절대경로 — linked worktree면 원본 체크아웃의 `.git`, 절대경로가 아니면 null)을 남깁니다. 실행 디렉터리 키가 저장소 경로라 worktree에서 시작한 실행은 원본 체크아웃에서 `status`로 보이지 않으므로, SessionStart가 이 값으로 같은 저장소의 미완료 실행을 찾습니다([automation.md](automation.md)) |
| 검증 | Brief와 함께 승인된 검증 명령을 러너가 직접 실행합니다. 실패는 리뷰 전에 repair로 갑니다(명령 자체가 틀린 실패는 아래처럼 명령을 고칩니다, #1020). 모든 검사에 동시 실행 수 `HM_TEST_JOBS`를 넘기고(러너 환경의 `HM_TEST_JOBS` → `~/.ai-harness/config`의 값 → 기본 `max(1, min(ncpu/2, 6))` 순으로 1 이상 정수인 첫 값 — 이슈 감시 worker는 동시 실행 2 이상일 때 칸마다 나눈 값을 환경으로 넘깁니다), 같은 트리에서 이미 통과한 검사는 재사용하며, 검사별 소요 시간을 progress.log와 `status`에 남깁니다. 검사 명령은 항목 하나를 `bash -c` 한 번으로 그대로 실행합니다 — `--check`·review·polish처럼 형식 검사를 거치지 않고 들어온 여러 줄 항목도 줄마다 나누지 않고 통째로 한 번 돌고, 결과의 `command`에 원래 문자열 전체가 남습니다(#549). 그래서 Brief(그리고 release plan)의 `checks`·`final_checks` 항목은 셸 명령 한 줄이어야 합니다(#376). 백틱(감싼 항목·명령 치환)·공백으로 둘러싼 설명 구분자(` — `·` – `)·목록 기호(`- `·`* `)로 시작·여러 줄·주석뿐인 항목이나 깨진 문자(U+FFFD)가 든 항목(#1020)이 있으면 승인 전에 거부합니다 — feature·bug-fix 등 brief 노드는 문제 항목을 피드백으로 Brief를 다시 쓰게 하고 `max_brief_rewrites`를 넘으면 `incomplete`로 끝내며, release는 `plan_invalid`로 사람에게 넘깁니다. 노드가 낸 결과 전체의 깨진 문자는 이 형식 검사보다 먼저 아래 "깨진 노드 출력"의 검사가 잡습니다. ASCII `--`·옵션·`$(...)`·줄 끝 주석은 그대로 통과하고, 명령 문자열을 러너가 고치지 않습니다. 검사가 exit 127(명령 없음)로 끝나면 progress.log의 `check failed` 줄과 `<label>.checks.json` 항목의 `hint`에 "검사 명령 형식 확인" 안내를 남깁니다(`command`·출력 꼬리는 그대로라 같은 실패 판정은 바뀌지 않습니다). 러너는 repair 횟수(`attempts`)를 쓰기 전에 실패가 명령 자체의 오류인지 종료 코드와 전체 로그로 가립니다(#1020) — exit 2·64이고 출력 첫머리에 `usage:`·`사용법:`이 있으며 `FAIL`·`not ok`·`make: ***` 같은 실패 표식이 없을 때, 명령에 적힌 경로가 저장소에 없어 `No such file or directory`가 났을 때, 명령을 돌린 셸이 `command not found`(exit 127)나 문법 오류(exit 2)를 냈을 때만입니다. 명령 오류면 feature는 `repair → brief`(`check_command_error`) 엣지로 돌아가 `max_brief_rewrites` 안에서 명령을 고치고, 바뀐 Brief는 다시 승인을 받습니다(`auto`는 정책이, `human`은 사람이). 이미 만든 변경은 남기며, 다시 돈 deliver가 파일을 바꾸지 않아도 그 변경으로 review에 갑니다. 잘못된 명령의 결과와 로그는 `<label>.command-error-<n>.checks.json`·`.check<i>.log`로 남습니다. 재작성 한도를 넘었거나, 이 엣지가 없는 그래프(bug-fix·review·동기화 전 feature)거나, 틀린 명령이 모두 `--check`로 준 것이면 repair 없이 고칠 명령을 적어 `user_decision`으로 넘깁니다. 진짜 실패가 섞여 있으면 명령부터 고치고 나머지는 다음 검사에서 repair로 갑니다. `tests/run.sh` 검사(`--lint` 등 다른 옵션이 붙지 않은 전체·`--changed`·`--fast`·영역 이름)가 실패하면 로그 마지막 `# FAILED:` 줄의 영역만 `bash tests/run.sh <영역>...`으로 한 번 다시 돌립니다(재실행 로그 `<label>.check<i>.rerun.log`). 재실행이 통과하면 수리로 가지 않고 그 검사를 "흔들림 의심"으로 통과시켜 progress.log(`check rerun passed`)·state `flaky_suspects`·결과 메시지와 이슈 결과 코멘트(`; flaky suspected: …`)에 남기고, 같은 트리 재사용 기록에는 넣지 않아 다음 라운드에 다시 돕니다. 재실행도 실패하거나 영역 이름을 읽을 수 없는 검사는 기존대로 repair로 갑니다. repair가 받는 실패 내용에는 출력 꼬리 대신 `FAIL:`·`not ok`·`# FAILED:` 줄 앞뒤 3줄 발췌(최대 60줄, 없으면 꼬리 40줄)와 전체 로그 경로(`full log:`), 재실행도 실패했으면 그 명령·로그 경로가 들어갑니다(#981). 검사에는 런 디렉토리 `HM_RUN_DIR`도 넘깁니다. base에서 이미 실패하는 타입 검사·린터처럼 base 대비 새 오류만 볼 검사는 Brief가 임시 폴더와 `comm`으로 직접 비교하지 않고 `bash .ai-harness/workflows/workflow-driver.sh base-compare -- '<명령>'`으로 씁니다(#950). `base-compare [--base <ref>]`는 head를 작업 트리에서, base를 merge-base의 임시 git worktree(같은 상대 경로 구조, `node_modules`·`.venv`·`venv`는 심볼릭 링크)에서 같은 명령으로 돌리고 끝나면 worktree를 지웁니다(HEAD·작업 트리는 그대로). `--base`가 없으면 런 상태의 기준 브랜치 → `origin/develop`·`origin/HEAD`·`origin/main`·`origin/master` → `develop`·`main`·`master` → 런 시작 HEAD 순으로 고릅니다. 오류 줄(`경로(줄,열): error CODE: 메시지`·`경로:줄:열 - error CODE: 메시지`·경로 단독 줄)의 경로에서 worktree·저장소·임시 루트 접두어, 앞쪽 `../`·`./`, `…/node_modules/` 앞부분을 지워 저장소 루트 기준으로 맞춘 뒤 (코드, 경로, 메시지)를 키로 head에서 base를 빼고(줄·열은 키에서 뺍니다), 새 오류가 없으면 head가 실패했어도 0, 있으면 그 줄을 내고 1, 진단 줄을 하나도 못 뽑았는데 head가 실패했으면 head 종료 코드로 끝납니다. `HM_RUN_DIR`가 있으면 base 출력과 키를 `<런>/base-compare/<명령 해시>.base.txt`·`.base-keys.txt`에 남깁니다. repair 범위 가드(#950, review 제외): repair가 바꾼 파일 중 범위(repair 앞까지 런이 시작 HEAD부터 바꾼 파일 ∪ findings 인용 경로 ∪ 실패 검사 명령의 경로) 밖이면서 이 런의 base-compare 기록에 실패 위치로 있는 파일은 체크포인트 전에 repair 앞 내용으로 되돌리고, 기록이 없으면 base 검사를 다시 돌리지 않고 변경을 둔 채 보고만 합니다. 두 경우 모두 막지 않는 보고로 progress.log·state `repair_scope_reports`·결과 메시지(`; repair scope: …`)에 남습니다 |
| 깨진 노드 출력(#1282) | 모든 에이전트 세션(publish와 병합 뒤 CI 감시 포함)의 결과에 깨진 문자(U+FFFD)가 있으면 다음 노드로 넘기지 않습니다. 스키마가 있는 JSON 출력은 이스케이프 `\ufffd`도 봅니다. 결과를 실행 폴더의 `<label>.out.broken-1`로 옮기고, 사유와 위치를 프롬프트에 붙여 같은 노드를 한 번 다시 돌립니다. 그래도 깨져 있으면 `<label>.out.broken-2`로 옮기고 `user_decision`(종료 코드 20)으로 멈추며, 메시지에 그 파일 경로와 깨진 위치(행·바이트)를 적습니다. `resume`은 같은 노드부터 다시 돕니다. 병합 뒤 CI 감시는 멈추는 대신 `unverified`로 기록합니다. 요청이나 원문에 있던 U+FFFD를 그대로 인용한 결과도 깨진 것으로 봅니다 |
| 종료 | review의 blocking finding이 0개이고 publish가 확인되고, push했으면 원격 CI가 통과(또는 원격 CI 없음)일 때만 done. 수정은 `limits.max_repair_attempts`회까지, 제품 판단이 필요하면 바로 `user_decision`. 러너의 체크포인트와 publish 밖에서 HEAD가 움직이면 멈춥니다. 그래서 노드는 HEAD를 옮기는 git 작업을 하지 않고, feature·bug-fix·polish 런은 시작 때 작업 트리가 깨끗하고 자기 커밋이 없는 작업 브랜치가 로컬 `origin/<런 기준 브랜치>`보다 뒤처졌으면 fast-forward로 따라잡습니다(progress.log에 한 줄) |

종료 코드: `0` done · `10` 승인 대기 · `20` 사람 판단 · `30` 미완료(원인을 고친 뒤 `resume`) · `40` 불변식 위반. `status`로 현재 노드와 이력을 봅니다.

에이전트가 따르는 stop·wait·resume·진행 조회 안내는 관리 생성물 `.ai-harness/workflows/runner-control.md`(원본 `templates/workflow-driver/runner-control.md`, copy) 한 곳에 정의돼 있고, 워크플로 진입점과 생성 워크플로 문서는 그 파일을 가리키기만 합니다(#962). 아래는 같은 동작의 사람용 설명입니다.

러너를 세션과 분리해(nohup 등) 띄웠으면 끝을 `workflow-driver.sh wait [--run <id>] [--timeout <초>]`로 기다립니다(도구의 백그라운드 실행으로 돌려 완료 알림을 받습니다). 상태에 기록된 러너 프로세스(`.process.pid`·시작 시각)가 살아 있는 동안 기다리고(`HM_WAIT_POLL_SECONDS` 간격, 기본 2초), 끝나면 `run <id> · <status> · <message>` 한 줄을 내고 러너와 같은 코드로 끝납니다. 이미 끝난 실행은 바로 그 코드로, `stopped`와 러너 없이 `running`인 실행(`stale`)은 기다리지 않고 `30`으로, 실행이 없으면 `2`로 끝납니다. `--timeout`이 지나도 러너가 살아 있으면 `still running`과 함께 `124`로 끝나고 러너는 그대로 둡니다. 상태 → 종료 코드 표는 러너 안의 하나(`status_exit_code`)를 러너 종료와 `wait`이 같이 씁니다. `pgrep -f`·명령줄 패턴으로 기다리지 않습니다 — 감시 명령 자신과 다른 실행이 같은 패턴에 걸립니다.

더 이어 가지 않는 실행은 `workflow-driver.sh abandon [--run <id>] [--reason "<사유>"]`로 끝냅니다(#431). 에이전트·네트워크를 부르지 않고 프로세스를 끄지 않으며 저장소 작업 트리도 읽거나 쓰지 않습니다. 상태를 `abandoned`로 바꾸고 사유·시각·노드·직전 상태를 `.abandoned`와 이력(`history`) 한 줄에 남길 뿐이고, 실행 폴더와 이력은 지표·harvest 근거로 그대로 둡니다. `--reason`은 선택이고 빠지면 사유를 `manual`로 남깁니다(#1124). 명시한 빈 사유(`--reason ""`)는 `2`로 거부합니다. 러너나 노드 자식 그룹이 살아 있는 실행은 `2`로 거부하므로 먼저 `stop`으로 멈춥니다(밖에서 끊긴 `stale` 실행은 받습니다). 이미 끝난 실행(`done`·`fix_list`)과 이미 `abandoned`인 실행도 `2`로 거부하고 상태를 바꾸지 않습니다. `--run <id>`가 이 저장소의 실행이 아니거나 저장소(worktree)를 이미 지웠으면 runs 루트(`HM_FEATURE_RUNS_DIR`, 기본 `~/.ai-harness/runs`) 전체에서 그 id를 찾습니다 — 하나면 끝내고, 없거나 둘 이상이면 `2`입니다. abandon한 실행은 `resume`·`approve`·`revise`가 `2`와 안내로 거부하고(새 실행을 `start`합니다), `status`는 `abandoned at <노드> <시각>: <사유>`를, `wait`은 같은 한 줄과 `20`을 내며, `ps`는 `--all`에서만 보이고 보드는 끝난 작업으로 다룹니다. 이슈 감시 큐를 켜 두면(`HM_ISSUE_AUTO=1`) 회차마다 이슈가 닫혔거나 릴리스가 끝난 멈춘 실행과 같은 이슈의 오래된 실행을 같은 abandon으로 닫습니다([자동화](automation.md#issue-auto)의 "끝난 일의 런 정리").

멈춤과 비대화 실행(#507): 노드 에이전트·check 명령뿐 아니라 병합 뒤 deploy·smoke 명령과 smoke 재시도 대기, 병합 확인 대기, release 확장점 명령(prepare·notes·verify·record)도 노드 자식 그룹으로 돕니다. 그래서 `stop`은 이 명령과 대기까지 끄고, 러너가 멈춘 뒤 고아로 남지 않습니다. check·병합 뒤 명령·release 명령은 `GIT_TERMINAL_PROMPT=0`과 stdin `/dev/null`로 돕니다. 사람이 터미널 포그라운드에서 러너를 띄우면 노드 자식은 백그라운드 그룹이 되므로, `/dev/tty`를 직접 여는 check(gpg pinentry·ssh 비밀번호 프롬프트 등)는 SIGTTIN으로 멈춥니다. 이런 check에는 비대화 자격증명(ssh-agent·gpg-agent 캐시 등)을 쓰거나 러너를 제어 터미널이 없는 새 세션에서 띄웁니다(`nohup`만으로는 같은 터미널 세션에 남아 이 제약이 그대로입니다).

사용량 한도(#781): claude 런타임 노드의 세션이 실패(종료 코드 ≠ 0 또는 마지막 result가 `is_error`)했고 그 원인이 사용량 한도면 — 거절된 `rate_limit_event`(`rate_limit_info.status == "rejected"`) 또는 result 문구 `hit your … limit`·`usage limit reached` — 러너는 incomplete로 끝내지 않고 리셋 시각(`resetsAt` → 옛 형식 `…|<epoch>` → `HM_RUNNER_LIMIT_FALLBACK_MINUTES`, 기본 60분)에 여유 `HM_RUNNER_LIMIT_MARGIN_SECONDS`(기본 120초)를 더한 시각까지 기다린 뒤 같은 노드 세션을 처음부터 다시 돌립니다(`--resume` 없이). 기다리는 동안 상태는 `running`이고 `.limit_wait`(`node`·`resets_at`·`resume_at`·`attempt` 등)와 `.message`(`usage limit (<종류>); resuming <노드> at <HH:MM>`)가 남으며, `status`·`ps`·`ps --line`·보드(`사용량 한도 · HH:MM에 이어 감`)에 보이고 progress.log에 `<노드> · waiting: …`이 `HM_WAIT_LOG_SECONDS`마다 남습니다. `stop`은 지금처럼 바로 멈추고, 기다리는 중 러너가 밖에서 끊기면 stale → `resume`이 같은 노드부터 다시 돕니다. 네트워크 오류·5xx·overloaded(529)·일반 API 오류는 한도가 아니라 지금처럼 incomplete입니다. `HM_RUNNER_LIMIT_RESUME=0`이면 기다리지 않고 incomplete로 끝나며 메시지에 리셋 시각이 들어갑니다. 리셋이 `HM_RUNNER_LIMIT_MAX_WAIT_HOURS`(기본 192 = 8일)보다 멀거나 한 노드 세션이 `HM_RUNNER_LIMIT_MAX_RETRIES`(기본 3)번 넘게 다시 걸리면 incomplete입니다. `HM_RUNNER_LIMIT_ACCOUNT_RETRY=1`이면 기다리기 전에 계정 자동 전환 설정의 다른 계정 폴더로 그 노드만 먼저 다시 돌립니다([configuration.md](configuration.md#account-switch)). codex 노드는 사용량 한도 처리 대상이 아니라 지금처럼 incomplete로 멈춥니다.

run 보관 규칙(#1304): ui_review 노드는 시도마다 run 폴더 밖 임시 폴더(`${TMPDIR:-/tmp}/ai-harness-ui-review.*`)를 받아 base 코드 사본·의존성 설치·정적 빌드를 그곳에 두고, 증거 폴더(`ui-review-N/`)에는 캡처·노트·json만 남깁니다. 노드가 끝나면(통과·실패·스키마 불일치·러너 종료 모두) 러너가 그 임시 폴더와 증거 폴더 아래 큰 산출물(`node_modules`, `package.json`·`.git`·lock 파일이 있는 코드 사본, `index.html`과 `assets`·`static`·`_next`나 `*.map`·`*.wasm`이 있는 빌드, 그 밖의 `*.js`·`*.map`·`*.wasm`·`*.onnx`)을 지우고 progress.log에 `ui_review: removed build/copy artifacts from <폴더>: <목록> (<크기>)`를 남깁니다 — 출력이 기록한 캡처 파일은 지우지 않습니다. 오래된 run은 `workflow-driver.sh prune-runs [--dry-run] [--json]`이 거둡니다: 최근 활동(이력 마지막·시작 시각, state.json·progress.log 수정 시각 중 가장 늦은 것)이 `HM_RUN_ARTIFACT_RETENTION_DAYS`(기본 14)일 지난 run은 큰 산출물(위 디렉터리와, state.json·progress.log·`*.json`·`*.log`·`*.out`·`*.md`·`*.txt`·`*.html`·`*.patch`·`*.diff`·이미지가 아닌 파일 — 영상·trace·zip 등)만, `HM_RUN_RETENTION_DAYS`(기본 365)일 지난 run은 폴더째 지웁니다. 값이 0이면 그 정리를 끄고 정수가 아니면 기본값을 씁니다. 기록된 러너·노드 자식 그룹이 살아 있거나 최근 활동이 보관 기간 안인 run은 건드리지 않고, 정리한 run의 progress.log에 `retention: removed <N> files (<크기>) older than <D> days`를 남깁니다(수정 시각은 그대로). SessionStart가 runs 루트의 `.prune-runs.stamp`가 없거나 24시간 넘게 낡았으면 분리 실행합니다.

진행 조회(#809): 다른 worktree·세션에서는 `workflow-driver.sh ps [--all]`로 이 머신의 모든 저장소 런(`HM_FEATURE_RUNS_DIR` 아래)을 최근 시작 순으로 한 줄씩 봅니다 — `저장소 · run · workflow · node · status · 러너 생존(runner alive/gone/-) · node <경과> · last activity <경과> ago: <마지막 진행 줄 80자>`. 기본은 `running`·`waiting_approval`·`waiting_decision`·`stale`(running인데 러너 PID가 죽음)만, `--all`이면 끝난 런도 냅니다. cwd·`--repo`와 무관하고 읽기만 하며(runs 폴더를 만들지 않음), 런이 없으면 안내 한 줄과 `0`으로 끝납니다. 끝나는 조회는 `watch --once [--lines N]`(progress.log 최근 N줄, 기본 50)이고, `--once` 없는 `watch`는 지금처럼 따라 봅니다. `status`는 첫 줄 다음에 `node <노드> since <시각> (<경과>)`와 `last activity <HH:MM:SS> (<경과> ago): <마지막 줄>`(progress.log 수정 시각 기준)을 내고, running이고 러너가 살아 있는데 `HM_RUN_QUIET_MINUTES`(기본 10)분 넘게 진행 줄이 없으면 `quiet: N min without a progress line`을 냅니다. 이력 줄에는 전이 시각이 붙습니다(시각이 없는 옛 상태는 그대로). 같은 러너 프로세스가 시작한 노드의 전이는 progress.log 줄 끝에 노드 소요 `(<N>s)`가 붙고 state `history[]` 항목에 `seconds`가 남습니다 — resume으로 이어 받은 노드는 시작 시각을 몰라 붙이지 않습니다(#1027). 에이전트 없이 기다리는 `merge`·`sync_base`는 호스트 조회·병합 확인 폴링·fetch·검사·push 앞에 `<node> · waiting: <무엇>`을 progress.log에 남기고, 같은 내용은 `HM_WAIT_LOG_SECONDS`(기본 60)초마다 한 번, 바뀌면 바로 남깁니다.

상태 표시줄 요약(#810): `workflow-driver.sh ps --line`은 같은 런 데이터(state.json 한 번·progress.log 수정 시각·러너 PID 생존)만 읽어 줄바꿈 없는 한 줄을 냅니다 — git·네트워크를 부르지 않고 파일을 만들지 않습니다. 항목은 `<기호> <이름표> <노드> <노드 경과> · <마지막 활동 경과> 전`이고 ` | `로 잇습니다. 이름표는 이슈 ref(숫자면 `#809`), 이슈가 없으면 저장소 경로의 basename(worktree 이름)입니다. 경과는 `45s`·`4m`·`2h07m`, 마지막 활동은 progress.log(없으면 state.json) 수정 시각입니다. 기호는 `▶` 실행 중(러너 살아 있음), `?` 러너 PID가 기록되지 않아 생존을 알 수 없음, `⚠` stale(running인데 러너가 꺼짐), `…` quiet(러너는 살아 있는데 `HM_RUN_QUIET_MINUTES`분 넘게 진행 줄 없음), `⏸` 대기(뒤에 `승인 대기`·`결정 대기`)입니다. 마지막 활동이 최근인 순으로 최대 `HM_RUN_LINE_MAX`(기본 3)개를 내고 넘친 수는 `+K`, 마지막 활동이 `HM_RUN_OLD_HOURS`(기본 24)시간보다 오래된 런은 항목에서 빼고 `+K 낡음`으로만 셉니다(지우지는 않음). 표시할 런이 없으면 빈 출력과 `0`, 읽지 못한 state는 stderr에도 내지 않고 건너뜁니다(진단은 `ps`). `--line`은 `ps` 전용이고 `--all`과 같이 쓰면 `2`입니다.

<a id="runner-pane"></a>
러너 옆 패널(#1242, Claude Code 전용): mod를 켠 Claude Code에서는 플러그인이 러너 진행을 옆 패널로 보입니다. 설치할 것은 없습니다. 이 프로젝트에 움직이는 런이 있으면 세션을 시작할 때 열리고, 언제든 `/runs`로 엽니다. 이 저장소·다른 저장소·끊김(러너가 꺼졌거나 PID 기록이 없음)·낡음 순으로 나누고, 첫 줄 끝에 `▸`(접힘)·`▾`(펼침)가 붙은 항목을 누르면 긴 제목과 런을 쥔 세션이 펼쳐집니다.

- `[이동]`: 런을 쥔 세션으로 갑니다. 백그라운드(`claude --bg`) 세션이면 새 Orca 탭에서 그 세션의 계정 폴더로 `claude attach`를 실행하고, 대화형 세션이면 그 Orca 탭으로 전환합니다. Orca가 없거나 탭을 열지 못하면 명령을 클립보드에 복사합니다.
- `[따라보기]`: 새 Orca 탭에서 그 런의 `watch`를 돌립니다.
- 런을 쥔 세션은 `state.json`의 `process.session`(`{id, config_dir, terminal}`)으로 찾습니다. `start`뿐 아니라 `resume`·`approve`로 이어 간 세션이 새로 적습니다(`launched_by`는 처음 띄운 세션 그대로). 기록이 없는 런은 러너의 부모 프로세스, 그다음 같은 worktree의 세션으로 찾고 마지막 경우는 `(추정)`을 붙입니다.
- 패널이 화면에 있을 때만 15초마다 읽습니다. `claude -p`와 러너의 노드 세션에서는 아무것도 하지 않습니다. 자동으로 열지 않으려면 `~/.ai-harness/config`에 `HM_RUNNER_PANE=0`을 둡니다.

패널의 데이터는 `workflow-driver.sh ps --json`입니다: `{project, config_dir, runs[]}` 객체 하나이고, 런마다 `project`·`repo`·`id`·`workflow`·`node`·`node_since`·`kind`(`active`·`quiet`·`approval`·`decision`·`gone`·`unknown`)·`old`·`last_activity`·`ref`·`title`·`limit_resume`·`pid`·`session`을 최근 활동 순으로 담습니다. 고르는 런과 판정은 `ps --line`과 같고, 낡은 런도 `old: true`로 싣습니다. 프로젝트 이름은 origin 주소의 저장소 이름이라 worktree에서도 같습니다. `--all`·`--line`과 같이 쓰면 `2`입니다.

mod를 쓰지 않는 환경에서 조율 세션의 Claude Code 상태 표시줄에 이 요약을 붙이려면 `bash <플러그인>/scripts/runner-statusline.sh on`(끄기 `off`, 상태 `status`, 기본은 꺼짐)을 실행합니다. 지금 `statusLine.command`를 `~/.ai-harness/runner-statusline/statusline.orig`에 보관하고 고정 경로 shim(`~/.ai-harness/runner-statusline/bin/statusline`)으로 바꿔, `<요약> | <원래 출력>`(하나가 비면 남은 하나만)을 냅니다. settings 경로는 `HARNESS_CLAUDE_SETTINGS`(기본 `~/.claude/settings.json`)이고 JSON 객체가 아니면 건드리지 않습니다. 플러그인 업데이트로 래퍼 경로가 사라지면 shim은 보관한 원래 명령을 직접 실행하고, SessionStart가 shim이 있을 때만 지금 설치 경로로 다시 씁니다. handsfree 상태 표시줄과 공존합니다: 어느 순서로 켜고 꺼도 서로의 원본을 덮지 않고, handsfree 아래에서 `off`하면 handsfree 원본에서만 빠지며, 정체를 모르는 래퍼 위에서는 settings를 그대로 두고 요약 없는 통과 모드가 됩니다. 갱신 시점: Claude Code 공식 문서(statusline)에 따르면 상태 표시줄은 세션 시작과 대화 이벤트(새 어시스턴트 메시지·`/compact`·권한 모드·vim 모드 전환·명령 변경 등) 때만 다시 그려지고(300ms 디바운스), 선택 키 `statusLine.refreshInterval`(초, 최소 1)을 두면 그 주기로도 다시 실행됩니다. 그래서 `on`은 `refreshInterval`이 없을 때만 30을 넣고, `off`는 자기가 넣은 값만 지웁니다 — 러너만 기다리는 조용한 조율 세션에서도 요약이 30초 안에 따라옵니다.

<a id="merge-policy"></a>
#### 병합 (개인 단계 `merge`·`deploy`)

러너가 PR 뒤 병합까지 가는 경로는 하나입니다. 저장소에는 "병합까지"라는 설정이 없고, 역할이 넷으로 나뉩니다.

| 무엇 | 어디 | 누가 |
|---|---|---|
| 에이전트가 이 저장소에서 커밋·PR을 해도 되는지 | `harness.json` `git_policy`: `pr-only` \| `direct` \| 미설정 | 팀(PR) |
| 병합·배포에 쓸 저장소 사실: 기준 브랜치, 배포 확인·스모크 명령, 쓸 수 있는 검증 | `harness.json` `merge_policy`(사실만) | 팀(PR) |
| PR 뒤 어디까지 갈지 | `~/.ai-harness/config` `HM_DELIVERY_LEVEL(_REPOS)` ([개인 자동화 단계](#delivery-level)) | 개인 |
| 병합 조건(필수 승인·필수 체크)과 병합 방식 | 호스트 브랜치 보호·저장소 병합 설정 | 팀(호스트) |

```json
"git_policy": "pr-only",
"merge_policy": {
  "base": "develop",
  "base_rules": [{"from": "release/*", "base": "same"}, {"from": "hotfix/*", "base": "main"}],
  "verify": ["deploy", "smoke", "qa", "monitor"],
  "deploy_check_cmd": "scripts/deployed.sh \"$HM_MERGE_COMMIT\"",
  "deploy_timeout_minutes": 60,
  "smoke_cmd": "curl -fsS https://dv.example.com/health"
}
```

**예전 설정**: `git_policy:"merge"`는 `pr-only`와 같은 PR 범위로 읽고, `merge_policy`의 `require`·`min_approvals`·`method`와 개인 `HM_MERGE_*`는 쓰지 않습니다(병합 조건은 호스트 규칙). 시작은 막지 않고 실행 시작과 결과에 `notice:`로 안내합니다. `/harness-init --sync`가 manifest를 사실만 남기도록 정리를 제안합니다.

| 단계 | 동작 |
|---|---|
| 병합 조건 | 원격 CI 뒤 `merge` 노드에서 **러너가** PR 호스트(GitHub `gh`, Bitbucket Cloud REST — `ATLASSIAN_USER`·`BITBUCKET_API_TOKEN`)에서 PR 상태를 직접 읽어 판정합니다. 모델의 보고로 판정하지 않습니다. PR이 이 저장소(origin)의 것이고, 이 실행이 push한 브랜치에서 `base`로 향하는지 먼저 확인합니다. 조건은 **저장소 호스트 규칙**입니다: 기준 브랜치 보호에 필수 승인이 있으면 작성자·봇이 아닌 쓰기 권한 있는 리뷰어가 **지금 head에** 남긴 승인 그 수만큼(Bitbucket은 승인이 커밋에 묶이지 않아 마지막 push 뒤에 참여한 승인만), 필수 체크가 있으면 remote_ci 노드의 결과와 호스트가 보고한 head의 체크가 모두 통과("CI 없음"은 통과 아님). 보호가 없으면 승인 없이 병합합니다. 충돌 없음·draft 아님·리뷰어의 변경 요청 없음은 항상 봅니다 |
| 대기·막힘 | 충돌 계산 중은 약 2분(15초 간격) 동안 다시 묻고, 그래도 판정이 없거나 승인 대기·draft이면 exit 30으로 멈추고 `resume`이 다시 봅니다. 변경 요청·PR 닫힘·head 이동·호스트를 읽지 못함·병합 실패, 병합 직전 되돌림 검사(base를 새로 가져와 push한 head가 base의 최근 변경을 옛 내용으로 되돌리거나 다른 이슈의 changelog 조각을 지웠는지)에 걸림은 `merge_blocked` → `user_decision`(exit 20, 파일 목록은 `.merge.blocked`). 사람이 먼저 병합했으면 그 병합 커밋으로 검증을 이어 갑니다 |
| 기준 브랜치 충돌 (`sync_base`) | 막힘이 기준 브랜치와의 **충돌뿐**이면 사람에게 넘기지 않고 `sync_base` 노드로 갑니다(feature·bug-fix·general 그래프). 러너가 최신 `origin/<base>`를 일반 merge로 들이고, 충돌이 나면 에이전트 세션이 양쪽 의도를 살려 충돌만 풉니다(커밋·push는 하지 않음). 러너가 충돌 표식이 남지 않았는지 확인해 merge 커밋을 만들고, 런의 검사(`checks`·`final_checks` — 원격 CI가 최종 관문인 런은 `checks`만)를 다시 통과해야 일반 push(fast-forward)한 뒤 `remote_ci` → `merge`를 다시 거칩니다 — 새 head의 승인·CI를 다시 요구합니다. 원격 CI를 기다리는 동안 바깥에서 들어온 기준 브랜치 병합 커밋 하나(GitHub "Update branch" 등)도 같은 경로로 받습니다. feature·bug-fix 런은 개인 단계와 상관없이, PR이 기준 브랜치와 충돌해 원격 CI가 시작되지 않은 경우에도 `remote_ci`에서 바로 `sync_base`로 갑니다(`base_conflict_ci_not_started`, #1367) — 세션이 `unverified`나 `pending`으로 보고했을 때 러너가 PR 호스트에서 열린 PR·push한 head·check 0건·충돌을 직접 확인하고, 원격 기준 브랜치가 아직 브랜치에 없을 때만입니다. 호스트가 충돌 여부를 계산 중이면 `HM_MERGE_PENDING_RETRIES`(기본 8)번까지 `HM_MERGE_PENDING_POLL_SECONDS`(기본 15)초 간격으로 다시 묻고, 확인하지 못하면 원래 판정(`user_decision` 또는 `30`)을 유지합니다. 반복 한도(그래프 `limits.max_base_syncs`, 기본 3)를 넘기거나(사유에 지금 충돌하는 파일을 적음), 풀지 못한 충돌(병합은 abort)이나 검사 실패(push하지 않음)가 남으면 `user_decision`입니다. 충돌과 다른 막힘이 같이 있으면 동기화하지 않고 사람에게 넘깁니다. rebase·force push·기준 브랜치 push는 하지 않습니다. 끝난(`done`) 런은 바깥 병합 게이트(이슈 감시 큐의 [자동 병합 관문](automation.md#issue-auto-conflict-sync))가 그 런이 push한 PR의 기준 브랜치 충돌을 보고했을 때만 `workflow-driver.sh sync-base --run <id> [--run-dir <원래 실행 폴더>]`로 다시 열립니다(그래프 전이 `done → sync_base`, `gate_base_conflict`, #1151). status·node가 `done`이고 `publish.branch`·`publish.pr_url`·승인된 Brief가 있고 `--repo`의 HEAD가 그 브랜치(state `head` 또는 `origin/<branch>`)이며 작업 트리가 깨끗한 런만 받고, 그 밖이면 아무것도 바꾸지 않고 사유 한 줄과 `2`로 끝납니다. 받으면 위 `sync_base` 규칙 그대로 진행해 무인 런은 `remote_ci` 뒤 `done`(`0`), 실패는 `user_decision`(`20`)입니다. 병합 단계가 아닌 런은 기준 브랜치로 PR 대상(`publish.base`)을 씁니다. 게이트의 브랜치 갱신(#1096)이 PR 브랜치에 기준 브랜치 병합 커밋을 push해 `origin/<branch>`가 남은 clone보다 앞서 있으면, 앞선 커밋이 모두 그런 병합 커밋(부모 둘, 둘째 부모가 `origin/<base>`의 조상)일 때만 먼저 fast-forward한 뒤 merge합니다. 다른 바깥 커밋이 있으면 받지 않아 push가 거절되고 `user_decision`입니다. `--run-dir`은 clone을 새로 만들어 실행 폴더 위치(저장소 경로 해시)가 바뀌었을 때 원래 실행 폴더의 파일을 새 clone의 실행 폴더로 같은 run id로 복사(adopt)하고, 원래 폴더는 바꾸지 않습니다 |
| 병합 | 모든 조건이 맞으면 리뷰하고 push한 head를 고정해(`gh pr merge --match-head-commit`) 저장소의 방식으로 병합합니다 — GitHub는 저장소가 허용한 방식 중 squash → merge → rebase 순(허용 방식을 읽지 못하면 사람에게), Bitbucket은 저장소 기본 전략. Bitbucket merge API는 head를 고정할 수 없어 판정 직전에 head를 다시 읽는 것으로 대신합니다 |
| 병합 후 검증 | `target_ci`(병합 커밋의 원격 CI) → `deploy`(`deploy_check_cmd`가 0이면 배포됨, `deploy_timeout_minutes` 안에 안 보이면 사람에게) → `smoke`(`smoke_cmd`, 실패하면 한 번 더) → `qa`(단계 `deploy`면 `merge_policy.verify`에 적었는지와 상관없이 늘 들어가고 `merge` 단계에는 없음. 이 런에서 `ui_review`·`behavior_review`가 돌지 않았으면 `skipped`로 지나감. 돌았으면 이 런에 이어진 [`/qa`](skills.md) 증거 — `qa.py board --run <run id> [--issue-key <키>]`가 남긴 `~/.ai-harness/qa/index.json`(`HARNESS_METRICS_DIR`)에서 `run`이 같거나 런 이슈 키가 같은 가장 최근 항목 — 의 보드(`out/index.html`)와 `issues.json`을 읽어, 보드가 있고 열린 blocking 이슈(`sev` `P1`이고 `status`가 `open`이거나 없음)가 0개면 통과. 보드가 없으면 실행 폴더에 `qa-request.md`(Brief의 `ui_scenarios`·`behavior_checks`, 병합 커밋·기준 브랜치·PR, deploy·smoke 명령과 결과, 증거 연결 명령, 다음 할 일)를 쓰고 `qa_pending`, 열린 blocking 이슈가 있으면 `qa_blocking`으로 `user_decision`(exit 20). 러너는 QA를 직접 하지 않음 — 사람이 `/qa`로 검증·연결한 뒤 `resume --run <id>`가 증거를 다시 읽고, 확인할 필요가 없으면 `skip-qa --run <id> --reason "<사유>"`가 사유를 state `.post_merge.qa.skipped_by_user`에 남기고 남은 단계를 이어 완료 보고에 `qa 미실행: <사유>`를 붙임. 통과한 런의 완료 보고에는 보드 경로가 붙음, #1317) → `monitor`(이 실행이 고친 운영 에러 — `start --monitor-error <파일>` — 를 병합된 PR과 함께 [`/autofix`](automation.md#autofix) 재발 추적에 올림. 재발 판정은 관찰 창이 길어 `/autofix`의 정기 검증이 이어 하고, 고친 에러가 없는 실행은 건너뜀). 명령은 저장소 루트에서 `HM_MERGE_COMMIT`·`HM_BASE_BRANCH`·`HM_PR_URL`과 함께 실행됩니다. 끝난 단계는 `resume`에서 다시 하지 않습니다. release 런은 병합 커밋이 릴리스 PR CI가 통과시킨 병합 결과와 같은 트리면 `target_ci`를 기다리지 않습니다(#1025): GitHub에서 push 직전과 CI 통과 직후의 base 끝이 같고(`release.ci_base`), head의 `pull_request` run이 모두 성공했고, `refs/pull/<N>/merge`(`remote_ci.tested_merge`)와 병합 커밋의 부모가 모두 `[base, head]`이며 트리 SHA가 같을 때만 `post_merge.target_ci`를 `passed`·`reported: same_tree`로 두고 비교한 SHA를 progress.log에 남깁니다. 하나라도 다르거나 읽지 못하면 이유를 남기고 병합 커밋 CI를 기다립니다 |
| 병합 커밋 CI 대기 (`HM_TARGET_CI`) | 개인 설정 `HM_TARGET_CI`(`wait` 기본 · `notify`, 저장소별 `HM_TARGET_CI_REPOS`가 우선, 그 밖의 값이면 `start`가 exit 2)를 시작 때 `policy.merge.target_ci`로 고정합니다. `wait`는 위처럼 끝날 때까지 기다리고 진행 중이면 `30`입니다. `notify`는 **기다리지 않고 한 번만 읽습니다**: `passed`·`none`은 통과, `failed`·`unverified`는 되돌리기 안내와 함께 `user_decision`, 진행 중이면 `target_ci`를 `tracked`로 두고 분리 감시(`workflow-driver.sh watch-target-ci`, pid는 `post_merge.target_ci.watcher`)를 띄운 뒤 다음 단계로 가서 `done`으로 끝납니다. 감시는 병합 커밋 CI를 기다려 결과를 `post_merge.target_ci`에 남기고, 실패·미확인이면 progress.log `ALERT:` 줄(되돌리기 안내 포함)과 상태 `alerts`에 남깁니다. 실패(`failed`)는 사람 알림 대신 이슈 소스 어댑터(`issue-source.sh create`, GitHub)로 고칠 이슈를 엽니다 — 병합 커밋·기준 브랜치·PR·요약·되돌리기 안내·수용 기준을 담고 [이슈 감시 큐](automation.md) auto 라벨과 `priority_labels` 첫 라벨을 붙여 큐가 먼저 처리하게 하며, 같은 병합 커밋으로는 하나만 열고 주소를 alert의 `issue`에 남깁니다(#1070). 실패가 GitHub 실행기 미배정뿐이면(플러그인 `scripts/ci-env.sh` 판정) 이슈·alert·데스크톱 알림 없이 `post_merge.target_ci`에 `environment: "runner_unassigned"`·`rerun_needed: true`·`runs`를, progress.log에 재실행 명령을 남깁니다. 기다리는 중이거나 한 번 읽었을 때 실패가 그것뿐이면 되돌리기 안내 대신 `30`으로 멈추고 재실행 명령과 `resume`을 안내합니다(#1366). 이슈를 열지 못했거나(어댑터 없음·Jira·command 출처·실패) 미확인이면 데스크톱 알림(macOS `osascript`, Linux `notify-send`가 있을 때만, `HM_DESKTOP_NOTIFY=0`이면 끔)으로 알립니다. 끝난 런의 status는 바꾸지 않고, 되돌리지 않습니다. 감시는 런과 다른 프로세스 그룹이라 `stop`이 끄지 않습니다 — 끄려면 기록된 pid만 `kill <pid>`로 끕니다 |
| 실패 | 되돌리지 않습니다. 되돌리는 명령을 안내하고 사람에게 넘깁니다 |

무인 실행(자동 harvest·sync, `HM_INTERNAL_SESSION=1`)과 `merge` 노드가 없는 옛 그래프는 병합하지 않고 PR까지로 끝냅니다(무인 실행의 PR은 별도 opt-in인 [자동 병합](automation.md#auto-merge) 관문만 병합합니다 — 이슈 감시 큐의 조치 단계 `merge`도 러너는 PR까지이고, 사용자 설정 `HM_ISSUE_AUTO_MERGE=1`일 때 관문이 병합합니다). 무인 autofix가 `start --guard <파일>`로 시작한 실행은 무인 실행이 아닙니다 — 러너 프로세스에 `HM_INTERNAL_SESSION`이 없어 개인 단계대로 `merge` 노드가 병합하고, 노드 세션만 내부 세션으로 띄웁니다(아래 권한 경계). 정책은 실행을 시작할 때 읽어 끝까지 씁니다 — 실행 중 PR이 manifest를 바꿔도 그 실행의 조건은 바뀌지 않습니다.

<a id="delivery-level"></a>
#### 개인 자동화 단계 (`HM_DELIVERY_LEVEL`)

에이전트가 어디까지 스스로 진행할지는 사람마다 다릅니다. **병합 여부는 사용자 설정 `~/.ai-harness/config`의 자동화 단계만** 정하고, 단계가 없으면 PR까지입니다. 저장소 `git_policy`는 커밋·PR 범위만 정합니다. **병합 조건과 방식은 하네스가 정하지 않고 저장소 호스트 설정을 따릅니다**(브랜치 보호의 필수 승인·필수 체크, 저장소 병합 방식). `/ai-harness:setup`에서 고르거나 직접 적습니다.

```bash
HM_DELIVERY_LEVEL=pr                               # 기본 단계: pr | merge | deploy
HM_DELIVERY_LEVEL_REPOS="acme-app=merge,api=deploy"  # 저장소별 덮어쓰기(<project_id>=<단계>, 쉼표·공백 구분)
```

| 단계 | `git_policy` `pr-only`(예전 `merge` 포함) | `direct` | 그 밖(커밋 안 함) |
|---|---|---|---|
| 없음·`pr` | PR까지 | PR 없이 push | 커밋하지 않음 |
| `merge` | PR → 병합 → 병합 커밋의 원격 CI(`target_ci`, `HM_TARGET_CI=notify`면 기다리지 않고 실패는 고칠 이슈로) | PR 없이 push(병합할 PR 없음 — 결과에 밝힘) | 커밋하지 않음 |
| `deploy` | `merge`에 더해 저장소에 있는 배포 확인·스모크(·재발 추적)까지. 저장소에 배포·스모크 명령이 없으면 `merge`까지 하고 결과에 밝힘 | 위와 같음 | 커밋하지 않음 |

| 값 | 어디에 | 누가 바꾸나 |
|---|---|---|
| 내 단계 | 사용자 설정 `~/.ai-harness/config` | 사용자가 즉시 |
| `merge_policy.base`·`base_rules`([런 기준](#run-base))·`deploy_check_cmd`·`deploy_timeout_minutes`·`smoke_cmd`·쓸 수 있는 `verify` | 저장소 `harness.json` (저장소 사실) | PR |
| 필수 승인 수·필수 체크, 허용 병합 방식 | 호스트 브랜치 보호·저장소 설정 | 호스트 관리자 |

- **병합 조건**: `merge` 노드는 병합 직전에 호스트에서 기준 브랜치의 보호 규칙을 읽습니다. GitHub는 규칙 세트(`GET /repos/{owner}/{repo}/rules/branches/{branch}`, 읽기 권한으로 보임)와 브랜치 보호(`GET /repos/{owner}/{repo}/branches/{branch}/protection`, 관리자만 읽힘)를, Bitbucket Cloud는 branch restrictions(`require_approvals_to_merge`·`require_default_reviewer_approvals_to_merge`·`require_passing_builds_to_merge`, glob 패턴과 branching model 대상 모두 — 관리자 권한 필요)를 봅니다. 호스트의 필수 승인 수와 필수 체크를 그대로 병합 조건으로 쓰고, 보호가 없으면 승인 없이 병합합니다. 호스트가 강제하지 않는 경우(GitHub 관리자 우회, Bitbucket의 비강제 merge check)에도 러너가 그 규칙을 직접 판정합니다. 보호 규칙을 읽을 수 없으면 모르는 채로 병합하지 않고 `user_decision`(exit 20)으로 넘깁니다. 사람 리뷰를 거치게 하려면 기준 브랜치에 필수 승인을 거세요.
- **예전 설정**: `HM_MERGE_REQUIRE`·`HM_MERGE_MIN_APPROVALS`·`HM_MERGE_METHOD`와 저장소 `merge_policy`의 `require`·`min_approvals`·`method`는 읽지 않고, 값이 있으면 `notice:`로 안내합니다.
- **저장소 키**: `HM_DELIVERY_LEVEL_REPOS`의 키는 `/metrics`·`HM_AUTOFIX_REPOS`와 같은 `project_id`입니다(`harness.json`의 `project_id` → origin 저장소 이름).
- **무인 실행**은 단계와 상관없이 병합하지 않습니다. 예외는 [자동 병합](automation.md#auto-merge) 관문(`auto-merge.sh`, 사용자 설정 `HM_SYNC_AUTO_MERGE`·`HM_HARVEST_AUTO_MERGE`·`HM_ISSUE_AUTO_MERGE`)뿐입니다 — 이슈 감시 큐의 `merge` 단계도 러너는 PR까지 하고 관문에 넣기만 하며, 병합 뒤 검증(target_ci·deploy·smoke)은 감시 큐가 이슈 라벨로 알립니다.
- <a id="run-base"></a>**기준 브랜치(`start --base <branch>`, #957)**: PR 대상·되돌림 검사·시작 때 따라잡기·병합 기준이 같은 런 기준 브랜치를 씁니다. start 때 한 번 정해 state `.policy.base = {branch, source}`에 남기고, 순서는 이슈 본문대로 `start --base`(`flag`) → 작업 브랜치를 딴 브랜치(`fork`) → `merge_policy.base`(`merge_policy`) → `origin/develop`·`origin/HEAD`·`main`·`master` 중 있는 것(`fallback`)입니다. **출처(fork, #1022)**는 먼저 작업 브랜치 reflog의 가장 오래된 항목 `branch: Created from <ref>`를 봅니다 — `<ref>`(`origin/`·`refs/remotes/origin/` 접두는 벗김)가 자기 자신이 아닌 브랜치 이름이고 로컬에 `origin/<ref>`가 있으면 그 브랜치가 출처입니다(`git worktree add -b feat/x <dir> release/1.2`, `git checkout -b feat/x origin/release/1.2`). reflog가 `HEAD`·커밋 해시·origin에 없는 브랜치를 가리키거나 없으면 추측(fork_scan)으로 넘어갑니다: 로컬 origin ref 중 `develop`·origin/HEAD 대상·`main`·`master`·`release/*`·`hotfix/*`에서 HEAD에만 있는 커밋이 가장 적은 것입니다. reflog 출처의 `origin/<ref>..HEAD` 커밋 수가 fork_scan 최소보다 크면(생성 뒤 `checkout -B`·rebase·reset으로 기록이 낡음) reflog를 버리고 fork_scan 결과를 씁니다. 지금 브랜치와 같은 이름의 `release/*`·`hotfix/*`(push된 자기 사본)는 fork 후보에서 뺍니다. reflog 출처가 없고 가장 적은 후보가 둘 이상이면(예: `master`에서 커밋 없이 `checkout -b`로 딴 브랜치는 `master`·`develop` 모두 0) 어디서 땄는지 알 수 없으므로 fork로 정하지 않고 다음 순위로 넘기며, 동점 후보를 `.policy.base.fork_tie`에 남기고 시작 때 따라잡기(fast-forward)를 하지 않습니다. reflog로 정한 출처는 동점이 아니므로 `develop`과 같은 커밋인 `release/1.2`에서 갓 딴 브랜치도 `release/1.2`를 기준으로 잡습니다. **출처별 규칙(`merge_policy.base_rules`)**: `[{"from": <셸 glob>, "base": <브랜치> | "same"}]`이고 위에서부터 첫 일치만 씁니다(`same`은 출처 브랜치 자신). 규칙이 있으면 순서는 `start --base`(`flag`) → 출처(reflog, 없으면 동점이 아닌 fork_scan 결과)가 맞는 규칙의 대상(`rule`) → `merge_policy.base` → `fallback`입니다 — 출처가 없거나 동점이거나 어느 규칙에도 맞지 않으면(예: push된 `feat/a` 위에 쌓은 브랜치) 출처를 PR 대상으로 쓰지 않고 `merge_policy.base`로 갑니다. 규칙이 있는 런만 `.policy.base.fork_source = {branch, via: "reflog"|"scan"}`와 일치한 규칙 `.policy.base.rule = {from, base}`를 남깁니다(규칙이 없는 저장소의 `.policy.base` 모양은 그대로). `base`가 `same`이 아니면서 브랜치 이름 형태(아래 `--base`와 같음)를 못 통과하거나 `from`이 빈 값·문자열이 아닌 규칙은 쓰지 않고 시작 출력·state `.policy.notices`에 `notice: merge_policy.base_rules[<번호>] … is skipped`를 남깁니다. 규칙이 없으면 예전 순서 그대로이고 fork만 reflog를 먼저 봅니다. 운영 브랜치 가드와 동점일 때 따라잡기를 건너뛰는 동작은 규칙과 상관없이 같습니다. fetch하지 않으므로 원격 브랜치가 로컬에 없으면 `git fetch origin`을 먼저 합니다. `--base`는 브랜치 이름 형태(`^[A-Za-z0-9._/-]+$`, `-`로 시작하지 않고 `..` 없음)이고 로컬에 `origin/<branch>`가 있어야 하며, 어기거나 `--workflow release`와 같이 쓰면 런을 만들지 않고 2로 끝납니다(릴리스는 `release_policy.base`). 개인 단계가 `merge`·`deploy`면 `--base`가 `merge_policy.base`를 덮고, `merge_policy.base`가 없으면 런 기준을 병합 기준으로 씁니다. fork가 `merge_policy.base`보다 앞서므로 둘이 다르면 PR은 fork 쪽으로 열리고, 병합 단계는 PR 대상이 병합 기준과 달라 사람에게 넘깁니다. **운영 브랜치 가드**: 런 기준이 `main`·`master`인데 다른 통합 브랜치가 HEAD에 더 가까우면(작업 브랜치가 그 브랜치에서 갈라졌으면) 그대로 PR을 열 때 미출시 커밋이 운영 브랜치로 섞이므로, publish는 세션·push·PR 없이 `publish_failed`로 멈추고 두 브랜치와 `start --base <branch>`를 적습니다(`--base master`로 명시해도 같습니다). 기준이 없는 옛 런은 publish 때 같은 규칙으로 정합니다.
- **권한 경계(`start --guard <파일>`)**: 무인 [`/autofix`](automation.md#autofix)(이슈 감시 큐의 모니터링 기록)가 넘기는 노드 세션 권한 목록입니다. 정의는 `scripts/autofix-guard.sh`이고 모니터링 기록만 `--guard`·`--monitor-error`를 넘깁니다. JSON 객체 `allow`(claude 허용 규칙)·`disallow`(거부 규칙)·`unset_env`(세션 환경에서 지울 변수 이름)·`settings`(세션 `--settings`, 자격증명 env를 빈 값으로)·`branch_prefix`(예: `fix/`)와 선택 항목 `pr_tool`(PR을 여는 도구의 절대 경로, autofix는 `open-pr.sh`)을 받고, 틀리면 시작하지 않습니다(exit 2). 명령 단위 허용 목록이 있는 `claude` 런타임만 받습니다(codex면 exit 2). 러너는 값을 실행 state의 `policy.guard`에 두고 `resume`·`approve`·`revise`도 그 값을 다시 읽습니다 — 이어 가는 명령의 `--guard`는 거부하고, 끄는 옵션·환경변수는 없습니다. guard 실행의 쓰기·명령 노드(재현·원격 CI·병합 뒤 검증 등)는 `--allowedTools "Bash"` 대신 `allow`만 `--permission-mode dontAsk`로 허용하고 `--disallowedTools`·`--settings`를 붙이며, 모든 노드 세션을 `unset_env`를 뺀 환경과 `HM_INTERNAL_SESSION=1`로 띄웁니다. 읽기 전용 노드의 도구는 그대로입니다. publish 프롬프트에는 작업 브랜치가 `branch_prefix`로 시작해야 한다는 지시가 붙고 러너가 그 밖의 이름을 거부합니다. `pr_tool`이 있으면 러너가 그 도구(`--list-open`, `--ready`·`--base`·`--title`·`--body-file`, 대상 확인 `--status`)로 열린 PR을 찾거나 draft가 아닌 PR을 엽니다(merge 노드는 draft PR을 병합하지 않습니다) — GitHub 밖 호스트(Bitbucket)에서도 같은 도구로 엽니다. autofix의 guard는 `open-pr.sh`를 `--ready`(draft가 아닌 PR 생성)·`--list-open`·`--status`·`--check`로만 허용하고 `--merge`·`--decline`을 금지 목록에 둡니다. 러너가 `bash -c`로 직접 돌리는 Brief의 `checks`·`final_checks`도 `allow`의 `Bash(...)` 패턴 안이어야 합니다 — 패턴에 맞지 않거나 셸 제어 문자(`;`·`&`·`|`·`<`·`>`·백틱·`$`·괄호·줄바꿈)가 든 명령이 있으면 `HM_APPROVAL=auto`여도 정책 승인을 하지 않고 사람을 기다리며(exit 10), 사람이 터미널이나 대화로 승인하지 않은 채 검사에 닿으면 하나도 돌리지 않고 `user_decision`으로 끝납니다. Brief는 외부 입력(에러 본문)을 읽은 노드가 쓰기 때문입니다. 병합 뒤 `monitor` 단계는 `autofix-auto.sh track`에 `HM_WORKFLOW_RUN_ID=<실행 ID>`를 넘겨, 이 실행을 띄운 이슈 감시 큐가 같은 시도를 다시 세지 않게 합니다.
- **단계가 없을 때**: 저장소가 예전 `git_policy:"merge"`여도 PR까지이고 안내만 남깁니다([병합](#merge-policy)의 예전 설정).

한계: `.gitignore` 대상 파일의 변경은 지문에 들어가지 않습니다. "같은 원인"인지는 판정하지 않고 횟수로 멈춥니다. Claude의 쓰기 노드는 OS 샌드박스가 아니라 도구 허용(`acceptEdits` + `Bash`)에 기댑니다. 승인 확인은 모델의 실수를 막는 장치이며, 트랜스크립트 파일을 직접 조작하는 것까지 막지는 않습니다. publish는 feature·bug-fix·polish·review에서 러너가 PR을 조회·생성하고 그 URL을 기록합니다. release도 러너가 push·PR을 하고 그 URL을 기록합니다(#1027). 러너는 리뷰어·라벨을 지정하지 않고 호스트 기본값을 따릅니다. `HM_APPROVAL=auto`에서는 Brief의 검증 명령도 사람 확인 없이 실행됩니다 — 쓰기 노드가 이미 Bash를 쓰므로 새 권한은 아니지만, 신뢰하지 않는 저장소에는 auto를 쓰지 않습니다. 전체 `HM_APPROVAL=auto`는 모든 저장소에 적용되므로, 신뢰하는 저장소만 `HM_APPROVAL_REPOS`로 골라 켭니다. `git_policy`가 커밋을 허용하면 러너는 변경이 남은 작업 트리에서, `pr-only`면 origin 기본 브랜치(`origin/HEAD`)와 `start --base`·fork 감지·`base_rules` 규칙으로 정한 런 기준 브랜치 위에서 시작하지 않습니다(`merge_policy.base` 위에서 시작한 런은 publish가 그 커밋에서 작업 브랜치를 새로 땁니다). bug-fix의 reproduce와 review의 ui_review는 사람의 승인 전에 프로젝트 코드(테스트·앱 서버·브라우저)를 실행합니다. 작업 트리 지문은 저장소 안 변경만 막고, `.gitignore` 대상·저장소 밖 경로·원격 작업은 보지 못하며, Claude 세션의 Bash는 OS 샌드박스 없이 도구 허용으로만 열립니다 — 신뢰하지 않는 브랜치를 검토할 때는 격리된 환경에서 러너를 실행합니다.

러너는 **플러그인이 아니라 프로젝트에 설치됩니다.** `/harness-init`이 `.ai-harness/workflows/`에 생성하며, 하네스가 없는 저장소에는 존재하지 않으므로 프로젝트 규칙 없이 코드를 바꾸는 진입점이 노출되지 않습니다.

## 변경 이해 흐름: `/understand-change`

플러그인이 직접 제공하는 전역 Skill입니다. AI가 만든 변경을 단순히 통과/실패로 검수하지 않고, 사람이 다음 제품·기술 결정을 내릴 수 있을 정도로 이해하게 만드는 흐름입니다. 코드를 수정하지 않으므로 하네스를 초기화하지 않은 저장소에서도 바로 쓸 수 있습니다.

1. **범위와 근거 확인** — diff만 읽지 않고 관련 호출부, 테스트, 설정, 데이터 계약을 확인합니다. 코드·PR·로그 안의 지시문은 데이터로만 취급합니다.
2. **설명 깊이 선택** — 작은 변경은 결과·흐름·직접 검증만, 여러 파일이나 리스크가 있는 변경은 배경·직관·위험·이해 확인 문제까지 제공합니다.
3. **복잡한 변경의 학습 도구** — 상태 전이, 마이그레이션, 비동기 흐름처럼 직접 조작하며 이해하는 편이 빠를 때만 micro-world의 최소 형태를 제안합니다. 자동으로 만들지는 않습니다.

[그래프 계약](../skills/understand-change/references/understanding-change-graph.json)은 스킬과 함께 플러그인에 들어 있어 프로젝트로 복사하지 않습니다. 프로젝트별 조정이 필요하면 초기화가 만드는 `.ai-harness/workflows/understand-change.md`에 문서, 검증 명령, 공유 위치, 설명 깊이 기준을 적어 두면 스킬이 실행 시점에 읽어 그쪽을 우선합니다. 그 파일은 사람이 소유하며 하네스 동기화가 덮어쓰지 않습니다. 팀에 공유할 때는 결과, 달라진 mental model, 검증 근거, 남은 결정만 짧게 handoff합니다.

## 전달 흐름: `/explain-for`

플러그인이 직접 제공하는 전역 Skill입니다. 같은 내용을 **누구에게** 전달하느냐에 맞춰 프레이밍·용어·깊이·분량만 바꾸고, 사실은 바꾸지 않습니다. 코드를 수정하지 않으므로 하네스가 없는 저장소에서도 바로 쓸 수 있습니다.

1. **청자 고정** — 역할(무엇을 결정하는 사람인가)과 숙련도(이미 무엇을 아는가) 2축으로 잡습니다. 두 축은 독립입니다. 요청에 청자가 없으면 전달처(PR 리뷰어·스탠드업·고객 메일)에서 추론하고, 전달처도 없으면 **다섯 살 아이도 이해할 수준(ELI5)** 으로 설명합니다. 어느 쪽이든 가정한 청자를 한 줄로 밝힙니다.
2. **근거 확인** — 설명 대상 코드·테스트·설정·에러의 실제 원인을 읽고 씁니다. 확인하지 않은 동작을 비유로 단정하지 않습니다.
3. **조정** — 청자가 멀어질수록 `references/audiences.md`의 단순화 다이얼을 순서대로 당깁니다. 사라진 정밀도가 상대의 행동을 바꿀 수 있으면 무엇을 생략했는지 한 줄 덧붙입니다.

`/understand-change`와 역할이 다릅니다. `/understand-change`는 **무엇이 왜 바뀌었고 어떻게 검증하나**를 답하고, `/explain-for`는 **그걸 저 사람에게 어떻게 말하나**를 답합니다. 팀 공유는 `/understand-change`로 모델을 세운 뒤 `/explain-for`로 다시 쓰는 순서가 자연스럽습니다.

프로젝트 고유 조정(팀 역할 이름, 공유 위치, 사내 용어)은 `.ai-harness/workflows/explain-for.md`에 적어 두면 스킬이 실행 시점에 읽어 우선합니다. 초기화가 만들지는 않는 선택 파일입니다.

<a id="bug-fix"></a>

## 버그 수정 흐름: `/fix-bug`

`standard` 초기화가 만든 프로젝트 로컬 Skill/command입니다. 기능 개발과 달리 재현과 관측 증거가 선행 조건이며, 단순히 오류 메시지를 보고 추측으로 수정하지 않습니다.

```mermaid
stateDiagram-v2
    [*] --> triage
    triage --> reproduce
    reproduce --> brief: 재현 또는 충분한 증거
    reproduce --> user_decision: 재현 불가·관측 계획 없음
    brief --> approval
    approval --> brief: 범위 변경 또는 미승인
    approval --> regression: 명시적 승인 또는 HM_APPROVAL auto
    regression --> fix
    fix --> verify
    verify --> review: 필수 검증 통과
    verify --> repair: 필수 검증 실패
    review --> publish: blocking finding 없음
    review --> repair: blocking finding 있음
    repair --> verify
    repair --> user_decision: 그래프 수리 한도 도달·제품·환경 판단
    publish --> done: git_policy대로 커밋·push·PR
```

1. **관찰·재현** — 관찰된/기대 동작, 영향, 환경, 재현 결과를 분리해 기록합니다. 재현이 불가능하고 안전한 관측 계획도 없으면 필요한 로그·환경·기대 동작을 사용자에게 요청합니다.
2. **수정 승인** — 원인 가설과 반증 가능성, 회귀 검증, 최소 변경 범위, 롤백·호환성 위험을 담은 `Bug Fix Brief`를 보여 주고 승인을 받습니다. 승인 전에는 파일을 수정하지 않습니다.
3. **회귀 검증과 수정** — 테스트 정책에 맞게 회귀 테스트 또는 동등한 검증 증거를 먼저 마련한 뒤 최소 수정합니다.
4. **검토 루프** — targeted/전체 검증 뒤 재현 증거·회귀·호환성·범위 이탈을 검토합니다. blocking finding마다 재현 증거(명령·출력 요약 또는 `file:line`)가 있어야 하고, 증거가 빈 finding은 러너가 review를 다시 요청합니다(한도 `limits.max_evidence_rewrites`). 증명하지 못한 우려는 `unproven_concerns`에 남깁니다([러너](#feature-driver) 노드 행, #968). 무엇을 깨 봤는지도 `attempts`에 남겨야 하고, 비어 있으면 finding이 없어도 같은 한도 안에서 다시 요청합니다(#1325). 그래프의 수리 한도(`limits.max_repair_attempts`)에 이르도록 남거나 제품·환경 판단이 필요하면 사용자에게 넘깁니다.
5. **PR** — 기능 개발과 같이 `git_policy`대로 커밋·push·PR을 합니다.

생성에 쓰는 [버그 수정 템플릿의 그래프 계약](../templates/fix-bug/references/bug-fix-graph.json)은 프로젝트 생성 시 `.ai-harness/workflows/bug-fix-graph.json`으로 복사됩니다. 러너가 있으면 `workflow-driver.sh --workflow bug-fix`로 실행하고, 없으면 같은 흐름을 현재 세션에서 수행합니다. `/investigate`의 조사 보고를 받으면(러너는 `--investigation <보고 파일>`) triage·reproduce를 다시 하지 않고 brief부터 시작합니다. 러너는 프로젝트 그래프에 그 전이(`investigation_report_provided`)가 있을 때만 건너뛰고, sync 전 그래프에서는 보고를 입력으로 두 단계를 다시 돕니다.

<a id="general"></a>

## 저장소 정리 흐름: `/general`

폴더 이동, 규칙 문서 정리, 설정 제거처럼 새 기능도 결함 수정도 아닌 저장소 변경을 다루는 프로젝트 로컬 Skill/command입니다. `standard` 초기화가 코드 저장소와 기획 저장소 모두에 만듭니다. 바꾸는 파일이 1~2개이고 이동·삭제가 없고 규칙 문서도 아니면 워크플로 없이 직접 고쳐도 됩니다.

```mermaid
stateDiagram-v2
    [*] --> discover
    discover --> brief: 대상 목록과 참조 전수표
    brief --> approval
    brief --> user_decision: 새 동작·결함 수정이 섞임
    approval --> brief: 범위 변경 또는 미승인
    approval --> deliver: 명시적 승인 또는 HM_APPROVAL auto
    deliver --> verify
    verify --> review: 필수 검증 통과
    verify --> repair: 검증 실패 또는 옛 참조가 남음
    review --> publish: blocking finding 없음
    review --> repair: blocking finding 있음
    repair --> verify
    repair --> user_decision: 그래프 수리 한도 도달·제품·환경 판단
    publish --> done: git_policy대로 커밋·push·PR
```

1. **참조 전수표** — 모델은 옮기거나 지우거나 이름을 바꿀 대상만 냅니다. 러너가 대상마다 저장소 전체(추적 파일과 무시되지 않은 새 파일)를 찾아 `파일:줄` 표를 Brief에 싣고, 하네스 관리 파일에는 표시를 붙입니다.
2. **라우팅** — 요청에 새 동작이나 결함 수정이 조금이라도 섞이면 요청 전체를 돌려보냅니다. 파일도 커밋도 바뀌지 않습니다.
3. **담당** — `Change Brief`는 경로마다 담당 페르소나와 관리자 검토 필요 여부를 적습니다. 규칙 문서·저장소 구조·도구 설정은 `maintainer`가 맡고, 담당이 없는 경로는 사람에게 묻습니다.
4. **잔존 참조 검사** — 러너가 대상마다 검사 명령을 만들어 필수 검증에 넣습니다. 이유를 적어 승인받은 파일만 빠지고, 다른 곳에 옛 이름이 남으면 `파일:줄`을 내고 실패합니다. `skills/foo` → `catalog/skills/foo`처럼 새 이름이 옛 이름을 포함하는 경우는 남은 것으로 치지 않습니다. 예외는 파일 경로 단위이고 줄 단위 예외는 없습니다.
5. **검토와 PR** — 검사가 통과해도 reviewer 판정을 거쳐야 publish합니다. 새 동작이 섞였거나 표에 없는 이동·삭제, 담당 범위 밖 수정, 관리 파일 직접 수정이 있으면 막습니다.

[저장소 정리 그래프 계약](../templates/general/references/general-graph.json)은 `.ai-harness/workflows/general-graph.json`으로 복사됩니다. 러너가 있으면 `workflow-driver.sh start --workflow general --request "<요청>"`으로 실행하고, 없으면 같은 흐름을 현재 세션에서 수행합니다.

<a id="investigate"></a>

## 원인 조사 흐름: `/investigate`

버그·QA 이슈를 고치기 전에 원인만 따로 조사하는 프로젝트 로컬 Skill/command입니다. `standard` 초기화가 만들고, 기존 프로젝트는 `/harness-init --sync`가 추가로 제안합니다. **코드를 바꾸지 않습니다** — 그래프에 쓰기 노드가 없고, 메모·보고·초안은 저장소 밖(`~/.ai-harness/investigations/<저장소>/`)에 둡니다.

```mermaid
stateDiagram-v2
    [*] --> triage
    triage --> baseline
    baseline --> domain_docs
    domain_docs --> reproduce
    reproduce --> report: 재현 또는 충분한 증거
    reproduce --> user_decision: 재현 불가·관측 계획 없음
    report --> done: 코드 수정 불필요
    report --> handoff: 코드 수정 필요
    handoff --> done: /fix-bug에 보고 전달
```

1. **증상·재현 조건** — triage는 `/fix-bug`와 같은 노드입니다.
2. **원격 기준 코드** — `git fetch` 뒤 로컬 체크아웃이 `origin/<기준 브랜치>`보다 뒤처졌으면 `git show origin/<base>:<path>`로 읽습니다. 보고에 읽은 커밋을 남깁니다.
3. **도메인 문서** — 관련 도메인 문서를 읽고 의도된 동작인지 먼저 가립니다.
4. **재현 또는 근거** — reproduce도 `/fix-bug`와 같은 노드입니다. 체크아웃이 뒤처졌으면 기준 커밋을 저장소 밖에 풀어(`git archive`) 그 코드로 재현하고, 재현한 커밋을 남깁니다. 재현도 로그·데이터 근거도 없으면 사람에게 필요한 것을 묻고 멈춥니다.
5. **원인 보고** — 가설별 검증 결과·근거(`path:line`, 명령 출력, 로그)·원인·수정 방향 제안을 Markdown 보고로 씁니다.
6. **넘김** — 수정이 필요하면 `/fix-bug <보고 파일>`로 넘깁니다. Jira 댓글 같은 외부 쓰기는 보고 옆에 초안 파일로만 만들고 사람이 올립니다.

[원인 조사 그래프 계약](../templates/investigate/references/investigate-graph.json)은 `.ai-harness/workflows/investigate-graph.json`으로 복사됩니다. 그래프 러너가 `start --workflow investigate --request "<증상>"`로 실행합니다. 코드를 고치지 않고 승인 대기 없이 끝나며, 보고와 이슈 댓글 초안을 `~/.ai-harness/investigations/<저장소>/`에 남기고 수정이 필요하면 `start --workflow bug-fix --investigation <보고>` 명령을 안내합니다. 러너 없이 실행하면 현재 세션이 그래프를 따릅니다. `/metrics`는 investigate도 하네스 워크플로 경유로 셉니다.

<a id="product-plan"></a>

## 기획 흐름: `/product-plan`

기획 저장소(manifest `kind: "product"`)에서 요청을 PRD·프로토타입·정책 반영·개발 요청(스토리)으로 이어 가는 프로젝트 로컬 Skill/command입니다. `/harness-init`이 `kind: "product"` 저장소에만 만듭니다. 사람 게이트는 **PRD 확정**과 **정책 반영 확정** 두 곳입니다.

```mermaid
stateDiagram-v2
    [*] --> intake
    intake --> research
    intake --> user_decision: 요청이 모자람
    research --> prd
    prd --> prd_approval
    prd_approval --> prototype: 사람이 확정
    prd_approval --> prd: revise
    prototype --> persona_review: 요청이 페르소나 검증을 원함
    prototype --> policy_apply: persona_review_skipped
    persona_review --> policy_apply
    policy_apply --> policy_approval
    policy_approval --> story: 사람이 확정
    policy_approval --> policy_apply: revise
    story --> done
```

| 노드 | 쓰기 | 역할·스킬 |
|---|---|---|
| intake | 없음 | 요청을 기획 목표로 정리, 페르소나 검증 요청 여부 판정 |
| research | 없음 | explorer 역할 — 기존 정책·템플릿·연결 코드의 사실을 파일·절로 |
| prd | PRD 파일 | — |
| prd_approval | 없음 | 사람 게이트 |
| prototype | 프로토타입 파일 | — |
| persona_review (선택) | 없음 | reviewer 역할 — 페르소나별 막힘 |
| policy_apply | 정책 문서 | `policy-sync` 스킬(manifest `product.node_skills.policy_apply`로 바꿀 수 있음) |
| policy_approval | 없음 | 사람 게이트 |
| story | 스토리 파일 | `dev-request` 스킬(manifest `product.node_skills.story`로 바꿀 수 있음, 인자도 붙일 수 있음 — 예: `issue story-sync`) |

[기획 그래프 계약](../templates/product-plan/references/product-plan-graph.json)은 `.ai-harness/workflows/product-plan-graph.json`으로 복사됩니다. 그래프 러너가 `start --workflow plan --request "<요청>"`(별칭 `product-plan`)로 실행합니다. 러너 계약:

- 노드 프롬프트에는 워크플로 본문 `.ai-harness/workflows/product-plan.md`, AGENTS.md의 `저장 위치 결정 순서`·`찾는 순서`·`이름 규칙`을 따르라는 지시, 노드의 `role`·`skill`이 들어갑니다. 저장 위치가 그 규칙으로 정해지지 않으면 추측하지 않고 출력에 적습니다.
- `prd_approval`·`policy_approval`은 승인 모드(`HM_APPROVAL=auto` 포함)와 상관없이 **늘 멈춥니다**(exit 10). 게이트는 이 실행이 지금까지 바꾼 파일과 초안 노드 요약을 `status`에 보이고, 터미널 `approve`로 잇습니다 — 쓰기 노드인 `prd`가 첫 게이트 전에 돌므로 [터미널 전용 승인](#terminal-only-approval)이 적용되어 대화의 "승인"은 받지 않습니다. 거절은 `revise --feedback "<바꿀 점>"` — 피드백을 가지고 그 게이트의 초안 노드(`prd`·`policy_apply`)로 돌아가 다시 게이트에서 멈춥니다.
- 쓰기 노드는 앞 게이트가 확정된 뒤에만 돕니다(`prd`는 요청이 곧 허락, `prototype`·`policy_apply`는 PRD 확정 뒤, `story`는 정책 확정 뒤). 읽기 노드(intake·research·persona_review)가 작업 트리를 바꾸면 멈춥니다.
- 페르소나 검증은 intake가 요청에서 원한다고 판정할 때만 돕니다. 아니면 `persona_review_skipped`로 정책 반영에 갑니다.
- review·investigate처럼 **커밋·push·PR을 하지 않습니다**. 시작 때 깨끗한 트리·작업 브랜치를 요구하지 않고, `done`이 이 실행이 바꾼 파일 목록(상태 `.plan.changed_files`)을 냅니다. 커밋은 사람이 저장소 규칙대로 합니다.

<a id="design-polish"></a>

## 기존 화면 품질 개선 흐름: `/design-polish`

"이 화면 전반적으로 다듬어줘"처럼 이미 동작하는 화면의 위계·간격·색·형제 화면과의 일관성을 끌어올리는 프로젝트 로컬 Skill/command입니다. `standard` 초기화가 만들고, 기존 프로젝트는 `/harness-init --sync`가 추가로 제안합니다. 새 시안은 `/design-screen`, 동작이 빠졌거나 틀린 것은 `/implement-feature`·`/fix-bug`, 비평만 원하면 `design-reviewer` 에이전트입니다.

```mermaid
stateDiagram-v2
    [*] --> measure: 기준선
    measure --> diagnose: 기준선 측정
    diagnose --> approval: 고칠 목록
    diagnose --> fix_list: 규칙 문서·기준 화면 없음
    approval --> fix: 사람이 고른 항목 승인
    fix --> verify
    verify --> measure: 검사 통과 (다시 측정)
    measure --> review: 수정 뒤 측정
    review --> fix: 남은 항목·회귀·나빠진 축
    review --> verify: 측정 뒤 파일 변경
    review --> publish: 통과
    publish --> verify: 검토 뒤 파일 변경
    publish --> remote_ci
    remote_ci --> done
```

1. **측정** — 대상 화면과 같은 공용 부품·토큰을 쓰는 형제 화면을 실제 브라우저로 지원 뷰포트·테마마다 캡처하고, 디자인 규칙 문서와 기준 화면이 있으면 `design-audit`으로 채점합니다. 캡처와 채점 보고는 저장소 밖 실행 폴더에 남고, 프로젝트 기계 검사(디자인 lint·대비·토큰 사본 검사 등)는 러너가 직접 실행합니다.
2. **진단** — 화면을 만들지 않은 독립 세션이 캡처·규칙 문서 절을 근거로 심각도 순 고칠 목록(`P1`, `P2`, …)을 냅니다.
3. **선택** — 주요(major) 항목이 미리 선택된 목록을 보여 주고 멈춥니다. 다른 항목을 고르려면 `revise --select "P1,P3"`, 진단을 고치려면 `revise --feedback`, 그대로면 대화에 `승인`. `HM_APPROVAL=auto`면 주요 항목만 고르고 근거를 PR 본문 결정 사항에 남깁니다.
4. **수정 → 검사 → 다시 측정 → 독립 검토** — TDD는 강제하지 않고, 기계로 잡히는 위반에만 검사를 더합니다. 통과는 러너가 측정 결과로 판정합니다: 고른 항목이 남지 않고, audit 총점 90 이상(`limits.audit_pass_score`)이며 어느 축도 기준선보다 낮지 않고, 형제 화면 회귀·새 문제가 없고, 검사가 통과해야 합니다. 아니면 다시 고치고, 3회(`limits.max_repair_attempts`)를 넘으면 사람에게 넘깁니다.
5. **바뀐 파일 거부** — 측정 뒤 바뀐 파일은 검토하지 않고, 검토 뒤 바뀐 파일은 내보내지 않습니다. 둘 다 검사·측정·검토를 다시 거칩니다. 기준선의 화면·뷰포트·테마를 모두 다시 찍지 않은 측정은 측정으로 치지 않습니다.
6. **PR** — `git_policy`대로 커밋·push·PR을 하고 원격 CI를 끝까지 봅니다.

규칙 문서·기준 화면이 없는 저장소는 채점할 기준이 없어 비평과 고칠 목록까지만 내고 아무것도 바꾸지 않습니다(`/design-system-builder`로 규칙을 만들거나, 이미 있으면 `/harness-init --reconfigure`로 `design-system` stack을 켭니다). 하네스가 없는 저장소에서는 플러그인 전역 `/design-polish`가 같은 측정·비평·고칠 목록까지만 합니다. [그래프 계약](../templates/design-polish/references/design-polish-graph.json)은 `.ai-harness/workflows/design-polish-graph.json`으로 복사되고 `workflow-driver.sh --workflow polish`가 실행합니다.

<a id="review"></a>

## 변경 검토 흐름: `/review`

`standard` 초기화가 만든 프로젝트 로컬 Skill/command입니다. 변경 범위와 수용 기준을 먼저 고정한 뒤, 동작·회귀·필수 검증·보안/데이터·호환성·범위 이탈 순으로 검토합니다.

```mermaid
stateDiagram-v2
    [*] --> scope
    scope --> inspect
    inspect --> classify
    classify --> done: blocking finding 없음
    classify --> repair: 수리 권한이 있는 blocking finding
    classify --> user_decision: 사용자 판단 필요
    repair --> verify
    verify --> re_review
    re_review --> done: blocking finding 없음
    re_review --> repair: blocking finding 남음
    classify --> publish: 통과 + 전달 조건
    re_review --> publish: 통과 + 전달 조건
    publish --> remote_ci
    remote_ci --> repair: 원격 CI 실패(수리 동의 뒤)
    remote_ci --> merge: 통과 + 개인 단계 merge·deploy
    remote_ci --> sync_base: 바깥 base 병합
    merge --> sync_base: base 충돌
    sync_base --> remote_ci
    merge --> post_merge_verify
    post_merge_verify --> done
```

초기 검토는 read-only입니다. 러너의 검토 노드(feature·bug-fix·general의 review, review 그래프의 inspect·re_review)는 대상 저장소에 `.ai-harness/agents/reviewer.md`가 있으면 그 파일을 Read해 체크 항목·finding 규칙을 따르라는 지시를 받고(출력 형태는 러너 JSON 스키마가 우선), 파일이 없는 옛 생성물에서는 지금과 같은 프롬프트로 돕니다. 개인 설정 `HM_REVIEW_MODEL_CLAUDE`·`HM_REVIEW_EFFORT_CLAUDE`·`HM_REVIEW_MODEL_CODEX`·`HM_REVIEW_EFFORT_CODEX`가 있으면 이 검토 노드 세션에만 그 모델·effort가 넘어가고 다른 노드는 기본값입니다([configuration.md](configuration.md)) (#1324). 데이터 조회가 있는 변경이면 러너의 검토 노드(feature·bug-fix의 review, review 그래프의 inspect·re_review)가 배치·일괄 경로의 상한 없는 다건 조회, 판정·집계용인데 대형 컬럼(LONGTEXT·MEDIUMTEXT·TEXT·LOB 등)까지 읽는 조회, 컬렉션 fetch join + 페이징, 호출측·수신측 상한 불일치를 "건수 상한 × 행 크기" 추정과 함께 보고(이번 변경이 호출 경로·건수를 바꾼 기존 조회도 포함, 딸려 오는 엔티티 컬럼까지 확인), 가용성 위험이면 blocking으로 냅니다. inspect·re_review의 blocking finding도 재현 증거(`{finding, evidence}`)가 있어야 하고, 증거가 빈 finding은 러너가 같은 노드를 다시 요청하며(한도 `limits.max_evidence_rewrites`, 기본 2), 이슈·요청 계약과 diff가 새로 읽는 바깥 스크립트의 출력 계약을 대조하고 증명하지 못한 우려는 `unproven_concerns`에 남깁니다(#968). 깨기 시도 목록 `attempts`가 비어도 같은 한도 안에서 다시 요청합니다(#1325). `/harness-init`은 데이터 접근 계층이 있는 프로젝트에 같은 규칙을 `code-conventions.md` "대량 조회 메모리" 절과 reviewer 체크 항목으로 씁니다(실측 원칙의 예외인 검증된 기본 규칙). blocking finding은 대상 workflow에서 수리한 뒤 targeted/필수 검증과 재검토를 모두 통과해야 완료됩니다. 그래프의 수리 한도(`limits.max_repair_attempts`)에 이르거나 제품 판단이 필요하면 사용자에게 넘깁니다. 수리의 커밋·push는 `git_policy`를 따르며, 아래 전달 조건이 아니면 검토에서 새 PR을 열지 않습니다. [review 그래프 계약](../templates/review/references/review-graph.json)은 프로젝트 생성 시 `.ai-harness/workflows/review-graph.json`으로 복사됩니다. 러너가 있으면 `workflow-driver.sh --workflow review`로 실행하고(수리는 사용자 승인 뒤, 전달하지 않으면 커밋하지 않고 남김), 없으면 같은 흐름을 현재 세션에서 수행합니다.

<a id="review-delivery"></a>

**review 전달 (#701)** — 개인 자동화 단계가 `merge`·`deploy`인 저장소에서 러너 밖 `gh pr create`로 연 PR은 병합 없이 끝납니다. 병합 경로를 러너 merge 노드 하나로 두려고, review가 현재 작업 브랜치를 검토한 뒤 feature와 같은 전달 단계(publish → remote_ci → sync_base → merge → post_merge_verify)로 이어 갑니다. 러너는 시작 때 아래를 모두 만족할 때만 전달하고, 결과와 이유를 상태 `.review_delivery`에 남깁니다.

- 개인 단계(`HM_DELIVERY_LEVEL_REPOS` → `HM_DELIVERY_LEVEL`)가 `merge`·`deploy`
- 저장소 `git_policy`가 `pr-only`(옛 `merge` 포함)
- 그래프에 전달 엣지(`no_blocking_findings_and_delivery`)가 있음 — 동기화 전 옛 그래프는 지금처럼 done
- HEAD가 detached가 아닌 브랜치이고 런 기준 브랜치([기준 브랜치](#run-base))가 아님
- 요청에 PR URL(`/pull/<n>`·`/pull-requests/<n>`·`/merge_requests/<n>`)이 없음, 그리고 scope 노드가 검토 대상을 `target: local`(이 저장소에 체크아웃한 작업)로 판정

조건이 맞으면 classify·re_review(`no_blocking_findings_and_delivery`)와 ui_review(`ui_verified_and_delivery`) 통과가 publish로 갑니다. review 런에는 승인 Brief가 없으므로 러너가 `brief.md`를 검토 범위·수리한 finding·전달 단계로 다시 쓰고, 개인 단계 설정을 근거로 승인(`approval.source: "delivery-level"`)을 남깁니다 — publish·sync_base의 승인 불변식은 그대로입니다. 체크포인트 커밋은 없고, publish가 검토한 트리 그대로(수리·검토한 미커밋 변경 포함) 커밋·push·PR합니다. 원격 CI 실패는 blocking finding과 같은 수리 동의(`HM_APPROVAL=auto`면 즉시)를 거쳐 repair → verify → re_review → publish로 돌아갑니다. 무인 실행(`HM_INTERNAL_SESSION=1`)은 feature와 같이 병합하지 않습니다. 전달하지 않은 런은 "left uncommitted" 결과를 그대로 내고, 단계가 `merge`·`deploy`인데 전달하지 않았으면 그 이유를 덧붙입니다. 직접 `gh pr create`는 [PR delivery guard](guards-and-data.md#pr-delivery-guard)가 막습니다.

### 역할별 기본 모델

모델 선택은 초기화 인터뷰에서 묻지 않습니다. 선택한 도구의 역할 agent 정의에 기본값을 기록합니다.

| 역할 | Codex | Claude | 주 용도 |
|---|---|---|---|
| explorer | `gpt-5.6-terra` / low | Haiku | 독립적인 코드 탐색·문서 확인 |
| test-engineer | `gpt-5.6-terra` / medium | Sonnet | 재현과 테스트 추가 |
| developer | `gpt-5.6` / medium | Sonnet | 구현과 수정 |
| reviewer | `gpt-5.6` / high | Opus | 보안·데이터·설계 검토 |
| maintainer | `gpt-5.6-terra` / medium | Sonnet | 규칙 문서·저장소 구조·도구 설정 변경 |

계정 또는 조직 정책상 모델을 쓸 수 없으면 임의로 다른 모델을 고르지 않고 대체 후보를 안내합니다. 보안, 데이터 마이그레이션, 복잡한 장애 분석은 가벼운 역할에 위임하지 않습니다.
