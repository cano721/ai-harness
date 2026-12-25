#!/usr/bin/env bash
# 회귀 테스트 — 기획 멤버의 팀 스킬·명령을 workspace .claude/에 잇는 scripts/workspace-link.sh(#1356):
# 계획(plan, 읽기 전용)·적용(apply)·기존 파일 불변·링크 실패 대체 안내·규칙 문서 상태·인자 오류.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

LINK="$ROOT/scripts/workspace-link.sh"

put() { # file content
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" >"$1"
}

new_ws() { # dir <path:kind>... — kind가 bare면 harness:false 멤버
  local dir="$1" spec members="[]"
  shift
  mkdir -p "$dir/.ai-harness"
  for spec in "$@"; do
    mkdir -p "$dir/${spec%:*}"
    members="$(jq -c --arg p "${spec%:*}" --arg k "${spec##*:}" \
      '. + [if $k == "bare" then {path:$p, harness:false} else {path:$p, kind:$k, harness:true} end]' <<<"$members")"
  done
  jq -n --argjson m "$members" '{kind:"workspace", workspace_id:"acme", members:$m}' >"$dir/.ai-harness/workspace.json"
}

snapshot() { # dir — 파일·폴더·링크 대상·내용
  (cd "$1" && find . | LC_ALL=C sort | while IFS= read -r p; do
    if [[ -L "$p" ]]; then printf '%s -> %s\n' "$p" "$(readlink "$p")"
    elif [[ -f "$p" ]]; then printf '%s %s\n' "$p" "$(cksum <"$p")"
    else printf '%s/\n' "$p"; fi
  done)
}

item() { # json name — status/reason
  jq -r --arg n "$2" '[.items[] | select(.name == $n) | .status + (if (.reason // "") == "" then "" else "/" + .reason end)] | join(" ")' <<<"$1"
}

run_rc() { # 인자 그대로. stdout은 RC_OUT, stderr는 RC_ERR, 종료 코드는 RC
  RC=0
  RC_OUT="$(bash "$LINK" "$@" 2>"$TEST_TMP/rc.err")" || RC=$?
  RC_ERR="$(<"$TEST_TMP/rc.err")"
}

# AC6: sync는 plan만 돌리므로 plan이 무엇이든 쓰면 승인 없이 파일이 생긴다.
WS="$TEST_TMP/ws"
new_ws "$WS" plan:product svc:code
make_repo "$WS/plan"
put "$WS/plan/.claude/skills/team-a/SKILL.md" "team a"
put "$WS/plan/.claude/skills/with space/SKILL.md" "spaced"
put "$WS/plan/.claude/skills/no-skill-file/README.md" "not a skill"
put "$WS/plan/.claude/commands/go.md" "go"
put "$WS/plan/.claude/commands/ns/sub.md" "sub"
put "$WS/plan/.claude/commands/notes.txt" "not a command"
put "$WS/svc/.claude/skills/dev-a/SKILL.md" "code member"
git -C "$WS/plan" add -A
git -C "$WS/plan" commit -q -m skills
BEFORE="$(snapshot "$WS")"
run_rc plan --root "$WS"
assert_eq "0" "$RC" "plan exits 0"
assert_eq "$BEFORE" "$(snapshot "$WS")" "plan writes nothing"
assert_eq '["plan"]' "$(jq -c '.members' <<<"$RC_OUT")" "plan targets only the planning member"
assert_eq "commands:go.md commands:ns skills:team-a skills:with space" \
  "$(jq -r '[.items[] | "\(.type):\(.name)"] | sort | join(" ")' <<<"$RC_OUT")" "plan lists skill folders, command files, and command namespaces"
assert_eq "new" "$(jq -r '[.items[].status] | unique | join(",")' <<<"$RC_OUT")" "unlinked items are new"
assert_eq ".claude/skills/team-a ../../plan/.claude/skills/team-a" \
  "$(jq -r '.items[] | select(.name == "team-a") | "\(.link) \(.target)"' <<<"$RC_OUT")" "plan shows the link and its relative target"
assert_eq "[]" "$(jq -c '.fallback' <<<"$RC_OUT")" "plan has no fallback"
pass "workspace link plan lists the planning member's items without writing (#1356)"

