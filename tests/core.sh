#!/usr/bin/env bash
# 회귀 테스트 — 프로젝트 ID·workspace 모드·문서 drift·워크플로 계약·플러그인 메타데이터
# 실행: bash tests/run.sh core
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
make_project_repo

assert_eq "service" "$(project_id_for_cwd "$PROJECT_REPO")" "origin project id"
assert_eq "service" "$(project_id_for_cwd "$PROJECT_WORKTREE")" "worktree project id"
assert_eq "acme-agent" "$(project_id_for_cwd "/tmp/workspaces/acme-agent/NJ-290")" "missing worktree fallback"
assert_eq "acme-agent" "$(project_id_for_cwd "/gone/workspaces/acme-agent/feature-NJ-612")" "branch-type worktree name uses the repo dir"
assert_eq "acme-talent-pool" "$(project_id_for_cwd "/gone/workspaces/acme-talent-pool/NJ-1866-embedding")" "issue-key worktree name uses the repo dir"
assert_eq "NJ-2299" "$(project_id_for_cwd "/gone/repositories/worktrees/NJ-2299")" "worktree container is not a project name"
assert_eq "acme-agent" "$(project_id_for_cwd "/gone/workspaces/x/feature-NJ-612" "https://github.com/acme/acme-agent.git")" "recorded repo URL beats path heuristics"
NFD_NAME="$(printf '\xe1\x84\x92\xe1\x85\xa1\xe1\x86\xa8\xe1\x84\x80\xe1\x85\xad')"
NFC_NAME="$(printf '\xed\x95\x99\xea\xb5\x90')"
assert_eq "$NFC_NAME" "$(project_id_for_cwd "/gone/$NFD_NAME")" "NFD path name normalizes to NFC"
assert_eq "$NFC_NAME" "$(project_id_for_cwd "/gone/$NFC_NAME")" "NFC path name is unchanged"
# 지워진 Orca 이슈 worktree(<repo>/<숫자>-<슬러그>)는 부모 폴더(저장소명)로 귀속한다(#1192).
assert_eq "ai-harness" "$(project_id_for_cwd "/gone/workspaces/ai-harness/1040-ai-harness")" "deleted Orca worktree <repo>/<n>-<repo> uses the repo dir"
assert_eq "acme" "$(project_id_for_cwd "/gone/x/acme/1040-fix-thing")" "deleted Orca worktree <repo>/<n>-<slug> uses the repo dir"
assert_eq "1040-x" "$(project_id_for_cwd "/gone/worktrees/1040-x")" "a container parent keeps the numbered leaf"
assert_eq "123" "$(project_id_for_cwd "/gone/acme/123")" "a bare number leaf is not an Orca worktree"
mkdir -p "$TEST_TMP/projects/2024-notes"
assert_eq "2024-notes" "$(project_id_for_cwd "$TEST_TMP/projects/2024-notes")" "a live non-git numbered folder keeps its own name"
assert_eq "acme" "$(project_id_for_cwd "/gone/cache/ai-harness/worktrees/issue-p-acme-1797258841-1")" "auto clone decoding still wins over the Orca rule"
pass "stable project IDs"

# workspace 모드: 여러 독립 git 저장소가 한 폴더에 있으면 라우팅 층만 만든다.
WS_ROOT="$TEST_TMP/ws"
mkdir -p "$WS_ROOT"
make_repo "$WS_ROOT/api" git@github.com:acme/acme-api.git
make_repo "$WS_ROOT/web"
make_repo "$WS_ROOT/api-clone" git@github.com:acme/acme-api.git
make_repo "$WS_ROOT/group/batch" git@github.com:acme/acme-batch.git
mkdir -p "$WS_ROOT/api/.ai-harness" "$WS_ROOT/api/node_modules/dep"
git -C "$WS_ROOT/api/node_modules/dep" init -q
jq -n '{project_id:"acme-api", level:"standard", test_policy:"tdd", git_policy:"pr-only", edit_guard:true}' > "$WS_ROOT/api/.ai-harness/harness.json"
git -C "$PROJECT_REPO" worktree add -q -b ws-linked "$WS_ROOT/service-wt-1"
mkdir -p "$WS_ROOT/api/.claude/agents" "$TEST_TMP/user-agents"
touch "$WS_ROOT/api/.claude/agents/developer.md" "$WS_ROOT/api/.claude/agents/reviewer.md" "$TEST_TMP/user-agents/developer.md"
WS_SCAN="$(HM_USER_AGENTS_DIR="$TEST_TMP/user-agents" "$ROOT/scripts/workspace-scan.sh" scan --root "$WS_ROOT")"
assert_eq "api:developer" "$(jq -r '.persona_shadows[] | "\(.member):\(.personas | join(","))"' <<<"$WS_SCAN")" "member personas shadowed by same-named user personas are reported"
assert_eq "false" "$(jq -r '.root_is_git' <<<"$WS_SCAN")" "workspace root is not a git repo"
assert_eq "true" "$(jq -r '.candidate' <<<"$WS_SCAN")" "two independent repos make a workspace candidate"
assert_eq "api group/batch web" "$(jq -r '[.members[].path] | sort | join(" ")' <<<"$WS_SCAN")" "members deduplicate clones, skip .git files and node_modules"
assert_eq "api-clone" "$(jq -r '.members[] | select(.path=="api") | .also_paths | join(",")' <<<"$WS_SCAN")" "clone of the same repo is folded into one member"
assert_eq "acme-api true tdd" "$(jq -r '.members[] | select(.path=="api") | "\(.project_id) \(.harness) \(.test_policy)"' <<<"$WS_SCAN")" "member with harness reports its manifest policy"
assert_eq "web false" "$(jq -r '.members[] | select(.path=="web") | "\(.project_id) \(.harness)"' <<<"$WS_SCAN")" "member without harness is marked, not initialized"
assert_eq "api web" "$(jq -r '[.members[].path] | sort | join(" ")' <<<"$("$ROOT/scripts/workspace-scan.sh" scan --root "$WS_ROOT" --depth 1)")" "depth 1 stops before group folders"
assert_eq "false" "$(jq -r '.candidate' <<<"$("$ROOT/scripts/workspace-scan.sh" scan --root "$PROJECT_REPO")")" "a single git repo is never a workspace candidate"
WT_ONLY="$TEST_TMP/wt-only"
mkdir -p "$WT_ONLY"
git -C "$PROJECT_REPO" worktree add -q -b wt-only-a "$WT_ONLY/service-wt-2"
git -C "$PROJECT_REPO" worktree add -q -b wt-only-b "$WT_ONLY/service-wt-3"
assert_eq "false 0" "$(jq -r '"\(.candidate) \(.members|length)"' <<<"$("$ROOT/scripts/workspace-scan.sh" scan --root "$WT_ONLY")")" "worktree-only folder is not proposed as a workspace"
assert_eq "[]" "$(workspace_members_for_cwd "$WS_ROOT")" "no manifest means no members"
"$ROOT/scripts/workspace-scan.sh" write --root "$WS_ROOT" --workspace-id acme --integrations claude --version 0.22.0 >/dev/null
WS_MANIFEST="$WS_ROOT/.ai-harness/workspace.json"
assert_file "$WS_MANIFEST"
assert_eq "workspace acme claude 0.22.0" "$(jq -r '"\(.kind) \(.workspace_id) \(.integrations|join(",")) \(.harness_version)"' "$WS_MANIFEST")" "workspace manifest records identity"
assert_eq "null" "$(jq -r '.managed_files' "$WS_MANIFEST")" "workspace manifest has no managed files"
assert_eq "acme" "$(project_id_for_cwd "$WS_ROOT")" "workspace root resolves to workspace_id instead of the folder heuristic"
assert_eq "acme-api" "$(project_id_for_cwd "$WS_ROOT/api")" "member cwd still resolves to its own project"
assert_eq "$WS_ROOT/api acme-api" "$(workspace_members_for_cwd "$WS_ROOT" | jq -r '.[] | select(.project_id=="acme-api") | "\(.path) \(.project_id)"')" "members resolve to absolute paths"
if "$ROOT/scripts/workspace-scan.sh" write --root "$PROJECT_REPO" --workspace-id nope >/dev/null 2>&1; then
  fail "write must refuse a git repo root"
fi
if "$ROOT/scripts/workspace-scan.sh" write --root "$WT_ONLY" --workspace-id nope >/dev/null 2>&1; then
  fail "write must refuse to create a manifest without two independent repos"
