---
name: harness-init
description: 프로젝트 AI 하네스 최초 셋업·설정 변경·생성물 동기화. 프로젝트를 실측 분석해 AGENTS.md·.ai-harness docs·워크플로·페르소나를 스캐폴딩하고, 기존 하네스는 안전한 diff와 관리 파일 해시로 최신 템플릿에 동기화한다. 여러 독립 저장소를 담는 상위 폴더에서는 workspace 모드로 라우팅 진입점만 만든다.
---

# /harness-init — 프로젝트 AI 하네스 셋업 / 변경 / 동기화

현재 프로젝트(cwd)를 분석해 `.ai-harness` 하네스 구조를 스캐폴딩한다. 이후 `/metrics`로 관찰, `/harvest`로 개선하는 사이클의 시작점. **기존 하네스가 있으면 설정 변경 또는 생성물 동기화 모드로 동작한다.**

인자: `$ARGUMENTS` — 아래 인터뷰 답을 미리 줄 수도 있음 (예: `standard`, `tdd`, `codex`, `guard`, `auto`). 기존 프로젝트에서는 `--sync`(동기화 계획), `--sync --apply`(안전한 생성물 적용), `--reconfigure`(수준 인터뷰)를 쓴다. `--sync --apply --auto --base <branch>`는 자동 sync가 띄우는 무인 실행이다(6번의 7). 인자가 없으면 현재 설정을 보여 주고 동기화 / 설정 변경 / 둘 다 중 선택하게 한다.

경로 표기: 아래 `$ROOT` = 이 SKILL.md가 있는 디렉터리의 두 단계 상위(플러그인 루트).

## 0. 모드 판정

- cwd에 `.ai-harness/workspace.json` 있음 → **기존 workspace** (아래 7-6으로)
- cwd가 **git repo가 아님** → 먼저 `$ROOT/scripts/workspace-scan.sh scan --root .`을 돌린다. `candidate:true`(하위에 독립 git 저장소 2개 이상)면 **workspace 모드** (아래 7번으로). `candidate:false`면 사용자에게 `git init` 여부 확인 후 단일 프로젝트 흐름
- `.ai-harness/`와 `AGENTS.md` **둘 다 없음** → **신규 셋업** (1번부터 진행)
- **하나라도 있음** → **기존 하네스 모드** (아래 6번으로) — AGENTS.md만 있는 프로젝트도 기존 하네스로 취급, 절대 덮어쓰지 않는다

## 1. 프로젝트 분석 (질문보다 먼저 — 질문에 실측 컨텍스트를 담기 위해)

빌드 파일로 감지: 언어/프레임워크(`build.gradle*`, `pom.xml`, `package.json`, `pyproject.toml`, `go.mod` 등), 테스트 프레임워크·**기존 테스트 규모**(테스트 파일 수, 커버리지 게이트 유무), 빌드/실행 명령, git 컨벤션(최근 커밋 메시지·브랜치명 패턴 `git log --oneline -30`, `git branch -a`), 패키지/모듈 구조(주요 디렉토리와 의존 방향).

**프론트엔드 스택 감지**: `package.json`의 dependencies에 `react`·`vue`·`svelte`·`@angular/core` 등이 있으면 프론트엔드 프로젝트다. 단 `react-native`나 `expo`가 함께 있으면 `react`는 웹 프론트의 근거가 아니다 — 아래 네이티브 앱 감지로 가고, `react-native-web`(또는 웹 진입점과 `react-dom`)이 함께 있을 때만 웹 프론트로도 본다. 이때 프론트 판단 Skill(아래 stack 게이트)의 생성 후보가 된다 — 백엔드 전용 저장소에는 만들지 않는다. FSD(Feature-Sliced Design) 여부도 함께 본다: `src/` 아래 `shared`·`entities`·`features`·`pages` 레이어 디렉터리가 있거나 `steiger.config.*`가 있으면 FSD 사용으로 판단하고, 애매하면 §2에서 사용자에게 묻는다.

**사용자 화면(UI) 감지**: 프론트엔드 스택이거나, 서버가 HTML을 렌더링하는 화면이 있으면 UI 프로젝트다 — `templates/**/*.html`·`*.jinja`·`*.j2`(Flask/Jinja·Django), `src/main/resources/templates/`(Thymeleaf), `*.jsp`, `app/views/**/*.erb`(Rails), `resources/views/**/*.blade.php`(Laravel) 같은 템플릿과 그 화면이 쓰는 CSS, 그리고 서버·빌드 없이 여는 **단일 HTML 화면**(보드·리포트·기준 화면처럼 저장소에 커밋된 독립 `.html` — 테스트·fixture·vendor·예시·빌드 산출물 디렉터리의 것은 빼고). 이때 UI 검토 계약(`ui-review`, 아래 stack 게이트 `ui`)의 생성 후보가 된다. 함께 실측할 것: 앱을 띄우는 명령과 접속 주소, 로그인·시드 데이터 방법, 디자인 문서·의미 토큰·공통 컴포넌트·기준 화면(디자인 시스템 예시 페이지)의 위치, 지원 테마, 브라우저 자동화 도구(Playwright 등) 유무. React 전용 판단 Skill과 달리 서버 렌더링 프로젝트도 대상이다.

**네이티브 앱 감지**: 아래 중 하나가 있으면 네이티브 앱이다 — `package.json` dependencies의 `react-native` 또는 `expo`(대개 `app.json`·`app.config.*`가 함께 있다), `pubspec.yaml`의 `flutter:` SDK 의존, `*.xcodeproj`·`*.xcworkspace`·`Podfile`, `build.gradle`·`build.gradle.kts`의 `com.android.application` 플러그인, 또는 화면을 가진 `com.android.library` 플러그인(Compose 의존이나 레이아웃 리소스가 함께 있을 때 — 화면 없는 SDK 라이브러리는 제외)(Compose면 `androidx.compose` 의존이나 `buildFeatures { compose = true }`도 보인다). 백엔드 Gradle(Spring Boot의 `org.springframework.boot` 플러그인만 있는 `build.gradle`)이나 Java·Kotlin 소스만으로는 네이티브로 보지 않는다 — Android 플러그인이 근거다. 이때 네이티브 UI 검토(`native-ui`, 아래 stack 게이트 `native`)의 생성 후보가 된다. React Native·Expo 저장소는 웹 프론트(`frontend`)나 웹 UI(`ui`)로 잡지 않는다 — 브라우저 전제 검토가 늘 미검증으로 끝나기 때문이다. `react-native-web`으로 웹도 내면 `native`와 웹 쪽 stack을 둘 다 후보로 둔다. 대상 플랫폼(iOS·Android·React Native·Flutter)은 새 stack으로 쪼개지 않고 `.ai-harness/docs/ui.md`에 적는다. 함께 실측할 것: 빌드·설치·실행 명령, 시뮬레이터·에뮬레이터 기기와 도구(Xcode·`xcrun simctl`, Android SDK·`adb`, Flutter·Expo CLI) 유무, 로그인·시드 방법, 지원 기기 크기·다크 모드·글자 크기, 디자인 문서·의미 토큰·공통 컴포넌트·카탈로그 화면 위치.

**릴리스 방식 감지** (standard에서만 — 결과는 manifest `release_policy`): 아래가 모두 맞으면 태그 방식(`flow:"tag"`)이다 — ① 원격에 기본 브랜치(`main` 또는 origin의 HEAD 브랜치)와 `develop`이 함께 있다(`git ls-remote --heads origin`), ② `v?X.Y.Z` 형태 태그가 있다(`git ls-remote --tags origin`), ③ 버전 파일(`package.json`·`*plugin.json`·`release.json`·`pyproject.toml`·`build.gradle*`·`pom.xml` 중 하나)이 있다, ④ `CHANGELOG.md`에 버전 절(`## vX.Y.Z`·`## [X.Y.Z]`·`## X.Y.Z`)이 있다. 하나라도 빠지면 `flow:"unknown"`이다. 맞은 근거와 빠진 근거를 `evidence`에 문장으로 남긴다(예: `"vX.Y.Z tags on origin"`, `"no CHANGELOG version sections"`). 태그 방식이면 실측으로 확장점을 제안해 사람이 확정한다: `base`(기본 브랜치)·`source`(`develop`)·`branch_prefix`(최근 릴리스 브랜치 이름에서, 없으면 `release/v`)·`tag_prefix`(태그에 `v`가 붙으면 `v`, 아니면 빈 문자열), `prepare_cmd`(버전 파일·CHANGELOG를 그 버전으로 맞추는 저장소 스크립트가 있을 때만 — `$HM_RELEASE_VERSION`을 받게), `notes_cmd`(CHANGELOG의 그 버전 절을 출력하는 명령 — 저장소에 없으면 비워 두고 사람이 정한다), `generate_notes`(GitHub이고 PR 목록을 노트에 덧붙여 왔으면 true), `verify_cmd`·`verify_timeout_minutes`(릴리스가 실제로 나갔는지 보는 명령, 기본 60분)·`record_cmds`(마일스톤 정리 같은 뒷정리 명령 배열). 근거가 없는 확장점은 비워 둔다 — 러너가 건너뛴다. 팀 전용 도구 이름은 템플릿·예시에 넣지 않고 그 저장소의 스크립트·명령만 적는다. Git Flow release 브랜치를 쓰는 저장소도 지금은 `unknown`으로 기록한다.

분석 결과는 문서 초안의 **실측 근거**가 된다 — 추측으로 채우지 않는다. 규모가 크면 탐색 서브에이전트(Explore 등)에 위임.

## 1-1. 기존 에이전트 자산 융화 (하네스 파일을 쓰기 전에)

팀이 이미 운영하는 에이전트 자산(`CLAUDE.md`·`.claude/agents`·`.claude/skills`·라우터 스킬·settings hook)이 있으면 하네스는 그 **옆에 하나 더 세우지 않는다.** 같은 역할의 페르소나가 둘이면 위임 대상이 모호해지고, 기존 라우팅("코드를 고치는 손은 이 셋 중 하나")과 하네스 워크플로가 서로 다른 지휘 체계가 된다. 하네스가 공급하는 것은 **절차(그래프·Brief 승인·검증 루프)·문서·가드**이고, 일하는 손은 가능한 한 기존 에이전트다.

```bash
$ROOT/scripts/existing-assets.sh scan --root . --templates "$ROOT/templates"
```

출력은 사실만 담는다: `instructions`(CLAUDE.md 위치와 `agents_import`·`imports_agents`, 루트 컨벤션 문서), `agents`(이름·모델·description·`skills`), `skills`(`template_collision`·`identical_to_template`·`routes_agents` = 로컬 에이전트를 부르는 라우터 후보), `commands`, `settings`(기존 hook 이벤트·`enabled_plugins`), `external_refs`(`plugin:agent` 참조와 `declared` 여부), `claude_dir_ignored`. 모든 목록이 비어 있으면 이 절을 건너뛴다.

1. **역할 매핑 초안**: 하네스 역할 슬롯(explorer·developer·test-engineer·reviewer·docs-updater)마다 description·본문으로 책임이 겹치는 기존 에이전트를 찾는다. 담당을 나누는 라우터 스킬(`routes_agents:true`)이 있으면 그 스킬이 정한 대로 구현 슬롯(developer·test-engineer)을 라우터에 맡기는 안이 기본이다. 매핑은 §2 인터뷰 7번에서 사용자가 확정한다 — 추측으로 정하지 않는다. 프론트엔드 프로젝트의 기존 팀 에이전트·라우터가 하네스 프론트 팀 역할 세트(§4)와 같은 일을 하면, 기존 자산을 유지하는 매핑 외에 **역할 세트로 교체**하는 안도 함께 보인다(아래 §2 6번의 `프론트 팀 구성`). 교체를 고르면 기존 파일은 사람 소유이므로 삭제 목록을 diff와 함께 보이고 승인받은 뒤에만 지우며, 기존 본문의 프로젝트 고유 사실(경로·검증 명령·토큰 체계·호칭)은 지우기 전에 `.ai-harness/docs/frontend.md`로 옮긴다.
2. **매핑된 슬롯은 생성하지 않는다**: 확정된 슬롯은 `.claude/agents/<slot>.md`(해당 integration)를 만들지 않고, 워크플로 본문의 위임 대상·AGENTS.md 페르소나 표를 기존 이름(또는 "라우터 `<path>`가 정한 담당")으로 쓴다. 기존 에이전트가 없는 integration(대개 Codex)은 하네스 페르소나를 그대로 만든다. 확정 결과를 manifest `roles`에 기록한다(아래 형식). 이미 생성된 페르소나가 매핑으로 대체되면 sync plan이 `orphaned`(`role_adopted`)로 제거 후보에 올린다.
3. **가드와 맞물리게**: 편집 가드는 편집하는 세션의 transcript에서 docs Read를 찾는다. 매핑된 기존 에이전트 본문에 Preflight 한 줄("작업 전 `AGENTS.md` Preflight와 `.ai-harness/docs/code-conventions.md`(테스트면 `testing.md`)를 Read한다")이 없으면 첫 편집에서 막힌다. 기존 에이전트는 사람 소유 파일이므로 **diff를 보이고 승인받은 뒤에만** 그 한 줄을 넣는다. 승인이 없으면 가드 충돌 가능성을 최종 보고에 적는다.
4. **지침 파일**: 기존 CLAUDE.md는 내용을 보존하고 맨 위에 `@<agents_import>` 한 줄만 넣는다 — `.claude/CLAUDE.md`면 `@../AGENTS.md`다(import는 파일 위치 기준). 루트 CLAUDE.md를 새로 만들지 않는다(두 지침이 이중 로드된다). 컨벤션 문서는 docs에서 링크·요약으로 연결하고 복사하지 않는다.
5. **같은 이름 스킬**(`template_collision:true`): 기존 것을 유지하고 `harness-sync-state.sh exclude --reason existing`으로 기록해 다음 sync가 덮어쓰기나 add로 제안하지 않게 한다. `identical_to_template:true`면 템플릿 그대로이므로 사용자에게 관리 생성물로 넘길지(그러면 exclude하지 않고 `record`) 묻는다. 맞춤본이 템플릿과 다르면 차이 요약을 보고한다.
6. **settings**: 기존 `.claude/settings.json`의 hook·권한은 보존하고 하네스 키만 병합한다. 같은 이벤트에 hook이 이미 있으면 배열에 추가한다.
7. **`.claude/` gitignore**(`claude_dir_ignored:true`): 강제 추가(`git add -f`)하지 않는다. 팀이 `.claude/`를 커밋하지 않기로 했을 수 있으므로, `.gitignore`에 하네스 경로만 예외(`!.claude/agents/` 등)로 둘지 / `.claude` 생성물을 빼고 진행할지 사용자에게 묻는다.
8. **기존 자산 점검표** (보고 전용 — 사람 소유 파일이라 자동으로 고치지 않는다): `external_refs` 중 `declared:false`(저장소가 선언하지 않은 플러그인 — 설치 안 한 팀원에게서 그 경로가 끊긴다), 매핑된 에이전트 frontmatter `skills:`와 본문이 부르는 스킬의 불일치, 코드와 모순되는 서술(존재하지 않는 경로·"아직 X가 없다"류 — 실측으로 확인한 것만), 여러 파일에 반복된 같은 규칙(원본 한 곳 + 참조로 합치는 안)을 **파일:줄 · 문제 · 제안(수정/삭제/병합)** 표로 보인다. 사용자가 고른 항목만 적용한다.

## 2. 수준 인터뷰 (AskUserQuestion — 엄격도는 사용자가 정한다)

하네스 엄격도는 프로젝트 성격에 따라 크게 다르다 (예: 프로덕션 백엔드는 TDD 강제 + 커버리지 게이트가 맞지만, 사이드 프로젝트에 그 수준은 과함). **기본값을 가정하지 말고 물어본다.** 단, 1단계 실측을 질문 설명에 반영한다 (예: "현재 테스트 파일 0개" / "jacoco 게이트 이미 있음").

1. **하네스 규모**: `minimal`(AGENTS.md+docs만) / `standard`(+워크플로·페르소나). Codex Skill 진입점은 아래 도구 통합에서 Codex를 선택할 때 추가한다. `full`은 규모가 아니라 아래 편집 가드 옵션의 이전 명칭이므로 새로 선택하지 않는다.
2. **테스트 정책**: `TDD 강제`(Red→Green→Refactor, test-engineer가 RED 전담) / `테스트 필수`(순서 무관, 구현 후 작성 허용) / `권장만` / `없음`(testing.md·test-engineer 생성 안 함)
   - 실측과 모순되면 지적: 기존 테스트가 0개인데 TDD 강제를 고르면 "기존 코드엔 characterization부터 필요" 경고
3. **git 통제 수준**: `PR 필수`(manifest `git_policy:"pr-only"` — 에이전트가 커밋·일반 push·PR 생성까지) / `직접 커밋 허용`(`git_policy:"direct"` — 커밋·일반 push까지, PR은 프로젝트 워크플로가 요구할 때만). 이 값은 커밋·PR 범위만 정한다. **PR 뒤 병합·배포까지 맡길지는 묻지 않는다** — 사람마다 다르므로 개인 설정(`/ai-harness:setup`의 자동화 단계, `~/.ai-harness/config`의 `HM_DELIVERY_LEVEL`)이 정하고, 병합 조건은 PR 호스트의 브랜치 보호(필수 승인·필수 체크)를 따른다고 설명에 적는다. force push는 어느 쪽이든 에이전트가 하지 않는다. 값이 없거나 그 밖이면 에이전트는 별도 허가 없이 커밋·push·PR을 하지 않는다(이전 동작). `merge`(저장소 차원의 "병합까지")는 선택지에 없다 — 저장소 한 곳의 값이 개인 단계가 없는 모두의 에이전트를 병합하게 만들기 때문이다. 기존 manifest의 `git_policy:"merge"`는 러너가 `pr-only`와 같은 PR 범위로 읽고(병합하지 않음, 실행 결과에 안내), 설정 변경·sync에서 `pr-only`로 바꾸자고 제안한다(§6의 예전 병합 설정).
3-1. **병합에 쓸 저장소 사실** (`PR 필수`를 골랐을 때만, standard에서만 — 러너가 없는 minimal은 묻지 않는다): 개인 단계가 `merge`·`deploy`인 사람의 러너가 쓸 **저장소 사실만** 묻고 manifest `merge_policy`에 기록한다. 병합 여부·병합 조건·병합 방식은 묻지 않는다(개인 설정). 모르면 비워 둔다 — 비워 두면 그 단계에서 할 수 있는 만큼만 한다.
   - **병합 대상 브랜치**(`base`): 러너가 병합할 수 있는 기준 브랜치. 실측한 기준 브랜치(`develop` 등)를 제안해 확정받는다. 비우면 origin 기본 브랜치이고, 둘 다 없으면 병합하는 실행이 시작하지 않는다. 다른 브랜치를 향한 PR·다른 저장소의 PR·이 실행이 push하지 않은 브랜치의 PR은 병합하지 않는다. 러너는 병합 직전에 이 브랜치의 호스트 보호 규칙을 읽어 그 조건대로 병합하므로(보호가 없으면 승인 없이 병합), 사람 리뷰를 거치게 하려면 호스트에서 필수 승인을 걸라고 알린다.
   - **배포 반영 확인 명령**(`deploy_check_cmd`, `deploy_timeout_minutes` 기본 60): 0으로 끝나면 배포됨. 기준 브랜치에 커밋이 있다는 것은 배포가 아니므로 배포 상태 API나 health endpoint의 버전·커밋을 `$HM_MERGE_COMMIT`과 비교하는 명령이어야 한다. 시간 안에 관측되지 않으면 사람에게 넘긴다. 자동 배포가 없는 저장소면 묻지 않는다.
   - **스모크 명령**(`smoke_cmd`): 실패하면 한 번 더 보고 그래도 실패면 사람에게. 배포 확인 없이 두면 배포 전 코드를 볼 수 있다고 알린다.
   - **쓸 수 있는 병합 후 검증**(`verify`, 선택): 개인 단계 `deploy`가 쓸 단계(`deploy`·`smoke`·`monitor`)를 좁히고 싶을 때만 적는다. 비우면 명령이 있는 `deploy`·`smoke`를 쓴다. `monitor`(모니터링 재발 확인)는 `monitor` 설정(`/autofix setup` — 개인 로컬 `~/.ai-harness/autofix/monitors/<project_id>.json` 또는 manifest)과 manifest `project_id`가 있을 때만 보이며, 러너는 이 실행이 고친 운영 에러(`start --monitor-error <파일>`)를 병합된 PR과 함께 `/autofix` 추적에 올리는 데까지 하고 해결·재발 판정은 `/autofix`의 정기 검증이 한다. 병합 커밋의 원격 CI(`target_ci`)는 개인 단계 `merge`·`deploy`에서 항상 본다 — 기다릴지는 개인 설정 `HM_TARGET_CI`(`wait` 기본·`notify`, 저장소별 `HM_TARGET_CI_REPOS`)가 정하고, `notify`면 한 번만 읽고 진행 중이면 분리 감시가 실패를 알린다(저장소 사실이 아니므로 manifest에 쓰지 않는다).
   - 명령은 실측으로 제안하되 사람이 확정한다. 운영 자격증명이 필요한 명령은 저장소에 비밀을 쓰지 않고 환경변수를 읽게 한다.
   - 무인 실행(자동 harvest·sync·`HM_INTERNAL_SESSION=1`)은 개인 단계와 무관하게 병합하지 않는다(무인 PR은 별도 opt-in인 사용자 설정 `HM_SYNC_AUTO_MERGE`·`HM_HARVEST_AUTO_MERGE`를 켠 경우에 `auto-merge.sh`만 병합한다). 무인 `/autofix`가 `start --guard <파일>`로 시작한 러너 실행은 무인 실행이 아니다 — 개인 단계대로 병합하고, 노드 세션만 guard의 허용 목록(`allow`·`disallow`·`settings`)과 `unset_env`를 뺀 환경·`HM_INTERNAL_SESSION=1`로 띄운다. guard는 claude 런타임만 받고 실행 state(`policy.guard`)에 남아 `resume`·`approve`·`revise`도 같은 제한을 쓴다(끄는 옵션 없음). 병합 후 검증이 실패해도 되돌리지 않고 되돌리는 방법을 안내해 사람에게 넘긴다.
