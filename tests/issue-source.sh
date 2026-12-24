#!/usr/bin/env bash
# 이슈 소스 어댑터(scripts/issue-source.sh): 출처 판별·설정 해석·GitHub(가짜 gh)·Jira(HM_ISSUE_HTTP 스텁)·command 어댑터의
# 공통 형식(fetch·candidates·comments), set_state 상태 어휘·라벨 교체·완료 이슈 보호, comment·link_pr, create(#1070).
# 실제 GitHub·Jira는 부르지 않는다. 자격증명은 env -u로 지우고 가짜 settings.json에서만 읽는다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

IS_FIX="$ROOT/tests/fixtures/issue-source"
IS_DATA="$TEST_TMP/is-data"
IS_STUB="$TEST_TMP/is-stub"
IS_REPO="$TEST_TMP/is-repo"
IS_SETTINGS="$TEST_TMP/is-settings.json"
mkdir -p "$IS_DATA" "$IS_STUB/bin"
make_repo "$IS_REPO" git@github.com:acme/svc.git
mkdir -p "$IS_REPO/.ai-harness"
printf '{"project_id":"is-svc"}\n' >"$IS_REPO/.ai-harness/harness.json"
printf '{}\n' >"$IS_SETTINGS"
export IS_STUB IS_FIX

cat >"$IS_STUB/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$IS_STUB/gh.log"
case "$1 $2" in
  "issue view")
    if [[ "$*" == *"--json comments"* ]]; then cat "$IS_FIX/gh-comments.json"; else cat "${IS_GH_VIEW:-$IS_FIX/gh-issue-42.json}"; fi ;;
  "issue list") cat "${IS_GH_LIST:-$IS_FIX/gh-list.json}" ;;
  "issue edit")
    # 실제 gh처럼 저장소에 없는 라벨은 붙이지 못한다
    prev=""
    for a in "$@"; do
      if [[ "$prev" == --add-label ]] && ! grep -qxF -- "$a" "$IS_STUB/gh-labels" 2>/dev/null; then
        echo "'$a' not found" >&2; exit 1
      fi
      prev="$a"
    done ;;
  "issue close") : ;;
  "issue create") echo "https://github.com/acme/svc/issues/77" ;;
  "label list") jq -Rn '[inputs | select(length > 0) | {name: .}]' <"$IS_STUB/gh-labels" 2>/dev/null || echo '[]' ;;
  "label create") printf '%s\n' "$3" >>"$IS_STUB/gh-labels" ;;
  "issue comment") echo "https://github.com/acme/svc/issues/42#issuecomment-1" ;;
  "api graphql") [[ -z "${IS_GQL_FAIL:-}" ]] || { echo "graphql: could not connect" >&2; exit 1; }; cat "$IS_STUB/gql-reply.json" ;;
  *) echo "unexpected gh $*" >&2; exit 9 ;;
esac
EOF
cat >"$IS_STUB/http" <<'EOF'
#!/usr/bin/env bash
# $1=METHOD $2=URL [$3=body]
printf '%s %s\n' "$1" "$2" >>"$IS_STUB/http.log"
printf '%s\n' "$*" >>"$IS_STUB/http-args.log"
case "$1 $2" in
  "GET "*/rest/api/3/issue/ABC-123/transitions) cat "$IS_FIX/jira-transitions.json" ;;
  "POST "*/rest/api/3/issue/ABC-123/transitions) : ;;
  "GET "*/rest/api/3/issue/ABC-123/comment*) cat "$IS_FIX/jira-comments.json" ;;
  "POST "*/rest/api/3/issue/ABC-123/comment) echo '{"id":"9"}' ;;
  "POST "*/rest/api/3/issue/ABC-123/remotelink) echo '{"id":1}' ;;
  "PUT "*/rest/api/3/issue/ABC-123) : ;;
  "PUT "*/rest/api/2/issue/ABC-123 | "PUT "*/rest/api/3/issue/ABC-123/properties/ai-harness.story-sync) : ;;
  "POST "*/rest/api/3/issue/ABC-123/attachments) jq -cn --arg f "${3##*/}" '[{id: "5", filename: $f}]' ;;
  "GET "*/rest/api/2/issue/ABC-123*) cat "$IS_JIRA_ISSUE" ;;
  "GET "*/rest/api/3/issue/ABC-123*) # 실제 Jira처럼 expand=names를 요청해야 names(키 → 표시 이름)를 준다
    if [[ "$2" == *expand=names* ]]; then cat "${IS_JIRA_ISSUE:-$IS_FIX/jira-issue.json}"
    else jq -c 'del(.names)' "${IS_JIRA_ISSUE:-$IS_FIX/jira-issue.json}"; fi ;;
  "GET "*/rest/api/3/field)
    [[ -z "${IS_JIRA_FIELDS_FAIL:-}" ]] || { echo "jira: field list failed" >&2; exit 1; }
    if [[ -n "${IS_JIRA_FIELDS:-}" ]]; then cat "$IS_JIRA_FIELDS"; else echo '[]'; fi ;;
  "POST "*/rest/api/3/search/jql) # 실제 Jira처럼 요청 fields에 없는 customfield는 응답에 담지 않는다
    page="${IS_JIRA_SEARCH:-}"
    if [[ -z "$page" ]]; then
      if [[ "${3:-}" == *tok2* ]]; then page="$IS_FIX/jira-search-2.json"; else page="$IS_FIX/jira-search-1.json"; fi
    fi
    jq -c --argjson f "$(jq -c '.fields // []' <<<"$3")" '.issues |= map(.fields |= with_entries(
      select((.key | startswith("customfield_") | not) or (.key as $k | $f | index($k) != null))))' "$page" ;;
  *) echo "unexpected $1 $2" >&2; exit 9 ;;
esac
EOF
chmod +x "$IS_STUB/bin/gh" "$IS_STUB/http"

is_run() { # 저장소 안에서 scripts/issue-source.sh 실행. IS_CWD로 다른 저장소
  (cd "${IS_CWD:-$IS_REPO}" && env -u JIRA_BASE_URL -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN -u GH_HOST -u HM_ISSUE_RE \
    HARNESS_METRICS_DIR="$IS_DATA" HARNESS_CLAUDE_SETTINGS="$IS_SETTINGS" HM_ISSUE_HTTP="$IS_STUB/http" \
    PATH="$IS_STUB/bin:$PATH" "$ROOT/scripts/issue-source.sh" "$@")
}
is_reset_logs() { rm -f "$IS_STUB/gh.log" "$IS_STUB/http.log" "$IS_STUB/http-args.log"; touch "$IS_STUB/gh.log" "$IS_STUB/http.log" "$IS_STUB/http-args.log"; }
is_local() { mkdir -p "$IS_DATA/issues"; printf '%s\n' "$1" >"$IS_DATA/issues/is-svc.json"; }
is_local_rm() { rm -f "$IS_DATA/issues/is-svc.json"; }
is_manifest() { printf '%s\n' "$1" >"$IS_REPO/.ai-harness/harness.json"; }
is_jira_creds() {
  jq -n '{env:{JIRA_BASE_URL:"https://acme.atlassian.net",ATLASSIAN_USER:"bot@example.com",ATLASSIAN_API_TOKEN:"tok-SECRET-123"}}' >"$IS_SETTINGS"
}
is_reset_logs

# 1. 번호·키 판별
out="$(is_run detect 42)"
assert_eq '{"source":"github","id":"42"}' "$out" "detect 42"
out="$(is_run detect '#42')"
assert_eq '{"source":"github","id":"42"}' "$out" "detect #42"
out="$(is_run detect ABC-123)"
assert_eq '{"source":"jira","id":"ABC-123"}' "$out" "detect ABC-123"
pass "issue-source detect: number and key"

# 2. URL 판별 — 호스트와 경로로 고르고 모르는 것은 exit 2
out="$(is_run detect https://github.com/acme/svc/issues/7)"
assert_eq github "$(jq -r .source <<<"$out")" "github url source"
assert_eq 7 "$(jq -r .id <<<"$out")" "github url id"
out="$(is_run detect https://acme.atlassian.net/browse/ABC-9)"
assert_eq '{"source":"jira","id":"ABC-9"}' "$out" "jira url"
rc=0; is_run detect https://example.com/acme/svc/issues/7 >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "unknown host url"
rc=0; is_run detect foo >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "unknown ref"
pass "issue-source detect: urls"

# 3. 설정이 없으면 origin의 GitHub 저장소가 기본값, GitHub가 아니면 exit 5
out="$(is_run config)"
assert_eq github "$(jq -r .source <<<"$out")" "default source"
assert_eq acme/svc "$(jq -r .repo <<<"$out")" "default repo"
assert_eq default "$(jq -r .from <<<"$out")" "default origin"
make_repo "$TEST_TMP/is-gitlab" git@gitlab.example.com:acme/svc.git
rc=0; IS_CWD="$TEST_TMP/is-gitlab" is_run config >/dev/null 2>&1 || rc=$?
assert_eq 5 "$rc" "non-github origin has no config"
pass "issue-source config: origin github default"

# 4. Jira는 설정 없이 쓰지 않는다 — HTTP 호출 없음
is_jira_creds
is_reset_logs
rc=0; err="$(is_run fetch ABC-123 2>&1 >/dev/null)" || rc=$?
assert_eq 5 "$rc" "jira without config"
assert_contains "$err" "Jira 설정 없음" "jira without config message"
assert_eq "" "$(cat "$IS_STUB/http.log")" "no http call without jira config"
pass "issue-source jira requires explicit config"

# 5. 로컬 파일이 manifest보다 앞서고, 깨진 로컬 파일은 manifest로 넘어가지 않는다
is_manifest '{"project_id":"is-svc","issue_source":{"source":"github","repo":"acme/from-manifest"}}'
out="$(is_run config)"
assert_eq acme/from-manifest "$(jq -r .repo <<<"$out")" "manifest config"
assert_eq manifest "$(jq -r .from <<<"$out")" "manifest origin"
is_local '{"source":"github","repo":"acme/from-local"}'
out="$(is_run config)"
assert_eq acme/from-local "$(jq -r .repo <<<"$out")" "local config wins"
assert_eq local "$(jq -r .from <<<"$out")" "local origin"
is_local '{"repo":"acme/no-source"}'
rc=0; is_run config >/dev/null 2>&1 || rc=$?
assert_eq 4 "$rc" "local without source"
is_local 'not json'
rc=0; is_run config >/dev/null 2>&1 || rc=$?
assert_eq 4 "$rc" "broken local file"
is_local_rm
is_manifest '{"project_id":"is-svc"}'
pass "issue-source config priority"

