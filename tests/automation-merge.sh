#!/usr/bin/env bash
# 회귀 테스트 — 자동 병합: 검증된 무인 PR의 opt-in 병합
# 실행: bash tests/run.sh automation-merge
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"


# 자동 병합(opt-in): 내용 판정은 로컬 git 객체로, 병합은 호스트 상태(같은 head·대상 브랜치·CI 통과·사람 활동 없음)를 본 뒤에.
AM_REPO="$TEST_TMP/am-repo"
make_repo "$AM_REPO" https://github.com/acme/am.git
git -C "$AM_REPO" checkout -q -b develop
mkdir -p "$AM_REPO/.ai-harness/workflows" "$AM_REPO/.ai-harness/docs"
# 저장소 auto_merge 설정 없이 사용자 설정만으로 동작한다(#250).
jq -n '{project_id:"am-svc",harness_version:"0.1.0",git_policy:"pr-only",managed_files:{}}' >"$AM_REPO/.ai-harness/harness.json"
printf '# rules\n' >"$AM_REPO/AGENTS.md"
printf '# testing\n' >"$AM_REPO/.ai-harness/docs/testing.md"
printf 'x\n' >"$AM_REPO/app.js"
git -C "$AM_REPO" add -A && git -C "$AM_REPO" commit -q -m base
git -C "$AM_REPO" update-ref refs/remotes/origin/develop develop
am_sha() { { shasum -a 256 "$1" 2>/dev/null || sha256sum "$1"; } | awk '{print $1}'; }
am_branch() { git -C "$AM_REPO" checkout -q -B "$1" develop; }
am_commit() { git -C "$AM_REPO" add -A && git -C "$AM_REPO" commit -q -m "$1" && am_head; }
am_head() { # HEAD 커밋 — 느슨한 ref를 읽어 rev-parse exec를 줄인다(#1063). ref 파일이 없으면(packed 등) rev-parse로.
  local r=""
  IFS= read -r r <"$AM_REPO/.git/HEAD" || return 1
  if [[ "$r" == "ref: "* ]]; then
    [[ -f "$AM_REPO/.git/${r#ref: }" ]] || { git -C "$AM_REPO" rev-parse HEAD; return; }
    IFS= read -r r <"$AM_REPO/.git/${r#ref: }" || return 1
  fi
  printf '%s\n' "$r"
}
am_manifest() { jq "$1" "$AM_REPO/.ai-harness/harness.json" >"$AM_REPO/.ai-harness/hj" && mv "$AM_REPO/.ai-harness/hj" "$AM_REPO/.ai-harness/harness.json"; }
am_check() { "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/develop "$@"; }
AM_RUNNER=".ai-harness/workflows/workflow-driver.sh"
am_sync_head() { # 러너를 템플릿 그대로 넣고 manifest 해시를 맞춘 sync 커밋
  am_branch "$1"
  mkdir -p "$AM_REPO/.ai-harness/workflows"
  cp "$ROOT/templates/workflow-driver/workflow-driver.sh" "$AM_REPO/$AM_RUNNER" && chmod 755 "$AM_REPO/$AM_RUNNER"
  am_manifest ".harness_version = \"9.9.9\" | .managed_files[\"$AM_RUNNER\"] = {content_sha256:\"$(am_sha "$AM_REPO/$AM_RUNNER")\"}"
}
am_sync_head s-ok
AM_SYNC_OK="$(am_commit sync)"
assert_eq "ok" "$(am_check --scope sync --head "$AM_SYNC_OK")" "a copy-only sync PR passes"
assert_eq "partial_sync" "$(am_check --scope sync --head "$AM_SYNC_OK" --result partial)" "partial sync needs its own opt-in"
AM_REVIEW='{"review":{"first_pass":"pass","expected":"재발 0"}}'
# 저장소 조정값은 기준 브랜치 manifest에서만 읽는다. 크기 상한은 기본으로 없고, 적힌 값만 상한이 된다(#903).
am_base_with() { # name jq-filter → origin/<name>: develop에 manifest 조정값을 바꾼 기준 브랜치
  git -C "$AM_REPO" checkout -q -B "$1" develop && am_manifest "$2" && git -C "$AM_REPO" commit -q -am "$1"
  git -C "$AM_REPO" update-ref "refs/remotes/origin/$1" "$1"
}
am_on() { # base-name branch → base 위에서 새 브랜치
  git -C "$AM_REPO" checkout -q -B "$2" "$1"
}
am_base_with partial-on '.auto_merge.sync_partial = true'
am_on partial-on s-partial
mkdir -p "$AM_REPO/.ai-harness/workflows"
cp "$ROOT/templates/workflow-driver/workflow-driver.sh" "$AM_REPO/$AM_RUNNER" && chmod 755 "$AM_REPO/$AM_RUNNER"
am_manifest ".harness_version = \"9.9.9\" | .managed_files[\"$AM_RUNNER\"] = {content_sha256:\"$(am_sha "$AM_REPO/$AM_RUNNER")\"}"
AM_PARTIAL="$(am_commit partial)"
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/partial-on --scope sync --head "$AM_PARTIAL" --result partial)" "partial sync passes when the base manifest allows it"
# 키를 \u 이스케이프로 쓴 기준 manifest도 같은 값으로 읽는다 — auto_merge 글자 검사로 jq를 건너뛰는 지름길(#1063)이 값을 놓치지 않는다.
git -C "$AM_REPO" checkout -q -B lines-esc develop
jq -c . "$AM_REPO/.ai-harness/harness.json" | sed 's/^{/{"auto\\u005fmerge":{"harvest_max_lines":60},/' >"$AM_REPO/.ai-harness/hj" \
  && mv "$AM_REPO/.ai-harness/hj" "$AM_REPO/.ai-harness/harness.json"
assert_eq "60" "$(jq -r '.auto_merge.harvest_max_lines' "$AM_REPO/.ai-harness/harness.json")" "escaped-key fixture parses as auto_merge"
git -C "$AM_REPO" commit -q -am lines-esc && git -C "$AM_REPO" update-ref refs/remotes/origin/lines-esc lines-esc
am_on lines-esc h-esc && seq 1 61 >>"$AM_REPO/AGENTS.md"
assert_eq "too_many_lines:61" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/lines-esc --scope project --head "$(am_commit hesc)" --review "$AM_REVIEW")" "an escaped auto_merge key in the base manifest is still read"
am_base_with lines-60 '.auto_merge.harvest_max_lines = 60'
am_on lines-60 h-60 && seq 1 60 >>"$AM_REPO/AGENTS.md"
AM_H60="$(am_commit h60)"
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/lines-60 --scope project --head "$AM_H60" --review "$AM_REVIEW")" "a PR within the repo line cap passes"
am_on lines-60 h-61 && seq 1 61 >>"$AM_REPO/AGENTS.md"
assert_eq "too_many_lines:61" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/lines-60 --scope project --head "$(am_commit h61)" --review "$AM_REVIEW")" "a repo line cap is enforced"
am_base_with lines-999 '.auto_merge.harvest_max_lines = 999'
am_on lines-999 h-999 && seq 1 101 >>"$AM_REPO/AGENTS.md"
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/lines-999 --scope project --head "$(am_commit h999)" --review "$AM_REVIEW")" "no plugin ceiling lowers a repo value"
am_base_with files-big '.auto_merge.harvest_max_files = 1e20'
am_on files-big h-files && for f in a b c d e f; do printf 'x\n' >"$AM_REPO/.ai-harness/docs/$f.md"; done
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/files-big --scope project --head "$(am_commit hfiles)" --review "$AM_REVIEW")" "a huge repo value does not overflow"
am_base_with files-2 '.auto_merge.harvest_max_files = 2'
am_on files-2 h-files3 && for f in a b c; do printf 'x\n' >"$AM_REPO/.ai-harness/docs/$f.md"; done
assert_eq "too_many_files:3" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/files-2 --scope project --head "$(am_commit hfiles3)" --review "$AM_REVIEW")" "a repo file cap is enforced"
am_base_with lines-bad '.auto_merge.harvest_max_lines = "1"'
am_on lines-bad h-bad && seq 1 41 >>"$AM_REPO/AGENTS.md"
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/lines-bad --scope project --head "$(am_commit hbad)" --review "$AM_REVIEW")" "a non-number repo value is ignored"
# 조정값은 사용자 설정 HM_AUTO_MERGE_*로도 정한다. 저장소 값이 함께 있으면 안전한 쪽(작은 상한·엄격한 불리언)을 쓴다.
assert_eq "ok" "$(HM_AUTO_MERGE_SYNC_PARTIAL=1 am_check --scope sync --head "$AM_SYNC_OK" --result partial)" "the user setting allows partial sync without a repo setting"
am_base_with partial-off '.auto_merge.sync_partial = false'
am_on partial-off s-partial-off
mkdir -p "$AM_REPO/.ai-harness/workflows"
cp "$ROOT/templates/workflow-driver/workflow-driver.sh" "$AM_REPO/$AM_RUNNER" && chmod 755 "$AM_REPO/$AM_RUNNER"
am_manifest ".harness_version = \"9.9.9\" | .managed_files[\"$AM_RUNNER\"] = {content_sha256:\"$(am_sha "$AM_REPO/$AM_RUNNER")\"}"
AM_PARTIAL_OFF="$(am_commit partialoff)"
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/partial-off --scope sync --head "$AM_PARTIAL_OFF")" "the strict fixture itself passes as a full sync"
assert_eq "partial_sync" "$(HM_AUTO_MERGE_SYNC_PARTIAL=1 "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/partial-off --scope sync --head "$AM_PARTIAL_OFF" --result partial)" "a repo that refuses partial sync stays strict"
assert_eq "partial_sync" "$(HM_AUTO_MERGE_SYNC_PARTIAL=0 "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/partial-on --scope sync --head "$AM_PARTIAL" --result partial)" "a user who refuses partial sync stays strict"
am_branch h-u60 && seq 1 60 >>"$AM_REPO/AGENTS.md"
AM_HU60="$(am_commit hu60)"
assert_eq "ok" "$(HM_AUTO_MERGE_HARVEST_MAX_LINES=60 am_check --scope project --head "$AM_HU60" --review "$AM_REVIEW")" "a PR within the user line cap passes"
assert_eq "too_many_lines:60" "$(HM_AUTO_MERGE_HARVEST_MAX_LINES=59 am_check --scope project --head "$AM_HU60" --review "$AM_REVIEW")" "a user line cap is enforced"
assert_eq "too_many_lines:60" "$(HM_AUTO_MERGE_HARVEST_MAX_LINES=50 "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/lines-60 --scope project --head "$AM_H60" --review "$AM_REVIEW")" "with both set the smaller cap wins"
am_branch h-u999 && seq 1 101 >>"$AM_REPO/AGENTS.md"
assert_eq "ok" "$(HM_AUTO_MERGE_HARVEST_MAX_LINES=999 am_check --scope project --head "$(am_commit hu999)" --review "$AM_REVIEW")" "no plugin ceiling lowers a user value"
assert_eq "ok" "$(HM_AUTO_MERGE_HARVEST_MAX_LINES=abc am_check --scope project --head "$AM_HU60" --review "$AM_REVIEW")" "a bad user value is ignored"
assert_eq "too_many_lines:60" "$(HM_AUTO_MERGE_HARVEST_MAX_LINES=00000059 am_check --scope project --head "$AM_HU60" --review "$AM_REVIEW")" "a user value with leading zeros is read as decimal"
assert_eq "ok" "$(HM_AUTO_MERGE_HARVEST_MAX_LINES=99999999999999999999 am_check --scope project --head "$AM_HU60" --review "$AM_REVIEW")" "a huge user value does not overflow"
assert_eq "too_many_lines:61" "$(HM_AUTO_MERGE_HARVEST_MAX_LINES=99999999999999999999 "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/lines-60 --scope project --head "$(git -C "$AM_REPO" rev-parse h-61)" --review "$AM_REVIEW")" "a huge user value still yields to a smaller repo cap"
assert_eq "too_many_lines:61" "$(HM_AUTO_MERGE_HARVEST_MAX_LINES=abc "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/lines-60 --scope project --head "$(git -C "$AM_REPO" rev-parse h-61)" --review "$AM_REVIEW")" "a bad user value leaves the repo cap in force"
am_sync_head s-bytes
printf '# edited\n' >>"$AM_REPO/$AM_RUNNER"
am_manifest ".managed_files[\"$AM_RUNNER\"].content_sha256 = \"$(am_sha "$AM_REPO/$AM_RUNNER")\""
assert_eq "copy_differs:$AM_RUNNER" "$(am_check --scope sync --head "$(am_commit bytes)")" "a copy that differs from the template is refused"
am_sync_head s-mode
chmod 644 "$AM_REPO/$AM_RUNNER"
assert_eq "bad_mode:100644:$AM_RUNNER" "$(am_check --scope sync --head "$(am_commit mode)")" "a copy must keep the template's executable bit"
am_sync_head s-hash
am_manifest ".managed_files[\"$AM_RUNNER\"].content_sha256 = \"0000\""
assert_eq "manifest_hash_mismatch:$AM_RUNNER" "$(am_check --scope sync --head "$(am_commit hash)")" "a manifest hash that does not match is refused"
am_sync_head s-policy
am_manifest '.git_policy = "merge"'
assert_eq "manifest_policy_changed" "$(am_check --scope sync --head "$(am_commit policy)")" "a sync that changes policy fields is refused"
am_sync_head s-render
mkdir -p "$AM_REPO/.claude/commands" && printf 'x\n' >"$AM_REPO/.claude/commands/review.md"
assert_eq "render_file:.claude/commands/review.md" "$(am_check --scope sync --head "$(am_commit render)")" "a render artifact needs a person"
# render 파일도 스크립트 결과와 바이트 같으면 기계적으로 검증된다(#316). 한 글자라도 다르면 지금처럼 사람에게.
am_sync_head s-render-ok
mkdir -p "$AM_REPO/.claude/commands"
"$ROOT/scripts/render-managed-file.sh" --path .claude/commands/review.md >"$AM_REPO/.claude/commands/review.md"
am_manifest ".managed_files[\".claude/commands/review.md\"] = {content_sha256:\"$(am_sha "$AM_REPO/.claude/commands/review.md")\"}"
assert_eq "render_unmarked:.claude/commands/review.md" "$(am_check --scope sync --head "$(am_commit renderunmarked)")" "a new render must be recorded with the renderer mark"
am_manifest ".managed_files[\".claude/commands/review.md\"].renderer = 1"
assert_eq "ok" "$(am_check --scope sync --head "$(am_commit renderok)")" "a render artifact equal to the render script passes"
am_sync_head s-render-edit
mkdir -p "$AM_REPO/.claude/commands"
"$ROOT/scripts/render-managed-file.sh" --path .claude/commands/review.md >"$AM_REPO/.claude/commands/review.md"
printf ' ' >>"$AM_REPO/.claude/commands/review.md"
am_manifest ".managed_files[\".claude/commands/review.md\"] = {content_sha256:\"$(am_sha "$AM_REPO/.claude/commands/review.md")\"}"
assert_eq "render_file:.claude/commands/review.md" "$(am_check --scope sync --head "$(am_commit renderedit)")" "a render artifact one byte off needs a person"
# 예전 손 렌더(저장소 맞춤 포함)가 기록된 저장소: 해시가 맞아도 base manifest에 renderer 표시가 없으면 첫 결정적
# render PR은 사람이 본다. 표시는 base(대상 브랜치) 것만 믿는다 — head에 표시를 넣어도 통과하지 않는다.
am_render_base() { # name renderer-mark(0|1) → origin/<name>: 옛 진입점이 기록된 기준 브랜치
  git -C "$AM_REPO" checkout -q -B "$1" develop
  mkdir -p "$AM_REPO/.claude/commands"
  # shellcheck disable=SC2016  # $ARGUMENTS는 옛 진입점의 자리표시자 문자열이다
  printf -- '---\ndescription: old\n---\n\n- team routing line\n\n요청: $ARGUMENTS\n' >"$AM_REPO/.claude/commands/review.md"
  am_manifest ".managed_files[\".claude/commands/review.md\"] = {content_sha256:\"$(am_sha "$AM_REPO/.claude/commands/review.md")\"} + (if $2 == 1 then {renderer: 1} else {} end)"
  git -C "$AM_REPO" add -A && git -C "$AM_REPO" commit -q -m "$1"
  git -C "$AM_REPO" update-ref "refs/remotes/origin/$1" "$1"
}
am_render_head() { # base branch → 옛 진입점을 스크립트 결과로 바꾼 sync 커밋
  am_on "$1" "$2"
  "$ROOT/scripts/render-managed-file.sh" --path .claude/commands/review.md >"$AM_REPO/.claude/commands/review.md"
  am_manifest ".harness_version = \"9.9.9\" | .managed_files[\".claude/commands/review.md\"] = {content_sha256:\"$(am_sha "$AM_REPO/.claude/commands/review.md")\", renderer: 1}"
  am_commit "$2"
}
am_render_base render-unmarked 0
assert_eq "render_first:.claude/commands/review.md" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/render-unmarked --scope sync --head "$(am_render_head render-unmarked s-render-first)")" "the first deterministic render over an unmarked hand render needs a person"
am_render_base render-marked 1
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/render-marked --scope sync --head "$(am_render_head render-marked s-render-next)")" "a render over a marked deterministic render passes"
# 표시가 있어도 base 파일을 사람이 고치고 다시 기록하지 않았으면 사람이 본다.
am_render_base render-drift 1
printf -- '- edited later\n' >>"$AM_REPO/.claude/commands/review.md"
git -C "$AM_REPO" commit -q -am render-drift-edit && git -C "$AM_REPO" update-ref refs/remotes/origin/render-drift render-drift
assert_eq "render_modified:.claude/commands/review.md" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/render-drift --scope sync --head "$(am_render_head render-drift s-render-drift)")" "a marked render a person edited after recording needs a person"
am_sync_head s-del
git -C "$AM_REPO" rm -q app.js
assert_eq "unsupported_change:D:app.js" "$(am_check --scope sync --head "$(am_commit del)")" "a deletion is refused"
# 기준 브랜치에 이미 관리 항목이 있는 저장소(실제 저장소는 모두 그렇다): 남아 있으면 통과, 지우면 거부.
am_base_with managed '.managed_files["AGENTS.md"] = {content_sha256:"aaaa"}'
am_on managed s-keep
mkdir -p "$AM_REPO/.ai-harness/workflows" && cp "$ROOT/templates/workflow-driver/workflow-driver.sh" "$AM_REPO/$AM_RUNNER" && chmod 755 "$AM_REPO/$AM_RUNNER"
am_manifest ".managed_files[\"$AM_RUNNER\"] = {content_sha256:\"$(am_sha "$AM_REPO/$AM_RUNNER")\"}"
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/managed --scope sync --head "$(am_commit keep)")" "existing managed entries that stay are fine"
am_manifest '.managed_files["AGENTS.md"].template_version = "9.9.9"'
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/managed --scope sync --head "$(am_commit tv)")" "recording a new template_version for an untouched file is fine"
am_manifest '.managed_files["app.js"] = {template_version:"x"}'
assert_eq "manifest_hash_changed_without_file:app.js" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/managed --scope sync --head "$(am_commit newkey)")" "a new entry without its file is refused"
am_manifest 'del(.managed_files["app.js"]) | del(.managed_files["AGENTS.md"])'
assert_eq "manifest_entry_removed" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/managed --scope sync --head "$(am_commit drop)")" "removing a managed entry is refused"
am_sync_head s-otherhash
am_manifest '.managed_files["AGENTS.md"] = {content_sha256:"1111"}'
assert_eq "manifest_hash_changed_without_file:AGENTS.md" "$(am_check --scope sync --head "$(am_commit otherhash)")" "hashes of untouched files cannot change"
am_sync_head s-tab
printf 'x\n' >"$AM_REPO/$AM_RUNNER"$'\t'
assert_eq "bad_path" "$(am_check --scope sync --head "$(am_commit tab)")" "a path with a tab cannot pose as a managed file"
# harvest PR: 문서만, 작게, 일반 파일 모드, 1회차 독립 검토 통과·기대효과 기록.
am_hcheck() { am_check --scope project --head "$1" --review "${2:-$AM_REVIEW}"; }
am_branch h-ok
printf -- '- 새 규칙\n' >>"$AM_REPO/AGENTS.md"
AM_HARVEST_OK="$(am_commit harvest)"
assert_eq "ok" "$(am_hcheck "$AM_HARVEST_OK")" "a small doc-only harvest PR passes"
assert_eq "review_not_first_pass" "$(am_hcheck "$AM_HARVEST_OK" '{"review":{"first_pass":"revised","expected":"x"}}')" "a revised proposal needs a person"
assert_eq "no_expected_effect" "$(am_hcheck "$AM_HARVEST_OK" '{"review":{"first_pass":"pass"}}')" "an improvement without expected effect needs a person"
am_branch h-ko
printf -- '- 규칙\n' >"$AM_REPO/.ai-harness/docs/한글-규칙.md"
assert_eq "ok" "$(am_hcheck "$(am_commit ko)")" "Korean doc paths are read as they are"
am_branch h-newline
printf -- '- r\n' >>"$AM_REPO/AGENTS.md"
printf 'x\n' >"$AM_REPO/.ai-harness/docs/a.md"$'\n'"zz" && printf 'y\n' >>"$AM_REPO/app.js"
assert_eq "bad_path" "$(am_hcheck "$(am_commit newline)")" "a path with a newline cannot hide other entries"
am_branch h-rename
git -C "$AM_REPO" mv app.js .ai-harness/docs/app.md
assert_eq "unsupported_change:D:app.js" "$(am_hcheck "$(am_commit rename)")" "a rename cannot hide the deleted source"
am_branch h-link
rm "$AM_REPO/AGENTS.md" && ln -s /etc/hosts "$AM_REPO/AGENTS.md"
assert_eq "unsupported_change:T:AGENTS.md" "$(am_hcheck "$(am_commit link)")" "a doc turned into a symlink is refused"
am_branch h-exec
printf -- '- r\n' >>"$AM_REPO/.ai-harness/docs/testing.md" && chmod 755 "$AM_REPO/.ai-harness/docs/testing.md"
assert_eq "bad_mode:100755:.ai-harness/docs/testing.md" "$(am_hcheck "$(am_commit exec)")" "an executable doc is refused"
am_branch h-code
printf 'y\n' >>"$AM_REPO/app.js"
assert_eq "non_doc_file:app.js" "$(am_hcheck "$(am_commit code)")" "a harvest PR touching code is refused"
am_branch h-graph
mkdir -p "$AM_REPO/.ai-harness/workflows" && printf '{}\n' >"$AM_REPO/.ai-harness/workflows/review-graph.json"
assert_eq "non_doc_file:.ai-harness/workflows/review-graph.json" "$(am_hcheck "$(am_commit graph)")" "a harvest PR touching a graph is refused"
# 검사 개선안(#971): 1회차 검토를 통과했다고 기록돼도 빌드·검사 파일을 바꾸면 사람이 본다.
am_branch h-check
printf -- '- 버전 정합 검사: scripts/check-version.sh\n' >>"$AM_REPO/AGENTS.md"
printf 'version = "1.0.0"\n' >"$AM_REPO/build.gradle"
mkdir -p "$AM_REPO/scripts" && printf '#!/usr/bin/env bash\nexit 0\n' >"$AM_REPO/scripts/check-version.sh"
assert_eq "non_doc_file:build.gradle" "$(am_hcheck "$(am_commit check)" '{"review":{"first_pass":"pass","expected":"같은 유형의 수정 커밋이 git 이력에 다시 나타나지 않음"}}')" "a harvest check proposal changing build files is refused even after a first-pass review"
am_branch h-many
for f in a b c d; do printf 'x\n' >"$AM_REPO/.ai-harness/docs/$f.md"; done
assert_eq "ok" "$(am_hcheck "$(am_commit many)")" "no default file count cap"
am_branch h-long
seq 1 500 >>"$AM_REPO/AGENTS.md"
assert_eq "ok" "$(am_hcheck "$(am_commit long)")" "no default line count cap"
# 대기열: 전역 opt-in·기준 브랜치의 저장소 설정·같은 저장소 PR·독립 검토를 모두 통과해야 들어간다.
AM_DATA="$TEST_TMP/am-data"
# 가짜 리뷰가 diff 파일을 끝까지 읽은 것처럼 확인 마커를 모아 '-'로 잇는다(stdin: 프롬프트). AM_NONCE_MODE=none|partial|wrong이면 틀리게.
# 리뷰 입력의 diff 파일에서 체크포인트 nonce를 읽어 -로 잇는다. 리뷰 스텁마다 불려 외부 명령 없이 bash로만 읽는다(#1063).
cat >"$TEST_TMP/am-nonces" <<'STUB'
#!/usr/bin/env bash
df="" l="" out=""
while IFS= read -r l || [[ -n "$l" ]]; do
  [[ -n "$df" || "$l" != "diff 파일: "* ]] || df="${l#diff 파일: }"
  l=""