4. **도구 통합**: `Codex` / `Claude` / `둘 다` / `통합 파일 없음`. standard의 Codex Skill은 `Codex` 또는 `둘 다`일 때만 `.agents/skills/`에 생성한다. Claude용 `.claude/`와 `CLAUDE.md`는 `Claude` 또는 `둘 다`일 때만 생성한다.
5. **편집 가드**: 켜기 / 끄기. 가드는 규모와 독립적인 선택 옵션이며, 소스 수정 전에 관련 하네스 문서를 읽었는지 확인한다. transcript를 읽을 수 없으면 fail-open한다.
6. **프론트 판단 Skill** (§1에서 프론트엔드 스택을 감지했을 때만 묻는다): `생성` / `생성 안 함`. 생성하면 `frontend-fundamentals`·`declarative-code`·`frontend-testing`·`no-unnecessary-effects`를 프로젝트 로컬 Skill로 만든다(모두 읽기 전용 판단 지침). **FSD Skill(`feature-sliced-design`)은 별도 하위 선택**이며 §1에서 FSD를 감지했거나 사용자가 FSD를 쓴다고 답할 때만 추가한다 — FSD를 안 쓰는 프로젝트에 방법론 전체를 심으면 오도한다. **프론트 팀 구성**(`frontend-team`)도 하위 선택이다: 구현·리뷰를 범용 developer·reviewer·test-engineer 대신 `fe-architect`·`fe-implementer`(+ 디자인 규칙 문서와 기준 화면이 있으면 `fe-designer`)가 맡고 `frontend-team` 라우터 스킬이 담당을 가른다. 설명에 §1 실측(앱·UI 패키지 구성, 디자인 규칙 문서·기준 화면(스토리북 등) 유무)을 담는다. 프론트엔드가 아니면 이 항목 자체를 건너뛴다.
6-1. **UI 검토 계약** (§1에서 UI를 감지했을 때만 묻는다): `생성` / `생성 안 함`. 생성하면 `ui-review` Skill(실제 렌더링·조작 검토 계약과 체크리스트)과 단독 그래프 `ui-review-graph.json`을 만들고, manifest `stacks`에 `ui`를 기록한다. 화면이 바뀌는 기능·버그·리뷰는 그래프의 `ui_review` 노드에서 이 계약을 따른다 — 프로젝트에 계약이 없어도 노드는 동작하지만 프로젝트 고유 사실(앱 실행·기준 화면·지원 테마)을 모른다. 프로젝트의 디자인 문서와 규칙이 항상 계약보다 우선하고, 외부 디자인 Skill은 설치돼 있으면 선택 보조로만 쓴다. **디자인 채점**(`design-audit`, stack `design-system`)은 하위 선택이며 §1에서 디자인 규칙 문서와 기준 화면을 둘 다 찾았을 때만 묻는다 — 프론트 팀 구성 없이도(서버 렌더링 저장소 포함) 고를 수 있다. 조건은 아래 프론트 팀 역할 세트 절의 `design-system` 조건과 같다.
6-2. **네이티브 UI 검토** (§1에서 네이티브 앱을 감지했을 때만 묻는다): `생성` / `생성 안 함`. 생성하면 `native-ui` Skill(UI 검토 계약 사본·웹 공통 체크리스트 사본·네이티브 체크리스트·플랫폼 참조·시안 처리 규칙)을 만들고 manifest `stacks`에 `native`를 기록한다. 그래프의 `ui_review` 노드는 이 Skill이 있으면 네이티브 화면을 브라우저 대신 시뮬레이터·에뮬레이터로 렌더링·조작한다. 대상 플랫폼·실행 명령·기기와 화면별 렌더 대상(`simulator:<기기>`·`emulator:<기기>`)은 `.ai-harness/docs/ui.md`에 실측으로 적는다(웹 UI 검토 계약과 같은 문서 — 둘 다면 절을 나눈다).
7. **역할 매핑** (§1-1에서 기존 에이전트를 찾았을 때만 묻는다): 슬롯별로 §1-1 초안을 보이고 `기존 <name>(또는 라우터)에 맡김` / `하네스 페르소나 생성`을 받는다. 매핑한 슬롯은 생성하지 않는다.
8. **승인 게이트** (standard일 때): 사용자 개인 설정 `HM_APPROVAL`·`HM_APPROVAL_REPOS`로 결정한다(기본 `human`, 저장소별 우선). init은 승인 모드를 묻거나 manifest에 쓰지 않는다. 기존 manifest `approval`은 보존하고 개인 설정으로 옮기도록 안내한다. `HM_APPROVAL=auto` — Brief를 산출물(러너 실행 디렉터리·PR 본문)로 남기고 승인 노드를 통과한다. 위임 세션·상위 오케스트레이터가 사람 없이 PR까지 가는 운영용이다. auto에서는 Brief가 열린 질문 대신 추천안을 골라 근거와 함께 `결정 사항`으로 남기고(러너 실행 디렉터리 `brief.md`·PR 본문 — 사람은 병합 전에 뒤집을 수 있다), 사람만 정할 수 있는 것(범위를 바꾸는 제품 판단, 데이터 삭제·마이그레이션·인덱스 조작·배포 같은 되돌리기 어려운 선택, 외부 시스템 쓰기)이 있을 때만 승인에서 멈춘다. 그래프가 `user_decision`으로 보내는 수리 한도 초과·제품 판단, 병합·force push 같은 비가역 작업도 사람에게 간다. `PR 필수`와 함께 고르면 "이슈를 맡기면 PR까지, 병합만 사람" 흐름이 된다.
9. **이슈 상태 전환** (standard일 때): `시작 시 진행 중`(manifest `issue_policy:"in-progress-on-start"` — 이슈 키·URL로 `implement-feature`·`fix-bug`를 시작하면 브랜치·worktree 준비와 탐색 전에 그 이슈를 진행 중으로 옮긴다. 상태 이름이 아니라 대상 상태 분류가 진행 중인 전환을 고르고, 이미 진행 중이면 그대로, 완료·종료면 다시 열지 않고 사람에게 묻는다) / `건드리지 않음`(필드 없음, 기본). §1에서 이슈 트래커를 쓰는 흔적(브랜치·커밋의 이슈 키, `/jira` 같은 이슈 도구)이 보일 때 설명에 반영한다.
10. **팀 규칙 원본** (모든 규모): 조직이 Jira·Confluence 등 도구 규칙(이슈 타입 계층·쓰지 않는 상태·필수 필드 등)을 한 곳(git 저장소나 공유 폴더의 `skills/<name>.md`)에 두고 있는지 묻는다. `있음`이면 위치(git URL 또는 경로 — 상대 경로는 저장소 루트 기준)와 선택적 ref(브랜치·태그·커밋)를 받아 manifest `team_rules`에 넣는다. `없음`(기본)이면 필드를 넣지 않는다. 표식은 원본을 가리키는 한 줄뿐이고 규칙 내용은 저장소에 복사하지 않는다 — 팀원이 clone하면 `/ai-harness:setup team`이 이 표식으로 원본을 찾아 차이를 보여 주고 확인받아 각자의 사용자 규칙 파일로 가져온다. 자격 증명이 든 URL(`https://user:token@…`)은 받지 않는다.

답에 따라 생성물 조정: 워크플로 본문의 TDD 절차 유무, test-engineer 페르소나 유무, 선택한 도구의 어댑터와 agent별 모델 설정, guard hook 유무, AGENTS.md의 Git 룰 문구(`pr-only`면 "에이전트는 커밋·일반 push·PR 생성까지, 병합·force push는 사람", `direct`면 "커밋·일반 push까지, force push 금지". `pr-only`의 "병합은 사람"은 "병합은 사람, 또는 사용자가 개인 자동화 단계를 고른 경우 러너의 `merge` 노드"로 쓴다. 저장소 설정으로 병합한다는 문구("`merge_policy` 조건으로 병합" 등)는 쓰지 않는다), **프론트 판단 Skill 생성 여부(및 FSD 포함 여부)**. 승인 게이트는 사용자 개인 설정에 두고, git 통제 수준(3번)·병합에 쓸 저장소 사실(3-1)·이슈 상태 전환(9번)은 manifest `git_policy`·`merge_policy`·`issue_policy`에 기록한다 — 어댑터·러너가 런타임에 manifest를 읽으므로 어댑터 본문을 정책별로 바꿔 렌더하지 않는다(정책을 바꿔도 관리 생성물 해시가 그대로다). manifest `stacks` 값은 `frontend`·`fsd`·`ui`·`native`·`frontend-team`·`design-system` 중에서 쓴다. 프론트 Skill을 생성하면 manifest의 `stacks`에 `frontend`를(FSD까지면 `fsd`도), UI 검토 계약을 생성하면 `ui`를 기록해 이후 동기화가 이 stack 게이트로 대상을 거른다. 프론트 팀 구성을 고르면 `frontend-team`을(항상 `frontend`와 함께 — 역할 페르소나가 프론트 판단 Skill을 쓴다), 디자이너 역할까지 생성하면 `design-system`도 기록하고(6-1에서 디자인 채점을 고르면 프론트 팀 구성과 무관하게 `design-system`을 기록한다), `roles`에 developer·reviewer·test-engineer를 `source:"stack"`으로 넘긴다(§4 프론트 팀 역할 세트). 모델은 사용자 인터뷰로 묻지 않고 아래 역할 기본값을 사용한다. 7번에서 기존 에이전트에 넘긴 슬롯은 아래 구조에서 그 integration의 페르소나 파일을 빼고, 기존 에이전트의 모델은 바꾸지 않는다.

## 3. 생성 구조 (인터뷰 답 기준으로 가감)

```
AGENTS.md                    # 진입점 (아래 구성)
.ai-harness/
  harness.json               # 수준·안정적 project_id 매니페스트 (아래 참조) — 수준 변경 모드·/harvest가 읽음
  docs/
    code-conventions.md      # 실측된 네이밍·구조·스타일 규칙
    architecture.md          # 모듈 구조, 기술 스택, 빌드/배포 (실측)
    testing.md               # 테스트 실행법, 프레임워크, 작성 규칙 (테스트 정책 '없음'이면 생략)
    domain.md                # 도메인 인덱스 (초기엔 표 틀만 — 도메인 문서는 필요해질 때 domain/{name}.md로 추가)
    ux-writing.md            # 초기화는 만들지 않는다 — /ux-writing-builder가 만들고 사람이 소유한다. 있으면 AGENTS.md Docs 표에 'UI 문구 추가·변경 시 Read' 행을 넣는다
    frontend.md              # 프론트 판단 Skill을 생성할 때만. 디자인 시스템·테마 토큰명, 선언 사다리, FSD 여부 등 프로젝트 고유 사실 (실측). 프론트 Skill이 런타임에 읽는 프로젝트 컨텍스트. 프론트 팀 구성이면 `## 팀 역할` 절, design-system이면 `## 디자인 점검` 절 포함
    ui.md                    # UI 검토 계약을 생성할 때만. 앱 실행(검토용 운영 빌드 build·start 명령이 있으면 그것과 필요한 환경변수 — 검토가 dev 서버보다 우선한다)·접속·로그인·시드 방법(운영 시크릿 없는 로컬·테스트 설정), 앱이 쓰는 위치(DB·업로드·로그)를 저장소 밖으로 돌리는 방법, 화면별 렌더 대상(`chromium`·`webkit`·`firefox`·`simulator:<기기>`·`emulator:<기기>` 중 하나 — 사용자가 그 화면을 실제로 보는 엔진을 실측해 적는다: 일반 웹은 `chromium`, macOS WKWebView 창 앱은 `webkit`, Electron은 `chromium`, Tauri는 macOS에서 `webkit`. 비워 두면 chromium으로 검증한다. 엔진이 없으면 설치는 사용자 승인 뒤에만 하고 다른 엔진으로 대신하지 않는다), 지원 뷰포트·테마, 디자인 문서·의미 토큰·공통 컴포넌트·기준 화면 위치, 대표 시나리오 (실측). ui_review 노드가 런타임에 읽는다. `frontend.md`가 없는데 design-system이면 `## 디자인 점검` 절도 여기에 둔다
  workflows/                 # standard
    implement-feature.md     # 기능 개발 절차 (작은 검증 단위·완료 증거 원칙을 프로젝트 정책에 맞춰 구체화)
    feature-delivery-graph.json # implement-feature의 프로젝트 로컬 노드·전이 계약
    fix-bug.md               # 버그 수정 절차 (재현·원인·회귀 검증 기준)
    bug-fix-graph.json       # fix-bug의 프로젝트 로컬 노드·전이 계약
    investigate.md           # 원인 조사 절차 (기준 브랜치, 도메인 문서 위치, 안전한 재현 환경, 읽어도 되는 로그·데이터, 보고 위치)
    investigate-graph.json   # investigate의 프로젝트 로컬 노드·전이 계약 (쓰기 노드 없음)
    release.md               # 릴리스 절차의 프로젝트 사실 (버전 규칙, checks/final_checks, PR·마일스톤, 병합 방식의 이유, 태그·확인·기록)
    release-graph.json       # release의 프로젝트 로컬 노드·전이 계약 (plan → 승인 → 릴리스 브랜치·PR → 단계별 병합·태그·기록·sync 판정)
    design-polish.md         # 기존 화면 품질 개선 절차 (대상 화면·격리 실행, 형제 화면, 토큰·공용 부품 수정 규칙, 기계 검사)
    design-polish-graph.json # design-polish의 프로젝트 로컬 노드·전이 계약 (측정 → 진단 → 선택 승인 → 수정·검사·재측정·검토)
    review.md                # 변경 검토·finding 종료 절차
    review-graph.json        # review의 프로젝트 로컬 노드·전이 계약
    ui-review-graph.json     # stack:ui일 때만. 단독 UI 검토의 노드·전이 계약
    understand-change.md     # 플러그인 `/understand-change`가 읽는 프로젝트별 설명 정책 (선택, 사람 소유)
  agents/                    # standard
    explorer.md              # 탐색 전담 (read-only)
    developer.md             # 구현 전담 (write scope: 소스+빌드 설정)
    test-engineer.md         # 테스트 전담 (write scope: 테스트 디렉토리만. 테스트 정책 '없음'이면 생략)
    reviewer.md              # 리뷰 전담 (read-only)
    docs-updater.md          # docs 영향 분석·갱신 전담 (Mode A read-only / Mode B write scope: .ai-harness/docs/)
  hooks/
    direct-edit-guard.sh     # 편집 가드를 켰을 때만
.agents/
  skills/                    # Codex 또는 둘 다를 선택한 standard
    implement-feature/
      SKILL.md                # .ai-harness 워크플로·그래프를 읽는 프로젝트 로컬 진입점
    fix-bug/
      SKILL.md                # .ai-harness 워크플로·그래프를 읽는 프로젝트 로컬 진입점
    investigate/
      SKILL.md                # .ai-harness 워크플로·그래프를 읽는 프로젝트 로컬 진입점
    release/
      SKILL.md                # .ai-harness 워크플로·그래프를 읽는 프로젝트 로컬 진입점
    design-polish/
      SKILL.md                # .ai-harness 워크플로·그래프를 읽는 프로젝트 로컬 진입점
    review/
      SKILL.md                # .ai-harness 워크플로·그래프를 읽는 프로젝트 로컬 진입점
    frontend-fundamentals/   # stack:frontend일 때만. 아래 4종은 templates/에서 복사한 자립 지침
      SKILL.md
      references/            # 통째로 함께 복사
    declarative-code/
      SKILL.md
    frontend-testing/
      SKILL.md
    no-unnecessary-effects/
      SKILL.md
    feature-sliced-design/   # stack:fsd일 때만 (FSD opt-in)
      SKILL.md
      references/
    ui-review/               # stack:ui일 때만. 실제 렌더링·조작 검토 계약
      SKILL.md
      references/checklist.md
      references/design-handoff.md   # 시안 처리 규칙 (landing-page와 같은 내용)
      references/design-skills.md    # 디자인 스킬 지도 (외부 디자인 스킬의 주도·영역, landing-page와 같은 내용)
    native-ui/               # stack:native일 때만. 네이티브 앱 렌더링·조작 검토
      SKILL.md
      references/            # checklist.md·platforms.md + ui-review 계약·시안 처리 규칙 사본
    frontend-team/           # stack:frontend-team일 때만. 프론트 역할 라우터
      SKILL.md
      references/design-handoff.md   # 세 역할이 따르는 시안 처리 규칙
      references/design-skills.md    # 디자인 스킬 지도
    design-audit/            # stack:design-system일 때만. 디자인 규칙 채점
      SKILL.md
      references/design-skills.md    # 디자인 스킬 지도 (외부 스킬 결과는 점수 밖)
.codex/
  agents/                    # Codex 또는 둘 다를 선택한 standard
    explorer.toml             # model·model_reasoning_effort가 지정된 read-only agent
    test-engineer.toml
    developer.toml
    reviewer.toml
    docs-updater.toml
CLAUDE.md                    # Claude 또는 둘 다를 선택했을 때만; 내용: "@AGENTS.md"
.claude/
  agents/                    # explorer/developer/test-engineer/reviewer/docs-updater 위임본. 각 파일 frontmatter에 §4 표의 `model` 필수
                             # stack:frontend-team이면 developer·reviewer·test-engineer 대신 fe-architect·fe-implementer(+design-system까지면 fe-designer) — templates/frontend-team/personas 사본
  commands/                  # Claude 슬래시 커맨드 진입점
  skills/                    # Claude 또는 둘 다 + stack:frontend·ui일 때만. .agents/skills와 동일 프론트 판단·UI 검토 Skill 사본 (+frontend-team·design-audit은 해당 stack일 때)
  settings.json              # 감지된 빌드/테스트 명령 allowlist (+ guard 시 PreToolUse hook)
