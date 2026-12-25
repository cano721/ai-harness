#!/usr/bin/env bash
# 회귀 테스트 — tests/run.sh CPU 기본 동시 실행 수·--profile·--shard·CI 샤드·--changed 메타 파일
# 실행: bash tests/run.sh core-runner
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# core-parallel 영역 앞 블록이 남기던 상태를 다시 만든다: -j 없는 실행은 직렬, run.sh 사본과 서로의 표지를 기다리는 두 영역 pa·pb.
export HM_TEST_JOBS=1
SLOW_FIXTURE="$TEST_TMP/slow-list-runner"
mkdir -p "$SLOW_FIXTURE/tests"
cp "$ROOT/tests/run.sh" "$SLOW_FIXTURE/tests/run.sh"
for n in pa pb; do
  other=pb
  [[ "$n" == pa ]] || other=pa
  cat >"$SLOW_FIXTURE/tests/$n.sh" <<AREA
#!/usr/bin/env bash
: >"$TEST_TMP/jobs-mark-$n"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  [[ -f "$TEST_TMP/jobs-mark-$other" ]] && { printf 'ok 1 - $n\n'; exit 0; }
  sleep 0.2
done
printf '$n: $other never started\n'
exit 1
AREA
done

# -j도 HM_TEST_JOBS도 없으면 동시 실행 수는 max(1, min(ncpu/2, 6))다. ncpu는 러너 resolve_check_jobs처럼 getconf부터 구한다. (#556)
fake_cpu="$TEST_TMP/fake-cpu"
mkdir -p "$fake_cpu"
cpu_jobs() { # ncpu args... → jobs_rc
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" %s\n' "$1" >"$fake_cpu/getconf"
  chmod +x "$fake_cpu/getconf"
  shift
  rm -f "$TEST_TMP"/jobs-mark-*
  jobs_rc=0
  env -u HM_TEST_JOBS PATH="$fake_cpu:$PATH" bash "$SLOW_FIXTURE/tests/run.sh" "$@" >"$TEST_TMP/jobs-cpu.out" 2>&1 || jobs_rc=$?
}
cpu_jobs 4 pa pb
assert_eq "0" "$jobs_rc" "4 CPUs run two areas at once by default: $(<"$TEST_TMP/jobs-cpu.out")"
cpu_jobs 1 pa pb
assert_eq "1" "$jobs_rc" "1 CPU runs the areas one at a time by default"
cpu_jobs 4 -j 1 pa pb
assert_eq "1" "$jobs_rc" "-j 1 wins over the CPU default"
printf '#!/usr/bin/env bash\nprintf "4\\n"\n' >"$fake_cpu/getconf"
rm -f "$TEST_TMP"/jobs-mark-*
jobs_rc=0
HM_TEST_JOBS=1 PATH="$fake_cpu:$PATH" bash "$SLOW_FIXTURE/tests/run.sh" pa pb >"$TEST_TMP/jobs-cpu.out" 2>&1 || jobs_rc=$?
assert_eq "1" "$jobs_rc" "HM_TEST_JOBS=1 wins over the CPU default"
# 상한은 6이다(#585). 영역 q1..q7은 표지가 JOBS_BARRIER개 모일 때까지 기다린 뒤(동시 실행 수가 그 값 이상이어야 통과),
# 잠깐 머물며 그때 함께 도는 영역 수를 남긴다. 남긴 수의 최댓값이 동시 실행 수의 상한을 보인다.
for n in q1 q2 q3 q4 q5 q6 q7; do
  cat >"$SLOW_FIXTURE/tests/$n.sh" <<AREA
#!/usr/bin/env bash
: >"$TEST_TMP/jobs-mark-$n"
marks=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  marks=\$(find "$TEST_TMP" -maxdepth 1 -name 'jobs-mark-q*' | wc -l)
  [[ \$marks -ge \$JOBS_BARRIER ]] && break
  sleep 0.2
done
[[ \$marks -ge \$JOBS_BARRIER ]] || { printf '$n: only %s areas ran at once\n' "\$marks"; exit 1; }
sleep 0.3
running=\$(( \$(find "$TEST_TMP" -maxdepth 1 -name 'jobs-mark-q*' | wc -l) - \$(find "$TEST_TMP" -maxdepth 1 -name 'jobs-done-q*' | wc -l) ))
printf '%s\n' "\$running" >"$TEST_TMP/jobs-peak-$n"
: >"$TEST_TMP/jobs-done-$n"
printf 'ok 1 - $n\n'
AREA
done
jobs_peak() { cat "$TEST_TMP"/jobs-peak-q* | sort -n | tail -n 1; }
rm -f "$TEST_TMP"/jobs-done-* "$TEST_TMP"/jobs-peak-*
JOBS_BARRIER=6 cpu_jobs 16 q1 q2 q3 q4 q5 q6 q7
assert_eq "0" "$jobs_rc" "16 CPUs run six areas at once by default: $(<"$TEST_TMP/jobs-cpu.out")"
assert_eq "6" "$(jobs_peak)" "16 CPUs are capped at six areas at once"
rm -f "$TEST_TMP"/jobs-done-* "$TEST_TMP"/jobs-peak-*
JOBS_BARRIER=6 cpu_jobs 12 q1 q2 q3 q4 q5 q6 q7
assert_eq "0" "$jobs_rc" "12 CPUs run six areas at once by default: $(<"$TEST_TMP/jobs-cpu.out")"
assert_eq "6" "$(jobs_peak)" "12 CPUs run at most six areas at once"
rm -f "$TEST_TMP"/jobs-done-* "$TEST_TMP"/jobs-peak-*
JOBS_BARRIER=2 cpu_jobs 4 q1 q2 q3
assert_eq "0" "$jobs_rc" "4 CPUs run two areas at once by default: $(<"$TEST_TMP/jobs-cpu.out")"
assert_eq "2" "$(jobs_peak)" "4 CPUs run no more than two areas at once"
pass "run.sh defaults its concurrency to the CPU count"

