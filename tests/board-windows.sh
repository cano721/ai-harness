#!/usr/bin/env bash
# 회귀 테스트 — Harness Board Windows(Git Bash) 1단계(#618)의 Python 분기: POSIX 전용 import·잠금·하위 프로세스·상주 세션 게이트
# 실행: bash tests/run.sh board-windows
# 보드 서버를 띄우지 않는 빠른 영역이다. 셸 분기(open·stop·hook·python 해석)는 board-launcher·board 영역이 본다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BW_T="$TEST_TMP/board-windows"
mkdir -p "$BW_T/data" "$BW_T/home" "$BW_T/src"
BW_BOARD="$ROOT/scripts/board"
bw_py() { env HOME="$BW_T/home" HARNESS_METRICS_DIR="$BW_T/data" python3 -I -B -c "$1" "$BW_BOARD" "$BW_T"; }

# Windows 흉내: 표준 라이브러리는 진짜 플랫폼에서 먼저 불러 두고(subprocess 등은 import 때 플랫폼을 본다), 그 뒤
# sys.platform을 win32로, fcntl·pty·termios를 없는 모듈로, msvcrt를 기록하는 가짜로, signal을 SIGHUP·SIGKILL 없는 가짜로 바꾼다.
# os.killpg도 지운다 — Windows 경로가 부르면 AttributeError로 드러난다.
BW_WIN_PRELUDE='
import ast, glob, os, sys, types
BOARD, TMP = sys.argv[1], sys.argv[2]
local = {os.path.splitext(os.path.basename(p))[0] for p in glob.glob(os.path.join(BOARD, "*.py"))}
skip = local | {"fcntl", "pty", "termios", "msvcrt"}
names = set()
for p in glob.glob(os.path.join(BOARD, "*.py")):
    for node in ast.walk(ast.parse(open(p, encoding="utf-8").read())):
        if isinstance(node, ast.Import):
            names.update(a.name for a in node.names)
        elif isinstance(node, ast.ImportFrom) and node.module and node.level == 0:
            names.add(node.module)
for n in sorted(names):
    if n.split(".")[0] not in skip:
        try:
            __import__(n)
        except ImportError:
            pass
import signal as real_signal
fake_signal = types.ModuleType("signal")
for k in dir(real_signal):
    if k not in ("SIGHUP", "SIGKILL", "killpg"):
        setattr(fake_signal, k, getattr(real_signal, k))
signal_calls = []
fake_signal.signal = lambda sig, handler: signal_calls.append(sig)
sys.modules["signal"] = fake_signal
del os.killpg
msvcrt = types.ModuleType("msvcrt")
msvcrt.LK_UNLCK, msvcrt.LK_LOCK, msvcrt.LK_NBLCK = 0, 1, 2
msvcrt.calls = []
msvcrt.locking = lambda fd, mode, n: msvcrt.calls.append((mode, n))
sys.modules["msvcrt"] = msvcrt
for m in ("fcntl", "pty", "termios"):
    sys.modules[m] = None