fi
# origin도 manifest도 없는 무관한 두 저장소는 폴더명이 같아도 하나로 접히지 않는다.
SAME_LEAF="$TEST_TMP/same-leaf"
make_repo "$SAME_LEAF/teamA/backend"
make_repo "$SAME_LEAF/teamB/backend"
SAME_LEAF_SCAN="$("$ROOT/scripts/workspace-scan.sh" scan --root "$SAME_LEAF")"
assert_eq "true 2" "$(jq -r '"\(.candidate) \(.members|length)"' <<<"$SAME_LEAF_SCAN")" "folder-name fallback ids never fold unrelated repos"
assert_eq "path path" "$(jq -r '[.members[].id_source] | join(" ")' <<<"$SAME_LEAF_SCAN")" "fallback ids are labeled as path-derived"
assert_eq "manifest origin" "$(jq -r '[(.members[] | select(.path=="api") | .id_source), (.members[] | select(.path=="group/batch") | .id_source)] | join(" ")' <<<"$WS_SCAN")" "manifest and origin ids are labeled by source"
# 멤버 안에 중첩된 .git은 그 멤버의 일부다. 단일 저장소가 workspace로 오판되면 안 된다.
NESTED="$TEST_TMP/nested"
make_repo "$NESTED/outer" git@github.com:acme/outer.git
make_repo "$NESTED/outer/vendor/lib" git@github.com:vendor/lib.git
assert_eq "false 1 outer" "$(jq -r '"\(.candidate) \(.members|length) \(.members[0].path)"' <<<"$("$ROOT/scripts/workspace-scan.sh" scan --root "$NESTED" --depth 3)")" "a .git nested inside a member is not a separate member"
# 멤버 체크아웃이 뒤처져 있어도 원격 기준 브랜치의 하네스를 읽는다. 워킹트리는 건드리지 않는다.
# 기준 브랜치는 추측하지 않는다: 기본은 origin/HEAD, 통합 브랜치는 --base로 지정하고 manifest에 남는다.
STALE_WS="$TEST_TMP/stale-ws"
git init -q --bare "$TEST_TMP/stale-remote.git"
git -C "$TEST_TMP/stale-remote.git" symbolic-ref HEAD refs/heads/main
make_repo "$STALE_WS/front" "$TEST_TMP/stale-remote.git"
git -C "$STALE_WS/front" push -q origin HEAD:refs/heads/main HEAD:refs/heads/develop
STALE_PUSHER="$TEST_TMP/stale-pusher"
git clone -q -b develop "$TEST_TMP/stale-remote.git" "$STALE_PUSHER"
mkdir -p "$STALE_PUSHER/.ai-harness"
jq -n '{project_id:"acme-front", level:"standard", test_policy:"tdd", git_policy:"pr-only", edit_guard:false, harness_version:"0.45.0"}' > "$STALE_PUSHER/.ai-harness/harness.json"
git -C "$STALE_PUSHER" -c user.email=t@e -c user.name=t add .ai-harness
git -C "$STALE_PUSHER" -c user.email=t@e -c user.name=t commit -q -m harness
git -C "$STALE_PUSHER" push -q origin develop
make_repo "$STALE_WS/back"
assert_eq "false" "$(jq -r '.members[] | select(.path=="front") | .harness' <<<"$("$ROOT/scripts/workspace-scan.sh" scan --root "$STALE_WS")")" "without fetch the stale remote-tracking refs have no harness"
assert_eq "false origin/main" "$(jq -r '.members[] | select(.path=="front") | "\(.harness) \(.base_ref)"' <<<"$("$ROOT/scripts/workspace-scan.sh" scan --root "$STALE_WS" --fetch)")" "by default the base is the origin default branch, not a guessed develop"
STALE_SCAN="$("$ROOT/scripts/workspace-scan.sh" scan --root "$STALE_WS" --fetch --base develop)"
assert_eq "acme-front true origin/develop origin/develop 1 0.45.0" "$(jq -r '.members[] | select(.path=="front") | "\(.project_id) \(.harness) \(.manifest_ref) \(.base_ref) \(.behind) \(.harness_version)"' <<<"$STALE_SCAN")" "a stale member checkout reports the harness on the named base branch"
[[ ! -e "$STALE_WS/front/.ai-harness" ]] || fail "scan must not touch the member working tree"
assert_eq "worktree null" "$(jq -r '.members[] | select(.path=="api") | "\(.manifest_ref) \(.base_ref)"' <<<"$WS_SCAN")" "a member without a remote base falls back to its working tree manifest"
"$ROOT/scripts/workspace-scan.sh" write --root "$STALE_WS" --fetch --base develop --workspace-id stale >/dev/null
assert_eq "develop" "$(jq -r '.base_branch' "$STALE_WS/.ai-harness/workspace.json")" "the named base branch is kept in the manifest"
assert_eq "true origin/develop" "$(jq -r '.members[] | select(.path=="front") | "\(.harness) \(.base_ref)"' <<<"$("$ROOT/scripts/workspace-scan.sh" scan --root "$STALE_WS")")" "a rescan reuses the manifest base branch"
if "$ROOT/scripts/workspace-scan.sh" scan --root "$STALE_WS" --base 'bad..ref' >/dev/null 2>&1; then
  fail "an invalid base branch must be rejected"
fi
pass "workspace mode detection"

# 멤버 저장소 종류(kind)가 scan·manifest에 남아야 workspace AGENTS.md가 기획 저장소 라우팅을 조건부로 쓸 수 있다(#1284).
KIND_WS="$TEST_TMP/kind-ws"
make_repo "$KIND_WS/plan"
make_repo "$KIND_WS/svc"
make_repo "$KIND_WS/raw"
mkdir -p "$KIND_WS/plan/.ai-harness" "$KIND_WS/svc/.ai-harness"
jq -n '{kind:"product", project_id:"acme-plan"}' > "$KIND_WS/plan/.ai-harness/harness.json"
jq -n '{project_id:"acme-svc", test_policy:"tdd"}' > "$KIND_WS/svc/.ai-harness/harness.json"
KIND_SCAN="$("$ROOT/scripts/workspace-scan.sh" scan --root "$KIND_WS")"
assert_eq "plan:product raw:none svc:code" "$(jq -r '[.members[] | "\(.path):\(if has("kind") then .kind else "none" end)"] | join(" ")' <<<"$KIND_SCAN")" "members carry kind, defaulting to code; members without a harness have none"
"$ROOT/scripts/workspace-scan.sh" write --root "$KIND_WS" --workspace-id kind >/dev/null
assert_eq "plan:product svc:code" "$(jq -r '[.members[] | select(.harness) | "\(.path):\(.kind)"] | join(" ")' "$KIND_WS/.ai-harness/workspace.json")" "written workspace manifest keeps member kind"
pass "workspace scan records member kind (#1284)"

# kind가 없던 기존 workspace.json을 rescan하면 product 멤버만 changed로 잡혀 동기화 diff가 열린다. code 멤버는 소음이 없다(#1284).
jq '.members |= map(del(.kind))' "$KIND_WS/.ai-harness/workspace.json" > "$KIND_WS/.ai-harness/workspace.json.tmp"
mv "$KIND_WS/.ai-harness/workspace.json.tmp" "$KIND_WS/.ai-harness/workspace.json"
assert_eq "plan" "$(jq -r '.diff.changed | join(",")' <<<"$("$ROOT/scripts/workspace-scan.sh" scan --root "$KIND_WS")")" "rescan of a manifest without kind flags only the product member"
pass "workspace rescan flags only product members of a manifest without kind (#1284)"

# 코드↔docs drift: 빌드 파일의 검증 태스크와 문서에 적힌 명령 호출을 대조한다.
DRIFT="$TEST_TMP/drift"
mkdir -p "$DRIFT/.ai-harness/docs" "$DRIFT/api"
cat >"$DRIFT/build.gradle" <<'GRADLE'
tasks.register("integrationTest", Test) {
    useJUnitPlatform { includeTags 'integration' }
}
tasks.named("test") {
    useJUnitPlatform { excludeTags 'regression' }
}
task regressionTest(type: Test) { }
task createProperties { }
GRADLE
cat >"$DRIFT/api/build.gradle" <<'GRADLE'
task createProperties { }
tasks.register("integrationTest", Test) { }
GRADLE
cat >"$DRIFT/.ai-harness/docs/testing.md" <<'DOC'
| 태스크 | 용도 |
|---|---|
| `./gradlew test` | 단위 |
| `./gradlew testCoverage` | 커버리지 |
| `./gradlew regressionTest` | 회귀 (regression 태그) |
DOC
cat >"$DRIFT/AGENTS.md" <<'DOC'
# AGENTS

Quick: `./gradlew build`
DOC
DRIFT_SCAN="$("$ROOT/scripts/docs-drift.sh" scan --root "$DRIFT")"
assert_eq "gradle" "$(jq -r '.stacks | join(",")' <<<"$DRIFT_SCAN")" "drift scan detects the gradle stack"
assert_eq "true" "$(jq -r '.drift' <<<"$DRIFT_SCAN")" "drift is reported when docs and build disagree"
assert_eq "integrationTest" "$(jq -r '[.missing_in_docs[] | select(.kind=="gradle_task") | .value] | join(",")' <<<"$DRIFT_SCAN")" "a verification task absent from every doc is reported"
assert_eq "api/build.gradle, build.gradle" "$(jq -r '.missing_in_docs[] | select(.value=="integrationTest") | .where' <<<"$DRIFT_SCAN")" "the same task in two modules folds into one row with both sources"
assert_eq "" "$(jq -r '[.facts[] | select(.value=="createProperties")] | join(",")' <<<"$DRIFT_SCAN")" "internal tasks nobody documents are not facts"
assert_eq "testCoverage" "$(jq -r '[.stale_in_docs[] | select(.kind=="gradle_task") | .value] | join(",")' <<<"$DRIFT_SCAN")" "a task documented but absent from the build is reported, and gradle builtins are not"
assert_eq "integration,regression" "$(jq -r '[.facts[] | select(.kind=="junit_tag") | .value] | sort | join(",")' <<<"$DRIFT_SCAN")" "include and exclude tag filters are both facts"
assert_eq "integration" "$(jq -r '[.missing_in_docs[] | select(.kind=="junit_tag") | .value] | join(",")' <<<"$DRIFT_SCAN")" "a tag the docs never mention is reported, one they do mention is not"

# 문서가 빌드와 맞으면 아무것도 보고하지 않는다.
CLEAN="$TEST_TMP/drift-clean"
mkdir -p "$CLEAN/.ai-harness/docs"
printf 'tasks.register("integrationTest", Test) { }\n' >"$CLEAN/build.gradle"
cat >"$CLEAN/.ai-harness/docs/testing.md" <<'DOC'
Run `./gradlew integrationTest` before the PR.
DOC
CLEAN_SCAN="$("$ROOT/scripts/docs-drift.sh" scan --root "$CLEAN")"
assert_eq "false 0 0" "$(jq -r '"\(.drift) \(.missing_in_docs|length) \(.stale_in_docs|length)"' <<<"$CLEAN_SCAN")" "a project whose docs match the build reports no drift"

# npm 하위 명령은 스크립트 이름이 아니다.
NPMP="$TEST_TMP/drift-npm"
mkdir -p "$NPMP/.ai-harness/docs"
printf '{"scripts":{"test":"vitest","lint":"eslint ."}}\n' >"$NPMP/package.json"
cat >"$NPMP/.ai-harness/docs/testing.md" <<'DOC'
Install with `npm install`, then `npm test`.
DOC
NPM_SCAN="$("$ROOT/scripts/docs-drift.sh" scan --root "$NPMP")"
assert_eq "lint" "$(jq -r '[.missing_in_docs[].value] | join(",")' <<<"$NPM_SCAN")" "an undocumented npm script is reported"
assert_eq "0" "$(jq -r '.stale_in_docs | length' <<<"$NPM_SCAN")" "npm subcommands like install are not mistaken for scripts"
pass "code-to-docs drift report"