done
ns=()
re='^@@ AUTO_MERGE_REVIEW_CHECKPOINT ([a-z0-9]+) @@$'
if [[ -n "$df" && -f "$df" ]]; then
  while IFS= read -r l || [[ -n "$l" ]]; do
    [[ ! "$l" =~ $re ]] || ns+=("${BASH_REMATCH[1]}")
    l=""
  done <"$df"
fi
case "${AM_NONCE_MODE:-ok}" in
  none) ns=() ;;
  partial) (( ${#ns[@]} == 0 )) || unset "ns[$(( ${#ns[@]} - 1 ))]" ;;
  wrong) if (( ${#ns[@]} == 0 )); then ns=(zzzzzzzzzzzz); else ns[${#ns[@]} - 1]=zzzzzzzzzzzz; fi ;;
esac
for l in ${ns[@]+"${ns[@]}"}; do out="${out:+$out-}$l"; done
printf '%s\n' "$out"
STUB
chmod +x "$TEST_TMP/am-nonces"
export AM_NONCES="$TEST_TMP/am-nonces"
cat >"$TEST_TMP/am-review" <<'STUB'
#!/usr/bin/env bash
IFS= read -r -d '' in || true # cat 없이 표준 입력 전체(#1063)
re='AUTO_MERGE_REVIEW ([a-z0-9]{16}) pass'; token=""; [[ ! "$in" =~ $re ]] || token="${BASH_REMATCH[1]}"
nonces="$("$AM_NONCES" <<<"$in")"
case "${AM_REVIEW_MODE:-pass}" in
  pass) printf 'looks fine\nAUTO_MERGE_REVIEW %s pass %s\n' "$token" "$nonces" ;;
  fail) printf 'AUTO_MERGE_REVIEW %s fail weakens checks\n' "$token" ;;
  forged) printf 'AUTO_MERGE_REVIEW deadbeefdeadbeef pass\n' ;;
esac
STUB
chmod +x "$TEST_TMP/am-review"
am() { HARNESS_METRICS_DIR="$AM_DATA" HM_OPEN_PR_CMD="$TEST_TMP/am-pr" HM_AUTO_MERGE_REVIEW_CMD="$TEST_TMP/am-review" "$ROOT/scripts/auto-merge.sh" "$@"; }
am_runs() { jq -sr "$1" "$AM_DATA/harvest-auto/runs.jsonl"; }
am_pending() { find "$AM_DATA/auto-merge/pending" -name '*.json' 2>/dev/null | wc -l | tr -d ' '; }
AM_SINCE="2026-11-03T00:00:00Z"
am_sync_enqueue() { HM_SYNC_AUTO_MERGE=1 HM_AUTO_MERGE_METHOD=squash am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base "${AM_BASE:-origin/develop}" --head "$AM_SYNC_OK" --pr "$1" --since "$AM_SINCE"; }
am_harvest_enqueue() { HM_HARVEST_AUTO_MERGE=1 am enqueue --project am-svc --scope project --repo "$AM_REPO" --base origin/develop --head "$AM_HARVEST_OK" --pr "$1" --since "$AM_SINCE" --review "$AM_REVIEW"; }
am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base origin/develop --head "$AM_SYNC_OK" --pr https://github.com/acme/am/pull/1 --since "$AM_SINCE"
assert_eq "auto_merge_eligible" "$(am_runs 'last | .event')" "with the setting off a passing sync PR is only noted as eligible"
assert_eq "0" "$(am_pending)" "nothing is queued while the setting is off"
am_sync_enqueue https://github.com/other/am/pull/1
assert_eq "pr_repo_mismatch" "$(am_runs 'last | .reason')" "a PR URL of another repo is refused"
AM_BASE=develop am_sync_enqueue https://github.com/acme/am/pull/1
assert_eq "no_base_branch" "$(am_runs 'last | .reason')" "the base must be a remote branch"
am_sync_enqueue https://github.com/acme/am/pull/1
assert_eq "auto_merge_queued" "$(am_runs 'last | .event')" "a passing sync PR is queued"
assert_eq "1" "$(am_pending)" "one pending entry"
AM_REVIEW_MODE=fail am_harvest_enqueue https://github.com/acme/am/pull/20
assert_eq "independent_review_failed" "$(am_runs 'last | .reason')" "a harvest PR the independent reviewer fails is not queued"
AM_REVIEW_MODE=forged am_harvest_enqueue https://github.com/acme/am/pull/21
assert_eq "independent_review_failed" "$(am_runs 'last | .reason')" "a verdict without this run's token is not accepted"
am_harvest_enqueue https://github.com/acme/am/pull/22
assert_eq "auto_merge_queued" "$(am_runs 'last | .event')" "a harvest PR passing the independent review is queued"
assert_eq "0" "$(am_runs '[.[] | select(.event == "auto_merge_legacy_switch")] | length')" "no legacy notice for a repo without auto_merge"
# 저장소 허용 스위치는 더 이상 막지 않는다(#250): auto_merge.harvest:false·auto_merge:false여도 사용자 설정이 켜져 있으면 대상이다.
am_base_with off '.auto_merge.harvest = false | .auto_merge.method = "merge"'
am_on off h-off && printf -- '- 새 규칙\n' >>"$AM_REPO/AGENTS.md"
AM_HARVEST_OFF="$(am_commit hoff)"
HM_HARVEST_AUTO_MERGE=1 am enqueue --project am-svc --scope project --repo "$AM_REPO" --base origin/off --head "$AM_HARVEST_OFF" --pr https://github.com/acme/am/pull/23 --since "$AM_SINCE" --review "$AM_REVIEW"
assert_eq "auto_merge_queued" "$(am_runs 'last | .event')" "a repo switch set to false no longer blocks"
assert_eq "auto_merge_legacy_switch" "$(am_runs '.[-2].event')" "the old repo switch is recorded for a notice"
assert_eq "merge" "$(jq -r 'select(.pr == "https://github.com/acme/am/pull/23") | .method' "$AM_DATA"/auto-merge/pending/*.json)" "the repo method is used when the user sets none"
am_base_with off-all '.auto_merge = false'
am_on off-all h-offall && printf -- '- 새 규칙\n' >>"$AM_REPO/AGENTS.md"
HM_HARVEST_AUTO_MERGE=1 HM_AUTO_MERGE_METHOD=squash am enqueue --project am-svc --scope project --repo "$AM_REPO" --base origin/off-all --head "$(am_commit hoffall)" --pr https://github.com/acme/am/pull/24 --since "$AM_SINCE" --review "$AM_REVIEW"
assert_eq "auto_merge_queued" "$(am_runs 'last | .event')" "auto_merge: false no longer blocks"
assert_eq "squash" "$(jq -r 'select(.pr == "https://github.com/acme/am/pull/24") | .method' "$AM_DATA"/auto-merge/pending/*.json)" "the user method comes first"
rm -f "$AM_DATA"/auto-merge/pending/*.json
am_sync_enqueue https://github.com/acme/am/pull/1
am_harvest_enqueue https://github.com/acme/am/pull/22
# sweep: 호스트 상태 스텁. CI 진행 중이면 기다리고, 통과하면 head를 고정해 병합한다.
cat >"$TEST_TMP/am-pr" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  # 스텁 안의 파일 읽기는 cat 대신 $(<)로(#1063) — sweep마다 불린다.
  --status) id="${2##*/}"; f="$AM_PR_STATE_DIR/$id.json"; [[ -f "$f" ]] || f="$AM_PR_STATE_DIR/default.json"; printf '%s\n' "$(<"$f")" ;;
  --merge) printf '%s|%s|%s\n' "$2" "$4" "$6" >>"$AM_PR_LOG"; rc=0; [[ ! -f "$AM_PR_STATE_DIR/merge-rc" ]] || rc="$(<"$AM_PR_STATE_DIR/merge-rc")"; exit "$rc" ;;
  *) exit 2 ;;