# 6. GitHub fetch — 공통 형식 아홉 키, bug 라벨 → bug-fix, 수용 기준 절의 체크박스 항목
is_reset_logs
out="$(is_run fetch 42)"
assert_eq '["acceptance","author","author_id","body","created","depends_on","id","labels","source","title","type","updated","url"]' "$(jq -c 'keys' <<<"$out")" "gh fetch keys"
assert_eq '42|github|bug-fix|alice|Login fails' "$(jq -r '[.id,.source,.type,.author,.title]|join("|")' <<<"$out")" "gh fetch fields"
assert_eq alice "$(jq -r .author_id <<<"$out")" "gh author_id is the login"
assert_eq '["로그인 성공 시 홈으로 이동","실패 시 오류 표시"]' "$(jq -c .acceptance <<<"$out")" "gh acceptance"
assert_eq '["bug","harness:queued"]' "$(jq -c .labels <<<"$out")" "gh labels"
assert_contains "$(cat "$IS_STUB/gh.log")" "issue view 42" "gh view called"
assert_contains "$(cat "$IS_STUB/gh.log")" "--repo acme/svc" "gh repo from origin"
jq '.labels=[{name:"enhancement"}] | .body="본문만"' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-feature.json"
out="$(IS_GH_VIEW="$TEST_TMP/gh-feature.json" is_run fetch 42)"
assert_eq feature "$(jq -r .type <<<"$out")" "gh feature type"
assert_eq '[]' "$(jq -c .acceptance <<<"$out")" "gh no acceptance"
pass "issue-source github fetch"

# 6b. 수용 기준 절의 번호 목록(`1.`·`2)`)도 항목으로 읽는다 — 하이픈·별표 목록과 섞여도, 다음 절은 제외 (#844)
jq --arg b $'## 수용 기준\n\n1. A\n2) B\n' '.body=$b' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-numbered.json"
out="$(IS_GH_VIEW="$TEST_TMP/gh-numbered.json" is_run fetch 42)"
assert_eq '["A","B"]' "$(jq -c .acceptance <<<"$out")" "gh numbered acceptance"
jq --arg b $'## 수용 기준\n\n- dash\n1. one\n* star\n2) two\n- [ ] box\n3. [x] numbox\n\n## 다음\n\n- after\n' '.body=$b' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-mixed.json"
out="$(IS_GH_VIEW="$TEST_TMP/gh-mixed.json" is_run fetch 42)"
assert_eq '["dash","one","star","two","box","numbox"]' "$(jq -c .acceptance <<<"$out")" "gh mixed list acceptance"
assert_eq 'false' "$(jq -c '.acceptance | index("after") != null' <<<"$out")" "gh acceptance excludes next section"
jq --arg b $'## 수용 기준\n\n- A\n- [ ] B\n' '.body=$b' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-bullets.json"
out="$(IS_GH_VIEW="$TEST_TMP/gh-bullets.json" is_run fetch 42)"
assert_eq '["A","B"]' "$(jq -c .acceptance <<<"$out")" "gh bullet acceptance baseline"
pass "issue-source numbered acceptance list"

# 7. GitHub candidates — since 이전 제외, 생성 오름차순, 허용 라벨·작성자 필터
out="$(is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq '["12","11"]' "$(jq -c 'map(.id)' <<<"$out")" "gh candidates since and order"
assert_eq 'true' "$(jq -c 'all(.[]; keys == ["acceptance","author","author_id","body","created","depends_on","id","labels","source","title","type","updated","url"])' <<<"$out")" "gh candidates common shape"
assert_contains "$(cat "$IS_STUB/gh.log")" "created:>=2026-11-01T00:00:00Z" "gh search since"
is_local '{"source":"github","repo":"acme/svc","labels":["auto"]}'
out="$(is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq '["11"]' "$(jq -c 'map(.id)' <<<"$out")" "gh candidates label filter"
is_local '{"source":"github","repo":"acme/svc","authors":["bob"]}'
out="$(is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq '["12"]' "$(jq -c 'map(.id)' <<<"$out")" "gh candidates author filter"
rc=0; is_run candidates >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "candidates without since"
is_local_rm
pass "issue-source github candidates"

# 8. Jira fetch — ADF 평문, taskItem·수용 기준 절·체크리스트 필드, 자격증명은 settings .env에서, 토큰은 인자에 없음
JIRA_CFG='{"source":"jira","jql":"project = ABC","acceptance_field":"customfield_10100"}'
is_local "$JIRA_CFG"
is_reset_logs
out="$(is_run fetch ABC-123)"
assert_eq '["acceptance","author","author_id","body","created","depends_on","id","labels","source","title","type","updated","url"]' "$(jq -c 'keys' <<<"$out")" "jira fetch keys"
assert_eq 'ABC-123|jira|bug-fix|Alice|로그인 실패' "$(jq -r '[.id,.source,.type,.author,.title]|join("|")' <<<"$out")" "jira fetch fields"
assert_eq acc-1 "$(jq -r .author_id <<<"$out")" "jira author_id is the accountId, not the editable display name"
assert_eq 'https://acme.atlassian.net/browse/ABC-123' "$(jq -r .url <<<"$out")" "jira url"
assert_contains "$(jq -r .body <<<"$out")" "로그인이 실패한다" "jira adf body"
assert_eq '["토큰 갱신","오류 메시지","세션 유지","필드 기준 A","필드 기준 B"]' "$(jq -c .acceptance <<<"$out")" "jira acceptance"
assert_contains "$(cat "$IS_STUB/http.log")" "GET https://acme.atlassian.net/rest/api/3/issue/ABC-123" "jira issue url"
[[ "$(cat "$IS_STUB/http-args.log")" != *tok-SECRET-123* ]] || fail "jira token leaked into http args"
printf '{}\n' >"$IS_SETTINGS"
rc=0; is_run fetch ABC-123 >/dev/null 2>&1 || rc=$?
assert_eq 4 "$rc" "jira without credentials"
is_jira_creds
pass "issue-source jira fetch"

# 9. Jira candidates — 설정 jql + created >=, nextPageToken으로 두 페이지, jql 없으면 exit 4
is_reset_logs
out="$(is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq '["ABC-1","ABC-2"]' "$(jq -c 'map(.id)' <<<"$out")" "jira candidates pages"
assert_eq 'feature|bug-fix|acc-2' "$(jq -r '[.[0].type,.[1].type,.[1].author]|join("|")' <<<"$out")" "jira candidates normalized"
assert_eq acc-2 "$(jq -r '.[1].author_id' <<<"$out")" "jira candidates author_id"
args="$(cat "$IS_STUB/http-args.log")"
assert_contains "$args" "(project = ABC) AND created >=" "jira jql"
assert_contains "$args" "ORDER BY created ASC" "jira jql order"
assert_contains "$args" "tok2" "jira next page token"
is_local '{"source":"jira"}'
rc=0; is_run candidates --since 2026-11-01T00:00:00Z >/dev/null 2>&1 || rc=$?
assert_eq 4 "$rc" "jira candidates without jql"
is_local "$JIRA_CFG"
pass "issue-source jira candidates"

# 10. command 어댑터 — 저장소 안 상대 경로 스크립트의 출력을 공통 형식으로, 절대·상위 경로 거부, JSON 아님 exit 3
mkdir -p "$IS_REPO/scripts"
cp "$IS_FIX/fake-tracker.sh" "$IS_REPO/scripts/fake-tracker.sh"
is_local '{"source":"command","command":"scripts/fake-tracker.sh","hosts":["tracker.example.com"]}'
out="$(is_run fetch 7)"
assert_eq '["acceptance","author","author_id","body","created","depends_on","id","labels","source","title","type","updated","url"]' "$(jq -c 'keys' <<<"$out")" "command fetch keys"
assert_eq '7|command|bug-fix|carol|T 7' "$(jq -r '[.id,.source,.type,.author,.title]|join("|")' <<<"$out")" "command fetch fields"
assert_eq u-7 "$(jq -r .author_id <<<"$out")" "command author_id passes through"
out="$(is_run comments 7)"
assert_eq 'dave|u-9' "$(jq -r '.[0] | [.author, .author_id] | join("|")' <<<"$out")" "command comments carry author_id"
out="$(is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq '["1","2"]' "$(jq -c 'map(.id)' <<<"$out")" "command candidates"
assert_eq '["a"]' "$(jq -c '.[1].acceptance' <<<"$out")" "command candidates acceptance"
assert_eq 'true' "$(jq -c 'all(.[]; keys == ["acceptance","author","author_id","body","created","depends_on","id","labels","source","title","type","updated","url"] and .source == "command")' <<<"$out")" "command candidates shape"
out="$(is_run detect https://tracker.example.com/t/2)"
assert_eq command "$(jq -r .source <<<"$out")" "command host detect"
rc=0; FAKE_TRACKER_MODE=bad is_run fetch 7 >/dev/null 2>&1 || rc=$?
assert_eq 3 "$rc" "command non-json output"
is_local '{"source":"command","command":"/bin/x"}'
rc=0; is_run fetch 7 >/dev/null 2>&1 || rc=$?
assert_eq 4 "$rc" "command absolute path"
is_local '{"source":"command","command":"../x"}'
rc=0; is_run fetch 7 >/dev/null 2>&1 || rc=$?
assert_eq 4 "$rc" "command parent path"
is_local_rm
pass "issue-source command adapter"

