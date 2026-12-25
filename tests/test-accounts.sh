#!/usr/bin/env bash
# 회귀 테스트 — 공용 테스트 계정 금고(scripts/test-accounts.py, scripts/test-accounts-ego.js, skills/test-accounts)
# 실행: bash tests/run.sh test-accounts
# 키체인·sops·age·브라우저·클립보드는 tests/fixtures/test-accounts/bin 의 가짜다. 실물 sops·age 왕복은 도구가 있을 때만 돈다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TA_PY="$ROOT/scripts/test-accounts.py"
TA_FIX="$ROOT/tests/fixtures/test-accounts"
TA_VAULT="$TA_FIX/vault/accounts.json"
TA_PW="Pw\"Marker7'\\ \$x 가"
TA_NEWPW="NewPwMarker8"
export FAKE_TA_NEWKEY="AGE-SECRET-KEY-1KEYMARKER9"
export FAKE_TA_LEAK="Marker7 Marker8 KEYMARKER9"
export HM_TEST_ACCOUNTS_PLATFORM=darwin HM_TEST_ACCOUNTS_WAIT_SECONDS=0.5
export HM_TEST_ACCOUNTS_SECURITY="$TA_FIX/bin/security" HM_TEST_ACCOUNTS_SOPS="$TA_FIX/bin/sops"
export HM_TEST_ACCOUNTS_AGE_KEYGEN="$TA_FIX/bin/age-keygen" HM_TEST_ACCOUNTS_EGO="$TA_FIX/bin/ego-browser"
export HM_TEST_ACCOUNTS_CLIP_READ="$TA_FIX/bin/clip-read" HM_TEST_ACCOUNTS_CLIP_CLEAR="$TA_FIX/bin/clip-clear"
TA_ALL="$TEST_TMP/all-output.log"
: >"$TA_ALL"