# 타임스탬프는 커밋터 오프셋이 섞여도 맞아야 한다 — 표시는 ISO, 비교는 epoch.
TSREPO="$TEST_TMP/drift-ts"
mkdir -p "$TSREPO/.ai-harness/docs"
git -C "$TSREPO" init -q .
git -C "$TSREPO" config user.email t@example.com
git -C "$TSREPO" config user.name tester
cat >"$TSREPO/.ai-harness/docs/testing.md" <<'DOC'
Run `./gradlew integrationTest`.
DOC
git -C "$TSREPO" add -A
GIT_COMMITTER_DATE="2026-09-01T10:00:00+09:00" git -C "$TSREPO" commit -q -m docs --date="2026-09-01T10:00:00+09:00"
printf 'tasks.register("integrationTest", Test) { }\n' >"$TSREPO/build.gradle"
git -C "$TSREPO" add -A
GIT_COMMITTER_DATE="2026-09-05T01:00:00+00:00" git -C "$TSREPO" commit -q -m build --date="2026-09-05T01:00:00+00:00"
TS_SCAN="$("$ROOT/scripts/docs-drift.sh" scan --root "$TSREPO")"
assert_eq "true" "$(jq -r '.timestamps.docs_older_than_build' <<<"$TS_SCAN")" "a build committed after the docs is flagged even when the UTC offsets differ"
assert_eq "true" "$(jq -r '.timestamps.build_last_commit != null and .timestamps.docs_last_commit != null' <<<"$TS_SCAN")" "commit timestamps are reported"
pass "drift timestamp signal"

# 주석 처리된 선언과 워크스페이스 호출 문법은 오탐을 만들면 안 된다.
NOISE="$TEST_TMP/drift-noise"
mkdir -p "$NOISE/.ai-harness/docs"
cat >"$NOISE/build.gradle" <<'GRADLE'
// tasks.register("ghostTest", Test) { }
/* task legacyCheckTask(type: Test) { } */
jacoco {
    excludes = ['com/example/**/config/**', 'com/example/**/dto/**']
}
tasks.register("realTest", Test) { }
tasks.register("detektMain") { }
GRADLE
cat >"$NOISE/package.json" <<'JSON'
{"scripts":{"test":"vitest","build":"tsc"}}
JSON
cat >"$NOISE/.ai-harness/docs/testing.md" <<'DOC'
- `pnpm --filter api test`
- `yarn workspace web run build`
- `./gradlew realTest`
- `./gradlew detektMain`
DOC
NOISE_SCAN="$("$ROOT/scripts/docs-drift.sh" scan --root "$NOISE")"
assert_eq "" "$(jq -r '[.facts[] | select(.value=="ghostTest" or .value=="legacyCheckTask") | .value] | join(",")' <<<"$NOISE_SCAN")" "a commented-out task declaration is not a fact"
assert_eq "detektMain,realTest" "$(jq -r '[.facts[] | select(.kind=="gradle_task") | .value] | sort | join(",")' <<<"$NOISE_SCAN")" "quality gates like detekt count as verification tasks"
assert_eq "detektMain,realTest" "$(jq -r '[.facts[] | select(.kind=="gradle_task") | .value] | sort | join(",")' <<<"$NOISE_SCAN")" "a glob like com/**/config/** inside a string does not open a block comment and swallow the rest of the file"
assert_eq "false 0 0" "$(jq -r '"\(.drift) \(.missing_in_docs|length) \(.stale_in_docs|length)"' <<<"$NOISE_SCAN")" "workspace invocation syntax resolves to the script name, not the flag"
pass "drift false-positive suppression"

# 실제 저장소(Kotlin DSL 멀티모듈)에서 나온 오탐 4건 — 문서와 빌드가 맞는데 drift로 보고됐다.
KTS="$TEST_TMP/drift-kts"
mkdir -p "$KTS/.ai-harness/docs"
cat >"$KTS/build.gradle.kts" <<'GRADLE'
subprojects {
    tasks.register<Test>("integrationTest") { }
    tasks.register<Test>("syntheticTalentExport") { }
    tasks.register<Test>("seedFixtures") { }
}
tasks.register("jacocoAggregatedReport") { }
val jacocoAggregatedVerification = tasks.register("jacocoAggregatedVerification") { }
tasks.register("printVersion") { }
listOf("api").forEach { tasks.register<JacocoCoverageVerification>("jacocoVerification${it}") { } }
GRADLE
cat >"$KTS/.ai-harness/docs/testing.md" <<'DOC'
- 실측: `./gradlew test integrationTest --rerun-tasks`
- 리포트: `./gradlew jacocoAggregatedReport`
- 게이트: `./gradlew jacocoAggregatedVerification`
- 시드: `SYNTHETIC_ANCHOR=x ./gradlew :talent-pool-api:syntheticTalentExport`
- 버전: `./gradlew printVersion`
- 모듈 게이트: `./gradlew jacocoVerificationApi`
- run ./gradlew build to verify
- 콘솔 출력: `./gradlew --console plain integrationTest`
- 빠른 빌드: `./gradlew build -x seedFixtures`
DOC
KTS_SCAN="$("$ROOT/scripts/docs-drift.sh" scan --root "$KTS")"
assert_eq "" "$(jq -r '[.stale_in_docs[].value] | join(",")' <<<"$KTS_SCAN")" "a documented task the build declares is never stale, whatever its name, and a flag value (--console plain) is not a task"
assert_eq "seedFixtures" "$(jq -r '[.missing_in_docs[].value] | join(",")' <<<"$KTS_SCAN")" "a later task in a multi-task gradlew call counts as documented, an excluded (-x) task does not, and an undocumented Test-typed task is reported"
assert_eq "true" "$(jq -r '[.facts[] | select(.kind=="gradle_task") | .value] | index("jacocoAggregatedVerification") != null' <<<"$KTS_SCAN")" "a Verification task is a verification task"
assert_eq "" "$(jq -r '[.facts[] | select(.value=="printVersion")] | join(",")' <<<"$KTS_SCAN")" "an internal task stays out of the facts even when documented"
assert_eq "" "$(jq -r '[.facts[] | select(.value|startswith("jacocoVerification"))] | join(",")' <<<"$KTS_SCAN")" "an interpolated task name is not a fact, and a documented completion of it is not stale"
pass "drift kotlin dsl and multi-task calls"

# test가 integration 태그를 빼면 `./gradlew test --tests`만 안내한 문서는 통합 테스트를 targeted로 못 돌린다.
TAGGED="$TEST_TMP/drift-tagged"
mkdir -p "$TAGGED/.ai-harness/workflows" "$TAGGED/.ai-harness/docs"
cat >"$TAGGED/build.gradle" <<'GRADLE'
test {
    useJUnitPlatform {
        excludeTags 'regression', 'integration'
    }
}
tasks.register('integrationTest', Test) {
    useJUnitPlatform { includeTags 'integration' }
}
tasks.register('regressionTest', Test) {
    useJUnitPlatform { includeTags 'regression' }
}
jacocoTestReport {
    dependsOn test, tasks.named('integrationTest')
}
GRADLE
cat >"$TAGGED/.ai-harness/workflows/fix-bug.md" <<'DOC'
- 단위/통합 테스트: `./gradlew test --tests {pattern}`
- 전체: `./gradlew build`, 회귀: `./gradlew regressionTest`
DOC
cat >"$TAGGED/.ai-harness/docs/testing.md" <<'DOC'
./gradlew test --tests "{ClassName}"
./gradlew integrationTest --tests "{ClassName}"
DOC
TAGGED_SCAN="$("$ROOT/scripts/docs-drift.sh" scan --root "$TAGGED")"
assert_eq ".ai-harness/workflows/fix-bug.md:1 integration integrationTest" "$(jq -r '[.targeted_command_gaps[] | "\(.doc):\(.line) \(.excluded_tag) \(.use_instead)"] | join(",")' <<<"$TAGGED_SCAN")" "a doc that targets only the tag-excluding task is reported; one that also targets the owner, and an ungated tag, are not"
assert_eq "true" "$(jq -r '.drift' <<<"$TAGGED_SCAN")" "a targeted command gap counts as drift"
mkdir -p "$TAGGED-kts/.ai-harness/workflows"
cat >"$TAGGED-kts/build.gradle.kts" <<'GRADLE'
tasks.test {
    useJUnitPlatform { excludeTags("integration", "e2e") }
}
val integrationTest by tasks.registering(Test::class) {
    useJUnitPlatform { includeTags("integration") }
}
tasks.named<JacocoReport>("jacocoTestReport") {
    executionData(tasks.test.get(), integrationTest.get())
}
GRADLE
cat >"$TAGGED-kts/.ai-harness/workflows/fix-bug.md" <<'DOC'
- `./gradlew test --tests {pattern}`
DOC
assert_eq "integrationTest" "$(jq -r '[.targeted_command_gaps[].use_instead] | join(",")' <<<"$("$ROOT/scripts/docs-drift.sh" scan --root "$TAGGED-kts")")" "kotlin dsl tag filters and executionData gating are understood"
pass "drift targeted command for tag-excluded tests"

# JS 워크스페이스(apps/<pkg>/package.json)는 두 단계 아래에 있다. exec 뒤 바이너리와 별칭 경유 호출도 오탐을 만들면 안 된다.
WS="$TEST_TMP/drift-workspace"
mkdir -p "$WS/apps/web" "$WS/.ai-harness/docs"
printf '{"scripts":{"web":"yarn workspace web","lint":"eslint ."}}\n' >"$WS/package.json"
printf '{"scripts":{"test:ci":"vitest run --coverage","storybook":"storybook dev","eject":"x","lint:error":"eslint --quiet ."}}\n' >"$WS/apps/web/package.json"
cat >"$WS/.ai-harness/docs/testing.md" <<'DOC'
- `yarn web test:ci`, `yarn lint`
- `pnpm --filter web storybook`
- `pnpm --filter web exec tsc --noEmit`
DOC
WS_SCAN="$("$ROOT/scripts/docs-drift.sh" scan --root "$WS")"
assert_eq "" "$(jq -r '[.stale_in_docs[].value] | join(",")' <<<"$WS_SCAN")" "a workspace script is not stale, and a binary after exec is not a script"
assert_eq "lint:error" "$(jq -r '[.missing_in_docs[].value] | join(",")' <<<"$WS_SCAN")" "a script reached through a root alias counts as documented; only verification scripts of a workspace become facts"
pass "drift js workspaces"