esac
STUB
chmod +x "$TEST_TMP/am-pr"
export AM_PR_STATE_DIR="$TEST_TMP/am-state" AM_PR_LOG="$TEST_TMP/am-merged"
mkdir -p "$AM_PR_STATE_DIR"
am_state() { jq -n --arg h "${2:-$AM_SYNC_OK}" "{state:\"open\",head:\$h,base:\"develop\",created:\"2026-11-03T00:05:00\",activity:0,mergeable:\"mergeable\",ci:\"success\",draft:true} | ${3:-.}" >"$AM_PR_STATE_DIR/$1.json"; }
am_state 1 "$AM_SYNC_OK" '.ci = "pending"'
am_state 22 "$AM_HARVEST_OK" '.ci = "pending"'
HM_SYNC_AUTO_MERGE=1 HM_HARVEST_AUTO_MERGE=1 am sweep
assert_eq "2" "$(am_pending)" "pending CI keeps the entries"
assert_not_file "$AM_PR_LOG"
am_state 1
am_state 22 "$AM_HARVEST_OK"
HM_SYNC_AUTO_MERGE=1 HM_HARVEST_AUTO_MERGE=1 am sweep
assert_eq "https://github.com/acme/am/pull/1|$AM_SYNC_OK|squash" "$(sort "$AM_PR_LOG" | sed -n 1p)" "green CI merges with the pinned head and the user method"
assert_eq "https://github.com/acme/am/pull/22|$AM_HARVEST_OK|default" "$(sort "$AM_PR_LOG" | sed -n 2p)" "without any method setting the host default is used"
assert_eq "2" "$(wc -l <"$AM_PR_LOG" | tr -d ' ')" "both queued PRs are merged"
assert_eq "auto_merged" "$(am_runs 'last | .event')" "the merge is recorded"
assert_eq "0" "$(am_pending)" "merged entries leave the queue"
AM_NOTICE="$(am notify | jq -r '.systemMessage')"
assert_contains "$AM_NOTICE" "2건 병합" "SessionStart reports auto merges"
assert_contains "$AM_NOTICE" "auto_merge 허용 스위치(sync·harvest)는 더 이상 쓰지 않습니다" "SessionStart says the repo switch is no longer used"
assert_contains "$AM_NOTICE" "남아 있는 저장소: am-svc." "the notice names the repo"
assert_eq "" "$(am notify)" "the notice is shown once"
HM_HARVEST_AUTO_MERGE=1 am enqueue --project am-svc --scope project --repo "$AM_REPO" --base origin/off --head "$AM_HARVEST_OFF" --pr https://github.com/acme/am/pull/25 --since "$AM_SINCE" --review "$AM_REVIEW"
assert_eq "auto_merge_queued" "$(am_runs 'last | .event')" "after the notice the old switch is not recorded again"
rm -f "$AM_DATA"/auto-merge/pending/*.json
: >"$AM_PR_LOG"
# 병합 시점 충돌(#1096)은 기준 브랜치를 merge 방식으로 들여 다시 판정한다 — 이 가짜 호스트는 갱신을 지원하지 않아(exit 2) head_not_on_base다.
for AM_CASE in 'head|.head = "0000000000000000"|head_moved' 'short|.head = "'"${AM_SYNC_OK:0:6}"'"|head_moved' 'base|.base = "main"|pr_base_mismatch' \
  'activity|.activity = 1|human_activity' 'ci|.ci = "failure"|ci_failed' 'conflict|.mergeable = "conflicting"|head_not_on_base' 'closed|.state = "closed"|closed' \
  'old|.created = "2026-11-02T23:59:59"|pr_not_from_this_run'; do
  IFS='|' read -r AM_N AM_F AM_R <<<"$AM_CASE"
  am_sync_enqueue "https://github.com/acme/am/pull/$AM_N"
  am_state "$AM_N" "$AM_SYNC_OK" "$AM_F"
  HM_SYNC_AUTO_MERGE=1 am sweep
  assert_eq "auto_merge_skipped|$AM_R" "$(am_runs 'last | "\(.event)|\(.reason)"')" "sweep hands $AM_N to a person"
done
am_sync_enqueue https://github.com/acme/am/pull/30
am_state 30
am sweep
assert_eq "auto_merge_skipped|opted_out" "$(am_runs 'last | "\(.event)|\(.reason)"')" "turning the setting off drops queued PRs"
assert_eq "0" "$(wc -l <"$AM_PR_LOG" | tr -d ' ')" "nothing else was merged"
# 병합 결과 종료 코드: 7은 병합됨(head 다름), 8은 실패 뒤 draft 복구 실패.
for AM_CASE in '7|auto_merged|head_mismatch' '8|auto_merge_skipped|merge_failed_not_redrafted' '5|auto_merge_skipped|merge_failed'; do
  IFS='|' read -r AM_RC AM_E AM_R <<<"$AM_CASE"
  printf '%s\n' "$AM_RC" >"$AM_PR_STATE_DIR/merge-rc"
  am_sync_enqueue "https://github.com/acme/am/pull/4$AM_RC"
  am_state "4$AM_RC"
  HM_SYNC_AUTO_MERGE=1 am sweep
  assert_eq "$AM_E|$AM_R" "$(am_runs 'last | "\(.event)|\(.reason)"')" "merge exit $AM_RC is recorded as $AM_R"
done
rm -f "$AM_PR_STATE_DIR/merge-rc"
assert_contains "$(am notify | jq -r '.systemMessage')" "head_mismatch" "a merge with a different head is surfaced"
# 병합 요청 형태(dry-run).
assert_eq "github|squash|abc1234" "$(HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --merge https://github.com/acme/svc/pull/3 --head abc1234 | jq -r '"\(.provider)|\(.method)|\(.head)"')" "GitHub merge request"
assert_eq "bitbucket|merge_commit" "$(HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --merge https://bitbucket.org/ws/r/pull-requests/4 --head abc1234 --method merge | jq -r '"\(.provider)|\(.merge_strategy)"')" "Bitbucket merge request"
if "$ROOT/scripts/open-pr.sh" --merge https://github.com/acme/svc/pull/3 --head 'x; rm' >/dev/null 2>&1; then fail "merge requires a commit hash head"; fi
if HARNESS_METRICS_DIR="$AM_DATA" "$ROOT/scripts/harvest-queue.sh" mark-reviewed --project am-svc --first-pass maybe >/dev/null 2>&1; then fail "first-pass accepts only pass|revised"; fi
# 꺼져 있을 때: 켰다면 병합됐을 sync PR이 30일에 3건 이상이면 켜는 방법을 30일에 한 번 안내한다. harvest는 권하지 않는다.
AM_DATA="$TEST_TMP/am-hint"
for AM_N in 61 62; do am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base origin/develop --head "$AM_SYNC_OK" --pr "https://github.com/acme/am/pull/$AM_N" --since "$AM_SINCE"; done
assert_eq "" "$(am notify)" "two eligible PRs are not enough for a hint"
am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base origin/develop --head "$AM_SYNC_OK" --pr https://github.com/acme/am/pull/63 --since "$AM_SINCE"
am enqueue --project am-svc --scope project --repo "$AM_REPO" --base origin/develop --head "$AM_HARVEST_OK" --pr https://github.com/acme/am/pull/64 --since "$AM_SINCE" --review "$AM_REVIEW"
assert_eq "3" "$(am_runs '[.[] | select(.event == "auto_merge_eligible")] | length')" "harvest PRs are not judged in the background"
assert_eq "" "$(HM_AUTO_MERGE_HINT=0 am notify)" "the hint can be turned off"
assert_eq "" "$(HM_SYNC_AUTO_MERGE=1 am notify)" "no hint once auto merge is on"
AM_HINT="$(am notify | jq -r '.systemMessage')"
assert_contains "$AM_HINT" "3건" "the hint shows the evidence"
assert_contains "$AM_HINT" "HM_SYNC_AUTO_MERGE" "the hint names the user setting"
[[ "$AM_HINT" != *'auto_merge'* ]] || fail "the hint no longer asks for a repo setting"
assert_eq "" "$(am notify)" "the hint is shown once per 30 days"
assert_contains "$(<"$ROOT/skills/setup/SKILL.md")" "HM_SYNC_AUTO_MERGE" "setup offers the auto merge options"
# 대화형 /setup 고르기 단계가 디자인 스킬도 묻는다(#220). 설치는 기존 design install 경로를 쓴다.
SETUP_PICK="$(awk '/^## 2\. 고르기/{f=1;next} /^## 4\./{f=0} f' "$ROOT/skills/setup/SKILL.md")"
assert_contains "$SETUP_PICK" "**디자인 스킬**" "interactive setup asks about design skills"
assert_contains "$SETUP_PICK" "\`core\` (권장)" "design question recommends core"
assert_contains "$SETUP_PICK" "review.runs\`·\`review.network" "extra choices show what runs and what network is used"
assert_contains "$SETUP_PICK" "건너뛰기" "design question can be skipped"
assert_contains "$SETUP_PICK" "도구별로 판단해 알린다" "design question handles tools with different states"
assert_contains "$(awk '/^## 1\. 현재 상태/{f=1;next} /^## 2\./{f=0} f' "$ROOT/skills/setup/SKILL.md")" "직접 둔 사본(\`foreign\`)" "design status summary names user-placed copies"
assert_contains "$SETUP_PICK" "\`current\`거나 \`foreign\`" "design question treats a user-placed skill as already present"
assert_contains "$SETUP_PICK" "setup.sh design install --tool" "design choice reuses design install"
assert_contains "$(sed -n '8p' "$ROOT/skills/setup/SKILL.md")" "디자인 스킬 상태 요약" "setup status includes design skill status"
assert_contains "$(awk '/^description:/{print; exit}' "$ROOT/skills/setup/SKILL.md")" "대화형 셋업에서 함께 묻는다" "setup description says interactive setup asks about design"
# CI가 없는 저장소: 기본은 유예(15분) 동안 기다리다 no_ci로 사람에게(#1291, 아래 NC 블록), require_ci:false면 병합. 실패한 CI는 어느 설정에서도 막는다.
AM_DATA="$TEST_TMP/am-noci"
: >"$AM_PR_LOG"
am_base_with noci '.auto_merge.require_ci = false'
am_on noci s-noci
mkdir -p "$AM_REPO/.ai-harness/workflows"
cp "$ROOT/templates/workflow-driver/workflow-driver.sh" "$AM_REPO/$AM_RUNNER" && chmod 755 "$AM_REPO/$AM_RUNNER"
am_manifest ".harness_version = \"9.9.9\" | .managed_files[\"$AM_RUNNER\"] = {content_sha256:\"$(am_sha "$AM_REPO/$AM_RUNNER")\"}"
AM_NOCI="$(am_commit noci)"
HM_SYNC_AUTO_MERGE=1 am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base origin/develop --head "$AM_SYNC_OK" --pr https://github.com/acme/am/pull/71 --since "$AM_SINCE"
HM_SYNC_AUTO_MERGE=1 am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base origin/noci --head "$AM_NOCI" --pr https://github.com/acme/am/pull/72 --since "$AM_SINCE"
am_state 71 "$AM_SYNC_OK" '.ci = "none"'
am_state 72 "$AM_NOCI" '.ci = "none" | .base = "noci"'
HM_SYNC_AUTO_MERGE=1 am sweep
assert_eq "https://github.com/acme/am/pull/72" "$(cut -d'|' -f1 "$AM_PR_LOG")" "only the repo that does not require CI merges without CI"
assert_eq "1" "$(am_pending)" "the repo that requires CI keeps waiting"
HM_SYNC_AUTO_MERGE=1 am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base origin/noci --head "$AM_NOCI" --pr https://github.com/acme/am/pull/73 --since "$AM_SINCE"
am_state 73 "$AM_NOCI" '.ci = "failure" | .base = "noci"'
HM_SYNC_AUTO_MERGE=1 am sweep
assert_eq "auto_merge_skipped|ci_failed" "$(am_runs '[.[] | select(.artifact == "https://github.com/acme/am/pull/73")] | last | "\(.event)|\(.reason)"')" "failed CI blocks even without require_ci"
# require_ci도 사용자 설정으로 끌 수 있지만, 기준 브랜치가 require_ci:true면 그쪽이 이긴다. 실패한 CI는 여전히 막는다.
rm -f "$AM_DATA"/auto-merge/pending/*.json && : >"$AM_PR_LOG"
am_base_with ci-on '.auto_merge.require_ci = true'
am_on ci-on s-cion
mkdir -p "$AM_REPO/.ai-harness/workflows"
cp "$ROOT/templates/workflow-driver/workflow-driver.sh" "$AM_REPO/$AM_RUNNER" && chmod 755 "$AM_REPO/$AM_RUNNER"
am_manifest ".harness_version = \"9.9.9\" | .managed_files[\"$AM_RUNNER\"] = {content_sha256:\"$(am_sha "$AM_REPO/$AM_RUNNER")\"}"
AM_CION="$(am_commit cion)"
HM_SYNC_AUTO_MERGE=1 am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base origin/develop --head "$AM_SYNC_OK" --pr https://github.com/acme/am/pull/74 --since "$AM_SINCE"
HM_SYNC_AUTO_MERGE=1 am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base origin/ci-on --head "$AM_CION" --pr https://github.com/acme/am/pull/75 --since "$AM_SINCE"
HM_SYNC_AUTO_MERGE=1 am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base origin/develop --head "$AM_SYNC_OK" --pr https://github.com/acme/am/pull/76 --since "$AM_SINCE"
am_state 74 "$AM_SYNC_OK" '.ci = "none"'
am_state 75 "$AM_CION" '.ci = "none" | .base = "ci-on"'
am_state 76 "$AM_SYNC_OK" '.ci = "failure"'
HM_SYNC_AUTO_MERGE=1 HM_AUTO_MERGE_REQUIRE_CI=0 am sweep
assert_eq "https://github.com/acme/am/pull/74" "$(cut -d'|' -f1 "$AM_PR_LOG")" "the user setting merges a repo without CI and without a repo value"
assert_eq "1" "$(am_pending)" "a repo that requires CI keeps waiting despite the user setting"
assert_eq "auto_merge_skipped|ci_failed" "$(am_runs '[.[] | select(.artifact == "https://github.com/acme/am/pull/76")] | last | "\(.event)|\(.reason)"')" "failed CI blocks with the user setting too"
pass "opt-in auto merge of verified unattended PRs"

# issue scope(#717): 이슈 감시 큐 merge 단계 PR. 내용 조건은 러너 결과의 수용 기준 대조·크기 상한·고정 금지 경로·추가/수정·일반 모드,
# 켜기는 HM_ISSUE_AUTO_MERGE=1만, 대기열에 넣기 전 코드 변경 검토자용 독립 리뷰, 호스트 조건은 기존 sweep 코드 그대로.
AM_DATA="$TEST_TMP/am-issue"
: >"$AM_PR_LOG"
AM_ACC='{"status":"done","criteria":[{"c":"동작한다","met":true}]}'
am_icheck() { am_check --scope issue --head "$1" --acceptance "${2-$AM_ACC}" --result "${3:-improved}"; }
am_branch i-ok && mkdir -p "$AM_REPO/src" && printf 'export const a = 1;\n' >"$AM_REPO/src/a.js" && printf 'y\n' >>"$AM_REPO/app.js"
AM_ISSUE_OK="$(am_commit issue-ok)"
# AM-I1
assert_eq "ok" "$(am_icheck "$AM_ISSUE_OK")" "a small src change with every criterion met passes"
# AM-I2: 수용 기준·결과
assert_eq "acceptance_missing" "$(am_icheck "$AM_ISSUE_OK" '')" "no acceptance JSON"
assert_eq "acceptance_missing" "$(am_icheck "$AM_ISSUE_OK" '{')" "broken acceptance JSON"
assert_eq "acceptance_missing" "$(am_icheck "$AM_ISSUE_OK" '{"status":"done","criteria":[]}')" "empty criteria"
assert_eq "acceptance_run_failed" "$(am_icheck "$AM_ISSUE_OK" '{"status":"failed","criteria":[{"c":"x","met":true}]}')" "a run that did not finish"
assert_eq "acceptance_unmet:1" "$(am_icheck "$AM_ISSUE_OK" '{"status":"done","criteria":[{"c":"x","met":true},{"c":"y","met":false}]}')" "an unmet criterion"
assert_eq "result_runner_exit_1" "$(am_icheck "$AM_ISSUE_OK" "$AM_ACC" runner_exit_1)" "a runner that did not exit 0"
# 크기(#903): 기본은 상한 없음. 사용자·저장소 값이 적혀 있으면 그 값이 상한이고, 둘 다면 작은 값. 플러그인 최대값은 없다.
am_branch i-files && mkdir -p "$AM_REPO/src" && for n in 1 2 3 4 5 6 7 8 9 10 11; do printf 'x\n' >"$AM_REPO/src/f$n.js"; done
AM_I_FILES="$(am_commit ifiles)"
assert_eq "ok" "$(am_icheck "$AM_I_FILES")" "no default file cap"
assert_eq "too_many_files:11" "$(HM_AUTO_MERGE_ISSUE_MAX_FILES=5 am_icheck "$AM_I_FILES")" "a user file cap is enforced"
assert_eq "ok" "$(HM_AUTO_MERGE_ISSUE_MAX_FILES=11 am_icheck "$AM_I_FILES")" "a PR within the user file cap passes"
am_branch i-files31 && mkdir -p "$AM_REPO/src" && for n in $(seq 1 31); do printf 'x\n' >"$AM_REPO/src/g$n.js"; done
AM_I_FILES31="$(am_commit ifiles31)"
assert_eq "ok" "$(am_icheck "$AM_I_FILES31")" "31 files pass without a cap"
assert_eq "ok" "$(HM_AUTO_MERGE_ISSUE_MAX_FILES=99 am_icheck "$AM_I_FILES31")" "no plugin ceiling lowers the user file cap"
am_branch i-lines && mkdir -p "$AM_REPO/src" && seq 1 301 >"$AM_REPO/src/long.js"
AM_I_LINES="$(am_commit ilines)"
assert_eq "ok" "$(am_icheck "$AM_I_LINES")" "no default line cap"
assert_eq "ok" "$(HM_AUTO_MERGE_ISSUE_MAX_LINES=400 am_icheck "$AM_I_LINES")" "a PR within the user line cap passes"
assert_eq "too_many_lines:301" "$(HM_AUTO_MERGE_ISSUE_MAX_LINES=100 am_icheck "$AM_I_LINES")" "a user line cap is enforced"
am_branch i-lines1001 && mkdir -p "$AM_REPO/src" && seq 1 1001 >"$AM_REPO/src/long.js"
AM_I_LINES1001="$(am_commit ilines1001)"
assert_eq "ok" "$(am_icheck "$AM_I_LINES1001")" "1001 lines pass without a cap"
assert_eq "ok" "$(HM_AUTO_MERGE_ISSUE_MAX_LINES=5000 am_icheck "$AM_I_LINES1001")" "no plugin ceiling lowers the user line cap"
am_base_with issue-cap '.auto_merge.issue_max_files = 5'
am_on issue-cap i-cap && mkdir -p "$AM_REPO/src" && for n in 1 2 3 4 5 6; do printf 'x\n' >"$AM_REPO/src/c$n.js"; done
AM_I_CAP="$(am_commit icap)"
assert_eq "too_many_files:6" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/issue-cap --scope issue --head "$AM_I_CAP" --acceptance "$AM_ACC")" "a repo file cap is enforced"
assert_eq "too_many_files:6" "$(HM_AUTO_MERGE_ISSUE_MAX_FILES=8 "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/issue-cap --scope issue --head "$AM_I_CAP" --acceptance "$AM_ACC")" "with a repo value the smaller cap wins"
am_base_with issue-lines '.auto_merge.issue_max_lines = 50'
am_on issue-lines i-cap-lines && mkdir -p "$AM_REPO/src" && seq 1 51 >"$AM_REPO/src/long.js"
assert_eq "too_many_lines:51" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/issue-lines --scope issue --head "$(am_commit icaplines)" --acceptance "$AM_ACC")" "a repo line cap is enforced"
# 금지 경로: 버전·릴리스·CI·훅·하네스 정책·보안 이름
for AM_P in .claude-plugin/plugin.json release.json CHANGELOG.md .github/workflows/x.yml hooks/x.sh scripts/foo-guard.sh CODEOWNERS .env docs/CODEOWNERS .claude/settings.json .claude/settings.local.json .codex/config.toml; do
  am_branch "i-prot-$(printf '%s' "$AM_P" | tr -c 'a-zA-Z0-9' '-')"
  mkdir -p "$AM_REPO/$(dirname "$AM_P")" && printf 'x\n' >"$AM_REPO/$AM_P"
  git -C "$AM_REPO" add -f "$AM_P"  # 사용자 전역 ignore가 .claude/settings.local.json을 숨길 수 있다
  assert_eq "protected_path:$AM_P" "$(am_icheck "$(am_commit "prot $AM_P")")" "a change to $AM_P needs a person"
done
am_branch i-prot-manifest && am_manifest '.git_policy = "merge"'
assert_eq "manifest_policy_changed" "$(am_icheck "$(am_commit prot-manifest)")" "a policy change in the harness manifest needs a person"
# 변경 종류·모드: 삭제·symlink·모드 변경
am_branch i-del && git -C "$AM_REPO" rm -q app.js
assert_eq "unsupported_change:D:app.js" "$(am_icheck "$(am_commit idel)")" "a deletion is refused"
am_branch i-link && mkdir -p "$AM_REPO/src" && ln -s ../app.js "$AM_REPO/src/link.js"
assert_eq "bad_mode:120000:src/link.js" "$(am_icheck "$(am_commit ilink)")" "a symlink is refused"
am_branch i-chmod && printf 'z\n' >>"$AM_REPO/app.js" && chmod 755 "$AM_REPO/app.js"
assert_eq "bad_mode:100755:app.js" "$(am_icheck "$(am_commit ichmod)")" "a mode change is refused"
am_branch i-exec && mkdir -p "$AM_REPO/src" && printf '#!/bin/sh\n' >"$AM_REPO/src/run.sh" && chmod 755 "$AM_REPO/src/run.sh"
assert_eq "ok" "$(am_icheck "$(am_commit iexec)")" "a new executable file is a normal mode"
pass "issue scope content conditions"

# AM-I3: HM_ISSUE_AUTO_MERGE가 없으면 꺼져 있다. 다른 scope 설정으로 켜지지 않고, 그 반대도 같다.
AM_OBJ="$TEST_TMP/am-objects"
git clone -q "$AM_REPO" "$AM_OBJ" 2>/dev/null
git -C "$AM_OBJ" config user.email test@example.com && git -C "$AM_OBJ" config user.name test
git -C "$AM_OBJ" checkout -q -B work origin/develop
mkdir -p "$AM_OBJ/src" && printf 'export const b = 2;\n' >"$AM_OBJ/src/b.js"
git -C "$AM_OBJ" add -A && git -C "$AM_OBJ" commit -q -m obj
AM_OBJ_HEAD="$(git -C "$AM_OBJ" rev-parse HEAD)"
git -C "$AM_REPO" cat-file -e "$AM_OBJ_HEAD" 2>/dev/null && fail "the head must exist only in the objects clone"
am_issue_enqueue() { # pr → stdout
  am enqueue --project am-svc --scope issue --repo "$AM_REPO" --objects "$AM_OBJ" --base origin/develop --head "$AM_OBJ_HEAD" \
    --pr "$1" --since "$AM_SINCE" --result improved --acceptance "$AM_ACC"
}
assert_eq "auto_merge_off" "$(am_issue_enqueue https://github.com/acme/am/pull/101)" "issue scope is off by default"
assert_eq "auto_merge_off" "$(HM_HARVEST_AUTO_MERGE=1 HM_SYNC_AUTO_MERGE=1 am_issue_enqueue https://github.com/acme/am/pull/101)" "the harvest and sync settings do not turn on the issue scope"
assert_eq "0" "$(am_pending)" "nothing is queued while the issue scope is off"
assert_eq "0" "$(cat "$AM_DATA/harvest-auto/runs.jsonl" 2>/dev/null | jq -s '[.[] | select(.event == "auto_merge_queued")] | length')" "no queued record while off"
assert_eq "auto_merge_off" "$(HM_ISSUE_AUTO_MERGE=1 am enqueue --project am-svc --scope project --repo "$AM_REPO" --base origin/develop --head "$AM_HARVEST_OK" --pr https://github.com/acme/am/pull/102 --since "$AM_SINCE" --review "$AM_REVIEW")" "the issue setting does not turn on the harvest scope"
pass "issue scope stays off without HM_ISSUE_AUTO_MERGE"

# AM-I4: 켜짐. 내용 ok + 독립 리뷰 pass면 대기열. 리뷰 입력은 이번 토큰·수용 기준·issue 프롬프트. head는 --objects clone에만 있다.
cat >"$TEST_TMP/am-review-issue" <<'STUB'
#!/usr/bin/env bash
cat >"$AM_REVIEW_INPUT"
df="$(sed -n 's/^diff 파일: //p' "$AM_REVIEW_INPUT" | head -n 1)"
if [[ -n "$df" && -f "$df" ]]; then cp "$df" "$AM_REVIEW_INPUT.diff"; else : >"$AM_REVIEW_INPUT.diff"; fi
token="$(grep -o 'AUTO_MERGE_REVIEW [a-z0-9]\{16\} pass' "$AM_REVIEW_INPUT" | head -n 1 | cut -d' ' -f2)"
nonces="$("$AM_NONCES" <"$AM_REVIEW_INPUT")"
case "${AM_REVIEW_MODE:-pass}" in
  pass) printf 'AUTO_MERGE_REVIEW %s pass %s\n' "$token" "$nonces" ;;
  *) printf 'AUTO_MERGE_REVIEW %s fail unrelated change\n' "$token" ;;
esac
STUB
chmod +x "$TEST_TMP/am-review-issue"
export AM_REVIEW_INPUT="$TEST_TMP/am-review-input"
am_ion() { HM_ISSUE_AUTO_MERGE=1 HM_AUTO_MERGE_REVIEW_CMD="$TEST_TMP/am-review-issue" HARNESS_METRICS_DIR="$AM_DATA" HM_OPEN_PR_CMD="$TEST_TMP/am-pr" \
  "$ROOT/scripts/auto-merge.sh" enqueue --project am-svc --scope issue --repo "$AM_REPO" --objects "$AM_OBJ" --base origin/develop \
  --head "${AM_I_HEAD:-$AM_OBJ_HEAD}" --pr "$1" --since "$AM_SINCE" --result improved --acceptance "$AM_ACC"; }
assert_eq "auto_merge_skipped independent_review_failed" "$(AM_REVIEW_MODE=fail am_ion https://github.com/acme/am/pull/103)" "a failed review is not queued"
assert_eq "auto_merge_skipped|independent_review_failed|issue" "$(am_runs 'last | "\(.event)|\(.reason)|\(.scope)"')" "the failed review is recorded"
assert_eq "0" "$(am_pending)" "no pending entry after a failed review"
AM_RIN="$(<"$AM_REVIEW_INPUT")"
assert_contains "$AM_RIN" "코드 변경의 독립 검토자" "the review uses the issue prompt"
[[ "$AM_RIN" != *"하네스 문서 변경의 독립 검토자"* ]] || fail "the issue review must not use the docs prompt"
assert_contains "$AM_RIN" "- 동작한다" "the review input lists the criteria"
assert_contains "$(<"$AM_REVIEW_INPUT.diff")" "export const b = 2;" "the review reads the diff file from the objects clone"
[[ "$AM_RIN" != *"export const b = 2;"* ]] || fail "the diff is handed over as a file, not pasted into the prompt"
assert_contains "$(<"$AM_REVIEW_INPUT.diff")" "# - src/b.js (+1/-0)" "the diff file header lists the changed files with their line counts"
[[ "$AM_RIN" != *"src/b.js"* ]] || fail "changed paths stay out of the prompt"
assert_contains "$AM_RIN" "AUTO_MERGE_REVIEW_CHECKPOINT" "the prompt asks for the checkpoint markers"
[[ "$(<"$AM_REVIEW_INPUT.diff")" != *"$(grep -o 'AUTO_MERGE_REVIEW [a-z0-9]\{16\} pass' <<<"$AM_RIN" | head -n 1 | cut -d' ' -f2)"* ]] || fail "the token never goes into the diff file"
assert_contains "$AM_RIN" "다 읽지 못했으면 판정 줄을 쓰지 않는다" "the prompt asks for no verdict unless the whole diff was read"
[[ "$AM_RIN" =~ AUTO_MERGE_REVIEW\ [a-z0-9]{16}\ pass ]] || fail "the review input carries this run's token"
assert_eq "auto_merge_queued" "$(am_ion https://github.com/acme/am/pull/104)" "a passing issue PR is queued"
assert_eq "issue|$AM_REPO|$AM_OBJ_HEAD" "$(jq -r '"\(.scope)|\(.repo)|\(.head)"' "$AM_DATA"/auto-merge/pending/*.json)" "the pending entry keeps the original repo"
assert_eq "auto_merge_queued|issue" "$(am_runs 'last | "\(.event)|\(.scope)"')" "the queue is recorded"
# 꺼진 상태로 sweep하면 대기 중인 issue PR도 opted_out, 병합하지 않는다.
am_state 104 "$AM_OBJ_HEAD"
HM_HARVEST_AUTO_MERGE=1 HM_SYNC_AUTO_MERGE=1 am sweep
assert_eq "auto_merge_skipped|opted_out" "$(am_runs 'last | "\(.event)|\(.reason)"')" "an issue PR waiting while off is dropped"
assert_eq "" "$(<"$AM_PR_LOG")" "no merge while the issue scope is off"
# 큰 diff(2000줄 초과)도 줄 수로 탈락시키지 않는다 — 리뷰가 diff 파일을 끝까지 읽고 판정한다(#916).
git -C "$AM_OBJ" checkout -q -B huge origin/develop
mkdir -p "$AM_OBJ/src" && seq -f 'huge-line-%g' 1 2100 >"$AM_OBJ/src/huge.js"
awk 'BEGIN { s = ""; for (i = 0; i < 4000; i++) s = s "y"; print "long-" s "-tail" }' >"$AM_OBJ/src/long.js"
git -C "$AM_OBJ" add -A && git -C "$AM_OBJ" commit -q -m huge
assert_eq "auto_merge_queued" "$(AM_I_HEAD="$(git -C "$AM_OBJ" rev-parse HEAD)" am_ion https://github.com/acme/am/pull/105)" "a diff over 2000 lines is reviewed and queued"
assert_contains "$(<"$AM_REVIEW_INPUT.diff")" "+huge-line-2100" "the review gets the whole diff, not a truncated one"
assert_contains "$(<"$AM_REVIEW_INPUT.diff")" "# - src/huge.js (+2100/-0)" "the big file is listed with its line count"
assert_eq "3" "$(grep -c '^@@ AUTO_MERGE_REVIEW_CHECKPOINT [a-z0-9]\{12\} @@$' "$AM_REVIEW_INPUT.diff")" "a checkpoint about every 1000 lines and at the end"
assert_eq "@@ AUTO_MERGE_REVIEW_CHECKPOINT" "$(tail -n 1 "$AM_REVIEW_INPUT.diff" | cut -d' ' -f1-2)" "the diff file ends with a checkpoint"
assert_eq "0" "$(awk 'length($0) > 1510' "$AM_REVIEW_INPUT.diff" | wc -l | tr -d ' ')" "long lines are wrapped for the Read tool"
assert_contains "$(<"$AM_REVIEW_INPUT.diff")" "-tail" "the wrapped long line keeps its end"
grep -q '^» ' "$AM_REVIEW_INPUT.diff" || fail "wrapped pieces start with the continuation mark"
# 마커가 없거나 빠지거나 틀린 pass는 끝까지 읽었다는 증명이 없어 판정 못 함(no_verdict)이다 — 사람에게 넘기지 않고 다시 리뷰한다(#1096).
AM_HUGE="$(git -C "$AM_OBJ" rev-parse HEAD)"
assert_eq "auto_merge_review_pending independent_review_error:no_verdict" "$(AM_NONCE_MODE=none AM_I_HEAD="$AM_HUGE" am_ion https://github.com/acme/am/pull/106)" "a pass without checkpoints is no verdict"
assert_eq "auto_merge_review_pending independent_review_error:no_verdict" "$(AM_NONCE_MODE=partial AM_I_HEAD="$AM_HUGE" am_ion https://github.com/acme/am/pull/107)" "a pass missing a checkpoint is no verdict"
assert_eq "auto_merge_review_pending independent_review_error:no_verdict" "$(AM_NONCE_MODE=wrong AM_I_HEAD="$AM_HUGE" am_ion https://github.com/acme/am/pull/108)" "a pass with a wrong checkpoint is no verdict"
rm -f "$AM_DATA"/auto-merge/pending/*.json
pass "issue scope queues only after the independent review"

# AM-I5: 호스트 조건은 같은 코드다. 같은 가짜 호스트 상태에 project·issue 결과가 같다.
# 병합 시점 충돌은 브랜치 갱신 경로라(#1096) 여기서 빼고 automation-merge-retry가 issue scope로 본다.
AM_N=200
for AM_CASE in 'head_moved|.head = "0000000000000000"' 'ci_failed|.ci = "failure"' 'human_activity|.activity = 1' \
  'pr_base_mismatch|.base = "main"' 'auto_merged|.merge_commit = "1111111111111111111111111111111111111111"'; do
  IFS='|' read -r AM_R AM_F <<<"$AM_CASE"
  AM_N=$((AM_N + 2))
  rm -f "$AM_DATA"/auto-merge/pending/*.json
  HM_HARVEST_AUTO_MERGE=1 am enqueue --project am-svc --scope project --repo "$AM_REPO" --base origin/develop --head "$AM_HARVEST_OK" \
    --pr "https://github.com/acme/am/pull/$AM_N" --since "$AM_SINCE" --review "$AM_REVIEW" >/dev/null
  am_ion "https://github.com/acme/am/pull/$((AM_N + 1))" >/dev/null
  am_state "$AM_N" "$AM_HARVEST_OK" "$AM_F"
  am_state "$((AM_N + 1))" "$AM_OBJ_HEAD" "$AM_F"
  HM_HARVEST_AUTO_MERGE=1 HM_ISSUE_AUTO_MERGE=1 am sweep
  AM_P="$(am_runs "[.[] | select(.artifact == \"https://github.com/acme/am/pull/$AM_N\")] | last | \"\(.event)|\(.reason // \"\")|\(.merge_commit // \"\")\"")"
  AM_I="$(am_runs "[.[] | select(.artifact == \"https://github.com/acme/am/pull/$((AM_N + 1))\")] | last | \"\(.event)|\(.reason // \"\")|\(.merge_commit // \"\")\"")"
  assert_eq "$AM_P" "$AM_I" "project and issue get the same host verdict for $AM_R"
  case "$AM_R" in
    auto_merged) assert_eq "auto_merged||1111111111111111111111111111111111111111" "$AM_I" "the issue PR is merged with its merge commit" ;;
    *) assert_eq "auto_merge_skipped|$AM_R|" "$AM_I" "the issue PR is handed to a person for $AM_R" ;;
  esac
done
assert_contains "$(<"$AM_PR_LOG")" "https://github.com/acme/am/pull/$((AM_N + 1))|$AM_OBJ_HEAD|" "the issue PR is merged with the pinned head"
pass "issue scope uses the same host conditions as the other scopes"

# AM-I6(#869): guard·identifier-scan 이름 패턴은 루트 tests/·changelog.d/·docs/에 걸지 않는다. 실제 가드 스크립트는 그대로 보호하고,
# secret·credential 이름 패턴과 비밀 파일 이름(.env·*.pem·*.key)은 어느 디렉토리든 보호한다.
for AM_P in tests/automation-guards.sh tests/workflow-autofix-guard.sh changelog.d/127-db-scan-guard.md docs/guard-notes.md tests/identifier-scan.sh; do
  am_branch "i-free-$(printf '%s' "$AM_P" | tr -c 'a-zA-Z0-9' '-')"
  mkdir -p "$AM_REPO/$(dirname "$AM_P")" && printf 'x\n' >"$AM_REPO/$AM_P"
  assert_eq "ok" "$(am_icheck "$(am_commit "free $AM_P")")" "$AM_P is not a protected path"
done
for AM_P in scripts/db-scan-guard.sh templates/hooks/secret-scan.sh scripts/identifier-scan.sh guard.sh src/credentials.js tests/fixtures/.env docs/key.pem tests/fixtures/credentials.json docs/secret-handling.md changelog.d/1-secret.md; do
  am_branch "i-prot2-$(printf '%s' "$AM_P" | tr -c 'a-zA-Z0-9' '-')"
  mkdir -p "$AM_REPO/$(dirname "$AM_P")" && printf 'x\n' >"$AM_REPO/$AM_P"
  assert_eq "protected_path:$AM_P" "$(am_icheck "$(am_commit "prot2 $AM_P")")" "$AM_P stays protected"
done
pass "issue scope guard name patterns skip tests, changelog fragments and docs"

# AM-I7(#869): 독립 리뷰 판정 본문을 PR별 파일로 남기고 skip 기록에 경로·지적 요약을 넣는다.
# 시간 초과·예산 초과·실행 오류·판정 없음은 independent_review_failed가 아니라 independent_review_error:<원인>이다.
# 판정을 못 낸 리뷰(error·timeout·unavailable, #1096부터 budget·no_verdict도)는 건너뛰지 않고 review_pending으로 대기열에 남긴다(#1058).
cat >"$TEST_TMP/am-review-869" <<'STUB'
#!/usr/bin/env bash
IFS= read -r -d '' in || true # cat 없이 표준 입력 전체(#1063)
re='AUTO_MERGE_REVIEW ([a-z0-9]{16}) pass'; token=""; [[ ! "$in" =~ $re ]] || token="${BASH_REMATCH[1]}"
case "${AM_REVIEW_MODE:-fail}" in
  fail) printf '결론: 테스트가 약해졌다\n- tests/a.sh: 단언을 지웠다\nAUTO_MERGE_REVIEW %s fail 테스트 약화\n' "$token" ;;
  sleep) exec sleep 5 ;;
  crash) echo boom; exit 3 ;;
  noverdict) echo '판정을 못 했다' ;;
esac
STUB
chmod +x "$TEST_TMP/am-review-869"
am_irev() { HM_ISSUE_AUTO_MERGE=1 HM_AUTO_MERGE_REVIEW_CMD="${AM_RCMD-$TEST_TMP/am-review-869}" HARNESS_METRICS_DIR="$AM_DATA" HM_OPEN_PR_CMD="$TEST_TMP/am-pr" \
  "$ROOT/scripts/auto-merge.sh" enqueue --project am-svc --scope issue --repo "$AM_REPO" --objects "$AM_OBJ" --base origin/develop \
  --head "$AM_OBJ_HEAD" --pr "$1" --since "$AM_SINCE" --result improved --acceptance "$AM_ACC"; }
AM_PEND0="$(am_pending)"
assert_eq "auto_merge_skipped independent_review_failed" "$(am_irev https://github.com/acme/am/pull/301)" "a fail verdict stays independent_review_failed"
AM_RF="$(am_runs 'last | .review_file // ""')"
[[ -n "$AM_RF" && -f "$AM_RF" ]] || fail "the skip record points at the saved review body (got '$AM_RF')"
assert_contains "$AM_RF" "$AM_DATA/auto-merge/reviews/" "the review body lives under the auto-merge data dir"
assert_contains "$AM_RF" "-${AM_OBJ_HEAD:0:12}.md" "the review file name carries the head so a re-review keeps the old evidence"
assert_contains "$(<"$AM_RF")" "tests/a.sh: 단언을 지웠다" "the review body keeps the findings"
assert_contains "$(<"$AM_RF")" "https://github.com/acme/am/pull/301" "the review body names the PR"
AM_RS="$(am_runs 'last | .review_summary // ""')"
assert_contains "$AM_RS" "테스트 약화" "the skip record carries the verdict reason"
assert_contains "$AM_RS" "tests/a.sh: 단언을 지웠다" "the skip record carries the findings"
am_pfile() { printf '%s/auto-merge/pending/%s.json' "$AM_DATA" "$(printf '%s' "$1" | shasum | cut -c1-16)"; }
assert_eq "auto_merge_review_pending independent_review_error:error" "$(AM_REVIEW_MODE=crash am_irev https://github.com/acme/am/pull/302)" "a crashing review is an error that stays queued, not a fail"
AM_RF2="$AM_DATA/auto-merge/reviews/$(printf '%s' https://github.com/acme/am/pull/302 | shasum | cut -c1-16)-${AM_OBJ_HEAD:0:12}.md"
assert_file "$AM_RF2"
[[ "$AM_RF2" != "$AM_RF" ]] || fail "each PR gets its own review file"
assert_eq "true" "$(jq -r '.review_pending' "$(am_pfile https://github.com/acme/am/pull/302)")" "a crashing review leaves a review_pending entry"
assert_eq "auto_merge_review_pending independent_review_error:timeout" "$(AM_REVIEW_MODE=sleep HM_AUTO_MERGE_REVIEW_TIMEOUT_SEC=1 am_irev https://github.com/acme/am/pull/303)" "a review timeout stays queued as such"
assert_eq "auto_merge_review_pending independent_review_error:no_verdict" "$(AM_REVIEW_MODE=noverdict am_irev https://github.com/acme/am/pull/304)" "output without a verdict line is an error that stays queued"
# 예산 초과: claude -p --output-format json의 result subtype error_max_budget_usd.
mkdir -p "$TEST_TMP/am-claude-bin"
cat >"$TEST_TMP/am-claude-bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' '{"type":"result","subtype":"error_max_budget_usd","is_error":true}'
exit 1
STUB
chmod +x "$TEST_TMP/am-claude-bin/claude"
assert_eq "auto_merge_review_pending independent_review_error:budget" "$(PATH="$TEST_TMP/am-claude-bin:$PATH" AM_RCMD="" am_irev https://github.com/acme/am/pull/305)" "a review over budget is recorded as such and stays queued"
assert_eq "$((AM_PEND0 + 4))" "$(am_pending)" "every review that gave no verdict (error, timeout, no_verdict, budget) leaves a pending entry"
rm -f "$(am_pfile https://github.com/acme/am/pull/302)" "$(am_pfile https://github.com/acme/am/pull/303)" "$(am_pfile https://github.com/acme/am/pull/304)" "$(am_pfile https://github.com/acme/am/pull/305)"
pass "independent review keeps its verdict body and tells errors from fails"

# AM-R1(#903·#916): 리뷰는 diff를 프롬프트에 넣지 않고 리뷰 세션이 읽을 수 있는 파일(--add-dir로 허용한 임시 디렉터리)로 넘긴다.
# 줄 수로 탈락시키지 않고, 프롬프트는 claude -p 인자가 아니라 stdin으로 넘긴다(Linux 인자 길이 한도 E2BIG 회피).
# 예산은 HM_AUTO_MERGE_REVIEW_BUDGET_USD가 없으면 넘기지 않고, 시간 제한은 적지 않으면 600초 + diff 100줄당 30초다.
AM_DATA="$TEST_TMP/am-review-size"
mkdir -p "$TEST_TMP/am-claude-rec"
cat >"$TEST_TMP/am-claude-rec/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$AM_CLAUDE_ARGS"
cat >"$AM_CLAUDE_STDIN"
df="$(sed -n 's/^diff 파일: //p' "$AM_CLAUDE_STDIN" | head -n 1)"
printf '%s\n' "$df" >"$AM_CLAUDE_DIFF.path"
if [[ -n "$df" && -f "$df" ]]; then cp "$df" "$AM_CLAUDE_DIFF"; else : >"$AM_CLAUDE_DIFF"; fi
token="$(grep -o 'AUTO_MERGE_REVIEW [a-z0-9]\{16\} pass' "$AM_CLAUDE_STDIN" | head -n 1 | cut -d' ' -f2)"
nonces="$("$AM_NONCES" <"$AM_CLAUDE_STDIN")"
jq -cn --arg r "AUTO_MERGE_REVIEW $token pass $nonces" '{type:"result",subtype:"success",result:$r}'
STUB
chmod +x "$TEST_TMP/am-claude-rec/claude"
export AM_CLAUDE_ARGS="$TEST_TMP/am-claude-args" AM_CLAUDE_STDIN="$TEST_TMP/am-claude-stdin" AM_CLAUDE_DIFF="$TEST_TMP/am-claude-diff"
am_hrev() { # head pr → stdout. 실제 claude 경로(가짜 claude를 PATH 앞에)
  PATH="$TEST_TMP/am-claude-rec:$PATH" HM_HARVEST_AUTO_MERGE=1 HARNESS_METRICS_DIR="$AM_DATA" HM_OPEN_PR_CMD="$TEST_TMP/am-pr" HM_AUTO_MERGE_REVIEW_CMD="" \
    "$ROOT/scripts/auto-merge.sh" enqueue --project am-svc --scope project --repo "$AM_REPO" --base origin/develop --head "$1" --pr "$2" \
    --since "$AM_SINCE" --review "$AM_REVIEW"
}
am_arg_after() { awk -v k="$1" 'p {print; exit} $0 == k {p = 1}' "$AM_CLAUDE_ARGS"; }
am_review_file() { cat "$AM_DATA/auto-merge/reviews/"*"-${1:0:12}.md"; }
am_branch h-rev600 && seq -f 'doc-line-%g' 1 600 >>"$AM_REPO/AGENTS.md"
AM_H600="$(am_commit rev600)"
assert_eq "auto_merge_queued" "$(unset HM_AUTO_MERGE_REVIEW_BUDGET_USD HM_AUTO_MERGE_REVIEW_TIMEOUT_SEC; am_hrev "$AM_H600" https://github.com/acme/am/pull/401)" "a 600-line doc PR passing review is queued"
assert_contains "$(<"$AM_CLAUDE_DIFF")" "+doc-line-600" "the docs review reads the whole diff from the diff file"
[[ "$(<"$AM_CLAUDE_STDIN")" != *"doc-line-"* ]] || fail "the diff goes in a file, not the prompt"
assert_contains "$(<"$AM_CLAUDE_DIFF")" "# - AGENTS.md (+600/-0)" "the docs diff file lists the changed files with their line counts"
assert_contains "$(<"$AM_CLAUDE_STDIN")" "하네스 문서 변경의 독립 검토자" "the docs prompt contract stays"
AM_DF="$(<"$AM_CLAUDE_DIFF.path")"
assert_eq "$(dirname "$AM_DF")" "$(am_arg_after --add-dir)" "the review may read the diff file's directory"
assert_not_file "$AM_DF"
assert_eq "-p" "$(head -n 1 "$AM_CLAUDE_ARGS")" "claude runs in print mode"
grep -q 'AUTO_MERGE_REVIEW' "$AM_CLAUDE_ARGS" && fail "the prompt must go through stdin, not an argument"
grep -qx -- '--max-budget-usd' "$AM_CLAUDE_ARGS" && fail "without a review budget setting no --max-budget-usd is passed"
AM_DB=$(( ($(wc -l <"$AM_CLAUDE_DIFF") + 99) / 100 ))
assert_contains "$(am_review_file "$AM_H600")" "- 시간 제한: $(( 600 + AM_DB * 30 ))초" "the default review timeout grows with the diff"
am_branch h-rev2100 && seq -f 'doc-line-%g' 1 2100 >>"$AM_REPO/AGENTS.md"
AM_H2100="$(am_commit rev2100)"
assert_eq "auto_merge_queued" "$(HM_AUTO_MERGE_REVIEW_BUDGET_USD=2.5 HM_AUTO_MERGE_REVIEW_TIMEOUT_SEC=45 am_hrev "$AM_H2100" https://github.com/acme/am/pull/402)" "a docs diff over 2000 lines is reviewed, not refused"
assert_contains "$(<"$AM_CLAUDE_DIFF")" "+doc-line-2100" "the big docs diff reaches the review whole"
assert_eq "2.5" "$(am_arg_after --max-budget-usd)" "a review budget setting is passed as it is"
assert_contains "$(am_review_file "$AM_H2100")" "- 시간 제한: 45초" "a review timeout setting is used as it is"
am_branch h-rev-unl && printf -- '- 새 규칙\n' >>"$AM_REPO/AGENTS.md"
assert_eq "auto_merge_queued" "$(HM_AUTO_MERGE_REVIEW_BUDGET_USD=unlimited am_hrev "$(am_commit revunl)" https://github.com/acme/am/pull/403)" "a non-numeric review budget counts as unset"
grep -qx -- '--max-budget-usd' "$AM_CLAUDE_ARGS" && fail "a non-numeric review budget passes no --max-budget-usd"
pass "docs review reads the whole diff from a file with no line, budget or fixed time limit"

# AM-U1(#916): 러너가 PR을 만드는 사이 기준 브랜치가 움직여 head가 base를 포함하지 않으면, PR 호스트에서 브랜치를 갱신하고
# 새 head로 다시 판정한다(내용 판정·독립 리뷰 모두 새 head). 충돌은 head_not_on_base:conflict, 갱신을 못 하는 호스트는 head_not_on_base,
# PR당 갱신 5회를 넘으면 head_not_on_base:update_limit으로 사람에게 넘긴다.
AMU="$TEST_TMP/amu"
AM_DATA="$AMU/data"
make_repo "$AMU/remote" https://github.com/acme/am.git
git -C "$AMU/remote" checkout -q -b develop
mkdir -p "$AMU/remote/.ai-harness"
jq -n '{project_id:"am-svc",harness_version:"0.1.0",git_policy:"pr-only",managed_files:{}}' >"$AMU/remote/.ai-harness/harness.json"
printf 'x\n' >"$AMU/remote/app.js"
git -C "$AMU/remote" add -A && git -C "$AMU/remote" commit -q -m base
git -C "$AMU/remote" update-ref refs/remotes/origin/develop develop
git clone -q "$AMU/remote" "$AMU/obj" 2>/dev/null
git -C "$AMU/obj" config user.email test@example.com && git -C "$AMU/obj" config user.name test
# 갱신용 저장소는 https·ssh·git@ 원격만 받는다. 테스트는 GitHub URL을 로컬 원격으로 바꿔(insteadOf) 쓴다.
git -C "$AMU/obj" remote set-url origin https://github.com/acme/am-objects.git
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$AMU/remote.insteadOf" GIT_CONFIG_VALUE_0=https://github.com/acme/am-objects.git
amu_advance() { # 기준 브랜치에 다른 PR이 병합된 것처럼 커밋을 더하고 objects clone이 새 base를 본다
  git -C "$AMU/remote" checkout -q develop
  printf '%s\n' "$1" >"$AMU/remote/other-$1.txt"
  git -C "$AMU/remote" add -A && git -C "$AMU/remote" commit -q -m "other $1"
  git -C "$AMU/remote" update-ref refs/remotes/origin/develop develop
  git -C "$AMU/obj" fetch -q origin
}
amu_pr() { # id [파일] → origin/develop에서 딴 PR 브랜치를 원격에 올리고 호스트 상태에 그 head를 적은 뒤 head를 찍는다
  local f="${2:-src/f$1.js}"
  git -C "$AMU/obj" checkout -q -B "pr-$1" origin/develop
  mkdir -p "$AMU/obj/$(dirname "$f")" && printf 'export const v%s = 1;\n' "$1" >"$AMU/obj/$f"
  git -C "$AMU/obj" add -A && git -C "$AMU/obj" commit -q -m "pr $1"
  git -C "$AMU/obj" push -q origin "pr-$1" 2>/dev/null
  printf 'pr-%s\n' "$1" >"$AMU/state/$1.branch"
  jq -n --arg h "$(git -C "$AMU/obj" rev-parse HEAD)" '{state:"open",head:$h,base:"develop",created:"2026-11-03T00:05:00",activity:0,mergeable:"mergeable",ci:"success",draft:true,behind:false}' >"$AMU/state/$1.json"
  git -C "$AMU/obj" rev-parse HEAD
}
mkdir -p "$AMU/state"
# 호스트 스텁: --update-branch는 원격에서 기준 브랜치를 PR 브랜치로 병합하고(GitHub 'Update branch'와 같은 병합 커밋) 상태의 head를 바꾼다.
cat >"$AMU/pr" <<'STUB'
#!/usr/bin/env bash
st="$AMU_STATE"
case "$1" in
  --status) [[ -f "$st/${2##*/}.json" ]] || exit 1; printf '%s\n' "$(<"$st/${2##*/}.json")" ;;
  --update-branch)
    id="${2##*/}"; printf '%s\n' "$2" >>"$st/update.log"
    rc=0; [[ ! -f "$st/update-rc" ]] || rc="$(<"$st/update-rc")"; [[ "$rc" == 0 ]] || exit "$rc"
    br="$(<"$st/$id.branch")"
    if [[ -f "$st/update-rewrite" ]]; then
      # 갱신 사이에 누가 브랜치를 바꿔 썼다: 기존 head가 조상이 아닌 새 head
      git -C "$AMU_REMOTE" checkout -q -B "$br" develop && printf 'rewritten\n' >"$AMU_REMOTE/rewritten.txt" \
        && git -C "$AMU_REMOTE" add -A && git -C "$AMU_REMOTE" commit -q -m rewritten || exit 5
    else
      git -C "$AMU_REMOTE" checkout -q "$br" && git -C "$AMU_REMOTE" merge -q --no-edit develop >/dev/null 2>&1 || exit 5
    fi
    head="$(git -C "$AMU_REMOTE" rev-parse HEAD)"
    git -C "$AMU_REMOTE" checkout -q develop
    jq -n --arg h "$head" '{state:"open",head:$h,base:"develop",created:"2026-11-03T00:05:00",activity:0,mergeable:"mergeable",ci:"success",draft:true}' >"$st/$id.json"
    # 계속 움직이는 기준 브랜치: 갱신 직후 다른 PR이 또 병합된다
    if [[ -f "$st/keep-moving" ]]; then
      n="$(wc -l <"$st/update.log" | tr -d ' ')"
      printf 'm%s\n' "$n" >"$AMU_REMOTE/moving-$n.txt"
      git -C "$AMU_REMOTE" add -A && git -C "$AMU_REMOTE" commit -q -m "moving $n"
    fi ;;
  --merge)
    # 병합 직전 기준 브랜치가 움직인 경우: 호스트가 병합을 거절하고(종료 5) 상태가 BEHIND가 된다.
    if [[ -f "$st/merge-behind" ]]; then
      rm -f "$st/merge-behind"
      jq '.behind = true' "$st/${2##*/}.json" >"$st/tmp.json" && mv "$st/tmp.json" "$st/${2##*/}.json"
      exit 5
    fi
    printf '%s|%s|%s\n' "$2" "$4" "$6" >>"$st/merged.log" ;;
  *) exit 2 ;;
