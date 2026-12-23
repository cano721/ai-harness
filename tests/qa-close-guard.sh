#!/usr/bin/env bash
# 회귀 테스트 — QA close guard(#1317, scripts/qa-close-guard.sh): 러너 밖 트래커 완료 전환(gh issue close·issue-source.sh close·
# Jira transitions POST 중 목표 statusCategory done)을 /qa 증거(qa/index.json의 보드) 없이 막고, HM_QA_SKIP_REASON이면 통과·기록한다
# 실행: bash tests/run.sh qa-close-guard
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

QG_HOOK="$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash" and (.hooks[0].command | contains("qa-close-guard"))) | .hooks[0].command' "$ROOT/hooks/hooks.json")"
assert_contains "$QG_HOOK" "scripts/qa-close-guard.sh" "hooks.json registers the QA close guard on Bash"
assert_eq "3" "$(jq -r '.hooks.PreToolUse[] | select(.hooks[0].command | contains("qa-close-guard")) | .hooks[0].timeout' "$ROOT/hooks/hooks.json")" "the guard stays inside a short budget"

QG_BIN="$TEST_TMP/qg-bin"
QG_DATA="$TEST_TMP/qg-data"
QG_REPO="$TEST_TMP/qg-repo"
mkdir -p "$QG_BIN"
make_repo "$QG_REPO" "https://github.com/Acme/Web.git"
# 가짜 curl: Jira GET .../transitions에 QG_CATEGORY 범주의 전환 31을 낸다. 받은 인자를 남겨 자격증명이 argv에 없는지 본다.
cat >"$QG_BIN/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$QG_CURL_LOG"
cat >"$QG_CURL_LOG.config"
[[ "${QG_CATEGORY:-}" != fail ]] || exit 28
printf '{"transitions":[{"id":"31","to":{"statusCategory":{"key":"%s"}}},{"id":"11","to":{"statusCategory":{"key":"new"}}}]}\n' "${QG_CATEGORY:-done}"
EOF
chmod +x "$QG_BIN/curl"
export QG_CURL_LOG="$TEST_TMP/qg-curl.log"
qg() { # command [env...] → QG_RC, QG_ERR. hooks.json의 명령을 /bin/sh로 부른다(사용자 세션처럼 무인 표시 없이)
  local cmd="$1"
  shift
  QG_RC=0
  QG_ERR="$(printf '%s' "$(jq -cn --arg c "$cmd" --arg d "$QG_REPO" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}')" \
    | env -u AI_HARNESS_HEADLESS -u HM_INTERNAL_SESSION -u HM_QA_CLOSE_GUARD CLAUDE_PLUGIN_ROOT="$ROOT" HARNESS_METRICS_DIR="$QG_DATA" \
      PATH="$QG_BIN:$PATH" ATLASSIAN_USER=qa@example.com ATLASSIAN_API_TOKEN=tok-secret "$@" /bin/sh -c "$QG_HOOK" 2>&1 >/dev/null)" || QG_RC=$?
}
qg_board() { # key → 이 키의 /qa 보드를 만든다
  mkdir -p "$TEST_TMP/qg-work"
  printf '{"issues":[]}\n' >"$TEST_TMP/qg-work/issues.json"
  HARNESS_METRICS_DIR="$QG_DATA" python3 "$ROOT/scripts/qa.py" board --dir "$TEST_TMP/qg-work" --issues "$TEST_TMP/qg-work/issues.json" --issue-key "$1" >/dev/null \
    || fail "qa.py board --issue-key $1"
}
# shellcheck disable=SC2016  # 명령 문자열의 $변수는 hook이 읽을 글자 그대로다
JIRA_POST='curl -sS -u "$ATLASSIAN_USER:$ATLASSIAN_API_TOKEN" -X POST -H "Content-Type: application/json" -d '"'"'{"transition":{"id":"31"}}'"'"' https://acme.atlassian.net/rest/api/3/issue/ACME-7/transitions'

# H1: 증거 없는 gh issue close는 2, stderr 첫 줄은 [QA guard], /qa와 HM_QA_SKIP_REASON을 안내한다. 막을 때는 데이터 폴더에 아무것도 쓰지 않는다.
qg 'gh issue close 5 --repo acme/web'
assert_eq "2" "$QG_RC" "gh issue close without /qa evidence is blocked ($QG_ERR)"
case "$(head -n 1 <<<"$QG_ERR")" in "[QA guard] "*) ;; *) fail "the first stderr line starts with [QA guard] ($QG_ERR)" ;; esac
assert_contains "$QG_ERR" "acme/web#5" "the message names the issue key"
assert_contains "$QG_ERR" "/qa" "the message points to /qa"
assert_contains "$QG_ERR" 'HM_QA_SKIP_REASON="<사유>"' "the message names the skip reason"
[[ ! -e "$QG_DATA" ]] || fail "blocking writes nothing to the data folder ($(ls -A "$QG_DATA"))"
# --repo가 없으면 cwd의 origin에서 저장소를 읽는다. URL 인자도 같은 키다.
qg 'gh issue close 5'
assert_contains "$QG_ERR" "acme/web#5" "the repository comes from origin when --repo is missing"
qg 'gh issue close https://github.com/Acme/Web/issues/5 --comment done'
assert_eq "2" "$QG_RC" "an issue URL is a close too"
qg 'bash scripts/issue-source.sh close acme-3'
assert_eq "2" "$QG_RC" "issue-source.sh close is a close too"
assert_contains "$QG_ERR" "ACME-3" "the issue-source ref becomes the upper-case key"
pass "H1: a close without /qa evidence is blocked with the [QA guard] message"