# 식별자 뒤에 붙은 한국어 조사(workspaces로·lint:ci로)는 스크립트 이름이 아니다.
PARTICLE="$TEST_TMP/drift-particle"
mkdir -p "$PARTICLE/.ai-harness/docs"
printf '{"scripts":{"lint:ci":"eslint .","build":"tsc"}}\n' >"$PARTICLE/package.json"
cat >"$PARTICLE/.ai-harness/docs/architecture.md" <<'DOC'
npm workspaces로 패키지를 나눈다.
npm workspaces와 함께 쓴다.
DOC
cat >"$PARTICLE/.ai-harness/docs/code-conventions.md" <<'DOC'
- `npm workspaces로` 묶는다
- `npm workspaces와` 같이 쓴다
DOC
cat >"$PARTICLE/.ai-harness/docs/testing.md" <<'DOC'
- `npm run lint:ci로` 검사한다
DOC
PARTICLE_SCAN="$("$ROOT/scripts/docs-drift.sh" scan --root "$PARTICLE")"
assert_eq "" "$(jq -r '[.stale_in_docs[].value] | join(",")' <<<"$PARTICLE_SCAN")" "a korean particle after an npm token is not part of a script name"
assert_eq "false" "$(jq -r '[.missing_in_docs[].value] | any(. == "lint:ci")' <<<"$PARTICLE_SCAN")" "npm run lint:ci로 documents lint:ci"
pass "drift korean particle after npm token"

