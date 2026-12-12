#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — general 워크플로(#1019): 참조 전수표·라우팅 가드·담당 표·잔존 참조 검사·리뷰를 거친 publish, 그래프 검사기
# 실행: bash tests/run.sh workflow-general
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

GENERAL_GRAPH="$ROOT/templates/general/references/general-graph.json"
VALIDATE="$ROOT/scripts/validate-general-graph.sh"
run_dir() { (cd "$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")" && pwd -P); }
transitions() { run_state '[.history[] | .from + "->" + .to] | join(" ")'; }
assert_not_contains() { [[ "$1" != *"$2"* ]] || fail "$3 (unexpected: $2)"; }
tree_of() { git -C "$DRIVER_REPO" status --porcelain; git -C "$DRIVER_REPO" rev-parse HEAD; }

# docs/old를 여러 자리에서 부르는 저장소. gen.log는 추적하지만 .gitignore에도 있고, notes.txt는 추적하지 않는다.
gen_repo() { # scenario approval
  new_driver_repo "$1"
  with_policy "" "$2"
  mkdir -p "$DRIVER_REPO/docs/old" "$DRIVER_REPO/.claude/commands"
  printf 'guide\n' >"$DRIVER_REPO/docs/old/guide.md"
  printf '# Demo\n\nsee docs/old/guide.md\n' >"$DRIVER_REPO/README.md"
  printf 'read docs/old first\n' >"$DRIVER_REPO/.claude/commands/x.md"
  printf 'moved docs/old once\n' >"$DRIVER_REPO/CHANGELOG.md"
  printf 'docs/old\n' >"$DRIVER_REPO/gen.log"
  printf 'gen.log\n' >"$DRIVER_REPO/.gitignore"
  jq '.managed_files = {".claude/commands/x.md": {content_sha256: "0", template_version: "0"}}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_TMP/m.json"
  mv "$DRIVER_TMP/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" add -f -A && git -C "$DRIVER_REPO" commit -qm facts
  printf 'todo docs/old\n' >"$DRIVER_REPO/notes.txt"
}
discover_json() { # old new action
  jq -nc --arg o "$1" --arg n "$2" --arg a "$3" '{summary: "contract", targets: [{old: $o, new: $n, action: $a}], protected_files: [".claude/commands/x.md"]}'
}
brief_json() { # route old new keep-json [role] [ask-json]
  jq -nc --arg r "$1" --arg o "$2" --arg n "$3" --argjson k "$4" --arg role "${5:-docs-updater}" --argjson ask "${6:-[]}" \
    '{route: {workflow: $r, reason: "이유 한 줄"}, old_references: [{old: $o, new: $n, keep: $k, out_of_scope_reason: ""}],
      owners: [{path: "docs/new", role: $role, admin_review: false}, {path: ".claude/commands/x.md", role: "maintainer", admin_review: true}], ask: $ask}'
}
KEEP_LOG='[{"path":"CHANGELOG.md","reason":"지난 기록"}]'
REWRITE="perl -pi -e 's{docs/old}{docs/new}g' README.md .claude/commands/x.md gen.log notes.txt"
MOVE="mv docs/old docs/new && $REWRITE"
# 가짜 CLI가 읽는 값은 driver()가 넘기지 않으므로 내보낸다.
export FAKE_DISCOVER="" FAKE_BRIEF_EXTRA="" FAKE_BRIEF_EXTRA_REWRITE="" FAKE_DELIVER_SH="" FAKE_REPAIR_SH=""
gen_start() { driver start --workflow general --runtime codex --request "docs/old를 docs/new로 옮긴다"; }