# AC1: 링크로 원본이 읽히고 멤버 저장소는 바뀌지 않아야 한다.
run_rc apply --root "$WS" --member plan
assert_eq "0" "$RC" "apply exits 0"
assert_eq "created" "$(jq -r '[.items[].status] | unique | join(",")' <<<"$RC_OUT")" "apply creates every new item"
assert_eq "../../plan/.claude/skills/team-a" "$(readlink "$WS/.claude/skills/team-a")" "the skill link is relative"
assert_eq "../../plan/.claude/commands/go.md" "$(readlink "$WS/.claude/commands/go.md")" "the command link is relative"
assert_eq "team a" "$(<"$WS/.claude/skills/team-a/SKILL.md")" "the skill reads through the link"
assert_eq "spaced" "$(<"$WS/.claude/skills/with space/SKILL.md")" "a name with a space links"
assert_eq "sub" "$(<"$WS/.claude/commands/ns/sub.md")" "a command namespace reads through the link"
assert_eq "" "$(git -C "$WS/plan" status --porcelain)" "the member repository stays clean"
pass "workspace link apply creates relative links (#1356)"

# AC9: 다시 돌려도 같은 결과여야 sync가 매번 제안하지 않는다.
BEFORE="$(snapshot "$WS")"
run_rc apply --root "$WS" --member plan
assert_eq "0 linked" "$RC $(jq -r '[.items[].status] | unique | join(",")' <<<"$RC_OUT")" "a second apply finds everything linked"
assert_eq "$BEFORE" "$(snapshot "$WS")" "a second apply changes nothing"
pass "workspace link apply is idempotent (#1356)"

# AC2: 사용자가 둔 파일·폴더·끊긴 링크는 그대로 두고 나머지만 잇는다.
KEEP="$TEST_TMP/keep"
new_ws "$KEEP" group/plan:product
for name in dir broken fresh; do put "$KEEP/group/plan/.claude/skills/$name/SKILL.md" "theirs"; done
put "$KEEP/group/plan/.claude/commands/go.md" "theirs"
put "$KEEP/.claude/commands/go.md" "mine"
put "$KEEP/.claude/skills/dir/SKILL.md" "mine"
ln -s nowhere "$KEEP/.claude/skills/broken"
run_rc apply --root "$KEEP" --member group/plan
assert_eq "0" "$RC" "apply with existing items exits 0"
for name in go.md dir broken; do assert_eq "skipped/exists" "$(item "$RC_OUT" "$name")" "$name is skipped"; done
assert_eq "mine mine nowhere" "$(<"$KEEP/.claude/commands/go.md") $(<"$KEEP/.claude/skills/dir/SKILL.md") $(readlink "$KEEP/.claude/skills/broken")" "existing items keep their content"
assert_eq "created ../../group/plan/.claude/skills/fresh" "$(item "$RC_OUT" fresh) $(readlink "$KEEP/.claude/skills/fresh")" "the remaining item is linked"
pass "workspace link never overwrites an existing item (#1356)"

# AC2: 폴더째 링크해 둔 workspace에 쓰면 링크를 타고 멤버 저장소에 파일이 생긴다.
WHOLE="$TEST_TMP/whole"
new_ws "$WHOLE" plan:product other:product
put "$WHOLE/plan/.claude/skills/team-a/SKILL.md" "a"
put "$WHOLE/other/.claude/skills/team-b/SKILL.md" "b"
mkdir -p "$WHOLE/.claude"
ln -s ../plan/.claude/skills "$WHOLE/.claude/skills"
BEFORE="$(snapshot "$WHOLE")"
run_rc apply --root "$WHOLE" --member plan --member other
assert_eq "0 linked" "$RC $(item "$RC_OUT" team-a)" "an item reached through a whole-folder link is linked"
assert_eq "skipped/parent_not_dir" "$(item "$RC_OUT" team-b)" "nothing is written through a linked parent"
assert_eq "$BEFORE" "$(snapshot "$WHOLE")" "a linked parent keeps the member folder unchanged"
FILE_PARENT="$TEST_TMP/file-parent"
new_ws "$FILE_PARENT" plan:product
put "$FILE_PARENT/plan/.claude/skills/team-a/SKILL.md" "a"
put "$FILE_PARENT/.claude" "a file"
run_rc apply --root "$FILE_PARENT" --member plan
assert_eq "0 skipped/parent_not_dir a file" "$RC $(item "$RC_OUT" team-a) $(<"$FILE_PARENT/.claude")" "a parent that is a file is skipped"
pass "workspace link does not write through a linked or non-folder parent (#1356)"