esac
STUB
chmod +x "$AMU/pr"
export AMU_STATE="$AMU/state" AMU_REMOTE="$AMU/remote"
mkdir -p "$AMU/tmp"
amu_enqueue() { # id head [scope] → stdout 마지막 줄
  TMPDIR="$AMU/tmp" HM_ISSUE_AUTO_MERGE=1 HM_AUTO_MERGE_UPDATE_WAIT_SEC=2 HARNESS_METRICS_DIR="$AM_DATA" HM_OPEN_PR_CMD="$AMU/pr" \
    HM_AUTO_MERGE_REVIEW_CMD="$TEST_TMP/am-review-issue" "$ROOT/scripts/auto-merge.sh" enqueue --project am-svc --scope issue \
    --repo "$AMU/remote" --objects "$AMU/obj" --base origin/develop --head "$2" --pr "https://github.com/acme/am/pull/$1" \
    --since "$AM_SINCE" --result improved --acceptance "$AM_ACC" | tail -n 1
}
amu_updates() { grep -c "/pull/$1\$" "$AMU/state/update.log" 2>/dev/null || true; }
AMU_H1="$(amu_pr 501)"
amu_advance a1
git -C "$AMU/obj" merge-base --is-ancestor origin/develop "$AMU_H1" && fail "the PR head must be behind the base for this test"
assert_eq "auto_merge_queued" "$(amu_enqueue 501 "$AMU_H1")" "a PR behind the base is updated on the host and queued"
assert_eq "1" "$(amu_updates 501)" "the branch is updated once"
AMU_NEW="$(jq -r '.head' "$AMU/state/501.json")"
[[ "$AMU_NEW" != "$AMU_H1" ]] || fail "the update makes a new head"
assert_eq "$AMU_NEW" "$(jq -r 'select(.pr | endswith("/501")) | .head' "$AM_DATA"/auto-merge/pending/*.json)" "the queue pins the updated head"
assert_contains "$(<"$AM_REVIEW_INPUT.diff")" "export const v501 = 1;" "the updated head is reviewed again"
[[ "$(<"$AM_REVIEW_INPUT.diff")" != *"other-a1.txt"* ]] || fail "the re-review diff holds only the PR's own change, not the base's new commits"
assert_eq "auto_merge_branch_updated|$AMU_H1|$AMU_NEW" "$(am_runs '[.[] | select(.event == "auto_merge_branch_updated")] | last | "\(.event)|\(.from)|\(.to)"')" "the update is recorded"
# 갱신한 head도 sweep에서 같은 호스트 조건(그 head의 CI 통과)을 거쳐 병합된다.
HM_ISSUE_AUTO_MERGE=1 HARNESS_METRICS_DIR="$AM_DATA" HM_OPEN_PR_CMD="$AMU/pr" "$ROOT/scripts/auto-merge.sh" sweep
assert_eq "https://github.com/acme/am/pull/501|$AMU_NEW|default" "$(cat "$AMU/state/merged.log")" "sweep merges the updated head"
# 충돌: 갱신이 충돌로 실패하면 사람에게 넘긴다.
AMU_H2="$(amu_pr 502)"
amu_advance a2
printf '9\n' >"$AMU/state/update-rc"
assert_eq "auto_merge_skipped head_not_on_base:conflict" "$(amu_enqueue 502 "$AMU_H2")" "an update conflict goes to a person"
# 갱신을 지원하지 않는 호스트(Bitbucket 등)는 예전처럼 head_not_on_base.
printf '3\n' >"$AMU/state/update-rc"
assert_eq "auto_merge_skipped head_not_on_base" "$(amu_enqueue 502 "$AMU_H2")" "a host that cannot update keeps head_not_on_base"
rm -f "$AMU/state/update-rc"
# 갱신 한도: 기준 브랜치가 갱신할 때마다 또 움직이면 PR당 5회에서 멈춘다.
AMU_H3="$(amu_pr 503)"
amu_advance a3
: >"$AMU/state/keep-moving"
assert_eq "auto_merge_skipped head_not_on_base:update_limit" "$(amu_enqueue 503 "$AMU_H3")" "endless base movement stops at the update limit"
assert_eq "5" "$(amu_updates 503)" "at most five updates per PR"
git -C "$AMU/obj" fetch -q origin
assert_eq "auto_merge_skipped head_not_on_base:update_limit" "$(amu_enqueue 503 "$(jq -r '.head' "$AMU/state/503.json")")" "the limit holds across enqueue calls"
assert_eq "5" "$(amu_updates 503)" "no update after the limit"
rm -f "$AMU/state/keep-moving"
# 갱신 전 확인: 호스트의 head가 판정한 head가 아니면(다른 PR·다른 head) 갱신하지 않는다.
AMU_H8="$(amu_pr 508)"
amu_advance a8
jq --arg h "$AMU_H1" '.head = $h' "$AMU/state/508.json" >"$AMU/p.json" && mv "$AMU/p.json" "$AMU/state/508.json"
assert_eq "auto_merge_skipped head_moved" "$(amu_enqueue 508 "$AMU_H8")" "a PR whose host head differs is not updated"
assert_eq "0" "$(amu_updates 508)" "no update for a different head"
jq '.base = "main"' "$AMU/state/508.json" | jq --arg h "$AMU_H8" '.head = $h' >"$AMU/p.json" && mv "$AMU/p.json" "$AMU/state/508.json"
assert_eq "auto_merge_skipped pr_base_mismatch" "$(amu_enqueue 508 "$AMU_H8")" "a PR targeting another branch is not updated"
jq --arg h "$AMU_H8" '.base = "develop" | .head = $h | .created = "2026-11-02T00:00:00"' "$AMU/state/508.json" >"$AMU/p.json" && mv "$AMU/p.json" "$AMU/state/508.json"
assert_eq "auto_merge_skipped pr_not_from_this_run" "$(amu_enqueue 508 "$AMU_H8")" "an older PR is not updated"
assert_eq "0" "$(amu_updates 508)" "none of these PRs is updated"
# 어차피 거부될 PR(보호 경로)은 갱신하지 않는다.
AMU_H9="$(amu_pr 509 .github/workflows/x.yml)"
amu_advance a9
assert_eq "auto_merge_skipped protected_path:.github/workflows/x.yml" "$(amu_enqueue 509 "$AMU_H9")" "a PR that would be refused anyway is not updated"
assert_eq "0" "$(amu_updates 509)" "no update for a protected path PR"
# 갱신 뒤 기존 head가 새 head의 조상이 아니면 그 사이 브랜치가 바뀐 것이다.
AMU_H10="$(amu_pr 510)"
amu_advance a10
: >"$AMU/state/update-rewrite"
assert_eq "auto_merge_skipped head_not_on_base:head_moved" "$(amu_enqueue 510 "$AMU_H10")" "a rewritten branch after the update goes to a person"
rm -f "$AMU/state/update-rewrite"
pass "a PR behind the base is updated on the host and judged again"