# --profile은 영역 출력을 그대로 흘리고, 끝에 블록(직전 ok부터 그 ok까지) 시간을 느린 순서로 낸다. 없으면 출력이 그대로다. (#556)
PROFILE_FIXTURE="$TEST_TMP/profile-runner"
mkdir -p "$PROFILE_FIXTURE/tests"
cp "$ROOT/tests/run.sh" "$PROFILE_FIXTURE/tests/run.sh"
[[ ! -f "$ROOT/tests/profile-blocks.py" ]] || cp "$ROOT/tests/profile-blocks.py" "$PROFILE_FIXTURE/tests/profile-blocks.py"
cat >"$PROFILE_FIXTURE/tests/pfa.sh" <<'EOF'
#!/usr/bin/env bash
printf 'ok 1 - quick one\n'
sleep 0.3
printf 'ok 2 - sleepy block\n'
printf 'ok 3 - quick two\n'
EOF
cat >"$PROFILE_FIXTURE/tests/pfb.sh" <<'EOF'
#!/usr/bin/env bash
printf 'ok 1 - other area\n'
EOF
profile_rc=0
HM_TEST_JOBS=1 bash "$PROFILE_FIXTURE/tests/run.sh" --profile pfa pfb >"$TEST_TMP/profile.out" 2>&1 || profile_rc=$?
assert_eq "0" "$profile_rc" "--profile passes: $(<"$TEST_TMP/profile.out")"
profile_out="$(<"$TEST_TMP/profile.out")"
assert_contains "$profile_out" "ok 2 - sleepy block" "--profile streams the area output"
assert_contains "$profile_out" "# all passed: 4 tests in pfa pfb" "--profile keeps the summary count"
assert_contains "$profile_out" "# profile: slowest blocks" "--profile prints a slowest-blocks section"
first="$(sed -n '/^# profile: slowest blocks$/{n;p;}' "$TEST_TMP/profile.out")"
[[ "$first" =~ ^\#\ \ \ ([0-9]+\.[0-9])s\ pfa\ ok\ 2\ -\ sleepy\ block$ ]] || fail "the slowest block comes first as '#   <s>s <area> ok <n> - <desc>': $first"
secs="${BASH_REMATCH[1]}"
[[ "${secs%.*}${secs#*.}" -ge 3 ]] || fail "the sleepy block takes at least 0.3s: $first"
HM_TEST_JOBS=1 bash "$PROFILE_FIXTURE/tests/run.sh" -j 2 --profile pfa pfb >"$TEST_TMP/profile-j.out" 2>&1 || fail "-j 2 --profile passes: $(<"$TEST_TMP/profile-j.out")"
first="$(sed -n '/^# profile: slowest blocks$/{n;p;}' "$TEST_TMP/profile-j.out")"
assert_contains "$first" "pfa ok 2 - sleepy block" "-j 2 --profile ranks the same slow block first"
assert_contains "$(<"$TEST_TMP/profile-j.out")" "# all passed: 4 tests in pfa pfb" "-j 2 --profile keeps the summary count"
plain="$(HM_TEST_JOBS=1 bash "$PROFILE_FIXTURE/tests/run.sh" pfa pfb 2>&1)"
[[ "$plain" != *profile* ]] || fail "without --profile the output has no profile section: $plain"
assert_contains "$plain" "# all passed: 4 tests in pfa pfb" "without --profile the summary count is the same"
pass "run.sh --profile reports the slowest blocks"

# --shard i/n은 고른 영역을 느린 영역 순서 다음 나머지 순서로 놓고 i번째 몫(k % n == i-1)만 돌린다 — CI matrix 샤딩용. (#556)
SHARD_FIXTURE="$TEST_TMP/shard-runner"
mkdir -p "$SHARD_FIXTURE/tests"
cp "$ROOT/tests/run.sh" "$SHARD_FIXTURE/tests/run.sh"
printf 's2\ns4\n' >"$SHARD_FIXTURE/tests/slow-areas.txt"
for n in s1 s2 s3 s4 s5; do
  printf '#!/usr/bin/env bash\nprintf "ok 1 - %s\\n"\n' "$n" >"$SHARD_FIXTURE/tests/$n.sh"
done
shard_areas() { sed -n 's/^# all passed: [0-9]* tests in //p' <<<"$1" | tr ' ' '\n' | grep -v '^$' | sort; }
one="$(HM_TEST_JOBS=1 bash "$SHARD_FIXTURE/tests/run.sh" --shard 1/2 2>&1)" || fail "--shard 1/2 passes: $one"
two="$(HM_TEST_JOBS=1 bash "$SHARD_FIXTURE/tests/run.sh" --shard 2/2 2>&1)" || fail "--shard 2/2 passes: $two"
assert_eq "" "$(comm -12 <(shard_areas "$one") <(shard_areas "$two") | tr '\n' ' ')" "shards do not overlap"
assert_eq "s1 s2 s3 s4 s5 " "$( { shard_areas "$one"; shard_areas "$two"; } | sort | tr '\n' ' ')" "shards together cover every area"
assert_contains " $(shard_areas "$one" | tr '\n' ' ')" " s2 " "the first slow area goes to shard 1"
assert_contains " $(shard_areas "$two" | tr '\n' ' ')" " s4 " "the second slow area goes to shard 2"
assert_contains "$(HM_TEST_JOBS=1 bash "$SHARD_FIXTURE/tests/run.sh" --shard 2/2 s2 2>&1)" "돌릴 영역이 없음" "an empty shard runs nothing"
for bad in 0/2 3/2 x 1/0; do
  shard_rc=0
  HM_TEST_JOBS=1 bash "$SHARD_FIXTURE/tests/run.sh" --shard "$bad" >"$TEST_TMP/shard-bad.out" 2>&1 || shard_rc=$?
  assert_eq "2" "$shard_rc" "--shard $bad is rejected"
done
shard_rc=0
HM_TEST_JOBS=1 bash "$SHARD_FIXTURE/tests/run.sh" --shard >"$TEST_TMP/shard-bad.out" 2>&1 || shard_rc=$?
assert_eq "2" "$shard_rc" "--shard without a value is rejected"
pass "run.sh --shard splits the selected areas into disjoint shards"

# tests/area-times.txt(<영역> <초>)가 있으면 --shard는 소요 내림차순으로 합이 가장 작은 샤드에 넣는다(greedy LPT).
# 라운드로빈이면 샤드 합이 크게 갈리는 배치(10·6·4·3·3)도 13·13으로 맞는다. 기록 없는 영역은 기록값의 중앙값으로 친다. (#1028)
TIMED_FIXTURE="$TEST_TMP/shard-timed"
mkdir -p "$TIMED_FIXTURE/tests"
cp "$SHARD_FIXTURE/tests/"*.sh "$SHARD_FIXTURE/tests/slow-areas.txt" "$TIMED_FIXTURE/tests/"
printf '# 실측\ns1 10\ns2 6\n\ns3 4 # 주석\ns4 3\ns5 3\n' >"$TIMED_FIXTURE/tests/area-times.txt"
shard_secs() { # areas...
  local a total=0
  for a in "$@"; do total=$((total + $(sed -nE "s/^$a ([0-9]+).*/\\1/p" "$TIMED_FIXTURE/tests/area-times.txt"))); done
  printf '%s' "$total"
}
one="$(HM_TEST_JOBS=1 bash "$TIMED_FIXTURE/tests/run.sh" --shard 1/2 2>&1)" || fail "timed --shard 1/2 passes: $one"
two="$(HM_TEST_JOBS=1 bash "$TIMED_FIXTURE/tests/run.sh" --shard 2/2 2>&1)" || fail "timed --shard 2/2 passes: $two"
# shellcheck disable=SC2046  # 영역 이름을 단어로 나눠 넘긴다
assert_eq "13 13" "$(shard_secs $(shard_areas "$one")) $(shard_secs $(shard_areas "$two"))" "timed shards have equal sums"
assert_eq "" "$(comm -12 <(shard_areas "$one") <(shard_areas "$two") | tr '\n' ' ')" "timed shards do not overlap"
assert_eq "s1 s2 s3 s4 s5 " "$( { shard_areas "$one"; shard_areas "$two"; } | sort | tr '\n' ' ')" "timed shards together cover every area"
printf '#!/usr/bin/env bash\nprintf "ok 1 - s6\\n"\n' >"$TIMED_FIXTURE/tests/s6.sh"
one="$(HM_TEST_JOBS=1 bash "$TIMED_FIXTURE/tests/run.sh" --shard 1/2 2>&1)" || fail "timed --shard 1/2 with an unrecorded area passes: $one"
two="$(HM_TEST_JOBS=1 bash "$TIMED_FIXTURE/tests/run.sh" --shard 2/2 2>&1)" || fail "timed --shard 2/2 with an unrecorded area passes: $two"
assert_eq "" "$(comm -12 <(shard_areas "$one") <(shard_areas "$two") | tr '\n' ' ')" "an unrecorded area lands in one shard only"
assert_eq "s1 s2 s3 s4 s5 s6 " "$( { shard_areas "$one"; shard_areas "$two"; } | sort | tr '\n' ' ')" "an unrecorded area still lands in a shard"
pass "run.sh --shard balances shards by the recorded area times"

# CI는 lint job과 shard matrix 샤드로 나뉜다: matrix shard 목록은 1..N이고 run.sh --shard가 같은 N을 쓴다. (#556)
CI_YML="$ROOT/.github/workflows/test.yml"
shard_job="$(sed -n '/^  shard:/,/^  [a-z]/p' "$CI_YML")"
shard_line="$(grep -E -- '--shard \$\{\{ *matrix\.shard *\}\}/[0-9]+' <<<"$shard_job" || true)"
[[ -n "$shard_line" ]] || fail "test.yml runs run.sh --shard \${{ matrix.shard }}/N"
shard_n="$(sed -E 's/.*\}\}\/([0-9]+).*/\1/' <<<"$shard_line")"
matrix_list="$(sed -nE 's/^[[:space:]]*shard:[[:space:]]*\[(.*)\][[:space:]]*$/\1/p' <<<"$shard_job" | tr -d ' ')"
assert_eq "$(seq -s, 1 "$shard_n" | sed 's/,$//')" "$matrix_list" "matrix shard list is 1..N"
lint_job="$(sed -n '/^  lint:/,/^  [a-z]/p' "$CI_YML")"
assert_contains "$lint_job" "bash -n" "the lint job checks bash syntax"
assert_contains "$lint_job" "shellcheck -x" "the lint job runs shellcheck"
pass "CI shards the regression tests with a separate lint job"

# lint·shard job의 의존성 설치는 서드파티 apt 소스(403)가 apt-get update를 죽이지 않게 update 전에 비-ubuntu 소스를
# 지우고, 설치 실패를 삼키지 않으며, 설치 뒤 jq·shellcheck 버전을 확인해야 한다. (#1190)
for ci_job_name in lint shard; do
  ci_job="$lint_job"
  [[ "$ci_job_name" == "shard" ]] && ci_job="$shard_job"
  src_line="$(grep -n '/etc/apt/sources.list.d' <<<"$ci_job" | head -n 1 | cut -d: -f1 || true)"
  upd_line="$(grep -n 'apt-get update' <<<"$ci_job" | head -n 1 | cut -d: -f1 || true)"
  [[ -n "$upd_line" ]] || fail "the $ci_job_name job runs apt-get update"
  [[ -n "$src_line" ]] || fail "the $ci_job_name job prunes /etc/apt/sources.list.d before apt-get update (missing: /etc/apt/sources.list.d)"
  [[ "$src_line" -lt "$upd_line" ]] || fail "the $ci_job_name job prunes /etc/apt/sources.list.d before apt-get update (expected=$src_line<$upd_line actual=$src_line>=$upd_line)"
  assert_contains "$ci_job" "apt-get install -y jq shellcheck" "the $ci_job_name job still installs jq and shellcheck"
  assert_contains "$ci_job" "jq --version" "the $ci_job_name job verifies the jq install"
  assert_contains "$ci_job" "shellcheck --version" "the $ci_job_name job verifies the shellcheck install"
  assert_eq "" "$(grep -F '|| true' <<<"$ci_job" || true)" "the $ci_job_name job does not swallow failures with || true"
  assert_eq "" "$(grep -F 'continue-on-error' <<<"$ci_job" || true)" "the $ci_job_name job has no continue-on-error"
done
pass "CI lint and shard jobs prune third-party apt sources before update and verify jq and shellcheck"

# lint job의 ShellCheck step은 파일별로 병렬로 돌아도 대상(scripts/*.sh scripts/board/*.sh tests/*.sh)과
# 수준(-x, 심각도·제외 옵션 없음)이 그대로여야 하고, 파일 하나라도 실패하면 step이 실패해야 한다. (#1028)
sc_run="$(sed -n '/^  lint:/,/^  [a-z]/p' "$CI_YML" | sed -n '/name: ShellCheck/,/name:/p' | sed -nE 's/^[[:space:]]*run:[[:space:]]*(.*)$/\1/p')"
[[ -n "$sc_run" ]] || fail "the lint job has a one-line ShellCheck run step"
SC_STUB="$TEST_TMP/shellcheck-stub"
mkdir -p "$SC_STUB"
cat >"$SC_STUB/shellcheck" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SC_LOG"
case " $* " in *" $SC_FAIL_FILE "*) exit 1 ;; esac
exit 0
EOF
chmod +x "$SC_STUB/shellcheck"
sc_rc=0
(cd "$ROOT" && SC_LOG="$TEST_TMP/sc.log" SC_FAIL_FILE="" PATH="$SC_STUB:$PATH" bash -c "$sc_run") >/dev/null 2>&1 || sc_rc=$?
assert_eq "0" "$sc_rc" "the ShellCheck step passes when every file passes"
sc_files="$(sed -E 's/^-x //' "$TEST_TMP/sc.log" | sort)"
assert_eq "$(cd "$ROOT" && printf '%s\n' scripts/*.sh scripts/board/*.sh tests/*.sh | sort)" "$sc_files" "the ShellCheck step checks exactly the glob's files, one per call"
assert_eq "$(wc -l <"$TEST_TMP/sc.log" | tr -d ' ')" "$(grep -c '^-x [^ ]*$' "$TEST_TMP/sc.log")" "every ShellCheck call passes -x and one file"
[[ "$sc_run" != *" -S"* && "$sc_run" != *--severity* && "$sc_run" != *" -e "* && "$sc_run" != *--exclude* ]] || fail "the ShellCheck step adds no severity or exclude option: $sc_run"
assert_contains "$sc_run" "getconf _NPROCESSORS_ONLN" "the ShellCheck step runs files in parallel by CPU count"
sc_rc=0
(cd "$ROOT" && SC_LOG="$TEST_TMP/sc-fail.log" SC_FAIL_FILE="tests/core-runner.sh" PATH="$SC_STUB:$PATH" bash -c "$sc_run") >/dev/null 2>&1 || sc_rc=$?
[[ "$sc_rc" != 0 ]] || fail "the ShellCheck step fails when one file fails"
pass "CI ShellCheck runs per file in parallel with the same targets and level"

# macOS 잡은 시스템 /bin/bash(3.2)로 전체 회귀를 part matrix 샤드로 돈다. PATH의 bash도 /bin/bash 심으로 고정하고
# BASH_VERSINFO로 3.2가 아니면 바로 실패해, Homebrew bash로 조용히 도는 일을 막는다. (#1029)
macos_job="$(sed -n '/^  macos:/,/^  [a-z]/p' "$CI_YML")"
[[ -n "$macos_job" ]] || fail "test.yml has a macos job"
assert_contains "$macos_job" "runs-on: macos-latest" "the macos job runs on macos-latest"
assert_contains "$macos_job" "/bin/bash --noprofile --norc" "the macos job's step shell is /bin/bash"
assert_contains "$macos_job" "/bin/bash --version" "the macos job prints the system bash version"
assert_contains "$macos_job" 'ln -sf /bin/bash' "the macos job shims bash to /bin/bash"
assert_contains "$macos_job" 'GITHUB_PATH' "the macos job puts the bash shim on PATH"
# Homebrew jq(macOS 26 bottle)는 impact-evidence 모듈을 컴파일하다 assert로 죽는다 — 사용자 기본인 시스템 jq로 돈다.
assert_contains "$macos_job" 'ln -sf /usr/bin/jq' "the macos job pins jq to the system /usr/bin/jq"
# 러너에 shellcheck가 없으면 handsfree 영역이 npx로 바이너리를 내려받다 GitHub rate limit(403)에 걸려 실패한다.
assert_contains "$macos_job" 'brew install shellcheck' "the macos job installs shellcheck instead of downloading it through npx"
assert_contains "$macos_job" 'BASH_VERSINFO' "the macos job fails unless bash is 3.x"
# 없으면 handsfree 영역이 npx로 shellcheck를 받다가 GitHub API 한도(403)에 걸린다. (#1020)
assert_contains "$macos_job" "brew install shellcheck" "the macos job installs shellcheck"
assert_contains "$macos_job" "timeout-minutes" "the macos job has a timeout"
macos_line="$(grep -E -- '/bin/bash tests/run\.sh --shard \$\{\{ *matrix\.part *\}\}/[0-9]+' <<<"$macos_job" || true)"
[[ -n "$macos_line" ]] || fail "the macos job runs /bin/bash tests/run.sh --shard \${{ matrix.part }}/N"
macos_n="$(sed -E 's/.*\}\}\/([0-9]+).*/\1/' <<<"$macos_line")"
macos_list="$(sed -nE 's/^[[:space:]]*part:[[:space:]]*\[(.*)\][[:space:]]*$/\1/p' <<<"$macos_job" | tr -d ' ')"
assert_eq "$(seq -s, 1 "$macos_n" | sed 's/,$//')" "$macos_list" "macos matrix part list is 1..N"
macos_agg="$(sed -n '/^  test:/,/^  [a-z]/p' "$CI_YML" | sed -nE 's/^    needs:[[:space:]]*\[(.*)\][[:space:]]*$/\1/p' | tr -d ' ')"
[[ ",$macos_agg," == *",macos,"* ]] || fail "the test job needs macos (needs=[$macos_agg])"
pass "CI runs the full regression on macOS with system bash 3.2 in part shards (#1029)"

# 경량화(#1167, #1371): main 대상이 아닌 PR과 develop push에서는 macOS 전체 회귀(macos)를 건너뛰고 macOS 실행기 하나로 /bin/bash 3.2 문법 검사(macos-light)만 돈다.
# main 대상 PR(릴리스)과 main push는 macos 전체 회귀를 돈다. 두 job의 if는 서로의 반대다.
macos_if="$(sed -nE 's/^    if:[[:space:]]*(.*)$/\1/p' <<<"$macos_job")"
assert_eq "github.base_ref == 'main' || github.ref == 'refs/heads/main'" "$macos_if" "the macos job runs only on pull requests into main and pushes to main"
light_job="$(sed -n '/^  macos-light:/,/^  [a-z]/p' "$CI_YML")"
[[ -n "$light_job" ]] || fail "test.yml has a macos-light job"
light_if="$(sed -nE 's/^    if:[[:space:]]*(.*)$/\1/p' <<<"$light_job")"
assert_eq "github.base_ref != 'main' && github.ref != 'refs/heads/main'" "$light_if" "the macos-light job runs on every other pull request and push"
assert_contains "$light_job" "runs-on: macos-latest" "the macos-light job runs on macos-latest"
assert_contains "$light_job" "/bin/bash --noprofile --norc" "the macos-light job's step shell is /bin/bash"
assert_contains "$light_job" 'BASH_VERSINFO' "the macos-light job fails unless bash is 3.x"
assert_contains "$light_job" '/bin/bash -n scripts/*.sh scripts/board/*.sh tests/*.sh' "the macos-light job checks syntax with the system bash"
assert_contains "$light_job" "timeout-minutes" "the macos-light job has a timeout"
[[ "$light_job" != *"tests/run.sh"* ]] || fail "the macos-light job does not run the regression"
pass "CI runs only a bash 3.2 syntax check on macOS outside main (#1167, #1371)"

# 집계 job은 macos·macos-light 중 설계상 건너뛴 한쪽만 skipped로 받아들인다: 둘 다 건너뛰거나, 다른 job이 건너뛰거나,
# 무엇이든 실패·취소면 실패다. (#1167)
agg_run="$(sed -n '/^  test:/,$p' "$CI_YML" | sed -n '/run: |/,$p' | sed '1d' | sed -E 's/^          //')"
[[ -n "$agg_run" ]] || fail "the test job has a run block"
agg_rc() { # $1=RESULTS $2=macos $3=macos-light
  local rc=0
  RESULTS="$1" MACOS="$2" MACOS_LIGHT="$3" bash -c "$agg_run" >/dev/null 2>&1 || rc=$?
  printf '%s\n' "$rc"
}
assert_eq 0 "$(agg_rc 'success success success skipped success' skipped success)" "a run outside main with macos skipped and macos-light passing passes"
assert_eq 0 "$(agg_rc 'success success success success skipped' success skipped)" "a run into main with macos passing and macos-light skipped passes"
[[ "$(agg_rc 'success success success skipped skipped' skipped skipped)" != 0 ]] || fail "both macOS jobs skipped fails"
[[ "$(agg_rc 'success success success failure skipped' failure skipped)" != 0 ]] || fail "a failing macos job fails"
[[ "$(agg_rc 'skipped success success success skipped' success skipped)" != 0 ]] || fail "a skipped job other than the macOS pair fails"
[[ "$(agg_rc 'success cancelled success skipped success' skipped success)" != 0 ]] || fail "a cancelled job fails"
assert_contains "$(sed -n '/^  test:/,$p' "$CI_YML")" "needs['macos-light'].result" "the test job reads the macos-light result"
pass "the test job accepts only the designed skip of one macOS job (#1167)"

# 브랜치 보호의 필수 체크는 집계 job `test` 하나다: matrix job은 `test`가 아니고, `test`는 if: always()로
# 워크플로의 다른 모든 job을 needs로 묶어 success가 아닌 결과를 실패로 본다. (#572)
agg_job="$(sed -n '/^  test:/,/^  [a-z]/p' "$CI_YML")"
[[ -n "$agg_job" ]] || fail "test.yml has an aggregate job named test"
[[ "$agg_job" != *matrix* ]] || fail "the matrix job is not the job named test"
assert_contains "$agg_job" "if: always()" "the test job runs even when a needed job fails"
agg_needs="$(sed -nE 's/^    needs:[[:space:]]*\[(.*)\][[:space:]]*$/\1/p' <<<"$agg_job" | tr -d ' ')"
ci_job_ids="$(sed -n '/^jobs:/,$p' "$CI_YML" | sed -nE 's/^  ([a-z][a-z0-9_-]*):.*/\1/p')"
for ci_job in $ci_job_ids; do
  [[ "$ci_job" == "test" ]] && continue
  [[ ",$agg_needs," == *",$ci_job,"* ]] || fail "the test job needs $ci_job (needs=[$agg_needs])"
done
assert_contains "$agg_job" "needs.*.result" "the test job reads the results of its needed jobs"
assert_contains "$agg_job" "success" "the test job treats any non-success result as failure"
agg_name="$(sed -nE 's/^    name:[[:space:]]*(.*)$/\1/p' <<<"$agg_job" | tr -d "\"' ")"
[[ -z "$agg_name" || "$agg_name" == "test" ]] || fail "the test job's check name is test (name=$agg_name)"
pass "CI aggregates lint and shard jobs into one required check named test"