# AC3: Windows처럼 링크를 못 만들면 멈추지 않고 --add-dir를 알리고, 복사본·빈 폴더를 남기지 않는다.
FAIL_BIN="$TEST_TMP/fail-bin"
COPY_BIN="$TEST_TMP/copy-bin"
mkdir -p "$FAIL_BIN" "$COPY_BIN"
printf '#!/bin/sh\nexit 1\n' >"$FAIL_BIN/ln"
# shellcheck disable=SC2016  # 가짜 ln 본문을 그대로 쓴다
printf '#!/bin/sh\nwhile [ $# -gt 2 ]; do shift; done\ncd "$(dirname "$2")" && cp -R "$1" "$2"\n' >"$COPY_BIN/ln"
chmod +x "$FAIL_BIN/ln" "$COPY_BIN/ln"
for bin in "$FAIL_BIN" "$COPY_BIN"; do
  NOLINK="$TEST_TMP/nolink-${bin##*/}"
  new_ws "$NOLINK" plan:product "my plan:product"
  put "$NOLINK/plan/.claude/skills/team-a/SKILL.md" "a"
  put "$NOLINK/plan/.claude/commands/go.md" "go"
  put "$NOLINK/my plan/.claude/skills/team-b/SKILL.md" "b"
  BEFORE="$(snapshot "$NOLINK")"
  RC=0
  RC_OUT="$(PATH="$bin:$PATH" bash "$LINK" apply --root "$NOLINK" --member plan --member "my plan" 2>/dev/null)" || RC=$?
  assert_eq "0 failed" "$RC $(jq -r '[.items[].status] | unique | join(",")' <<<"$RC_OUT")" "${bin##*/}: a link that cannot be made is failed, not an error"
  assert_eq "claude --add-dir plan|claude --add-dir 'my plan'" "$(jq -r '.fallback | join("|")' <<<"$RC_OUT")" "${bin##*/}: the fallback names each member once"
  assert_eq "$BEFORE" "$(snapshot "$NOLINK")" "${bin##*/}: nothing is left behind"
done
pass "workspace link falls back to --add-dir when links are unavailable (#1356)"

# AC4: 규칙 문서는 있을 때만 제안하고, 이미 이어 둔 줄은 다시 제안하지 않는다. 스크립트는 두 파일을 고치지 않는다.
RULES="$TEST_TMP/rules"
new_ws "$RULES" plan:product team/plan:product
put "$RULES/plan/.ai-harness/docs/workspace-rules.md" "rules"
run_rc plan --root "$RULES"
assert_eq "plan plan/.ai-harness/docs/workspace-rules.md @plan/.ai-harness/docs/workspace-rules.md no_file no_file" \
  "$(jq -r '.rules[] | "\(.member) \(.path) \(.import_line) \(.claude_md) \(.agents_md)"' <<<"$RC_OUT")" "only the member with a rules document is proposed"
rules_state() { bash "$LINK" plan --root "$RULES" --member plan | jq -r '.rules[] | "\(.claude_md) \(.agents_md)"'; }
# 다른 멤버의 경로와 코드 표시 안의 줄은 import가 아니다.
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
put "$RULES/CLAUDE.md" '@AGENTS.md
예: `@plan/.ai-harness/docs/workspace-rules.md`'
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
put "$RULES/AGENTS.md" '`team/plan/.ai-harness/docs/workspace-rules.md`를 읽는다'
assert_eq "missing missing" "$(rules_state)" "another member's path or a quoted example is not a pointer"
printf '@plan/.ai-harness/docs/workspace-rules.md\n' >>"$RULES/CLAUDE.md"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
printf '작업 전 `plan/.ai-harness/docs/workspace-rules.md`를 Read한다.\n' >>"$RULES/AGENTS.md"
BEFORE="$(snapshot "$RULES")"
assert_eq "present present" "$(rules_state)" "an existing import and pointer are present"
bash "$LINK" apply --root "$RULES" --member plan >/dev/null
assert_eq "$BEFORE" "$(snapshot "$RULES")" "apply does not edit CLAUDE.md or AGENTS.md"
run_rc plan --root "$WS"
assert_eq "[]" "$(jq -c '.rules' <<<"$RC_OUT")" "a member without the document proposes nothing"
pass "workspace link reports the shared rules document state (#1356)"