# AM-U2(#916): 대기열에서 CI를 기다리는 사이 다른 PR이 병합돼 뒤처진 PR도 사람 없이 수렴한다. 호스트가 BEHIND라 하거나
# 병합이 거절된 뒤 BEHIND가 되면 sweep이 브랜치를 갱신하고 새 head로 다시 판정해 대기열 head를 바꾼다(그 회차에는 병합하지 않고
# 새 head의 CI를 기다린다). PR 변경분 지문이 리뷰한 것과 같으면 리뷰를 재사용하고, 다르면 다시 리뷰한다.
amu_sweep() {
  TMPDIR="$AMU/tmp" HM_ISSUE_AUTO_MERGE=1 HM_AUTO_MERGE_UPDATE_WAIT_SEC=2 HARNESS_METRICS_DIR="$AM_DATA" HM_OPEN_PR_CMD="$AMU/pr" \
    HM_AUTO_MERGE_REVIEW_CMD="$TEST_TMP/am-review-issue" "$ROOT/scripts/auto-merge.sh" sweep
}
amu_status() { # id head behind
  jq -n --arg h "$2" --argjson b "$3" '{state:"open",head:$h,base:"develop",created:"2026-11-03T00:05:00",activity:0,mergeable:"mergeable",ci:"success",draft:true,behind:$b}' >"$AMU/state/$1.json"
}
amu_pending() { jq -r --arg id "/$1" "select(.pr | endswith(\$id)) | $2" "$AM_DATA"/auto-merge/pending/*.json 2>/dev/null; }
: >"$AMU/state/merged.log"
AMU_H4="$(amu_pr 504)"
assert_eq "auto_merge_queued" "$(amu_enqueue 504 "$AMU_H4")" "a PR on the latest base is queued without an update"
assert_eq "0" "$(amu_updates 504)" "no update when the head already holds the base"
[[ -n "$(amu_pending 504 .diff_key)" ]] || fail "the queue keeps the reviewed change's fingerprint"
amu_advance b1
amu_status 504 "$AMU_H4" true
rm -f "$AM_REVIEW_INPUT"
amu_sweep
assert_eq "1" "$(amu_updates 504)" "sweep updates a queued PR that fell behind"
AMU_N4="$(jq -r '.head' "$AMU/state/504.json")"
assert_eq "$AMU_N4" "$(amu_pending 504 .head)" "the queue now pins the updated head"
assert_eq "" "$(cat "$AMU/state/merged.log")" "the updated head is not merged before its CI is read again"
assert_not_file "$AM_REVIEW_INPUT" "the same PR change reuses the passed review"
assert_eq "auto_merge_review_reused|$AMU_N4" "$(am_runs '[.[] | select(.artifact | endswith("/504"))] | last | "\(.event)|\(.head)"')" "the reuse is recorded"
amu_sweep
assert_eq "https://github.com/acme/am/pull/504|$AMU_N4|default" "$(cat "$AMU/state/merged.log")" "the next sweep merges the updated head"
# 병합 직전에 거절된 경우(실측 merge_failed): 다시 BEHIND면 갱신하고, 변경분이 달라졌으면 리뷰를 다시 돌린다.
: >"$AMU/state/merged.log"
AMU_H5="$(amu_pr 505)"
assert_eq "auto_merge_queued" "$(amu_enqueue 505 "$AMU_H5")" "PR 505 is queued"
amu_status 505 "$AMU_H5" false
amu_advance b2
: >"$AMU/state/merge-behind"
jq '.diff_key = "stale"' "$AM_DATA/auto-merge/pending/$(printf '%s' https://github.com/acme/am/pull/505 | shasum | cut -c1-16).json" >"$AMU/p.json" \
  && mv "$AMU/p.json" "$AM_DATA/auto-merge/pending/$(printf '%s' https://github.com/acme/am/pull/505 | shasum | cut -c1-16).json"
rm -f "$AM_REVIEW_INPUT"
amu_sweep
AMU_N5="$(jq -r '.head' "$AMU/state/505.json")"
[[ "$AMU_N5" != "$AMU_H5" ]] || fail "a merge refused for being behind updates the branch"
assert_eq "$AMU_N5" "$(amu_pending 505 .head)" "a refused merge does not drop the PR to a person"
assert_contains "$(<"$AM_REVIEW_INPUT.diff")" "export const v505 = 1;" "a changed PR diff is reviewed again"
[[ "$(<"$AM_REVIEW_INPUT.diff")" != *"other-b2.txt"* ]] || fail "the re-review sees only the PR's own change"
am_runs '[.[] | select(.artifact | endswith("/505")) | .reason // empty] | join(",")' | grep -q merge_failed && fail "no merge_failed when the base moved"
amu_sweep
assert_eq "https://github.com/acme/am/pull/505|$AMU_N5|default" "$(cat "$AMU/state/merged.log")" "the refused PR merges after the update"
# 다시 판정한 리뷰가 탈락시키면 사람에게 넘기고 기록은 한 번만 남는다.
AMU_H7="$(amu_pr 507)"
assert_eq "auto_merge_queued" "$(amu_enqueue 507 "$AMU_H7")" "PR 507 is queued"
amu_advance b3
amu_status 507 "$AMU_H7" true
AMU_P7="$AM_DATA/auto-merge/pending/$(printf '%s' https://github.com/acme/am/pull/507 | shasum | cut -c1-16).json"
jq '.diff_key = "stale"' "$AMU_P7" >"$AMU/p.json" && mv "$AMU/p.json" "$AMU_P7"
AM_REVIEW_MODE=fail amu_sweep
assert_not_file "$AMU_P7" "a failed re-review leaves the queue"
assert_eq "1|independent_review_failed" "$(am_runs '[.[] | select((.artifact | endswith("/507")) and .event == "auto_merge_skipped")] | "\(length)|\(last.reason)"')" "the failed re-review is recorded once"
# sweep에서 갱신이 충돌하면 head_not_on_base:conflict로 사람에게 넘긴다.
AMU_H6="$(amu_pr 506)"
assert_eq "auto_merge_queued" "$(amu_enqueue 506 "$AMU_H6")" "PR 506 is queued"
amu_advance b4
amu_status 506 "$AMU_H6" true
printf '9\n' >"$AMU/state/update-rc"
amu_sweep
rm -f "$AMU/state/update-rc"
assert_eq "auto_merge_skipped|head_not_on_base:conflict" "$(am_runs '[.[] | select(.artifact | endswith("/506"))] | last | "\(.event)|\(.reason)"')" "an update conflict in sweep goes to a person"
assert_eq "" "$(ls -A "$AMU/tmp")" "temporary review and update directories are removed"
pass "a queued PR that falls behind is updated and judged again in sweep"
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
# 요청 형태(dry-run): GitHub는 gh pr update-branch, 그 밖의 호스트는 지원하지 않음(종료 코드 3).
assert_eq "github|https://github.com/acme/svc/pull/3" "$(HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --update-branch https://github.com/acme/svc/pull/3 | jq -r '"\(.provider)|\(.update_branch)"')" "GitHub update-branch request"
AMU_RC=0; HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --update-branch https://bitbucket.org/ws/r/pull-requests/4 >/dev/null 2>&1 || AMU_RC=$?
assert_eq "3" "$AMU_RC" "Bitbucket branch update is not supported"
# 실제 gh 경로: BEHIND는 status의 behind, update-branch 충돌은 종료 코드 9.
mkdir -p "$AMU/gh"
cat >"$AMU/gh/gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
  "pr view") jq -n --arg ms "${AMU_GH_MS:-CLEAN}" '{state:"OPEN",headRefOid:"abc",baseRefName:"develop",mergeable:"MERGEABLE",mergeStateStatus:$ms,statusCheckRollup:[]}' ;;
  "pr update-branch") [[ "${AMU_GH_UPDATE:-ok}" == ok ]] && exit 0; echo "merge conflict between base and head" >&2; exit 1 ;;
esac
STUB
chmod +x "$AMU/gh/gh"
assert_eq "true" "$(AMU_GH_MS=BEHIND PATH="$AMU/gh:$PATH" "$ROOT/scripts/open-pr.sh" --status https://github.com/acme/svc/pull/3 | jq -r '.behind')" "BEHIND is reported as behind"
assert_eq "false" "$(PATH="$AMU/gh:$PATH" "$ROOT/scripts/open-pr.sh" --status https://github.com/acme/svc/pull/3 | jq -r '.behind')" "an up-to-date PR is not behind"
assert_eq "updated https://github.com/acme/svc/pull/3" "$(PATH="$AMU/gh:$PATH" "$ROOT/scripts/open-pr.sh" --update-branch https://github.com/acme/svc/pull/3)" "gh pr update-branch success"
AMU_RC=0; AMU_GH_UPDATE=conflict PATH="$AMU/gh:$PATH" "$ROOT/scripts/open-pr.sh" --update-branch https://github.com/acme/svc/pull/3 >/dev/null 2>&1 || AMU_RC=$?
assert_eq "9" "$AMU_RC" "an update conflict exits 9"
pass "open-pr.sh --update-branch"

# AM-I8(#983·#1040): 생성물 사본과 그 managed_files 기록만 함께 고친 issue PR은 harness.json 보호 경로로 막지 않는다.
# sync와 같은 manifest_change_ok로 판정한다 — 정책 변경·관련 없는 항목·항목 삭제·해시 불일치는 각 사유로 거부한다.
AM_X=".ai-harness/workflows/x.sh"
git -C "$AM_REPO" checkout -q -B i983-base develop && mkdir -p "$AM_REPO/.ai-harness/workflows"
printf 'echo base\n' >"$AM_REPO/$AM_X"
am_manifest ".managed_files[\"$AM_X\"] = {content_sha256:\"$(am_sha "$AM_REPO/$AM_X")\",template_version:\"1.0.0\"}"
git -C "$AM_REPO" add -A && git -C "$AM_REPO" commit -q -m i983-base
git -C "$AM_REPO" update-ref refs/remotes/origin/i983-base i983-base
am_i983() { "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/i983-base --scope issue --head "$1" --acceptance "$AM_ACC" --result improved; }
am_i983_edit() { # branch [extra-jq] → x.sh 내용을 바꾸고 해시를 실제 값으로 맞춘 뒤 extra-jq를 더 적용해 커밋
  am_on i983-base "$1" && printf 'echo %s\n' "$1" >"$AM_REPO/$AM_X"
  am_manifest ".managed_files[\"$AM_X\"].content_sha256 = \"$(am_sha "$AM_REPO/$AM_X")\" | ${2:-.}"
  am_commit "$1"
}
# C1·C2: 해시만, 해시와 template_version을 함께
assert_eq "ok" "$(am_i983 "$(am_i983_edit i983-c1)")" "a copy with its recorded hash only is not a protected change"
assert_eq "ok" "$(am_i983 "$(am_i983_edit i983-c2 ".managed_files[\"$AM_X\"].template_version = \"1.1.0\"")")" "the template_version may change with the hash"
# C3·C3b: 기록 해시가 head 파일과 다르다
assert_eq "manifest_hash_mismatch:$AM_X" "$(am_i983 "$(am_i983_edit i983-c3 ".managed_files[\"$AM_X\"].content_sha256 = \"deadbeef\"")")" "a wrong recorded hash names the file"
am_on i983-base i983-c3b && printf 'echo hand\n' >"$AM_REPO/$AM_X" && am_manifest ".managed_files[\"$AM_X\"].template_version = \"1.1.0\""
assert_eq "manifest_hash_mismatch:$AM_X" "$(am_i983 "$(am_commit i983-c3b)")" "a template_version change is checked against the head file too"
# C4·C5: 항목 추가·삭제
am_on i983-base i983-c4 && printf 'echo y\n' >"$AM_REPO/.ai-harness/workflows/y.sh"
am_manifest ".managed_files[\".ai-harness/workflows/y.sh\"] = {content_sha256:\"$(am_sha "$AM_REPO/.ai-harness/workflows/y.sh")\"}"
assert_eq "ok" "$(am_i983 "$(am_commit i983-c4)")" "adding the entry of a file the same PR created passes"
am_on i983-base i983-c5 && am_manifest ".managed_files = {}" && printf 'echo c5\n' >"$AM_REPO/$AM_X"
assert_eq "manifest_entry_removed" "$(am_i983 "$(am_commit i983-c5)")" "removing a managed entry needs a person"
# C6: managed_files 밖 키는 해시가 맞아도 하나만 바뀌어도 막는다
for AM_K in '.merge_policy.smoke_cmd = "true"' '.edit_guard = "off"' '.git_policy = "merge"'; do
  assert_eq "manifest_policy_changed" "$(am_i983 "$(am_i983_edit "i983-c6-$(printf '%s' "$AM_K" | tr -c '[:lower:]' '-')" "$AM_K")")" "$AM_K with a matching hash needs a person"
done
# C7: 깨진 JSON
am_on i983-base i983-c7 && printf '{"managed_files":\n' >"$AM_REPO/.ai-harness/harness.json"
assert_eq "manifest_policy_changed" "$(am_i983 "$(am_commit i983-c7)")" "a broken head manifest needs a person"
# C8: 손으로 고친 생성물의 해시만 새로 적는 PR(파일은 그대로)은 sync 보호를 끄므로 막는다
am_on i983-base i983-hand && printf 'echo hand\n' >"$AM_REPO/$AM_X" && am_commit i983-hand >/dev/null
git -C "$AM_REPO" update-ref refs/remotes/origin/i983-hand i983-hand
am_on i983-hand i983-c8 && am_manifest ".managed_files[\"$AM_X\"].content_sha256 = \"$(am_sha "$AM_REPO/$AM_X")\""
assert_eq "manifest_hash_changed_without_file:$AM_X" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/i983-hand --scope issue --head "$(am_commit i983-c8)" --acceptance "$AM_ACC" --result improved)" "a hash-only change for an untouched file is refused"
# 항목 값이 객체가 아니면 파일을 바꾸지 않은 항목 변경으로 막는다
am_on i983-base i983-scalar && am_manifest ".managed_files[\"$AM_X\"] = \"x\""
assert_eq "manifest_hash_changed_without_file:$AM_X" "$(am_i983 "$(am_commit i983-scalar)")" "a non-object managed entry needs a person"
# 대소문자가 다른 변형은 정확 일치 분기를 타지 않는다
# (macOS 파일시스템은 대소문자를 가리지 않으므로 작업 트리를 거치지 않고 인덱스에 직접 넣는다)
am_on i983-base i983-case
git -C "$AM_REPO" -c core.ignorecase=false update-index --add --cacheinfo "100644,$(printf '{}\n' | git -C "$AM_REPO" hash-object -w --stdin),.AI-HARNESS/harness.json"
git -C "$AM_REPO" commit -q -m i983-case
assert_eq "protected_path:.AI-HARNESS/harness.json" "$(am_i983 "$(git -C "$AM_REPO" rev-parse HEAD)")" "a case variant of the manifest path stays protected"
git -C "$AM_REPO" checkout -q -f develop
pass "AM-I8 issue PR with managed_files hash-only manifest changes"


# AM-I9(#1040): issue·sync 관문이 harness.json을 같은 함수(manifest_change_ok)로 판정한다. 비교 기준은 분기점 manifest다.
AM_OTHER=".ai-harness/workflows/other.sh"
git -C "$AM_REPO" checkout -q -B i1040-base i983-base
printf 'echo other\n' >"$AM_REPO/$AM_OTHER"
am_manifest ".managed_files[\"$AM_OTHER\"] = {content_sha256:\"$(am_sha "$AM_REPO/$AM_OTHER")\"}"
git -C "$AM_REPO" add -A && git -C "$AM_REPO" commit -q -m i1040-base
git -C "$AM_REPO" update-ref refs/remotes/origin/i1040-base i1040-base
am_i1040() { # scope head [base] → 판정
  if [[ "$1" == issue ]]; then
    "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base "origin/${3:-i1040-base}" --scope issue --head "$2" --acceptance "$AM_ACC" --result improved
  else
    "$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base "origin/${3:-i1040-base}" --scope sync --head "$2" --result improved
  fi
}
am_i1040_edit() { # branch [extra-jq] → x.sh를 바꾸고 해시를 맞춘 뒤 extra-jq를 더 적용해 커밋
  am_on i1040-base "$1" && printf 'echo %s\n' "$1" >"$AM_REPO/$AM_X"
  am_manifest ".managed_files[\"$AM_X\"].content_sha256 = \"$(am_sha "$AM_REPO/$AM_X")\" | ${2:-.}"
  am_commit "$1"
}
# AC1·AC2: 해시만 / harness_version도 함께
assert_eq "ok" "$(am_i1040 issue "$(am_i1040_edit i1040-ac1)")" "AC1 a hash-only manifest change passes"
assert_eq "ok" "$(am_i1040 issue "$(am_i1040_edit i1040-ac2 '.harness_version = "9.9.9"')")" "AC2 a harness_version change passes"
# AC4: 정책 키
assert_eq "manifest_policy_changed" "$(am_i1040 issue "$(am_i1040_edit i1040-ac4 '.merge_policy.smoke_cmd = "true"')")" "AC4 a policy key change is refused"
# AC5: 손대지 않은 다른 관리 파일의 해시
assert_eq "manifest_hash_changed_without_file:$AM_OTHER" "$(am_i1040 issue "$(am_i1040_edit i1040-ac5 ".managed_files[\"$AM_OTHER\"].content_sha256 = \"1111\"")")" "AC5 an unrelated entry hash change is refused"
# AC7: base의 harness.json이 100755면 내용만 바꿔도 sync·issue 같은 사유로 막는다
git -C "$AM_REPO" checkout -q -B i1040-x i1040-base
chmod 755 "$AM_REPO/.ai-harness/harness.json" && git -C "$AM_REPO" commit -q -am i1040-x
git -C "$AM_REPO" update-ref refs/remotes/origin/i1040-x i1040-x
am_on i1040-x i1040-ac7 && printf 'echo ac7\n' >"$AM_REPO/$AM_X"
am_manifest ".managed_files[\"$AM_X\"].content_sha256 = \"$(am_sha "$AM_REPO/$AM_X")\"" && chmod 755 "$AM_REPO/.ai-harness/harness.json"
AM_AC7="$(am_commit i1040-ac7)"
assert_eq "bad_mode:100755:.ai-harness/harness.json" "$(am_i1040 issue "$AM_AC7" i1040-x)" "AC7 an executable manifest is refused on the issue path"
assert_eq "bad_mode:100755:.ai-harness/harness.json" "$(am_i1040 sync "$AM_AC7" i1040-x)" "AC7 an executable manifest is refused on the sync path"
# AC9: harness.json만 바꾼 같은 head는 sync·issue 사유가 같다
for AM_J in '.git_policy = "merge"' '.managed_files = {}' ".managed_files[\"$AM_OTHER\"].content_sha256 = \"2222\""; do
  am_on i1040-base "i1040-ac9-$(printf '%s' "$AM_J" | tr -c 'a-z0-9' '-' | cut -c1-40)" && am_manifest "$AM_J"
  AM_H="$(am_commit "ac9 $AM_J")"
  AM_SYNC_WHY="$(am_i1040 sync "$AM_H")" || true
  [[ "$AM_SYNC_WHY" != ok ]] || fail "AC9 $AM_J should be refused"
  assert_eq "$AM_SYNC_WHY" "$(am_i1040 issue "$AM_H")" "AC9 sync and issue agree on $AM_J"
done
assert_eq "0" "$(grep -c 'issue_manifest_ok' "$ROOT/scripts/auto-merge.sh")" "AC9 the old issue-only manifest check is gone"
assert_eq "2" "$(grep -c 'why="[$](manifest_change_ok ' "$ROOT/scripts/auto-merge.sh")" "AC9 sync and issue call the shared manifest check"
# AC11: 뒤처진 PR — base에만 들어온 다른 항목 해시·harness_version 변경은 PR 변경으로 보지 않는다
AM_AC11="$(am_i1040_edit i1040-ac11)"
git -C "$AM_REPO" checkout -q -B i1040-ahead i1040-base
printf 'echo other2\n' >"$AM_REPO/$AM_OTHER"
am_manifest ".harness_version = \"8.8.8\" | .managed_files[\"$AM_OTHER\"].content_sha256 = \"$(am_sha "$AM_REPO/$AM_OTHER")\""
git -C "$AM_REPO" commit -q -am i1040-ahead && git -C "$AM_REPO" update-ref refs/remotes/origin/i1040-ahead i1040-ahead
assert_eq "head_not_on_base" "$(am_i1040 issue "$AM_AC11" i1040-ahead)" "AC11 a PR behind the base still needs a branch update"
# judge는 뒤처진 PR을 갱신하기 전에 기준 포함 여부만 빼고 내용을 먼저 본다(--no-base-check)
assert_eq "ok" "$("$ROOT/scripts/auto-merge.sh" check --repo "$AM_REPO" --base origin/i1040-ahead --scope issue --head "$AM_AC11" \
  --acceptance "$AM_ACC" --result improved --no-base-check)" "AC11 a PR behind the base is judged against its fork point"
git -C "$AM_REPO" checkout -q -f develop
pass "AM-I9 issue and sync share the manifest gate"

# AM-RR(#1058): 독립 리뷰가 일시 오류(한도·로그인 만료·시간 제한·세션 시작 실패)면 PR을 사람에게 넘기지 않고 review_pending으로 대기열에 남긴다.
# sweep이 휴지(usage backoff·자기 마지막 오류)를 확인한 뒤 다시 리뷰하고, 통과하면 같은 sweep에서 CI·병합으로 간다. 재시도는 최대 3회,
# 판정 탈락(independent_review_failed)은 바로 사람에게 넘긴다. 호스트 head가 바뀌었으면 새 head로 처음부터 다시 판정한다.
# 리뷰는 실제 claude 경로(가짜 claude를 PATH 앞에)로 돌려 한도 오류 문구의 세분류(usage_limit)까지 본다. 가짜 claude의 모드는 파일이라 sweep 사이에 바꾼다.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$AMU/remote.insteadOf" GIT_CONFIG_VALUE_0=https://github.com/acme/am-objects.git
AMR_BIN="$TEST_TMP/am-claude-retry"
mkdir -p "$AMR_BIN"
cat >"$AMR_BIN/claude" <<'STUB'
#!/usr/bin/env bash
IFS= read -r -d '' in || true # cat 없이 표준 입력 전체(#1063)
printf 'call\n' >>"$AMR_CALLS"
printf '%s|%s\n' "${CLAUDE_CONFIG_DIR:-}" "${HM_ACCOUNT_PIN_PATH:-}" >>"$AMR_ENVLOG"
df="$(sed -n 's/^diff 파일: //p' <<<"$in" | head -n 1)"
if [[ -n "$df" && -f "$df" ]]; then cp "$df" "$AMR_DIFF"; else : >"$AMR_DIFF"; fi
re='AUTO_MERGE_REVIEW ([a-z0-9]{16}) pass'; token=""; [[ ! "$in" =~ $re ]] || token="${BASH_REMATCH[1]}"
nonces="$("$AM_NONCES" <<<"$in")"
mode=pass; [[ ! -f "$AMR_MODE" ]] || mode="$(<"$AMR_MODE")"
if [[ "$mode" == byhome ]]; then # 계정 폴더 이름별 응답: <이름>.msg면 한도, <이름>.auth면 로그인 만료, 없으면 통과(#1183)
  h="${CLAUDE_CONFIG_DIR##*/}"
  if [[ -f "$AMR_HOMEDIR/$h.msg" ]]; then mode=limitmsg AMR_MSG="$AMR_HOMEDIR/$h.msg"
  elif [[ -f "$AMR_HOMEDIR/$h.auth" ]]; then mode=auth
  else mode=pass; fi
fi
case "$mode" in
  pass) jq -cn --arg r "$(printf '문제 없음\nAUTO_MERGE_REVIEW %s pass %s' "$token" "$nonces")" '{type:"result",subtype:"success",result:$r}' ;;
  fail) jq -cn --arg r "$(printf '결론: 테스트가 약해졌다\nAUTO_MERGE_REVIEW %s fail 테스트 약화' "$token")" '{type:"result",subtype:"success",result:$r}' ;;
  limit) printf '%s\n' "{\"type\":\"result\",\"is_error\":true,\"result\":\"You've hit your 5-hour limit · resets 3pm\"}"; exit 1 ;;
  limitmsg) jq -cn --arg r "$(<"$AMR_MSG")" '{type:"result",is_error:true,result:$r}'; exit 1 ;;
  limitapi) jq -cn --arg r "$(<"$AMR_MSG")" '{type:"result",is_error:true,api_error:"usage_limit_reached",result:$r}'; exit 1 ;;
  auth) jq -cn '{type:"result",is_error:true,terminal_reason:"api_error",result:"Failed to authenticate. Run `claude auth login` to sign in again."}'; exit 1 ;;
  crash) echo boom >&2; exit 3 ;;
  sleep) exec sleep 5 ;;