# D2: 그래프 계약. 검사 통과만으로 publish하거나 review·반려·실패 전이가 빠진 그래프는 거부한다.
assert_eq "general graph is valid" "$("$VALIDATE" "$GENERAL_GRAPH" 2>&1)" "the general graph is valid"
rc=0; "$VALIDATE" >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "the general graph validator needs a graph path"
BAD="$TEST_TMP/bad-graph.json"
bad_graph() { # jq-filter message
  jq "$1" "$GENERAL_GRAPH" >"$BAD"
  rc=0; "$VALIDATE" "$BAD" >/dev/null 2>&1 || rc=$?
  assert_eq 1 "$rc" "$2"
}
bad_graph '.transitions += [{from: "verify", to: "publish", when: "required_checks_pass"}]' "verify may not publish without a review"
bad_graph '.transitions |= map(select((.from == "verify" and .to == "review") | not))' "a general graph without verify -> review is invalid"
bad_graph '.transitions |= map(select((.from == "review" and .to == "publish") | not))' "a general graph without review -> publish is invalid"
bad_graph '.transitions += [{from: "repair", to: "publish", when: "repaired"}]' "publish may not skip the review after a repair"
bad_graph '.transitions |= map(select(.when != "routed_to_other_workflow"))' "a general graph without the routing hand-off is invalid"
bad_graph '.transitions |= map(select(.when != "required_checks_fail"))' "a general graph without the failed-check edge is invalid"
bad_graph '.transitions |= map(select(.when != "ui_unverified"))' "a general graph without the ui_unverified edge is invalid"
bad_graph '.transitions += [{from: "brief", to: "deliver", when: "small_change"}]' "a write node before approval is invalid"
bad_graph '.nodes.discover.write = true' "a write-capable discover is invalid"
bad_graph '.nodes.discover.commands = true' "discover may not open Bash before approval"
pass "general graph contract"

# 워크플로 이름: usage와 모르는 이름
new_driver_repo gen_issue
driver start --workflow no-such-workflow --request x
assert_eq 2 "$DRIVER_RC" "an unknown workflow is a usage error"
assert_contains "$DRIVER_OUT" "unknown workflow: no-such-workflow" "the unknown workflow is named"
assert_contains "$DRIVER_OUT" "--workflow feature|bug-fix|general|review" "usage lists general"
driver start --workflow general --issue 12
assert_eq 2 "$DRIVER_RC" "general does not take --issue"
pass "general workflow name"

# B1·B3: 이동. 전수표에 참조가 모두 실리고, 이유를 적어 남긴 파일만 잔존 검사에서 빠진다.
gen_repo gen_move human
FAKE_DISCOVER="$(discover_json docs/old docs/new move)"
FAKE_BRIEF_EXTRA="$(brief_json general docs/old docs/new "$KEEP_LOG")"
FAKE_DELIVER_SH="$MOVE"
gen_start
assert_eq 10 "$DRIVER_RC" "a general brief waits for approval: $DRIVER_OUT"
assert_contains "$DRIVER_OUT" "== Change Brief" "the brief is titled Change Brief"
refs="$(<"$(run_dir)/references.md")"
for ref in "README.md:3" "CHANGELOG.md:1" "gen.log:1" "notes.txt:1"; do
  assert_contains "$refs" "- $ref" "references.md lists every reference"
  assert_contains "$DRIVER_OUT" "- $ref" "the brief shows every reference"
done
assert_contains "$refs" "- .claude/commands/x.md:1 (관리 파일)" "a managed file is marked in the table"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "- README.md:3" "the brief node receives the table"
assert_contains "$DRIVER_OUT" "CHANGELOG.md — 지난 기록" "the brief shows the kept reference with its reason"
assert_contains "$DRIVER_OUT" "| docs/new | docs-updater |" "the brief shows the owner table"
assert_contains "$DRIVER_OUT" "관리자 검토가 필요한 경로: .claude/commands/x.md" "the brief shows the paths for admin review"
say_in_claude "승인"
driver resume
assert_eq 0 "$DRIVER_RC" "the move finishes: $DRIVER_OUT"
assert_eq "discover->brief brief->approval approval->deliver deliver->verify verify->review review->publish publish->remote_ci remote_ci->done" "$(transitions)" "the move goes through verify and review"
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "| docs/new | docs-updater |" "deliver receives the owner table"
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "do not change a path no row covers" "deliver reports a path without an owner"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "Code that adds or changes behavior" "review blocks new behavior mixed into the change"
pass "general move keeps only approved references"