# AC5: 기획 멤버가 없으면 지금과 같은 결과여야 한다. 하네스 없는 멤버는 규칙 문서가 있어도 기획 멤버가 아니다.
NONE="$TEST_TMP/none"
new_ws "$NONE" svc:code raw:bare
put "$NONE/svc/.claude/skills/dev-a/SKILL.md" "code"
put "$NONE/raw/.ai-harness/docs/skill-rules/issue.md" "rules"
put "$NONE/raw/.claude/skills/raw-a/SKILL.md" "raw"
BEFORE="$(snapshot "$NONE")"
run_rc plan --root "$NONE"
assert_eq '0 {"members":[],"items":[],"fallback":[],"rules":[]}' "$RC $(jq -c '{members, items, fallback, rules}' <<<"$RC_OUT")" "no planning member means empty results"
assert_eq "$BEFORE" "$(snapshot "$NONE")" "no planning member means no files"
pass "workspace link is a no-op without a planning member (#1356)"

# AC8: 고른 멤버만 잇고, 같은 이름은 먼저 적은 멤버가 갖는다.
MULTI="$TEST_TMP/multi"
new_ws "$MULTI" one:product two:product three:product
for m in one two three; do
  put "$MULTI/$m/.claude/skills/shared/SKILL.md" "$m"
  put "$MULTI/$m/.claude/skills/only-$m/SKILL.md" "$m"
done
run_rc apply --root "$MULTI" --member two --member one
assert_eq '["two","one"]' "$(jq -c '.members' <<<"$RC_OUT")" "members follow the argument order"
assert_eq "two:created one:skipped/name_conflict" \
  "$(jq -r '[.items[] | select(.name == "shared") | "\(.member):\(.status)\(if (.reason // "") == "" then "" else "/" + .reason end)"] | join(" ")' <<<"$RC_OUT")" "the first member keeps a shared name"
assert_eq "two only-one only-two shared" "$(<"$MULTI/.claude/skills/shared/SKILL.md") $(cd "$MULTI/.claude/skills" && printf '%s\n' * | tr '\n' ' ' | sed 's/ $//')" "only the chosen members are linked"
pass "workspace link connects only the chosen members (#1356)"

# AC10: 잘못 부른 호출은 아무것도 쓰지 않고 이유를 남긴다.
BEFORE="$(snapshot "$NONE")"
for args in "apply --root $NONE --member svc" "apply --root $NONE --member raw" "apply --root $NONE --member nope" "apply --root $NONE" \
  "plan --root $NONE --member svc" "plan" "plan --root $NONE/svc" "plan --root $NONE/missing" "link --root $NONE" "plan --root $NONE --force" "apply --root $NONE --member"; do
  # shellcheck disable=SC2086  # 인자 목록으로 나눈다($TEST_TMP에는 공백이 없다)
  run_rc $args
  assert_eq "2" "$RC" "exit 2: ${args//$TEST_TMP/}"
  [[ -n "$RC_ERR" && -z "$RC_OUT" ]] || fail "the reason goes to stderr: ${args//$TEST_TMP/}"
done
assert_eq "$BEFORE" "$(snapshot "$NONE")" "a rejected call writes nothing"
BEFORE="$(snapshot "$MULTI")"
run_rc apply --root "$MULTI" --member three --member nope
assert_eq "2" "$RC" "one bad member rejects the whole call"
assert_eq "$BEFORE" "$(snapshot "$MULTI")" "a valid member is not linked when another one is rejected"
pass "workspace link rejects bad arguments without writing (#1356)"

finish_tests