esac
STUB
chmod +x "$AMR_BIN/claude"
export AMR_MODE="$TEST_TMP/amr-mode" AMR_CALLS="$TEST_TMP/amr-calls" AMR_DIFF="$TEST_TMP/amr-diff"
# #1183: 가짜 claude가 받은 계정 폴더·고정 경로 기록, 한도 문구, 계정 폴더별 응답. 실제 ~/.claude·~/.ai-harness는 읽지도 쓰지도 않는다.
export AMR_ENVLOG="$TEST_TMP/amr-envlog" AMR_MSG="$TEST_TMP/amr-msg" AMR_HOMEDIR="$TEST_TMP/amr-homedir"
AMR_HOME0="$TEST_TMP/am-homes/h0"
mkdir -p "$AMR_HOME0" "$AMR_HOMEDIR"
amr_mode() { printf '%s\n' "$1" >"$AMR_MODE"; }
amr_limit() { # 한도 문구 → 한도 오류 모드. 예: amr_limit "resets 3pm (Asia/Seoul)". 빈 인자면 리셋 시각이 없는 문구
  if [[ -n "$1" ]]; then printf "You've hit your session limit · %s\n" "$1"; else printf "You've hit your session limit\n"; fi >"$AMR_MSG"
  amr_mode limitmsg
}
amr() { # auto-merge.sh 인자... — 휴지 시간은 AMR_BACKOFF(기본 0), 리뷰 시간 제한은 AMR_TIMEOUT, 시간대는 AMR_TZ, 한도 대기 상한(일)은 AMR_LIMIT_DAYS, 계정 목록 이음매는 AMR_HOMES_CMD
  (
    [[ -z "${AMR_TZ:-}" ]] || export TZ="$AMR_TZ"
    TMPDIR="$AMU/tmp" PATH="$AMR_BIN:$PATH" HM_ISSUE_AUTO_MERGE=1 HM_AUTO_MERGE_REVIEW_CMD="" HM_LLM_BACKOFF_HOURS="${AMR_BACKOFF:-0}" \
      HM_AUTO_MERGE_REVIEW_TIMEOUT_SEC="${AMR_TIMEOUT:-}" HM_AUTO_MERGE_UPDATE_WAIT_SEC=2 HARNESS_METRICS_DIR="$AM_DATA" HM_OPEN_PR_CMD="$AMU/pr" \
      CLAUDE_CONFIG_DIR="$AMR_HOME0" HM_AUTO_MERGE_LIMIT_WAIT_DAYS="${AMR_LIMIT_DAYS:-}" HM_AUTO_MERGE_HOMES_CMD="${AMR_HOMES_CMD:-}" \
      "$ROOT/scripts/auto-merge.sh" "$@"
  )
}
amr_pr() { printf 'https://github.com/acme/am/pull/%s' "$1"; }
amr_enqueue() { # id head → stdout 마지막 줄
  amr enqueue --project am-svc --scope issue --repo "$AMU/remote" --objects "$AMU/obj" --base origin/develop --head "$2" --pr "$(amr_pr "$1")" \
    --since "$AM_SINCE" --result improved --acceptance "$AM_ACC" | tail -n 1
}
amr_start() { # data-name → 새 데이터 디렉토리·호출 기록·병합 기록
  AM_DATA="$TEST_TMP/am-retry-$1"
  : >"$AMR_CALLS"; : >"$AMU/state/merged.log"; : >"$AMU/state/update.log"
}
amr_p() { jq -r "$2" "$(am_pfile "$(amr_pr "$1")")"; }
amr_calls() { wc -l <"$AMR_CALLS" | tr -d ' '; }
amr_count() { am_runs "[.[] | select(.event == \"$1\")] | length"; }
amr_rfile() { printf '%s/auto-merge/reviews/%s-%s.md' "$AM_DATA" "$(printf '%s' "$(amr_pr "$1")" | shasum | cut -c1-16)" "${2:0:12}"; }
AM_MERGED="$AMU/state/merged.log"
amr_iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
amr_ago() { amr_iso $(( $(date -u +%s) - $1 )); } # 초 전의 UTC ISO 시각
amr_edit() { # id jq-식 — 대기열 항목을 고쳐 시간 경과를 흉내 낸다
  local f=""; f="$(am_pfile "$(amr_pr "$1")")"
  jq "$2" "$f" >"$f.tmp" && mv "$f.tmp" "$f"
}
amr_rewind() { # id — 읽은 리셋 시각이 있으면 1분 전으로 돌린다(한도가 풀린 뒤를 흉내 낸다)
  amr_edit "$1" "if has(\"review_reset_at\") then .review_reset_at = \"$(amr_ago 60)\" else . end"
}

# (a) 한도 오류 → 대기열 유지(skip 기록 없음) → 다음 sweep에서 리뷰 통과·CI success면 병합
amr_start a
AMR_HA="$(amu_pr 601)"
amr_mode limit
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$(amr_enqueue 601 "$AMR_HA")" "a usage limit error keeps the PR queued as review pending"
assert_eq "1" "$(am_pending)" "the review-pending PR leaves one pending entry"
assert_eq "true|0|usage_limit" "$(amr_p 601 '"\(.review_pending)|\(.review_retries)|\(.review_error)"')" "the entry records the review pending state, retries and cause"
assert_eq "$AMR_HA" "$(amr_p 601 .head)" "the entry keeps the judged head"
assert_eq "0" "$(amr_count auto_merge_skipped)" "no skip is recorded for a transient review error"
assert_eq "auto_merge_review_pending" "$(am_runs 'last | .event')" "the pending review is recorded"
amr_mode pass
amr_rewind 601 # #1183: 읽은 리셋 시각이 지난 뒤에야 다시 리뷰한다
assert_eq "" "$(amr sweep)" "the sweep prints nothing for the retried PR"
assert_eq "$(amr_pr 601)|$AMR_HA|default" "$(<"$AM_MERGED")" "a passing re-review merges the pinned head in the same sweep"
assert_eq "0" "$(am_pending)" "the merged PR leaves the queue"
assert_eq "auto_merged" "$(am_runs 'last | .event')" "the merge is recorded"
assert_eq "0" "$(amr_count auto_merge_skipped)" "no skip along the way"
assert_eq "2" "$(amr_calls)" "the review ran once at enqueue and once in the sweep"
assert_contains "$(cat "$(amr_rfile 601 "$AMR_HA")")" "- 결과: pass" "the review file now holds the passing verdict"
pass "a usage-limit review error stays queued and merges after a passing re-review"

# (b) 일시 오류가 계속되면 재시도 3회 동안 pending을 유지하고, 세 번째 재시도 뒤에는 마지막 원인으로 사람에게 넘긴다
amr_start b
AMR_HB="$(amu_pr 602)"
amr_mode crash
assert_eq "auto_merge_review_pending independent_review_error:error" "$(amr_enqueue 602 "$AMR_HB")" "a crashing review stays queued"
assert_eq "0|1" "$(amr_p 602 '"\(.review_retries)"')|$(am_pending)" "no retry is counted at enqueue"
assert_eq "" "$(amr sweep)" "retry 1 prints nothing"
assert_eq "1|true|1|2" "$(amr_p 602 '"\(.review_retries)|\(.review_pending)"')|$(am_pending)|$(amr_calls)" "retry 1 keeps the entry and counts"
assert_eq "" "$(amr sweep)" "retry 2 prints nothing"
assert_eq "2|true|1|3" "$(amr_p 602 '"\(.review_retries)|\(.review_pending)"')|$(am_pending)|$(amr_calls)" "retry 2 keeps the entry and counts"
amr_mode sleep
assert_eq "" "$(AMR_TIMEOUT=1 amr sweep)" "the third retry prints nothing"
assert_eq "0" "$(am_pending)" "the entry is dropped after the third failed retry"
assert_eq "4" "$(amr_calls)" "the review ran at enqueue and in three retries"
assert_eq "auto_merge_skipped|independent_review_error:timeout" "$(am_runs 'last | "\(.event)|\(.reason)"')" "the give-up reason names the last cause"
assert_eq "1" "$(amr_count auto_merge_skipped)" "the give-up is recorded once"
assert_eq "" "$(amr sweep)" "nothing is left to retry"
assert_eq "4" "$(amr_calls)" "no review after the give-up"
assert_eq "" "$(<"$AM_MERGED")" "a PR whose review never passed is never merged"
pass "a persistent transient review error is retried three times and then handed to a person"

# (c) 판정 탈락은 enqueue에서도 재시도 중에도 바로 사람에게 넘긴다(대기열 없음)
amr_start c
AMR_HC="$(amu_pr 603)"
amr_mode fail
assert_eq "auto_merge_skipped independent_review_failed" "$(amr_enqueue 603 "$AMR_HC")" "a fail verdict is handed over at once"
assert_eq "0|0" "$(am_pending)|$(amr_count auto_merge_review_pending)" "a fail verdict leaves no pending entry"
AMR_HC2="$(amu_pr 604)"
amr_mode limit
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$(amr_enqueue 604 "$AMR_HC2")" "PR 604 waits on a limit error"
amr_mode fail
amr_rewind 604
assert_eq "" "$(amr sweep)" "a failing retry prints nothing"
assert_eq "auto_merge_skipped|independent_review_failed" "$(am_runs 'last | "\(.event)|\(.reason)"')" "a failing retry is handed over as a failed review"
assert_eq "0" "$(am_pending)" "the failed PR leaves the queue"
assert_eq "1" "$(am_runs '[.[] | select(.event == "auto_merge_skipped" and (.artifact | endswith("/604")))] | length')" "the failed retry is recorded once"
assert_eq "" "$(<"$AM_MERGED")" "a failed review is never merged"
pass "a fail verdict goes to a person at once, also during a retry"

# (d) 재시도 중 호스트 head가 바뀌면 새 head로 다시 판정·리뷰한다
amr_start d
AMR_HD="$(amu_pr 605)"
amr_mode limit
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$(amr_enqueue 605 "$AMR_HD")" "PR 605 waits on a limit error"
git -C "$AMU/obj" checkout -q pr-605
printf 'export const w605 = 2;\n' >"$AMU/obj/src/g605.js"
git -C "$AMU/obj" add -A && git -C "$AMU/obj" commit -q -m "pr 605 again"
git -C "$AMU/obj" push -q origin pr-605 2>/dev/null
AMR_HD2="$(git -C "$AMU/obj" rev-parse HEAD)"
[[ "$AMR_HD2" != "$AMR_HD" ]] || fail "the host head must change for this test"
jq --arg h "$AMR_HD2" '.head = $h | .ci = "pending"' "$AMU/state/605.json" >"$AMU/p.json" && mv "$AMU/p.json" "$AMU/state/605.json"
amr_mode pass
amr_rewind 605
assert_eq "" "$(amr sweep)" "the retry after a head change prints nothing"
assert_eq "$AMR_HD2" "$(amr_p 605 .head)" "the entry pins the new head"
assert_eq "false|null" "$(amr_p 605 '"\(.review_pending // false)|\(.review_error // null)"')" "a passing re-review releases review_pending"
assert_file "$(amr_rfile 605 "$AMR_HD2")"
assert_contains "$(cat "$(amr_rfile 605 "$AMR_HD2")")" "- head: $AMR_HD2" "the review file belongs to the new head"
assert_contains "$(<"$AMR_DIFF")" "export const w605 = 2;" "the new head's change is what the review read"
assert_eq "0" "$(amr_count auto_merge_skipped)" "a moved head is judged again, not dropped"
assert_eq "" "$(<"$AM_MERGED")" "the new head waits for its CI"
amu_status 605 "$AMR_HD2" false
assert_eq "" "$(amr sweep)" "the next sweep prints nothing"
assert_eq "$(amr_pr 605)|$AMR_HD2|default" "$(<"$AM_MERGED")" "the new head is merged once its CI passes"
pass "a head change during the retry is judged and reviewed again"

# (e) 휴지 중이면 리뷰 명령을 부르지 않고 재시도 횟수도 늘리지 않는다 — usage backoff, 자기 마지막 오류(usage_limit)가 한도 시간 안인 경우
amr_start e1
AMR_HE="$(amu_pr 606)"
amr_mode crash
assert_eq "auto_merge_review_pending independent_review_error:error" "$(amr_enqueue 606 "$AMR_HE")" "PR 606 waits on an error"
jq -cn --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{at:$at,event:"finished",reason:"usage_limit"}' >>"$AM_DATA/harvest-auto/runs.jsonl"
amr_mode pass
AMR_CALLS_E="$(amr_calls)"
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "a sweep inside the usage backoff prints nothing"
assert_eq "$AMR_CALLS_E" "$(amr_calls)" "the review command is not called during the usage backoff"
assert_eq "0|true|1" "$(amr_p 606 '"\(.review_retries)|\(.review_pending)"')|$(am_pending)" "waiting does not count as a retry"
assert_eq "" "$(<"$AM_MERGED")" "nothing is merged while waiting"
amr_start e2
AMR_HE2="$(amu_pr 607)"
amr_limit "" # 리셋 시각이 없는 문구: backoff 규칙(리뷰 시각 + 시간)으로 기다린다(#1183)
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$(AMR_BACKOFF=5 amr_enqueue 607 "$AMR_HE2")" "PR 607 waits on a limit error"
amr_mode pass
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "a sweep within the hours of its own limit error prints nothing"
assert_eq "1" "$(amr_calls)" "the review command is not called within the backoff hours of its own limit error"
assert_eq "0|true|1" "$(amr_p 607 '"\(.review_retries)|\(.review_pending)"')|$(am_pending)" "waiting on its own limit error does not count as a retry"
pend="$(am_pfile "$(amr_pr 607)")"
jq '.review_at = "2026-01-01T00:00:00Z"' "$pend" >"$pend.tmp" && mv "$pend.tmp" "$pend"
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "a sweep after the backoff hours prints nothing"
assert_eq "2" "$(amr_calls)" "the review runs again once the backoff hours have passed"
assert_eq "$(amr_pr 607)|$AMR_HE2|default" "$(<"$AM_MERGED")" "and a passing retry merges"
assert_eq "" "$(ls -A "$AMU/tmp")" "temporary review directories are removed"
pass "a review retry waits during the usage backoff without spending a retry"

# (e3) 마지막 시도 뒤 로그인 만료로 끝난 무인 실행이 있으면 기다리되, 그 뒤 다른 실행이 정상으로 끝났거나(다시 로그인)
# 그 기록이 HM_LLM_BACKOFF_HOURS보다 오래되면 다시 리뷰한다 — 재로그인 뒤 영원히 기다리지 않는다.
amr_start e3
AMR_HE3="$(amu_pr 608)"
amr_mode crash
assert_eq "auto_merge_review_pending independent_review_error:error" "$(AMR_BACKOFF=5 amr_enqueue 608 "$AMR_HE3")" "PR 608 waits on an error"
mkdir -p "$AM_DATA/issue-auto"
AMR_NOW="$(date -u +%s)"
jq -cn --arg at "$(amr_iso $((AMR_NOW + 60)))" '{at:$at,event:"finished",reason:"auth_expired"}' >>"$AM_DATA/issue-auto/runs.jsonl"
amr_mode pass
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "a sweep after a login expiry prints nothing"
assert_eq "1" "$(amr_calls)" "the review is not retried while the login is still expired"
assert_eq "0|true" "$(amr_p 608 '"\(.review_retries)|\(.review_pending)"')" "waiting on a login expiry does not count as a retry"
jq -cn --arg at "$(amr_iso $((AMR_NOW + 120)))" '{at:$at,event:"finished",reason:""}' >>"$AM_DATA/issue-auto/runs.jsonl"
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "a sweep after a later run finished normally prints nothing"
assert_eq "2" "$(amr_calls)" "the review is retried once a later unattended run finished after the login expiry"
assert_eq "$(amr_pr 608)|$AMR_HE3|default" "$(<"$AM_MERGED")" "and a passing retry after re-login merges"
amr_start e4
AMR_HE4="$(amu_pr 609)"
amr_mode crash
assert_eq "auto_merge_review_pending independent_review_error:error" "$(AMR_BACKOFF=5 amr_enqueue 609 "$AMR_HE4")" "PR 609 waits on an error"
pend="$(am_pfile "$(amr_pr 609)")"
jq '.review_at = "2026-01-01T00:00:00Z"' "$pend" >"$pend.tmp" && mv "$pend.tmp" "$pend"
mkdir -p "$AM_DATA/issue-auto"
jq -cn '{at:"2026-01-02T00:00:00Z",event:"finished",reason:"auth_expired"}' >>"$AM_DATA/issue-auto/runs.jsonl"
amr_mode pass
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "a sweep after an old login expiry prints nothing"
assert_eq "2" "$(amr_calls)" "a login expiry older than the backoff hours does not hold the retry forever"
assert_eq "$(amr_pr 609)|$AMR_HE4|default" "$(<"$AM_MERGED")" "the retry after an old login expiry merges"
pass "a review retry waits on a login expiry only until it recovers"

# (e5) 휴지가 다른 무인 실행 때문에 이어져도 기다린 시간이 병합 대기 시간(wait_hours)을 넘으면 마지막 원인으로 사람에게 넘긴다.
amr_start e5
AMR_HE5="$(amu_pr 610)"
amr_mode crash
assert_eq "auto_merge_review_pending independent_review_error:error" "$(AMR_BACKOFF=5 amr_enqueue 610 "$AMR_HE5")" "PR 610 waits on an error"
pend="$(am_pfile "$(amr_pr 610)")"
jq '.review_at = "2026-01-01T00:00:00Z"' "$pend" >"$pend.tmp" && mv "$pend.tmp" "$pend"
jq -cn --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{at:$at,event:"finished",reason:"usage_limit"}' >>"$AM_DATA/harvest-auto/runs.jsonl"
amr_mode pass
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "a sweep that gives up a long wait prints nothing"
assert_eq "1" "$(amr_calls)" "no review runs during the backoff"
assert_eq "0" "$(am_pending)" "the entry is dropped once the wait exceeds wait_hours"
assert_eq "auto_merge_skipped|independent_review_error:error" "$(am_runs '[.[] | select(.event == "auto_merge_skipped")] | last | "\(.event)|\(.reason)"')" "the give-up names the last cause"
assert_eq "" "$(<"$AM_MERGED")" "a PR whose review never passed is never merged"
pass "a review retry gives up once the wait exceeds wait_hours"

# AM-RR R1~R7(#1183): 독립 리뷰가 사용량 한도(usage_limit)로 판정을 못 내면 한도가 풀리기 전에 사람에게 넘어가던 문제.
# 대기열 항목은 review_error가 usage_limit인 동안 review_limit_since(첫 한도 시각)와 읽은 리셋 시각 review_reset_at(UTC ISO)을 둔다.
# 시간 경과는 항목의 시각 필드를 고쳐 흉내 낸다. 날짜가 든 한도 문구는 실행 시점에서 만든다: 기대 UTC 값은 제품 코드가 아니라
# DST 없는 고정 오프셋 시간대(Asia/Seoul +9, Asia/Kolkata +5:30) 벽시계 산술로 구한다(연말·월말·자정·어느 머신 시간대에서도 같다).
AMR_SEOUL=32400
AMR_KOLKATA=19800
amr_ts() { LC_ALL=C date -u -r "$1" "+$2" 2>/dev/null || LC_ALL=C date -u -d "@$1" "+$2"; }
amr_clock() { # 시(0-23) [분] → "11pm"·"3:30pm"
  local h12=$(( $1 % 12 )) ap=am min="${2:-0}"
  (( h12 != 0 )) || h12=12
  (( $1 < 12 )) || ap=pm
  if (( min == 0 )); then printf '%s%s\n' "$h12" "$ap"; else printf '%d:%02d%s\n' "$h12" "$min" "$ap"; fi
}
amr_wall() { # 오프셋(초) 일수 시 [분] → AMR_EXP(그 벽시계의 UTC epoch), AMR_MD("Dec 16"), AMR_CLK("11pm")
  local off="$1" s=0 min="${4:-0}"
  s=$(( $(date -u +%s) + off + $2 * 86400 ))
  AMR_EXP=$(( s - s % 86400 + $3 * 3600 + min * 60 - off ))
  AMR_MD="$(amr_ts $((AMR_EXP + off)) %b) $((10#$(amr_ts $((AMR_EXP + off)) %d)))"
  AMR_CLK="$(amr_clock "$3" "$min")"
}
amr_next() { # 오프셋(초) 시 [분] → 지금 뒤 처음 오는 그 벽시계 시각의 UTC epoch
  local off="$1" now=0 s=0 c=0
  now="$(date -u +%s)"; s=$((now + off))
  c=$(( s - s % 86400 + $2 * 3600 + ${3:-0} * 60 - off ))
  (( c > now )) || c=$((c + 86400))
  printf '%s\n' "$c"
}
amr_hour() { local s=$(( $(date -u +%s) + $1 )); printf '%s\n' $(( s % 86400 / 3600 )); } # 오프셋(초) → 그 시간대의 지금 시(0-23)
amr_reset() { amr_p "$1" '.review_reset_at // "none"'; }
amr_assert_reset() { # id epoch1 epoch2 설명 — 정각 경계에서 기대가 바뀔 수 있어 앞뒤 두 기대 중 하나면 통과
  local got=""; got="$(amr_reset "$1")"
  [[ "$got" == "$(amr_iso "$2")" || "$got" == "$(amr_iso "$3")" ]] || fail "$4 (expected=$(amr_iso "$2") actual=$got)"
}
AMR_RID=720
AMR_RH="$(amu_pr "$AMR_RID")"
amr_host() { amu_status "$AMR_RID" "$AMR_RH" false; } # 호스트 상태를 처음(열림·통과·충돌 없음)으로
amr_host_edit() { local f="$AMU/state/$AMR_RID.json"; jq "$1" "$f" >"$f.tmp" && mv "$f.tmp" "$f"; }
amr_wait_enqueue() { # 문구 → 같은 PR을 한도 오류로 대기열에 올린다(AMR_BACKOFF 같은 환경은 호출 앞에 붙인다)
  amr_host; amr_limit "$1"
  amr_enqueue "$AMR_RID" "$AMR_RH"
}
amr_since_has() { [[ "$(amr_p "$1" '.review_limit_since // ""')" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]]; }

# R1 backoff 0(HM_LLM_BACKOFF_HOURS=0)이어도 한도 오류는 기다린다. 예전에는 hours > 0 조건 때문에 대기 없이 sweep 3회 만에 재시도 3회를 다 써서 사람에게 넘어갔다.
amr_start r1
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$(amr_wait_enqueue "")" "R1 a limit error with no reset time keeps the PR queued"
for _ in 1 2 3; do assert_eq "" "$(amr sweep)" "R1 a sweep during the limit wait prints nothing"; done
assert_eq "1" "$(am_pending)" "R1 the PR is still queued after three sweeps with backoff 0"
assert_eq "0|true|usage_limit" "$(amr_p "$AMR_RID" '"\(.review_retries)|\(.review_pending)|\(.review_error)"')" "R1 waiting does not spend a retry"
assert_eq "1" "$(amr_calls)" "R1 the review ran only at enqueue"
assert_eq "0" "$(amr_count auto_merge_skipped)" "R1 no skip is recorded while the limit holds"
amr_since_has "$AMR_RID" || fail "R1 the entry records when the limit wait began (review_limit_since)"
assert_eq "none" "$(amr_reset "$AMR_RID")" "R1 a phrase without a reset time leaves review_reset_at unset"
pass "R1 a usage limit waits even with backoff 0 and spends no retry"

# R2 리셋 시각 문구(날짜·시각·시간대, 쉼표 형식, 옛 |epoch 형식)를 UTC로 읽어 항목과 기록에 남긴다. 리셋 전에는 기다리고 지난 뒤에 다시 리뷰해 병합한다.
amr_start r2
amr_wall $AMR_SEOUL 2 23
AMR_E2="$AMR_EXP"
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$(amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)")" "R2 a dated phrase keeps the PR queued"
assert_eq "$(amr_iso "$AMR_E2")" "$(amr_reset "$AMR_RID")" "R2 'resets <date> at <time> (<zone>)' is stored as the UTC reset time"
assert_eq "$(amr_iso "$AMR_E2")" "$(am_runs '[.[] | select(.event == "auto_merge_review_pending")] | last | .review_reset_at // "none"')" "R2 the review pending record carries the reset time"
amr_since_has "$AMR_RID" || fail "R2 the entry records review_limit_since"
amr_mode pass
assert_eq "" "$(amr sweep)" "R2 a sweep before the reset prints nothing"
assert_eq "1|1|0" "$(amr_calls)|$(am_pending)|$(amr_p "$AMR_RID" .review_retries)" "R2 no re-review before the reset time, even with backoff 0"
amr_edit "$AMR_RID" ".review_reset_at = \"$(amr_ago 60)\""
assert_eq "" "$(amr sweep)" "R2 a sweep after the reset prints nothing"
assert_eq "2|0" "$(amr_calls)|$(am_pending)" "R2 the review runs again once the reset time has passed"
assert_eq "$(amr_pr "$AMR_RID")|$AMR_RH|default" "$(<"$AM_MERGED")" "R2 and a passing re-review merges in the same sweep"
# 쉼표 형식(시간대 없음 → 로컬 시간대), 옛 형식, 31일 안·밖, 지난 시각
amr_start r2b
amr_wall $AMR_KOLKATA 3 15
amr_host; amr_limit "resets $AMR_MD, $AMR_CLK"
AMR_TZ=Asia/Kolkata amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
assert_eq "$(amr_iso "$AMR_EXP")" "$(amr_reset "$AMR_RID")" "R2 'resets <date>, <time>' without a zone reads the local zone"
AMR_EPOCH=$(( $(date -u +%s) + 10800 ))
printf 'Claude AI usage limit reached|%s\n' "$AMR_EPOCH" >"$AMR_MSG"; amr_mode limitapi
amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
assert_eq "$(amr_iso "$AMR_EPOCH")" "$(amr_reset "$AMR_RID")" "R2 the old '|<epoch>' form is read"
amr_wall $AMR_SEOUL 29 15
amr_limit "resets $AMR_MD at 3pm (Asia/Seoul)"; amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
assert_eq "$(amr_iso "$AMR_EXP")" "$(amr_reset "$AMR_RID")" "R2 a reset 29 days away is still read"
amr_wall $AMR_SEOUL 33 15
amr_limit "resets $AMR_MD at 3pm (Asia/Seoul)"; amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
assert_eq "none" "$(amr_reset "$AMR_RID")" "R2 a reset more than 31 days away is not read"
amr_wall $AMR_SEOUL -2 15
amr_limit "resets $AMR_MD at 3pm (Asia/Seoul)"; amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
assert_eq "none" "$(amr_reset "$AMR_RID")" "R2 a date that already passed (next year, too far) is not read"
printf 'Claude AI usage limit reached|%s\n' "$(( $(date -u +%s) - 3600 ))" >"$AMR_MSG"; amr_mode limitapi
amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
assert_eq "none" "$(amr_reset "$AMR_RID")" "R2 an epoch in the past is not read"
printf 'Claude AI usage limit reached|%s\n' "$(( $(date -u +%s) + 40 * 86400 ))" >"$AMR_MSG"; amr_mode limitapi
amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
assert_eq "none" "$(amr_reset "$AMR_RID")" "R2 an epoch more than 31 days away is not read"
# 리셋 시각을 아는 항목은 다른 무인 실행이 남긴 공용 한도 휴지(runs.jsonl finished/usage_limit)와 상관없이 리셋 뒤 다시 리뷰한다.
amr_start r2c
amr_wall $AMR_SEOUL 2 23
AMR_BACKOFF=5 amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
mkdir -p "$AM_DATA/harvest-auto"
jq -cn --arg at "$(amr_ago 0)" '{at:$at,event:"finished",reason:"usage_limit"}' >>"$AM_DATA/harvest-auto/runs.jsonl"
amr_mode pass
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "R2 a sweep before the reset prints nothing under a shared limit pause"
assert_eq "1" "$(amr_calls)" "R2 no re-review before the reset time under a shared limit pause"
amr_edit "$AMR_RID" ".review_reset_at = \"$(amr_ago 60)\""
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "R2 a sweep after the reset prints nothing under a shared limit pause"
assert_eq "2" "$(amr_calls)" "R2 a known reset time ignores another unattended run's shared limit pause"
assert_eq "$(amr_pr "$AMR_RID")|$AMR_RH|default" "$(<"$AM_MERGED")" "R2 and the passing re-review merges"
pass "R2 reset time phrases are read as UTC and the review waits for them"

# R3 날짜 없는 문구·시간대 없는 문구는 읽고, 모르는 시간대·리셋 시각 없는 문구는 못 읽은 것이다(필드 없음). 못 읽으면 backoff 0에서도 기본 5시간 규칙으로 기다린다.
amr_start r3
E1="$(amr_next $AMR_SEOUL 15 30)"
amr_host; amr_limit "resets 3:30pm (Asia/Seoul)"; amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
E2="$(amr_next $AMR_SEOUL 15 30)"
amr_assert_reset "$AMR_RID" "$E1" "$E2" "R3 a phrase with a zone and no date reads the next occurrence of the time"
for AMR_SPEC in ahead past 0 12; do # 앞으로 3시간·이미 지난 시각(내일)·12am·12pm — 시간대 없음은 로컬 시간대(Asia/Kolkata)
  case "$AMR_SPEC" in
    ahead) AMR_HH=$(( ($(amr_hour $AMR_KOLKATA) + 3) % 24 )) ;;
    past) AMR_HH=$(( ($(amr_hour $AMR_KOLKATA) + 21) % 24 )) ;;
    *) AMR_HH="$AMR_SPEC" ;;
  esac
  E1="$(amr_next $AMR_KOLKATA "$AMR_HH" 0)"
  amr_host; amr_limit "resets $(amr_clock "$AMR_HH")"; AMR_TZ=Asia/Kolkata amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
  E2="$(amr_next $AMR_KOLKATA "$AMR_HH" 0)"
  amr_assert_reset "$AMR_RID" "$E1" "$E2" "R3 a phrase without date and zone reads the local zone ($AMR_SPEC: $(amr_clock "$AMR_HH"))"
