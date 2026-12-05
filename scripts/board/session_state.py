"""세션 상태 판정과 Orca CLI 찾기의 공용 모듈(표준 라이브러리만).

보드 서버(board-server.py)와 계정 자동 전환 실행기(account_switch.py)가 같이 import한다. 실행기는 보드 창이 닫혀 있어도
LaunchAgent로 돌기 때문에, HTTP로 보드에 묻지 않고 같은 함수로 같은 판정을 내린다(#738) — 판정 기준이 한 곳이라 보드 표시와
실행기의 재개 대상이 어긋나지 않는다.
"""
import os, shutil, sys

CLOSE_LEVELS = ("idle", "ask", "waiting", "busy")  # 가벼운 순. 화면은 이 수준으로 확인창을 고르고 정리 요청에 confirm으로 싣는다


def close_level(item):
    """정리 확인 수준: idle 쉬는 중·결과 확인 · ask 본문 질문 답 대기(프로세스 idle) · waiting 질문 도구·권한 요청 대기 · busy 작업 중."""
    if not item.get("live"):
        return "idle"
    if item.get("status") == "busy" or item.get("state") == "running":
        return "busy"
    if item.get("status") != "idle" or item.get("permission"):
        return "waiting"
    return "ask" if item.get("ask") else "idle"


def orca_executable():
    """화면 읽기 프로그램과 혼동하지 않도록 현재 세션용 Orca CLI만 고른다."""
    configured = os.environ.get("ORCA_CLI_COMMAND")
    if configured:
        return configured
    if os.environ.get("ORCA_DEV_REPO_ROOT") and shutil.which("orca-dev"):
        return shutil.which("orca-dev")
    if sys.platform.startswith("linux"):
        return shutil.which("orca-ide")
    return shutil.which("orca")


def orca_path():
    """실제로 부를 수 있는 Orca CLI 경로, 없으면 None — ORCA_CLI_COMMAND가 없는 경로를 가리키면 없는 것으로 본다."""
    exe = orca_executable()
    if not exe:
        return None
    if os.sep in exe:
        return exe if os.path.isfile(exe) and os.access(exe, os.X_OK) else None
    return shutil.which(exe)