# 빌드 파일에 적용된 Gradle 플러그인이 만드는 표준 태스크(jacoco → jacocoTestReport)는 선언된 태스크다. 적용 안 됐거나 주석이면 stale이다.
gradle_plugin_scan() { # <이름> <빌드파일명> <빌드 본문> [문서의 두 번째 태스크, 기본 jacocoTestReport]
  local d="$TEST_TMP/drift-gplugin-$1"
  mkdir -p "$d/.ai-harness/docs"
  printf '%s\n' "$3" >"$d/$2"
  printf '%s\n' "- \`./gradlew integrationTest\`" "- \`./gradlew ${4:-jacocoTestReport}\`" >"$d/.ai-harness/docs/testing.md"
  "$ROOT/scripts/docs-drift.sh" scan --root "$d" | jq -r '[.stale_in_docs[].value] | join(",")'
}
GP_GROOVY_REG="tasks.register('integrationTest', Test)"
GP_KTS_REG='tasks.register<Test>("integrationTest")'
assert_eq "" "$(gradle_plugin_scan id build.gradle "plugins {
  id 'java'
  id 'jacoco'
}
$GP_GROOVY_REG")" "groovy plugins block id 'jacoco' declares jacocoTestReport"
assert_eq "" "$(gradle_plugin_scan kts-id build.gradle.kts "plugins {
  java
  id(\"jacoco\")
}
$GP_KTS_REG")" "kotlin plugins block id(\"jacoco\") declares jacocoTestReport"
assert_eq "" "$(gradle_plugin_scan kts-short build.gradle.kts "plugins {
  java
  jacoco
}
$GP_KTS_REG")" "kotlin shorthand jacoco declares jacocoTestReport"
assert_eq "" "$(gradle_plugin_scan apply build.gradle "apply plugin: 'java'
apply plugin: 'jacoco'
$GP_GROOVY_REG")" "apply plugin: 'jacoco' declares jacocoTestReport"
assert_eq "jacocoTestReport" "$(gradle_plugin_scan none build.gradle "plugins {
  id 'java'
}
$GP_GROOVY_REG")" "without the jacoco plugin jacocoTestReport stays stale"
assert_eq "jacocoTestReport" "$(gradle_plugin_scan commented build.gradle "plugins {
  id 'java'
  // id 'jacoco'
}
$GP_GROOVY_REG")" "a commented-out jacoco plugin does not declare jacocoTestReport"
assert_eq "unknownTask" "$(gradle_plugin_scan unknown build.gradle "plugins {
  id 'com.example.unknown'
}
$GP_GROOVY_REG" unknownTask)" "an unknown plugin adds no tasks, so unknownTask stays stale"
pass "drift gradle plugin standard tasks"

# Workflow contract: protected workflow bodies, personas and settings checked against the managed graph
CONTRACT="$TEST_TMP/contract-bad"
mkdir -p "$CONTRACT/.ai-harness/workflows" "$CONTRACT/.ai-harness/agents" "$CONTRACT/.claude/commands" "$CONTRACT/api/src/main/java" "$CONTRACT/api/src/test/java"
cp "$ROOT/templates/implement-feature/references/feature-delivery-graph.json" "$CONTRACT/.ai-harness/workflows/"
cp "$ROOT/templates/fix-bug/references/bug-fix-graph.json" "$CONTRACT/.ai-harness/workflows/"
cp "$ROOT/templates/implement-feature/SKILL.md" "$CONTRACT/.claude/commands/implement-feature.md"
touch "$CONTRACT/api/src/main/java/App.java" "$CONTRACT/api/src/test/java/AppTest.java"
cat >"$CONTRACT/.ai-harness/workflows/implement-feature.md" <<'DOC'
# Implement Feature

- 위반 시 즉시 변경을 폐기하고 적절한 서브 에이전트에게 재위임.
- 계획은 `/plan` 스킬로, 협업은 `/team`으로.
- Claude Code: **Task 도구**로 호출.
- Codex CLI: `codex exec`을 페르소나 본문 + 입력으로 분리 호출.

### Step 7. Ralph 반복

**안전 한도**: 최대 5회. 초과 시 멈추고 사용자에게 보고.

### Step 8. 커밋 + PR 생성

PR을 만든다.
DOC
cat >"$CONTRACT/.ai-harness/workflows/fix-bug.md" <<'DOC'
# Fix Bug

3. developer 페르소나로 수정 + 회귀 테스트 추가
DOC
cat >"$CONTRACT/.ai-harness/agents/developer.md" <<'DOC'
# developer

Write scope: `src/main/**`, `build.gradle`
- 금지: `src/test/**` 편집
DOC
cat >"$CONTRACT/.ai-harness/agents/test-engineer.md" <<'DOC'
# test-engineer

Write scope: `api/src/test/**`
DOC
# shellcheck disable=SC2016  # 정규식·백틱·변수 이름을 문자 그대로 쓴다
printf '{"hooks":{"PreToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"${CLAUDE_PROJECT_DIR}/.ai-harness/hooks/direct-edit-guard.sh"}]}]}}\n' >"$CONTRACT/.claude/settings.json"
mkdir -p "$CONTRACT/.ai-harness/hooks"
# shellcheck disable=SC2016  # 옛 가드 본문을 문자 그대로 쓴다
printf '%s\n' '#!/usr/bin/env bash' 'grep -q "\"file_path\":\"[^\"]*code-conventions.md\"" "$transcript" || exit 2' >"$CONTRACT/.ai-harness/hooks/direct-edit-guard.sh"
CONTRACT_SCAN="$("$ROOT/scripts/workflow-contract.sh" scan --root "$CONTRACT")"
contract_checks() { jq -r '[.findings[].check] | unique | join(",")' <<<"$1"; }
assert_eq "codex_exec_unbounded,discard_on_violation,guard_project_dir,guard_read_by_grep,nonexistent_tool,pr_step_forbidden_by_adapter,regression_role,repair_limit,write_scope_unmatched" "$(contract_checks "$CONTRACT_SCAN")" "contract scan reports every class of drift"
assert_eq "true" "$(jq -r '.contract_drift' <<<"$CONTRACT_SCAN")" "contract drift flag"
assert_eq "/plan,/team,Task 도구" "$(jq -r '[.findings[] | select(.check=="nonexistent_tool") | .token] | join(",")' <<<"$CONTRACT_SCAN")" "nonexistent tools are named"
assert_eq ".ai-harness/workflows/implement-feature.md:10 5 10" "$(jq -r '.findings[] | select(.check=="repair_limit") | "\(.file):\(.line) \(.token) \(.expected)"' <<<"$CONTRACT_SCAN")" "repair limit compares the body with the graph"
assert_eq "src/main/**" "$(jq -r '[.findings[] | select(.check=="write_scope_unmatched") | .token] | join(",")' <<<"$CONTRACT_SCAN")" "a write scope that matches no file is reported, a measured module path is not"
assert_eq ".ai-harness/workflows/fix-bug.md" "$(jq -r '.findings[] | select(.check=="regression_role") | .file' <<<"$CONTRACT_SCAN")" "fix-bug giving regression tests to a developer barred from tests"

CONTRACT_OK="$TEST_TMP/contract-ok"
mkdir -p "$CONTRACT_OK/.ai-harness/workflows" "$CONTRACT_OK/.ai-harness/agents" "$CONTRACT_OK/src/main"
cp "$ROOT/templates/implement-feature/references/feature-delivery-graph.json" "$CONTRACT_OK/.ai-harness/workflows/"
touch "$CONTRACT_OK/src/main/App.java"
cat >"$CONTRACT_OK/.ai-harness/workflows/implement-feature.md" <<'DOC'
# Implement Feature

- Claude: Agent 도구의 `subagent_type`으로 위임. 위반은 diff를 보존하고 재위임.
- 역할 범위 위반을 발견하면 변경을 폐기하지 않는다 — diff를 보존하고 재위임한다.
- Do not discard the diff on a scope violation.
- Codex: `codex exec -C <repo> -s workspace-write -o out.md`
- 같은 원인이 최대 10회 수정 뒤에도 남으면 사용자 판단.
DOC
# shellcheck disable=SC2016  # 정규식·백틱·변수 이름을 문자 그대로 쓴다
printf '# developer\n\nWrite scope: `src/main/**`\n' >"$CONTRACT_OK/.ai-harness/agents/developer.md"
mkdir -p "$CONTRACT_OK/.ai-harness/hooks"
cp "$ROOT/skills/harness-init/references/direct-edit-guard.sh" "$CONTRACT_OK/.ai-harness/hooks/direct-edit-guard.sh"
CONTRACT_OK_SCAN="$("$ROOT/scripts/workflow-contract.sh" scan --root "$CONTRACT_OK")"
assert_eq "false 0" "$(jq -r '"\(.contract_drift) \(.findings|length)"' <<<"$CONTRACT_OK_SCAN")" "a body consistent with the graph and tools reports nothing"
assert_contains "$(<"$ROOT/skills/harness-init/SKILL.md")" "scripts/workflow-contract.sh scan --root ." "harness init sync runs the contract scan"

# Read 판정(.name == "Read")을 쓰는 새 가드라도 NFC 정규화 흔적이 없으면 macOS NFD 경로에서 fail-open한다 — guard_no_nfc(#479).
CONTRACT_NFC="$TEST_TMP/contract-nfc"
mkdir -p "$CONTRACT_NFC/.ai-harness/hooks"
sed 's/unicodedata/uni_code_data/g; s/NFC/N_F_C/g' "$ROOT/skills/harness-init/references/direct-edit-guard.sh" >"$CONTRACT_NFC/.ai-harness/hooks/direct-edit-guard.sh"
assert_contains "$(<"$CONTRACT_NFC/.ai-harness/hooks/direct-edit-guard.sh")" '.name == "Read"' "the no-NFC fixture guard keeps the Read judgment"
assert_eq "guard_no_nfc" "$(contract_checks "$("$ROOT/scripts/workflow-contract.sh" scan --root "$CONTRACT_NFC")")" "a Read-judging guard without NFC handling is flagged guard_no_nfc only"

# PR 단계는 manifest git_policy가 허용하면 계약 위반이 아니다. git_policy를 모르는 이전 어댑터는 갱신 대상으로 짚는다.
CONTRACT_PR="$TEST_TMP/contract-pr"
mkdir -p "$CONTRACT_PR/.ai-harness/workflows" "$CONTRACT_PR/.claude/commands"
jq -n '{level:"standard", git_policy:"pr-only"}' >"$CONTRACT_PR/.ai-harness/harness.json"
cp "$ROOT/templates/implement-feature/SKILL.md" "$CONTRACT_PR/.claude/commands/implement-feature.md"
printf '# Implement Feature\n\n### Step 8. 커밋 + PR 생성\n' >"$CONTRACT_PR/.ai-harness/workflows/implement-feature.md"
assert_eq "0" "$("$ROOT/scripts/workflow-contract.sh" scan --root "$CONTRACT_PR" | jq '.findings | length')" "a PR step is allowed when git_policy is pr-only"
printf '%s\n' 'Do not commit, push, create a PR, merge, or change project policy unless separately authorized.' >"$CONTRACT_PR/.claude/commands/implement-feature.md"
assert_contains "$("$ROOT/scripts/workflow-contract.sh" scan --root "$CONTRACT_PR" | jq -r '.findings[] | select(.check=="pr_step_forbidden_by_adapter") | .message')" "--sync" "a legacy adapter that ignores git_policy is flagged for sync"
jq 'del(.limits) | (.transitions[] | select(.to == "user_decision" and .from == "repair") | .when) = "same_root_cause_after_two_attempts_or_product_decision"' \
  "$ROOT/templates/implement-feature/references/feature-delivery-graph.json" >"$CONTRACT_PR/.ai-harness/workflows/feature-delivery-graph.json"
assert_eq "2" "$("$ROOT/scripts/workflow-contract.sh" scan --root "$CONTRACT_PR" | jq -r '.graph_repair_limit')" "a graph without limits falls back to the limit in its edge name"
assert_eq "10" "$("$ROOT/scripts/workflow-contract.sh" scan --root "$CONTRACT_OK" | jq -r '.graph_repair_limit')" "the repair limit comes from the graph limits"
pass "workflow contract scan"

# git 기본 core.quotepath=true는 ASCII 밖 경로를 "\353..."로 내보낸다 — 비ASCII 폴더 쓰기 범위가 실제 파일과 맞아야 한다(#797).
CONTRACT_NONASCII="$TEST_TMP/contract-nonascii"
make_repo "$CONTRACT_NONASCII"
mkdir -p "$CONTRACT_NONASCII/도구" "$CONTRACT_NONASCII/.ai-harness/agents"
echo 'echo ok' >"$CONTRACT_NONASCII/도구/a.sh"
git -C "$CONTRACT_NONASCII" add 도구/a.sh
git -C "$CONTRACT_NONASCII" commit -qm tool
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
printf '# developer\n\nWrite scope: `도구/**`\n' >"$CONTRACT_NONASCII/.ai-harness/agents/developer.md"
assert_eq "" "$("$ROOT/scripts/workflow-contract.sh" scan --root "$CONTRACT_NONASCII" | jq -r '[.findings[] | select(.check=="write_scope_unmatched") | .token] | join(",")')" "a non-ASCII folder write scope matches its tracked files"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
printf '# developer\n\nWrite scope: `없는폴더/**`\n' >"$CONTRACT_NONASCII/.ai-harness/agents/developer.md"
assert_eq "없는폴더/**" "$("$ROOT/scripts/workflow-contract.sh" scan --root "$CONTRACT_NONASCII" | jq -r '[.findings[] | select(.check=="write_scope_unmatched") | .token] | join(",")')" "a non-ASCII write scope with no files is still reported"
pass "workflow contract scan matches non-ASCII paths (#797)"

rm -rf "$WS_ROOT/web"
mkdir -p "$WS_ROOT/group/batch/.ai-harness"
jq -n '{project_id:"acme-batch", level:"minimal", test_policy:"none", git_policy:"direct"}' > "$WS_ROOT/group/batch/.ai-harness/harness.json"
WS_RESCAN="$("$ROOT/scripts/workspace-scan.sh" scan --root "$WS_ROOT")"
assert_eq "web" "$(jq -r '.diff.removed | join(",")' <<<"$WS_RESCAN")" "rescan reports a member that disappeared"
assert_eq "group/batch" "$(jq -r '.diff.changed | join(",")' <<<"$WS_RESCAN")" "rescan reports a member whose harness changed"
assert_eq "web" "$(jq -r '.members[] | select(.path=="web") | .path' "$WS_MANIFEST")" "scan alone never rewrites the manifest"
"$ROOT/scripts/workspace-scan.sh" write --root "$WS_ROOT" --team-rules https://git.example/acme/team-rules.git --team-rules-ref main >/dev/null
assert_eq "https://git.example/acme/team-rules.git main" "$(jq -r '"\(.team_rules.source) \(.team_rules.ref)"' "$WS_MANIFEST")" "workspace manifest records the team rules marker"
"$ROOT/scripts/workspace-scan.sh" write --root "$WS_ROOT" >/dev/null
assert_eq "https://git.example/acme/team-rules.git" "$(jq -r '.team_rules.source' "$WS_MANIFEST")" "rewrite keeps the team rules marker"
assert_eq "acme claude $(jq -r '.version' "$ROOT/release.json")" "$(jq -r '"\(.workspace_id) \(.integrations|join(",")) \(.harness_version)"' "$WS_MANIFEST")" "rewrite keeps identity and stamps the current plugin version"
assert_eq "api group/batch" "$(jq -r '[.members[].path] | sort | join(" ")' "$WS_MANIFEST")" "rewrite applies the rescanned members"
HARNESS_INIT_CONTENT="$(<"$ROOT/skills/harness-init/SKILL.md")"
assert_contains "$HARNESS_INIT_CONTENT" "workspace-scan.sh scan" "harness init detects workspaces with the scan script"
assert_contains "$HARNESS_INIT_CONTENT" ".ai-harness/workspace.json" "harness init documents the workspace manifest"
assert_contains "$HARNESS_INIT_CONTENT" "workspace-scan.sh write" "harness init records the manifest with the script"
assert_contains "$HARNESS_INIT_CONTENT" "\"team_rules\": {\"source\"" "harness init documents the team rules marker"
assert_contains "$HARNESS_INIT_CONTENT" "--team-rules <source>" "workspace init records the team rules marker with the script"
assert_contains "$HARNESS_INIT_CONTENT" "**팀 규칙 원본**" "harness init asks about a team rules source"
assert_contains "$HARNESS_INIT_CONTENT" "harness:false" "harness init marks members without a harness"
assert_contains "$HARNESS_INIT_CONTENT" "지금 init할 멤버" "member init is an opt-in follow-up"
assert_contains "$HARNESS_INIT_CONTENT" "rev-list --count HEAD..origin/<base>" "workspace preflight checks member checkout freshness"
# Preflight 번호는 ⑤ 병합된 worktree 정리, ⑥ 멤버 최신 여부 확인이다. 본문의 번호 참조가 실제 단계와 어긋나면 안 된다.
# 인계·대기·정리 상세의 원본은 references/delegation.md다. AGENTS.md는 매 호출에 실리므로 Preflight에는 핵심 금지와 포인터만 둔다(#1287).
DELEGATION_DOC="$ROOT/skills/harness-init/references/delegation.md"
assert_file "$DELEGATION_DOC"
DELEGATION_DOC_CONTENT="$(<"$DELEGATION_DOC")"
HARNESS_INIT_PREFLIGHT="$(grep -F -- '- **Preflight**: ①' <<<"$HARNESS_INIT_CONTENT")"
assert_contains "$DELEGATION_DOC_CONTENT" "각 멤버의 \`git worktree list --porcelain\`" "the worktree cleanup starts from each member's worktree list"
assert_contains "$HARNESS_INIT_PREFLIGHT" "⑤ 병합된 worktree" "workspace preflight step 5 is the merged-worktree cleanup"
assert_contains "$HARNESS_INIT_PREFLIGHT" "⑥ 멤버 코드로 \"현재 상태\"" "workspace preflight step 6 is the member freshness check"
assert_contains "$HARNESS_INIT_CONTENT" "Preflight ⑥ 멤버 최신 여부 확인이 없음" "workspace sync proposes the freshness step (6) for an existing AGENTS.md"
assert_contains "$HARNESS_INIT_CONTENT" "체크아웃 최신화는 Preflight ⑥ 조건에서만" "the scan note points to the freshness step by its current number"
[[ "$HARNESS_INIT_CONTENT" != *"Preflight ⑤ 조건"* ]] || fail "no reference still calls the freshness step 5"
assert_contains "$HARNESS_INIT_CONTENT" "병합된 worktree" "workspace preflight cleans a safely merged worktree"
assert_contains "$DELEGATION_DOC_CONTENT" "git log HEAD --not --remotes" "workspace preflight keeps worktrees with commits absent from every remote"
assert_contains "$DELEGATION_DOC_CONTENT" "git worktree remove" "workspace preflight has a non-Orca cleanup path"
assert_contains "$DELEGATION_DOC_CONTENT" "orca worktree rm --delete-branch" "workspace preflight removes a merged Orca worktree and its local branch"
assert_contains "$DELEGATION_DOC_CONTENT" "중첩 clone" "workspace preflight preserves a nested clone"
assert_contains "$HARNESS_INIT_CONTENT" "/cd <member>" "workspace routing moves implementation into the member with /cd or a member session"
assert_contains "$HARNESS_INIT_CONTENT" "rev-parse --show-toplevel\`)로 멤버를 정한다" "workspace preflight resolves the member by git root, not the first path segment"
assert_contains "$HARNESS_INIT_CONTENT" "같은 이름의 사용자 전역 페르소나" "workspace preflight warns that delegation can hit a same-named user persona"
assert_contains "$DELEGATION_DOC_CONTENT" 'check --wait --types worker_done,escalation,question' "workspace handoff waits for the supervised worker's completion signal"
assert_contains "$DELEGATION_DOC_CONTENT" '.ai-harness/handoffs/<인계 이름>.done.md' "workspace handoff without supervision waits for a completion file"
assert_contains "$DELEGATION_DOC_CONTENT" 'heartbeat 를 진행 신호로 보지 않는다' "workspace handoff does not treat heartbeats as progress"
assert_contains "$DELEGATION_DOC_CONTENT" '로 worker 터미널 출력이 바뀌었는지' "workspace handoff checks a stalled worker's terminal while waiting"
assert_contains "$DELEGATION_DOC_CONTENT" '이 장치 없이 사용자에게 "끝나면 알려 주겠다"고 하지 않는다' "the coordinator does not promise to report completion it cannot observe"
assert_contains "$HARNESS_INIT_CONTENT" '완료 신호(백그라운드 세션 알림·감독 디스패치·완료 파일)를 기다리지 않음' "workspace sync flags a Preflight that hands off without waiting"
assert_contains "$HARNESS_INIT_CONTENT" '백그라운드 세션 없이 Orca 감독 디스패치를 기본 경로로 둠' "workspace sync flags a Preflight that still defaults to Orca supervision"
assert_contains "$DELEGATION_DOC_CONTENT" 'claude --bg -n <인계 이름> "<인계>"' "workspace handoff defaults to a Claude Code background session in the member"
assert_contains "$DELEGATION_DOC_CONTENT" 'notify_when_idle: true' "workspace handoff subscribes to the worker's turn-end notice"
assert_contains "$DELEGATION_DOC_CONTENT" '알림은 worker 가 **턴을 끝낼 때마다** 한 번 오며 완료를 뜻하지 않는다' "a turn-end notice is not treated as completion"
assert_contains "$DELEGATION_DOC_CONTENT" '권한 모드는 조율 세션과 맞춘다' "the background worker matches the coordinator's permission mode so messages are not held"
assert_contains "$DELEGATION_DOC_CONTENT" 'claude respawn <id>' "a background session stuck without a transcript restarts only that session"
assert_contains "$DELEGATION_DOC_CONTENT" "진행 방식의 **첫 지시**는 멤버 워크플로 파일(\`.ai-harness/workflows/<name>.md\`)을 Read 하고 그 그래프대로 진행하라는 것이다" "workspace handoff opens with reading the member workflow file, not just its name"
assert_contains "$DELEGATION_DOC_CONTENT" '러너 시작 명령(`bash .ai-harness/workflows/workflow-driver.sh start' "workspace handoff names the runner start command when the member has one"
assert_contains "$DELEGATION_DOC_CONTENT" 'Preflight 의 워크플로 선택을 건너뛴다' "workspace handoff explains why a workflow name alone is not enough"
assert_contains "$HARNESS_INIT_CONTENT" '인계 프롬프트에 멤버 워크플로 파일 Read 지시가 없음' "workspace sync flags a Preflight whose handoff omits the workflow file read"
assert_contains "$HARNESS_INIT_CONTENT" '병합된 worktree 정리 단계가 없음' "workspace sync recognizes an old preflight without merged worktree cleanup"
[[ "$DELEGATION_DOC_CONTENT" != *'respawn --all 후'* ]] || fail "handoff does not restart every background session"
assert_contains "$DELEGATION_DOC_CONTENT" '메시지 없이 — 구독만 하고 worker 를 방해하지 않는다' "the turn-end subscription sends no message to the worker"
assert_contains "$DELEGATION_DOC_CONTENT" '사용자가 Orca 감독을 요청한 경우에만' "Orca supervision is an opt-in path, not the default"
assert_contains "$DELEGATION_DOC_CONTENT" 'Codex 멤버는 새 터미널 탭에서' "Codex members keep the interactive launch"
assert_contains "$DELEGATION_DOC_CONTENT" '로 띄우고 아래 완료 파일 방식으로 기다린다' "Codex members wait on a completion file"
assert_contains "$DELEGATION_DOC_CONTENT" 'heartbeat 만 든 batch 는 사용자에게 보고하지 않고 ack 한 뒤 다시 건다' "Orca supervision does not report heartbeat-only batches to the user"
# 기획 저장소(kind product) 멤버가 있을 때만 기획·디자인 라우팅을 쓴다(#1284). 기획은 workspace 세션에서 대화로 진행하고(기획 멤버 규칙 적용)
# 끝나면 dev-request로 코드 멤버에 인계한다. 백그라운드 인계는 범위가 정해진 비대화 작업에만 쓴다(#1288).
assert_contains "$HARNESS_INIT_CONTENT" '**기획·디자인 라우팅**' "workspace AGENTS.md has a planning and design routing item"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
assert_contains "$HARNESS_INIT_CONTENT" 'scan 결과에 `kind: product` 멤버가 하나 이상 있을 때만 쓴다. 없으면 이 항목을 쓰지 않는다' "the routing item is written only when a product member exists"
assert_contains "$HARNESS_INIT_CONTENT" 'workspace 세션에서 기획을 대화로 진행한다(기획 멤버 규칙 적용)' "planning runs as a conversation in the workspace session"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
assert_contains "$HARNESS_INIT_CONTENT" '기획이 끝나면 `dev-request`로 코드 멤버에 인계한다' "finished planning is handed to a code member with dev-request"
assert_contains "$HARNESS_INIT_CONTENT" '범위가 정해진 비대화 작업에만 쓴다' "background handoff is only for scoped non-conversational work"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
case "$HARNESS_INIT_CONTENT" in *'`/cd <member>`로 들어간다(기본)'*) fail "the old /cd default route is gone" ;; esac
assert_contains "$HARNESS_INIT_CONTENT" '"기획은 workspace 세션에서 대화로 진행(그 멤버 규칙 적용)"' "the member table notes product members"
assert_contains "$HARNESS_INIT_CONTENT" 'product 멤버가 있는데 기획·디자인 라우팅 규칙이나 멤버 표 비고가 없음' "workspace sync proposes the routing rule for an existing AGENTS.md"
assert_contains "$HARNESS_INIT_CONTENT" '라우팅 규칙이 기획 요청을 멤버 세션으로 보내는 옛 문구임' "workspace sync proposes replacing the old routing wording"
assert_contains "$HARNESS_INIT_CONTENT" 'product 멤버가 없는 workspace에는 이 항목을 제안하지 않는다' "workspace sync skips the routing rule without a product member"
HARVEST_CONTENT="$(<"$ROOT/skills/harvest/SKILL.md")"
assert_contains "$HARVEST_CONTENT" "local:<path>" "harvest records a local artifact for non-git workspaces"
assert_contains "$HARVEST_CONTENT" "### 6.5. 독립 검토" "harvest reviews proposals before applying them"
assert_contains "$HARVEST_CONTENT" "\`ai-harness:harvest-reviewer\` 서브에이전트" "harvest hands proposals to the bundled reviewer agent"
assert_contains "$HARVEST_CONTENT" "최대 2회" "harvest review loop is bounded"
assert_contains "$HARVEST_CONTENT" "관례 키(예: \`NJ-00000\`)" "harvest reuses the repo's no-issue key instead of a new issue"
REVIEWER_AGENT="$ROOT/agents/harvest-reviewer.md"
assert_file "$REVIEWER_AGENT"
assert_eq "tools: Read, Grep, Glob" "$(grep '^tools:' "$REVIEWER_AGENT")" "harvest reviewer is read-only"
pass "workspace mode scan, manifest, and routing"