# B2: 참조가 남으면 verify가 파일:줄을 내고 실패해 repair로 간다. 관리하지 않는 새 파일(추적 안 됨)과 추적·무시 파일도 본다.
gen_repo gen_left auto
FAKE_DELIVER_SH="mv docs/old docs/new && perl -pi -e 's{docs/old}{docs/new}g' README.md .claude/commands/x.md"
FAKE_REPAIR_SH="$REWRITE"
gen_start
assert_eq 0 "$DRIVER_RC" "the leftover reference is repaired: $DRIVER_OUT"
assert_contains "$(transitions)" "deliver->verify verify->repair repair->verify verify->review" "a leftover reference goes to repair before review"
log_text="$(cat "$(run_dir)"/verify-0.check*.log)"
assert_contains "$log_text" "gen.log:1" "a tracked but ignored file is checked"
assert_contains "$log_text" "notes.txt:1" "an untracked file is checked"
assert_not_contains "$log_text" "CHANGELOG.md" "the kept file is not reported"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "notes.txt:1" "repair receives the file and line"
pass "general leftover reference fails verify"

# B4: 러너가 만든 검사 명령을 직접 돌린다 — 새 이름이 옛 이름을 포함하는 이동, 공백·작은따옴표 경로, git grep 오류.
gen_check() { # scenario old new keep-json → CHECK
  gen_repo "$1" human
  FAKE_DISCOVER="$(discover_json "$2" "$3" move)"
  FAKE_BRIEF_EXTRA="$(brief_json general "$2" "$3" "$4")"
  gen_start
  assert_eq 10 "$DRIVER_RC" "the brief of $1 waits for approval: $DRIVER_OUT"
  CHECK="$(run_state '[.checks[] | select(contains("git "))][0]')"
}
run_check() { CHECK_RC=0; CHECK_OUT="$(cd "$DRIVER_REPO" && bash -c "$CHECK" 2>&1)" || CHECK_RC=$?; }
gen_check gen_nested docs/old catalog/docs/old '[]'
perl -pi -e 's{docs/old}{catalog/docs/old}g' "$DRIVER_REPO"/{README.md,CHANGELOG.md,gen.log,notes.txt,.claude/commands/x.md}
run_check
assert_eq "0:" "$CHECK_RC:$CHECK_OUT" "a new name that contains the old one is not a leftover"
printf 'catalog/docs/old then docs/old\n' >>"$DRIVER_REPO/README.md"
run_check
assert_eq 1 "$CHECK_RC" "the old name next to the new one is a leftover"
assert_contains "$CHECK_OUT" "README.md:4" "the leftover is reported with its line"
gen_check gen_quote "it's old/dir" "it's new/dir" '[{"path":"my '"'"'kept'"'"' notes.md","reason":"기록"}]'
run_check
assert_eq "0:" "$CHECK_RC:$CHECK_OUT" "a quoted path without references passes"
printf "x it's old/dir\n" >"$DRIVER_REPO/my 'kept' notes.md"
run_check
assert_eq "0:" "$CHECK_RC:$CHECK_OUT" "a kept path with spaces and quotes is excluded"
printf "x it's old/dir\n" >"$DRIVER_REPO/other note.md"
run_check
assert_eq 1 "$CHECK_RC" "a path with a space and a quote is searched"
assert_contains "$CHECK_OUT" "other note.md:1" "the file with a space is reported"
assert_not_contains "$CHECK_OUT" "kept" "the kept file is not reported"
CHECK_RC=0; mkdir -p "$TEST_TMP/no-repo"; (cd "$TEST_TMP/no-repo" && GIT_CEILING_DIRECTORIES="$TEST_TMP" bash -c "$CHECK" >/dev/null 2>&1) || CHECK_RC=$?
[[ "$CHECK_RC" != 0 ]] || fail "a git grep error must fail the check"
pass "general reference check command"

# B5: discover가 낸 대상을 빠뜨리거나, 남기는 이유가 없거나, 저장소 전체를 남기는 Brief는 다시 요청하고 한도를 넘으면 끝난다.
gen_repo gen_gap human
FAKE_DISCOVER="$(discover_json docs/old docs/new move)"
FAKE_BRIEF_EXTRA="$(brief_json general docs/other docs/new '[]')"
FAKE_BRIEF_EXTRA_REWRITE="$(brief_json general docs/old docs/new "$KEEP_LOG")"
gen_start
assert_eq 10 "$DRIVER_RC" "the rewritten brief is accepted: $DRIVER_OUT"
assert_contains "$DRIVER_OUT" "old_references has no entry for: docs/old" "a dropped target is named"
FAKE_BRIEF_EXTRA_REWRITE=""
gap_case() { # scenario keep-json message
  gen_repo "$1" human
  FAKE_BRIEF_EXTRA="$(brief_json general docs/old docs/new "$2")"
  gen_start
  assert_eq 30 "$DRIVER_RC" "$3"
  assert_contains "$DRIVER_OUT" "rejected after 2 rewrites" "$3"
  assert_eq "[]" "$(run_state '[.history[] | select(.to == "approval")] | tojson')" "$3 (no approval)"
}
gap_case gen_gap_reason '[{"path":"CHANGELOG.md","reason":" "}]' "a kept path without a reason is rejected"
gap_case gen_gap_root '[{"path":"./","reason":"전부"}]' "a kept path that covers the repository is rejected"
pass "general brief gaps"