# CHANGELOG·changelog.d·harness.json 해시 스탬프·생성물 사본은 메타 파일이다. --changed가 이 파일들 때문에
# 영역을 넓히지 않아야 평소 검사가 바뀐 코드에 맞게 좁게 돈다. 사본은 원본의 영역으로 옮긴다. (#559)
META_FIXTURE="$TEST_TMP/changed-meta"
mkdir -p "$META_FIXTURE/tests" "$META_FIXTURE/templates/x" "$META_FIXTURE/.claude/commands" "$META_FIXTURE/.ai-harness"
cp "$ROOT/tests/run.sh" "$META_FIXTURE/tests/run.sh"
printf '#!/usr/bin/env bash\n# checks templates/x/SKILL.md and .ai-harness/harness.json\nprintf "ok 1 - alpha\\n"\n' >"$META_FIXTURE/tests/alpha.sh"
printf '#!/usr/bin/env bash\n# checks .claude/commands/x.md\nprintf "ok 1 - beta\\n"\n' >"$META_FIXTURE/tests/beta.sh"
jq -n '{artifacts:[{path:".claude/commands/x.md", source:"templates/x/SKILL.md", mode:"copy"}]}' >"$META_FIXTURE/templates/managed-files.json"
printf 'skill\n' >"$META_FIXTURE/templates/x/SKILL.md"
printf 'skill\n' >"$META_FIXTURE/.claude/commands/x.md"
jq -n '{harness_version:"1.0.0", test_policy:"tdd", managed_files:{x:{content_sha256:"aaa", template_version:"1.0.0"}}}' >"$META_FIXTURE/.ai-harness/harness.json"
printf '# Changelog\n' >"$META_FIXTURE/CHANGELOG.md"
git -C "$META_FIXTURE" init -q
git -C "$META_FIXTURE" config user.email test@example.com
git -C "$META_FIXTURE" config user.name test
git -C "$META_FIXTURE" add -A
git -C "$META_FIXTURE" commit -q -m baseline
meta_explain() { HM_TEST_BASE=HEAD bash "$META_FIXTURE/tests/run.sh" --changed --explain 2>"$TEST_TMP/meta.err"; }
# changelog.d/ 아래 새 조각은 영역을 고르지 않고, explain 없이 돌리면 기존처럼 돌릴 영역이 없다.
mkdir -p "$META_FIXTURE/changelog.d"
printf -- '- note\n' >"$META_FIXTURE/changelog.d/559.md"
meta_out="$(meta_explain)"
assert_contains "$meta_out" "changelog.d/559.md -> 제외 (메타: changelog)" "a changelog.d fragment is reported as meta"
assert_eq "# 선택: (없음)" "$(tail -n 1 <<<"$meta_out")" "a changelog.d fragment selects no area"
meta_rc=0
meta_out="$(HM_TEST_BASE=HEAD bash "$META_FIXTURE/tests/run.sh" --changed 2>&1)" || meta_rc=$?
assert_eq "0" "$meta_rc" "meta-only changes still exit 0"
assert_contains "$meta_out" "run.sh: 돌릴 영역이 없음" "meta-only changes leave nothing to run"
[[ "$meta_out" != *"영역이 없음 —"* ]] || fail "meta-only changes must not warn about unmapped files: $meta_out"
rm -rf "$META_FIXTURE/changelog.d"
# harness.json은 해시·template_version·harness_version만 바뀌면 메타다. 다른 키나 새 항목은 지금처럼 경로로 고른다.
jq '.harness_version = "1.1.0" | .managed_files.x.content_sha256 = "bbb" | .managed_files.x.template_version = "1.1.0"' \
  "$META_FIXTURE/.ai-harness/harness.json" >"$TEST_TMP/harness.json" && mv "$TEST_TMP/harness.json" "$META_FIXTURE/.ai-harness/harness.json"