# 분리한 뒤 Preflight에 상세가 다시 쌓이면 인계하지 않는 세션도 비용을 낸다. 금지와 포인터는 문서를 읽기 전에도 보여야 한다(#1287).
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
for phrase in 'workspace 루트의 `.ai-harness/docs/delegation.md`를 Read한다' '인계하거나, 띄운 세션을 기다리거나 정리하기 전에' \
  '대리 구현하지 않는다' '`worker-start`는 사용자가 Orca 감독을 요청한 경우가 아니면 쓰지 않는다' '완료를 알 장치 없이 띄우지 않는다' \
  '완료는 원격 PR CI 통과까지다' '게이트(승인·리뷰)를 덮지 않는다' '`/cd`나 새 세션을 요청하고 멈춘다' \
  '사용 중인 worktree는 지우지 않고 `-f`·`-D`를 쓰지 않는다' '`.ai-harness/docs/delegation.md`의 "병합된 worktree 정리" 절을 Read한다'; do
  assert_contains "$HARNESS_INIT_PREFLIGHT" "$phrase" "workspace preflight keeps: $phrase"
done
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
for phrase in 'claude --bg' 'notify_when_idle' 'worker_done' 'wait-delegation.sh' 'handoffs/' 'git worktree remove' 'orca worktree rm'; do
  [[ "$HARNESS_INIT_PREFLIGHT" != *"$phrase"* ]] || fail "workspace preflight leaves the detail to delegation.md: $phrase"
done
pass "workspace preflight keeps only prohibitions and the delegation.md pointer (#1287)"

# worktree 정리 조건은 하나라도 빠지면 사용자 작업을 지운다. 승인 중계도 옮기며 잃으면 조율 세션이 대신 승인한다(#1287).
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
for phrase in '## 병합된 worktree 정리' '링크된 worktree' '--absolute-git-dir' '--git-common-dir' 'claude agents --json --all' 'orca worktree ps --json' \
  '`MERGED`' 'status --porcelain`이 비어 있' '`git worktree remove <worktree>`' 'branch -d <branch>' '`-f`·`-D`를 쓰지 않는다' '그대로 두고 이유를 기록한다' \
  '승인 <멤버 폴더 이름>' '조율 세션이 대신 승인하지 않는다' 'revise --feedback' '`awaiting_input`' 'closed=no' 'claude stop <id>' \
  'runner-control.md' 'workflow-driver.sh abandon' 'terminal_handle_stale' '원격 PR CI 결과까지' '게이트(승인·리뷰)를 덮지 않는다'; do
  assert_contains "$DELEGATION_DOC_CONTENT" "$phrase" "delegation.md keeps: $phrase"