# C1·C2: 새 동작·결함 수정은 승인 모드와 상관없이 승인 전에 돌려보낸다. 파일도 커밋도 바뀌지 않는다.
route_case() { # scenario approval route
  gen_repo "$1" "$2"
  FAKE_BRIEF_EXTRA="$(brief_json "$3" docs/old docs/new '[]')"
  before="$(tree_of)"
  gen_start
  assert_eq 20 "$DRIVER_RC" "a $3 request is returned under $2: $DRIVER_OUT"
  assert_eq "discover->brief brief->user_decision" "$(transitions)" "a $3 request never reaches approval"
  assert_contains "$DRIVER_OUT" "start --workflow $3 --request-file" "the command to start $3 is printed"
  assert_contains "$DRIVER_OUT" "이유 한 줄" "the reason is printed"
  assert_contains "$(<"$(run_dir)/request.md")" "docs/old를 docs/new로 옮긴다" "the request is kept for the other workflow"
  assert_eq "$before" "$(tree_of)" "a returned request changes nothing"
}
route_case gen_route_auto auto feature
route_case gen_route_human human feature
route_case gen_route_bug auto bug-fix
pass "general routes new behavior and defects away"

# C3: 담당이 없는 경로는 결정으로 묻는다. 묻지 않으면 Brief를 다시 요청한다.
gen_repo gen_owner_ask auto
FAKE_BRIEF_EXTRA="$(brief_json general docs/old docs/new '[]' none '[{"id":"D1","question":"docs/new 담당은?","options":[{"key":"A","text":"docs-updater"},{"key":"B","text":"developer"}],"recommended":"A","rationale":"문서","depends_on":[]}]')"
gen_start
assert_eq "10:waiting_decision" "$DRIVER_RC:$(run_state .status)" "a path without an owner waits for a decision: $DRIVER_OUT"
gen_repo gen_owner_none auto
FAKE_BRIEF_EXTRA="$(brief_json general docs/old docs/new '[]' none)"
gen_start
assert_eq 30 "$DRIVER_RC" "a path without an owner and without a question is rejected"
assert_contains "$DRIVER_OUT" "docs/new" "the path without an owner is named"
pass "general owners"

# D1: 검사가 통과해도 reviewer가 막으면 publish하지 않는다. 수리 뒤 다시 검사·리뷰해 0건일 때만 publish한다.
gen_repo gen_review_once auto
FAKE_BRIEF_EXTRA="$(brief_json general docs/old docs/new "$KEEP_LOG")"
FAKE_DELIVER_SH="$MOVE; echo extra >extra.txt" FAKE_REPAIR_SH="rm extra.txt"
gen_start
assert_eq 0 "$DRIVER_RC" "the repaired change finishes: $DRIVER_OUT"
assert_contains "$(transitions)" "verify->review review->repair repair->verify verify->review review->publish" "publish waits for a clean review"
pass "general publish waits for the review"

# 대상 없음: 옮기거나 지우는 이름이 없는 변경도 같은 흐름을 탄다. 잔존 검사는 만들지 않는다.
gen_repo gen_no_target human
FAKE_DISCOVER='{"summary":"contract","targets":[],"protected_files":[]}'
FAKE_BRIEF_EXTRA='{"route":{"workflow":"general","reason":"규칙 문서 정리"},"old_references":[],"owners":[{"path":"AGENTS.md","role":"maintainer","admin_review":false}]}'
gen_start
assert_eq 10 "$DRIVER_RC" "a change without a target waits for approval: $DRIVER_OUT"
assert_contains "$(<"$(run_dir)/references.md")" "대상 없음" "the table says there is no target"
assert_eq '["true"]' "$(run_state '.checks | tojson')" "no reference check is added without a target"
pass "general change without a target"

