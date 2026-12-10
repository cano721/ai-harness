#!/usr/bin/env python3
"""보드 Windows(Git Bash) 1단계(#618) 공용 분기. 표준 라이브러리만 쓰고 Python 3.9에서 돈다.

- is_windows(): 기능 게이트(상주 세션·터미널 보내기·ps 읽기)용. 실제 win32이거나, 테스트 손잡이
  BOARD_LAUNCHER_PLATFORM이 MINGW*·MSYS*·CYGWIN*이면 참 — macOS에서도 안내 화면을 띄워 볼 수 있게.
- 파일 잠금·프로세스 끝내기는 실제 sys.platform만 본다: 손잡이로는 msvcrt·taskkill을 흉내 낼 수 없다.
  fcntl은 POSIX에만, msvcrt는 Windows에만 있어 import 시점에 나눈다.
"""
import os, shutil, signal, subprocess, sys

if sys.platform == "win32":
    import msvcrt
    fcntl = None
else:
    import fcntl
    msvcrt = None

UNSUPPORTED = "Windows에서는 아직 지원하지 않음"
WINDOWS_PREFIXES = ("MINGW", "MSYS", "CYGWIN")


def is_windows():
    if sys.platform == "win32":
        return True
    return os.environ.get("BOARD_LAUNCHER_PLATFORM", "").upper().startswith(WINDOWS_PREFIXES)


def unsupported(feature):
    return {"ok": False, "message": f"{UNSUPPORTED} — {feature}"}


def bash():
    """하위 스크립트를 돌릴 bash. Windows CreateProcess는 PATH보다 System32를 먼저 찾아 "bash"가 WSL 런처로 풀리므로(#979)
    PATH 순서대로 찾는 shutil.which 결과(Git Bash의 bash.exe)를 쓴다."""
    if sys.platform == "win32":
        return shutil.which("bash") or "bash"
    return "bash"


def ignore_sighup():
    """터미널이 닫혀도 끝나지 않게 SIGHUP을 무시한다. Windows에는 SIGHUP이 없어 건너뛴다."""
    if hasattr(signal, "SIGHUP"):
        signal.signal(signal.SIGHUP, signal.SIG_IGN)


def _fd(f):
    return f if isinstance(f, int) else f.fileno()


def lock(f, blocking=True):
    """배타 잠금. blocking=False에서 이미 잠겨 있으면 OSError. Windows는 파일 첫 1바이트를 잠근다."""
    if fcntl is not None:
        fcntl.flock(f, fcntl.LOCK_EX | (0 if blocking else fcntl.LOCK_NB))
        return
    fd = _fd(f)
    os.lseek(fd, 0, os.SEEK_SET)
    msvcrt.locking(fd, msvcrt.LK_LOCK if blocking else msvcrt.LK_NBLCK, 1)


def unlock(f):
    if fcntl is not None:
        fcntl.flock(f, fcntl.LOCK_UN)
        return
    fd = _fd(f)
    os.lseek(fd, 0, os.SEEK_SET)
    msvcrt.locking(fd, msvcrt.LK_UNLCK, 1)


def detach_kwargs():
    """Popen에 넘길 분리 옵션: POSIX는 새 세션, Windows는 새 프로세스 그룹(Windows Popen은 start_new_session을 무시한다)."""
    if sys.platform == "win32":
        return {"creationflags": getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0x200)}
    return {"start_new_session": True}


def kill_tree(proc):
    """Windows에서 proc과 그 자식까지 끝낸다: taskkill /T /F, 실패하면 Popen.kill()."""
    try:
        r = subprocess.run(["taskkill", "/PID", str(proc.pid), "/T", "/F"], capture_output=True, text=True, timeout=10)
        if r.returncode == 0:
            return
    except (OSError, subprocess.SubprocessError):
        pass
    try:
        proc.kill()
    except OSError:
        pass