meta_out="$(meta_explain)"
assert_contains "$meta_out" ".ai-harness/harness.json -> 제외 (메타: harness.json 해시만)" "a hash-only harness.json change is meta"
assert_eq "# 선택: (없음)" "$(tail -n 1 <<<"$meta_out")" "a hash-only harness.json change selects no area"
jq '.test_policy = "none"' "$META_FIXTURE/.ai-harness/harness.json" >"$TEST_TMP/harness.json" && mv "$TEST_TMP/harness.json" "$META_FIXTURE/.ai-harness/harness.json"
assert_eq "# 선택: alpha" "$(meta_explain | tail -n 1)" "another harness.json key change selects by path"
git -C "$META_FIXTURE" checkout -q -- .ai-harness
jq '.managed_files.y = {content_sha256:"ccc", template_version:"1.0.0"}' "$META_FIXTURE/.ai-harness/harness.json" >"$TEST_TMP/harness.json" && mv "$TEST_TMP/harness.json" "$META_FIXTURE/.ai-harness/harness.json"
assert_eq "# 선택: alpha" "$(meta_explain | tail -n 1)" "a new managed_files entry selects by path"
git -C "$META_FIXTURE" checkout -q -- .ai-harness
# 생성물 사본만 바뀌면 사본을 언급하는 영역(beta)이 아니라 원본을 검사하는 영역(alpha)을 고른다.
printf 'drift\n' >>"$META_FIXTURE/.claude/commands/x.md"
meta_out="$(meta_explain)"
assert_contains "$meta_out" ".claude/commands/x.md -> alpha (생성물 사본, 원본 templates/x/SKILL.md)" "a generated copy is mapped to its source"
assert_eq "# 선택: alpha" "$(tail -n 1 <<<"$meta_out")" "a generated copy selects only the source's areas"
git -C "$META_FIXTURE" checkout -q -- .claude
# --explain은 실행하지 않는 선택 확인이고, --changed 없이 쓰면 사용법 오류다.
printf 'changed\n' >>"$META_FIXTURE/templates/x/SKILL.md"
meta_out="$(meta_explain)"
assert_contains "$meta_out" "templates/x/SKILL.md -> alpha" "explain shows the areas a path selects"
[[ "$meta_out" != *"# all passed"* && "$meta_out" != *"ok 1 - alpha"* ]] || fail "--changed --explain must not run areas: $meta_out"
assert_eq "# 선택: alpha beta" "$(HM_TEST_BASE=HEAD bash "$META_FIXTURE/tests/run.sh" --changed --explain -j 2 beta 2>/dev/null | tail -n 1)" "explain merges named areas into the final selection in area order and ignores -j"
git -C "$META_FIXTURE" checkout -q -- templates
meta_rc=0
HM_TEST_BASE=HEAD bash "$META_FIXTURE/tests/run.sh" --explain >"$TEST_TMP/meta.out" 2>"$TEST_TMP/meta.err" || meta_rc=$?
assert_eq "2" "$meta_rc" "--explain without --changed is a usage error"
assert_contains "$(<"$TEST_TMP/meta.err")" "run.sh: --explain은 --changed와 함께 씁니다" "--explain without --changed explains itself"
pass "--changed skips meta files and --explain shows why each file selects areas"