# 11. GitHub set_state — 상태 라벨 하나만, 이미 그 상태·닫힌 이슈는 쓰지 않음, done은 닫지 않음, 접두어 설정, 어휘 밖 exit 2
is_reset_logs
out="$(is_run set_state 42 working)"
assert_eq 1 "$(grep -c '^issue edit' "$IS_STUB/gh.log")" "gh edit once"
assert_contains "$(cat "$IS_STUB/gh.log")" "--add-label harness:working --remove-label harness:queued" "gh label swap"
assert_eq true "$(jq -r .changed <<<"$out")" "gh changed"
jq '.labels=[{name:"bug"},{name:"harness:working"}]' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-working.json"
is_reset_logs
out="$(IS_GH_VIEW="$TEST_TMP/gh-working.json" is_run set_state 42 working)"
assert_eq 0 "$(grep -c '^issue edit' "$IS_STUB/gh.log" || true)" "gh already no edit"
assert_eq 'false|already' "$(jq -r '[.changed,.reason]|join("|")' <<<"$out")" "gh already"
jq '.state="CLOSED"' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-closed.json"
is_reset_logs
out="$(IS_GH_VIEW="$TEST_TMP/gh-closed.json" is_run set_state 42 needs-info)"
assert_eq 0 "$(grep -c '^issue edit' "$IS_STUB/gh.log" || true)" "gh closed no edit"
assert_eq 'false|done' "$(jq -r '[.changed,.reason]|join("|")' <<<"$out")" "gh closed"
jq '.state="CLOSED" | .labels=[{name:"bug"},{name:"harness:needs-review"}]' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-closed-review.json"
is_reset_logs
out="$(IS_GH_VIEW="$TEST_TMP/gh-closed-review.json" is_run set_state 42 'done')"
assert_contains "$(cat "$IS_STUB/gh.log")" "--add-label harness:done --remove-label harness:needs-review" "gh closed done relabels"
assert_eq true "$(jq -r .changed <<<"$out")" "gh closed done changed"
is_reset_logs
is_run set_state 42 'done' >/dev/null
assert_contains "$(cat "$IS_STUB/gh.log")" "--add-label harness:done" "gh done label"
assert_eq 0 "$(grep -c '^issue close' "$IS_STUB/gh.log" || true)" "gh done does not close"
is_local '{"source":"github","repo":"acme/svc","state_label_prefix":"bot/"}'
is_reset_logs
is_run set_state 42 needs-info >/dev/null
assert_contains "$(cat "$IS_STUB/gh.log")" "--add-label bot/needs-info" "gh custom prefix"
is_local_rm
for bad in in_progress blocked pr_open needs_human; do
  is_reset_logs
  rc=0; is_run set_state 42 "$bad" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc" "gh unknown state $bad"
  assert_eq "" "$(cat "$IS_STUB/gh.log")" "gh unknown state $bad makes no call"
done
pass "issue-source github set_state"

# 11g. GitHub set_state — 저장소에 상태 라벨이 없으면 edit 전에 만들고, 있으면 만들지 않는다
rm -f "$IS_STUB/gh-labels"
is_reset_logs
out="$(is_run set_state 42 working)"
assert_eq true "$(jq -r .changed <<<"$out")" "gh missing label changed"
assert_eq 1 "$(grep -c '^label create harness:working ' "$IS_STUB/gh.log" || true)" "gh missing label created"
assert_contains "$(cat "$IS_STUB/gh.log")" "--repo acme/svc" "gh label create repo"
assert_eq "label create" "$(grep -E '^(label create|issue edit)' "$IS_STUB/gh.log" | head -1 | cut -d' ' -f1-2)" "gh label created before edit"
is_reset_logs
is_run set_state 42 working >/dev/null
assert_eq 0 "$(grep -c '^label create' "$IS_STUB/gh.log" || true)" "gh existing label not recreated"
assert_eq 1 "$(grep -c '^issue edit' "$IS_STUB/gh.log")" "gh existing label edit"
pass "issue-source github set_state creates missing label"

# 12. Jira set_state — statusCategory 기준 전환(비표준 이름), harness- 라벨 하나만, 완료 이슈 보호, 어휘 밖 exit 2
is_local "$JIRA_CFG"
jira_issue() { # $1=category $2=labels json → IS_JIRA_ISSUE 파일
  jq --arg c "$1" --argjson l "$2" '.fields.status.statusCategory.key=$c | .fields.labels=$l' "$IS_FIX/jira-issue.json" >"$TEST_TMP/jira-state.json"
}
export IS_JIRA_ISSUE="$TEST_TMP/jira-state.json"
jira_issue new '["backend","harness-queued"]'
is_reset_logs
out="$(is_run set_state ABC-123 working)"
assert_contains "$(cat "$IS_STUB/http-args.log")" '/rest/api/3/issue/ABC-123/transitions {"transition":{"id":"21"}}' "jira indeterminate transition"
assert_eq 1 "$(grep -c '^PUT ' "$IS_STUB/http.log")" "jira label put"
put="$(grep '^PUT ' "$IS_STUB/http-args.log")"
assert_contains "$put" '{"add":"harness-working"}' "jira working label"
assert_contains "$put" '{"remove":"harness-queued"}' "jira queued removed"
assert_eq true "$(jq -r .changed <<<"$out")" "jira working changed"
jira_issue indeterminate '["backend","harness-working"]'
is_reset_logs
out="$(is_run set_state ABC-123 working)"
assert_eq 0 "$(grep -c -E '^(POST|PUT) ' "$IS_STUB/http.log" || true)" "jira already no write"
assert_eq 'false|already' "$(jq -r '[.changed,.reason]|join("|")' <<<"$out")" "jira already"
jira_issue 'done' '["harness-working"]'
is_reset_logs
out="$(is_run set_state ABC-123 failed)"
assert_eq 0 "$(grep -c -E '^(POST|PUT) ' "$IS_STUB/http.log" || true)" "jira done no write"
assert_eq 'false|done' "$(jq -r '[.changed,.reason]|join("|")' <<<"$out")" "jira done category"
jira_issue 'done' '["backend","harness-needs-review"]'
is_reset_logs
out="$(is_run set_state ABC-123 'done')"
assert_eq 0 "$(grep -c '^POST ' "$IS_STUB/http.log" || true)" "jira done category no transition"
put="$(grep '^PUT ' "$IS_STUB/http-args.log")"
assert_contains "$put" '{"add":"harness-done"}' "jira done category relabels"
assert_contains "$put" '{"remove":"harness-needs-review"}' "jira done category removes needs-review"
jira_issue indeterminate '["backend","harness-working"]'
is_reset_logs
is_run set_state ABC-123 pr-open >/dev/null
assert_eq 0 "$(grep -c '^POST ' "$IS_STUB/http.log" || true)" "jira pr-open no transition"
assert_eq 1 "$(grep -c '^PUT ' "$IS_STUB/http.log")" "jira pr-open one put"
put="$(grep '^PUT ' "$IS_STUB/http-args.log")"
assert_contains "$put" '{"add":"harness-pr-open"}' "jira pr-open label"
assert_contains "$put" '{"remove":"harness-working"}' "jira pr-open removes working"
[[ "$put" != *backend* ]] || fail "jira non-state label touched"
is_reset_logs
is_run set_state ABC-123 'done' >/dev/null
assert_eq 0 "$(grep -c '^POST ' "$IS_STUB/http.log" || true)" "jira done no transition"
assert_contains "$(grep '^PUT ' "$IS_STUB/http-args.log")" '{"add":"harness-done"}' "jira done label"
is_reset_logs
is_run set_state ABC-123 queued >/dev/null
assert_eq 0 "$(grep -c '^POST ' "$IS_STUB/http.log" || true)" "jira queued no transition"
assert_contains "$(grep '^PUT ' "$IS_STUB/http-args.log")" '{"add":"harness-queued"}' "jira queued label"
is_reset_logs
rc=0; is_run set_state ABC-123 in_progress >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "jira unknown state"
assert_eq "" "$(cat "$IS_STUB/http.log")" "jira unknown state no call"
unset IS_JIRA_ISSUE
pass "issue-source jira set_state"

# 13. comment — GitHub body-file, Jira ADF doc
printf '첫 줄\n둘째 줄\n' >"$TEST_TMP/comment.md"
is_local_rm
is_reset_logs
is_run comment 42 "$TEST_TMP/comment.md" >/dev/null
assert_contains "$(cat "$IS_STUB/gh.log")" "issue comment 42 --body-file $TEST_TMP/comment.md" "gh comment"
is_local "$JIRA_CFG"
is_reset_logs
is_run comment ABC-123 "$TEST_TMP/comment.md" >/dev/null
body="$(grep '^POST .*/comment ' "$IS_STUB/http-args.log" | sed 's/^POST [^ ]* //')"
assert_eq doc "$(jq -r .body.type <<<"$body")" "jira comment adf"
assert_eq '첫 줄|둘째 줄' "$(jq -r '[.body.content[].content[]?.text]|join("|")' <<<"$body")" "jira comment text"
pass "issue-source comment"

# 14. comments --since — since 이전 제외, {id,author,author_id,body,created}. author_id는 허용 작성자 판정용(GitHub login·Jira accountId, #716)
out="$(is_run comments ABC-123 --since 2026-11-01T00:00:00Z)"
assert_eq '[{"id":"2","author":"Bob","author_id":"acc-bob-2","body":"new","created":"2026-11-02T09:00:00.000+0900"}]' "$out" "jira comments since"
is_local_rm
out="$(is_run comments 42 --since 2026-11-01T00:00:00Z)"
assert_eq '[{"id":"IC_2","author":"bob","author_id":"bob","body":"new","created":"2026-11-02T00:00:00Z"}]' "$out" "gh comments since"
out="$(is_run comments 42)"
assert_eq 2 "$(jq length <<<"$out")" "gh comments all"
pass "issue-source comments"

