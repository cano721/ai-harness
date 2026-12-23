#!/usr/bin/env bash
# 회귀 테스트 — scripts/keep-awake.sh(setup.sh keep-awake): macOS opt-in 잠자기 방지.
# sudoers 조각 설치·제거, LaunchAgent tick의 켜기·끄기·배터리/과열 해제·고아 정리, 비-macOS 안내를 본다.
# pmset·sudo·visudo·launchctl·sysctl·id는 $KA_T/bin의 가짜로 바꾼다 — 실제 /etc/sudoers.d·pmset에 닿지 않는다.
# 실행: bash tests/run.sh keep-awake
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-setup.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-setup.sh"

KA_T="$TEST_TMP/keep-awake"
KA_BIN="$KA_T/bin"
KA_CALLS="$KA_T/calls"
KA_SUDOERS="$KA_T/sudoers.d/ai-harness-keep-awake"
KA_AGENTS="$KA_T/LaunchAgents"
KA_PLIST="$KA_AGENTS/com.ai-harness.keep-awake.plist"
KA_DATA="$KA_T/data"
KA_RUNS="$KA_T/runs"
KA_OWNER="$KA_DATA/keep-awake/owner.json"
KA_LOG="$KA_DATA/keep-awake/log"
KA_USER="$(id -un)"
KA_MARK="# ai-harness:managed keep-awake"
KA_RULE="$KA_USER ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
mkdir -p "$KA_BIN" "$KA_T/sudoers.d" "$KA_T/tmp"

# 가짜 명령: 호출 인자를 한 줄씩 남기고, pmset은 상태 파일에서 출력을 낸다.
cat >"$KA_BIN/pmset" <<'EOF'
#!/bin/bash
echo "pmset $*" >>"$KA_CALLS"
case "$*" in
  "-g") printf 'System-wide power settings:\n Currently in use:\n SleepDisabled\t\t%s\n standby              1\n' "$(cat "$KA_T/pmset-state")" ;;
  "-g batt") cat "$KA_T/batt" ;;
  "-g therm") cat "$KA_T/therm" ;;
  *) exit 1 ;;