done
pass "delegation.md keeps the handoff and cleanup safety conditions (#1287)"

# 신규 workspace는 원본에서 문서를 만들고, 기존 workspace는 한 묶음 diff를 승인받아 옮긴다. 분리된 형태를 결함으로 보면 sync가 본문을 되돌린다(#1287).
HARNESS_INIT_WS_OUTPUT="$(sed -n '/^### 7-3\. /,/^### 7-4\. /p' <<<"$HARNESS_INIT_CONTENT")"
assert_contains "$HARNESS_INIT_WS_OUTPUT" '    delegation.md' "the workspace output tree lists delegation.md"
assert_contains "$HARNESS_INIT_WS_OUTPUT" 'skills/harness-init/references/delegation.md' "delegation.md is created from the bundled source"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
assert_contains "$HARNESS_INIT_WS_OUTPUT" '`managed_files`에 기록하지 않는다' "delegation.md stays editable by the workspace"
assert_eq "0" "$(jq '[.. | strings | select(contains("delegation.md"))] | length' "$ROOT/templates/managed-files.json")" "delegation.md is not a single-project managed file"
HARNESS_INIT_WS_SYNC="$(sed -n '/^### 7-6\. /,$p' <<<"$HARNESS_INIT_CONTENT")"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
for phrase in '한 묶음 diff' '`delegation.md`를 먼저 쓰고 `AGENTS.md`를 나중에' '손으로 고친 문구는 버리지 않고 `delegation.md`로 옮긴다' \
  '`--apply`여도 승인 뒤에만' '포인터와 핵심 금지가 있으면 정상이다' '본문을 다시 넣자고 제안하지 않는다' '인계 상세가 낡았는지는 `delegation.md`에서 점검한다' \
  '포인터만 있고 `delegation.md`가 없으면'; do
  assert_contains "$HARNESS_INIT_WS_SYNC" "$phrase" "workspace sync says: $phrase"
done
pass "workspace init and sync split the handoff detail into delegation.md (#1287)"

# 기획 멤버의 팀 스킬·명령 연결(#1356)은 묻고 승인받아야 하고, 기획 멤버가 없는 workspace에서는 나오지 않아야 한다.
# 구간별로 본다 — 다른 절에 같은 문구가 있어도 통과하면 안 된다.
HARNESS_INIT_WS_CONFIRM="$(sed -n '/^### 7-2\. /,/^### 7-3\. /p' <<<"$HARNESS_INIT_CONTENT")"
assert_contains "$HARNESS_INIT_WS_CONFIRM" '연결할지 7-3에서 더 묻는다' "workspace confirmation points to the link question"
HARNESS_INIT_WS_LINK="$(sed -n '/^#### 기획 멤버 연결/,/^### 7-4\. /p' <<<"$HARNESS_INIT_WS_OUTPUT")"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
for phrase in 'workspace-link.sh plan --root .' 'workspace-link.sh apply --root . --member' '`members`가 비면 이 소절을 건너뛰고' \
  '연결할지 묻는다' '여럿이면' '고르게 한다' '고른 멤버로만 `apply`' '`skipped`' '`fallback`' 'claude --add-dir' \
  '`@<기획 멤버>/.ai-harness/docs/workspace-rules.md`' '포인터' '본문은 복사하지 않는다' '`rules`가 비면 제안하지 않는다' '그 저장소에서 한다'; do
  assert_contains "$HARNESS_INIT_WS_LINK" "$phrase" "workspace init link step says: $phrase"
done
HARNESS_INIT_WS_AGENTS="$(sed -n '/^### 7-4\. /,/^### 7-5\. /p' <<<"$HARNESS_INIT_CONTENT")"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
for phrase in '연결된 팀 스킬의 명령은 기획 멤버 루트에서 실행한다' '`claude --add-dir <기획 멤버>`로 연 세션에서만 로드되고' \
  '멤버의 훅·settings는 연결해도 그 저장소 세션에서만 로드된다'; do
  assert_contains "$HARNESS_INIT_WS_AGENTS" "$phrase" "workspace planning routing says: $phrase"
done
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
for phrase in 'workspace-link.sh plan --root .' '`--sync`만 있으면 `plan`만 돌리고 쓰지 않는다' '`--apply`여도 링크와 보호 파일은 승인 뒤에만' \
  '상태별 동선 표' '소비처 점검' '대상 브랜치 대조' '기획 멤버가 없으면 링크·규칙 문서·라우팅은 제안하지 않는다'; do
  assert_contains "$HARNESS_INIT_WS_SYNC" "$phrase" "workspace sync link check says: $phrase"
done
pass "workspace init and sync offer the planning member link (#1356)"

# 인계 규칙은 읽는 시점의 절에 있어야 쓰인다(#1356).
DELEGATION_PROMPT="$(sed -n '/^## 인계 프롬프트/,/^## 승인 중계/p' <<<"$DELEGATION_DOC_CONTENT")"
DELEGATION_DONE="$(sed -n '/^## 완료 판정/,/^## 병합된 worktree 정리/p' <<<"$DELEGATION_DOC_CONTENT")"
assert_contains "$DELEGATION_PROMPT" '상태별 동선 표(상태, 보이는 것, 다음 행동)를 먼저 쓴다' "a screen handoff starts with a state flow table"
assert_contains "$DELEGATION_PROMPT" '최신 base에서 소비처를 점검' "a shared enum handoff checks its consumers on the latest base"
assert_contains "$DELEGATION_DONE" 'PR 호스트 API로 대상 브랜치를 조회해 인계한 base와 대조한다' "a completion report is checked against the handed-off base"
assert_contains "$DELEGATION_DONE" '다르면 완료로 전하지 않' "a PR on another base is not reported as done"
pass "delegation.md carries the screen, shared contract, and base check rules (#1356)"

# harvest가 git 이력의 반복 실수를 검사로 승격한다(#971).
assert_contains "$HARVEST_CONTENT" "대상 저장소 git 이력" "harvest reads the target repo git history as evidence"
assert_contains "$HARVEST_CONTENT" "되돌린다·복원·누락·fix" "harvest looks at revert and fix-style commits"
assert_contains "$HARVEST_CONTENT" "서로 다른 커밋이 **두 번 이상**" "one fix commit is not evidence"
HARVEST_FIRST_ROUTE="$(awk '/^\| 신호 패턴 \| 대상 \|/{getline; getline; print; exit}' "$ROOT/skills/harvest/SKILL.md")"
assert_contains "$HARVEST_FIRST_ROUTE" "파일 내용으로 판정 가능한 불변식" "the first routing row promotes invariants to checks"
assert_contains "$HARVEST_FIRST_ROUTE" "빌드·CI에 연결" "promoted checks are wired into the build or CI"
assert_contains "$HARVEST_CONTENT" "문구 강화보다 검사 승격을 먼저" "a recurrence without enforcement promotes a check first"
assert_contains "$HARVEST_CONTENT" "## 검사 증명" "check proposals carry a proof section"
assert_contains "$HARVEST_CONTENT" "과거 실수 커밋에서 실패한 출력" "proof 1: the check fails on past mistake commits"
assert_contains "$HARVEST_CONTENT" "HEAD에서 통과한 출력" "proof 2: the check passes on HEAD"
assert_contains "$HARVEST_CONTENT" "재실행 오탐 수" "proof 3: false positives on recent commits"
assert_contains "$HARVEST_CONTENT" "## 규칙 → 강제 수단" "harvest keeps a rule-to-enforcement table"
assert_contains "$HARVEST_CONTENT" "검사·lint·CI가 강제하는 불변식과 같은 내용의 문장 규칙" "prose rules duplicated by a check are removal candidates"
assert_contains "$HARVEST_CONTENT" "검사 개선안(빌드·CI·검사 스크립트를 바꾸는 PR)에는 \`--first-pass\`를 주지 않는다" "check proposals stay out of auto-merge"
assert_contains "$HARVEST_CONTENT" "검사 개선안을 적용하지 않는다" "unattended harvest does not apply check proposals"
assert_contains "$(awk '/검사 개선안을 적용하지 않는다/' "$ROOT/skills/harvest/SKILL.md")" "\`left_for_user\`로 끝내거나 \`mark-reviewed\`를 미루지 않는다" "unattended check proposals do not hold the batch"
REVIEWER_CONTENT="$(<"$REVIEWER_AGENT")"
assert_contains "$REVIEWER_CONTENT" "검사 증명" "harvest reviewer judges check proofs"
assert_contains "$REVIEWER_CONTENT" "과거 실수 커밋에서 실패한 출력" "reviewer knows proof 1"
assert_contains "$REVIEWER_CONTENT" "HEAD에서 통과한 출력" "reviewer knows proof 2"
assert_contains "$REVIEWER_CONTENT" "재실행 오탐 수" "reviewer knows proof 3"
assert_contains "$REVIEWER_CONTENT" "하나라도 없으면 \`revise\`" "a missing proof item is revise"
assert_contains "$REVIEWER_CONTENT" "오탐 수가 0보다 크면" "false positives make the reviewer narrow the check"
AUTOMATION_DOC="$(<"$ROOT/docs/automation.md")"
assert_contains "$AUTOMATION_DOC" "검사 개선안(빌드·CI·검사 스크립트 변경)은 자동 병합 대상이 아닙니다" "automation docs exclude check proposals from auto-merge"
pass "harvest promotes repeated git-history mistakes to checks"