# 15. link_pr — GitHub는 Closes 줄만(쓰기 없음), Jira는 remotelink POST + 키
is_reset_logs
out="$(is_run link_pr 42 https://github.com/acme/svc/pull/5)"
assert_contains "$out" "Closes #42" "gh closes line"
assert_eq "" "$(cat "$IS_STUB/gh.log")" "gh link_pr makes no call"
is_local "$JIRA_CFG"
is_reset_logs
out="$(is_run link_pr ABC-123 https://github.com/acme/svc/pull/5)"
assert_contains "$(grep '^POST .*/rest/api/3/issue/ABC-123/remotelink ' "$IS_STUB/http-args.log")" "https://github.com/acme/svc/pull/5" "jira remotelink"
assert_eq ABC-123 "$(jq -r .key <<<"$out")" "jira link key"
is_local_rm
pass "issue-source link_pr"

# 15b. candidates --by updated(#715) — GitHub 검색어 updated:>= + sort:updated-asc, 기본은 created·sort:created-asc,
# 출력 created·updated는 UTC Z, Jira는 ORDER BY updated ASC, set_state queued는 <prefix>retry도 뗀다
is_reset_logs
out="$(is_run candidates --since 2026-11-01T00:00:00Z)"
assert_contains "$(cat "$IS_STUB/gh.log")" "created:>=2026-11-01T00:00:00Z sort:created-asc" "gh default created ascending"
is_reset_logs
out="$(is_run candidates --since 2026-11-01T00:00:00Z --by updated)"
assert_contains "$(cat "$IS_STUB/gh.log")" "updated:>=2026-11-01T00:00:00Z sort:updated-asc" "gh by updated ascending"
assert_eq '["11","12"]' "$(jq -c 'map(.id)' <<<"$out")" "gh by updated order"
assert_eq '2026-11-02T00:00:00Z|2026-11-03T01:00:00Z' "$(jq -r '.[0] | [.created,.updated] | join("|")' <<<"$out")" "gh created updated zulu"
assert_eq '2026-11-03T03:00:00Z' "$(jq -r '.[1].updated' <<<"$out")" "gh updated offset normalized to Z"
rc=0; is_run candidates --since 2026-11-01T00:00:00Z --by nope >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "candidates bad --by"
is_local "$JIRA_CFG"
is_reset_logs
out="$(is_run candidates --since 2026-11-01T00:00:00Z --by updated)"
args="$(cat "$IS_STUB/http-args.log")"
assert_contains "$args" "(project = ABC) AND updated >=" "jira jql updated"
assert_contains "$args" "ORDER BY updated ASC" "jira jql order updated"
assert_eq '2026-11-01T09:00:00Z' "$(jq -r '.[0].created' <<<"$out")" "jira created zulu"
is_local_rm
jq '.labels=[{name:"bug"},{name:"harness:failed"},{name:"harness:retry"}]' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-retry.json"
printf 'harness:queued\nharness:retry\nharness:failed\n' >>"$IS_STUB/gh-labels"
is_reset_logs
IS_GH_VIEW="$TEST_TMP/gh-retry.json" is_run set_state 42 queued >/dev/null
edit="$(grep '^issue edit' "$IS_STUB/gh.log")"
assert_contains "$edit" "--remove-label harness:retry" "queued removes retry"
assert_contains "$edit" "--remove-label harness:failed" "queued removes failed"
# needs-info도 retry를 소비한다 — 남으면 기준 없는 이슈가 회차마다 다시 판정돼 코멘트가 반복된다.
printf 'harness:needs-info\n' >>"$IS_STUB/gh-labels"
is_reset_logs
IS_GH_VIEW="$TEST_TMP/gh-retry.json" is_run set_state 42 needs-info >/dev/null
assert_contains "$(grep '^issue edit' "$IS_STUB/gh.log")" "--remove-label harness:retry" "needs-info removes retry"
is_reset_logs
IS_GH_VIEW="$TEST_TMP/gh-retry.json" is_run set_state 42 working >/dev/null
[[ "$(grep '^issue edit' "$IS_STUB/gh.log")" != *harness:retry* ]] || fail "working must not remove retry"
pass "issue-source candidates --by and retry removal"

# T10(#777) set_state 상태 라벨 이름 매핑: state_labels[상태] // <prefix><상태>를 붙이고, 8개 상태의 매핑 이름과 <prefix><상태>를 모두 뗀다.
is_local '{"source":"github","repo":"acme/svc","state_labels":{"working":"in-progress","needs-review":"in-review"}}'
printf 'in-progress\nin-review\nharness:pr-open\n' >>"$IS_STUB/gh-labels"
jq '.labels=[{name:"bug"},{name:"harness:queued"}]' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-map-1.json"
is_reset_logs
IS_GH_VIEW="$TEST_TMP/gh-map-1.json" is_run set_state 42 working >/dev/null
edit="$(grep '^issue edit' "$IS_STUB/gh.log")"
assert_contains "$edit" "--add-label in-progress" "mapped working label is added"
assert_contains "$edit" "--remove-label harness:queued" "queued label is removed"
[[ "$edit" != *harness:working* ]] || fail "mapped state does not add harness:working ($edit)"
jq '.labels=[{name:"bug"},{name:"in-progress"},{name:"harness:working"}]' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-map-2.json"
is_reset_logs
IS_GH_VIEW="$TEST_TMP/gh-map-2.json" is_run set_state 42 needs-review >/dev/null
edit="$(grep '^issue edit' "$IS_STUB/gh.log")"
assert_contains "$edit" "--add-label in-review" "mapped needs-review label is added"
assert_contains "$edit" "--remove-label in-progress" "the previous mapped label is removed"
assert_contains "$edit" "--remove-label harness:working" "an old prefix label left behind is removed too"
[[ "$edit" != *"--remove-label bug"* ]] || fail "non-state labels stay"
is_reset_logs
IS_GH_VIEW="$TEST_TMP/gh-map-2.json" is_run set_state 42 pr-open >/dev/null
assert_contains "$(grep '^issue edit' "$IS_STUB/gh.log")" "--add-label harness:pr-open" "an unmapped state keeps harness:<state>"
is_reset_logs
grep -vxF in-review "$IS_STUB/gh-labels" >"$IS_STUB/gh-labels.new"; mv "$IS_STUB/gh-labels.new" "$IS_STUB/gh-labels"
IS_GH_VIEW="$TEST_TMP/gh-map-2.json" is_run set_state 42 needs-review >/dev/null
assert_eq 1 "$(grep -c '^label create in-review ' "$IS_STUB/gh.log" || true)" "a missing mapped label is created once"
# Jira도 같은 규칙: PUT 본문 add/remove
export IS_JIRA_ISSUE="$TEST_TMP/jira-state.json"
is_local '{"source":"jira","jql":"project = ABC","state_labels":{"working":"in-progress","needs-review":"in-review"}}'
jira_issue indeterminate '["backend","harness-queued"]'
is_reset_logs
is_run set_state ABC-123 working >/dev/null
put="$(grep '^PUT ' "$IS_STUB/http-args.log")"
assert_contains "$put" '{"add":"in-progress"}' "jira mapped working label"
assert_contains "$put" '{"remove":"harness-queued"}' "jira queued removed"
jira_issue indeterminate '["backend","in-progress","harness-working"]'
is_reset_logs
is_run set_state ABC-123 needs-review >/dev/null
put="$(grep '^PUT ' "$IS_STUB/http-args.log")"
assert_contains "$put" '{"add":"in-review"}' "jira mapped needs-review label"
assert_contains "$put" '{"remove":"in-progress"}' "jira previous mapped label removed"
assert_contains "$put" '{"remove":"harness-working"}' "jira old prefix label removed"
[[ "$put" != *backend* ]] || fail "jira non-state label touched"
is_local_rm
pass "issue-source set_state follows state_labels and removes old names"

# T11(#777) 선행 이슈: GitHub 본문 Depends on #N·Blocked by #N(대소문자 무관·중복 제거) → depends_on, Jira "is blocked by" 링크만,
# status <ref>는 열림·닫힘, 없는 GitHub 이슈는 exit 3, command 출처는 exit 5.
jq '.body = "설명\nDepends on #5\nblocked BY #6\ndepends ON #5\nrelated to #9"' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-deps.json"
out="$(IS_GH_VIEW="$TEST_TMP/gh-deps.json" is_run fetch 42)"
assert_eq '["#5","#6"]' "$(jq -c .depends_on <<<"$out")" "github fetch depends_on"
out="$(is_run candidates --since 2026-01-01T00:00:00Z)"
assert_eq true "$(jq -c 'all(.[]; .depends_on | type == "array")' <<<"$out")" "github candidates carry depends_on"
out="$(IS_GH_VIEW="$TEST_TMP/gh-deps.json" is_run status 42)"
assert_eq '{"id":"42","source":"github","open":true}' "$out" "github status open"
jq '.state = "CLOSED"' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-closed.json"
assert_eq false "$(IS_GH_VIEW="$TEST_TMP/gh-closed.json" is_run status 42 | jq -r .open)" "github status closed"
: >"$TEST_TMP/gh-empty.json"
rc=0; IS_GH_VIEW="$TEST_TMP/gh-empty.json" is_run status 99 >/dev/null 2>&1 || rc=$?
assert_eq 3 "$rc" "a missing github issue is exit 3"
is_local "$JIRA_CFG"
out="$(IS_JIRA_ISSUE="$IS_FIX/jira-issue-links.json" is_run fetch ABC-123)"
assert_eq '["ABC-1"]' "$(jq -c .depends_on <<<"$out")" "jira depends_on from is-blocked-by links only"
is_reset_logs
is_run candidates --since 2026-01-01T00:00:00Z >/dev/null
assert_contains "$(grep 'search/jql' "$IS_STUB/http-args.log" | head -n 1)" '"issuelinks"' "jira candidates request issuelinks"
jira_issue 'done' '[]'
assert_eq '{"id":"ABC-123","source":"jira","open":false}' "$(is_run status ABC-123)" "jira status done is closed"
jira_issue indeterminate '[]'
assert_eq true "$(is_run status ABC-123 | jq -r .open)" "jira status in progress is open"
unset IS_JIRA_ISSUE
is_local '{"source":"command","command":"tracker.sh"}'
rc=0; is_run status 7 >/dev/null 2>&1 || rc=$?
assert_eq 5 "$rc" "command source has no status"
is_local_rm
pass "issue-source depends_on and status"