# A1: 카탈로그의 general 세 항목은 kind가 없어 코드·기획 저장소 모두에 들어간다. 배치하고 기록하면 managed_files에 남는다.
GENERAL_FILES=".agents/skills/general/SKILL.md .ai-harness/workflows/general-graph.json .claude/commands/general.md"
for kind in code product; do
  SYNC_ROOT="$TEST_TMP/sync-$kind"
  mkdir -p "$SYNC_ROOT/.ai-harness"
  jq -n --arg k "$kind" '{project_id: "demo", level: "standard", integrations: ["claude", "codex"], stacks: [], managed_files: {}} + if $k == "product" then {kind: "product"} else {} end' \
    >"$SYNC_ROOT/.ai-harness/harness.json"
  added="$("$ROOT/scripts/harness-sync-state.sh" plan --root "$SYNC_ROOT" --catalog "$ROOT/templates/managed-files.json" | jq -r '[.items[] | select(.action == "add" and (.path | test("general"))) | .path] | sort | join(" ")')"
  assert_eq "$GENERAL_FILES" "$added" "a $kind repository gets the general graph and both entry points"
done
place_args=() record_args=()
for f in $GENERAL_FILES; do place_args+=(--path "$f"); record_args+=(--file "$f"); done
"$ROOT/scripts/place-managed-file.sh" --root "$SYNC_ROOT" "${place_args[@]}" >/dev/null
"$ROOT/scripts/harness-sync-state.sh" record --root "$SYNC_ROOT" --version 0.131.0 "${record_args[@]}" >/dev/null
assert_eq "$GENERAL_FILES" "$(jq -r '[.managed_files | keys[] | select(test("general"))] | join(" ")' "$SYNC_ROOT/.ai-harness/harness.json")" "the placed general files are managed"
pass "general managed files for both repository kinds"

# A2: harness-init이 AGENTS.md에 진입점·페르소나·작은 일 기준을 쓰게 하고, 기존 저장소에는 제안만 한다. 이 저장소 AGENTS.md에도 같은 세 가지가 있다.
INIT="$(<"$ROOT/skills/harness-init/SKILL.md")" AGENTS="$(<"$ROOT/AGENTS.md")"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 찾는다
{
  assert_contains "$INIT" '위 일곱 워크플로의 진입점 14개' "harness-init counts the general entry points"
  assert_contains "$INIT" '| maintainer | `gpt-5.6-terra`, `medium` | `sonnet` |' "harness-init maps the maintainer model"
  # developer가 없는 기획 저장소에서도 README와 규칙 문서 폴더에 담당이 있어야 한다.
  MAINTAINER_SCOPE="$(grep -A1 -F -- '- **maintainer 페르소나**' <<<"$INIT" | tail -n 1)"
  assert_contains "$MAINTAINER_SCOPE" '루트 규칙 문서(`AGENTS.md`·`CLAUDE.md`·README)' "the maintainer default scope covers the root README"
  assert_contains "$MAINTAINER_SCOPE" '저장소가 지정한 규칙 문서 폴더' "the maintainer default scope covers the rule document folders"
  assert_contains "$MAINTAINER_SCOPE" '`git mv`' "the maintainer default scope covers moves"
  assert_contains "$MAINTAINER_SCOPE" '다른 페르소나 범위와 겹치면 그 페르소나에 남긴다' "an overlapping path stays with the other persona"
  assert_contains "$INIT" '**작은 일 기준**' "harness-init writes the small-change rule"
  assert_contains "$INIT" '**general·maintainer 점검**' "sync only proposes the protected files"
  assert_contains "$AGENTS" '| `/general` | 프로젝트 로컬 |' "AGENTS.md lists /general"
  assert_contains "$AGENTS" '| maintainer |' "AGENTS.md lists maintainer"
  assert_contains "$AGENTS" '바꾸는 파일이 1~2개이고 이동·삭제가 없고 규칙 문서가 아니면' "AGENTS.md has the small-change rule"
}
for f in general-graph.json workflow-driver.sh; do
  src="$(find "$ROOT/templates" -name "$f")"
  cmp -s "$src" "$ROOT/.ai-harness/workflows/$f" || fail "$f is the template copy"
done
pass "general entry points and maintainer are documented"

finish_tests