# H2: 그 키의 보드가 인덱스에 있으면 통과한다. 보드 파일이 사라지면 다시 막는다.
qg_board https://github.com/acme/web/issues/5
qg 'gh issue close 5 --repo acme/web'
assert_eq "0" "$QG_RC" "a close with a linked /qa board passes ($QG_ERR)"
rm -f "$TEST_TMP/qg-work/out/index.html"
qg 'gh issue close 5 --repo acme/web'
assert_eq "2" "$QG_RC" "an index entry whose board is gone is not evidence"
pass "H2: a linked /qa board lets the close through"

# H3: HM_QA_SKIP_REASON이 있으면 통과하고 qa/skips.jsonl에 키·사유·명령 종류를 남긴다. 빈 사유는 사유가 아니다.
qg 'HM_QA_SKIP_REASON="docs only" gh issue close 5 --repo acme/web'
assert_eq "0" "$QG_RC" "a close with a skip reason passes ($QG_ERR)"
assert_eq "acme/web#5|docs only|gh issue close" "$(jq -r '"\(.key)|\(.reason)|\(.command_kind)"' "$QG_DATA/qa/skips.jsonl")" "the skip is recorded"
qg 'HM_QA_SKIP_REASON=" " gh issue close 6 --repo acme/web'
assert_eq "2" "$QG_RC" "a blank skip reason does not pass"
assert_eq "1" "$(wc -l <"$QG_DATA/qa/skips.jsonl" | tr -d ' ')" "a blocked close records no skip"
pass "H3: HM_QA_SKIP_REASON passes the close and records it"

# H4·H5: Jira transitions POST는 목표 범주가 done일 때만 대상이다. GET은 --max-time 2이고 자격증명은 argv에 싣지 않는다. 조회 실패는 통과한다.
: >"$QG_CURL_LOG"
qg "$JIRA_POST" QG_CATEGORY=done
assert_eq "2" "$QG_RC" "a done transition without /qa evidence is blocked ($QG_ERR)"
assert_contains "$QG_ERR" "ACME-7" "the message names the Jira key"
assert_contains "$(<"$QG_CURL_LOG")" "--max-time 2" "the transition lookup has a short timeout"
assert_contains "$(<"$QG_CURL_LOG")" "https://acme.atlassian.net/rest/api/3/issue/ACME-7/transitions" "the lookup reads the transitions of that issue"
case "$(<"$QG_CURL_LOG")" in *tok-secret*) fail "the token is not on the curl command line" ;; esac
assert_contains "$(<"$QG_CURL_LOG.config")" "qa@example.com:tok-secret" "the credentials go through the curl config on stdin"
qg "$JIRA_POST" QG_CATEGORY=indeterminate
assert_eq "0" "$QG_RC" "an in-progress transition is not gated ($QG_ERR)"
qg "$JIRA_POST" QG_CATEGORY=fail
assert_eq "0" "$QG_RC" "a failed lookup passes (fail-open)"
qg_board ACME-7
qg "$JIRA_POST" QG_CATEGORY=done
assert_eq "0" "$QG_RC" "a done transition with a linked /qa board passes ($QG_ERR)"
pass "H4·H5: Jira transitions are gated only when the target category is done"

# H6: 완료가 아닌 명령·따옴표 안 문자열·heredoc·끄기 스위치·무인 세션은 영향이 없다.
for c in 'gh issue view 7 --repo acme/web' 'gh issue comment 7 --repo acme/web -b close' 'echo "gh issue close 7 --repo acme/web"' \
  "git commit -m 'gh issue close 7'" $'cat <<X\ngh issue close 7 --repo acme/web\nX' 'gh issue reopen 7 --repo acme/web'; do
  qg "$c"
  assert_eq "0" "$QG_RC" "not a close: $c ($QG_ERR)"
done
qg 'gh issue close 7 --repo acme/web' HM_QA_CLOSE_GUARD=0
assert_eq "0" "$QG_RC" "HM_QA_CLOSE_GUARD=0 turns the guard off"
qg 'gh issue close 7 --repo acme/web' AI_HARNESS_HEADLESS=1
assert_eq "0" "$QG_RC" "a headless session is not gated"
qg 'gh issue close 7 --repo acme/web' HM_INTERNAL_SESSION=1
assert_eq "0" "$QG_RC" "an internal session is not gated"
pass "H6: non-close commands, quoted strings, the off switch and unattended sessions pass"

finish_tests