# T8(#777) 라벨 설정 형식 오류: 개인 로컬·manifest 어느 쪽이 이기든 같은 규칙(scripts/issue-labels.jq)으로 검증하고 모든 동작이 exit 4로 멈춘다.
is_local '{"source":"github","repo":"acme/svc","exclude_labels":"blocked"}'
rc=0; err="$(is_run config 2>&1 >/dev/null)" || rc=$?
assert_eq 4 "$rc" "a bad local label setting stops config"
assert_contains "$err" "exclude_labels" "the reason names the key"
rc=0; is_run set_state 42 working >/dev/null 2>&1 || rc=$?
assert_eq 4 "$rc" "a bad label setting stops set_state"
is_local_rm
is_manifest '{"project_id":"is-svc","issue_source":{"source":"github","repo":"acme/svc","state_labels":{"wip":"x"}}}'
rc=0; err="$(is_run config 2>&1 >/dev/null)" || rc=$?
assert_eq 4 "$rc" "a bad manifest label setting stops config"
assert_contains "$err" "state_labels" "the manifest reason names the key"
is_manifest '{"project_id":"is-svc"}'
pass "issue-source stops on malformed label settings"

# 16. 인자 오류 — usage와 exit 2
rc=0; err="$(is_run fetch 2>&1 >/dev/null)" || rc=$?
assert_eq 2 "$rc" "fetch without ref"
assert_contains "$err" "usage" "fetch usage"
rc=0; err="$(is_run nope 2>&1 >/dev/null)" || rc=$?
assert_eq 2 "$rc" "unknown subcommand"
assert_contains "$err" "usage" "unknown subcommand usage"
pass "issue-source usage errors"

# 17(#838). close <ref>: 열린 GitHub 이슈는 gh issue close --reason completed로 닫고, 이미 닫힌 이슈는 부르지 않으며, Jira·command 출처는 지원하지 않는다(exit 5).
is_reset_logs
printf '{"number":42,"state":"OPEN"}\n' >"$TEST_TMP/gh-close-open.json"
printf '{"number":42,"state":"CLOSED"}\n' >"$TEST_TMP/gh-close-done.json"
rc=0; out="$(IS_GH_VIEW="$TEST_TMP/gh-close-open.json" is_run close 42 2>/dev/null)" || rc=$?
assert_eq 0 "$rc" "close of an open issue exits 0"
assert_eq true "$(jq -r .closed <<<"$out" 2>/dev/null)" "close reports closed:true"
assert_contains "$(cat "$IS_STUB/gh.log")" "issue close 42 --repo acme/svc --reason completed" "close calls gh issue close as completed"
is_reset_logs
rc=0; out="$(IS_GH_VIEW="$TEST_TMP/gh-close-done.json" is_run close 42 2>/dev/null)" || rc=$?
assert_eq 0 "$rc" "close of a closed issue exits 0"
assert_eq 'false|already' "$(jq -r '"\(.closed)|\(.reason)"' <<<"$out" 2>/dev/null)" "close reports already closed"
assert_eq 0 "$(grep -c '^issue close ' "$IS_STUB/gh.log" || true)" "an already closed issue is not closed again"
is_local '{"source":"command","command":"tracker.sh"}'
rc=0; is_run close 7 >/dev/null 2>&1 || rc=$?
assert_eq 5 "$rc" "command source cannot close"
is_local_rm
pass "issue-source close"

# create(#1070): 설정 출처(GitHub)에 이슈를 만들고 감시 큐 auto 라벨과 첫 우선 라벨을 붙인다. 없는 라벨은 먼저 만든다.
is_local_rm
is_manifest '{"project_id":"is-svc"}'
is_reset_logs
rm -f "$IS_STUB/gh-labels"
printf 'body\n' >"$TEST_TMP/create-body.md"
out="$(is_run create "CI failed on develop" "$TEST_TMP/create-body.md")"
assert_eq 'github|77|https://github.com/acme/svc/issues/77' "$(jq -r '[.source,.id,.url]|join("|")' <<<"$out")" "create returns the new issue"
assert_contains "$(cat "$IS_STUB/gh.log")" "issue create --repo acme/svc --title CI failed on develop --body-file $TEST_TMP/create-body.md --label harness:auto --label priority:high" "create labels the issue for the watch queue"
assert_eq "harness:auto;priority:high" "$(paste -sd ';' "$IS_STUB/gh-labels")" "create makes the missing labels first"
is_local '{"source":"github","repo":"acme/svc","priority_labels":[]}'
is_reset_logs
is_run create "t" "$TEST_TMP/create-body.md" >/dev/null
assert_eq 1 "$(grep -o -- '--label' "$IS_STUB/gh.log" | wc -l | tr -d ' ')" "create skips the priority label when none is configured"
# --no-queue(#1326): 후속 후보 이슈는 감시 큐가 집지 않게 라벨 없이 만든다. 모르는 옵션은 사용법 오류다.
is_local_rm
is_reset_logs
out="$(is_run create "t" "$TEST_TMP/create-body.md" --no-queue)"
assert_eq "77:0" "$(jq -r .id <<<"$out"):$(grep -c -- 'label' "$IS_STUB/gh.log" || true)" "create --no-queue adds and creates no label"
rc=0; is_run create "t" "$TEST_TMP/create-body.md" --queue >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "create refuses an unknown option"
is_local '{"source":"jira","project":"ABC"}'
rc=0; is_run create "t" "$TEST_TMP/create-body.md" >/dev/null 2>&1 || rc=$?
assert_eq 5 "$rc" "create is unsupported for Jira"
is_local_rm
rc=0; is_run create "t" "$TEST_TMP/no-such-body.md" >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "create needs a readable body file"
pass "create opens an issue labeled for the watch queue"

# clear_state(#1144): 그 상태 라벨만 뗀다(닫힌 이슈에도). 뗄 라벨이 없으면 changed false, command 출처는 exit 5, 인자 없으면 usage와 exit 2.
jq '.state="CLOSED" | .labels=[{name:"bug"},{name:"harness:queued"}]' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-closed-queued.json"
is_reset_logs
rc=0; out="$(IS_GH_VIEW="$TEST_TMP/gh-closed-queued.json" is_run clear_state 42 queued 2>/dev/null)" || rc=$?
assert_eq 0 "$rc" "clear_state on a closed issue exits 0"
assert_contains "$(cat "$IS_STUB/gh.log")" "--remove-label harness:queued" "clear_state removes the queued label"
assert_eq 0 "$(grep -c -- '--add-label' "$IS_STUB/gh.log" || true)" "clear_state adds no label"
assert_eq true "$(jq -r .changed <<<"$out" 2>/dev/null)" "clear_state reports changed"
jq '.labels=[{name:"bug"}]' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-no-queued.json"
is_reset_logs
rc=0; out="$(IS_GH_VIEW="$TEST_TMP/gh-no-queued.json" is_run clear_state 42 queued 2>/dev/null)" || rc=$?
assert_eq 0 "$rc" "clear_state without the label exits 0"
assert_eq false "$(jq -r .changed <<<"$out" 2>/dev/null)" "clear_state without the label reports changed false"
assert_eq 0 "$(grep -c '^issue edit' "$IS_STUB/gh.log" || true)" "clear_state without the label makes no edit"
is_local '{"source":"command","command":"tracker.sh"}'
rc=0; is_run clear_state 7 queued >/dev/null 2>&1 || rc=$?
assert_eq 5 "$rc" "command source cannot clear_state"
is_local_rm
rc=0; err="$(is_run clear_state 2>&1 >/dev/null)" || rc=$?
assert_eq 2 "$rc" "clear_state without arguments"
assert_contains "$err" "issue-source.sh clear_state <ref> <state>" "usage lists clear_state"
pass "issue-source clear_state"

# states(#1124): 여러 GitHub 이슈의 열림·닫힘을 저장소별 alias로 묶은 gh api graphql 한 번으로 읽는다.
# gh 실패·GraphQL 오류는 3, GitHub이 아닌 ref는 gh를 부르지 않고 5, 인자 없음은 2.
is_local_rm
is_manifest '{"project_id":"is-svc"}'
is_reset_logs
printf '%s\n' '{"data":{"r0":{"i42":{"state":"CLOSED"},"i43":{"state":"OPEN"}},"r1":{"i5":{"state":"OPEN"}}}}' >"$IS_STUB/gql-reply.json"
out="$(is_run states 42 https://github.com/acme/svc/issues/43 https://github.com/acme/web/issues/5)"
assert_eq '{"42":"CLOSED","https://github.com/acme/svc/issues/43":"OPEN","https://github.com/acme/web/issues/5":"OPEN"}' "$(jq -cS . <<<"$out")" "states maps every ref to OPEN or CLOSED"
assert_eq 1 "$(grep -c '^api graphql ' "$IS_STUB/gh.log" || true)" "states makes one graphql call for every ref"
assert_eq 1 "$(grep -c . "$IS_STUB/gh.log")" "states makes no other gh call"
assert_contains "$(cat "$IS_STUB/gh.log")" 'r0: repository(owner: "acme", name: "svc") { i42: issue(number: 42) { state } i43: issue(number: 43) { state } }' "the query groups issues of one repository"
assert_contains "$(cat "$IS_STUB/gh.log")" 'r1: repository(owner: "acme", name: "web") { i5: issue(number: 5) { state } }' "the query names each repository once"
rc=0; IS_GQL_FAIL=1 is_run states 42 >/dev/null 2>&1 || rc=$?
assert_eq 3 "$rc" "a failed gh call is exit 3"
printf '%s\n' '{"data":{"r0":{"i42":null}},"errors":[{"message":"Could not resolve to an Issue"}]}' >"$IS_STUB/gql-reply.json"
rc=0; is_run states 42 >/dev/null 2>&1 || rc=$?
assert_eq 3 "$rc" "a GraphQL error is exit 3"
printf 'not json\n' >"$IS_STUB/gql-reply.json"
rc=0; is_run states 42 >/dev/null 2>&1 || rc=$?
assert_eq 3 "$rc" "an unreadable reply is exit 3"
is_reset_logs
rc=0; is_run states 42 ABC-123 >/dev/null 2>&1 || rc=$?
assert_eq 5 "$rc" "a Jira ref is exit 5"
assert_eq "" "$(cat "$IS_STUB/gh.log")" "a Jira ref stops before any gh call"
rc=0; is_run states >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "states without a ref is exit 2"
pass "states reads many GitHub issue states in one graphql call"