```

## 4. 작성 원칙

- **AGENTS.md 구성**: Preflight(작업 시작 절차) / Hard constraints / Direct edit guard 룰(선택 시) / 워크플로·페르소나 표 / docs 목록 / Quick Commands(감지된 명령 — 병렬 옵션은 아래 `HM_TEST_JOBS` 규칙대로) / Git 컨벤션(실측 + 인터뷰 답)
- **Hard constraints는 틀만 만들고 비워둔다** — "실측으로 검증된 룰만 추가. 추측 금지" 주석 한 줄. 이 섹션은 `/harvest`가 시간을 들여 채우는 영역
- docs는 실측 내용만. 확인 못 한 건 쓰지 말고 "코드를 source of truth로 확인" 문구로 대체
- **예외 — 대량 조회 메모리 규칙**(측정으로 검증된 기본 규칙, #499): §1에서 데이터 접근 계층(ORM·쿼리 빌더·SQL 매퍼·repository/DAO)을 감지한 프로젝트면 실측 규칙이 없어도 아래를 쓴다. 판정만 하는 다건 조회가 대형 본문 컬럼까지 읽거나 상한이 없어 운영 OOM이 나는 결함은 규칙 없는 리뷰가 자주 놓치고, 이 문구를 넣은 리뷰는 대부분 잡았다(백엔드 저장소 2곳 측정: 검출 40% → 96%, 정상 코드 오탐 0/30 → 1/30. 놓친 원인 — diff 밖 조회 정의, 딸려 오는 엔티티 컬럼 미확인, 쓰기 경로 상한 오탐 — 을 아래 문구로 막은 소규모 재측정에서 실제 사고 케이스 5/5, 오탐 0/3). 문구의 예시(엔티티·컬럼 타입·ORM 이름)만 프로젝트 스택에 맞게 바꾸고 규칙 자체를 실측으로 약하게 고치지 않는다. 데이터 접근이 없는 프로젝트(프론트·CLI 등)에는 쓰지 않는다.
  - `code-conventions.md`에 `### 대량 조회 메모리` 절:
    ```markdown
    ### 대량 조회 메모리

    배치·스윕·스케줄 잡·내부 일괄 API처럼 한 실행·요청이 다건을 읽는 경로에 적용한다. 메모리는 "건수 상한 × 행 크기"로 커진다.

    - 판정·집계만 하는 다건 조회는 엔티티·행을 통째로 읽지 않는다. 필요한 컬럼만 프로젝트의 projection 조회(DTO/record constructor expression·QueryDSL `Projections`·SELECT 컬럼 목록 등)로 읽는다.
    - LONGTEXT/MEDIUMTEXT/TEXT/LOB(`@Lob`·BLOB·CLOB)·큰 JSON 같은 대형 컬럼이 있는 엔티티를 목록으로 읽어야 하면, 그 컬럼이 필요한 근거를 조회 메서드 주석에 남긴다.
    - 일괄 조회는 항상 상한(limit·청크·keyset)을 둔다. 조건 없는 무제한 전체 조회 금지.
    - 컬렉션 fetch join + 페이징 금지 — ORM이 전체를 메모리에 올린 뒤 자를 수 있다(예: JPA/Hibernate).
    - 다른 서버가 호출하는 일괄 API는 수신측 상한과 호출측 건수 상한을 함께 맞춘다. 판정·집계용 읽기 경로의 상한값은 수신측 행 크기 기준으로 정한다(쓰기·작은 projection 조회는 이 조항 대상 아님).
    - 기존 조회라도 이번 변경이 호출 경로·호출 조건·건수를 바꾸면 대상이다 — 조회 정의가 diff 밖이어도 호출부가 diff 안이면 제외하지 않는다.
    - fetch join·연관 로딩으로 딸려 오는 엔티티·테이블의 컬럼 정의까지 열어 행 크기를 확인한다(다른 모듈 포함).
    ```
  - reviewer 페르소나 체크 항목(blocking): "배치·스윕·일괄 API 경로의 다건 조회 — '건수 상한 × 행 크기'를 추정해 근거로 적는다. 판정·집계용인데 대형 컬럼이 딸려 오거나, 상한 없는 전체 조회, 컬렉션 fetch join + 페이징이면 blocking(`code-conventions.md` '대량 조회 메모리'). 기존 조회라도 이번 변경이 호출 경로·호출 조건·건수를 바꾸면 대상이다 — 조회 정의가 diff 밖이어도 호출부가 diff 안이면 제외하지 않는다. fetch join·연관 로딩으로 딸려 오는 엔티티·테이블의 컬럼 정의까지 열어 확인한다(다른 모듈 포함). 수신측 상한 조항은 판정·집계용 읽기 경로에만 적용한다 — 쓰기 경로와 필요한 컬럼만 읽는 작은 projection 조회의 상한은 지적하지 않는다."
  - 생성 뒤 보고에 이 절이 실측이 아니라 기본 규칙이라는 점을 적는다. 기존 프로젝트는 `--sync`가 사람 소유 docs·페르소나를 바꾸지 않으므로, 이 절과 체크 항목을 diff로 보여 승인받은 뒤에만 넣는다(러너 리뷰 노드의 같은 점검은 `workflow-driver.sh` 갱신으로 sync가 넣는다).