# manifest versions and marketplace policy stay aligned
CLAUDE_PLUGIN_VERSION="$(jq -r '.version' "$ROOT/.claude-plugin/plugin.json")"
[[ "$CLAUDE_PLUGIN_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.+][0-9A-Za-z.-]+)?$ ]] \
  || fail "Claude plugin version is not semver: $CLAUDE_PLUGIN_VERSION"
assert_eq "$CLAUDE_PLUGIN_VERSION" "$(jq -r '.version' "$ROOT/.codex-plugin/plugin.json")" "Codex plugin version matches Claude"
assert_eq "$CLAUDE_PLUGIN_VERSION" "$(jq -r '.version' "$ROOT/release.json")" "release version matches plugins"
assert_eq "MIT" "$(jq -r '.license' "$ROOT/.claude-plugin/plugin.json")" "Claude plugin license"
assert_eq "MIT" "$(jq -r '.license' "$ROOT/.codex-plugin/plugin.json")" "Codex plugin license"
assert_file "$ROOT/LICENSE"
assert_contains "$(<"$ROOT/LICENSE")" "MIT License" "LICENSE is MIT"
assert_eq "ON_INSTALL" "$(jq -r '.plugins[0].policy.authentication' "$ROOT/.agents/plugins/marketplace.json")" "marketplace auth policy"
pass "plugin metadata"

# macOS /bin/bash 3.2는 단일 명령의 `read ... < <(...)`가 연 fd를 닫지 않는다. 반복 안에서 쓰면 fd 한도(256)에 닿아
# 무인 실행 하위 셸이 CPU 100%로 며칠씩 멈췄다. 한 줄 읽기는 here-string으로 한다.
FD_LEAK="$(grep -rnE '^[^#]*\bread\b[^|;#]*< <\(' "$ROOT/scripts" "$ROOT/templates" "$ROOT/hooks" 2>/dev/null || true)"
[[ -z "$FD_LEAK" ]] || fail "single-command read from a process substitution leaks a file descriptor on bash 3.2: $FD_LEAK"
if [[ -x /bin/bash ]] && [[ "$(/bin/bash -c 'echo ${BASH_VERSINFO[0]}')" == 3 ]]; then
  assert_eq "ok" "$(cd "$TEST_TMP" && /bin/bash -c 'for i in $(seq 1 300); do IFS=$'"'"'\t'"'"' read -r a b <<<"$(printf "x\ty\n" | head -n 1)"; done; echo ok')" "here-string reads do not exhaust file descriptors on bash 3.2"
fi
pass "bash 3.2 file descriptor safety"

# macOS /bin/bash 3.2는 명령 인자인 "$(... "{a, b}" ...)" 안 큰따옴표 문자열의 중괄호를 펼친다(#410 — 보드 openable
# 단언이 node에 깨진 JS를 넘겨 로컬 스위트가 끊겼다). CI의 bash 5는 못 잡으므로 따옴표 구조로 검사한다.
B32_DIR="$TEST_TMP/bash32"
mkdir -p "$B32_DIR"
cat >"$B32_DIR/bad.sh" <<'EOF'
V=x
echo "$(node -e "${V} f({ a: 1, b: 2 })")"
f "$(printf '%s' "{\"t\":\"$V\",\"r\":\"x\"}")"
echo "$(echo "{a,
b}")"
EOF
cat >"$B32_DIR/good.sh" <<'EOF'
V=x
x="$(echo "{a, b}")"
[[ "$(echo "{a,b}")" == "{a,b}" ]]
echo "$(jq -cn --arg r "$V" '{r:$r, log:1}')"
echo "$(echo "${V:-a,b}")" "{a, b}"
cat <<EOT
"$(echo "{a, b}")"
EOT
# echo "$(echo "{a, b}")"
EOF
B32_OUT="$(python3 -I "$ROOT/tests/bash32-check.py" "$B32_DIR/bad.sh" 2>&1 || true)"
assert_eq "2 3 4" "$(sed -n 's/.*bad\.sh:\([0-9]*\):.*/\1/p' <<<"$B32_OUT" | tr '\n' ' ' | sed 's/ $//')" "bash 3.2 brace check flags braces inside a quoted command substitution argument"
python3 -I "$ROOT/tests/bash32-check.py" "$B32_DIR/good.sh" >/dev/null || fail "bash 3.2 brace check leaves assignments, [[ ]], single quotes, heredocs and comments alone"
# 붙은 멀티바이트(#1167): "$VAR한글"은 걸고, ${VAR}·주석은 넘긴다. 이 파일이 저장소 검사에 걸리지 않게 printf로 만든다.
printf 'echo "$%s에 저장"\n' LW_HM >"$B32_DIR/glued.sh"
# shellcheck disable=SC2016  # 확장하지 않는 셸 줄을 그대로 쓴다
printf 'echo "${%s}에 저장"\n# "$%s에" 주석\nx=1 # $%s으로\n' LW_HM LW_HM HOME >"$B32_DIR/glued-ok.sh"
assert_contains "$(python3 -I "$ROOT/tests/bash32-check.py" "$B32_DIR/glued.sh" 2>&1 || true)" "glued.sh:1:" "bash 3.2 check flags a multibyte character glued to \$VAR"
python3 -I "$ROOT/tests/bash32-check.py" "$B32_DIR/glued-ok.sh" >/dev/null || fail "bash 3.2 glued check leaves \${VAR} and comments alone"
if [[ -x /bin/bash ]] && [[ "$(/bin/bash -c 'echo ${BASH_VERSINFO[0]}')" == 3 ]]; then
  assert_eq "a b" "$(/bin/bash -c 'echo "$(echo "{a, b}")"' | tr -s ' \n' ' ' | sed 's/ $//')" "bash 3.2 really expands braces the check looks for"
fi
B32_FILES=()
while IFS= read -r f; do B32_FILES+=("$f"); done < <(find "$ROOT/scripts" "$ROOT/tests" "$ROOT/hooks" "$ROOT/templates" "$ROOT/skills" "$ROOT/.ai-harness" -name '*.sh' -not -path '*/fixtures/*' 2>/dev/null)
python3 -I "$ROOT/tests/bash32-check.py" "${B32_FILES[@]}" || fail "shell files avoid braces that bash 3.2 expands inside quoted command substitutions"
pass "bash 3.2 brace expansion safety"

# 저장소 헬퍼(#614): 설정을 프로세스 없이 써도 git이 읽는 user·origin·커밋 하나는 그대로이고, 저장소끼리 .git을 나누지 않는다.
REPO_HELPER="$TEST_TMP/repo-helper"
make_repo "$REPO_HELPER/a" "git@github.com:acme/a.git"
make_repo "$REPO_HELPER/b"
make_repo "$REPO_HELPER/c" "/path/with;semicolon/r.git"
for r in a b c; do
  assert_eq "test@example.com" "$(git -C "$REPO_HELPER/$r" config user.email)" "make_repo $r sets the test user email"
  assert_eq "test" "$(git -C "$REPO_HELPER/$r" config user.name)" "make_repo $r sets the test user name"
  assert_eq "1" "$(git -C "$REPO_HELPER/$r" log --oneline | wc -l | tr -d ' ')" "make_repo $r makes exactly one commit"
done
assert_eq "git@github.com:acme/a.git" "$(git -C "$REPO_HELPER/a" remote get-url origin)" "make_repo writes the origin url"
assert_eq "/path/with;semicolon/r.git" "$(git -C "$REPO_HELPER/c" remote get-url origin)" "make_repo keeps an origin url that needs quoting"
assert_eq "" "$(git -C "$REPO_HELPER/b" remote)" "make_repo without origin adds no remote"
[[ "$(git -C "$REPO_HELPER/a" rev-parse --absolute-git-dir)" != "$(git -C "$REPO_HELPER/b" rev-parse --absolute-git-dir)" ]] \
  || fail "two make_repo repositories share a .git"
assert_eq "true" "$(git -C "$PROJECT_WORKTREE" rev-parse --is-inside-work-tree)" "make_project_repo makes the linked worktree"
assert_eq "git@github.com:acme/service.git" "$(git -C "$PROJECT_REPO" remote get-url origin)" "make_project_repo keeps the acme/service origin"
pass "repository helpers keep the user, origin, single commit and a separate .git"

# 실패로 끝난 영역도 cleanup이 자기 $TEST_TMP와 그 경로를 인자에 가진 백그라운드 프로세스를 남기지 않는다(#614 정리 경로 축소 뒤).
cat >"$TEST_TMP/cleanup-fail.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$2/tests/lib.sh"
printf '%s\n' "$TEST_TMP" >"$1"
bash -c 'while :; do sleep 1; done' "$TEST_TMP/left-running" >/dev/null 2>&1 &
fail "intentional failure"
EOF
chmod +x "$TEST_TMP/cleanup-fail.sh"
CLEANUP_FAIL_RC=0
TMPDIR="$TEST_TMP" "$TEST_TMP/cleanup-fail.sh" "$TEST_TMP/cleanup-fail.path" "$ROOT" >/dev/null 2>&1 || CLEANUP_FAIL_RC=$?
assert_eq "1" "$CLEANUP_FAIL_RC" "a failing area exits 1"
CLEANUP_FAIL_TMP="$(<"$TEST_TMP/cleanup-fail.path")"
assert_contains "$CLEANUP_FAIL_TMP" "/ai-harness-tests." "the failing area used its own test temp"
[[ ! -e "$CLEANUP_FAIL_TMP" ]] || fail "a failing area leaves its test temp: $CLEANUP_FAIL_TMP"
CLEANUP_FAIL_LEFT=""
for _ in $(seq 1 30); do
  CLEANUP_FAIL_LEFT="$(pgrep -f "$CLEANUP_FAIL_TMP/left-running" || true)"
  [[ -n "$CLEANUP_FAIL_LEFT" ]] || break
  sleep 0.1
done
assert_eq "" "$CLEANUP_FAIL_LEFT" "a failing area leaves no process with its test temp in the arguments"
pass "a failing area removes its test temp and background processes"

# #1296: 스킬 목록은 설명을 앞 250자쯤에서 자른다. 호출 문구("Use for"·"Use when")가 그 안에서 시작해야 모델이 본다.
desc_late="$(python3 - "$ROOT"/skills/*/SKILL.md <<'PY'
import re, sys
for path in sys.argv[1:]:
    m = re.search(r"^description: (.*)$", open(path, encoding="utf-8").read(), re.M)
    if not m:
        continue
    d = m.group(1)
    hits = [i for i in (d.find("Use for"), d.find("Use when")) if i >= 0]
    if hits and min(hits) > 200:
        print(f"{path.rsplit('/skills/', 1)[1]}: trigger starts at {min(hits)}")
PY
)"
assert_eq "" "$desc_late" "skill trigger sentences start within the first 200 characters of the description"
qa_desc="$(sed -n 's/^description: //p' "$ROOT/skills/qa/SKILL.md")"
qa_head="$(python3 -c 'import sys; print(sys.argv[1][:250])' "$qa_desc")"
assert_contains "$qa_head" "버그 있는지 확인해줘" "the qa listing shows its plain bug-check trigger"
pass "skill descriptions front-load their trigger phrases (#1296)"

finish_tests