# monitor 소스(#1197): ref monitor:<provider>:<hash>는 설정과 상관없이 monitor로 간다. candidates --source monitor는 autofix 후보(linked 제외)를
# 공통 이슈 객체로, fetch는 에러 요약·본문·합성 수용 기준(세 줄)을 낸다. 쓰기(set_state·comment·link_pr)는 autofix state.json 시그니처만 바꾸고
# 트래커·모니터링 HTTP를 부르지 않는다. clear_state·status·close·create는 exit 5.
is_local_rm
is_manifest '{"project_id":"is-svc"}'
mkdir -p "$IS_DATA/autofix/monitors"
printf '%s\n' '{"provider":"sentry","org":"acme","project":"api","min_events":10,"window_hours":24}' >"$IS_DATA/autofix/monitors/is-svc.json"
cat >"$IS_STUB/mon-http" <<'EOF2'
#!/usr/bin/env bash
printf '%s %s\n' "$1" "$2" >>"$IS_STUB/mon-http.log"
case "$2" in
  */issues/\?query=*) jq -cn '[{id:"abc",title:"TypeError: x is undefined",culprit:"cart.js",count:"50",firstSeen:"2026-12-01T00:00:00Z",
      lastSeen:"2026-12-10T03:00:00.123Z",permalink:"https://acme.sentry.io/issues/abc/",stats:{"24h":[[1,20],[2,30]]}},
    {id:"def",title:"rare",culprit:"y",count:"1",stats:{"24h":[[1,1]]}}]' ;;
  */events/latest/) jq -cn '{message:"x is undefined",entries:[{type:"exception",data:{values:[{type:"TypeError",value:"x is undefined",stacktrace:{frames:[{filename:"cart.js",function:"add",lineNo:7,inApp:true}]}}]}}]}' ;;
  *) echo "unexpected $2" >&2; exit 9 ;;
esac
EOF2
chmod +x "$IS_STUB/mon-http"
is_mon() { HM_MONITOR_HTTP="$IS_STUB/mon-http" is_run "$@"; }
is_sig() { jq -c --arg s "${2:-sentry:abc}" ".signatures[\$s] | $1" "$IS_DATA/autofix/p-is-svc/state.json" 2>/dev/null; }
is_reset_logs; rm -f "$IS_STUB/mon-http.log"
assert_eq '{"source":"monitor","id":"sentry:abc"}' "$(is_mon detect monitor:sentry:abc)" "a monitor ref goes to the monitor source"
# 깨진 트래커 설정이 있어도 monitor ref는 갈린다(설정과 무관).
is_local 'not json'
assert_eq '{"source":"monitor","id":"sentry:abc"}' "$(is_mon detect monitor:sentry:abc)" "the monitor ref does not read the tracker settings"
is_local_rm
out="$(is_mon candidates --source monitor --since 2026-01-01T00:00:00Z --by updated)"
assert_eq 'monitor:sentry:abc|monitor|bug-fix|new|3|2026-12-10T03:00:00Z' \
  "$(jq -r '.[] | "\(.id)|\(.source)|\(.type)|\(.monitor_reason)|\(.acceptance | length)|\(.updated)"' <<<"$out")" \
  "candidates --source monitor maps autofix candidates to issue objects (rare errors stay out)"
assert_eq "" "$(cat "$IS_STUB/gh.log")" "monitor candidates make no gh call"
# autofix가 linked로 낸 후보(옛 시그니처가 진행 중)는 큐에 오지 않는다.
mkdir -p "$IS_DATA/autofix/p-is-svc"
jq -n '{project:"is-svc", signatures:{"sentry:abc":{status:"pr_open", pr:"https://github.com/acme/svc/pull/3", title:"TypeError: x is undefined", provider:"sentry", meta:{id:"abc"}}}}' \
  >"$IS_DATA/autofix/p-is-svc/state.json"
assert_eq "[]" "$(is_mon candidates --source monitor --since 2026-01-01T00:00:00Z | jq -c .)" "a signature in progress is not a candidate"
rm -f "$IS_DATA/autofix/p-is-svc/state.json"
is_mon candidates --source monitor --since 2026-01-01T00:00:00Z >/dev/null
out="$(is_mon fetch monitor:sentry:abc)"
assert_eq 'monitor:sentry:abc|monitor|TypeError: x is undefined|3|true' \
  "$(jq -r '"\(.id)|\(.source)|\(.title)|\(.acceptance | length)|\(.updated | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$"))"' <<<"$out")" \
  "fetch gives the error summary, three acceptance lines and an updated time"
assert_contains "$(jq -r .body <<<"$out")" "외부 입력" "the body marks the error text as external input"
assert_contains "$(jq -r .body <<<"$out")" "x is undefined" "the body carries the error detail"
assert_contains "$(jq -r '.acceptance[2]' <<<"$out")" "sentry:abc" "the last acceptance line names the signature watched after deploy"
assert_eq "sentry:abc" "$(jq -r .monitor.signature <<<"$out")" "fetch carries the monitor error for the runner"
# 쓰기: autofix 상태만 바뀌고 트래커·모니터링 HTTP는 부르지 않는다.
is_reset_logs; rm -f "$IS_STUB/mon-http.log"
assert_eq '{"changed":true,"state":"queued","reason":"applied"}' "$(is_mon set_state monitor:sentry:abc queued)" "set_state answers like other sources"
assert_eq '"queued"|"TypeError: x is undefined"|50' "$(is_sig '.status')|$(is_sig '.title')|$(is_sig '.baseline.count')" "queued copies the candidate into the signature"
is_mon set_state monitor:sentry:abc working >/dev/null
assert_eq '"working"|1' "$(is_sig '.status')|$(is_sig '.attempts')" "working counts one attempt"
is_mon link_pr monitor:sentry:abc https://github.com/acme/svc/pull/9 >/dev/null
is_mon set_state monitor:sentry:abc pr-open >/dev/null
assert_eq '"pr_open"|"https://github.com/acme/svc/pull/9"' "$(is_sig '.status')|$(is_sig '.pr')" "link_pr and pr-open record the PR on the signature"
printf 'ai-harness 이슈 감시 큐: 메모\n' >"$TEST_TMP/mon-comment.md"
assert_eq '{"commented":true}' "$(is_mon comment monitor:sentry:abc "$TEST_TMP/mon-comment.md")" "comment is stored locally"
assert_eq 'ai-harness 이슈 감시 큐: 메모' "$(is_mon comments monitor:sentry:abc | jq -r '.[0].body')" "comments returns the local comments"
assert_eq "0" "$(is_mon comments monitor:sentry:abc --since 2099-01-01T00:00:00Z | jq length)" "comments --since filters by time"
is_mon set_state monitor:sentry:abc "done" >/dev/null
assert_eq '"pr_open"' "$(is_sig '.status')" "done keeps a PR signature for verify to judge"
assert_eq "" "$(cat "$IS_STUB/gh.log")$(cat "$IS_STUB/http.log")$(cat "$IS_STUB/mon-http.log" 2>/dev/null)" "monitor writes call neither gh nor HTTP"
for act in "close monitor:sentry:abc" "clear_state monitor:sentry:abc queued" "status monitor:sentry:abc" "states monitor:sentry:abc"; do
  read -r -a act_args <<<"$act"
  rc=0; out="$(is_mon "${act_args[@]}" 2>/dev/null)" || rc=$?
  assert_eq "5|" "$rc|$out" "monitor $act is exit 5 with empty stdout"
done
rc=0; is_mon create monitor:sentry:abc "$TEST_TMP/mon-comment.md" >/dev/null 2>&1 || rc=$?
assert_eq 5 "$rc" "monitor create is exit 5"
rc=0; is_mon detect monitor:bad >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "a malformed monitor ref is an argument error"
rm -rf "$IS_DATA/autofix"
pass "#1197 the monitor source maps autofix candidates to issue objects and writes only local state"

# 19(#1228). story-sync용 본문·첨부·기록 동작: GitHub는 본문만, Jira는 v2 본문(wiki markup)·첨부·이슈 속성. 나머지 출처는 exit 5.
is_manifest '{"project_id":"is-svc"}'
is_reset_logs
jq -n --arg b $'본문\r\n\r\n<!-- ai-harness:story-sync {"v":1,"body":"ab"} -->\r\n' '{number: 42, url: "https://github.com/acme/svc/issues/42", body: $b}' >"$TEST_TMP/gh-body.json"
out="$(IS_GH_VIEW="$TEST_TMP/gh-body.json" is_run body 42)" || fail "github body fails"
assert_eq '42|github|[]|{"v":1,"body":"ab"}' "$(jq -r '"\(.id)|\(.source)|\(.attachments)|\(.record)"' <<<"$out")" "gh body carries the record"
assert_eq "$(jq .body "$TEST_TMP/gh-body.json")" "$(jq .body <<<"$out")" "gh body is the raw text"
out="$(is_run body 42)"
assert_eq null "$(jq -c .record <<<"$out")" "gh body without a record"
printf '새 본문\n' >"$TEST_TMP/new-body.md"
is_reset_logs
is_run set_body 42 "$TEST_TMP/new-body.md" >/dev/null || fail "github set_body fails"
assert_eq "issue edit 42 --body-file $TEST_TMP/new-body.md --repo acme/svc" "$(cat "$IS_STUB/gh.log")" "gh set_body request"
is_reset_logs
printf '{"v":1}\n' >"$TEST_TMP/record.json"
for act in "attach 42 $TEST_TMP/new-body.md" "set_record 42 $TEST_TMP/record.json"; do
  read -r -a act_args <<<"$act"
  rc=0; is_run "${act_args[@]}" >/dev/null 2>&1 || rc=$?
  assert_eq 5 "$rc" "github does not support ${act_args[0]}"
done
assert_eq "" "$(cat "$IS_STUB/gh.log")" "unsupported github actions make no call"
pass "issue-source github body and set_body (#1228)"

is_local "$JIRA_CFG"
is_jira_creds
jq -n '{key: "ABC-123", fields: {description: "h2. 요구\r\n!a.png!", attachment: [{id: "1", filename: "a.png"}]}, properties: {"ai-harness.story-sync": {v: 1}}}' >"$TEST_TMP/jira-body.json"
is_reset_logs
out="$(IS_JIRA_ISSUE="$TEST_TMP/jira-body.json" is_run body ABC-123)" || fail "jira body fails"
assert_eq 'ABC-123|jira|["a.png"]|{"v":1}|true' "$(jq -r '"\(.id)|\(.source)|\(.attachments)|\(.record)|\(.body | contains("!a.png!"))"' <<<"$out")" "jira body keeps the image markup"
assert_contains "$(cat "$IS_STUB/http.log")" "GET https://acme.atlassian.net/rest/api/2/issue/ABC-123?fields=description,attachment&properties=ai-harness.story-sync" "jira body uses REST v2"
jq -n '{key: "ABC-123", fields: {description: null}}' >"$TEST_TMP/jira-empty.json"
out="$(IS_JIRA_ISSUE="$TEST_TMP/jira-empty.json" is_run body ABC-123)"
assert_eq '|[]|null' "$(jq -r '"\(.body)|\(.attachments)|\(.record)"' <<<"$out")" "an empty jira issue"
is_reset_logs
is_run set_body ABC-123 "$TEST_TMP/new-body.md" >/dev/null || fail "jira set_body fails"
assert_eq 'PUT https://acme.atlassian.net/rest/api/2/issue/ABC-123 {"fields":{"description":"새 본문\n"}}' "$(cat "$IS_STUB/http-args.log")" "jira set_body request"
is_reset_logs
out="$(is_run attach ABC-123 "$TEST_TMP/new-body.md")" || fail "jira attach fails"
assert_eq "POST https://acme.atlassian.net/rest/api/3/issue/ABC-123/attachments @$TEST_TMP/new-body.md" "$(cat "$IS_STUB/http-args.log")" "jira attach request"
assert_eq "new-body.md" "$(jq -r .name <<<"$out")" "jira attach returns the stored name"
is_reset_logs
is_run set_record ABC-123 "$TEST_TMP/record.json" >/dev/null || fail "jira set_record fails"
assert_eq 'PUT https://acme.atlassian.net/rest/api/3/issue/ABC-123/properties/ai-harness.story-sync {"v":1}' "$(cat "$IS_STUB/http-args.log")" "jira set_record request"
is_reset_logs
printf 'not json\n' >"$TEST_TMP/bad-record.json"
rc=0; is_run set_record ABC-123 "$TEST_TMP/bad-record.json" >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "a broken record file is an argument error"
rc=0; is_run attach ABC-123 "$TEST_TMP/no-such-file" >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "a missing file is an argument error"
assert_eq "" "$(cat "$IS_STUB/http.log")" "argument errors make no request"
pass "issue-source jira body, attachments, and record (#1228)"

# 실제 curl 호출 모양: 토큰은 stdin 설정으로만, 첨부는 XSRF 헤더와 파일 폼으로 보낸다.
mkdir -p "$IS_STUB/curl-bin"
cat >"$IS_STUB/curl-bin/curl" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$IS_STUB/curl-args.log"
cat >"$IS_STUB/curl-stdin.log"
printf '[{"id":"5","filename":"a.txt"}]\n200'
EOS
chmod +x "$IS_STUB/curl-bin/curl"
printf 'x' >"$TEST_TMP/a;b\"c.txt"
out="$( (cd "$IS_REPO" && env -u JIRA_BASE_URL -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN -u HM_ISSUE_HTTP -u HM_ISSUE_RE HARNESS_METRICS_DIR="$IS_DATA" \
  HARNESS_CLAUDE_SETTINGS="$IS_SETTINGS" PATH="$IS_STUB/curl-bin:$PATH" "$ROOT/scripts/issue-source.sh" attach ABC-123 "$TEST_TMP/a;b\"c.txt") 2>&1)" || fail "attach through curl fails: $out"