sys.platform = "win32"
sys.path.insert(0, BOARD)
import importlib.util
def load_server():
    spec = importlib.util.spec_from_file_location("board_server", os.path.join(BOARD, "board-server.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod
'

# AC8: Windows에는 fcntl·pty·termios·SIGHUP·SIGKILL·killpg가 없다 — 보드 모듈 import와 SIGHUP 무시 등록이 예외 없이 끝난다.
bw_py "$BW_WIN_PRELUDE"'
import agenda, resident_host, account_switch, account_owner_watch, groups, resident, platform_compat
bs = load_server()
assert sys.modules["fcntl"] is None and bs.hplatform.fcntl is None and bs.hplatform.msvcrt is msvcrt
platform_compat.ignore_sighup()
assert signal_calls == [], signal_calls
assert resident._alive_with(os.getpid(), "x") is False  # ps·os.kill(pid, 0)을 쓰지 않는다
' || fail "board modules import on win32 without fcntl, pty, termios, SIGHUP, SIGKILL and killpg"
pass "board modules import on Windows without POSIX-only modules and skip SIGHUP"

# AC9: agenda의 파일 잠금은 Windows에서 msvcrt.locking(LK_LOCK → LK_UNLCK, 1바이트)을 쓴다.
bw_py "$BW_WIN_PRELUDE"'
import agenda
with agenda._FileLock(os.path.join(TMP, "data", "todo.json")):
    assert msvcrt.calls == [(msvcrt.LK_LOCK, 1)], msvcrt.calls
assert msvcrt.calls == [(msvcrt.LK_LOCK, 1), (msvcrt.LK_UNLCK, 1)], msvcrt.calls
' || fail "agenda file lock uses msvcrt.locking on Windows"
pass "agenda file lock uses msvcrt.locking LK_LOCK and LK_UNLCK on Windows"

# AC10: 어댑터 실행은 Windows에서 argv[0] python3을 sys.executable로 바꾸고, 새 프로세스 그룹(creationflags)으로 띄우며,
# 시간이 넘으면 taskkill /PID <pid> /T /F로, taskkill이 실패하면 Popen.kill()로 끝낸다.
bw_py "$BW_WIN_PRELUDE"'
import subprocess, agenda
seen, runs = [], []
class FakePopen:
    def __init__(self, argv, **kw):
        self.argv, self.kw, self.pid, self.killed, self.calls = argv, kw, 4242, False, 0
        seen.append(self)
    def communicate(self, input=None, timeout=None):
        self.calls += 1
        if self.calls == 1:
            raise subprocess.TimeoutExpired(self.argv, timeout)
        return "", ""
    def kill(self):
        self.killed = True
rc = {"v": 0}
def fake_run(argv, **kw):
    runs.append(argv)
    return subprocess.CompletedProcess(argv, rc["v"], "", "")
subprocess.Popen, subprocess.run = FakePopen, fake_run
store = agenda.Store.__new__(agenda.Store)
store.data = os.path.join(TMP, "data")
src = {"folder": os.path.join(TMP, "src")}
code, out, why = store._run(src, ["python3", "-I", "x.py"], ["fetch"], 1)
p = seen[0]
assert code is None and "1초" in why, (code, why)
assert p.argv[:3] == [sys.executable, "-I", "x.py"], p.argv
assert "start_new_session" not in p.kw and p.kw.get("creationflags"), p.kw
assert runs == [["taskkill", "/PID", "4242", "/T", "/F"]], runs
assert not p.killed
rc["v"] = 1
store._run(src, ["python3", "x.py"], [], 1)
assert seen[1].killed, "Popen.kill when taskkill fails"
' || fail "agenda adapters run with creationflags and taskkill on Windows"
pass "agenda adapters use sys.executable, creationflags and taskkill /T /F (or Popen.kill) on Windows"

# 보드 서버의 claude attach 떼기(_detach)도 Windows에서는 SIGHUP·killpg 대신 taskkill /T /F로 끝낸다.
bw_py "$BW_WIN_PRELUDE"'
import subprocess
bs = load_server()
runs = []
subprocess.run = lambda argv, **kw: runs.append(argv) or subprocess.CompletedProcess(argv, 0, "", "")
class Proc:
    pid, waited = 77, False
    def wait(self, timeout=None):
        Proc.waited = True
bs._detach(Proc())
assert runs == [["taskkill", "/PID", "77", "/T", "/F"]] and Proc.waited, runs
' || fail "board server detaches claude attach with taskkill on Windows"
pass "board server detaches claude attach with taskkill on Windows"

# AC11·AC12: Windows 판정(테스트 손잡이 BOARD_LAUNCHER_PLATFORM=MINGW64_NT-10.0)이면 상주 세션 호스트를 띄우지 않고,
# 새 세션·상주 세션 시작·터미널 보내기는 "Windows에서는 아직 지원하지 않음"으로 거절하며, 기존 안내 줄(notice)에 같은 문구가 보인다.
# 세션 보기의 프로세스 환경 읽기는 ps를 부르지 않고 빈 결과를 낸다.
BOARD_LAUNCHER_PLATFORM=MINGW64_NT-10.0 bw_py '
import importlib.util, os, subprocess, sys, threading
BOARD, TMP = sys.argv[1], sys.argv[2]
sys.path.insert(0, BOARD)
def no_spawn(*a, **kw):
    raise AssertionError(f"no process on Windows: {a}")
subprocess.Popen = subprocess.run = no_spawn
import groups, resident_host
assert groups._handles_of([os.getpid()]) == {}
before = threading.active_count()
hc = resident_host.HostClient(os.path.join(TMP, "data"), lambda: None)
hc.start_watch()
assert threading.active_count() == before and not hc.wanted
msg = "Windows에서는 아직 지원하지 않음"
res = hc.start(TMP, "hi")
assert res == {"ok": False, "message": msg + " — 상주 세션"}, res
assert hc.send("res|x", "hi")["ok"] is False
assert hc.notice()["message"] == msg + " — 상주 세션·터미널 보내기", hc.notice()
assert hc.items() == []
spec = importlib.util.spec_from_file_location("board_server", os.path.join(BOARD, "board-server.py"))
bs = importlib.util.module_from_spec(spec); spec.loader.exec_module(bs)
res = bs._attach_send({"sid": "s"}, "hi", b"hi", "abcd1234", "hint", "/nonexistent")
assert res == {"ok": False, "message": msg + " — 터미널 보내기"}, res
assert bs.RESIDENTS.start(TMP, "hi")["message"].startswith(msg)
assert bs.RESIDENTS.notice()["message"].startswith(msg)
' || fail "Windows gates resident sessions and terminal send with a notice"
pass "Windows does not start the resident host, refuses resident sessions and terminal send, and shows the notice"

# 판정이 아니면(기본 macOS·Linux) 지금과 같다: 안내 없음, 손잡이 Darwin·Linux는 Windows가 아니다.
BOARD_LAUNCHER_PLATFORM=Linux bw_py '
import os, sys
sys.path.insert(0, sys.argv[1])
import platform_compat, resident_host
assert not platform_compat.is_windows()
assert resident_host.HostClient(os.path.join(sys.argv[2], "data"), lambda: None).notice() is None
' || fail "non-Windows platforms keep the resident notice empty"
pass "non-Windows platforms keep today's resident behavior"

assert_contains "$(cat "$ROOT"/changelog.d/618-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#618)" "changelog entry for #618"
pass "changelog entry for the Windows board (#618)"

# #979: .github/workflows/test.yml의 windows job이 windows-latest Git Bash에서 격리 HOME으로 보드를 띄우고(status.json·Windows 판정),
# 내 일정 할 일로 msvcrt 잠금을 타고, 끈 뒤 프로세스·포트가 남지 않음을 보며, 실패하면 server.log를 남긴다. 집계 test job이 그 결과를 묶는다.
bw_ci="$(cat "$ROOT/.github/workflows/test.yml")"
bw_job="$(sed -n '/^  windows:/,/^  [a-z]/p' <<<"$bw_ci")"
[[ -n "$bw_job" ]] || fail "test.yml has a windows job"
for bw_want in windows-latest "shell: bash" HOME HARNESS_METRICS_DIR RUNNER_TEMP \
  "board.sh open --no-browser" /status.json resident_host "Windows에서는 아직 지원하지 않음" \
  "board.sh todo" "board.sh stop" tasklist "if: failure()" server.log; do
  assert_contains "$bw_job" "$bw_want" "windows CI job: $bw_want"
done
bw_needs="$(sed -n '/^  test:/,/^  [a-z]/p' <<<"$bw_ci" | sed -nE 's/^    needs:[[:space:]]*\[(.*)\][[:space:]]*$/\1/p' | tr -d ' ')"
[[ ",$bw_needs," == *",windows,"* ]] || fail "the test job needs windows (needs=[$bw_needs])"
pass "windows CI job opens, checks, and stops the board in Git Bash (#979)"

# #979: Windows CreateProcess는 PATH보다 System32를 먼저 찾아 "bash"가 WSL 런처(System32\bash.exe)로 풀린다 —
# windows-latest에서 status.sh 출력이 비어 /status.json이 빈 응답으로 끊겼다. 보드 Python은 bash를 platform_compat.bash()로 부른다.
bw_py "$BW_WIN_PRELUDE"'
import shutil
import platform_compat
seen = []
shutil.which = lambda cmd, *a, **k: seen.append(cmd) or r"C:\Program Files\Git\usr\bin\bash.exe"
assert platform_compat.bash() == r"C:\Program Files\Git\usr\bin\bash.exe", platform_compat.bash()
assert seen and seen[0] == "bash", seen
shutil.which = lambda cmd, *a, **k: None
assert platform_compat.bash() == "bash"
' || fail "platform_compat.bash resolves bash through PATH on Windows"
bw_py '
import sys
sys.path.insert(0, sys.argv[1])
import platform_compat
assert platform_compat.bash() == "bash", platform_compat.bash()
' || fail "platform_compat.bash stays plain bash on macOS and Linux"
bw_bare="$(grep -nE '\[ *"bash" *,' "$BW_BOARD"/*.py || true)"
[[ -z "$bw_bare" ]] || fail "board Python runs bash via platform_compat.bash(): $bw_bare"
pass "board Python resolves bash through PATH on Windows, not the System32 WSL launcher (#979)"

# #979: status.sh가 JSON을 못 내면 server.log에 종료 코드와 stderr를 남긴다(빈 응답만으로는 원인을 못 본다).
bw_py "$BW_WIN_PRELUDE"'
import shutil, subprocess
bs = load_server()
shutil.which = lambda cmd, *a, **k: None
subprocess.run = lambda *a, **k: subprocess.CompletedProcess(a[0], 3, "", "jq: command not found\n")
try:
    bs._build()
except RuntimeError as e:
    assert "rc=3" in str(e) and "jq: command not found" in str(e), e
else:
    raise AssertionError("no error")
' || fail "_build reports status.sh exit code and stderr when stdout is not JSON"
pass "_build reports status.sh exit code and stderr when stdout is not JSON (#979)"

finish_tests