# 새 금고 자리. FAKE_TA_DIR(가짜 도구 상태)과 금고·TMPDIR 을 나눠, 나중에 뒤의 둘에서만 표식을 찾는다.
ta_new() { # name
  TA_DIR="$TEST_TMP/$1"
  export FAKE_TA_DIR="$TA_DIR/fake"
  TA_FILE="$TA_DIR/vault/accounts.json"
  mkdir -p "$FAKE_TA_DIR" "$TA_DIR/vault" "$TA_DIR/tmp"
  : >"$FAKE_TA_DIR/calls.log"
}
# 실행 결과는 TA_OUT(stdout)·TA_ERR·TA_RC 에 남기고, 모든 출력을 TA_ALL 에 모아 끝에서 표식을 찾는다.
ta() {
  TA_RC=0
  TMPDIR="$TA_DIR/tmp" python3 "$TA_PY" "$@" >"$TEST_TMP/out" 2>"$TEST_TMP/err" </dev/null || TA_RC=$?
  TA_OUT="$(<"$TEST_TMP/out")"
  TA_ERR="$(<"$TEST_TMP/err")"
  cat "$TEST_TMP/out" "$TEST_TMP/err" >>"$TA_ALL"
}
ta_tty() { # answers(줄바꿈으로 구분) args...
  local answers="$1"
  shift
  TA_RC=0
  TA_OUT="$(TMPDIR="$TA_DIR/tmp" TTY_ANSWERS="$answers" python3 "$TA_FIX/run-in-pty.py" python3 "$TA_PY" "$@" </dev/null 2>&1)" || TA_RC=$?
  printf '%s\n' "$TA_OUT" >>"$TA_ALL"
}
ta_clip() { printf '%s' "$1" >"$FAKE_TA_DIR/clip"; }
ta_calls() { jq -r "select(.[0] == \"$1\") | .[1:] | join(\" \")" "$FAKE_TA_DIR/calls.log"; }
ta_decrypts() { grep -c '"decrypt"' "$FAKE_TA_DIR/calls.log" || true; }
ta_sum() { (cd "$TA_DIR/vault" && find . -type f | sort | while IFS= read -r f; do printf '%s ' "$f"; cksum <"$f"; done); }
TA_SERVICE=(--login-url https://shop.example.com/login --username-selector '#user' --password-selector '#pw'
  --submit-selector '#go' --success-url https://shop.example.com/home)
# 팀원 alice(내 키)와 계정 하나가 든 금고. 비밀번호는 TA_PW.
ta_seed() { # name
  ta_new "$1"
  ta init
  assert_eq 0 "$TA_RC" "seed init"
  ta member add alice "$TA_OUT" --file "$TA_FILE"
  assert_eq 0 "$TA_RC" "seed member"
  ta_clip "$TA_PW"
  ta set staging/shop/manager --clipboard --allow-env --username manager@example.com --note "주문 관리" "${TA_SERVICE[@]}" --file "$TA_FILE"
  assert_eq "0 " "$TA_RC $TA_ERR" "seed account"
  : >"$FAKE_TA_DIR/calls.log"
}
TA_BOB="age1$(printf 'q%.0s' {1..58})"

# AC1: 새 키는 저장 뒤 공개키만 나오고, 다시 실행하면 저장 없이 같은 공개키다. 키체인 오류를 '없음'으로 보지 않는다.
ta_new init
ta init
assert_eq 0 "$TA_RC" "init succeeds"
[[ "$TA_OUT" =~ ^age1[a-z0-9]{58}$ ]] || fail "init prints only the public key on stdout: $TA_OUT"
assert_eq "$FAKE_TA_NEWKEY" "$(<"$FAKE_TA_DIR/key")" "the private key is in the keychain"
TA_PUB="$TA_OUT"
: >"$FAKE_TA_DIR/calls.log"
ta init
assert_eq "0 $TA_PUB" "$TA_RC $TA_OUT" "a second init prints the same public key"
assert_eq "" "$(ta_calls security | grep -- '^-i' || true)" "a second init does not write the keychain"
ta_new init-locked
FAKE_TA_SECURITY=locked ta init
assert_eq "1 " "$TA_RC $TA_OUT" "a locked keychain stops init"
assert_eq "" "$(ta_calls age-keygen)" "no new key is made when the keychain cannot be read"
FAKE_TA_SECURITY=savefail ta init
assert_eq "1 " "$TA_RC $TA_OUT" "a failed save is reported"
HM_TEST_ACCOUNTS_PLATFORM=linux ta init
assert_eq 1 "$TA_RC" "init is macOS only"
assert_contains "$TA_ERR" "지원하지 않는다" "init names the unsupported platform"
HM_TEST_ACCOUNTS_AGE_KEYGEN="$TEST_TMP/none" ta init
assert_contains "$TA_RC $TA_ERR" "brew install age" "a missing age-keygen gets an install command"
pass "init stores one age key in the keychain and prints only the public key"

# AC2: 키와 sops 없이 읽고, 암호문도 보이지 않는다.
ta_new list
export HM_TEST_ACCOUNTS_SOPS="$TEST_TMP/none" HM_TEST_ACCOUNTS_SECURITY=/usr/bin/false
ta list --file "$TA_VAULT"
assert_eq 0 "$TA_RC" "list works without a key"
assert_contains "$TA_OUT" "$(printf 'staging/shop/manager\tmanager@example.com\t주문 관리 권한')" "list shows name, username and note"
[[ "$TA_OUT" != *"ENC["* ]] || fail "list must not print ciphertext"
ta show staging/shop/manager --file "$TA_VAULT"
assert_eq 0 "$TA_RC" "show works without a key"
assert_contains "$TA_OUT" "login_url: https://shop.example.com/login" "show prints how to log in"
assert_contains "$TA_OUT" "manager@example.com" "show prints the username"
[[ "$TA_OUT" != *"ENC["* ]] || fail "show must not print ciphertext"
ta show staging/shop/nobody --file "$TA_VAULT"
assert_eq 1 "$TA_RC" "show fails for an unknown name"
export HM_TEST_ACCOUNTS_SOPS="$TA_FIX/bin/sops" HM_TEST_ACCOUNTS_SECURITY="$TA_FIX/bin/security"
pass "list and show print public fields without a key"

# Windows 에는 fcntl 이 없고 파이프 출력이 UTF-8 이 아닐 수 있다. 읽기 명령은 되고, 파일을 고치는 명령은 안내하고 멈춘다.
# Ubuntu 의 python3 는 fcntl 이 내장 모듈이라 같은 이름의 가짜 파일로 가려지지 않는다. 시작할 때 import 를 막는다.
ta_new windows
mkdir -p "$TEST_TMP/no-fcntl"
echo 'import sys; sys.modules["fcntl"] = None' >"$TEST_TMP/no-fcntl/sitecustomize.py"
PYTHONPATH="$TEST_TMP/no-fcntl" python3 -c 'import fcntl' 2>/dev/null && fail "fcntl must be hidden for the Windows cases"
ta_win() { PYTHONPATH="$TEST_TMP/no-fcntl" PYTHONIOENCODING=cp1252 HM_TEST_ACCOUNTS_PLATFORM=win32 ta "$@"; }
ta_win init
assert_eq "1 " "$TA_RC $TA_OUT" "init stops on Windows"
assert_contains "$TA_ERR" "지원하지 않는다" "init names the unsupported platform on Windows"
ta_win list --file "$TA_VAULT"
assert_eq 0 "$TA_RC" "list works on Windows"
assert_contains "$TA_OUT" "주문 관리 권한" "list prints Korean notes on Windows"
ta_win show staging/shop/manager --file "$TA_VAULT"
assert_eq 0 "$TA_RC" "show works on Windows"
ta_win check --file "$TA_FIX/plaintext/accounts.json"
assert_eq 1 "$TA_RC" "check fails for a plaintext password on Windows"
assert_contains "$TA_OUT" "암호화되지 않은 비밀번호" "check finds plaintext passwords on Windows"
ta_win login staging/shop/manager --file "$TA_VAULT"
assert_eq "1 failed" "$TA_RC $(jq -r .status <<<"$TA_OUT")" "login fails with a result line on Windows"
ta_win member add alice "$TA_BOB" --file "$TA_DIR/new/accounts.json"
assert_eq 1 "$TA_RC" "member add stops on Windows"
assert_contains "$TA_ERR" "지원하지 않는다" "member add names the unsupported platform"
assert_not_file "$TA_DIR/new/members.json" "member add writes nothing on Windows"
[[ ! -e "$TA_DIR/new" ]] || fail "member add must not create the vault folder on Windows"
pass "without fcntl, reading works and changing commands stop with a notice"

# AC3: 숨김 입력과 클립보드 등록·수정, 거부할 때 파일 무변경.
ta_seed set
assert_eq "" "$(<"$FAKE_TA_DIR/clip")" "the clipboard is cleared after set"
ta_tty "$TA_NEWPW"$'\n'"$TA_NEWPW" set staging/shop/viewer --username viewer --file "$TA_FILE"
assert_eq 0 "$TA_RC" "a hidden prompt registers an account"
assert_eq "2" "$(jq '.accounts | length' "$TA_FILE")" "two accounts are stored"
assert_eq "0" "$(jq -r '.accounts[].password' "$TA_FILE" | grep -vc '^ENC\[' || true)" "every password is encrypted"
: >"$FAKE_TA_DIR/calls.log"
ta set staging/shop/viewer --note "조회만" --file "$TA_FILE"
assert_eq "0 조회만" "$TA_RC $(jq -r '.accounts["staging/shop/viewer"].note' "$TA_FILE")" "metadata changes without asking for a password"
ta_sum >"$TEST_TMP/before"
ta_same() { assert_eq "$(<"$TEST_TMP/before")" "$(ta_sum)" "$1 leaves the vault as it was"; }
ta set staging/shop/viewer --password --file "$TA_FILE"
assert_contains "$TA_RC $TA_ERR" "자기 터미널에서 직접 실행" "no terminal means no password prompt"
ta_same "a set without a terminal"
ta_tty "$TA_NEWPW"$'\n'"different" set staging/shop/viewer --password --file "$TA_FILE"
assert_eq 1 "$TA_RC" "two different entries are refused"
ta_same "a mismatched entry"
ta_tty $'\n' set staging/shop/viewer --password --file "$TA_FILE"
assert_eq 1 "$TA_RC" "an empty password is refused"
ta_same "an empty password"
ta_clip "$TA_PW"$'\nsecond line'
ta set staging/shop/viewer --clipboard --file "$TA_FILE"
assert_eq "1 " "$TA_RC $(<"$FAKE_TA_DIR/clip")" "a multi-line clipboard is refused and cleared"
ta_same "a refused clipboard"
ta_clip "$TA_PW"
FAKE_TA_SOPS_FAIL="set" ta set staging/shop/viewer --clipboard --file "$TA_FILE"
assert_eq "1 " "$TA_RC $(<"$FAKE_TA_DIR/clip")" "the clipboard is cleared when sops fails"
ta_same "a failed sops set"
ta_clip "$TA_PW"
ta set qa/shop/manager --clipboard --username u --file "$TA_FILE"
assert_contains "$TA_RC $TA_ERR" "허용되지 않은 환경" "an environment outside the list is refused"
ta_same "a refused environment"
ta set staging/shop/viewer --login-url http://shop.example.com/login --file "$TA_FILE"
assert_eq 1 "$TA_RC" "a plain http login URL is refused"
ta set staging/shop/viewer --login-url https://user:x@shop.example.com/login --file "$TA_FILE"
assert_eq 1 "$TA_RC" "a login URL with credentials is refused"
ta_same "a refused login URL"
ta set staging/shop/viewer --password "$TA_NEWPW" --file "$TA_FILE"
assert_eq 2 "$TA_RC" "a password given as an argument is a usage error"
ta set staging/shop/viewer --file "$TA_FILE"
assert_eq 2 "$TA_RC" "a set without changes is a usage error"
ta set staging/shop --username u --file "$TA_FILE"
assert_eq 2 "$TA_RC" "a name without a role is a usage error"
ta_same "usage errors"
[[ -z "$(find "$TA_DIR/vault" -name '.work-*')" ]] || fail "no working copy is left behind"
pass "set takes passwords only from a hidden prompt or the clipboard and changes nothing on refusal"

# AC4·AC5: 사용자 명령 어댑터. open 에는 비밀번호가 없고, origin 이 다르면 복호화하지 않는다.
ta_seed login
export HM_TEST_ACCOUNTS_BROWSER_CMD="$TA_FIX/bin/browser-cmd"
ta_browser() { printf '%s' "$1" >"$FAKE_TA_DIR/browser.json"; : >"$FAKE_TA_DIR/calls.log"; : >"$FAKE_TA_DIR/requests.log"; }
ta_login() { ta login "${1:-staging/shop/manager}" --file "$TA_FILE"; }
ta_result() { jq -r '"\(.status) \(.reason)"' <<<"$TA_OUT"; }
TA_READY='"open":{"status":"ready","origin":"https://shop.example.com"}'
ta_browser "{$TA_READY,\"submit\":{\"status\":\"success\"}}"
ta_login
assert_eq '0 {"status": "success", "account": "staging/shop/manager", "reason": ""}' "$TA_RC $TA_OUT" "a login prints one JSON line"
assert_eq "open false" "$(jq -r 'select(.action=="open") | "\(.action) \(has("password"))"' "$FAKE_TA_DIR/requests.log")" "open carries no password"
assert_eq "manager@example.com $(python3 -c 'import sys; print(len(sys.argv[1]))' "$TA_PW")" \
  "$(jq -r 'select(.action=="submit") | "\(.username) \(.password)"' "$FAKE_TA_DIR/requests.log")" "submit carries the username and the whole password"
ta_browser "{$TA_READY,\"submit\":{\"status\":\"failed\",\"reason\":\"login_rejected\"}}"
ta_login
assert_eq "1 failed login_rejected" "$TA_RC $(ta_result)" "a rejected login is a failure"
ta_browser "{$TA_READY,\"submit\":{\"status\":\"handoff\",\"reason\":\"mfa_required\"}}"
ta_login
assert_eq "3 handoff mfa_required" "$TA_RC $(ta_result)" "MFA after submit is handed to the user"
ta_browser "{$TA_READY,\"submit\":{\"status\":\"failed\",\"reason\":\"typed Marker7\"}}"
ta_login
assert_eq "1 failed browser_failed" "$TA_RC $(ta_result)" "an unknown reason becomes a fixed code"
ta_browser "{$TA_READY,\"submit\":\"not json Marker7\"}"
ta_login
assert_eq "1 failed browser_failed" "$TA_RC $(ta_result)" "a broken answer becomes a fixed code"
ta_browser '{"open":{"status":"handoff","reason":"captcha_required","origin":"https://shop.example.com"}}'
ta_login
assert_eq "3 handoff captcha_required 0" "$TA_RC $(ta_result) $(ta_decrypts)" "a CAPTCHA on open is handed over before decryption"
for origin in http://shop.example.com https://evil.example.com https://shop.example.com:8443 https://shop.example.com.evil.test ""; do
  ta_browser "{\"open\":{\"status\":\"ready\",\"origin\":\"$origin\"},\"submit\":{\"status\":\"success\"}}"
  ta_login
  assert_eq "1 failed origin_mismatch 0" "$TA_RC $(ta_result) $(ta_decrypts)" "origin '$origin' stops before decryption"
done
ta_browser "{\"open\":{\"status\":\"ready\"},\"submit\":{\"status\":\"success\"}}"
ta_login
assert_eq "1 failed browser_failed 0" "$TA_RC $(ta_result) $(ta_decrypts)" "a missing origin stops before decryption"
ta_browser "{$TA_READY,\"submit\":{\"status\":\"success\"}}"
ta_login qa/shop/manager
assert_eq "1 failed environment_not_allowed 0 " "$TA_RC $(ta_result) $(ta_decrypts) $(ta_calls browser-cmd)" "an environment outside the list never opens a browser"
ta_login staging/shop/nobody
assert_eq "1 failed account_not_found" "$TA_RC $(ta_result)" "an unknown account is a failure"
ta_login staging/shop
assert_eq 2 "$TA_RC" "a malformed name is a usage error"
FAKE_TA_SOPS_FAIL=decrypt ta_login
assert_eq "1 failed decrypt_failed" "$TA_RC $(ta_result)" "a decryption failure is a fixed code"
# 로그인 URL 을 손으로 바꾸면 MAC 이 맞지 않아 비밀번호가 나오지 않는다.
cp "$TA_FILE" "$TEST_TMP/good.json"
sed 's#https://shop.example.com/login#https://evil.example.com/login#' "$TEST_TMP/good.json" >"$TA_FILE"
ta_browser '{"open":{"status":"ready","origin":"https://evil.example.com"},"submit":{"status":"success"}}'
ta_login
assert_eq "1 failed decrypt_failed open" "$TA_RC $(ta_result) $(jq -r .action "$FAKE_TA_DIR/requests.log")" "a tampered login URL never receives the password"
cp "$TEST_TMP/good.json" "$TA_FILE"
# sops MAC 은 이어 붙인 값만 보므로, 값의 경계를 옮기거나 키 이름을 바꾼 파일은 복호화된다. 그래도 비밀번호가 나가지 않고
# check 가 알리며, set 이 바뀐 구조를 정상으로 다시 저장하지 않는다.
ta_moved() { # label boundary|swap origin
  cp "$TA_FILE" "$TEST_TMP/good.json"
  python3 -I - "$TA_FILE" "$2" <<'PY'
import json, sys
path, edit = sys.argv[1:]
doc = json.load(open(path, encoding="utf-8"))
s = doc["services"]["staging/shop"]
if edit == "boundary":
    items = [(k, v) for k, v in s.items() if k != "login_url"]
    at = list(s).index("login_url")
    items[at:at] = [("login_url", "https://shop.example.co"), ("x", "m/login")]
else:
    names = {"login_url": "success_url", "success_url": "login_url"}
    items = [(names.get(k, k), v) for k, v in s.items()]
doc["services"]["staging/shop"] = dict(items)
json.dump(doc, open(path, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
PY
  ta_browser "{\"open\":{\"status\":\"ready\",\"origin\":\"$3\"},\"submit\":{\"status\":\"success\"}}"
  ta_login
  assert_eq "1 failed vault_invalid open" "$TA_RC $(ta_result) $(jq -r .action "$FAKE_TA_DIR/requests.log")" "$1: the password is not sent"
  ta check --file "$TA_FILE"
  assert_contains "$TA_RC $TA_OUT" "1 실패: 계정 파일의 구조가" "$1: check reports it"
  ta_sum >"$TEST_TMP/before"
  ta set staging/shop/manager --note "덮어쓰기" --file "$TA_FILE"
  assert_contains "$TA_RC $TA_ERR" "1 계정 파일의 구조가" "$1: set does not accept it"
  ta_same "$1: a refused set"
  cp "$TEST_TMP/good.json" "$TA_FILE"
}
ta_moved "a moved value boundary" boundary https://shop.example.co
ta_moved "swapped key names" swap https://shop.example.com
unset HM_TEST_ACCOUNTS_BROWSER_CMD
pass "login through a user command returns a fixed result and checks the origin before decrypting"

# AC4·AC5: ego lite 어댑터. 실제 test-accounts-ego.js 를 가짜 페이지 위에서 돌린다.
ta_page() { printf '%s' "$1" >"$FAKE_TA_DIR/page.json"; rm -f "$FAKE_TA_DIR"/ego-*; : >"$FAKE_TA_DIR/calls.log"; }
ta_final() { jq -r '"\(.pw) \(.spaces | tojson)"' "$FAKE_TA_DIR/ego-final.json"; }
TA_PWLEN="$(node -e 'console.log(process.argv[1].length)' "$TA_PW")"
ta_page '{"autofill":"someone-else"}'
ta_login
assert_eq "0 success " "$TA_RC $(ta_result)" "ego lite logs in"
assert_contains "$(<"$FAKE_TA_DIR/ego-events.log")" "click #go pw=$TA_PWLEN user=manager@example.com" "autofilled fields are replaced, not appended"
assert_eq '0 {"test-account staging/shop/manager":"agent"}' "$(ta_final)" "a logged-in tab stays open for the agent without the password"
assert_eq "nodejs" "$(ta_calls ego-browser | sort -u)" "the script travels on stdin only"
ta_login
assert_eq "0 success " "$TA_RC $(ta_result)" "logging in again replaces the previous tab"
ta_ego() { # page expected-result expected-final description
  ta_page "$1"
  ta_login
  assert_eq "$2" "$TA_RC $(ta_result)" "$4"
  assert_eq "$3" "$(ta_final)" "$4: final page"
}
ta_ego '{"afterSubmit":"login"}' "1 failed login_rejected" "0 {}" "a rejected login clears the password field"
ta_ego '{"clickFails":true}' "1 failed submit_failed" "0 {}" "a failed click clears the password field"
ta_ego '{"maxLength":3}' "1 failed fill_mismatch" "0 {}" "a truncated password is not submitted"
[[ "$(<"$FAKE_TA_DIR/ego-events.log")" != *click* ]] || fail "a truncated password must not be submitted"
ta_ego '{"afterSubmit":"mfa"}' "3 handoff mfa_required" '0 {"test-account staging/shop/manager":"agentDelegatedToUser"}' "MFA hands the tab to the user"
ta_login
assert_eq "1 failed browser_busy" "$TA_RC $(ta_result)" "a tab the user holds is left alone"
ta_ego '{"afterSubmit":"captcha"}' "3 handoff captcha_required" '0 {"test-account staging/shop/manager":"agentDelegatedToUser"}' "a CAPTCHA hands the tab to the user"
ta_ego '{"pwType":"text"}' "1 failed login_form_not_found" "0 {}" "a visible text field is not a password field"
ta_ego '{"screen":"none"}' "1 failed login_form_not_found" "0 {}" "a page without the form is a failure"
assert_eq 0 "$(ta_decrypts)" "a page without the form is found before decryption"
ta_ego '{"screen":"home","landing":"https://shop.example.com/home"}' "1 failed already_logged_in" "0 {}" "an existing session is not a success"
ta_ego '{"landing":"https://evil.example.com/login"}' "1 failed origin_mismatch" "0 {}" "a redirect to another origin stops"
assert_eq 0 "$(ta_decrypts)" "a redirect stops before decryption"
ta_ego '{"originAtSubmit":"https://evil.example.com/login"}' "1 failed origin_mismatch" "0 {}" "an origin that changes after open gets nothing"
[[ "$(<"$FAKE_TA_DIR/ego-events.log")" != *event* ]] || fail "nothing is typed after the origin changed"
ta_page '{}'
FAKE_TA_SOPS_FAIL=decrypt ta_login
assert_eq "1 failed decrypt_failed 0 {}" "$TA_RC $(ta_result) $(ta_final)" "a decryption failure closes the tab"
HM_TEST_ACCOUNTS_EGO="$TEST_TMP/none" ta_login
assert_eq "1 failed browser_missing" "$TA_RC $(ta_result)" "a missing browser is a fixed code"
HM_TEST_ACCOUNTS_PLATFORM=linux ta_login
assert_eq "1 failed unsupported_platform" "$TA_RC $(ta_result)" "login is macOS only"
pass "login through ego lite fills, verifies and clears the password field"

# AC6: 운영 환경 이름은 옵션으로도, 손으로 고친 파일로도 쓸 수 없다.
ta_seed production
ta_sum >"$TEST_TMP/before"
for env in prod production live PROD Live " prod " "Production "; do
  ta_clip "$TA_PW"
  ta set "$env/shop/manager" --allow-env --clipboard --username u --file "$TA_FILE"
  assert_contains "$TA_RC $TA_ERR" "1 운영 환경" "'$env' cannot be allowed"
done
ta_same "a production name"
jq '.allowed_environments += [" Prod"]' "$TA_FILE" >"$TEST_TMP/hand.json" && cp "$TEST_TMP/hand.json" "$TA_FILE"
ta set staging/shop/manager --note x --file "$TA_FILE"
assert_contains "$TA_RC $TA_ERR" "1 운영 환경" "set refuses a hand-edited list"
ta_login
assert_eq "1 failed environment_not_allowed" "$TA_RC $(ta_result)" "login refuses a hand-edited list"
ta check --file "$TA_FILE"
assert_contains "$TA_RC $TA_OUT" "운영 환경" "check reports a hand-edited list"
pass "production environments are refused everywhere"

# AC7: 추가는 updatekeys, 제거는 updatekeys 뒤 rotate. 중간에 실패하면 세 파일이 그대로다.
ta_seed member
ta_steps() { ta_calls sops | sed 's/^--config [^ ]* //' | cut -d' ' -f1 | paste -sd' ' -; }
ta member add bob "$TA_BOB" --file "$TA_FILE"
assert_eq "0 updatekeys" "$TA_RC $(ta_steps)" "member add runs updatekeys"
assert_contains "$(<"$TA_DIR/vault/.sops.yaml")" "$TA_BOB" ".sops.yaml follows members.json"
ta member add carol "$TA_BOB" --file "$TA_FILE"
assert_eq 1 "$TA_RC" "one key has one alias"
ta member add bob "$TA_PUB" --file "$TA_FILE"
assert_eq 1 "$TA_RC" "an alias keeps its key"
ta member add dave AGE-SECRET-KEY-1SOMEONE --file "$TA_FILE"
assert_eq 2 "$TA_RC" "a private key is not a public key"
ta_sum >"$TEST_TMP/before"
for step in updatekeys rotate; do
  FAKE_TA_SOPS_FAIL="$step" ta member remove bob --file "$TA_FILE"
  assert_eq 1 "$TA_RC" "a failed $step fails the removal"
  ta_same "a failed $step"
done
# 파일을 바꾸는 도중의 실패도 되돌린다.
python3 -B - "$TA_PY" "$TA_DIR/vault" <<'PY' || fail "a failed swap restores every file"
import importlib.util, os, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("ta", sys.argv[1])
ta = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ta)
vault = Path(sys.argv[2])
before = {p.name: p.read_bytes() for p in vault.iterdir()}
real, count = os.replace, []
def broken(a, b):
    count.append(b)
    if len(count) == 2:
        raise OSError("disk full")
    real(a, b)
ta.os.replace = broken
try:
    with ta.staged(vault / "accounts.json") as copy:
        for name in before:
            copy.with_name(name).write_bytes(b"changed")
except OSError:
    pass
else:
    sys.exit("no error")
assert len(count) == 2
assert before == {p.name: p.read_bytes() for p in vault.iterdir()}
PY
: >"$FAKE_TA_DIR/calls.log"
ta member remove bob --file "$TA_FILE"
assert_eq "0 updatekeys rotate" "$TA_RC $(ta_steps)" "member remove runs updatekeys then rotate"
assert_contains "$TA_OUT" "- staging/shop/manager" "removal lists the accounts the member could read"
assert_contains "$TA_OUT" "비밀번호를 바꿔야 한다" "removal says the passwords must change"
ta member remove nobody --file "$TA_FILE"
assert_contains "$TA_RC $TA_ERR" "1 등록되지 않은 별칭" "an unknown alias is refused"
ta member remove alice --file "$TA_FILE"
assert_contains "$TA_RC $TA_ERR" "1 마지막 팀원" "the last member stays"
pass "member add and remove rekey the vault or leave it untouched"

# AC8: 원인마다 문구를 내고 실패한다. 도구가 없어도 평문 검사는 한다.
ta_seed check
ta check --file "$TA_FILE"
assert_eq "0 정상: 계정 1개, 팀원 1명" "$TA_RC $TA_OUT" "a good vault passes"
ta_check() { ta check --file "$TA_FILE"; assert_contains "$TA_RC $TA_OUT" "$1" "$2"; assert_eq 1 "$TA_RC" "$2"; }
HM_TEST_ACCOUNTS_SOPS="$TEST_TMP/none" ta_check "brew install sops" "a missing sops is reported"
FAKE_TA_SECURITY=locked ta_check "키체인을 읽지 못함" "a locked keychain is reported"
FAKE_TA_SOPS_FAIL=decrypt ta_check "복호화 실패" "a decryption failure is reported"
mv "$FAKE_TA_DIR/key" "$FAKE_TA_DIR/key.away"
ta_check "키체인에 내 키가 없음" "a missing key is reported"
mv "$FAKE_TA_DIR/key.away" "$FAKE_TA_DIR/key"
cp "$TA_DIR/vault/members.json" "$TEST_TMP/members.json"
jq --arg k "$TA_BOB" '.members.bob = $k' "$TEST_TMP/members.json" >"$TA_DIR/vault/members.json"
ta_check "members.json 이 다름" "a recipient mismatch is reported"
cp "$TEST_TMP/members.json" "$TA_DIR/vault/members.json"
jq --arg p "$TA_PW" '.accounts["staging/shop/manager"].password = $p' "$TA_FILE" >"$TEST_TMP/plain.json" && cp "$TEST_TMP/plain.json" "$TA_FILE"
HM_TEST_ACCOUNTS_SOPS="$TEST_TMP/none" HM_TEST_ACCOUNTS_PLATFORM=linux \
  ta_check "암호화되지 않은 비밀번호: accounts > staging/shop/manager" "a plaintext password is found without any tool"
ta check --file "$TA_FIX/plaintext/accounts.json"
[[ "$TA_RC" == 1 && "$TA_OUT" != *not-a-real-password* ]] || fail "check never prints the plaintext value"
rm "$TA_FILE" "$TEST_TMP/plain.json"
pass "check names each problem without printing a password"

# AC12: --file → 설정 → 상위 폴더 탐색 → (만드는 명령만) 저장소 루트.
ta_new where
make_repo "$TA_DIR/repo"
mkdir -p "$TA_DIR/repo/deep/er" "$TA_DIR/repo/.ai-harness/test-accounts" "$TA_DIR/other"
jq '.accounts = {"staging/up/a": {username: "up"}}' "$TA_VAULT" >"$TA_DIR/repo/.ai-harness/test-accounts/accounts.json"
jq '.accounts = {"staging/conf/a": {username: "conf"}}' "$TA_VAULT" >"$TA_DIR/other/accounts.json"
ta_in() { TA_NAMES="$(cd "$TA_DIR/repo/deep/er" && HARNESS_METRICS_DIR="$TA_DIR/data" python3 "$TA_PY" list "$@" | cut -f1)"; }
ta_in
assert_eq "staging/up/a" "$TA_NAMES" "the vault is found from a subfolder"
mkdir -p "$TA_DIR/data"
printf 'HM_TEST_ACCOUNTS_FILE="%s"  # 공용\n' "$TA_DIR/other/accounts.json" >"$TA_DIR/data/config"
ta_in
assert_eq "staging/conf/a" "$TA_NAMES" "the config file wins over the search"
ta_in --file "$TA_VAULT"
assert_eq "staging/shop/manager staging/shop/viewer" "$(paste -sd' ' - <<<"$TA_NAMES")" "--file wins over the config file"
make_repo "$TA_DIR/fresh"
mkdir -p "$TA_DIR/fresh/sub"
(cd "$TA_DIR/fresh/sub" && HARNESS_METRICS_DIR="$TA_DIR/none" python3 "$TA_PY" member add bob "$TA_BOB" >/dev/null) || fail "the first member needs no account file"
assert_file "$TA_DIR/fresh/.ai-harness/test-accounts/members.json"
assert_contains "$(<"$TA_DIR/fresh/.ai-harness/test-accounts/.sops.yaml")" "encrypted_regex: '^password\$'" "only passwords are encrypted"
pass "the vault path follows --file, config, parent folders, then the repository root"

# #1383: members.json 이 없거나 옛것인 채 member add 하면 updatekeys 가 기존 팀원을 수신자에서 뺀다.
ta_seed lost-members
cp -R "$TA_DIR/vault" "$TA_DIR/good"
ta_restore() { rm -rf "${TA_DIR:?}/vault"; cp -R "$TA_DIR/good" "$TA_DIR/vault"; }
ta_refused() { # key description expected-stderr...
  local key="$1" what="$2" want
  shift 2
  ta_sum >"$TEST_TMP/before"
  ta member add newcomer "$key" --file "$TA_FILE"
  assert_eq 1 "$TA_RC" "$what: member add is refused"
  for want in "$@"; do assert_contains "$TA_ERR" "$want" "$what: the refusal says what to do"; done
  ta_same "$what"
}
rm "$TA_DIR/vault/members.json"
ta_refused "$TA_BOB" "a deleted members.json" "members.json" "Git"
ta_restore
ta member add bob "$TA_BOB" --file "$TA_FILE"
assert_eq 0 "$TA_RC" "bob joins"
jq 'del(.members.bob)' "$TA_DIR/vault/members.json" >"$TEST_TMP/stale.json" && cp "$TEST_TMP/stale.json" "$TA_DIR/vault/members.json"
TA_CAROL="age1$(printf 'p%.0s' {1..58})"
ta_refused "$TA_CAROL" "a members.json without bob" "members.json" "Git"
ta_restore
jq '.sops.pgp = [{"fp": "x"}]' "$TA_FILE" >"$TEST_TMP/pgp.json" && cp "$TEST_TMP/pgp.json" "$TA_FILE"
ta_refused "$TA_BOB" "unreadable recipients" "check"
ta_restore
jq --arg k "$TA_BOB" '.members.bob = $k' "$TA_DIR/good/members.json" >"$TA_DIR/vault/members.json"
ta check --file "$TA_FILE"
assert_contains "$(grep 'members.json 이 다름' <<<"$TA_OUT")" "Git" "the recipient mismatch says how to go back"
ta_restore
ta member add bob "$TA_BOB" --file "$TA_FILE"
assert_eq "0 $(printf '%s\n' "$TA_PUB" "$TA_BOB" | sort | paste -sd' ' -)" "$TA_RC $(jq -r '.sops.age[].recipient' "$TA_FILE" | sort | paste -sd' ' -)" "with members.json back, the same add keeps the old member"
pass "member add never drops a current recipient"

# #1383: 비밀번호를 넣는 동안 다른 실행이 저장해도, 저장할 내용은 잠근 뒤 읽은 금고로 정한다.
# 래퍼 clip-read 가 바깥 실행의 비밀번호를 낸 뒤 안쪽 실행을 끝까지 돌려 순서를 고정한다.
TA_RACE="$TEST_TMP/clip-race"
ta_race() { # inner-args... (바로 다음 --clipboard 실행의 입력 중에 돌 명령)
  # shellcheck disable=SC2016 # $FAKE_TA_DIR 은 래퍼가 돌 때 펼친다
  {
    printf '#!/usr/bin/env bash\n'
    printf '%q\n' "$TA_FIX/bin/clip-read"
    printf '[[ ! -f "$FAKE_TA_DIR/clip.inner" ]] || cp "$FAKE_TA_DIR/clip.inner" "$FAKE_TA_DIR/clip"\n'
    printf 'rc=0\nTMPDIR=%q HM_TEST_ACCOUNTS_CLIP_READ=%q python3 %q' "$TA_DIR/tmp" "$TA_FIX/bin/clip-read" "$TA_PY"
    printf ' %q' "$@" --file "$TA_FILE"
    printf ' >>%q 2>&1 </dev/null || rc=$?\n' "$TA_ALL"
    printf 'echo "$rc" >"$FAKE_TA_DIR/inner-rc"\n'
    printf 'cp -R %q "$FAKE_TA_DIR/after-inner"\n' "$TA_DIR/vault"
  } >"$TA_RACE"
  chmod +x "$TA_RACE"
  export HM_TEST_ACCOUNTS_CLIP_READ="$TA_RACE"
}
ta_outer() { # outer-args...
  ta_clip "$TA_PW"
  ta set "$@" --clipboard --file "$TA_FILE"
  export HM_TEST_ACCOUNTS_CLIP_READ="$TA_FIX/bin/clip-read" # 다음 seed 가 이 래퍼를 돌리지 않게
  assert_eq 0 "$(cat "$FAKE_TA_DIR/inner-rc" 2>/dev/null)" "the inner run saved while the outer one waited for its password"
}
ta_envs() { jq -r '.allowed_environments | sort | join(" ")' "$TA_FILE"; }
ta_accounts() { jq -r '.accounts | keys | join(" ")' "$TA_FILE"; }

ta_seed race-envs
ta_race set dev/shop/viewer --clipboard --allow-env --username inner
ta_outer qa/shop/viewer --allow-env --username outer
assert_eq "0 " "$TA_RC $TA_ERR" "two new environments: the outer run saves"
assert_eq "dev qa staging" "$(ta_envs)" "two new environments are both allowed once"
assert_eq "dev/shop/viewer qa/shop/viewer staging/shop/manager" "$(ta_accounts)" "two new environments: every account stays"
ta check --file "$TA_FILE"
assert_eq 0 "$TA_RC" "two new environments leave a good vault"

ta_seed race-env-same
ta_race set qa/shop/admin --clipboard --allow-env --username inner
ta_outer qa/shop/viewer --allow-env --username outer
assert_eq "0 " "$TA_RC $TA_ERR" "one new environment: the outer run saves"
assert_eq "qa staging" "$(ta_envs)" "one new environment is listed once"
assert_eq "qa/shop/admin qa/shop/viewer staging/shop/manager" "$(ta_accounts)" "one new environment: both accounts stay"

ta_seed race-account
ta_race set staging/shop/viewer --clipboard --username inner
printf '%s' "$TA_NEWPW" >"$FAKE_TA_DIR/clip.inner"
ta_outer staging/shop/viewer --username outer
assert_eq 1 "$TA_RC" "an account that appeared during the password entry is not overwritten"
assert_eq "" "$(diff -r "$FAKE_TA_DIR/after-inner" "$TA_DIR/vault" 2>&1)" "the inner account stays as it was saved"

ta_seed race-fields
ta_race set staging/shop/manager --submit-selector '#inner-go'
ta_outer staging/shop/manager --password-selector '#outer-pw'
assert_eq "0 " "$TA_RC $TA_ERR" "two service fields: the outer run saves"
assert_eq "#inner-go #outer-pw" "$(jq -r '.services["staging/shop"] | "\(.submit_selector) \(.password_selector)"' "$TA_FILE")" "both service fields are kept"

# 계정 파일이 아직 없을 때. 팀원 alice 만 있는 금고에서 시작한다.
ta_first() { # name
  ta_new "$1"
  ta init
  ta member add alice "$TA_OUT" --file "$TA_FILE"
  assert_eq 0 "$TA_RC" "first set: seed member"
  assert_not_file "$TA_FILE" "first set: no account file yet"
}
ta_first race-first
ta_race set staging/shop/inner --clipboard --allow-env --username inner
ta_outer staging/shop/outer --allow-env --username outer
assert_eq "0 " "$TA_RC $TA_ERR" "two first sets: the outer run saves"
assert_eq "staging/shop/inner staging/shop/outer" "$(ta_accounts)" "two first sets keep both accounts"

ta_first race-first-member
ta_race member add bob "$TA_BOB"
ta_outer staging/shop/outer --allow-env --username outer
assert_eq "0 " "$TA_RC $TA_ERR" "a member added during the first set: the set saves"
assert_eq "alice bob" "$(jq -r '.members | keys | join(" ")' "$TA_DIR/vault/members.json")" "the added member stays in members.json"
assert_eq "$(printf '%s\n' "$TA_PUB" "$TA_BOB" | sort | paste -sd' ' -)" "$(jq -r '.sops.age[].recipient' "$TA_FILE" | sort | paste -sd' ' -)" "the added member can open the new file"
pass "set decides what to write from the vault it reads under the lock"

# #1383: submit 도중 ego-browser 가 죽으면 비밀번호가 든 탭이 남는다. close 를 한 번 더 부른다.
ta_seed ego-crash
TA_CRASHED='1 {"status": "failed", "account": "staging/shop/manager", "reason": "browser_failed"}'
TA_CALLS3="request open password=false,request submit password=true,request close password=false"
ta_requests() { grep '^request ' "$FAKE_TA_DIR/ego-events.log" | paste -sd, -; }
ta_page '{"clickKills":true}'
ta_login
assert_eq "$TA_CRASHED" "$TA_RC $TA_OUT" "a killed ego-browser is a fixed result"
assert_eq "0 {}" "$(ta_final)" "the tab is closed after ego-browser died"
assert_eq "$TA_CALLS3" "$(ta_requests)" "open, submit, then one close without the password"
assert_eq 3 "$(ta_calls ego-browser | grep -c .)" "ego-browser runs three times"

ta_page '{"clickKills":true,"closeFails":true}'
ta_login
assert_eq "$TA_CRASHED" "$TA_RC $TA_OUT" "a failed close does not change the result"
assert_eq "$TA_CALLS3" "$(ta_requests)" "a failed close is tried once"
assert_eq 3 "$(ta_calls ego-browser | grep -c .)" "a failed close: ego-browser runs three times"
assert_contains "$TA_ERR" "탭" "a failed close warns that the tab may remain"
pass "a submit that loses the browser closes the tab or says it may remain"

# AC9: 위의 모든 성공·실패 경로가 끝난 뒤, 출력·인자 기록·남은 파일에 표식이 없다(가짜 도구는 stderr 로 흘렸다).
for log in "$TA_ALL" "$TEST_TMP"/*/fake/calls.log "$TEST_TMP"/*/fake/requests.log "$TEST_TMP"/*/fake/ego-*; do
  [[ -s "$log" ]] || continue
  if grep -qE 'Marker[78]|KEYMARKER9' "$log"; then fail "a secret leaked into ${log#"$TEST_TMP"/}"; fi
done
[[ -s "$TA_ALL" ]] || fail "outputs were collected"
TA_LEFT="$(grep -rlE 'Marker[78]|KEYMARKER9' "$TEST_TMP"/*/vault "$TEST_TMP"/*/tmp || true)"
assert_eq "" "$TA_LEFT" "no secret is left in the vault or temp folders"
assert_eq "" "$(find "$TEST_TMP"/*/tmp -type f)" "no temp file is left"
pass "no password or private key in output, arguments or leftover files"

# AC10: 실물 sops·age 왕복. CI 에는 도구가 없어 건너뛰고, 건너뛴 사실을 낸다.
if command -v sops >/dev/null && command -v age-keygen >/dev/null; then
  ta_new real
  unset HM_TEST_ACCOUNTS_SOPS HM_TEST_ACCOUNTS_AGE_KEYGEN
  real_key() { age-keygen 2>/dev/null | grep '^AGE-SECRET-KEY-'; }
  TA_ALICE="$(real_key)"
  TA_BOBKEY="$(real_key)"
  real_as() { printf '%s' "$1" >"$FAKE_TA_DIR/key"; }
  real_as "$TA_BOBKEY"
  ta init
  assert_eq 0 "$TA_RC" "real age-keygen gives bob's public key"
  TA_BOBPUB="$TA_OUT"
  real_as "$TA_ALICE"
  ta init
  ta member add alice "$TA_OUT" --file "$TA_FILE"
  ta member add bob "$TA_BOBPUB" --file "$TA_FILE"
  ta_clip "$TA_PW"
  ta set staging/shop/manager --clipboard --allow-env --username manager "${TA_SERVICE[@]}" --file "$TA_FILE"
  assert_eq "0 " "$TA_RC $TA_ERR" "real sops registers an account"
  ta set staging/shop/manager --note "바꾼 메모" --file "$TA_FILE"
  assert_eq "0 바꾼 메모" "$TA_RC $(jq -r '.accounts[].note' "$TA_FILE")" "real sops changes a note"
  [[ "$(<"$TA_FILE")" != *Marker7* ]] || fail "the real file holds no plaintext"
  real_as "$TA_BOBKEY"
  ta check --file "$TA_FILE"
  assert_eq "0 정상: 계정 1개, 팀원 2명" "$TA_RC $TA_OUT" "bob can open the real file"
  # #1383: members.json 을 잃은 채 추가해도 실물 updatekeys 가 alice 를 빼지 않는다.
  cp -R "$TA_DIR/vault" "$TA_DIR/good"
  rm "$TA_DIR/vault/members.json"
  ta_sum >"$TEST_TMP/before"
  ta member add bob "$TA_BOBPUB" --file "$TA_FILE"
  assert_eq 1 "$TA_RC" "real sops: a deleted members.json refuses member add"
  ta_same "real sops: a deleted members.json"
  ta_restore
  export HM_TEST_ACCOUNTS_BROWSER_CMD="$TA_FIX/bin/browser-cmd"
  ta_browser "{$TA_READY,\"submit\":{\"status\":\"success\"}}"
  ta_login
  assert_eq "0 success " "$TA_RC $(ta_result)" "bob logs in with the real file"
  assert_eq "$(python3 -c 'import sys; print(len(sys.argv[1]))' "$TA_PW")" "$(jq -r 'select(.action=="submit").password' "$FAKE_TA_DIR/requests.log")" "real sops returns the whole password"
  sed 's#shop.example.com/login#shop.example.com/other#' "$TA_FILE" >"$TA_DIR/vault/tampered.json"
  ta login staging/shop/manager --file "$TA_DIR/vault/tampered.json"
  assert_eq "1 failed decrypt_failed" "$TA_RC $(ta_result)" "real sops rejects a hand-edited login URL"
  rm "$TA_DIR/vault/tampered.json"
  ta_moved "real sops, a moved value boundary" boundary https://shop.example.co
  ta_moved "real sops, swapped key names" swap https://shop.example.com
  ta_sum >"$TEST_TMP/before"
  ta member remove bob --file "$TA_FILE"
  assert_eq 1 "$TA_RC" "a member cannot remove themselves"
  ta_same "a refused self-removal"
  real_as "$TA_ALICE"
  ta member remove bob --file "$TA_FILE"
  assert_eq 0 "$TA_RC" "alice removes bob"
  ta check --file "$TA_FILE"
  assert_eq "0 정상: 계정 1개, 팀원 1명" "$TA_RC $TA_OUT" "alice still opens the file"
  real_as "$TA_BOBKEY"
  ta_login
  assert_eq "1 failed decrypt_failed" "$TA_RC $(ta_result)" "bob cannot open the new file"
  for secret in "${TA_ALICE#AGE-SECRET-KEY-}" "${TA_BOBKEY#AGE-SECRET-KEY-}" Marker7; do
    if grep -rqF -- "$secret" "$TA_ALL" "$TA_DIR/vault" "$TA_DIR/tmp" "$FAKE_TA_DIR/calls.log"; then fail "a real secret leaked"; fi
  done
  unset HM_TEST_ACCOUNTS_BROWSER_CMD
  pass "real sops and age: two members register, read and remove"
else
  printf '# skip: sops·age 가 없어 실물 왕복 테스트를 건너뜀\n'
fi

# AC11: 안내와 한계 문구.
TA_SKILL="$(<"$ROOT/skills/test-accounts/SKILL.md")"
for phrase in "완전한 차단이 아니다" "조회 기록" "건별 승인" "운영 계정" "Git 이력" "origin 재확인" "HM_TEST_ACCOUNTS_BROWSER_CMD"; do
  assert_contains "$TA_SKILL" "$phrase" "the skill states its limits"
done
assert_file "$ROOT/skills/test-accounts/agents/openai.yaml"
assert_contains "$(<"$ROOT/README.md")" "| \`/test-accounts\` |" "README lists test-accounts"
assert_contains "$(<"$ROOT/docs/skills.md")" "| \`/test-accounts\` |" "docs/skills.md lists test-accounts"
assert_contains "$(<"$ROOT/docs/configuration.md")" "HM_TEST_ACCOUNTS_FILE" "the settings are documented"
assert_eq "global /ai-harness:test-accounts" "$(python3 -I -B -c '
import sys
sys.path.insert(0, sys.argv[1] + "/scripts/board")
import guide
print(next("%s %s" % (i["run"], i["cmd"]) for g in guide.state(sys.argv[1])["groups"] for i in g["items"] if i["id"] == "skills/test-accounts"))' "$ROOT")" "the board guide has a card"
pass "skill, docs and board guide describe the vault"

finish_tests