args="$(cat "$IS_STUB/curl-args.log")"
assert_contains "$args" "X-Atlassian-Token: no-check" "attach sends the XSRF header"
assert_contains "$args" "file=@\"$TEST_TMP/a;b\\\"c.txt\"" "attach quotes the file name"
[[ "$args$out" != *tok-SECRET-123* ]] || fail "the token leaked into curl arguments or output"
assert_contains "$(cat "$IS_STUB/curl-stdin.log")" "tok-SECRET-123" "the token goes through stdin"
pass "issue-source attach keeps the token out of arguments (#1228)"

is_local '{"source":"command","command":"scripts/fake-tracker.sh"}'
for ref in 7 monitor:sentry:abc; do
  for act in body set_body attach set_record; do
    act_args=("$act" "$ref")
    if [[ "$act" == set_record ]]; then act_args+=("$TEST_TMP/record.json"); elif [[ "$act" != body ]]; then act_args+=("$TEST_TMP/new-body.md"); fi
    rc=0; out="$(is_run "${act_args[@]}" 2>/dev/null)" || rc=$?
    assert_eq "5|" "$rc|$out" "$ref $act is exit 5"
  done
done
is_local_rm
pass "issue-source story-sync actions are exit 5 for other sources (#1228)"

# `완료 기준` 절도 수용 기준이다 — 감시 큐가 기준 없음으로 멈추지 않게 GitHub 본문에서 같은 규칙으로 읽는다 (#1338)
is_manifest '{"project_id":"is-svc"}'
gh_body() { jq --arg b "$1" '.body=$b' "$IS_FIX/gh-issue-42.json" >"$TEST_TMP/gh-criteria.json"; }
gh_acc() { gh_body "$1"; IS_GH_VIEW="$TEST_TMP/gh-criteria.json" is_run fetch 42 | jq -c .acceptance; }
DONE_BODY=$'## 완료 기준\n\n- A\n* B\n1. C\n2) D\n- [ ] E\n3. [x] F\n\n## 다음\n\n- after\n'
assert_eq '["A","B","C","D","E","F"]' "$(gh_acc "$DONE_BODY")" "gh done-criteria list acceptance"
assert_eq '["A"]' "$(gh_acc $'# 완료 기준:\n\n- A\n')" "gh done-criteria h1 with colon"
assert_eq '["A"]' "$(gh_acc $'### 완료 기준 :\n\n- A\n')" "gh done-criteria h3 with colon"
jq --arg b "$DONE_BODY" '[.[] | select(.number == 11) | .body=$b]' "$IS_FIX/gh-list.json" >"$TEST_TMP/gh-criteria-list.json"
out="$(IS_GH_LIST="$TEST_TMP/gh-criteria-list.json" is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq '["A","B","C","D","E","F"]' "$(jq -c '.[0].acceptance' <<<"$out")" "gh candidates done-criteria acceptance"
pass "issue-source github done-criteria heading (#1338)"

# Jira 본문의 `완료 기준` heading 아래 일반 목록도 fetch·candidates가 똑같이 읽는다 (#1338)
is_jira_creds
is_local "$JIRA_CFG"
jq '(.. | objects | select(.text? == "Acceptance Criteria") | .text) = "완료 기준"' "$IS_FIX/jira-issue.json" >"$TEST_TMP/jira-done.json"
jq '{issues: [.], isLast: true}' "$TEST_TMP/jira-done.json" >"$TEST_TMP/jira-done-search.json"
JIRA_ALL='["토큰 갱신","오류 메시지","세션 유지","필드 기준 A","필드 기준 B"]'
out="$(IS_JIRA_ISSUE="$TEST_TMP/jira-done.json" is_run fetch ABC-123)"
assert_eq "$JIRA_ALL" "$(jq -c .acceptance <<<"$out")" "jira done-criteria heading acceptance"
out="$(IS_JIRA_SEARCH="$TEST_TMP/jira-done-search.json" is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq "$JIRA_ALL" "$(jq -c '.[0].acceptance' <<<"$out")" "jira candidates done-criteria heading acceptance"
pass "issue-source jira done-criteria heading (#1338)"

# acceptance_field가 없으면 표시 이름이 `완료 기준`·`수용 기준`인 필드를 찾는다 — 감시 큐가 쓰는 candidates도 같아야 한다 (#1338)
JIRA_NOAF='{"source":"jira","jql":"project = ABC"}'
is_local "$JIRA_NOAF"
printf '[{"id":"summary","name":"요약"},{"id":"customfield_10100","name":"완료 기준"}]\n' >"$TEST_TMP/jira-fields.json"
jq '.fields.description=null | .names={summary:"요약", customfield_10100:"완료 기준"}' "$IS_FIX/jira-issue.json" >"$TEST_TMP/jira-named.json"
jq '{issues: [.], isLast: true}' "$TEST_TMP/jira-named.json" >"$TEST_TMP/jira-named-search.json"
out="$(IS_JIRA_ISSUE="$TEST_TMP/jira-named.json" is_run fetch ABC-123)"
assert_eq '["필드 기준 A","필드 기준 B"]' "$(jq -c .acceptance <<<"$out")" "jira fetch reads the field named done-criteria"
is_reset_logs
out="$(IS_JIRA_FIELDS="$TEST_TMP/jira-fields.json" IS_JIRA_SEARCH="$TEST_TMP/jira-named-search.json" is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq '["필드 기준 A","필드 기준 B"]' "$(jq -c '.[0].acceptance' <<<"$out")" "jira candidates reads the field named done-criteria"
sent="$(grep '^POST .*/search/jql ' "$IS_STUB/http-args.log" | head -n 1 | sed 's/^POST [^ ]* //')"
assert_eq true "$(jq -c '.fields | index("customfield_10100") != null' <<<"$sent")" "jira candidates request the named field key"
is_reset_logs
IS_JIRA_FIELDS="$TEST_TMP/jira-fields.json" is_run candidates --since 2026-11-01T00:00:00Z >/dev/null
assert_eq 2 "$(grep -c '/search/jql' "$IS_STUB/http.log" || true)" "jira candidates read two pages"
assert_eq 1 "$(grep -c '/rest/api/3/field$' "$IS_STUB/http.log" || true)" "jira field list is requested once for all pages"
jq '.names={customfield_10100:"수용 기준"}' "$TEST_TMP/jira-named.json" >"$TEST_TMP/jira-named-acc.json"
out="$(IS_JIRA_ISSUE="$TEST_TMP/jira-named-acc.json" is_run fetch ABC-123)"
assert_eq '["필드 기준 A","필드 기준 B"]' "$(jq -c .acceptance <<<"$out")" "jira fetch reads the field named acceptance-criteria in Korean"
# 본문 항목과 이름으로 찾은 필드 항목은 지금처럼 합친다
jq '.names={customfield_10100:"완료 기준"}' "$IS_FIX/jira-issue.json" >"$TEST_TMP/jira-named-body.json"
out="$(IS_JIRA_ISSUE="$TEST_TMP/jira-named-body.json" is_run fetch ABC-123)"
assert_eq "$JIRA_ALL" "$(jq -c .acceptance <<<"$out")" "jira body and named field items are merged"
pass "issue-source jira finds criteria fields by display name (#1338)"