- 페르소나 write scope는 좁게 (test-engineer는 테스트 디렉토리만 등). 경로는 **실측 모듈 구조**로 쓴다 — 멀티모듈이면 루트 `src/**`가 아니라 `<module>/src/main/**`·`<module>/src/test/**`처럼. 생성 뒤 각 패턴이 저장소 파일에 하나 이상 매칭되는지 확인한다. 매칭이 없는 범위는 역할을 아무 일도 못 하게 만들거나, 우회 편집을 낳는다
- settings.json allowlist는 read-only·빌드·테스트 명령만. deny에 force push
- direct-edit-guard.sh는 소스 경로 수정 전 code-conventions.md(테스트면 testing.md 추가)를 **실제로 읽었는지** transcript에서 판정한다 — 미Read 시 exit 2 + 안내. transcript 접근 불가 시 fail-open(exit 0). 판정은 jq로 transcript 줄을 파싱하고, 짝 결과가 성공인 호출만 읽음으로 인정한다: (1) assistant `tool_use` 중 `name == "Read"`이고 같은 `tool_use_id`의 `tool_result`가 `is_error != true`인 호출의 `input.file_path`, (2) 읽기 형태 셸 명령(`cat`·`head`·`tail`·`nl`·`less`·`more`·`bat`·`grep`·`rg`·`sed -n`)이 그 문서를 대상으로 하고(`grep`·`rg`의 검색어 자리는 대상이 아니다. 상대 경로는 그 줄의 `cwd`·`workdir` 기준) 문서로의 쓰기가 아니며(리다이렉트·`tee`·`sponge`·`sed -i`·명령 연결·명령 치환이 있으면 제외 — `git add` 등 다른 명령은 읽기 형태가 아니다) 짝 결과가 성공인 호출(Claude는 `Bash`, Codex는 `exec_command`·`shell`의 `function_call_output`이 0이 아닌 종료 코드를 보이지 않을 때). Edit·Write·MultiEdit·`apply_patch`, 실패하거나 결과가 없는 읽기는 읽음이 아니다 — transcript를 `"file_path":"…/code-conventions.md"` 같은 문자열로 grep하지 않는다(쓰기 도구 호출·사용자 메시지 속 경로에도 맞아 문서를 쓰기만 한 세션이 통과한다). 서브에이전트(hook 입력에 `agent_id`)는 부모 transcript와 자기 transcript(`<세션>/subagents/agent-<id>.jsonl`)를 함께 본다. root·대상·읽음 경로는 NFC로 맞춰 비교한다(macOS는 폴더 이름을 NFD로 보존한다. python3가 없으면 perl `Unicode::Normalize`, 둘 다 없으면 그대로). 생성은 플러그인의 `skills/harness-init/references/direct-edit-guard.sh`를 바탕으로 `SOURCE_RE`·`TEST_RE`만 실측 소스·테스트 경로로 바꾼다
- guard의 기준 경로는 `${CLAUDE_PROJECT_DIR}`가 아니라 hook 입력의 `cwd`에서 구한 git root(`git -C "$cwd" rev-parse --show-toplevel`)다. settings.json의 hook 명령도 `"$(git rev-parse --show-toplevel)/.ai-harness/hooks/direct-edit-guard.sh"`로 쓴다. 상위 폴더에서 시작해 `/cd <저장소>`로 들어온 세션은 저장소 settings·hook을 로드하지만 `CLAUDE_PROJECT_DIR`은 시작 디렉토리를 가리켜, 변수 기준 경로는 스크립트를 찾지 못하거나 다른 저장소의 docs를 기준으로 판정한다
- **차단 메시지 첫 줄은 반드시 `[Direct edit guard] ` 접두어로 시작한다** (대괄호 포함). `scripts/extract-claude.jq`·`scripts/extract-codex.sh`가 이 접두어로만 `guard_block` 신호를 집계하기 때문이다. 접두어가 없으면 실제 차단이 계측에서 조용히 사라져 `/metrics`·`/harvest`가 "차단 0건"으로 오판한다. 반대로 AGENTS.md 본문의 `Direct edit guard` 섹션 제목처럼 대괄호 없는 문구는 Read 출력에 섞여도 집계되지 않아야 하므로, 안내 본문에 대괄호 형태를 중복해 쓰지 않는다. 집계는 Claude에서는 `is_error` tool_result, Codex에서는 출력 **줄 시작**의 접두어만 세므로, 훅은 stderr + exit 2로 차단하고 접두어를 첫 줄 첫 글자에 둔다. Claude Code는 훅 stderr를 `PreToolUse:<툴> hook error: [<훅 경로>]: ` 로 감싸 tool_result에 넣으므로, 추출기는 줄 시작의 그 래퍼까지만 허용한다 — 훅이 접두어 앞에 자기 문구를 더 붙이면 집계에서 빠진다.
- `/implement-feature`는 플러그인 전역 Skill이 아니라 `standard` 초기화에서 생성하는 **프로젝트 로컬 기능 개발 진입점**이다. `templates/implement-feature/`를 기반으로 Codex는 `.agents/skills/implement-feature/SKILL.md`, Claude는 `.claude/commands/implement-feature.md`를 생성한다. 템플릿의 그래프는 `.ai-harness/workflows/feature-delivery-graph.json`에도 복사하고, 두 진입점은 이 프로젝트 로컬 파일과 `.ai-harness/workflows/implement-feature.md`, 필요한 docs를 먼저 읽어 프로젝트별 정책을 우선하도록 한다. `.ai-harness/`는 프로젝트 특화 규칙의 단일 출처다.
- `templates/implement-feature/references/feature-delivery-graph.json`은 생성 원본이며, 프로젝트에 복사된 `.ai-harness/workflows/feature-delivery-graph.json`이 Codex·Claude 공통 노드/전이 계약의 단일 출처다. Codex는 생성된 프로젝트 Skill과 `.codex/agents/` 위임으로 이를 해석한다. 같은 디렉터리의 `workflow-driver.sh`(관리 생성물, 통합 무관)는 feature·bug-fix·review·design-polish·investigate 그래프를 모델 밖에서 실행하는 **단일 러너**다(`--workflow feature|bug-fix|review|polish|investigate`). Codex·Claude 모두 같은 러너로 실행해 같은 게이트를 적용하며, 별도의 Claude Dynamic Workflow 사본은 만들지 않는다(예전 `.claude/workflows/*.js`는 카탈로그 `retired`로 정리 대상이다). `implement-feature-driver.sh`는 예전 경로를 위한 호환 진입점으로 `--workflow feature`로 넘긴다. 진입점은 러너가 있으면 `start` → (사용자 피드백 시 `revise`) → 사용자가 대화에 직접 `승인` 입력 → `resume` 순으로 쓴다. feature·bug-fix Brief는 요청·인용 이슈의 완료 조건을 항목마다 `acceptance_map`(acceptance case·검증 명령 대응, 또는 범위 밖 사유)으로 내고, `HM_APPROVAL=auto`에서 대응표가 비었거나 대응·사유가 없는 조건이 있으면 러너가 Brief를 다시 쓰게 하며 `limits.max_brief_rewrites`(기본 2)를 넘으면 `brief_coverage_incomplete` 엣지로 사람에게 넘긴다. review는 원 요청의 완료 조건과도 대조해 빠진 조건을 blocking으로 낸다. feature는 deliver 중에도 `revise`를 받는다(`deliver → brief` `brief_revised` 엣지) — 러너가 deliver를 실행 중이면 멈추지 않고 그 세션이 끝난 뒤 Brief로 돌아가며, 변경은 남기고 새 Brief는 다시 승인을 받는다. bug-fix는 triage·reproduce(명령 실행 가능, 작업 트리 불변)·brief 뒤 같은 승인 게이트를 거쳐 regression·fix·verify(러너가 직접 실행)로 가고, 재현도 안전한 관측 계획도 없으면 승인 전에 사람에게 넘긴다. review는 승인 노드가 없어 scope·inspect·classify를 읽기 전용으로 돌리고, blocking finding의 repair는 사용자가 대화에 직접 `승인`을 입력(또는 `HM_APPROVAL=auto`)한 뒤에만 시작하며, 수리는 커밋하지 않고 남긴다. 러너는 그래프의 `transitions`에 선언된 전이만 따르고, `write:false` 노드는 읽기 전용 세션과 작업 트리 지문 비교로, `actor:"human"` 노드는 실행 중단(체크포인트 후 exit 10)으로 다루며, 승인은 트랜스크립트의 사용자 메시지 또는 터미널 `approve`만 인정한다. 러너는 멈출 때(그리고 체크포인트 커밋·publish가 HEAD를 옮길 때) 기준점(HEAD + 작업 트리 지문)을 상태에 남기고, `resume`·`approve`·`revise`는 에이전트를 부르기 전에 이와 대조해 멈춘 뒤 생긴 커밋·미커밋 수정이 있으면 차이와 남은 검사를 보이고 exit 20으로 멈춘다. 의도한 변경은 `resume --accept-changes`로만 기준점에 넣는다. 불변식 위반(exit 40) 상태는 기준점이 되지 않고, 리뷰를 지난 노드(publish·remote_ci·merge·sync_base·post_merge_verify)와 끝난 실행(`done`·`user_decision`·polish `fix_list`)은 accept도 거부해 새 실행으로 보낸다 — `done`은 기준점이 다르면 성공을 돌려주지 않는다. 개인 `HM_APPROVAL=auto`면 Brief의 `needs_human`(범위를 바꾸는 제품 판단·되돌리기 어려운 선택·외부 시스템 쓰기)이 비었을 때 그래프의 `auto_approved_by_policy` 엣지로 통과하고(갈린 판단은 `decisions`에 추천안·근거로 남는다. 이 분류는 Brief 모델의 판단이라 보조 장치다)(프로젝트 그래프에서 이 엣지를 지우면 auto여도 사람을 기다린다), `git_policy`가 `pr-only`·`direct`면 deliver·repair 뒤 로컬 체크포인트 커밋을 남기고 `publish` 노드에서 커밋·일반 push·PR을 맡긴 뒤(`merge`도 publish는 `pr-only`와 같다) 결과를 git 상태(미커밋 없음·리뷰한 트리와 같음·upstream에 push됨·pr-only면 PR URL)로 확인한다. push했으면 `remote_ci` 노드가 그 커밋의 원격 CI가 끝날 때까지 보고(로컬의 CI 동등 검증은 대신하지 못한다), 실패면 같은 수리 루프로 돌아가 다시 push하며, 볼 수단이 없으면 done이 아니라 "원격 CI 미확인"으로 사람에게 넘긴다(exit 20). 진행 중이면 exit 30으로 멈추고 `resume`이 다시 본다. `git_policy`가 `merge`면 원격 CI 통과 뒤 `merge` 노드에서 러너가 PR 호스트(GitHub `gh`, Bitbucket Cloud REST — `ATLASSIAN_USER`·`BITBUCKET_API_TOKEN`)에서 PR 상태를 직접 읽어 `merge_policy.require`를 판정하고(모델 보고가 아니다), 모두 맞으면 리뷰·push한 head를 고정해 병합한다. 아직 안 맞는 조건(승인 대기·draft·충돌 계산 중)은 exit 30, 막힌 조건(변경 요청·PR 닫힘·head 이동·호스트를 읽지 못함)은 `user_decision`이다. 막힘이 기준 브랜치 충돌뿐이면 feature·bug-fix 그래프는 쓰기 노드 `sync_base`로 가서 러너가 최신 `origin/<base>`를 일반 merge로 들이고(충돌은 에이전트 세션이 풀되 커밋·push하지 않는다), 런의 검사를 다시 통과해야 일반 push한 뒤 `remote_ci` → `merge`를 다시 거친다. remote_ci 도중 바깥에서 들어온 base 병합 커밋 하나도 같은 경로로 받는다. 한도(`limits.max_base_syncs`, 기본 3)·풀지 못한 충돌·검사 실패, 충돌과 다른 막힘이 같이 있을 때는 `user_decision`이다. 병합 뒤 `post_merge_verify`가 `merge_policy.verify`를 확인하고, 실패하면 되돌리지 않고 되돌리는 방법과 함께 사람에게 넘긴다. 무인 실행과 `merge` 노드가 없는 옛 그래프는 병합하지 않고 PR까지로 끝낸다. 그 밖의 `git_policy`면 publish는 아무것도 하지 않고 변경을 커밋하지 않은 채 끝난다. 그래프를 바꾸면 러너 동작도 바뀐다.
- 템플릿에서 생성할 `implement-feature.md`는 프로젝트 정책에 맞춰 구체화한다: 먼저 구현 범위·비범위·검증 케이스·완료 조건 대응표(요청·이슈의 조건마다 검증 케이스·명령 또는 범위 밖 사유)·예상 변경 영역·검증 명령을 `Implementation Brief`로 사용자에게 보이고 **명시 승인을 받을 때까지 파일을 수정하지 않는** 계획 게이트를 둔다(개인 `HM_APPROVAL=auto`면 판단이 갈리는 점을 추천안과 근거로 `결정 사항`에 남겨 Brief와 PR 본문에 싣고, 사람만 정할 수 있는 것이 없을 때 통과 — 게이트의 모드는 본문이 아니라 사용자 개인 설정 `HM_APPROVAL_REPOS`(저장소별) > `HM_APPROVAL` > 기본 `human`이 정하므로 본문은 이 순서만 적고 모드 값을 박지 않는다. manifest `approval`을 근거로 쓰지 않는다). 현재 대화에 같은 범위의 승인된 Brief가 있으면 재승인은 요구하지 않는다. 승인 뒤 요구사항을 관찰 가능한 검증 케이스와 1~3개 케이스의 delivery slice로 나눈다. 테스트 정책이 TDD일 때만 Red 실패 확인 → 최소 Green → 테스트를 바꾸지 않는 Refactor를 요구하고, 그 외 정책은 프로젝트가 정한 테스트 순서·필수 여부와 가능한 빌드/lint/type 검증을 따른다. 완료 전에는 blocking finding이 0개가 될 때까지 **리뷰 → 원인별 수정 → targeted/전체 검증 → 재리뷰**를 반복하며, 검증 명령은 **라운드마다 돌 빠른 검사**(바뀐 영역 테스트·린트)와 **리뷰가 깨끗해진 뒤 한 번 돌 넓은 검사**(전체 회귀·전체 빌드)로 나눠 적는다 — 러너 Brief가 이를 `checks`·`final_checks`로 옮긴다(#462). 러너가 push하고 저장소에 CI 설정이 있으면 원격 CI가 최종 관문이라 러너는 `final_checks`를 로컬에서 돌리지 않는다(#557) — 그래도 원격 CI가 없는 경우를 위해 넓은 검사를 적는다. 러너는 모든 검사에 동시 실행 수 `HM_TEST_JOBS`(사용자 `~/.ai-harness/config`의 `HM_TEST_JOBS`, 없으면 `max(1, min(ncpu/2, 4))`)를 넘긴다. 테스트 실행기가 `HM_TEST_JOBS`를 스스로 읽으면 검증 명령에 병렬 옵션(`-j` 등)을 적지 않고, 그렇지 않으면 리터럴 숫자 대신 `"${HM_TEST_JOBS:-2}"`를 넘긴다(예: `pytest -n "${HM_TEST_JOBS:-2}"`). 생성하는 AGENTS.md Quick Commands와 testing 문서의 전체 회귀 예시에도 같은 규칙을 적용하고, 사람이 러너 밖에서 칠 `-j N` 안내와 CI 고정 값은 명령 블록 밖 문장으로 따로 적는다(#544). base 대비 "건드리지 않았다" 검사(버전 파일·생성물 등)는 `git diff --quiet origin/<base>...HEAD -- <파일>`(merge-base 기준, 점 세 개)로 적는다 — base 최신 커밋과 비교하면 런 도중 base에 들어온 커밋을 브랜치 변경으로 세어 거짓 실패한다(#543). 같은 트리에서 러너가 이미 통과시킨 검사는 재사용한다. 구현 단계(deliver·fix)는 Red/Green 대상 영역 테스트만 돌리고 전체 회귀는 리뷰 뒤 러너의 `final_checks`가 한 번 돌리거나, 원격 CI가 있는 저장소면 원격 CI가 최종 관문으로 돌린다고 적는다(#513, #557). 수정이 그래프의 수리 한도(`limits.max_repair_attempts`)에 이르도록 남으면 사용자 판단으로 올린다 — 본문에 횟수를 따로 쓰지 않고 "그래프 수리 한도"로 참조한다. 역할 분리는 선택한 도구와 작업 위험이 뒷받침할 때만 사용하며, 역할 도구가 없다는 이유로 단일 세션 작업을 중단하지 않는다. 사용자에게 보이는 화면·동작이 바뀌는 기능이면 Brief에 `화면 검증 시나리오`(사용자 역할, 진입 → 핵심 행동 → 성공 확인 → 복귀, 볼 상태·뷰포트·테마)를 넣고, 리뷰에 blocking finding이 없으면 그래프 `ui_review` 노드가 `ui-review` 계약대로 실제 화면을 렌더링·조작해 검증한다. 본문에는 이 노드가 쓸 프로젝트 사실(앱 실행·로그인·기준 화면 — `.ai-harness/docs/ui.md`)만 가리키고 검토 절차를 다시 쓰지 않는다.
- 워크플로 본문의 **도구 매핑**은 아래로 고정하고, 존재하지 않는 도구를 적지 않는다(`/plan`·`/team` 같은 커맨드, 옛 이름 `Task 도구` 금지 — 그래프 json이 계약의 단일 출처이고 본문은 그것을 실행하는 방법만 적는다).
  - **Claude**: 위임은 Agent 도구의 `subagent_type`. manifest `roles`가 슬롯을 기존 에이전트·라우터에 넘겼으면 그 이름(또는 "라우터 `<path>`가 정한 담당")을 쓴다. 계획은 대화 안의 Brief로 보이고 승인받는다.
  - **Codex**: `.codex/agents/*.toml` 네이티브 서브에이전트를 우선한다. 없으면 `codex exec -C <저장소 루트> -s <read-only|workspace-write> -o <결과 파일>`로 역할 프롬프트를 넘긴다 — 기본 sandbox가 읽기 전용이므로 쓰기 단계에는 `workspace-write`를 명시하고, 결과는 파일로 받아 부모가 검증한다. 둘 다 없으면 현재 세션에서 페르소나 지침을 전환해 진행한다.
  - 반복 한도·종료 조건·PR 여부는 본문에 따로 숫자를 쓰지 않고 그래프와 git 정책을 따른다. 그래프에 없는 필수 단계(docs 갱신 등)를 본문이 추가로 강제하지 않는다.
  - PR은 그래프의 `publish` 노드다. manifest `git_policy`가 `pr-only`·`merge`면 커밋·일반 push·PR 생성(병합은 `merge` 노드의 러너 몫), `direct`면 커밋·일반 push(PR은 워크플로가 요구할 때만), 그 밖이면 건너뛴다. 본문은 이 노드가 쓸 **프로젝트 사실만** 적는다: 기준 브랜치, 작업 브랜치 이름 규칙, 커밋 메시지 규칙, PR 도구(실측 — 예: Bitbucket이면 `/bitbucket`, GitHub이면 `gh pr create --base <기준>`), 원격 CI 확인 수단(실측 — 예: GitHub Actions면 `gh pr checks <PR> --watch`, Bitbucket Pipelines면 `/bitbucket`의 pipeline 상태 조회. `publish` 뒤 `remote_ci` 노드가 쓴다), 검토자·라벨 기본값. 에이전트가 이 값을 사용자에게 묻지 않게 하는 것이 목적이다. force push는 어느 정책에서도 단계로 두지 않고, 병합은 본문 단계가 아니라 `git_policy:"merge"`일 때 그래프 `merge` 노드(러너)만 한다.
  - **targeted 테스트 명령은 태그 필터를 따른다**: 기본 테스트 태스크가 태그를 빼고(`excludeTags`) 다른 태스크가 그 태그만 돌리면(`integrationTest`), 본문·페르소나·docs의 단건 실행 안내를 테스트 유형별로 나눈다 — 단위는 `./gradlew test --tests <pattern>`, 통합은 `./gradlew integrationTest --tests <pattern>`. `test --tests` 하나로 적으면 통합 테스트를 고친 에이전트가 "No tests found"를 보거나 엉뚱한 통과로 완료를 보고한다. 전체 게이트(`build`·`check`)가 어떤 태스크를 끌어오는지도 실측(`dependsOn`·`executionData`)대로 적는다.
  - 이슈 상태 전환은 어댑터가 manifest `issue_policy`를 읽어 워크플로 시작 때 한다. 본문은 그때 쓸 **프로젝트 사실만** 적는다: 이슈 키 형식(실측 — 브랜치·커밋 규칙), 이슈 도구(예: Jira면 `/jira`). 전환 단계를 본문에 따로 두지 않는다.
- **역할 agent 보고 규율**: 생성하는 역할 agent 본문은 보고를 고정된 절로 끝낸다 — 한 것(검증 명령과 결과), **안 한 것과 이유·버린 대안**, 미검증(무엇을 몇 개 봤는지, 못 본 것은 못 봤다고), 그리고 마지막 줄 `다음 담당: <역할>: <할 일 — 파일:줄> | 없음`. 부모 세션은 `다음 담당`이 `없음`이고 검증·리뷰 게이트가 통과해야 그 slice를 닫는다. 두 역할이 서로 넘기기만 하면 두 번째 왕복에서 끊고 사용자에게 올리며(그래프의 수리 반복 한도와 별개인 넘김 루프 한도다), 위임 중 생긴 사용자 질문은 모아서 한 번에 묻는다. §1-1에서 기존 라우터에 매핑한 프로젝트는 라우터가 정한 넘김 형식을 우선한다.
- **역할 범위 위반을 발견하면 변경을 폐기하지 않는다** — 작업을 멈추고, diff를 보존하고, 어느 파일이 어느 역할 범위인지 확인한 뒤 올바른 역할에 재위임한다. 확인 없는 폐기는 사용자 작업과 다른 역할의 산출물을 함께 지운다.
- `/fix-bug`도 플러그인 전역 Skill이 아니라 `standard` 초기화에서 생성하는 **프로젝트 로컬 버그 수정 진입점**이다. `templates/fix-bug/`를 기반으로 Codex는 `.agents/skills/fix-bug/SKILL.md`, Claude는 `.claude/commands/fix-bug.md`를 생성한다. 템플릿의 그래프는 `.ai-harness/workflows/bug-fix-graph.json`에도 복사한다. 승인 전에는 관찰·재현·원인 가설만 허용하고, 재현 불가이며 안전한 관측 계획도 없으면 수정하지 않고 사용자에게 필요한 환경·로그·기대 동작을 요청한다.
- 템플릿에서 생성할 `fix-bug.md`는 관찰된/기대 동작, 영향, 재현 증거, 원인 가설과 반증 가능성, 회귀 검증, 최소 변경 범위를 담은 `Bug Fix Brief`를 먼저 제시하고 **명시 승인을 받을 때까지 파일을 수정하지 않는** 게이트를 둔다. 승인 뒤 프로젝트 테스트 정책에 따라 회귀 테스트 또는 동등한 검증 증거를 만들고(**회귀 테스트는 test-engineer, production 수정은 developer** — developer 범위는 테스트 경로를 포함하지 않으므로 회귀 테스트를 developer에 맡기지 않는다. test-engineer를 만들지 않은 정책이면 developer 범위에 테스트 경로를 넣는다), targeted/전체 검증과 **리뷰 → 원인별 수정 → 재검토**를 수행한다. 수정이 그래프의 수리 한도(`limits.max_repair_attempts`)에 이르도록 남거나 제품·환경 판단이 필요하면 사용자에게 넘긴다. 승인 게이트의 모드는 `implement-feature.md`와 같이 개인 설정을 따르고, PR 단계는 manifest `git_policy`와 그래프 `publish` 노드를 따른다. 화면에 드러나는 버그면 `implement-feature.md`와 같이 Brief에 화면 검증 시나리오를 넣고 그래프 `ui_review` 노드를 거친다.
- `/investigate`도 `standard` 초기화에서 생성하는 **프로젝트 로컬 원인 조사 진입점**이다. `templates/investigate/`를 기반으로 Codex는 `.agents/skills/investigate/SKILL.md`, Claude는 `.claude/commands/investigate.md`를 생성하고 graph를 `.ai-harness/workflows/investigate-graph.json`에 복사한다. 코드를 바꾸지 않는다(그래프에 쓰기 노드가 없다): triage → baseline(원격 기준 브랜치 코드, 체크아웃이 뒤처졌으면 `git show origin/<base>:<path>`) → domain_docs → reproduce → report(가설·검증 결과·근거·수정 방향 제안) → 수정이 필요하면 handoff로 보고 파일을 `/fix-bug`에 넘긴다. triage·reproduce 노드 정의는 `bug-fix-graph.json`과 바이트 같다(`tests/run.sh`가 검사). 외부 시스템 쓰기(이슈 댓글 등)는 보고 옆 초안 파일로만 만든다. 템플릿에서 생성할 `investigate.md`에는 기준 브랜치, 도메인 문서 위치, 안전한 재현 환경(로컬·테스트 설정), 읽어도 되는 로그·데이터 출처, 보고 위치(저장소 밖)를 실측으로 적는다. 그래프 러너는 `start --workflow investigate`로 이 워크플로를 실행한다 — 승인 노드가 없고 커밋하지 않아 기준 브랜치·미커밋 변경 위에서도 시작하며, baseline(`git fetch`·기준 커밋·뒤처진 정도)과 handoff(bug-fix 시작 명령)는 러너가 세션 없이 정하고, report 노드의 JSON(outcome·slug·summary·report·comment)으로 러너가 보고와 댓글 초안을 `~/.ai-harness/investigations/<저장소>/`(저장소 밖, 같은 이름이면 `-2` 접미사)에 쓴다. 조사 보고는 `workflow-driver.sh start --workflow bug-fix --investigation <보고>`로 수정에 넘어가고, fix-bug는 그 보고로 triage·reproduce를 건너뛰고 brief부터 시작한다(프로젝트 그래프에 `investigation_report_provided` 전이가 있을 때. sync 전 그래프는 보고를 입력으로 두 단계를 다시 돈다).
- `/release`도 `standard` 초기화에서 항상 생성하는 **프로젝트 로컬 태그 방식 릴리스 진입점**이다. `templates/release/`를 기반으로 Codex는 `.agents/skills/release/SKILL.md`, Claude는 `.claude/commands/release.md`를 생성하고 graph를 `.ai-harness/workflows/release-graph.json`에 복사한다. 러너가 `start --workflow release [--version <x.y.z>]`로 실행한다: plan(버전 확정·제안, checks/final_checks — 러너가 semver·원격 태그 없음·최신 태그보다 큼을 확인) → approval → prepare(러너가 `origin/<source>`에서 `<branch_prefix><x>`를 따고 `prepare_cmd`·`chore: release v<x>` 커밋·checks) → publish(`base`로 PR) → remote_ci → 개인 단계 `merge`·`deploy`면 merge(merge commit만 — 호스트가 squash를 허용해도 쓰지 않고, merge commit을 막은 저장소면 `merge_blocked`) → post_merge_verify(병합 커밋 CI) → release(`notes_cmd` 노트로 태그·릴리스, 노트가 비면 만들지 않음, 같은 태그가 있으면 다시 만들지 않음) → verify(`deploy`만, `verify_cmd`) → record(`record_cmds`) → sync(`source`가 `base`로 ff 가능한지 판정하고 명령만 남김) → done. 단계 `pr`(설정 없음)은 원격 CI 뒤 멈추고 남은 수동 절차를 보고한다. publish·merge 전에 `source`가 움직였으면 revalidate가 push 전에는 rebase, push 뒤에는 merge로 따라잡고 checks를 다시 돈다(충돌은 abort 후 사람에게). 실패는 수리하지 않고 사람에게 넘기며, 러너는 force push와 `source`·`base` 직접 push를 하지 않는다. manifest에 `release_policy`가 없거나 `flow`가 `tag`가 아니면 러너가 `--sync` 안내와 함께 시작을 거부한다 — 진입점은 감지 결과와 무관하게 설치한다. 템플릿에서 생성할 `release.md`에는 버전 규칙, checks/final_checks, PR·마일스톤 규칙, 병합 방식(merge commit)의 이유, 태그·확인·기록 명령을 실측으로 적는다.
- `/design-polish`도 `standard` 초기화에서 생성하는 **프로젝트 로컬 기존 화면 품질 개선 진입점**이다. `templates/design-polish/`를 기반으로 Codex는 `.agents/skills/design-polish/SKILL.md`, Claude는 `.claude/commands/design-polish.md`를 생성하고 graph를 `.ai-harness/workflows/design-polish-graph.json`에 복사한다. 러너(`--workflow polish`)가 실행한다: measure(브라우저로 대상·공용 부품을 함께 쓰는 형제 화면을 지원 뷰포트·테마로 캡처하고, 규칙 문서와 기준 화면이 있으면 `design-audit` 채점, 프로젝트 기계 검사 명령을 찾아 러너가 직접 실행 — 작업 트리 불변) → diagnose(독립 읽기 전용 비평, 근거 달린 심각도 순 고칠 목록) → approval(주요 항목이 미리 선택되고 사람이 `revise --select`로 바꾼 뒤 `승인`. `HM_APPROVAL=auto`면 주요 항목만 고르고 근거를 결정 사항에 남긴다) → fix → verify(러너가 검사 실행) → measure → review(독립 비교). 통과는 러너가 측정 결과로 판정한다: 고른 항목이 남지 않고, audit 총점이 `limits.audit_pass_score`(90) 이상이며 어느 축도 기준선보다 낮지 않고, 회귀·새 문제가 없을 때. 실패면 fix로, `limits.max_repair_attempts`(3)를 넘으면 `user_decision`이다. 측정 뒤 바뀐 파일은 review가, 검토 뒤 바뀐 파일은 publish가 거부하고 verify(검사)·measure·review를 다시 거친다(러너의 `worktree_tree` 트리 비교 — landing 러너의 reviewed 지문과 같은 보장). TDD는 강제하지 않고 기계로 잡히는 위반에만 검사를 더한다. 규칙 문서·기준 화면이 없으면 `fix_list`(비평·고칠 목록, exit 0)로 끝내고 `/design-system-builder`·`--reconfigure`의 `design-system` stack을 안내한다. 하네스가 없는 저장소에서는 같은 이름의 플러그인 전역 Skill(`skills/design-polish/`)이 비평·고칠 목록까지만 한다. 템플릿에서 생성할 `design-polish.md`에는 대상 화면과 격리 실행 방법, 형제 화면, 토큰·공용 부품 수정 규칙, 수정마다 돌릴 기계 검사를 실측으로 적는다.
- `/review`도 `standard` 초기화에서 생성하는 프로젝트 로컬 진입점이다. `templates/review/`를 기반으로 Codex는 `.agents/skills/review/SKILL.md`, Claude는 `.claude/commands/review.md`를 생성하고 graph를 `.ai-harness/workflows/review-graph.json`에 복사한다. 초기 검토는 read-only이며, blocking finding이 있으면 대상 workflow로 수리한 뒤 필수 검증과 재검토를 거치기 전에는 완료하지 않는다. 그래프에는 feature와 같은 전달 단계(publish → remote_ci → sync_base → merge → post_merge_verify, 전이 조건 `no_blocking_findings_and_delivery`·`ui_verified_and_delivery`)가 있고, 러너는 개인 단계가 merge·deploy이고 `git_policy` pr-only이며 검토 대상이 이 저장소에 체크아웃한 작업 브랜치(기준 브랜치 아님·요청에 PR URL 없음·scope target local)일 때만 그 경로로 간다 — 그 밖에는 지금처럼 done에서 끝나고 커밋·push하지 않는다(#701). 전달 노드가 없는 옛 그래프도 유효하다(`scripts/validate-review-graph.sh`).
- 위 여섯 워크플로의 진입점 12개(카탈로그 `mode:"render"`)는 최초 생성·`--sync --apply`·무인 sync 모두 손으로 쓰지 않고 `$ROOT/scripts/place-managed-file.sh --root . --path <경로> [--path <경로>]...`로 만든다(그래프 JSON 등 `mode:"copy"` 항목도 같은 호출에 넣을 수 있다). 렌더는 `scripts/render-managed-file.sh`가 결정적으로 한다 — Codex 진입점은 템플릿 그대로, Claude 커맨드는 frontmatter `name`을 빼고 카탈로그 `argument_hint`를 넣으며 시작 Read 목록을 `@경로`로 바꾸고 끝에 `## Request`·`$ARGUMENTS`를 붙인다. 프로젝트 사실·저장소 맞춤(예: 특정 경로를 다른 스킬로 보내는 라우팅 줄)은 진입점이 아니라 `.ai-harness/workflows/<워크플로>.md`에 쓴다 — 진입점은 다음 sync가 템플릿에서 다시 만든다. 사람이 고친 진입점은 스크립트가 덮어쓰지 않고 거부하므로(승인 필요) 3번 규칙대로 처리한다. `harness-sync-state.sh record`는 스크립트 결과와 같은 진입점에만 manifest `renderer: 1` 표시를 남긴다. **표시 없이 기록된 진입점**(예전 손 렌더 — 해시가 맞아도 저장소 맞춤이 들어 있을 수 있다)은 스크립트가 `first deterministic render needs a person`으로 거부한다: 대화형에서는 현재 파일과 `render-managed-file.sh --path <경로>` 결과의 diff를 보이고, 템플릿에 없는 줄은 워크플로 본문으로 옮길지 함께 물어 승인받은 뒤 `--first-render`를 붙여 다시 호출한다.
- `/understand-change`는 위 셋과 달리 **플러그인 전역 Skill**(`skills/understand-change/`)이며 프로젝트에 진입점을 생성하지 않는다. 코드를 수정하지 않는 설명 전용 흐름이라 테스트·Git 정책 같은 프로젝트 계약을 담지 않고, 프로젝트별 조정은 런타임에 `.ai-harness/workflows/understand-change.md`를 읽어 해결한다. 따라서 관리 생성물·동기화 대상이 아니다. 초기화에서는 그 `understand-change.md`만 사람 소유 보호 파일로 만들어 프로젝트 문서·검증 명령·공유 위치와 small / standard / deep 설명 깊이 기준을 연결한다(없어도 스킬은 내장 기본값으로 동작한다). 설명은 변경 전 배경, 직관, 실행 흐름, 위험, 직접 검증을 포함하며, standard·deep에서는 이해 확인 문제를 추가한다. deep 변경에서만 상태를 조작하거나 단계별 실행을 관찰하는 micro-world의 최소 형태를 제안하며, 사용자의 별도 승인 없이는 구현하지 않는다.
- `/explain-for`도 **플러그인 전역 Skill**(`skills/explain-for/`)이며 프로젝트에 진입점이나 보호 파일을 만들지 않는다. 설명을 청자(역할·숙련도)에 맞춰 다시 쓰는 읽기 전용 흐름이라 프로젝트 계약이 필요 없고, 팀 역할 이름·공유 위치·사내 용어 같은 조정이 필요한 프로젝트만 `.ai-harness/workflows/explain-for.md`를 직접 만들어 두면 스킬이 런타임에 읽는다. 초기화는 그 파일을 생성하지 않으며, 관리 생성물·동기화 대상도 아니다. `/understand-change`가 *무엇이 왜 바뀌었나*를 답하고, `/explain-for`는 그 결과를 *누구에게 어떻게 말하나*로 바꾼다.
- `/ux-writing-builder`와 `/ux-writing-audit`도 **플러그인 전역 Skill**이다. 전자가 `.ai-harness/docs/ux-writing.md`(말투·종결 어미·원칙·용어집·컴포넌트별 규칙·예시)를 만들고, 후자가 그 문서로 문구를 채점한다(용어·금지 표현·종결 어미는 `scripts/ux-writing-lint.py`가 결정적으로). 문서는 프로젝트 소유라 관리 생성물·동기화 대상이 아니며 초기화가 빈 틀을 깔지 않는다. 생성되는 `implement-feature`·`fix-bug` 진입점은 문서가 있을 때만 읽고 diff를 감사한다. 초기화·sync 때 문서가 이미 있으면 AGENTS.md `## Docs` 표에 그 행을 넣는다.
- `/diagram`도 **플러그인 전역 Skill**(`skills/diagram/`)이며 프로젝트에 진입점이나 보호 파일을 만들지 않는다. 플러그인에 고정된 Archify 엔진(`vendor/archify/`)으로 다이어그램을 그리고, 초기화가 만든 `.ai-harness/docs/architecture.md`는 어디를 볼지 정하는 지도로만 읽는다 — 근거는 커밋된 소스다. 관리 생성물·동기화 대상이 아니다.
- `/landing-page`도 **플러그인 전역 Skill**(`skills/landing-page/`)이며 프로젝트에 진입점이나 보호 파일을 만들지 않는다. 소개·랜딩·마케팅 페이지를 브리프 → 방향 → 레이아웃·타이포 → 모션 → 브라우저 검증 순서로 만드는 판단 절차만 담고, 톤·브랜드·토큰 같은 제품 사실은 실행 시 저장소(디자인 시스템 문서·토큰·컴포넌트)에서 읽거나 사용자와 정한다 — 저장소 디자인 시스템이 있으면 항상 스킬 기본값보다 우선한다. 브랜드 출처·승인된 문구 같은 조정이 필요한 프로젝트만 `.ai-harness/workflows/landing-page.md`를 직접 만들어 두면 스킬이 런타임에 읽는다. 초기화는 그 파일을 생성하지 않으며, 관리 생성물·동기화 대상도 아니다. 업무 화면(제품 UI)은 `ui-review` 계약을 따르고 이 스킬을 쓰지 않는다. 시안 처리 규칙의 원본은 `skills/landing-page/references/design-handoff.md`다.
- `/design-system-builder`도 **플러그인 전역 Skill**(`skills/design-system-builder/`)이며 프로젝트에 진입점이나 관리 생성물을 만들지 않는다(stack 이름 `design-system`과 다른 것이다 — 그쪽은 규칙 문서를 채점하는 `design-audit`를 까는 게이트다). 기존 코드 추출·새로 설계·시안 추출로 디자인 규칙 문서·스택별 토큰 파일·3회 이상 반복된 공통 컴포넌트·기준 화면을 만들고, 그 규칙 문서의 필수 절이 `design-audit` 다섯 축의 입력 계약이다. 하네스가 없는 저장소에서도 동작하고, 하네스가 있으면 `frontend.md`·`ui.md`를 먼저 읽되 보호 파일이므로 `## 디자인 점검` 등의 변경은 diff를 보여 승인받은 뒤에만 반영한다. 초기화는 이 Skill을 부르지 않는다 — 규칙 문서와 기준 화면이 생긴 뒤 `--reconfigure`로 `design-system` stack을 켤 수 있다고 안내만 한다.
- `/design-references`도 **플러그인 전역 Skill**(`skills/design-references/`)이며 프로젝트에 파일을 만들지 않는다. 레퍼런스 검색·일괄 캡처·봇 확인 처리·검사·탭 5개 보드 서빙을 맡고, `/landing-page`의 references 단계가 같은 절차와 공용 스크립트 `scripts/design-refs.sh`(capture·retake·check·board)를 쓴다. 종류별 개수와 사이트 규칙의 원본은 `skills/design-references/references/refs-rules.json`이다.
- `/design-screen`도 **플러그인 전역 Skill**(`skills/design-screen/`)이며 프로젝트에 진입점이나 관리 생성물을 만들지 않는다. 디자인 시스템만으로 화면 시안을 그린다 — 그릴 곳은 디자인 시스템이 가진 것과 요청으로 고른다. Figma 대상은 디자인 시스템 Figma 라이브러리(`/design-system-builder`가 토큰 파일로 만든 것이든 기존 Figma 디자인 킷이든)의 인스턴스·변수만 쓰고 Figma 원격 MCP 쓰기 권한이 필요하다. 코드 대상은 프로젝트 스택으로 토큰·공통 컴포넌트와 상태별 목 데이터만 써서 화면을 만들고 브라우저로 캡처하며, 커밋·실데이터 연동·테스트는 하지 않는다(기능 전달은 `implement-feature` 등 프로젝트 워크플로). 두 대상 모두 `design-audit` 사본(`references/design-audit.md`, 템플릿과 바이트 동일)으로 독립 채점·수정 루프를 돈다. 공용 Figma MCP 규칙 `figma-mcp.md`는 `design-system-builder`·`design-screen`·생성물 `design-audit/references/`에 바이트 동일 사본으로 둔다(관리 생성물, sync가 갱신).
- **디자인 스킬 지도**(`templates/ui-review/references/design-skills.md`)는 설치된 외부 디자인 스킬(`impeccable`·`dataviz`·`design-taste-frontend` 등) 중 작업마다 하나만 주도하고 나머지는 겹치지 않는 영역만 돕게 정한 단일 출처다. `landing-page`·`design-system-builder`는 플러그인 안에, `ui-review`·`frontend-team`·`design-audit`는 생성물 `references/`에 바이트 단위로 같은 사본을 두고(관리 생성물, sync가 갱신), 프로젝트 규칙 > ai-harness 계약 > 지도 순으로 따른다. 하네스 UI 계약이 없는 저장소나 단일 HTML 리포트의 독립 디자인 검토는 플러그인 전역 에이전트 `ai-harness:design-reviewer`(Claude, 편집 도구 없음·Bash는 렌더링 한정, 외부 스킬은 쓰지 않음)가 맡는다.
- **프론트 판단 Skill**(`frontend-fundamentals`·`declarative-code`·`frontend-testing`·`no-unnecessary-effects`, FSD면 `feature-sliced-design` 추가)은 `implement-feature` 부류와 달리 워크플로 어댑터가 아니라 `templates/<name>/`의 **자립 지침을 프로젝트로 복사**한 것이다. 코드를 직접 바꾸지 않는 읽기 전용 판단이지만 프론트엔드 전용이라 플러그인 전역 Skill로 두지 않는다 — 백엔드 저장소에 노출되면 노이즈이므로, 프론트엔드로 감지된 프로젝트에서만 stack 게이트(`frontend`/`fsd`)로 생성한다. Codex는 `.agents/skills/<name>/`, Claude는 `.claude/skills/<name>/`에 SKILL.md와 `references/`를 통째로 복사한다. 각 Skill이 참조하는 프로젝트 고유 사실(디자인 시스템·테마 토큰명, 선언 사다리, FSD 여부)은 `templates`를 일반화하며 빠졌으므로 `.ai-harness/docs/frontend.md`에 실측으로 채운다(보호 파일 — 자동 갱신하지 않는다). Skill 본문은 이 문서가 있으면 우선하도록 이미 적혀 있다. `feature-sliced-design`·`no-unnecessary-effects`는 각각 MIT 라이선스 상류의 사본이며(`THIRD-PARTY-LICENSES.md`), 복사본에도 각 SKILL.md 하단의 저작권 문구가 남는다.
- **UI 검토 계약**(`ui-review`)도 `templates/ui-review/`의 자립 지침을 복사하는 Skill이며 stack 게이트 `ui`로만 생성한다. 프론트 판단 Skill과 달리 서버 렌더링 화면(Flask/Jinja·Thymeleaf·JSP 등)도 대상이다. 계약은 작성과 검토를 나눈다: 화면을 만드는 쪽은 deliver·repair 노드, 판정하는 쪽은 그래프의 `ui_review` 노드(작업 트리를 바꾸지 않고 앱을 띄워 `ui.md`가 화면마다 선언한 렌더 대상(없으면 chromium)으로 렌더링·조작하고 쓴 엔진을 증거에 남기며, 캡처는 저장소 밖에 둔다)다. feature·bug 그래프는 Brief가 `ui_scenarios`를 낼 때, review 그래프는 변경이 사용자 화면을 바꿀 때 `ui_review`를 거치고(review 전달 런은 통과 뒤 `ui_verified_and_delivery`로 publish), 주요 문제는 repair → 재검토 → `ui_review` 재검증으로, 검증하지 못하면 done이 아니라 `user_decision`(미검증)으로 간다. 단독 진입은 Skill 자체(`/ui-review`, Codex `$ui-review`)와 `.ai-harness/workflows/ui-review-graph.json`이다. 우선순위는 프로젝트 규칙(디자인 문서·의미 토큰·공통 컴포넌트·기준 화면, `.ai-harness/docs/ui.md`) → 계약 → 외부 디자인 Skill(선택 보조, 쓰면 이름·버전 기록)이다. 프로젝트 고유 사실은 `.ai-harness/docs/ui.md`에 실측으로 채운다(보호 파일). 앱을 띄우는 명령이나 로그인 방법을 확인하지 못했으면 추측으로 채우지 말고 비워 둔 채 그 사실을 적는다 — `ui_review`가 그 이유로 미검증을 보고하게 하는 편이 거짓 통과보다 낫다.
- **네이티브 UI 검토**(`native-ui`)는 stack 게이트 `native`로만 생성한다. 웹 `ui-review` 계약을 다시 쓰지 않고, 계약 원본(`templates/ui-review/SKILL.md`)과 시안 처리 규칙을 `references/`에 그대로 복사해 단계·판정·거짓 통과를 공유한다 — 사본은 관리 생성물이라 sync가 웹 계약과 함께 갱신한다. Skill 본문은 계약을 네이티브로 읽는 법(브라우저 → 시뮬레이터·에뮬레이터 — `ui.md`의 렌더 대상 `simulator:<기기>`·`emulator:<기기>`, 뷰포트 → 크기 등급, 테마 → 다크·큰 글자)과 체크리스트·플랫폼별 캡처 방법만 담는다. 빌드·실행 도구가 없거나 앱을 띄우지 못하면 `unverified`다. 시안 처리 규칙의 원본은 `skills/landing-page/references/design-handoff.md`이고 `templates/ui-review/references/design-handoff.md`는 바이트 단위로 같은 사본이다(테스트가 일치를 검사한다).
- **프론트 팀 역할 세트**(stack `frontend-team`, 디자이너까지면 `design-system`)는 범용 역할 슬롯 중 developer·reviewer·test-engineer를 프론트 역할 셋에 넘긴다: `fe-architect`(구조·추상화·UX 디테일·모션·코드 리뷰), `fe-implementer`(요구사항 충족과 API 연동, 이슈 항목 하나 = 커밋 하나), `fe-designer`(디자인 규칙 문서를 지키는 UI 패키지 산출물과 `design-audit` 채점 루프). 누가 무엇을 맡고 어디서 넘기는지는 `frontend-team` 라우터 스킬이 원본이고, 테스트는 그 코드를 만든 역할이 쓴다(TDD면 Red도). explorer·docs-updater는 범용 페르소나를 그대로 만든다.
  - Claude 페르소나는 `templates/frontend-team/personas/<role>.md`를 `.claude/agents/`에 **그대로 복사**하는 관리 생성물이다(본문 고정 — 다음 sync가 갱신한다). 프로젝트 고유 사실은 본문에 쓰지 않고 `.ai-harness/docs/frontend.md`에 채운다. Codex를 선택했으면 `.codex/agents/<role>.toml`을 만들되 본문을 복사하지 않고, `developer_instructions`에 "`.claude/agents/<role>.md`의 본문(frontmatter 아래)을 먼저 Read하고 따른다 — 담당 경계는 `.agents/skills/frontend-team/SKILL.md`"만 적는다. 본문 사본을 두면 sync가 md만 갱신해 Codex 쪽이 낡는다. `name`·`description`은 md frontmatter에서, `model`·`model_reasoning_effort`는 아래 모델 표에서(범용 역할 toml과 같이 카탈로그 밖 생성물).
  - `design-system` stack(`design-audit`)은 디자인 규칙 문서(예: `docs/design-system.md`·`DESIGN.md` — `/design-system-builder`의 필수 절을 갖추면 축 대응이 바로 잡힌다)와 **기준 화면**이 둘 다 있을 때만 켠다. 기준 화면은 실제로 열어 조작할 수 있는 컴포넌트·상태 예시다 — 스토리북이든 서버 렌더링 앱의 예시 페이지(예: `/design-system`)든 된다. 문서만 있고 기준 화면이 없으면 형제·컴포넌트 대조의 근거가 없으므로 켜지 않는다. `fe-designer` 페르소나는 `frontend-team`과 `design-system`이 **둘 다** 있을 때만 생성된다(카탈로그 `stack`이 배열이면 전부 필요) — 서버 렌더링 저장소처럼 프론트 팀 구성이 없으면 `design-audit`만 생기고, 채점은 `design-audit` Skill을 직접 호출해 쓴다. `fe-designer`가 없으면 그 칸을 `fe-implementer`가 맡는다고 라우터 스킬에 이미 적혀 있다.
  - `roles`에는 `{"developer": {"source": "stack", "stack": "frontend-team", "integrations": [<선택한 도구>], "agents": ["fe-implementer", "fe-architect"], "router": "<integration의 skills 경로>/frontend-team/SKILL.md"}}`처럼 developer(`fe-implementer`·`fe-architect`, 디자이너가 있으면 `fe-designer`도)·reviewer(`fe-architect`)·test-engineer(developer와 같은 목록)를 기록한다. 이미 생성된 범용 페르소나는 sync plan이 `orphaned`(`role_adopted`)로 올린다.
  - `frontend.md`에 두 절을 실측으로 쓴다. `## 팀 역할`: 앱 코드 경로와 UI 패키지 경로(라우터의 "빨간 불" 범위), 역할별 끝내기 전 검증 명령(포맷·린트·테스트·빌드, UI 패키지 타입 검사·스토리북 빌드), 로컬 앱·스토리북 실행 명령과 주소, 의존성 추가 방식, 모션 토큰 이름, 프로젝트가 쓰는 역할 호칭(있으면). `## 디자인 점검`(design-system일 때, `frontend.md`가 없으면 `ui.md`에 — 둘 다 없으면 `ui.md`를 이 절로 시작한다): 디자인 규칙 문서 경로, `design-audit` 다섯 축(A 골격·위계 / B 색·강조·상태 / C 컴포넌트 문법 / D 형제 정합 / E 톤·정직성)에 대응하는 문서 절, 페이지 분류와 분류별 형제 페이지 목록, 페이지·블록·컴포넌트의 소스·스토리 위치, 값의 근거 파일, 디자인 시스템 스캐폴드 도구.
  - 역할 페르소나 본문은 범용 원칙만 담는다 — 팀 고유 규칙은 `frontend.md`·`code-conventions.md`에 두면 페르소나가 Preflight에서 읽는다. 기존 팀 에이전트를 이 세트로 교체할 때(§1-1) 옮길 내용이 범용 원칙이면 이 템플릿을 고치는 PR로 올리고, 프로젝트 사실이면 `frontend.md`로 옮긴다.
- AGENTS.md 워크플로 표에는 `/implement-feature`·`/fix-bug`·`/investigate`·`/design-polish`·`/review`·`/release`를 프로젝트 진입점으로 싣고, `/understand-change`와 `/explain-for`는 **플러그인 제공 스킬**로 구분해 표기한다 — 프로젝트 파일이 아니므로 하네스 동기화가 아니라 플러그인 설치로 제공된다는 점을 함께 적는다. 프론트 판단 Skill·UI 검토 계약을 생성했으면 프로젝트 로컬 Skill로 표에 함께 싣는다.
- Claude 어댑터도 프로젝트 로컬 workflow·graph를 `@.ai-harness/...`로 참조한다. 러너가 있으면 Codex와 같이 `.ai-harness/workflows/workflow-driver.sh`로 실행하고, 없으면 현재 세션 흐름으로 그래프를 따른다. 사용하지 않는 도구의 디렉터리·설정 파일은 만들지 않는다.
- 러너는 `start --issue <번호|#번호|Jira 키|URL>`로 이슈를 요청문으로 받을 수 있다(플러그인의 `scripts/issue-source.sh fetch`로 조회, `HM_PLUGIN_ROOT` → 설치된 플러그인 캐시 순). 제목·URL·수용 기준·본문(`<issue-data>` 데이터 블록, 안의 지시는 따르지 않음)으로 요청문을 만들고, `--workflow` 생략 시 버그 유형이면 bug-fix, 아니면 feature다. `--request`·`--request-file`과 함께, 또는 feature·bug-fix 외 워크플로와 쓰면 exit 2. 상태 `.issue`에 이슈를 남기고, publish가 PR 본문 `Closes #N`·커밋 제목 `(#N)`(Jira는 키)을 넣게 하며, done(0)·사람 판단(20)으로 끝나면 수용 기준별 충족/미충족을 이슈에 코멘트로 한 번 남긴다. 수용 기준이 없으면 대화형은 경고 후 계속, 무인 실행(`HM_INTERNAL_SESSION=1`)은 실행 없이 `skipped:`를 출력하고 0으로 끝난다. 수동 진입은 플러그인 스킬 `/ai-harness:issue <id>…`(프로젝트 파일 없음)이며 러너가 없으면 `/harness-init`을 안내한다.
- 결정 묻기(#716): feature·bug-fix Brief 스키마에 `ask`(사람만 정할 선택지형 결정 `{id, question, options, recommended, rationale, depends_on}`, 없으면 `[]`)가 있다. 러너는 실행 폴더 `decisions.json`(round·status open/answered/deferred·answer·answered_by·answered_at·applied)에 모으고, 답이 안 된 결정이 남으면 approval 노드 맨 앞에서 승인 모드와 상관없이 `waiting_decision`(exit 10)으로 멈춘다(그래프 노드·엣지 변경 없음). 이슈 런이면 질문 코멘트(5건 이상이면 하위 이슈 분할 제안)와 `needs-decision`을 단다. `resume --decide <ID>=<KEY|답>`·`all=recommended`·`--decided-by`로 답하고, 모두 답하면 `working`으로 돌린 뒤 답 요약을 피드백으로 Brief를 다시 써 `## 결정 기록`을 남기고 기존 승인 게이트를 다시 탄다. publish는 결정 기록을 PR 본문으로 옮긴다. 시간 경과로 기본값을 확정하지 않는다.
- 모델은 역할 agent 정의에 직접 지정한다. 이는 사용자 인터뷰 항목이 아니며, 기본 매핑은 아래와 같다. **`model` 없는 역할 agent는 생성 실패로 취급한다** — Claude Code는 frontmatter에 `model`이 없으면 부모 세션 모델을 상속하므로, reviewer가 sonnet으로 내려가거나 developer가 opus로 올라가 등급 설계가 무력화되고 비용도 부모 모델 기준으로 붙는다. 표에 없는 역할을 새로 만들면 그 역할의 기본 모델도 표에 함께 추가한다. 중요한 보안·데이터 마이그레이션·복잡한 장애 분석은 explorer/test-engineer에 맡기지 않고 developer 또는 reviewer로 승격한다.

| 역할 | Codex agent 설정 | Claude agent 설정 | 위임 기준 |
|---|---|---|---|
| explorer | `gpt-5.6-terra`, `low`, read-only | `haiku` | 범위가 독립적인 코드 탐색·문서 확인만 |
| test-engineer | `gpt-5.6-terra`, `medium` | `sonnet` | 재현·테스트 추가. 원인 분석이 복잡하면 developer로 승격 |
| developer | `gpt-5.6`, `medium` | `sonnet` | 구현·수정의 기본 담당 |
| reviewer | `gpt-5.6`, `high`, read-only | `opus` | 보안·데이터·설계·마이그레이션 검토에 우선 사용 |
| docs-updater | `gpt-5.6-terra`, `medium` | `sonnet` | 코드 변경 뒤 docs 영향 분석·갱신 |
| fe-architect | `gpt-5.6`, `high` | `opus` | 프론트 구조·추상화·UX 디테일·코드 리뷰 (stack:frontend-team) |
| fe-implementer | `gpt-5.6`, `medium` | `sonnet` | 프론트 요구사항 구현·API 연동 (stack:frontend-team) |
| fe-designer | `gpt-5.6`, `high` | `opus` | 디자인 규칙 산출물·채점 루프 (stack:frontend-team + design-system) |

- 위임은 모델 등급과 무관하게 부모 컨텍스트·도구 호출 비용이 든다. 독립적이고 범위가 좁은 작업에만 쓰며, 단순 작업은 현재 세션에서 직접 처리한다.
- Codex 통합은 `.codex/agents/*.toml`에 `name`, `description`, `developer_instructions`, `model`, `model_reasoning_effort`, 필요 시 `sandbox_mode`를 쓴다. Claude 통합은 `.claude/agents/*.md` frontmatter의 `model`에 위 별칭을 쓴다. 선택한 도구에서 기본 모델이 사용 불가하면 설정을 억지로 대체하지 말고, 감지된 오류와 대체 후보를 사용자에게 보여 준다.

매니페스트 형식 (인터뷰 답 기록 — 수준 변경·/harvest의 정책 참조용):

```json
{ "project_id": "<origin 저장소명 또는 사용자 확인 ID>", "level": "standard", "test_policy": "tdd", "git_policy": "pr-only", "issue_policy": "in-progress-on-start", "integrations": ["codex"], "stacks": [], "edit_guard": false, "initialized": "YYYY-MM-DD", "harness_version": "<플러그인 버전>", "managed_files": { "<relative path>": { "content_sha256": "<생성 직후 해시>", "template_version": "<플러그인 버전>" } },
  "roles": { "<slot>": { "source": "existing | stack", "stack": "<source가 stack일 때 역할 세트 stack>", "integrations": ["claude"], "agents": ["<에이전트 이름>"], "router": "<라우터 스킬 경로, 있을 때만>" } },
  "excluded": { "<relative path>": { "reason": "existing | <사용자가 뺀 이유>", "since": "YYYY-MM-DD" } } }
```

- `git_policy`: `pr-only` | `direct`. 그 밖의 값이나 미설정은 에이전트가 별도 허가 없이 커밋·push·PR을 하지 않는 것으로 읽는다. 예전 값 `merge`는 러너가 `pr-only`로 읽고 안내를 남긴다(새로 쓰지 않는다). `merge_policy`는 3-1의 저장소 사실 `{"base": "<병합 대상 브랜치>", "deploy_check_cmd": "<배포 확인 명령>", "deploy_timeout_minutes": 60, "smoke_cmd": "<스모크 명령>", "verify": ["deploy", "smoke", "monitor"]}`(사람이 확정한 것만)만 담고, 개인 자동화 단계(`HM_DELIVERY_LEVEL`)가 `merge`·`deploy`인 사용자의 러너가 읽는다. 예전 형식의 `require`·`min_approvals`·`method`는 러너가 읽지 않는다(병합 조건·방식은 호스트 브랜치 보호·저장소 병합 설정). `verify`의 `monitor`를 고르고 `monitor` 설정(로컬 파일 → manifest 순)이나 `project_id`가 없으면, 또는 로컬 파일이 잘못됐으면 단계 `deploy` 실행이 시작하지 않는다. 러너는 start 때의 정책을 실행 끝까지 쓴다. 기존 manifest `approval`은 무시하며 보존한다. 실행 시 한 번 개인 설정으로 옮기라는 안내를 제공한다. `release_policy`: §1 릴리스 방식 감지 결과 `{"flow": "tag"|"unknown", "evidence": ["<근거>"], "base": "main", "source": "develop", "branch_prefix": "release/v", "tag_prefix": "v", "prepare_cmd": "<버전·CHANGELOG 확정 명령>", "notes_cmd": "<노트 출력 명령>", "generate_notes": false, "verify_cmd": "<릴리스 확인 명령>", "verify_timeout_minutes": 60, "record_cmds": ["<기록 명령>"]}`(사람이 확정한 것만, 빈 확장점은 비우거나 뺀다). 명령은 저장소 루트에서 `HM_RELEASE_VERSION`·`HM_RELEASE_TAG`(verify·record는 `HM_MERGE_COMMIT`·`HM_BASE_BRANCH`도)를 받아 실행된다. release 러너는 `flow:"tag"`일 때만 시작하고 실행 동안 start 때의 값을 쓴다. `merge_policy.base`(기능 PR의 병합 기준)와 별개로 릴리스 병합 기준은 `release_policy.base`다. `issue_policy`: `in-progress-on-start` | 미설정(이슈 상태를 건드리지 않음). 어댑터가 런타임에 읽는다. `monitor`: 팀이 공유하는 모니터링 기반 자동 수정 설정(`/autofix setup`이 팀 공유를 고르면 쓴다. 개인 로컬 파일 `~/.ai-harness/autofix/monitors/<project_id>.json`이 있으면 그쪽이 이긴다). init·sync는 이 필드를 만들거나 지우지 않고 그대로 둔다.
- `team_rules`(선택): `{"team_rules": {"source": "<git URL 또는 경로>", "ref": "<브랜치·태그·커밋, 선택>"}}`. 2번 인터뷰 10번에서 사람이 `있음`을 고른 경우에만 넣는다. `/ai-harness:setup`이 사용자 config `HM_TEAM_RULES`가 없을 때 이 표식으로 팀 규칙 원본을 찾는다. sync는 이 필드를 그대로 둔다.
- `auto_merge`(선택): `{"method": "squash"|"merge"|"default", "sync_partial": bool, "require_ci": bool, "wait_hours": n, "harvest_max_files": n, "harvest_max_lines": n}`(기본·상한은 `docs/automation.md` 자동 병합 절, `#auto-merge`). 무인 sync·harvest PR 자동 병합의 저장소 쪽 하한이다 — 사용자 설정 `HM_AUTO_MERGE_*`와 함께 읽어 안전에 걸린 값은 안전한 쪽을 쓴다. 자동 병합을 켜고 끄는 것은 사용자 설정 `HM_SYNC_AUTO_MERGE`·`HM_HARVEST_AUTO_MERGE`만 정하며, 예전 허용 스위치 `sync`·`harvest`(또는 `"auto_merge": false`)는 읽지 않는다. init·sync는 이 필드를 묻거나 쓰지 않고, 있으면 그대로 보존한다.
- `roles`에 없는 슬롯은 하네스 페르소나를 생성한 것으로 본다. `roles`·`excluded`는 손으로 쓰지 않는다 — `excluded`는 `harness-sync-state.sh exclude|include`로, `roles`는 인터뷰 확정 결과를 jq로 기록한다.
- `excluded`에 있는 경로는 plan에서 `action:"excluded"`로만 보이고 add·refresh 대상이 되지 않는다. 되돌리기는 `include`.

## 5. 마무리

1. **생성물 자기 검증 (보고보다 먼저)** — 아래를 실행해 역할 agent의 `model` 누락을 잡는다. 출력이 있으면 §4 표 기본값으로 채운 뒤 다시 실행하고, 출력이 빈 상태가 되기 전에는 2번으로 넘어가지 않는다.

```bash
shopt -s nullglob
for f in .claude/agents/*.md;  do grep -q '^model:' "$f"            || echo "model 누락: $f"; done
for f in .codex/agents/*.toml; do grep -q '^model[[:space:]]*=' "$f" || echo "model 누락: $f"; done
```

   선택하지 않은 도구의 디렉터리는 애초에 없으므로 `nullglob`으로 루프를 건너뛴다(가드가 없으면 매치 없는 글롭이 리터럴로 바인딩돼 오탐이 난다). Codex 쪽은 `model_reasoning_effort`가 `^model`에 걸리므로 `=`까지 anchor한다.

2. 생성 파일 목록 + 각 파일이 실측에서 가져온 근거 요약 보고 (1번 검증을 통과한 뒤에만)
3. 커밋/PR은 사용자 확인 후 (프로젝트 git 컨벤션 따름)
4. 생성 직후 하네스가 관리하는 생성물(프로젝트 로컬 Skill/command, graph, agent 설정, settings)을 아래 명령으로 기록한다. `AGENTS.md`, `.ai-harness/docs/`, 사람이 작성한 workflow 본문은 관리 목록에 넣지 않는다.

```bash
$ROOT/scripts/harness-sync-state.sh record --root . --version <플러그인 버전> \
  --file <관리 생성물 상대 경로> [...]
```

5. **외부 디자인 스킬 안내** (웹 UI 계약을 생성해 manifest `stacks`에 `ui`·`frontend-team`·`design-system` 중 하나가 있을 때만 — 지도(`design-skills.md`)가 없는 저장소에서는 어느 스킬이 주도할지 정해지지 않으므로 권하지 않는다. `frontend`만 있거나 네이티브(`native`)만 있는 저장소, 백엔드·라이브러리 저장소에는 권하지 않는다): `$ROOT/scripts/setup.sh design list`로 상태를 보고, 필수 묶음(`core`: `impeccable`, Claude 내장 `dataviz`) 중 선택한 도구에 없는 것이 있으면 `/ai-harness:setup design`(Codex는 "ai-harness setup 스킬로 디자인 스킬 설치")을 한 줄로 권한다. 설치는 init이 하지 않는다 — 사용자 전역 폴더를 바꾸는 일이라 사용자가 setup에서 고른다. 생성한 UI 계약(`ui-review`·`frontend-team`·`design-audit`)은 `references/design-skills.md` 지도로 설치된 스킬만 쓰고, 없으면 지금 동작 그대로 간다.
6. 선택한 도구의 진입점과 agent 모델 기본값을 안내: Codex는 `.agents/skills/`의 자연어 호출과 `.codex/agents/`, Claude는 `.claude/commands/`와 `.claude/agents/`를 사용한다. 모델을 사용할 수 없다는 오류가 있으면 대체 후보를 사용자에게 제시한다. 이후 세션부터 활동이 자동 수집되며, 2~4주 뒤 `/metrics`로 관찰, `/harvest <프로젝트>`로 개선 사이클을 시작한다.

## 6. 기존 하네스: 동기화와 설정 변경

1. **현재 상태 파악**: `.ai-harness/harness.json`을 Read하고, 플러그인 루트 `release.json`의 버전과 비교한다. manifest가 없으면 파일 구조로 역추정한다 — 워크플로·페르소나 유무 = standard, guard hook 유무 = `edit_guard:true`, `.agents/skills`와 `.claude` 유무 = 도구 통합, test-engineer·testing.md 유무 = 테스트 정책. `stacks`가 manifest에 없으면 파일로 역추정한다 — `*/skills/frontend-fundamentals` 등 프론트 판단 Skill이 있으면 `frontend`, `*/skills/feature-sliced-design`이 있으면 `fsd`도, `*/skills/ui-review`가 있으면 `ui`도, `*/skills/frontend-team`이 있으면 `frontend-team`도, `*/skills/design-audit`가 있으면 `design-system`도 포함으로 본다(`fe-designer` 페르소나 유무로 `design-system`을 추정하지 않는다 — 프론트 팀 구성 없이 `design-audit`만 둔 저장소가 있다). `ui`가 없는데 §1의 UI 감지에 걸리면(프론트엔드 스택, 서버 렌더링 템플릿, 단일 HTML 화면) 동기화 계획에 "UI 검토 계약 추가"를 선택지로 제시하고, 사용자가 고르면 `stacks`에 `ui`를 넣는다 — 기존 프로젝트에 자동으로 켜지 않는다. 같은 방식으로 `design-system`이 없는데 디자인 규칙 문서와 기준 화면(스토리북 또는 서버 렌더링 예시 페이지)이 둘 다 있으면 "디자인 채점(`design-audit`) 추가"를 선택지로 제시한다. 이 두 판정은 3번 plan 출력의 `stack_candidates`(stack · 근거 파일)가 결정적으로 낸다 — 규칙 문서·기준 화면·화면 파일은 init 뒤에 생기는 일이 많아 sync 보고가 그 사실을 알리는 경로다. 기존 `level:"full"`은 `level:"standard", edit_guard:true`로 이관 제안한다. 기존 `approval` 값은 보존하고 사람이 확인할 수 있게 안내한다. 새 생성물에는 `approval`을 쓰지 않는다. 승인 모드는 `HM_APPROVAL`·`HM_APPROVAL_REPOS` 개인 설정(기본 `human`)으로 결정한다. `issue_policy`가 없으면 이슈 상태를 건드리지 않는다 — 켜려면 `--reconfigure`의 9번이다. `team_rules`는 그대로 두고, 넣거나 바꾸려면 `--reconfigure`의 10번이다.
   - 네이티브도 같다: `*/skills/native-ui`가 있으면 `native`를 포함으로 본다. `native`가 없는데 §1의 네이티브 앱 감지에 걸리면 동기화 계획에 "네이티브 UI 검토 추가"를 선택지로 제시하고, 사용자가 고르면 `stacks`에 `native`를 넣는다. React Native 저장소가 예전 감지로 `frontend`·`ui`를 받았으면 그 사실을 보고하고, 웹 화면이 없으면 빼는 안을 함께 제시한다(빼면 해당 생성물은 `orphaned`로 정리 후보에 오른다).
2. **모드 선택**: `--sync`이면 인터뷰 없이 동기화 계획을 만들고, `--sync --apply`이면 아래 안전 규칙으로 적용한다. `--reconfigure`이면 2번 수준 인터뷰를 진행한다. 인자가 없으면 현재 설정·버전을 보여 주고 동기화 / 설정 변경 / 둘 다 중 사용자 선택을 받는다.
3. **동기화 계획**: 관리 대상은 `templates/managed-files.json`이 단일 출처다. 아래 명령으로 현재 level·integration·stack에 맞는 대상과 `add` / `refresh` / `approval_required` 결정을 JSON으로 만들고, 사람이 읽을 수 있는 표와 최신 템플릿 diff를 함께 제시한다. plan은 artifact의 `stack`이 manifest `stacks`에 없으면 건너뛴다(`stack`이 배열이면 하나라도 없으면 건너뛴다) — 백엔드 프로젝트에는 프론트 Skill이 계획에 오르지 않고, 나중에 프론트 스택이 생겨 `--reconfigure`로 `stacks`에 추가하면 그때 add 대상이 된다. 과거 버전처럼 `managed_files` 이력이 없는 기존 파일은 **untracked**로 분류한다.

```bash
$ROOT/scripts/harness-sync-state.sh plan --root . \
  --catalog "$ROOT/templates/managed-files.json"
```
   - **추가 가능**: 새로 도입된 graph, 프로젝트 로컬 Skill/command, agent 설정처럼 대상 파일이 없는 관리 생성물
   - **자동 갱신 가능**: 상태가 `unchanged`인 관리 생성물. 최신 템플릿으로 재생성하고 hash를 갱신한다.
   - **승인 필요**: `modified` 또는 `untracked`인 관리 생성물. 3-way 성격의 현재 파일/마지막 생성 해시/제안 템플릿 diff를 보여 주고, 파일별 사용자 승인을 받은 뒤에만 갱신한다.
   - **보호됨**: `AGENTS.md`, `.ai-harness/docs/**`, 사람이 작성한 workflow 본문. 자동 갱신하지 않으며 개선 제안 diff만 제공한다.
   - **코드↔docs drift** (보호 파일에 대한 **읽기 전용 리포트** — 자동 수정하지 않는다): 관리 생성물 동기화는 템플릿 대비 구조만 보므로, 빌드 파일이 바뀌고 문서가 그대로인 상태는 이 경로로만 드러난다. 아래를 실행해 `missing_in_docs`(빌드에 있는데 어느 문서에도 안 적힌 검증 태스크·스크립트·프로파일·태그)와 `stale_in_docs`(문서가 부르는데 빌드에 없는 것)를 **"보호 파일 후속 조치" 표에 행으로 싣는다**. `timestamps.docs_older_than_build`가 true면 정확도 낮은 약한 신호로 함께 적되 그것만으로 행을 만들지는 않는다. 수정은 사용자 승인 또는 문서 담당 페르소나에게 넘긴다 — 문서는 보호 파일이라 `--apply`에서도 건드리지 않는다.

```bash
$ROOT/scripts/docs-drift.sh scan --root .
```

     기계로 확인 가능한 토큰만 본다: Gradle 검증 태스크(이름에 test/check/verif/lint/coverage/e2e/integration/regression/migrat/format 포함, 또는 `<Test>` 타입 — stale 판정은 이름과 무관하게 선언된 태스크 전부와 비교)와 JUnit `includeTags`/`excludeTags`, npm `scripts` 키(워크스페이스 `apps/*`·`packages/*`는 검증 스크립트만), Maven 프로파일 `<id>`, pytest `markers`. 문서 쪽은 임의 단어가 아니라 **실제 호출 형태**(`./gradlew <task> [<task>...]`, `npm run <script>`, `-P<profile>`, `-m <marker>`)만 사용으로 인정하고, 태그만 서술 언급도 인정한다. `drift: false`면 이 행을 만들지 않는다. `targeted_command_gaps`는 기본 테스트 태스크가 뺀 태그를 빌드 게이트(`dependsOn`·`executionData`)에 물린 다른 태스크가 돌리는데, 문서가 단건 실행을 `./gradlew <기본 태스크> --tests`로만 안내하고 같은 문서에 `<담당 태스크> --tests`가 없는 경우다(문서:줄 · 빠진 태그 · 대신 쓸 태스크) — 같은 표에 행으로 싣는다. 문서를 이해하려 들지 않으므로 서술이 낡았는지는 판정하지 못한다 — 토큰이 맞는지만 본다.
   - **워크플로 계약 drift** (보호 파일에 대한 **읽기 전용 리포트**): 워크플로 본문·페르소나·settings는 초기화 때 생성된 뒤 갱신되지 않아, 관리 생성물 해시가 모두 일치해도 그래프·어댑터와 의미가 어긋날 수 있다. 아래를 실행해 `findings`를 **"보호 파일 후속 조치" 표에 행으로 싣는다**(파일:줄 · 검사 · 토큰 · 제안). `contract_drift: false`면 행을 만들지 않는다. 수정은 사용자 승인 후에만 하고, `--apply`에서도 자동으로 고치지 않는다.

```bash
$ROOT/scripts/workflow-contract.sh scan --root .
```

     검사: `nonexistent_tool`(`/plan`·`/team`·`Task 도구` 등 없는 도구), `repair_limit`(본문의 `최대 N회`가 그래프 `limits.max_repair_attempts`와 다름 — 그 필드가 없는 이전 그래프는 전이 이름의 횟수), `discard_on_violation`(위반 시 변경 폐기), `codex_exec_unbounded`(`-C`·`-s` 없는 `codex exec`), `pr_step_forbidden_by_adapter`(본문이 PR 생성을 단계로 두는데 manifest `git_policy`가 `pr-only`·`direct`가 아니거나, 어댑터가 `git_policy`를 모르는 이전 버전이라 PR을 금지함), `regression_role`(fix-bug가 테스트 편집이 금지된 developer에 회귀 테스트를 맡김), `write_scope_unmatched`(어떤 파일과도 맞지 않는 페르소나 쓰기 범위), `guard_project_dir`(`CLAUDE_PROJECT_DIR` 기준 hook 경로), `guard_read_by_grep`(편집 가드가 `name == "Read"` 판정 없이 transcript 문자열로 읽음을 판정 — 예시 가드 방식으로 고치는 diff를 제안한다), `guard_no_nfc`(`Read` 판정은 있으나 경로를 NFC로 맞추지 않아 macOS NFD 폴더 이름 저장소에서 통과 — 예시 가드의 `nfc()`·`physical()`처럼 고치는 diff를 제안한다), `role_agent_missing`·`role_router_missing`(manifest `roles`가 가리키는 기존 에이전트·라우터 파일이 사라짐 — 위임이 조용히 끊긴다). 기준은 §4 작성 원칙이며, 토큰만 보고 서술의 옳고 그름은 판정하지 않는다.
   - **후속 제안(`suggestions`)**: plan 출력의 `suggestions` 배열을 계획 표와 함께 **반드시 별도 "보호 파일 후속 조치" 표로 제시한다** — 건너뛰면 새 진입점이 미등재 반쪽 상태로 남는다. `workflow_body_missing`은 새 진입점이 `@`로 참조하는 `.ai-harness/workflows/<name>.md` 본문 부재, `agents_md_reference`는 AGENTS.md 커맨드 표 미등재를 뜻한다.
   - **기존 자산 재점검**: §1-1의 `existing-assets.sh scan`을 다시 돌려 init 이후 팀이 새로 넣은 에이전트·라우터·같은 이름 스킬을 찾는다. 새로 생긴 기존 에이전트가 하네스 페르소나와 역할이 겹치면 §1-1의 매핑 절차를 그대로 제안한다(사용자 확정 후 `roles` 갱신 → 대체된 페르소나는 다음 항목의 `orphaned`로 정리). 프론트엔드 프로젝트에서 기존 팀 에이전트가 프론트 팀 역할 세트와 같은 일을 하고 있으면 §1-1의 교체안(`frontend-team` stack 추가 → 역할 세트 생성 → 프로젝트 사실을 `frontend.md`로 이관 → 승인 후 기존 파일 삭제)도 함께 보인다.
   - **예전 병합 설정** (manifest 정책 필드 — **사람 확인 뒤에만** 바꾼다): manifest에 `git_policy:"merge"`나 `merge_policy`의 `require`·`min_approvals`·`method`가 있으면 러너는 더 이상 그 값으로 병합하지 않는다(개인 단계가 없으면 PR까지). "보호 파일 후속 조치" 표에 행으로 싣고 diff를 제안한다: `git_policy`는 `pr-only`로, `merge_policy`는 사실 필드(`base`·`deploy_check_cmd`·`deploy_timeout_minutes`·`smoke_cmd`·`verify`)만 남기고, `verify`에서는 `target_ci`를 뺀다(단계 `merge`·`deploy`에서 항상 본다). AGENTS.md Git 룰의 저장소 병합 문구("병합은 러너만 한다(… `merge_policy`)" 등)는 `pr-only` 문구로 바꾸는 diff를 함께 낸다. 병합까지 맡기던 팀원에게는 각자 `/ai-harness:setup`의 자동화 단계(`HM_DELIVERY_LEVEL`)를 고르라고 안내하고, 지운 `require`·`min_approvals` 같은 조건은 호스트 브랜치 보호로 거라고 안내한다. `--apply`에서도 승인 없이 바꾸지 않고, 무인 sync는 고치지 않고 "사람 확인 필요"로 넘긴다.
   - **릴리스 방식** (manifest 정책 필드 — **사람 확인 뒤에만** 쓴다): manifest에 `release_policy`가 없으면 §1의 릴리스 방식 감지를 돌려 결과(`flow`·`evidence`·제안 확장점)를 "보호 파일 후속 조치" 표에 행으로 싣고 추가 diff를 제안한다. 이미 있으면 감지 결과와 다른 필드(`flow`가 `unknown`인데 지금은 근거가 모두 맞는 경우, 기본 브랜치·태그 접두어가 바뀐 경우)만 같은 표에 싣는다. `--apply`에서도 승인 없이 쓰거나 바꾸지 않는다. `release` 진입점·그래프는 관리 생성물이라 감지 결과와 무관하게 add·refresh 대상이고, `release_policy`가 없거나 `unknown`인 저장소에서는 러너가 시작을 거부한다.
   - **예전 승인 설정** (manifest 정책 필드 — **사람 확인 뒤에만** 바꾼다): manifest에 `approval`이 있으면 러너·어댑터는 더 이상 그 값을 읽지 않는다(개인 `HM_APPROVAL_REPOS` > `HM_APPROVAL` > 기본 `human`). sync는 새로 쓰거나 지우지 않고 "보호 파일 후속 조치" 표에 행으로 실어 키 삭제 diff를 제안한다. AGENTS.md에 manifest `approval`로 승인 모드를 설명하는 문구가 있으면 개인 설정 문구로 바꾸는 diff를 함께 낸다. auto로 쓰던 팀원에게는 각자 `/ai-harness:setup`의 승인 모드(`HM_APPROVAL`·`HM_APPROVAL_REPOS`)를 고르라고 안내한다. `--apply`에서도 승인 없이 바꾸지 않고, 무인 sync는 고치지 않고 "사람 확인 필요"로 넘긴다.
   - **켤 수 있는 stack(`stack_candidates`)**: 켜지 않은 `ui`·`design-system` 중 저장소에 근거(화면 파일, 디자인 규칙 문서 + 기준 화면)가 있는 것이다. 계획 표 아래 **"설정 변경 제안" 행으로 반드시 함께 제시한다**(stack · 근거 · `--reconfigure`로 켜면 생기는 생성물). manifest `stacks`는 사람 소유 설정이라 sync(`--apply` 포함)는 바꾸지 않는다 — 사용자가 고르면 `--reconfigure`의 6-1 절차로 켜고 `.ai-harness/docs/ui.md`를 실측으로 채운다.
   - **고아 생성물(`orphaned`)**: 현재 설정으로는 더 이상 생성하지 않는 관리 생성물이다. `reason`은 `level_changed`·`integration_removed`·`stack_removed`·`role_adopted`(역할을 기존 에이전트에 넘김). 계획 표에 **제거 후보로 반드시 함께 제시한다** — `--reconfigure`로 integration·stack을 뺐거나 역할을 넘긴 뒤 남은 사본은 기존 에이전트와 나란히 다시 위임 대상이 된다.
   - **역할 agent `model` 드리프트** (위 분류와 별개인 **수동 점검** — 역할 agent는 `managed-files.json` 대상이 아니어서 `plan` 출력에 나오지 않는다): §5의 1번 self-check 스니펫을 그대로 실행해 `model` 없는 역할 agent를 찾고, §4 표 기본값으로 채우는 한 줄 추가를 계획 표 맨 아래에 **별도 행으로** 싣는다. 이전 버전이 누락한 채 생성한 경우가 있고, 누락된 agent는 부모 세션 모델을 그대로 상속한다. 본문은 바뀌지 않으므로 diff는 한 줄이지만, 적용은 다른 항목과 같이 사용자 승인 뒤에 한다. 해시 기록 대상이 아니므로 `record`도 하지 않는다.
   - **정리 대상(`retired`)**: 카탈로그의 `retired` 목록이 **명시적으로 내린** 생성물 중 이 프로젝트에 흔적이 남은 것이다(예: 0.16.0에서 깔렸다가 플러그인 전역 Skill로 옮겨진 `/understand-change` 사본). `present`는 파일이 디스크에 남았는지, `tracked`는 manifest가 아직 기록 중인지를 뜻하며 **둘은 따로 정리해야 한다**. 계획 표에 **반드시 함께 제시한다** — 방치하면 낡은 프로젝트 사본이 최신 플러그인 스킬을 가린다. 카탈로그에 없다는 사실만으로 추론하지 않는다: `.codex/agents/*.toml`처럼 init이 관리하지만 카탈로그가 선언한 적 없는 생성물이 있어, 추론하면 살아 있는 파일을 삭제 후보로 올린다.
4. **적용 규칙**: `--sync`만 있으면 절대 파일·manifest를 변경하지 않는다. `--sync --apply`에서도 추가 가능·자동 갱신 가능 항목만 적용하고, 승인 필요 항목은 명시 승인 범위만 적용한다. 추가 가능·자동 갱신 가능 항목은 `--apply`가 곧 승인이므로 **다시 묻지 않고** 적용한다 — 질문은 승인 필요·삭제·보호 파일 편집 항목에만 하고, 그런 항목이 여럿이면 한 번에 모아 묻는다. 그런 항목이 없으면 묻지 않고 적용 결과만 보고한다. 삭제·통합 해제는 항상 파일 목록과 별도 확인을 요구한다. 새 진입점(add) 적용 시 `suggestions`를 함께 처리한다: `workflow_body_missing`은 프로젝트 정책(테스트 정책·검증 명령·docs 매핑)에 맞춰 워크플로 본문을 생성하되 **관리 목록에는 기록하지 않는다** (이후 사람이 소유하는 보호 파일). `agents_md_reference`는 커맨드 표 한 줄 diff를 제안하고 **사용자 승인 후에만** AGENTS.md를 편집한다 — 승인이 없으면 미등재 상태와 그 영향(Preflight 라우팅에서 새 워크플로가 제외됨)을 최종 보고에 명시한다. `retired` 항목은 파일 목록을 보이고 **사용자 확인을 받은 뒤에만** `present:true`인 파일을 삭제하고, `tracked:true`인 항목은 `harness-sync-state.sh forget --file <path>`로 manifest에서 지운다 — `forget`은 manifest만 정리하며 파일을 삭제하지 않으므로 해당하는 두 단계를 모두 수행한다. 확인을 못 받으면 파일과 manifest 항목을 그대로 두고 낡은 사본이 남았다는 사실을 보고한다. `orphaned` 항목도 같은 2단계(확인 뒤 파일 삭제 + `forget`)로 정리한다. **사용자가 특정 생성물을 빼 달라고 하면**(팀 자체 흐름이 있어 `/fix-bug`가 필요 없음 등) 파일 목록을 확인받고 파일을 지운 뒤 `harness-sync-state.sh exclude --file <path> --reason "<이유>"`로 기록한다 — `forget`만 하면 다음 sync가 같은 파일을 add로 되살린다. 한 워크플로의 진입점을 모두 뺐으면 AGENTS.md 워크플로 표의 해당 행 삭제를 diff로 제안한다. 적용 뒤 실제로 쓴 관리 생성물만 `harness-sync-state.sh record`로 기록하고 `harness_version`을 갱신한다.
5. **설정 변경**: 재인터뷰 결과에 따라 diff만 적용한다. 승인 게이트·git 통제 수준·병합에 쓸 저장소 사실 변경은 개인 승인 설정·manifest `git_policy`·`merge_policy`와 AGENTS.md Git 룰 문구만, 릴리스 방식 변경은 manifest `release_policy`만, 이슈 상태 전환 변경은 manifest `issue_policy`와 워크플로 본문의 이슈 도구 사실만, 팀 규칙 원본 변경은 manifest `team_rules`만 바꾼다(어댑터·러너는 런타임에 읽으므로 재생성하지 않는다). 테스트 정책 변경은 workflow 본문의 테스트 절차, test-engineer·testing.md, AGENTS.md 위임 규칙을 갱신하되, 기존 사용자 수정은 3번의 승인 필요 규칙을 따른다.
6. 변경 요약, 건너뛴 보호 파일, 다음 동기화에서 검토할 untracked 파일을 보고한다. 커밋/PR은 사용자 확인 후에만 한다. PR을 열면 브랜치 이름은 프로젝트 브랜치 규칙을 따르되 `harness-sync-<플러그인 버전>`으로 끝낸다(규칙이 없으면 `chore/harness-sync-<플러그인 버전>`) — 다음 자동 sync가 새 PR을 열 때 이 이름으로 아무도 손대지 않은 옛 sync PR을 찾아 닫고, 사람이 리뷰 중이면 새 sync를 띄우지 않는다.
7. **무인 sync (`--auto`)**: 정기 sweep(`scripts/harvest-auto.sh`, opt-in `HM_SYNC_AUTO=1`)이 기준 브랜치의 `harness_version`이 플러그인보다 낮은 저장소에서 띄운다. 답할 사람이 없으므로 아래를 지키고, 질문(AskUserQuestion)은 하지 않는다.
   - 현재 디렉토리는 worker가 `--base <branch>` 최신 커밋으로 만든 **작업 전용 worktree**(detached)다. 사용자 체크아웃이 아니다. 여기서 프로젝트 브랜치 규칙대로 `harness-sync-<플러그인 버전>`으로 끝나는 새 브랜치(규칙이 없으면 `chore/harness-sync-<플러그인 버전>`)를 따고, PR은 `<branch>`를 향한다. 이 디렉토리 밖은 편집할 수 없다.
   - 적용 전에 `$ROOT/scripts/open-pr.sh --check`로 PR을 열 수 있는지 확인한다. 실패하면 브랜치·push 없이 끝낸다(`outcome=left_for_user`).
   - 이전 시도가 남긴 결과가 있는지 먼저 본다: `git ls-remote --heads origin '<브랜치 접두>*'`에 같은 플러그인 버전의 sync 브랜치가 있으면 새 브랜치·PR을 만들지 않고 그 브랜치 이름을 보고하며 `outcome=left_for_user`로 끝낸다 — 시간 제한·예산 초과로 끝난 시도를 다시 돌릴 때 중복 PR을 막는다. 다른 플러그인 버전의 열린 sync PR은 건드리지 않는다 — 새 PR이 열리면 worker가 아무도 손대지 않은 옛 PR(세션에서 직접 연 sync PR 포함)을 닫고, 사람이 리뷰 중인 옛 PR이 있으면 애초에 이 실행을 띄우지 않는다. push는 새 브랜치에만 하고 기준 브랜치·force push는 하지 않는다.
   - **적용 범위는 `add`·`refresh`(상태 `unchanged`)뿐이다.** 승인 필요(`modified`·`untracked`)·보호 파일(AGENTS.md·docs·워크플로 본문)·`suggestions`·`orphaned`·`retired`·`stack_candidates`(켤 수 있는 stack — manifest `stacks`를 바꾸지 않고 `--reconfigure` 안내로 싣는다)·역할 agent `model` 드리프트·`docs-drift`·`workflow-contract` 결과는 **고치지 않고** PR 본문의 "사람 확인 필요" 표(파일 · 분류 · 제안)로 넘긴다. 삭제·통합 해제도 하지 않는다.
   - 스크립트 경로: 무인 worker는 `--scripts <dir>`로 공백 없는 고정 경로를 넘기고 그 경로만 허용한다. 이 값이 있으면 아래 `$ROOT/scripts/<이름>`을 모두 `<dir>/<이름>`으로 바꿔 부른다 — 설치 경로(`$ROOT`)는 버전·프로필로 바뀌고 공백이 들어갈 수 있어 허용 규칙에 일치하지 않는다.
   - 허용된 명령만 쓸 수 있다: `git`(일부), `jq`, `head`, `tail`, 플러그인 `scripts/*`. 스크립트는 `--scripts` 경로(없으면 `$ROOT/scripts`)를 실제 절대경로로 풀어 한 줄에 하나씩 호출한다 — `ROOT=...;` 변수 할당이나 다른 명령과의 조합은 권한 규칙에 매칭되지 않아 거부된다.
   - **적용 범위(`add`·`refresh`) 중 plan의 `mode:"copy"` 항목은 `.claude/` 안팎·파일 크기와 상관없이 `$ROOT/scripts/place-managed-file.sh --root . --path <경로> [--path <경로>]...`로 옮긴다.** 카탈로그가 정한 템플릿을 바이트 그대로 복사하고 실행 비트도 맞춘다. 그래프 JSON·러너(`*-driver.sh`)도 여기에 든다 — 보호 파일이 아니라 관리 생성물이다. 셸 복사는 허용 목록에 없고, 실행 스크립트를 Read 후 Write로 옮겨 적으면 틀어질 수 있으니 copy 항목을 손으로 옮기거나 "복사 수단이 없다"며 건너뛰지 않는다. 스크립트는 한 항목이라도 거부하면(종료 코드 2, 이유를 stderr에 출력) 그 호출의 어떤 파일도 쓰지 않는다. 거부된 항목은 "사람 확인 필요"로 넘기고, 그 항목을 빼고 다시 호출한다.
   - `mode:"render"` 항목(워크플로 진입점)도 같은 `place-managed-file.sh` 호출에 넣는다 — `render-managed-file.sh`가 템플릿에서 결정적으로 만든 결과를 쓰므로 직접 Write하지 않는다. 자동 병합(`auto-merge.sh`)은 이 결과와 바이트 같고, 기준 브랜치 manifest에 `renderer` 표시가 있는(또는 새로 생기는) render 파일만 통과시킨다. `first deterministic render needs a person`으로 거부된 진입점은 그 항목만 `--first-render`를 붙여 다시 호출하고, PR 본문 "사람 확인 필요" 표에 `첫 결정적 render — 지워지는 저장소 맞춤 줄 확인`으로 싣는다(자동 병합은 `render_first:`로 사람에게 넘긴다).
   - PR 본문 파일도 `.ai-harness-stage/`에 쓴다 — 데이터 디렉토리(`~/.ai-harness`)는 쓰기가 막혀 있다. 이 경로는 커밋하지 않으며 worktree와 함께 지워진다.
   - 적용 범위 중 하나라도 쓰지 못했으면 **일부 적용**이다. 쓴 파일만 `record --keep-version`으로 기록하고(`harness_version`을 올리지 않아야 다음 sync가 나머지를 다시 잡는다), PR 본문 "사람 확인 필요" 표에 못 쓴 파일과 이유를 싣고, `outcome=partial`로 끝낸다.
   - 적용한 관리 생성물만 `harness-sync-state.sh record`로 기록하고 `harness_version`을 갱신한 뒤 커밋·push하고, `$ROOT/scripts/open-pr.sh --title "<제목>" --body-file <본문> --base <branch>`로 **draft** PR을 연다. 본문 첫 줄에 `자동 sync(--auto) 결과 — 플러그인 <이전> → <현재>`를 밝힌다. `open-pr.sh`가 실패하면 방금 push한 원격 브랜치를 지우고 `outcome=left_for_user`로 끝낸다. 병합은 사람 몫이다.
   - 적용할 항목이 하나도 없으면 브랜치를 만들지 않고 `outcome=no-change`로 끝낸다.
   - 마지막 응답의 마지막 줄에 결과를 정확히 이 형식으로 남긴다 — worker가 이 줄로 실행 결과를 기록한다: `AI_HARNESS_SYNC_RESULT outcome=<improved|partial|no-change|left_for_user> artifact=<PR URL, 없으면 생략>`

## 7. Workspace 모드 — 여러 독립 저장소가 한 폴더에 있을 때

cwd가 git 저장소가 아니고 하위에 독립 git 저장소가 둘 이상이면 workspace다. 이 모드는 **라우팅 층만** 만든다 — 워크플로·페르소나·hook·settings는 만들지 않고, 멤버 저장소의 하네스는 한 바이트도 바꾸지 않는다. 모노레포(git 루트 하나)는 workspace가 아니라 단일 프로젝트다.

Claude Code는 시작 디렉토리의 `.claude/`를 로드하므로 workspace 세션은 그대로는 멤버의 슬래시 커맨드·페르소나·편집 가드를 쓰지 못한다. 멤버로 들어가는 방법은 셋이다(Claude Code 공식 문서 기준).

| 방법 | 멤버 커맨드·스킬·페르소나 | 멤버 settings의 hook·권한 | 비고 |
|---|---|---|---|
| 멤버 저장소에서 새 세션 (`claude` / `codex -C <member>`) | 로드 | 로드 | 구현 경로. workspace가 인계 프롬프트를 넘긴다 |
| `/cd <member>` (2.1.246+) | 로드 | 로드 | 구현 경로. 대화 유지. `CLAUDE_PROJECT_DIR`은 시작 디렉토리로 남는다 |
| `/add-dir <member>` (cwd 하위, 2.1.257+) | 로드 | **미로드** | 편집 가드가 없으므로 구현에는 쓰지 않는다 |

플러그인 hook(`scripts/member-edit-guard.sh`)은 시작 디렉토리와 무관하게 로드되므로, workspace 세션(서브에이전트 포함)이 하네스 멤버의 코드를 편집하려 하면 **멤버 워크플로를 읽었는지와 무관하게** 사용자 확인(`permissionDecision: ask`)을 띄운다. 사용자가 허용한 편집만 진행되고, 거부하면 멤버 세션으로 인계하라고 안내한다. 확인은 bypass 모드에서도 뜨고, 답할 사람이 없는 `-p` 실행은 거부된다. `HM_MEMBER_GUARD=block`이면 확인 없이 차단한다(하네스 문서·`.claude/` 등 설정은 통과, 멤버 안에서 연 세션은 멤버의 편집 가드가 맡는다). 워크플로를 읽어도 멤버의 hook·페르소나·권한은 workspace 세션에 로드되지 않기 때문이다. 그래서 workspace 세션은 여러 저장소를 훑어보거나 교차 변경을 조율하고 구현을 **인계**하는 용도이고, 한 저장소 안의 구현은 멤버 세션 또는 `/cd <member>`에서만 한다 — 이 안내를 workspace AGENTS.md 첫 줄에 쓴다.

### 7-1. 감지

```bash
$ROOT/scripts/workspace-scan.sh scan --root . --fetch            # 기본 depth 2
$ROOT/scripts/workspace-scan.sh scan --root . --fetch --depth 3  # 그룹 폴더가 더 깊을 때만
```

- `.git` **디렉터리**만 멤버 후보다. 서브모듈·worktree는 `.git`이 파일이라 제외되고 `node_modules` 아래는 내려가지 않는다.
- 멤버 `project_id`는 멤버 `harness.json`의 값을 우선하고, 없으면 origin 저장소명 → 폴더명 순으로 정한다(`project_id_for_cwd`와 같은 규칙). 출처는 `id_source`(`manifest` / `origin` / `path`)로 붙는다. `manifest`·`origin` 출처의 `project_id`가 여럿이면 한 저장소의 clone이므로 멤버 하나로 접고 나머지 경로를 `also_paths`에 둔다. `path` 출처(폴더명 폴백)는 identity가 아니라서 접지 않는다 — 무관한 `teamA/backend`·`teamB/backend`는 둘 다 멤버다. 다른 멤버 안에 중첩된 `.git`(커밋된 vendor clone 등)은 그 멤버의 일부로 보고 멤버로 잡지 않는다. 접은 뒤 멤버가 1개면 `candidate:false`다 — 같은 저장소의 worktree 폴더만 모인 곳은 workspace가 아니다.
- 멤버 하네스는 **원격 기준 브랜치**의 `harness.json`을 먼저 읽고, 원격에 없을 때만 작업 트리를 읽는다. 멤버 체크아웃은 각자 따로 pull 되어 자주 뒤처져 있으므로 작업 트리만 읽으면 원격에 이미 생긴 하네스를 `harness:false`로 기록한다. `--fetch`는 멤버마다 `git fetch origin`을 먼저 해 원격 추적 ref를 최신으로 맞춘다(워킹트리·브랜치는 건드리지 않고, 실패해도 계속한다) — scan·write 모두 기본으로 붙인다. 기준 브랜치는 추측하지 않는다: 기본은 멤버의 origin 기본 브랜치(`origin/HEAD`)이고, 멤버들이 기능을 통합 브랜치(`develop` 등)에 먼저 병합하고 기본 브랜치는 릴리스 때만 갱신하는 workspace면 `--base <branch>`로 지정한다. 지정한 값은 manifest `base_branch`에 남아 이후 scan이 이어 쓰고, 그 브랜치가 없는 멤버는 origin 기본 브랜치로 읽는다. 7-2 확인 때 멤버들의 브랜치 구성(git-flow 여부)을 보고 `--base`가 필요한지 사용자에게 함께 확인한다. 멤버마다 어디서 읽었는지(`manifest_ref`: `origin/<branch>` | `worktree`)와 기준 ref·뒤처진 커밋 수(`base_ref`·`behind`)가 붙으므로, 7-2 멤버 표에 `behind`가 큰 멤버를 함께 보인다(체크아웃 최신화는 Preflight ⑥ 조건에서만).
- 멤버마다 `harness:true|false`와 실측 정책(`level`·`test_policy`·`git_policy`·`edit_guard`·`harness_version`)이 붙는다. `harness:false`인 멤버는 그 저장소에 하네스가 없다는 표시이며, 이 시점에 init하지 않는다.

### 7-2. 확인

멤버 표(경로·project_id·하네스 유무·테스트 정책·git 정책·also_paths)를 보이고, `persona_shadows`가 비어 있지 않으면 **멤버 페르소나와 같은 이름의 사용자 전역 페르소나(`~/.claude/agents/`)** 목록을 경고로 함께 보인다 — workspace 세션의 `subagent_type` 위임은 멤버 쓰기 범위가 아니라 전역 페르소나로 간다. 해소는 사용자 선택이다(전역 이름 변경, 또는 멤버 코드 위임은 멤버 세션·`/cd`에서만).

그다음 AskUserQuestion으로 `workspace로 셋업` / `취소`를 받는다. workspace 수준 인터뷰는 **도구 통합**(Claude / Codex / 둘 다)과 **팀 규칙 원본**(2번 인터뷰 10번과 같은 질문 — `있음`이면 아래 write에 `--team-rules <source> [--team-rules-ref <ref>]`) 둘만 묻는다. 규모·테스트 정책·편집 가드는 멤버 각자의 것이므로 여기서 묻지 않는다.

### 7-3. 생성물

```
AGENTS.md                  # 라우팅 전용 진입점 (보호 파일)
CLAUDE.md                  # "@AGENTS.md" — Claude 또는 둘 다를 선택했을 때만
.ai-harness/
  workspace.json           # 매니페스트. harness.json과 파일명이 달라 단일 프로젝트와 섞이지 않는다
```

매니페스트는 손으로 쓰지 않고 스크립트로 기록한다. 생략한 값은 기존 manifest에서 유지되고 `harness_version`은 현재 플러그인 버전으로 찍힌다. 첫 기록은 `candidate:true`일 때만 되고 git 저장소 안에서는 거부된다. 기존 manifest의 재기록(7-6)은 멤버가 줄어도 허용된다.

```bash
$ROOT/scripts/workspace-scan.sh write --root . --fetch --workspace-id <폴더명 또는 사용자 확인 ID> --integrations claude [--team-rules <source> [--team-rules-ref <ref>]]
```

`--team-rules`를 생략하면 기존 manifest의 `team_rules`가 유지된다.

`managed_files`는 없다. AGENTS.md·CLAUDE.md는 보호 파일이고 그 외 관리 생성물이 없으므로 `harness-sync-state.sh`를 거치지 않는다. 계측은 workspace 세션을 `workspace_id`로 귀속한다(`project_id_for_cwd`가 `workspace.json`을 git 판정보다 먼저 본다). 멤버별 편집 귀속은 후속 버전에서 다룬다.

### 7-4. AGENTS.md 구성

- **첫 줄 안내**: 위 진입 방법 표와 쓰임새(훑어보기·교차 조율·인계용. workspace 세션은 멤버 코드를 구현하지 않고, 구현은 멤버 세션 또는 `/cd <member>`에서만 한다).
- **Preflight**: ① 작업 대상 파일에서 위로 올라가 `.ai-harness/harness.json`이 있는 git root(`git -C <dir> rev-parse --show-toplevel`)로 멤버를 정한다 — 경로 첫 세그먼트는 `worktrees/<이슈>/<member>` 같은 worktree 배치에서 틀린다. ② 그 멤버의 `AGENTS.md`를 Read한다. ③ 멤버 코드를 바꾸는 작업이면 **인계**한다. workspace 세션은 이슈 상태 전환·브랜치/worktree 준비·인계 프롬프트 작성까지만 하고, 인계 프롬프트에 이슈·범위·base 브랜치·이미 정한 결정·진행 방식을 담는다. 진행 방식의 **첫 지시**는 멤버 워크플로 파일(`.ai-harness/workflows/<name>.md`)을 Read 하고 그 그래프대로 진행하라는 것이다(예: "먼저 `.ai-harness/workflows/implement-feature.md` 를 Read 하고 그 그래프대로 진행한다"). 멤버에 러너가 있으면 러너 시작 명령(`bash .ai-harness/workflows/workflow-driver.sh start --workflow feature|bug-fix|review|investigate --request "<요청>"`)도 함께 적는다. 실행 중인 러너를 멈출 때는 `bash .ai-harness/workflows/workflow-driver.sh stop [--run <id>]`만 쓰고 `pkill`·`killall`·`pgrep -f` 같은 패턴 kill로 러너·에이전트 프로세스를 끄지 말라고도 적는다 — 같은 패턴에 다른 런·세션이 걸린다. 러너를 세션과 분리해(nohup 등) 띄웠으면 끝을 `workflow-driver.sh wait [--run <id>]`로 기다리고(도구의 백그라운드 실행으로 돌려 완료 알림을 받는다) `pgrep -f`·명령줄 패턴으로 기다리지 말라고도 적는다 — 감시 명령 자신과 다른 실행이 같은 패턴에 걸린다. 멈춘 런(stopped)과 밖에서 끊긴 런(stale)은 `status`에 보이고 `resume`으로 잇는다. 워크플로 이름만 적으면 범위·결정이 다 주어진 인계를 받은 멤버 세션이 할 일이 정해졌다고 보고 Preflight 의 워크플로 선택을 건너뛴다 — 본문·그래프를 읽지 않아 게이트·리뷰 루프가 빠진다. 그다음 멤버 디렉토리(또는 그 worktree)에서 새 세션을 열어 프롬프트를 넘기거나 사용자에게 `/cd <member>`를 요청하고, 구현은 거기서 한다. 새 세션은 **완료를 알 수 있게** 연다. 기본은 Claude Code 백그라운드 세션이다: 멤버 디렉토리(또는 그 worktree)에서 `claude --bg -n <인계 이름> "<인계>"`로 띄운다. 인계 이름은 겹치지 않게 `<이슈 키>-<member>`처럼 짓는다. 권한 모드는 조율 세션과 맞춘다(bypass면 `--dangerously-skip-permissions`, 아니면 `--permission-mode <같은 모드>`, 모르면 사용자에게 묻는다) — 모드가 다르면 세션 간 메시지가 상대 쪽 사용자 승인 대기로 붙잡혔다가 만료된다. 승인을 묻는 모드(default)면 worker 도 승인 창에서 멈추므로, 사용자에게 `claude attach <id>`로 승인하라고 알린다. 멤버 cwd에서 뜨므로 멤버의 AGENTS.md·hook·페르소나·권한이 로드되고, 조율 세션과 따로 살아 있어 사용자가 `claude agents`·`claude attach <id>`로 보고 끼어들 수 있다. 인계 프롬프트에 조율 세션 이름(`ListAgents` 머리글의 "This session is <이름>")을 적고, 막히면 `SendMessage`로 그 세션에 묻고 끝나면 결과·PR 링크·원격 CI 상태를 보내라고 지시한다. **승인은 기본으로 workspace 대화에서 받는다**: 인계 프롬프트에 "러너가 승인 대기(Brief)에 닿으면 터미널에서 기다리지 말고 Brief 경로·요약·확인이 필요한 점을 조율 세션에 보내고 답을 기다린다"를 적는다(러너도 workspace 안 멤버 실행이면 같은 안내를 찍는다). 조율 세션은 Brief를 받으면 사용자에게 요약을 보여 주고 workspace 대화에 `승인 <멤버 폴더 이름>`(worktree면 그 폴더 이름)을 직접 입력해 달라고 한다 — 러너는 사람이 친 메시지만 승인으로 인정하므로(세션 간 메시지·`AskUserQuestion` 답은 아니다) 조율 세션이 대신 승인하지 않는다. 멤버 이름이 없는 "승인"은 여러 멤버가 기다릴 때 어느 Brief인지 알 수 없어 인정되지 않는다. 입력되면 worker 에 `resume`을, 바꿀 점이면 그 내용으로 `revise --feedback`을 하라고 보낸다. 승인 없이 끝까지 돌리고 싶은 멤버는 사용자가 Harness Board 설정(저장소별 승인 "자동 통과", `HM_APPROVAL_REPOS`)에서 고른다 — 에이전트가 인계 때 바꾸지 않는다. 띄운 뒤 `SendMessage`(to: 인계 이름, `notify_when_idle: true`, 메시지 없이 — 구독만 하고 worker 를 방해하지 않는다)로 턴 종료 알림을 구독하고 턴을 끝내 기다린다. `ListAgents`·`SendMessage`가 목록에 없으면 deferred 도구이니 `ToolSearch`로 불러온다. 알림은 worker 가 **턴을 끝낼 때마다** 한 번 오며 완료를 뜻하지 않는다 — 하위 에이전트를 기다리려고 턴을 끝내도 온다. 알림 요약·worker 의 메시지·대화 기록(`claude agents --json --all`이 주는 `sessionId`·`state`(`working`/`done`))으로 끝났는지 판단하고, 아니면 질문에 답하거나 다시 구독한다. heartbeat·ack 가 없으므로 중간 보고는 사용자에게 의미 있는 변화(완료·실패·질문·멈춤)만 전한다. 띄운 뒤 1~2분이 지나도 대화 기록이 생기지 않고 `working`에 머물면 백그라운드 서비스가 낡은 상태일 수 있으니 `claude respawn <id>`로 그 세션만 재시작한다(`--all`은 사용자의 다른 백그라운드 세션까지 재시작하므로 쓰지 않는다). 그래도 기록이 안 생기거나 `claude --bg`·`SendMessage`를 쓸 수 없는 환경이면 아래 완료 파일 방식으로 넘어간다. 끝나면 `claude stop <id>`로 정리한다. Codex 멤버는 새 터미널 탭에서 `codex -C <member> "<인계>"`로 띄우고 아래 완료 파일 방식으로 기다린다. 사용자가 Orca 감독을 요청했거나 재시도·의존 관계 관리가 필요하면 Orca 감독 디스패치를 쓴다(`orca orchestration run-create` → `orca orchestration worker-start --spec "<인계>" --worktree path:<member 또는 worktree> --agent claude|codex` → `orca orchestration check --wait --types worker_done,escalation,question`. 버전에 맞는 사용법은 `orca skills get orchestration`). 이 대기는 heartbeat 에도 반환되므로 heartbeat 면 다시 걸고, heartbeat 를 진행 신호로 보지 않는다 — worker 가 하위 에이전트를 기다리며 멈춰도 heartbeat 는 계속 온다. heartbeat 만 든 batch 는 사용자에게 보고하지 않고 ack 한 뒤 다시 건다. 대기 중 10~15분마다 `orca terminal read` 로 worker 터미널 출력이 바뀌었는지 보고, 그대로면 `orca terminal send --text "<상태 보고·진행 지시>" --enter` 로 깨운다(`orchestration send` 는 유휴 세션을 깨우지 않는다). 대기 상한(타임아웃)만 믿고 다시 거는 것을 반복하지 않는다. Codex 멤버, Codex 조율 세션, 또는 위 백그라운드 세션을 쓸 수 없으면 인계 프롬프트 끝에 **완료 파일**을 지시한다: 성공·실패와 무관하게 끝날 때 workspace의 `.ai-harness/handoffs/<인계 이름>.done.md`(절대 경로로 적는다)에 결과·PR 링크·원격 CI 상태를 쓰게 하고, workspace 세션은 그 파일이 생길 때까지 기다린다. 이 경로는 worker 가 조율 세션에 메시지를 보낼 수 없으므로 승인 대기는 아래 헬퍼의 `awaiting_input`으로 알아채고 위와 같이 사용자에게 `승인 <멤버>`를 받는다. 파일만 보는 대기 루프(`[ -f <done> ]` 폴링)는 쓰지 않는다 — 멤버가 승인·질문(특히 `approval: human` 멤버의 brief 승인 게이트)에서 멈춰도 알림이 오지 않는다. 플러그인의 `scripts/wait-delegation.sh --done <완료 파일> --terminal <멤버 터미널 전체 handle> --close`를 백그라운드로 걸어 기다린다: 완료 파일·입력 대기(`awaiting_input`)·화면 정체(`stalled`)·터미널 종료·handle 불가 중 하나면 바로 끝나고 이유와 마지막 화면을 찍으므로, `awaiting_input`이면 사용자에게 바로 승인·답이 필요하다고 알린다. **끝난 멤버 탭은 닫는다** — 대화형 세션은 일이 끝나도 입력 대기로 남아 세션당 수백 MB를 쥐고, 쌓이면 메모리가 바닥난다. `--close`는 완료 뒤 완료 파일이 최종값인지(미확인·진행 중·`user_decision`이면 두고), 화면이 일하는 중·질문 중이 아닌지 확인하고 닫은 뒤 `closed=yes|no`와 이유를 찍는다. `closed=no`면 이유대로 처리한다(`done_file_pending`·`busy`는 다시 걸고, `user_decision`·`awaiting_input`은 사용자에게 그 탭을 알린다). 사용자가 그 탭에서 이어 갈 일이 있으면 `--close`를 빼고, 대화는 `claude --resume`으로 다시 열 수 있다고 알린다. 닫기는 문서 규칙이 아니라 이 옵션으로 한다 — 며칠 켜 둔 조율 세션은 세션 시작 뒤에 AGENTS.md에 추가된 규칙을 읽지 못한다. handle 은 `orca agent launch`·`orca terminal list`가 준 전체 ID(`term_<uuid>`)를 그대로 적는다 — 짧은 접두어는 `terminal_handle_stale`로 읽기에 실패한다. 기다리는 쪽은 workspace 세션이다 — 대기가 타임아웃으로 끝나면 결과를 받을 때까지 다시 건다. 이 장치 없이 사용자에게 "끝나면 알려 주겠다"고 하지 않는다. 걸 수 없으면 완료를 자동으로 알 수 없다고 말하고 확인 방법(터미널·PR)을 알려 준다. 인계 세션의 완료는 PR을 연 시점이 아니라 원격 PR CI 결과까지다(멤버 워크플로의 publish 이후 단계) — 완료 신호·파일의 CI 상태가 미확인이면 사용자에게도 미확인으로 전한다. **멤버 워크플로를 읽었다고 workspace 세션 구현이 허용되지 않는다** — 읽어도 멤버의 hook·페르소나·권한은 로드되지 않는다. 멤버 세션을 열 방법이 없으면 구현하지 말고 사용자에게 `/cd`나 새 세션을 요청하고 멈춘다. ④ workspace 세션에서 `subagent_type: developer` 같은 위임은 멤버 페르소나가 아니라 **같은 이름의 사용자 전역 페르소나(`~/.claude/agents/`)로 갈 수 있다** — 멤버 쓰기 범위가 적용되지 않는다. 서브에이전트(`general-purpose` 포함)도 workspace 세션과 같은 판정이므로 멤버 코드를 바꾸는 위임은 하지 않고 ③대로 인계한다. 조사·읽기 위임은 그대로 할 수 있다. ⑤ 각 멤버의 `git worktree list --porcelain` 결과 중 링크된 worktree(`git -C <worktree> rev-parse --absolute-git-dir`이 `--git-common-dir`과 다름)만 대상으로 한다 — 첫 항목인 멤버 원본 체크아웃은 그 브랜치의 PR이 `MERGED`여도 지우지 않는다. 그중 `claude agents --json --all`·`orca worktree ps --json`으로 확인해 현재 workspace 세션이나 다른 살아 있는 세션이 쓰지 않는 worktree만 살핀다. PR 호스트에서 해당 브랜치의 PR이 `MERGED`임을 확인하고, 실행 직전에 `git -C <worktree> status --porcelain`이 비어 있으며 `git -C <worktree> log HEAD --not --remotes`(즉 `git log HEAD --not --remotes`)도 비어 있고 중첩 clone(`.git`)이 없을 때만 정리한다. Orca가 있으면 `orca worktree rm --delete-branch --worktree path:<worktree> --json`, 없으면 `git worktree remove <worktree>` 뒤 `git -C <repo> branch -d <branch>`를 쓴다. 조건을 확인할 수 없거나 하나라도 맞지 않으면 그대로 두고 이유를 기록한다. `-f`·`-D`를 쓰지 않는다. ⑥ 멤버 코드로 "현재 상태"(버전·설계·존재 여부)를 판정하기 전 `git -C <member> fetch origin` 후 `git -C <member> rev-list --count HEAD..origin/<base>`로 비교하고, 뒤처져 있으면 기본으로 `git -C <member> show origin/<base>:<path>`로 읽는다(워킹트리를 건드리지 않는다). 체크아웃 자체를 최신화(`pull --ff-only`)하는 건 `git -C <member> status --porcelain`이 비어 있고 로컬 브랜치가 origin과 diverge하지 않았을 때만 한다 — 사용자가 작업 중인 체크아웃일 수 있다. `<base>`는 멤버 AGENTS.md의 기준 브랜치 규칙을 따르고, AGENTS.md가 없으면 `git -C <member> symbolic-ref --short refs/remotes/origin/HEAD`의 기본 브랜치를 쓴다. 멤버 체크아웃은 각자 따로 pull 되어 자주 stale이고, workspace 세션은 여러 멤버를 한꺼번에 훑으므로 삭제된 브랜치·옛 코드를 현재로 오판하기 쉽다.
- **멤버 표**: 경로 · project_id · 하네스 유무 · 테스트 정책 · git 정책. `harness:false` 멤버는 "해당 저장소에서 `/harness-init` 권장"으로 표기한다.
- **교차 작업 규칙**: 멤버 둘 이상을 건드릴 때 멤버별 별도 브랜치·PR, 컨벤션은 각 멤버 것만 적용(섞지 않음), 공유 계약(API 스키마·이벤트 포맷) 변경은 제공자 → 소비자 순서, 완료 보고는 멤버별 검증 결과를 분리.
- **Hard constraints**: 틀만 비워 둔다. 단일 하네스와 같이 `/harvest`가 채운다.
- **Quick Commands**: 멤버별 빌드·테스트 명령을 `(cd <member> && ...)` 형태로. 멤버 AGENTS.md의 실측 명령을 복사하고 없으면 비운다.

### 7-5. 멤버 init 후속 단계 (opt-in)

생성물을 쓴 뒤 `harness:false` 멤버가 있으면 AskUserQuestion(multiSelect)으로 **지금 init할 멤버**를 고르게 한다. 기본값은 전부 해제다 — 다른 팀 저장소에 합의 없이 하네스를 심는 일을 막는다. 고르지 않은 멤버는 표기만 남긴다.

1. 선택된 멤버를 **한 번에 하나씩** 처리한다. 1~5번 절차를 그대로 쓰되 모든 경로를 멤버 루트 기준으로 둔다 — 분석은 `git -C <member>`·`<member>/package.json`처럼 경로를 명시하고, 기록은 `harness-sync-state.sh record --root <member>`로 한다.
2. 인터뷰는 첫 멤버에서 2번의 전체 항목을 묻고, 두 번째 멤버부터는 앞 멤버의 답을 기본값으로 보여 **"같음 / 다르게 답함"** 하나만 묻는다. 실측이 기본값과 모순되면(앞 멤버는 TDD인데 이 멤버는 테스트 0개 등) 2번의 경고 규칙대로 지적한다.
3. 멤버 하나가 끝나면 생성 파일 목록과 실측 근거를 보고하고 커밋 여부를 확인한 뒤 다음 멤버로 간다. 저장소마다 브랜치·PR이 따로이므로 한 멤버를 끝내기 전에 다음 멤버 파일을 만들지 않는다.
4. 선택이 3개를 넘으면 앞의 3개만 처리하고 나머지는 "각 저장소에서 `/harness-init`"으로 안내한다. 상위 세션 컨텍스트 보호가 목적이다. 실측 분석은 Explore 서브에이전트에 위임할 수 있지만 인터뷰는 서브에이전트가 사용자에게 질문할 수 없어 메인 세션에서 한다.
5. 모두 끝나면 `workspace-scan.sh write --root . --fetch`로 매니페스트를 다시 기록하고(멤버가 `harness:true`와 실측 정책으로 바뀐다), AGENTS.md 멤버 표는 diff를 보여 **승인 후에만** 편집한다.

### 7-6. 기존 workspace: 동기화

`scan`은 기존 `workspace.json`이 있으면 `diff`를 함께 낸다 — `added`(새 멤버 폴더), `removed`(사라진 멤버), `changed`(멤버의 하네스 유무·정책이 바뀜).

- `--sync`만 있으면 표만 보이고 파일·manifest를 바꾸지 않는다.
- scan은 `--fetch`로 돌린다 — 없으면 원격 추적 ref가 낡아 `changed`를 놓친다.
- `--sync --apply`: `added`·`changed`는 `workspace-scan.sh write --root . --fetch`로 manifest를 갱신한다. `removed`는 멤버 목록을 보이고 **사용자 확인 후에만** write한다(폴더가 잠시 없는 것일 수 있다). AGENTS.md 멤버 표·Quick Commands는 보호 파일이므로 diff를 제안하고 승인 후 편집한다.
- 기존 AGENTS.md Preflight에 7-4의 단계가 빠져 있거나 낡았으면(예: 이전 버전으로 만든 workspace에 Preflight ⑥ 멤버 최신 여부 확인이 없음, 병합된 worktree 정리 단계가 없음, 첫 줄·①③④가 "cwd의 `.claude/`만 로드하므로 해결 불가"·"경로 첫 세그먼트" 기준, ③④에 "옮길 수 없으면 워크플로를 직접 읽고 따른다"·"`general-purpose` 프롬프트에 인라인" 탈출구가 남음, ③이 새 세션을 띄우기만 하고 완료 신호(백그라운드 세션 알림·감독 디스패치·완료 파일)를 기다리지 않음, ③이 `claude --bg` 백그라운드 세션 없이 Orca 감독 디스패치를 기본 경로로 둠, ③ 인계 프롬프트에 멤버 워크플로 파일 Read 지시가 없음, ③에 승인 대기를 조율 세션에 보내 사용자가 workspace 대화에서 `승인 <멤버>`로 답하는 안내가 없음, ③의 완료 파일 방식이 `wait-delegation.sh` 없이 파일만 기다림, ③이 끝난 멤버 탭을 닫지 않음 — `wait-delegation.sh`에 `--close`가 없음) 같은 방식으로 diff를 제안하고 승인 후 반영한다. 사용자가 손으로 고친 문구는 덮어쓰지 않는다.
- `persona_shadows`는 7-2와 같이 경고로 보인다.
- 멤버 저장소 자체의 동기화는 여기서 하지 않는다. 각 멤버에서 `/harness-init --sync`를 안내한다.