esac
EOF
cat >"$KA_BIN/sudo" <<'EOF'
#!/bin/bash
echo "sudo $*" >>"$KA_CALLS"
[[ "$1" == -n ]] && shift
[[ -f "$KA_T/sudo-deny" ]] && { echo "sudo: a password is required" >&2; exit 1; }
case "$1" in
  /usr/bin/pmset)
    [[ "$2 $3" == "-a disablesleep" && "$4" =~ ^[01]$ ]] || exit 1
    printf '%s\n' "$4" >"$KA_T/pmset-state" ;;
  install)
    shift; args=()
    while (($#)); do case "$1" in -o | -g) shift 2 ;; *) args+=("$1"); shift ;; esac; done
    exec install "${args[@]}" ;;
  *) exec "$@" ;;
esac
EOF
cat >"$KA_BIN/visudo" <<'EOF'
#!/bin/bash
echo "visudo $*" >>"$KA_CALLS"
[[ -f "$KA_T/visudo-fail" ]] && { echo "syntax error" >&2; exit 1; }
exit 0
EOF
cat >"$KA_BIN/launchctl" <<'EOF'
#!/bin/bash
echo "launchctl $*" >>"$KA_CALLS"
EOF
cat >"$KA_BIN/sysctl" <<'EOF'
#!/bin/bash
echo "sysctl $*" >>"$KA_CALLS"
cat "$KA_T/boot"
EOF
cat >"$KA_BIN/id" <<'EOF'
#!/bin/bash
if [[ "$*" == -un && -f "$KA_T/id-name" ]]; then cat "$KA_T/id-name"; exit 0; fi
exec /usr/bin/id "$@"
EOF
chmod 755 "$KA_BIN"/*

ka_env() { # 격리 환경으로 명령을 부른다
  env PATH="$KA_BIN:$PATH" KA_T="$KA_T" KA_CALLS="$KA_CALLS" TMPDIR="$KA_T/tmp" \
    HARNESS_METRICS_DIR="$KA_DATA" HM_FEATURE_RUNS_DIR="$KA_RUNS" HM_LAUNCH_AGENTS_DIR="$KA_AGENTS" \
    HM_KEEP_AWAKE_SUDOERS="$KA_SUDOERS" HM_SETUP_PLATFORM="${KA_PLATFORM:-Darwin}" \
    HM_ISSUE_AUTO= HM_HARVEST_AUTO= HM_SYNC_AUTO= HM_AUTOFIX_AUTO= HM_DIGEST= HM_RELEASE_AUTO= \
    "${KA_EXTRA[@]+"${KA_EXTRA[@]}"}" "$@"
}
ka() { ka_env bash "$ROOT/scripts/keep-awake.sh" "$@"; }
ka_reset() { # 블록 시작 상태: 설치·기록·러너 없음, 잠자기 허용, 배터리 80%, 과열 없음
  rm -rf "$KA_DATA" "$KA_RUNS" "$KA_AGENTS" "$KA_T/sudoers.d" "$KA_T/tmp"
  mkdir -p "$KA_T/sudoers.d" "$KA_T/tmp"
  rm -f "$KA_CALLS" "$KA_T/visudo-fail" "$KA_T/sudo-deny" "$KA_T/id-name"
  : >"$KA_CALLS"
  echo 0 >"$KA_T/pmset-state"
  printf "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1234)\t80%%; discharging; 4:00 remaining present: true\n" >"$KA_T/batt"
  printf 'Note: No thermal warning level has been recorded\nNote: No performance warning level has been recorded\n' >"$KA_T/therm"
  echo '{ sec = 1000, usec = 0 } Mon Dec  7 00:00:00 2026' >"$KA_T/boot"
  KA_EXTRA=()
  KA_PLATFORM=Darwin
}
ka_calls() { grep -E "^$1" "$KA_CALLS" || true; }
ka_count() { ka_calls "$1" | grep -c . || true; }
ka_runner() { # 이름 — 살아 있는 프로세스를 러너로 기록한다. pid를 KA_PID에 남긴다.
  local d="$KA_RUNS/repo/$1" lstart
  sleep 120 >/dev/null 2>&1 &
  KA_PID=$!
  lstart="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$KA_PID")"
  mkdir -p "$d"
  jq -cn --argjson pid "$KA_PID" --arg lstart "$lstart" '{status:"running", process:{pid:$pid, lstart:$lstart}}' >"$d/state.json"
}
ka_stop_runner() { # pid
  # wait가 job을 거둬 셸의 "Terminated" 알림이 출력에 섞이지 않는다.
  { kill "$1" && wait "$1"; } 2>/dev/null || true
  kill -0 "$1" 2>/dev/null && fail "runner $1 still alive"
  return 0
}
ka_install_fake() { # sudoers 조각을 설치된 상태로 둔다(install 경로를 거치지 않는 tick 블록용)
  printf '%s\n%s\n' "$KA_MARK" "$KA_RULE" >"$KA_SUDOERS"
}

# 1. opt-in 없음: 러너가 돌아도 tick·status가 pmset·sudo를 부르지 않고 아무 파일도 만들지 않는다.
ka_reset
ka_runner r1
ka tick >/dev/null || fail "tick without opt-in exits 0"
out="$(ka status)" || fail "status without opt-in exits 0"
assert_eq false "$(jq -r .installed <<<"$out")" "status reports not installed"
assert_eq 1 "$(jq -r .runners <<<"$out")" "status counts live runner"
SETUP_T="$KA_T/setup" SETUP_CATALOG="$ROOT/catalog"
mkdir -p "$SETUP_T"
SETUP_ENV=(PATH="$KA_BIN:$PATH" KA_T="$KA_T" KA_CALLS="$KA_CALLS" HM_FEATURE_RUNS_DIR="$KA_RUNS" HM_LAUNCH_AGENTS_DIR="$KA_AGENTS"
  HM_KEEP_AWAKE_SUDOERS="$KA_SUDOERS" HM_SETUP_PLATFORM=Darwin)
out="$(setup_cmd keep-awake status)" || fail "setup.sh keep-awake status exits 0"
assert_eq keep-awake "$(jq -r .name <<<"$out")" "setup.sh delegates keep-awake status"
SETUP_ENV=()
assert_eq 0 "$(ka_count 'pmset|sudo')" "no pmset/sudo calls without opt-in"
assert_not_file "$KA_PLIST"
assert_not_file "$KA_SUDOERS"
[[ ! -e "$KA_DATA/keep-awake" ]] || fail "no keep-awake data without opt-in"
ka_stop_runner "$KA_PID"
pass "keep-awake without opt-in calls nothing and creates nothing"

# 2. install: visudo 선검증 뒤 0440으로 명령 두 개만 허용하는 조각을 설치하고, RunAtLoad LaunchAgent를 등록한다.
ka_reset
out="$(ka install)" || fail "install exits 0"
assert_eq installed "$(jq -r .action <<<"$out")" "install result action"
assert_eq "$(printf '%s\n%s' "$KA_MARK" "$KA_RULE")" "$(cat "$KA_SUDOERS")" "sudoers holds marker and one rule"
assert_eq 1 "$(grep -c NOPASSWD "$KA_SUDOERS")" "exactly one NOPASSWD line"
first_visudo="$(grep -n '^visudo -cf ' "$KA_CALLS" | head -n 1 | cut -d: -f1)"
first_install="$(grep -n '^sudo install ' "$KA_CALLS" | head -n 1 | cut -d: -f1)"
[[ -n "$first_visudo" && -n "$first_install" && "$first_visudo" -lt "$first_install" ]] || fail "visudo -cf runs before sudo install ($(cat "$KA_CALLS"))"
assert_contains "$(ka_calls 'sudo install')" "-m 0440 -o root -g wheel" "sudo install mode and owner"
assert_file "$KA_PLIST"
plist="$(cat "$KA_PLIST")"
assert_contains "$plist" "<key>RunAtLoad</key><true/>" "plist runs at load"
assert_contains "$plist" "<key>StartInterval</key><integer>60</integer>" "plist runs every 60s"
assert_contains "$(cat "$KA_DATA/bin/run-keep-awake.sh")" 'scripts/keep-awake.sh" tick' "shim runs tick"
assert_contains "$(ka_calls launchctl)" "launchctl bootstrap gui/" "launchctl bootstrap recorded"
assert_eq 0 "$(ka_count pmset)" "install does not call pmset"
[[ -z "$(ls -A "$KA_T/tmp")" ]] || fail "install leaves no temp file"
out="$(ka install)" || fail "second install exits 0"
assert_eq unchanged "$(jq -r .action <<<"$out")" "second install is unchanged"
pass "keep-awake install validates with visudo then installs two-command sudoers and LaunchAgent"

# 3. visudo가 실패하면 설치하지 않고 임시 파일도 남기지 않는다.
ka_reset
touch "$KA_T/visudo-fail"
if ka install >/dev/null 2>&1; then fail "install must fail when visudo rejects"; fi
assert_not_file "$KA_SUDOERS"
assert_not_file "$KA_PLIST"
assert_eq 0 "$(ka_count 'sudo install')" "no sudo install after visudo failure"
[[ -z "$(ls -A "$KA_T/tmp")" ]] || fail "visudo failure leaves no temp file"
pass "keep-awake install aborts when visudo rejects the fragment"

# 4. sudoers에 그대로 들어갈 사용자 이름은 검증한다.
ka_reset
printf 'a b;rm\n' >"$KA_T/id-name"
if ka install >/dev/null 2>&1; then fail "install must fail for invalid user name"; fi
assert_not_file "$KA_SUDOERS"
assert_eq 0 "$(ka_count 'visudo|sudo')" "invalid user name stops before visudo/sudo"
pass "keep-awake install rejects an unsafe user name"

# 5. remove: 표식 있는 조각과 LaunchAgent를 지우고, 표식 없는 남의 파일은 남긴다.
ka_reset
ka install >/dev/null || fail "install before remove"
out="$(ka remove)" || fail "remove exits 0"
assert_eq removed "$(jq -r .action <<<"$out")" "remove result action"
assert_not_file "$KA_SUDOERS"
assert_not_file "$KA_PLIST"
assert_contains "$(ka_calls launchctl)" "launchctl bootout gui/" "launchctl bootout recorded"
ka_reset
printf 'someone ALL=(ALL) ALL\n' >"$KA_SUDOERS"
out="$(ka remove)" || fail "remove foreign exits 0"
assert_eq "skipped foreign" "$(jq -r '"\(.action) \(.detail)"' <<<"$out")" "foreign sudoers is skipped"
assert_eq "someone ALL=(ALL) ALL" "$(cat "$KA_SUDOERS")" "foreign sudoers untouched"
assert_eq 0 "$(ka_count 'sudo rm')" "no sudo rm for foreign file"
out="$(ka install)" || fail "install over foreign exits 0"
assert_eq "skipped foreign" "$(jq -r '"\(.action) \(.detail)"' <<<"$out")" "install skips foreign sudoers"
assert_eq "someone ALL=(ALL) ALL" "$(cat "$KA_SUDOERS")" "install leaves foreign sudoers"
pass "keep-awake remove deletes only managed sudoers and the LaunchAgent"

# 6. 켜기: 설치됨 + 러너 1개 + 배터리 80% + 과열 없음 → 기록을 남기고 disablesleep 1.
ka_reset
ka_install_fake
ka_runner r1
R1="$KA_PID"
ka tick >/dev/null || fail "tick exits 0"
assert_contains "$(ka_calls sudo)" "sudo -n /usr/bin/pmset -a disablesleep 1" "tick enables disablesleep"
assert_eq 1 "$(cat "$KA_T/pmset-state")" "SleepDisabled is 1"
assert_file "$KA_OWNER"
assert_eq true "$(jq -r 'has("set_at") and has("boot")' "$KA_OWNER")" "owner record has set_at and boot"
: >"$KA_CALLS"
ka tick >/dev/null
assert_eq 0 "$(ka_count sudo)" "already on: no further sudo"
out="$(ka status)"
assert_eq "true 1 true true" "$(jq -r '"\(.installed) \(.runners) \(.sleep_disabled) \(.owned)"' <<<"$out")" "status while held"
pass "keep-awake tick disables sleep while a runner is alive"

# 7. 끄기: 러너 2개 중 하나만 끝나면 유지, 모두 끝나면 disablesleep 0과 기록 삭제.
ka_runner r2
R2="$KA_PID"
ka_stop_runner "$R1"
: >"$KA_CALLS"
ka tick >/dev/null
assert_eq 1 "$(cat "$KA_T/pmset-state")" "one runner left keeps sleep disabled"
assert_eq 0 "$(ka_count sudo)" "no sudo while a runner remains"
jq -c '.status = "done"' "$KA_RUNS/repo/r2/state.json" >"$KA_T/s" && mv "$KA_T/s" "$KA_RUNS/repo/r2/state.json"
ka tick >/dev/null
assert_contains "$(ka_calls sudo)" "sudo -n /usr/bin/pmset -a disablesleep 0" "tick re-enables sleep"
assert_eq 0 "$(cat "$KA_T/pmset-state")" "SleepDisabled back to 0"
assert_not_file "$KA_OWNER"
assert_contains "$(cat "$KA_LOG")" "release reason=idle" "idle release logged"
ka_stop_runner "$R2"
pass "keep-awake tick restores sleep when all runners finish"

# 8. 배터리: 임계값 미만이면 해제하고 사유를 남기며, 다음 tick에도 다시 켜지 않는다. 임계값은 HM_KEEP_AWAKE_MIN_BATTERY.
ka_reset
ka_install_fake
ka_runner r1
ka tick >/dev/null
assert_eq 1 "$(cat "$KA_T/pmset-state")" "on before battery drop"
sed 's/80%/15%/' "$KA_T/batt" >"$KA_T/b" && mv "$KA_T/b" "$KA_T/batt"
ka tick >/dev/null
assert_eq 0 "$(cat "$KA_T/pmset-state")" "low battery releases"
assert_contains "$(cat "$KA_LOG")" "release reason=battery" "battery release logged"
assert_not_file "$KA_OWNER"
: >"$KA_CALLS"
ka tick >/dev/null
assert_eq 0 "$(ka_count sudo)" "low battery: next tick does not re-enable"
assert_eq 0 "$(cat "$KA_T/pmset-state")" "still released"
KA_EXTRA=(HM_KEEP_AWAKE_MIN_BATTERY=10)
ka tick >/dev/null
assert_eq 1 "$(cat "$KA_T/pmset-state")" "threshold 10 keeps 15% on"
ka_stop_runner "$KA_PID"
pass "keep-awake tick releases below the battery threshold"

# 9. 과열: pmset -g therm에 경고 수준이 기록되면 해제하고 사유를 남긴다.
ka_reset
ka_install_fake
ka_runner r1
ka tick >/dev/null
assert_eq 1 "$(cat "$KA_T/pmset-state")" "on before thermal warning"
printf 'Note: Thermal warning level set to 1.\n' >"$KA_T/therm"
ka tick >/dev/null
assert_eq 0 "$(cat "$KA_T/pmset-state")" "thermal warning releases"
assert_contains "$(cat "$KA_LOG")" "release reason=thermal" "thermal release logged"
ka_stop_runner "$KA_PID"
pass "keep-awake tick releases on thermal warning"

# 10. 고아 정리: 이전 부팅의 기록과 1이 남았고 러너가 없으면 로그인 tick이 0으로 되돌린다. 기록 없는 남의 1은 건드리지 않는다.
ka_reset
ka_install_fake
echo 1 >"$KA_T/pmset-state"
mkdir -p "$KA_DATA/keep-awake"
jq -cn '{set_at:"2026-12-06T00:00:00Z", boot:"{ sec = 1, usec = 0 } old"}' >"$KA_OWNER"
ka tick >/dev/null || fail "orphan tick exits 0"
assert_contains "$(ka_calls sudo)" "sudo -n /usr/bin/pmset -a disablesleep 0" "orphan restored"
assert_eq 0 "$(cat "$KA_T/pmset-state")" "orphan SleepDisabled back to 0"
assert_contains "$(cat "$KA_LOG")" "release reason=orphan" "orphan logged"
assert_not_file "$KA_OWNER"
ka_reset
ka_install_fake
echo 1 >"$KA_T/pmset-state"
ka tick >/dev/null
assert_eq 1 "$(cat "$KA_T/pmset-state")" "foreign disablesleep 1 untouched"
assert_eq 0 "$(ka_count sudo)" "no sudo for foreign 1"
pass "keep-awake tick cleans up an orphaned disablesleep it owns"

# 11. 비-macOS: 모든 하위 명령이 안내만 내고 아무것도 부르거나 만들지 않는다.
for p in Linux MINGW64_NT-10.0; do
  ka_reset
  KA_PLATFORM="$p"
  for sub in install tick status remove; do
    out="$(ka "$sub" 2>&1)" || fail "$p $sub exits 0"
    assert_contains "$out" "지원하지 않습니다" "$p $sub prints unsupported notice"
  done
  assert_eq 0 "$(ka_count 'pmset|sudo|visudo|launchctl')" "$p: no system calls"
  assert_not_file "$KA_SUDOERS"
  assert_not_file "$KA_PLIST"
  [[ ! -e "$KA_DATA" ]] || fail "$p: no data files"
done
pass "keep-awake is a no-op with a notice outside macOS"

# 12. tick의 sudo가 비밀번호를 요구하면 sudo-denied를 남기고 0으로 끝난다(백그라운드 tick이 멈추지 않는다).
ka_reset
ka_install_fake
ka_runner r1
touch "$KA_T/sudo-deny"
ka tick >/dev/null || fail "tick exits 0 when sudo is denied"
assert_contains "$(cat "$KA_LOG")" "sudo-denied" "sudo-denied logged"
assert_eq 0 "$(cat "$KA_T/pmset-state")" "still 0 after denial"
assert_not_file "$KA_OWNER"
ka_stop_runner "$KA_PID"
pass "keep-awake tick logs sudo-denied and exits 0"

# 13. 자동화 유지: 러너가 없어도 무인 자동화 플래그가 켜져 있고 backfill LaunchAgent가 있으면 잠자기를 막는다.
KA_BACKFILL="$KA_AGENTS/com.ai-harness.backfill.plist"
ka_backfill_agent() { mkdir -p "$KA_AGENTS"; : >"$KA_BACKFILL"; }
ka_reset
ka_install_fake
ka_backfill_agent
KA_EXTRA=(HM_ISSUE_AUTO=1)
ka tick >/dev/null || fail "scheduled tick exits 0"
assert_contains "$(ka_calls sudo)" "sudo -n /usr/bin/pmset -a disablesleep 1" "scheduled automation enables disablesleep"
assert_eq 1 "$(cat "$KA_T/pmset-state")" "scheduled: SleepDisabled is 1"
assert_file "$KA_OWNER"
: >"$KA_CALLS"
ka tick >/dev/null
assert_eq 0 "$(ka_count 'sudo -n /usr/bin/pmset -a disablesleep 0')" "scheduled: second tick keeps it"
[[ ! -f "$KA_LOG" ]] || ! grep -q 'release reason=' "$KA_LOG" || fail "scheduled: no release logged"
out="$(ka status)"
assert_eq "true 0" "$(jq -r '"\(.scheduled) \(.runners)"' <<<"$out")" "status reports scheduled with no runner"
pass "keep-awake tick holds while scheduled automation is on and the backfill agent is installed"

# 14. 자동화 끔 또는 backfill LaunchAgent 없음이면 러너 0에서 지금처럼 idle로 되돌린다. 플래그 목록은 backfill-due.sh와 같다.
ka_held() { # 우리가 켠 1 상태로 둔다
  echo 1 >"$KA_T/pmset-state"
  mkdir -p "$KA_DATA/keep-awake"
  jq -cn --arg boot "$(cat "$KA_T/boot")" '{set_at:"2026-12-07T00:00:00Z", boot:$boot}' >"$KA_OWNER"
}
ka_reset
ka_install_fake
ka_backfill_agent
ka_held
ka tick >/dev/null
assert_contains "$(cat "$KA_LOG")" "release reason=idle" "flags off: idle release"
assert_contains "$(ka_calls sudo)" "sudo -n /usr/bin/pmset -a disablesleep 0" "flags off: disablesleep 0"
assert_not_file "$KA_OWNER"
assert_eq false "$(ka status | jq -r .scheduled)" "flags off: status scheduled false"
ka_reset
ka_install_fake
ka_held
KA_EXTRA=(HM_ISSUE_AUTO=1)
ka tick >/dev/null
assert_contains "$(cat "$KA_LOG")" "release reason=idle" "no backfill agent: idle release"
assert_not_file "$KA_OWNER"
assert_eq false "$(ka status | jq -r .scheduled)" "no backfill agent: status scheduled false"
ka_reset
ka_install_fake
ka_backfill_agent
KA_EXTRA=(HM_DIGEST=1)
ka tick >/dev/null
assert_eq 1 "$(cat "$KA_T/pmset-state")" "HM_DIGEST counts as scheduled automation"
assert_file "$KA_OWNER"
KA_EXTRA=(HM_RELEASE_AUTO=1)
assert_eq true "$(ka status | jq -r .scheduled)" "HM_RELEASE_AUTO counts as scheduled automation"
pass "keep-awake tick releases when automation is off or the backfill agent is missing"

# 15. 자동화 유지 중에도 배터리 하한·과열이면 되돌리고 다시 켜지 않는다.
ka_reset
ka_install_fake
ka_backfill_agent
KA_EXTRA=(HM_ISSUE_AUTO=1)
ka tick >/dev/null
assert_eq 1 "$(cat "$KA_T/pmset-state")" "scheduled on before battery drop"
sed 's/80%/15%/' "$KA_T/batt" >"$KA_T/b" && mv "$KA_T/b" "$KA_T/batt"
ka tick >/dev/null
assert_contains "$(cat "$KA_LOG")" "release reason=battery" "scheduled: battery release logged"
assert_not_file "$KA_OWNER"
assert_eq 0 "$(cat "$KA_T/pmset-state")" "scheduled: low battery releases"
: >"$KA_CALLS"
ka tick >/dev/null
assert_eq 0 "$(ka_count 'sudo -n /usr/bin/pmset -a disablesleep 1')" "scheduled low battery: no re-enable"
ka_reset
ka_install_fake
ka_backfill_agent
KA_EXTRA=(HM_ISSUE_AUTO=1)
ka tick >/dev/null
printf 'Note: Thermal warning level set to 1.\n' >"$KA_T/therm"
ka tick >/dev/null
assert_contains "$(cat "$KA_LOG")" "release reason=thermal" "scheduled: thermal release logged"
assert_eq 0 "$(cat "$KA_T/pmset-state")" "scheduled: thermal releases"
pass "keep-awake scheduled hold still releases on low battery and thermal warning"

# 16. 재부팅 뒤 옛 부팅 기록과 1이 남아 있으면 자동화 유지 중에도 orphan으로 정리한 뒤 새 부팅으로 다시 기록한다.
ka_reset
ka_install_fake
ka_backfill_agent
echo 1 >"$KA_T/pmset-state"
mkdir -p "$KA_DATA/keep-awake"
jq -cn '{set_at:"2026-12-06T00:00:00Z", boot:"{ sec = 1, usec = 0 } old"}' >"$KA_OWNER"
KA_EXTRA=(HM_ISSUE_AUTO=1 HM_KEEP_AWAKE_BOOT=new-boot)
ka tick >/dev/null || fail "reboot tick exits 0"
assert_contains "$(cat "$KA_LOG")" "release reason=orphan" "reboot: orphan release logged"
assert_file "$KA_OWNER"
assert_eq new-boot "$(jq -r .boot "$KA_OWNER")" "reboot: owner re-recorded with new boot"
assert_eq 1 "$(cat "$KA_T/pmset-state")" "reboot: SleepDisabled is 1 again"
pass "keep-awake tick re-records ownership after a reboot while automation holds"

# 17. plugin-root 갱신(#1211): run-keep-awake.sh shim도 가장 새 설치본을 찾으면 캐시 경로의 낡은 기록을 그 경로로 다시 쓰고,
#     옛 버전이 지워진 뒤 검색 home이 비어도 갱신된 기록으로 fallback한다.
ka_reset
KA_PH="$KA_T/plugin-home"
KA_PC="$KA_PH/.claude/plugins/cache/ai-harness/ai-harness"
for version in 0.30.0 0.31.0; do
  mkdir -p "$KA_PC/$version/scripts"
  printf '#!/bin/bash\necho "tick %s"\n' "$version" >"$KA_PC/$version/scripts/keep-awake.sh"
  chmod +x "$KA_PC/$version/scripts/keep-awake.sh"
done
ka install >/dev/null || fail "install for the plugin-root refresh exits 0"
ka_shim() { env HARNESS_METRICS_DIR="$KA_DATA" HM_PLUGIN_SEARCH_HOME="$1" /bin/bash "$KA_DATA/bin/run-keep-awake.sh"; }
printf '%s\n' "$KA_PC/0.30.0" >"$KA_DATA/bin/plugin-root"
assert_eq "tick 0.31.0" "$(ka_shim "$KA_PH")" "keep-awake shim runs the newest installed plugin"
assert_eq "$KA_PC/0.31.0" "$(<"$KA_DATA/bin/plugin-root")" "keep-awake shim rewrites a cache plugin-root to the newest installed plugin"
find "$KA_PC/0.30.0" -depth -delete
assert_eq "tick 0.31.0" "$(ka_shim "$KA_T/empty-plugin-home")" "keep-awake shim falls back to the refreshed plugin root once the old install is gone"
pass "keep-awake shim refreshes a stale plugin-root"

finish_tests