# 실제 영역 파일 기준 회귀: 디자인 Skill 문서와 CHANGELOG만 바꾼 변경은 그 Skill을 다루는 design·init 영역만 고른다. (#559)
# #570에서 그 블록이 design-references·init-native-design 영역으로 옮겨졌다.
# core.sh 자신이 그 경로를 통째로 언급하면 core도 걸리므로 경로를 나눠 적는다.
REAL_FIXTURE="$TEST_TMP/changed-meta-real"
dsb_dir="skills/design-system-builder"
mkdir -p "$REAL_FIXTURE/tests" "$REAL_FIXTURE/$dsb_dir"
cp "$ROOT"/tests/*.sh "$REAL_FIXTURE/tests/"
printf 'skill\n' >"$REAL_FIXTURE/$dsb_dir/SKILL.md"
printf '# Changelog\n' >"$REAL_FIXTURE/CHANGELOG.md"
git -C "$REAL_FIXTURE" init -q
git -C "$REAL_FIXTURE" config user.email test@example.com
git -C "$REAL_FIXTURE" config user.name test
git -C "$REAL_FIXTURE" add -A
git -C "$REAL_FIXTURE" commit -q -m baseline
printf 'more\n' >>"$REAL_FIXTURE/$dsb_dir/SKILL.md"
printf -- '- entry\n' >>"$REAL_FIXTURE/CHANGELOG.md"
real_rc=0
real_out="$(HM_TEST_BASE=HEAD bash "$REAL_FIXTURE/tests/run.sh" --changed --explain 2>"$TEST_TMP/real.err")" || real_rc=$?
assert_eq "0" "$real_rc" "--changed --explain exits 0"
assert_contains "$real_out" "CHANGELOG.md -> 제외 (메타: changelog)" "CHANGELOG.md is reported as meta"
real_line="$(grep "^$dsb_dir/SKILL.md -> " <<<"$real_out" || true)"
assert_contains "$real_line" "design" "the design Skill selects design"
assert_contains "$real_line" "init" "the design Skill selects init"
assert_eq "# 선택: design-references init-native-design" "$(tail -n 1 <<<"$real_out")" "a design Skill + CHANGELOG change selects only the design and init areas that cover it"
[[ "$(<"$TEST_TMP/real.err")" != *"영역이 없음"* ]] || fail "meta files must not warn about unmapped files: $(<"$TEST_TMP/real.err")"
pass "a design Skill + CHANGELOG change stays within design and init"

# 보드 Python 모듈은 언급하는 영역이 없어도 보드 영역 전체로 넓히지 않는다. 그 모듈을 import하는 파일의 영역을 고르고,
# import하는 쪽도 없으면 영역 없음으로 경고한다. 폴더 경로를 소스에 이어 적으면 core-runner가 걸리므로 나눠 적는다. (#1231)
MOD_FIXTURE="$TEST_TMP/changed-module"
mod_dir="scripts/boa""rd"
mkdir -p "$MOD_FIXTURE/tests" "$MOD_FIXTURE/$mod_dir"
cp "$ROOT/tests/run.sh" "$MOD_FIXTURE/tests/run.sh"
printf '# %s/server.py\n' "$mod_dir" >"$MOD_FIXTURE/tests/alpha.sh"
printf '# %s/named.py\n' "$mod_dir" >"$MOD_FIXTURE/tests/beta.sh"
printf '# %s/board.sh\n' "$mod_dir" >"$MOD_FIXTURE/tests/gamma.sh"
printf 'import json\nimport middle as m  # noqa\n' >"$MOD_FIXTURE/$mod_dir/server.py"
printf 'def f():\n    from leaf import x\n' >"$MOD_FIXTURE/$mod_dir/middle.py"
printf 'import middle\nimport os, leaf\n' >"$MOD_FIXTURE/$mod_dir/leaf.py"
printf 'x = 1\n' >"$MOD_FIXTURE/$mod_dir/named.py"
printf 'x = "import orphan"\n' >"$MOD_FIXTURE/$mod_dir/orphan.py"
printf 'x = 1\n' >"$MOD_FIXTURE/$mod_dir/tool-icon.py"
printf 'python3 tool-icon.py\n' >"$MOD_FIXTURE/$mod_dir/board.sh"
git -C "$MOD_FIXTURE" init -q
git -C "$MOD_FIXTURE" config user.email test@example.com
git -C "$MOD_FIXTURE" config user.name test
git -C "$MOD_FIXTURE" add -A
git -C "$MOD_FIXTURE" commit -q -m baseline
mod_explain() { # module → --explain 출력
  git -C "$MOD_FIXTURE" checkout -q -- .
  printf 'y = 2\n' >>"$MOD_FIXTURE/$mod_dir/$1.py"
  HM_TEST_BASE=HEAD bash "$MOD_FIXTURE/tests/run.sh" --changed --explain 2>"$TEST_TMP/mod.err"
}
assert_eq "# 선택: alpha" "$(mod_explain middle | tail -n 1)" "an unmentioned module selects the areas of the module that imports it"
assert_eq "# 선택: alpha" "$(mod_explain leaf | tail -n 1)" "importers are followed through unmentioned modules and import cycles end"
assert_eq "# 선택: beta" "$(mod_explain named | tail -n 1)" "a mentioned module selects only the areas that mention it"
assert_eq "# 선택: gamma" "$(mod_explain tool-icon | tail -n 1)" "a script nobody imports selects the areas of the file that runs it"
mod_out="$(mod_explain orphan)"
assert_eq "# 선택: (없음)" "$(tail -n 1 <<<"$mod_out")" "a module nobody imports selects no area"
assert_contains "$mod_out" "$mod_dir/orphan.py -> 영역 없음" "explain reports the module without areas"
assert_contains "$(<"$TEST_TMP/mod.err")" "이 파일을 다루는 영역이 없음" "a module without areas still warns"
pass "--changed maps board modules through their importers instead of the whole folder"

# 무인 러너(issue-auto·harvest·sync·autofix·auto-merge)가 export한 재귀·무인 표시가 영역에 새면
# 운영 가드가 테스트 픽스처 안에서 켜져 automation·autofix·workflow-merge 등이 늘 실패한다.
# 하네스는 시작할 때 이 변수를 비우고, 블록이 직접 준 값은 자식에게 그대로 전달돼야 한다. (#805)
# shellcheck disable=SC2016  # 안쪽 셸이 lib.sh를 source한 뒤의 값을 봐야 한다
host_env_out="$(env HM_HARVEST_RUNNING=1 HM_INTERNAL_SESSION=1 AI_HARNESS_HEADLESS=1 bash -c '
  source "$1/tests/lib.sh"
  printf "%s %s %s\n" "${HM_HARVEST_RUNNING-unset}" "${HM_INTERNAL_SESSION-unset}" "${AI_HARNESS_HEADLESS-unset}"
  HM_HARVEST_RUNNING=1 HM_INTERNAL_SESSION=1 AI_HARNESS_HEADLESS=1 bash -c "printf \"%s %s %s\\n\" \"\$HM_HARVEST_RUNNING\" \"\$HM_INTERNAL_SESSION\" \"\$AI_HARNESS_HEADLESS\""
  finish_tests >/dev/null
' _ "$ROOT" 2>&1)" || fail "sourcing tests/lib.sh under runner env failed: $host_env_out"
assert_eq "unset unset unset" "$(sed -n 1p <<<"$host_env_out")" "tests/lib.sh clears the runner's HM_HARVEST_RUNNING, HM_INTERNAL_SESSION and AI_HARNESS_HEADLESS"
assert_eq "1 1 1" "$(sed -n 2p <<<"$host_env_out")" "a block that sets the markers explicitly still passes them to child processes"
pass "the test harness drops inherited runner markers but keeps values a block sets"

# 러너는 무인 표시뿐 아니라 ~/.ai-harness/config에서 읽은 개인 설정(HM_APPROVAL·HM_AUTOFIX_REPOS·HM_DELIVERY_LEVEL_REPOS 등)도
# export한 채 검사를 돈다. 이름별 목록으로는 새 키가 계속 새므로 하네스는 HM_TEST_*를 뺀 HM_*·AI_HARNESS_*를 모두 비운다.
# run.sh가 넘기는 HM_TEST_*, lib.sh가 뒤에서 정하는 격리 기본값, 블록이 명령 앞에 넣는 값은 그대로 남아야 한다. (#805)
# shellcheck disable=SC2016  # 안쪽 셸이 lib.sh를 source한 뒤의 값을 봐야 한다
host_cfg_out="$(env HM_APPROVAL=auto HM_AUTOFIX_REPOS=x HM_DELIVERY_LEVEL_REPOS=x HM_HARVEST_RUNNING=1 HM_INTERNAL_SESSION=1 AI_HARNESS_HEADLESS=1 \
  HM_TEST_REPO_TEMPLATE="$TEST_TMP/host-cfg-template" HM_TEST_BASE=HEAD bash -c '
  source "$1/tests/lib.sh"
  printf "%s %s %s %s %s %s\n" "${HM_APPROVAL-unset}" "${HM_AUTOFIX_REPOS-unset}" "${HM_DELIVERY_LEVEL_REPOS-unset}" \
    "${HM_HARVEST_RUNNING-unset}" "${HM_INTERNAL_SESSION-unset}" "${AI_HARNESS_HEADLESS-unset}"
  printf "%s %s\n" "${HM_TEST_REPO_TEMPLATE-unset}" "${HM_TEST_BASE-unset}"
  case "$HM_AUTO_WORKTREE_DIR" in "$TEST_TMP"/*) wt=under-test-tmp ;; *) wt="outside:$HM_AUTO_WORKTREE_DIR" ;; esac
  printf "%s %s %s\n" "${HM_SETUP_HINT-unset}" "${HM_BACKFILL_INTERVAL_HOURS-unset}" "$wt"
  HM_APPROVAL=auto HM_HARVEST_RUNNING=1 bash -c "printf \"%s %s\\n\" \"\$HM_APPROVAL\" \"\$HM_HARVEST_RUNNING\""
  finish_tests >/dev/null
' _ "$ROOT" 2>&1)" || fail "sourcing tests/lib.sh under runner config env failed: $host_cfg_out"
assert_eq "unset unset unset unset unset unset" "$(sed -n 1p <<<"$host_cfg_out")" "tests/lib.sh clears inherited personal config and runner markers"
assert_eq "$TEST_TMP/host-cfg-template HEAD" "$(sed -n 2p <<<"$host_cfg_out")" "tests/lib.sh keeps the HM_TEST_* values run.sh passes"
assert_eq "0 0 under-test-tmp" "$(sed -n 3p <<<"$host_cfg_out")" "tests/lib.sh still sets its isolation defaults after clearing"
assert_eq "auto 1" "$(sed -n 4p <<<"$host_cfg_out")" "a block that sets HM_* values on the command line still passes them to child processes"
pass "the test harness drops every inherited HM_*/AI_HARNESS_* value except HM_TEST_*"

finish_tests