# acceptance_field를 설정했으면 그 필드만 읽고 이름 조회를 하지 않는다. 설정이 없을 때 필드 목록 조회 실패는 숨기지 않는다 (#1338)
jq '.fields.description=null | .fields.customfield_10200="다른 수용" | .fields.customfield_10300="다른 완료"
  | .names={customfield_10100:"기타", customfield_10200:"수용 기준", customfield_10300:"완료 기준"}' \
  "$IS_FIX/jira-issue.json" >"$TEST_TMP/jira-others.json"
jq '{issues: [.], isLast: true}' "$TEST_TMP/jira-others.json" >"$TEST_TMP/jira-others-search.json"
printf '[{"id":"customfield_10200","name":"수용 기준"},{"id":"customfield_10300","name":"완료 기준"}]\n' >"$TEST_TMP/jira-other-fields.json"
is_local "$JIRA_CFG"
is_reset_logs
out="$(IS_JIRA_ISSUE="$TEST_TMP/jira-others.json" is_run fetch ABC-123)"
assert_eq '["필드 기준 A","필드 기준 B"]' "$(jq -c .acceptance <<<"$out")" "jira configured field only (fetch)"
out="$(IS_JIRA_FIELDS="$TEST_TMP/jira-other-fields.json" IS_JIRA_SEARCH="$TEST_TMP/jira-others-search.json" is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq '["필드 기준 A","필드 기준 B"]' "$(jq -c '.[0].acceptance' <<<"$out")" "jira configured field only (candidates)"
assert_eq 0 "$(grep -c -E '/rest/api/3/field$|expand=names' "$IS_STUB/http.log" || true)" "jira configured field skips the name lookup"
is_local "$JIRA_NOAF"
rc=0; err="$(IS_JIRA_FIELDS_FAIL=1 is_run candidates --since 2026-11-01T00:00:00Z 2>&1 >/dev/null)" || rc=$?
assert_eq 3 "$rc" "jira field list failure is exit 3"
assert_contains "$err" "acceptance_field" "jira field list failure names acceptance_field"
printf '{"errorMessages":["no"]}\n' >"$TEST_TMP/jira-fields-object.json"
rc=0; err="$(IS_JIRA_FIELDS="$TEST_TMP/jira-fields-object.json" is_run candidates --since 2026-11-01T00:00:00Z 2>&1 >/dev/null)" || rc=$?
assert_eq 3 "$rc" "jira field list that is not an array is exit 3"
assert_contains "$err" "acceptance_field" "jira non-array field list names acceptance_field"
pass "issue-source jira configured field and field list failure (#1338)"

# 두 절이 모두 있으면 순서와 상관없이 `수용 기준`(Acceptance 계열) 절만 쓴다. Jira는 `완료 기준` 아래 taskItem도 뺀다 (#1338)
is_local_rm
assert_eq '["A"]' "$(gh_acc $'## 완료 기준\n\n- D\n\n## 수용 기준\n\n- A\n')" "gh acceptance wins when done-criteria comes first"
assert_eq '["A"]' "$(gh_acc $'## 수용 기준\n\n- A\n\n## 완료 기준\n\n- D\n')" "gh acceptance wins when it comes first"
assert_eq '["A"]' "$(gh_acc $'## 완료 기준\n\n- D\n\n## Acceptance Criteria\n\n- A\n')" "gh Acceptance Criteria wins over done-criteria"
assert_eq '[]' "$(gh_acc $'## 수용 기준\n\n## 완료 기준\n\n- D\n')" "gh empty acceptance section stays empty"
is_local "$JIRA_CFG"
adf_h() { jq -cn --arg t "$1" '{type:"heading", attrs:{level:2}, content:[{type:"text", text:$t}]}'; }
adf_b() { jq -cn --arg t "$1" '{type:"bulletList", content:[{type:"listItem", content:[{type:"paragraph", content:[{type:"text", text:$t}]}]}]}'; }
adf_t() { jq -cn --arg t "$1" '{type:"taskList", content:[{type:"taskItem", attrs:{state:"TODO"}, content:[{type:"text", text:$t}]}]}'; }
jira_adf() { # $@=ADF 블록 → 본문만 있는 이슈 파일(필드 값 없음)
  printf '%s\n' "$@" | jq -s --slurpfile i "$IS_FIX/jira-issue.json" \
    '. as $c | $i[0] | .fields.description={type:"doc", version:1, content:$c} | del(.fields.customfield_10100)' >"$TEST_TMP/jira-adf.json"
}
jira_acc() { jira_adf "$@"; IS_JIRA_ISSUE="$TEST_TMP/jira-adf.json" is_run fetch ABC-123 | jq -c .acceptance; }
DONE_SEC=("$(adf_h '완료 기준')" "$(adf_b '완료 목록')" "$(adf_t '완료 작업')")
ACC_SEC=("$(adf_h '수용 기준')" "$(adf_b '수용 목록')" "$(adf_t '수용 작업')")
OUT1="$(adf_t '절 밖 1')"; OUT2=("$(adf_h '메모')" "$(adf_t '절 밖 2')")
want='["절 밖 1","수용 작업","절 밖 2","수용 목록"]'
assert_eq "$want" "$(jira_acc "$OUT1" "${DONE_SEC[@]}" "${ACC_SEC[@]}" "${OUT2[@]}")" "jira acceptance wins when done-criteria comes first"
jq '{issues: [.], isLast: true}' "$TEST_TMP/jira-adf.json" >"$TEST_TMP/jira-adf-search.json"
out="$(IS_JIRA_SEARCH="$TEST_TMP/jira-adf-search.json" is_run candidates --since 2026-11-01T00:00:00Z)"
assert_eq "$want" "$(jq -c '.[0].acceptance' <<<"$out")" "jira candidates acceptance wins over done-criteria"
assert_eq "$want" "$(jira_acc "$OUT1" "${ACC_SEC[@]}" "${DONE_SEC[@]}" "${OUT2[@]}")" "jira acceptance wins when it comes first"
assert_eq '["영문 목록"]' "$(jira_acc "${DONE_SEC[@]}" "$(adf_h 'Acceptance Criteria')" "$(adf_b '영문 목록')")" "jira Acceptance Criteria wins over done-criteria"
assert_eq '[]' "$(jira_acc "$(adf_h '수용 기준')" "${DONE_SEC[@]}")" "jira empty acceptance section stays empty"
assert_eq '["완료 작업","완료 목록"]' "$(jira_acc "${DONE_SEC[@]}")" "jira done-criteria alone keeps its task items"
pass "issue-source acceptance heading wins over done-criteria (#1338)"

# 이름이 맞는 필드가 둘이면 값이 있는 `수용 기준` 계열을 먼저, 거기서 항목이 없으면 `완료 기준` 필드를 쓴다 (#1338)
is_local "$JIRA_NOAF"
jq '.fields.description=null | .fields.customfield_10100="완료 필드" | .fields.customfield_10200="수용 필드"
  | .names={customfield_10100:"완료 기준", customfield_10200:"수용 기준"}' "$IS_FIX/jira-issue.json" >"$TEST_TMP/jira-two.json"
printf '[{"id":"customfield_10100","name":"완료 기준"},{"id":"customfield_10200","name":"수용 기준"}]\n' >"$TEST_TMP/jira-two-fields.json"
two_fetch() { IS_JIRA_ISSUE="$1" is_run fetch ABC-123 | jq -c .acceptance; }
two_cand() {
  jq '{issues: [.], isLast: true}' "$1" >"$TEST_TMP/jira-two-search.json"
  IS_JIRA_FIELDS="$TEST_TMP/jira-two-fields.json" IS_JIRA_SEARCH="$TEST_TMP/jira-two-search.json" \
    is_run candidates --since 2026-11-01T00:00:00Z | jq -c '.[0].acceptance'
}
assert_eq '["수용 필드"]' "$(two_fetch "$TEST_TMP/jira-two.json")" "jira acceptance field wins (fetch)"
assert_eq '["수용 필드"]' "$(two_cand "$TEST_TMP/jira-two.json")" "jira acceptance field wins (candidates)"
jq '.fields.customfield_10200=null' "$TEST_TMP/jira-two.json" >"$TEST_TMP/jira-two-empty.json"
assert_eq '["완료 필드"]' "$(two_fetch "$TEST_TMP/jira-two-empty.json")" "jira empty acceptance field falls back (fetch)"
assert_eq '["완료 필드"]' "$(two_cand "$TEST_TMP/jira-two-empty.json")" "jira empty acceptance field falls back (candidates)"
jq '.names.customfield_10200="Acceptance Criteria"' "$TEST_TMP/jira-two.json" >"$TEST_TMP/jira-two-en.json"
assert_eq '["수용 필드"]' "$(two_fetch "$TEST_TMP/jira-two-en.json")" "jira Acceptance Criteria field wins over done-criteria"
is_local_rm
pass "issue-source jira criteria field priority (#1338)"

finish_tests