done
amr_wall $AMR_SEOUL 2 15
for AMR_BAD in "Mars/Olympus" "Not/AZone" "../../etc/passwd" "Asia/Seoul; touch $TEST_TMP/am-tz-pwned"; do
  amr_host; amr_limit "resets $AMR_MD at 3pm ($AMR_BAD)"; amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
  assert_eq "none" "$(amr_reset "$AMR_RID")" "R3 an unknown or malformed zone ($AMR_BAD) is not read as UTC"
  amr_since_has "$AMR_RID" || fail "R3 the entry still records review_limit_since for ($AMR_BAD)"
  AMR_C3="$(amr_calls)"
  amr_mode pass
  assert_eq "" "$(amr sweep)" "R3 a sweep prints nothing"
  assert_eq "$AMR_C3|1" "$(amr_calls)|$(am_pending)" "R3 an unreadable reset falls back to the 5 hour rule even with backoff 0 ($AMR_BAD)"
done
assert_not_file "$TEST_TMP/am-tz-pwned"
amr_host; amr_limit ""; amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
assert_eq "none" "$(amr_reset "$AMR_RID")" "R3 a phrase with no reset time leaves review_reset_at unset"
AMR_C3="$(amr_calls)"
amr_mode pass
amr_edit "$AMR_RID" ".review_at = \"$(amr_ago 14400)\""
assert_eq "" "$(amr sweep)" "R3 a sweep 4 hours after the limit prints nothing"
assert_eq "$AMR_C3|1" "$(amr_calls)|$(am_pending)" "R3 backoff 0 still waits the default 5 hours when the reset is unknown"
amr_edit "$AMR_RID" ".review_at = \"$(amr_ago 21600)\""
assert_eq "" "$(amr sweep)" "R3 a sweep 6 hours after the limit prints nothing"
assert_eq "$((AMR_C3 + 1))|0" "$(amr_calls)|$(am_pending)" "R3 the review runs again after the 5 hours"
assert_eq "$(amr_pr "$AMR_RID")|$AMR_RH|default" "$(<"$AM_MERGED")" "R3 and the passing re-review merges"
pass "R3 unreadable or missing reset times wait by the 5 hour rule"

# R4 리셋 뒤 재리뷰가 또 한도면 재시도 수는 그대로(2였던 항목 포함), review_limit_since는 유지, review_reset_at은 새 값. 통과하거나 다른 오류로 바뀌면 두 필드를 지운다.
amr_start r4
amr_wall $AMR_SEOUL 2 23
amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
AMR_SINCE4="$(amr_ago 172800)"
amr_edit "$AMR_RID" ".review_limit_since = \"$AMR_SINCE4\" | .review_reset_at = \"$(amr_ago 60)\""
amr_wall $AMR_SEOUL 1 23
amr_limit "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
assert_eq "" "$(amr sweep)" "R4 a re-review that hits the limit again prints nothing"
assert_eq "2|1" "$(amr_calls)|$(am_pending)" "R4 the review ran again after the reset and the PR stays queued"
assert_eq "true|usage_limit|0" "$(amr_p "$AMR_RID" '"\(.review_pending)|\(.review_error)|\(.review_retries)"')" "R4 a repeated limit does not spend a retry"
assert_eq "$AMR_SINCE4" "$(amr_p "$AMR_RID" '.review_limit_since // "none"')" "R4 review_limit_since is kept"
assert_eq "$(amr_iso "$AMR_EXP")" "$(amr_reset "$AMR_RID")" "R4 review_reset_at is updated to the new reset"
assert_eq "0" "$(amr_count auto_merge_skipped)" "R4 no skip is recorded"
assert_eq "$(amr_iso "$AMR_EXP")" "$(am_runs '[.[] | select(.event == "auto_merge_review_pending")] | last | .review_reset_at // "none"')" "R4 the pending record carries the new reset"
# 재시도 수가 2였던 항목(마지막 재시도, hold=0)도 한도면 대기열에 남긴다.
amr_wall $AMR_SEOUL 3 23
amr_edit "$AMR_RID" ".review_retries = 2 | .review_reset_at = \"$(amr_ago 60)\""
amr_limit "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
assert_eq "" "$(amr sweep)" "R4 the last retry that hits the limit prints nothing"
assert_eq "3|1" "$(amr_calls)|$(am_pending)" "R4 the review ran and an entry with 2 retries stays queued on a limit"
assert_eq "2|$AMR_SINCE4|$(amr_iso "$AMR_EXP")" "$(amr_p "$AMR_RID" '"\(.review_retries)|\(.review_limit_since)|\(.review_reset_at)"')" "R4 retries stay 2 and the new reset is stored"
assert_eq "0" "$(amr_count auto_merge_skipped)" "R4 the last retry on a limit is not handed to a person"
# 다른 원인의 오류로 바뀌면 두 필드를 지운다(다른 오류는 재시도를 센다).
amr_start r4b
amr_wall $AMR_SEOUL 2 23
amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
amr_edit "$AMR_RID" ".review_limit_since = \"$(amr_ago 3600)\" | .review_reset_at = \"$(amr_ago 60)\""
amr_mode crash
assert_eq "" "$(amr sweep)" "R4 a retry that fails with another error prints nothing"
assert_eq "true|error|1" "$(amr_p "$AMR_RID" '"\(.review_pending)|\(.review_error)|\(.review_retries)"')" "R4 another error replaces the limit and counts a retry"
assert_eq "false|false" "$(amr_p "$AMR_RID" '"\(has("review_limit_since"))|\(has("review_reset_at"))"')" "R4 another error clears review_limit_since and review_reset_at"
# 리뷰를 통과하면 지운다(CI가 아직이라 대기열에 남는다).
amr_start r4c
amr_wall $AMR_SEOUL 2 23
amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
amr_edit "$AMR_RID" ".review_limit_since = \"$(amr_ago 3600)\" | .review_reset_at = \"$(amr_ago 60)\""
amr_host_edit '.ci = "pending"'
amr_mode pass
assert_eq "" "$(amr sweep)" "R4 a passing re-review with CI pending prints nothing"
assert_eq "1|2" "$(am_pending)|$(amr_calls)" "R4 the re-review passed and the PR waits for CI"
assert_eq "false|false|false|false" "$(amr_p "$AMR_RID" '[has("review_pending"), has("review_error"), has("review_limit_since"), has("review_reset_at")] | map(tostring) | join("|")')" "R4 a passing review clears the limit wait fields"
pass "R4 a repeated limit keeps retries and the first limit time; a pass or another error clears the fields"

# R5 한도 대기 상한: wait_hours가 아니라 review_limit_since 기준의 새 상한(HM_AUTO_MERGE_LIMIT_WAIT_DAYS, 기본 7, 1 이상 정수 아니면 7).
# 넘으면 리뷰하지 않고 independent_review_error:usage_limit로 넘긴다. 리셋 시각이 이미 지났으면 상한과 관계없이 한 번 다시 리뷰한다.
amr_start r5a
amr_wall $AMR_SEOUL 3 23
amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
amr_edit "$AMR_RID" ".review_limit_since = \"$(amr_ago $((4 * 86400)))\""
amr_mode pass
AMR_C5="$(amr_calls)"
for AMR_D in "" 0 abc 1.5 -3; do
  assert_eq "" "$(AMR_LIMIT_DAYS="$AMR_D" amr sweep)" "R5 a sweep with limit days '$AMR_D' prints nothing"
  assert_eq "$AMR_C5|1|0" "$(amr_calls)|$(am_pending)|$(amr_count auto_merge_skipped)" "R5 a 4 day old limit wait keeps waiting with limit days '$AMR_D' (default 7)"
done
assert_eq "" "$(AMR_LIMIT_DAYS=2 amr sweep)" "R5 a sweep with a 2 day cap prints nothing"
assert_eq "$AMR_C5|0" "$(amr_calls)|$(am_pending)" "R5 a limit wait over the configured cap is handed over without a review"
assert_eq "auto_merge_skipped|independent_review_error:usage_limit" "$(am_runs 'last | "\(.event)|\(.reason)"')" "R5 the hand-over names the usage limit"
amr_start r5b
amr_wall $AMR_SEOUL 3 23
amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
amr_edit "$AMR_RID" ".review_limit_since = \"$(amr_ago $((8 * 86400)))\""
amr_mode pass
AMR_C5="$(amr_calls)"
assert_eq "" "$(AMR_LIMIT_DAYS=10 amr sweep)" "R5 a sweep with a 10 day cap prints nothing"
assert_eq "$AMR_C5|1|0" "$(amr_calls)|$(am_pending)|$(amr_count auto_merge_skipped)" "R5 an 8 day old wait stays within a 10 day cap"
assert_eq "" "$(AMR_LIMIT_DAYS=abc amr sweep)" "R5 a sweep with an invalid cap prints nothing"
assert_eq "$AMR_C5|0" "$(amr_calls)|$(am_pending)" "R5 an invalid cap falls back to 7 days and hands an 8 day wait over without a review"
assert_eq "auto_merge_skipped|independent_review_error:usage_limit" "$(am_runs 'last | "\(.event)|\(.reason)"')" "R5 the 8 day hand-over names the usage limit"
assert_eq "1" "$(amr_count auto_merge_skipped)" "R5 the hand-over is recorded once"
# review_limit_since가 없는 예전 항목은 review_at, 그것도 없으면 at을 쓴다.
AMR_OLD8="$(amr_ago $((8 * 86400)))"
AMR_N5=0
for AMR_OLD in 'del(.review_limit_since) | .review_at = "@O@"' 'del(.review_limit_since, .review_at) | .at = "@O@"'; do
  AMR_N5=$((AMR_N5 + 1))
  amr_start "r5c-$AMR_N5"
  amr_wall $AMR_SEOUL 3 23
  amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
  amr_edit "$AMR_RID" "${AMR_OLD//@O@/$AMR_OLD8}"
  AMR_C5="$(amr_calls)"
  assert_eq "" "$(amr sweep)" "R5 a legacy entry sweep prints nothing"
  assert_eq "$AMR_C5|0|independent_review_error:usage_limit" "$(amr_calls)|$(am_pending)|$(am_runs 'last | .reason')" "R5 a legacy entry falls back to its older time field ($AMR_OLD)"
done
# 리셋 시각이 이미 지났으면 상한을 넘어도(공용 한도 휴지가 있어도) 한 번 다시 리뷰한다.
amr_start r5d
amr_wall $AMR_SEOUL 3 23
AMR_BACKOFF=5 amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
amr_edit "$AMR_RID" ".review_limit_since = \"$AMR_OLD8\" | .review_reset_at = \"$(amr_ago 60)\""
mkdir -p "$AM_DATA/harvest-auto"
jq -cn --arg at "$(amr_ago 0)" '{at:$at,event:"finished",reason:"usage_limit"}' >>"$AM_DATA/harvest-auto/runs.jsonl"
amr_mode pass
assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "R5 a sweep after the reset prints nothing"
assert_eq "2|0|0" "$(amr_calls)|$(am_pending)|$(amr_count auto_merge_skipped)" "R5 a passed reset time reviews once even beyond the cap"
assert_eq "$(amr_pr "$AMR_RID")|$AMR_RH|default" "$(<"$AM_MERGED")" "R5 and the passing re-review merges"
pass "R5 the limit wait cap counts from review_limit_since and a passed reset reviews once"

# R6 한도 대기 중에는 호스트가 충돌이라 해도(sweep_one → sweep_revalidate force) 리뷰하지 않고 대기를 유지한다. 닫힘·사람 활동 확인은 그 앞이다.
# 호스트 조회 실패는 한도 대기 중이면 wait_hours(72시간)가 아니라 새 상한으로 status_unknown을 판단한다.
for AMR_VARIANT in reset noreset; do
  amr_start "r6a-$AMR_VARIANT"
  amr_wall $AMR_SEOUL 3 23
  if [[ "$AMR_VARIANT" == reset ]]; then
    amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
  else
    AMR_BACKOFF=5 amr_wait_enqueue "" >/dev/null
  fi
  AMR_SINCE6="$(amr_p "$AMR_RID" .review_limit_since)"
  amr_host_edit '.mergeable = "conflicting"'
  amr_mode pass
  assert_eq "" "$(AMR_BACKOFF=5 amr sweep)" "R6 a sweep with a conflicting host prints nothing ($AMR_VARIANT)"
  assert_eq "1|1|0" "$(amr_calls)|$(am_pending)|$(amr_count auto_merge_skipped)" "R6 a conflict during the limit wait does not run the review ($AMR_VARIANT)"
  assert_eq "true|0|$AMR_SINCE6" "$(amr_p "$AMR_RID" '"\(.review_pending)|\(.review_retries)|\(.review_limit_since)"')" "R6 the wait is kept as it was ($AMR_VARIANT)"
  assert_eq "" "$(<"$AM_MERGED")" "R6 nothing is merged ($AMR_VARIANT)"
done
# 호스트 조회 실패: 한도 대기 중이면 at이 72시간을 넘었어도 새 상한 안이면 기다린다.
amr_start r6b
amr_wall $AMR_SEOUL 3 23
amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
amr_edit "$AMR_RID" ".review_limit_since = \"$(amr_ago $((4 * 86400)))\" | .at = \"$(amr_ago $((5 * 86400)))\""
mv "$AMU/state/$AMR_RID.json" "$AMU/state/$AMR_RID.json.off"
assert_eq "" "$(amr sweep)" "R6 a sweep with a failing host lookup prints nothing"
assert_eq "1|1|0" "$(amr_calls)|$(am_pending)|$(amr_count auto_merge_skipped)" "R6 a failed host lookup within the limit cap keeps waiting although at is older than wait_hours"
amr_edit "$AMR_RID" ".review_limit_since = \"$(amr_ago $((8 * 86400)))\" | .at = \"$(amr_ago $((9 * 86400)))\""
assert_eq "" "$(amr sweep)" "R6 a sweep over the cap prints nothing"
assert_eq "0|1" "$(am_pending)|$(amr_count auto_merge_skipped)" "R6 a failed host lookup beyond the limit cap is handed over"
assert_eq "auto_merge_skipped|status_unknown" "$(am_runs 'last | "\(.event)|\(.reason)"')" "R6 the hand-over says status_unknown"
mv "$AMU/state/$AMR_RID.json.off" "$AMU/state/$AMR_RID.json"
# 닫힘·사람 활동은 한도 대기 판정보다 먼저다(상한을 넘은 항목이라도 그 사유로 넘긴다).
for AMR_HOST_CASE in 'closed|.state = "closed"' 'human_activity|.activity = 1'; do
  amr_start "r6c-${AMR_HOST_CASE%%|*}"
  amr_wall $AMR_SEOUL 3 23
  amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
  amr_edit "$AMR_RID" ".review_limit_since = \"$AMR_OLD8\""
  amr_host_edit "${AMR_HOST_CASE#*|}"
  assert_eq "" "$(amr sweep)" "R6 a sweep prints nothing (${AMR_HOST_CASE%%|*})"
  assert_eq "0|auto_merge_skipped|${AMR_HOST_CASE%%|*}|1" "$(am_pending)|$(am_runs 'last | "\(.event)|\(.reason)"')|$(amr_calls)" "R6 the host check wins over the limit wait (${AMR_HOST_CASE%%|*})"
done
# 한도가 풀려 다시 리뷰하는 우회 경로(sweep_revalidate)가 또 한도로 끝나면 기존 review_limit_since와 review_retries를 지킨다.
# 우회 경로는 호스트에서 브랜치를 갱신하므로(스텁이 기준 브랜치를 병합해 새 head를 만든다) 기준 브랜치를 먼저 움직인다 — 이 PR(721)만 쓴다.
AMR_RID=721
AMR_RH="$(amu_pr "$AMR_RID")"
amr_start r6d
amr_wall $AMR_SEOUL 3 23
amr_wait_enqueue "resets $AMR_MD at $AMR_CLK (Asia/Seoul)" >/dev/null
AMR_SINCE6="$(amr_ago $((2 * 86400)))"
amr_edit "$AMR_RID" ".review_limit_since = \"$AMR_SINCE6\" | .review_retries = 1 | .review_reset_at = \"$(amr_ago 60)\""
amu_advance r6d
amr_host_edit '.mergeable = "conflicting"'
amr_wall $AMR_SEOUL 1 23
amr_limit "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
assert_eq "" "$(amr sweep)" "R6 a revalidation that hits the limit prints nothing"
assert_eq "2|1|0" "$(amr_calls)|$(am_pending)|$(amr_count auto_merge_skipped)" "R6 the forced revalidation reviewed once and the PR stays queued"
assert_eq "true|usage_limit|1|$AMR_SINCE6|$(amr_iso "$AMR_EXP")" "$(amr_p "$AMR_RID" '"\(.review_pending)|\(.review_error)|\(.review_retries)|\(.review_limit_since)|\(.review_reset_at)"')" "R6 a limit during revalidation keeps retries and review_limit_since and stores the new reset"
pass "R6 a conflicting or unreachable host does not bypass the limit wait"

# R7 계정 자동 전환(account-switch.json enabled)이 켜져 있고 리뷰가 usage_limit일 때만 다른 계정 폴더(CLAUDE_CONFIG_DIR)로 같은 리뷰를 바로 다시 돌린다.
# 후보: 재로그인 불필요·usage가 숫자이고 100 미만·이번 리뷰에서 시도하지 않음(물려받은 폴더와 chosen은 시도한 것). 호스트 계정 선택은 바꾸지 않는다.
# 계정 목록 이음매 HM_AUTO_MERGE_HOMES_CMD는 HM_ISSUE_AUTO_HOMES_CMD와 같은 형식(JSON 배열)으로 받은 인자를 기록한다 — 원본 저장소 경로는 --pin-path로 넘어와야 한다.
cat >"$TEST_TMP/am-homes.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$AMR_HOMES_LOG"
cat "$AMR_HOMES_JSON"
STUB
chmod +x "$TEST_TMP/am-homes.sh"
export AMR_HOMES_LOG="$TEST_TMP/amr-homes-log" AMR_HOMES_JSON="$TEST_TMP/amr-homes-json"
AMR_HCMD="bash $TEST_TMP/am-homes.sh"
AMR_HD="$TEST_TMP/am-homes" # AMR_HOME0(h0)가 물려받은 CLAUDE_CONFIG_DIR이다
mkdir -p "$AMR_HD"
# h1 로그인 필요, h2 사용량 100, h3·h4 사용량이 숫자 아님, h5 chosen, h6·h7 후보
amr_homes_json() { # [any면 후보 없음]
  jq -cn --arg d "$AMR_HD" --arg only "${1:-}" '[
    {name:"main", home:"\($d)/h0", needs_sign_in:false, usage:100},
    {name:"signin", home:"\($d)/h1", needs_sign_in:true, usage:10},
    {name:"full", home:"\($d)/h2", needs_sign_in:false, usage:100},
    {name:"unknown", home:"\($d)/h3", needs_sign_in:false, usage:"n/a"},
    {name:"nousage", home:"\($d)/h4", needs_sign_in:false, usage:null},
    {name:"pinned", home:"\($d)/h5", needs_sign_in:false, usage:5, chosen:true}]
    + (if $only == "" then [{name:"ok1", home:"\($d)/h6", needs_sign_in:false, usage:40}, {name:"ok2", home:"\($d)/h7", needs_sign_in:false, usage:20}] else [] end)' >"$AMR_HOMES_JSON"
}
amr_acct() { # true|false [any] — 계정 자동 전환 설정·계정 목록·호출 기록·계정 폴더별 응답을 처음으로
  mkdir -p "$AM_DATA"
  printf '{"enabled":%s}\n' "$1" >"$AM_DATA/account-switch.json"
  : >"$AMR_ENVLOG"; : >"$AMR_HOMES_LOG"
  rm -f "$AMR_HOMEDIR"/*
  amr_homes_json "${2:-}"
}
amr_homemsg() { printf "You've hit your session limit · %s\n" "$2" >"$AMR_HOMEDIR/$1.msg"; } # 폴더 이름 문구 — 그 계정 폴더로 부르면 한도 오류
amr_envs() { cut -d'|' -f1 "$AMR_ENVLOG" | sed -e "s#$AMR_HD/##" | tr '\n' ' '; } # 가짜 claude가 받은 CLAUDE_CONFIG_DIR(폴더 이름)
amr_pins() { cut -d'|' -f2 "$AMR_ENVLOG" | sed -e "s#$AMU/remote#REPO#" | tr '\n' ' '; } # 가짜 claude가 받은 HM_ACCOUNT_PIN_PATH
AMR_RID=722
AMR_RH="$(amu_pr "$AMR_RID")"
amr_start r7a
amr_acct true
AMR_SWITCH_SUM="$(cksum <"$AM_DATA/account-switch.json")"
amr_wall $AMR_SEOUL 2 23
amr_homemsg h0 "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
amr_mode byhome; amr_host
assert_eq "auto_merge_queued" "$(AMR_HOMES_CMD="$AMR_HCMD" amr_enqueue "$AMR_RID" "$AMR_RH")" "R7 a limit on the inherited account is retried on another account and passes"
assert_eq "h0 h6 " "$(amr_envs)" "R7 the retry uses the first eligible account folder (not signed-in, full, unknown usage, chosen or inherited)"
assert_eq "$AMR_SWITCH_SUM" "$(cksum <"$AM_DATA/account-switch.json")" "R7 the host account selection (account-switch.json) is not changed"
assert_eq "0" "$(amr_count auto_merge_review_pending)" "R7 a passing retry leaves no review pending record"
# 다른 계정도 한도·로그인 만료면 다음 후보, 후보가 다 떨어지면 usage_limit로 끝내고 읽은 리셋 시각 중 가장 이른 것을 쓴다.
amr_acct true
amr_wall $AMR_SEOUL 3 23; amr_homemsg h0 "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
amr_wall $AMR_SEOUL 1 23; amr_homemsg h6 "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
AMR_EARLY="$AMR_EXP"
: >"$AMR_HOMEDIR/h7.auth"
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$(AMR_HOMES_CMD="$AMR_HCMD" amr_enqueue "$AMR_RID" "$AMR_RH")" "R7 with no account left the review ends as a usage limit"
assert_eq "h0 h6 h7 " "$(amr_envs)" "R7 an account at its limit or signed out is skipped for the next candidate"
assert_eq "$(amr_iso "$AMR_EARLY")" "$(amr_reset "$AMR_RID")" "R7 the earliest reset time read is stored"
amr_acct true
amr_wall $AMR_SEOUL 2 23; amr_homemsg h0 "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
: >"$AMR_HOMEDIR/h6.auth"
assert_eq "auto_merge_queued" "$(AMR_HOMES_CMD="$AMR_HCMD" amr_enqueue "$AMR_RID" "$AMR_RH")" "R7 a signed-out account is skipped and the next candidate passes"
assert_eq "h0 h6 h7 " "$(amr_envs)" "R7 the third account was used after the second signed out"
# 꺼짐·후보 없음·한도가 아닌 오류는 다른 계정을 쓰지 않는다.
amr_acct false
amr_wall $AMR_SEOUL 2 23; amr_homemsg h0 "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$(AMR_HOMES_CMD="$AMR_HCMD" amr_enqueue "$AMR_RID" "$AMR_RH")" "R7 with account switching off the limit waits"
assert_eq "h0 |0" "$(amr_envs)|$(wc -l <"$AMR_HOMES_LOG" | tr -d ' ')" "R7 switching off tries one account and never looks up the others"
assert_eq "$(amr_iso "$AMR_EXP")" "$(amr_reset "$AMR_RID")" "R7 the read reset time is stored"
amr_acct true any
amr_wall $AMR_SEOUL 2 23; amr_homemsg h0 "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$(AMR_HOMES_CMD="$AMR_HCMD" amr_enqueue "$AMR_RID" "$AMR_RH")" "R7 with no candidate the limit waits"
assert_eq "h0 " "$(amr_envs)" "R7 no candidate means one review only"
assert_eq "$(amr_iso "$AMR_EXP")" "$(amr_reset "$AMR_RID")" "R7 the inherited account's reset time is stored"
amr_acct true
amr_mode crash
assert_eq "auto_merge_review_pending independent_review_error:error" "$(AMR_HOMES_CMD="$AMR_HCMD" amr_enqueue "$AMR_RID" "$AMR_RH")" "R7 a non-limit error is not retried on another account"
assert_eq "1|0" "$(wc -l <"$AMR_ENVLOG" | tr -d ' ')|$(wc -l <"$AMR_HOMES_LOG" | tr -d ' ')" "R7 only a usage limit looks up other accounts"
# sweep 경로: 리셋 뒤 재리뷰가 또 한도면 다른 계정으로 다시 돌려 병합한다. 리뷰 저장소는 임시 bare지만 고정 경로는 원본 저장소다.
amr_start r7b
amr_acct false
amr_wall $AMR_SEOUL 2 23; amr_homemsg h0 "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
amr_mode byhome; amr_host
AMR_HOMES_CMD="$AMR_HCMD" amr_enqueue "$AMR_RID" "$AMR_RH" >/dev/null
amr_edit "$AMR_RID" ".review_reset_at = \"$(amr_ago 60)\""
amr_acct true
amr_wall $AMR_SEOUL 1 23; amr_homemsg h0 "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
assert_eq "" "$(AMR_HOMES_CMD="$AMR_HCMD" amr sweep)" "R7 a sweep that switches account prints nothing"
assert_eq "h0 h6 " "$(amr_envs)" "R7 the sweep retried on another account"
assert_eq "REPO REPO " "$(amr_pins)" "R7 every review pins the original repository, not the temporary review clone"
assert_contains "$(<"$AMR_HOMES_LOG")" "--pin-path $AMU/remote" "R7 the account lookup gets the original repository path"
assert_eq "$(amr_pr "$AMR_RID")|$AMR_RH|default" "$(<"$AM_MERGED")" "R7 the passing retry on another account merges in the same sweep"
assert_eq "0" "$(am_pending)" "R7 the merged PR leaves the queue"
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
pass "R7 a usage limit retries on another eligible account folder only when switching is on"

# R8(#1236): 단일 고정 규칙(묶음 아님) 저장소의 다른 계정 리뷰는 고정 계정만 후보로 삼는다 — 고정 밖 계정(hg, 사용량 5)으로 돌지 않는다.
# 고정 계정(hb)뿐이면 후보가 둘 미만이라 다른 계정 재시도 없이 usage_limit로 끝난다. 계정 목록은 가짜 Orca로 실제 account_switch.py homes를 거친다(이음매 없음).
amr_start r8
mkdir -p "$AMR_HD/hg" "$AMR_HD/hb"
AMR_ORCA="$TEST_TMP/amr-orca"; AMR_ORCA_MODEL="$TEST_TMP/amr-orca-model.json"
cat >"$AMR_ORCA" <<EOF
#!/usr/bin/env bash
exec jq 'def rl(\$u): {status: "ok", session: {usedPercent: \$u}};
  {ok: true, result: {claude: {accounts: [.accounts[] | del(.usage)], activeAccountId: .active},
    rateLimits: {claude: (rl(.accounts[0].usage) + {usageMetadata: {readingAccount: {accountId: .active}}}),
      inactiveClaudeAccounts: [.accounts[1:][] | {accountId: .id, rateLimits: rl(.usage)}]}}}' "$AMR_ORCA_MODEL"
EOF
chmod +x "$AMR_ORCA"
jq -n --arg m "$AMR_HD/h0" --arg g "$AMR_HD/hg" --arg b "$AMR_HD/hb" '
  {active: "00000001-0000-4000-8000-000000000001", accounts: [
    {id: "00000001-0000-4000-8000-000000000001", email: "main@example.com", home: $m, usage: 80},
    {id: "00000007-0000-4000-8000-000000000001", email: "g@example.com", home: $g, usage: 5},
    {id: "00000002-0000-4000-8000-000000000001", email: "b@example.com", home: $b, usage: 10}]}' >"$AMR_ORCA_MODEL"
amr_acct false
jq -n '{enabled: true, primary: "main@example.com", secondaries: ["g@example.com", "b@example.com"], switch_at: 80, secondary_max: 90,
  return_below: 30, min_hold_minutes: 0, defer_when_busy: false, resume: false}' >"$AM_DATA/account-switch.json"
jq -n --arg p "$(cd "$AMU/remote" && pwd -P)" '{enabled: true, rules: [{path: $p, account: "b@example.com"}]}' >"$AM_DATA/account-pin.json"
assert_not_file "$AM_DATA/account-pin/groups.tsv"
amr_wall $AMR_SEOUL 2 23
amr_homemsg h0 "resets $AMR_MD at $AMR_CLK (Asia/Seoul)"
amr_mode byhome; amr_host
R8_OUT="$(ORCA_CLI_COMMAND="$AMR_ORCA" amr_enqueue "$AMR_RID" "$AMR_RH")"
assert_eq "h0 " "$(amr_envs)" "R8 the retry never runs on an account outside the single pin"
assert_eq "auto_merge_review_pending independent_review_error:usage_limit" "$R8_OUT" "R8 a single pin leaves no other account to retry on"
pass "R8 a single pin limits the other-account review to the pinned account"

# AM-P(#1061) sweep --pr <url>: 그 PR 하나만 같은 lock·sweep_one·기록 흐름으로 처리한다. 이슈 감시 큐 worker가 관문 통과 직후 부른다.
AM_DATA="$TEST_TMP/am-sweep-pr"
export AM_PR_STATE_DIR="$TEST_TMP/am-sweep-pr-state" AM_PR_LOG="$TEST_TMP/am-sweep-pr-merged"
mkdir -p "$AM_PR_STATE_DIR"
amp() { HM_SYNC_AUTO_MERGE=1 am "$@"; }
amp_pr() { printf 'https://github.com/acme/am/pull/%s' "$1"; }
amp_merged() { cat "$AM_PR_LOG" 2>/dev/null; }
am_sync_enqueue "$(amp_pr 51)" >/dev/null
am_sync_enqueue "$(amp_pr 52)" >/dev/null
am_state 51; am_state 52
amp sweep --pr "$(amp_pr 51)"
assert_eq "$(amp_pr 51)|$AM_SYNC_OK|squash" "$(amp_merged)" "AM-P1 sweep --pr merges only that PR"
assert_eq "auto_merged" "$(jq -sr --arg pr "$(amp_pr 51)" '[.[] | select(.artifact == $pr)] | last | .event' "$AM_DATA/harvest-auto/runs.jsonl")" "AM-P1 the merge is recorded"
assert_not_file "$(am_pfile "$(amp_pr 51)")"
assert_file "$(am_pfile "$(amp_pr 52)")"
assert_eq "0" "$(jq -sr --arg pr "$(amp_pr 52)" '[.[] | select(.artifact == $pr and (.event == "auto_merged" or .event == "auto_merge_skipped"))] | length' "$AM_DATA/harvest-auto/runs.jsonl")" "AM-P1 the other PR is untouched"
pass "AM-P1 sweep --pr handles only the named PR"

# AM-P2 CI 진행 중이면 기록·병합 없이 대기열에 남는다.
am_sync_enqueue "$(amp_pr 53)" >/dev/null
am_state 53 "$AM_SYNC_OK" '.ci = "pending"'
: >"$AM_PR_LOG"
amp sweep --pr "$(amp_pr 53)"
assert_eq "" "$(amp_merged)" "AM-P2 pending CI does not merge"
assert_file "$(am_pfile "$(amp_pr 53)")"
assert_eq "0" "$(jq -sr --arg pr "$(amp_pr 53)" '[.[] | select(.artifact == $pr and (.event == "auto_merged" or .event == "auto_merge_skipped"))] | length' "$AM_DATA/harvest-auto/runs.jsonl")" "AM-P2 no conclusion is recorded"
pass "AM-P2 sweep --pr leaves a PR with pending CI queued"

# AM-P3 겹침: (a) sweep --pr 뒤 정기 sweep, (b) 다른 sweep이 lock을 쥔 동안 sweep --pr → 아무것도 안 함, 뒤의 정기 sweep이 병합. 병합은 1회.
rm -f "$AM_DATA"/auto-merge/pending/*.json
: >"$AM_PR_LOG"
am_sync_enqueue "$(amp_pr 54)" >/dev/null
am_state 54
amp sweep --pr "$(amp_pr 54)"
amp sweep
assert_eq "$(amp_pr 54)|$AM_SYNC_OK|squash" "$(amp_merged)" "AM-P3a a periodic sweep after sweep --pr does not merge again"
: >"$AM_PR_LOG"
am_sync_enqueue "$(amp_pr 55)" >/dev/null
am_state 55
mkdir -p "$AM_DATA/auto-merge/sweep.lock"
printf '%s\n' "$$" >"$AM_DATA/auto-merge/sweep.lock/pid"
amp sweep --pr "$(amp_pr 55)"
assert_eq "" "$(amp_merged)" "AM-P3b sweep --pr does nothing while another sweep holds the lock"
assert_file "$(am_pfile "$(amp_pr 55)")"
find "$AM_DATA/auto-merge/sweep.lock" -depth -delete
amp sweep
amp sweep --pr "$(amp_pr 55)"
assert_eq "$(amp_pr 55)|$AM_SYNC_OK|squash" "$(amp_merged)" "AM-P3b the periodic sweep merges once"
pass "AM-P3 sweep --pr and the periodic sweep merge a PR once"

# AM-P4 인자 오류는 usage(exit 2).
rc=0; amp sweep --pr >/dev/null 2>&1 || rc=$?
assert_eq "2" "$rc" "AM-P4 sweep --pr without a value"
rc=0; amp sweep --x >/dev/null 2>&1 || rc=$?
assert_eq "2" "$rc" "AM-P4 sweep with an unknown argument"
pass "AM-P4 sweep rejects bad arguments"

# PM-1~4(#1337): 이슈 원문에 병합 후 표시가 있는 기준(post_merge:true)은 미충족으로 세지 않는다. 모두 병합 후면 사람이 판단한다.
am_pm() { am_icheck "$AM_ISSUE_OK" "{\"status\":\"${2:-done}\",\"criteria\":[$1]}"; }
PM_MET='{"c":"동작한다","met":true,"post_merge":false}'
PM_UNMET='{"c":"문서","met":false,"post_merge":false}'
PM_POST='{"c":"(병합 후) 1주 뒤 확인","met":false,"post_merge":true}'
assert_eq "ok" "$(am_pm "$PM_MET,$PM_POST")" "PM-1 a post-merge criterion does not block the merge"
assert_eq "acceptance_unmet:1" "$(am_pm "$PM_MET,$PM_UNMET,$PM_POST")" "PM-2 only the unmarked criterion counts as unmet"
assert_eq "acceptance_unmet:1" "$(am_pm "$PM_UNMET,$PM_POST")" "PM-2 unmet comes before the all-post-merge check"
rc=0; out="$(am_pm "$PM_POST")" || rc=$?
assert_eq "acceptance_all_post_merge|1" "$out|$rc" "PM-3 a run with only post-merge criteria is not merged"
assert_eq "acceptance_all_post_merge" "$(am_pm '{"c":"(post-merge) x","met":true,"post_merge":true}')" "PM-3 met:true does not rescue a post-merge criterion"
assert_eq "acceptance_run_failed" "$(am_pm "$PM_MET,$PM_POST" failed)" "PM-4 the run status is checked first"
assert_eq "ok" "$(am_pm '{"c":"x","met":true}')" "PM-4 a missing post_merge reads as false (met)"
assert_eq "acceptance_unmet:1" "$(am_pm '{"c":"(병합 후) x","met":false}')" "PM-4 a missing post_merge reads as false (unmet)"
for PM_BAD in '"true"' 1 null; do
  PM_ROW='{"c":"y","met":false,"post_merge":'"$PM_BAD"'}'
  assert_eq "acceptance_missing" "$(am_pm "$PM_MET,$PM_ROW")" "PM-4 a non-boolean post_merge ($PM_BAD) is malformed"
done
pass "issue scope leaves post-merge criteria out of the unmet count (#1337)"

# PM-5(#1337): 독립 리뷰 프롬프트는 병합 전 기준과 병합 후 항목을 나눠 넣는다. 병합 후 항목이 없으면 별도 목록이 없다.
PM_ACC_KEEP="$AM_ACC"
rm -f "$AM_DATA"/auto-merge/pending/*.json
AM_ACC="{\"status\":\"done\",\"criteria\":[$PM_MET,$PM_POST]}"
assert_eq "auto_merge_queued" "$(AM_REVIEW_INPUT="$TEST_TMP/pm-review-input" am_ion https://github.com/acme/am/pull/1337)" "PM-5 a passing PR with a post-merge criterion is queued"
PM_IN="$(<"$TEST_TMP/pm-review-input")"
PM_PRE="${PM_IN#*----- 수용 기준 시작 -----}"; PM_PRE="${PM_PRE%%----- 수용 기준 끝 -----*}"
assert_eq $'\n- 동작한다\n' "$PM_PRE" "PM-5 the criteria list holds only the pre-merge criteria"
PM_LIST="${PM_IN#*----- 병합 후 확인 항목 시작 -----}"; PM_LIST="${PM_LIST%%----- 병합 후 확인 항목 끝 -----*}"
assert_eq $'\n- (병합 후) 1주 뒤 확인\n' "$PM_LIST" "PM-5 the post-merge list holds the marked criterion"
assert_contains "$PM_IN" "diff로 충족되지 않아도 1번 fail 사유가 아니다" "PM-5 the prompt says post-merge items are not a fail reason"
assert_contains "$PM_IN" "2. 테스트를 지우거나" "PM-5 the other fail conditions stay"
rm -f "$AM_DATA"/auto-merge/pending/*.json
AM_ACC="$PM_ACC_KEEP"
AM_REVIEW_INPUT="$TEST_TMP/pm-review-input" am_ion https://github.com/acme/am/pull/1338 >/dev/null
[[ "$(<"$TEST_TMP/pm-review-input")" != *"병합 후"* ]] || fail "PM-5 no post-merge list without post-merge criteria"
rm -f "$AM_DATA"/auto-merge/pending/*.json
pass "the issue review prompt separates post-merge criteria (#1337)"

# NC(#1291) CI가 없는 PR(ci: none)은 기다려도 바뀌지 않는다 — 유예(15분)를 넘기면 no_ci로 바로 넘기고, 진행 중 CI(pending)의 72시간 대기는 그대로다.
# 시간 경과는 대기열 항목의 .at을 과거로 돌려 만든다.
export AM_PR_STATE_DIR="$TEST_TMP/am-nc-state" AM_PR_LOG="$TEST_TMP/am-nc-merged"
mkdir -p "$AM_PR_STATE_DIR"
nc_start() { AM_DATA="$TEST_TMP/am-nc-$1"; : >"$AM_PR_LOG"; }
nc_queue() { # id base head ci 경과초 — 대기열에 넣고 호스트 상태와 경과 시간을 맞춘다
  HM_SYNC_AUTO_MERGE=1 am enqueue --project am-svc --scope sync --repo "$AM_REPO" --base "origin/$2" --head "$3" --pr "$(amr_pr "$1")" --since "$AM_SINCE" >/dev/null
  am_state "$1" "$3" ".ci = \"$4\" | .base = \"$2\""
  amr_edit "$1" ".at = \"$(amr_ago "$5")\""
}
nc_ends() { am_runs '[.[] | select(.event == "auto_merged" or .event == "auto_merge_skipped") | "\(.artifact | split("/") | last)|\(.event)|\(.reason // "")"] | sort | join(" ")'; }
nc_merged() { cut -d'|' -f1 "$AM_PR_LOG" | sed 's|.*/||' | sort | tr '\n' ' '; }

nc_start ac1
nc_queue 801 develop "$AM_SYNC_OK" none 1200
assert_eq "" "$(HM_SYNC_AUTO_MERGE=1 HM_AUTO_MERGE_REQUIRE_CI=1 am sweep)" "AC1 the sweep prints nothing"
assert_eq "801|auto_merge_skipped|no_ci" "$(nc_ends)" "AC1 a PR without CI is handed over as no_ci after the grace period"
assert_eq "0|" "$(am_pending)|$(nc_merged)" "AC1 the entry leaves the queue without a merge call"
pass "AC1 a PR without CI is handed over as no_ci after the grace period"

nc_start ac2
nc_queue 802 develop "$AM_SYNC_OK" none 600
NC_LINES="$(wc -l <"$AM_DATA/harvest-auto/runs.jsonl")"
assert_eq "" "$(HM_SYNC_AUTO_MERGE=1 HM_AUTO_MERGE_REQUIRE_CI=1 am sweep)" "AC2 the sweep prints nothing"
assert_eq "$NC_LINES" "$(wc -l <"$AM_DATA/harvest-auto/runs.jsonl")" "AC2 no event is recorded within the grace period"
assert_eq "1|" "$(am_pending)|$(nc_merged)" "AC2 the entry stays queued without a merge call"
pass "AC2 a PR without CI waits silently within the grace period"

nc_start ac3a
nc_queue 803 develop "$AM_SYNC_OK" none 60
nc_queue 804 develop "$AM_SYNC_OK" none 1200
HM_SYNC_AUTO_MERGE=1 HM_AUTO_MERGE_REQUIRE_CI=0 am sweep
assert_eq "803 804 |0" "$(nc_merged)|$(am_pending)" "AC3a the user setting merges without CI on both sides of the grace period"
nc_start ac3b
nc_queue 805 noci "$AM_NOCI" none 60
nc_queue 806 noci "$AM_NOCI" none 1200
HM_SYNC_AUTO_MERGE=1 am sweep
assert_eq "805 806 |0" "$(nc_merged)|$(am_pending)" "AC3b the base manifest merges without CI on both sides of the grace period"
nc_start ac3c
nc_queue 807 ci-on "$AM_CION" none 1200
HM_SYNC_AUTO_MERGE=1 HM_AUTO_MERGE_REQUIRE_CI=0 am sweep
assert_eq "807|auto_merge_skipped|no_ci" "$(nc_ends)" "AC3c a manifest that requires CI wins over the user setting"
assert_eq "0|" "$(am_pending)|$(nc_merged)" "AC3c the entry leaves the queue without a merge call"
pass "AC3 require_ci decides whether a PR without CI merges or is handed over"

nc_start ac4
nc_queue 808 develop "$AM_SYNC_OK" pending $((71 * 3600))
nc_queue 809 develop "$AM_SYNC_OK" pending $((73 * 3600))
HM_SYNC_AUTO_MERGE=1 am sweep
assert_eq "809|auto_merge_skipped|ci_not_finished" "$(nc_ends)" "AC4 only a running CI older than 72 hours is handed over"
assert_file "$(am_pfile "$(amr_pr 808)")"
assert_eq "1|" "$(am_pending)|$(nc_merged)" "AC4 a running CI within 72 hours stays queued"
pass "AC4 a running CI keeps the 72 hour wait"

# AC5a 안내는 목록(최근 5건)에서 no_ci PR이 밀려나도 한 번 나온다. no_ci가 없으면 나오지 않는다.
nc_start ac5
mkdir -p "$AM_DATA/harvest-auto"
nc_skip() { jq -cn --arg pr "$(amr_pr "$1")" --arg r "$2" '{at:"2026-12-01T00:00:00Z",event:"auto_merge_skipped",project:"am-svc",scope:"sync",artifact:$pr,reason:$r}' >>"$AM_DATA/harvest-auto/runs.jsonl"; }
nc_skip 810 ci_failed
NC_NOTICE="$(am notify | jq -r .systemMessage)"
assert_contains "$NC_NOTICE" "ci_failed" "AC5a other reasons are still reported"
[[ "$NC_NOTICE" != *REQUIRE_CI* ]] || fail "AC5a the CI guidance appears only with no_ci"
nc_skip 811 no_ci; nc_skip 812 no_ci
for NC_N in 813 814 815 816 817; do nc_skip "$NC_N" ci_failed; done
NC_NOTICE="$(am notify | jq -r .systemMessage)"
assert_contains "$NC_NOTICE" "수동으로 병합" "AC5a the notice offers a manual merge"
assert_contains "$NC_NOTICE" "HM_AUTO_MERGE_REQUIRE_CI=0" "AC5a the notice names the user setting"
assert_contains "$NC_NOTICE" "auto_merge.require_ci: false" "AC5a the notice names the manifest setting"
assert_contains "$NC_NOTICE" "한쪽이라도 true면" "AC5a the notice says either side can require CI"
assert_eq "1" "$(grep -c 'HM_AUTO_MERGE_REQUIRE_CI=0' <<<"$NC_NOTICE")" "AC5a the guidance appears once"
assert_eq "" "$(am notify)" "AC5a the notice is shown once"
pass "AC5a the session notice explains how to handle a repo without CI"

finish_tests
