#!/usr/bin/env python3
"""개발 PC 메모리·스왑·디스크 정리 도구 (macOS · Linux · Windows, 표준 라이브러리만).

명령
  report [--days N]        사람용 보고: 판정·기준 대비 수치·24시간 추이·자동 실행 상태·N일(기본 7) 동안 한 일·남은 후보·메모리 사용 현황
  memory                   메모리 사용 현황만: 구성(앱·고정·압축·캐시·여유)·구분별 합계·앱별 합계와 24시간 증감
  status [--json]          메모리·스왑·디스크 현황과 메모리 큰 프로세스
  scan [--json] [--fresh]  정리 후보 (auto=자동 정리 대상, manual=확인 후, keep=건드리지 않음, info=알림만)
                           --fresh: 하루 동안 다시 쓰는 저장소 목록·캐시 크기를 새로 잰다
  clean --auto [--yes]     auto 후보만 정리. --yes 없이는 무엇을 할지만 보여 준다(미리 보기)
  clean --ids a,b [--yes]  고른 후보만 다시 판정해 정리 (전체를 다시 훑지 않는다. info·keep 은 정리 안 함)
  watch                    예약 실행용. auto 정리 + 기준 넘으면 알림
  install                  예약 실행 등록 (macOS launchd · Linux systemd/cron · Windows 작업 스케줄러).
                           처음 7일은 프로세스·워크트리 모두 정리하지 않고 기록만 한다
  uninstall                예약 실행 해제. 켜지 않기로 한 것도 기록해 다시 묻지 않게 한다
"""
import glob
import json
import os
import platform
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from xml.sax.saxutils import escape as xml_escape
from concurrent.futures import ThreadPoolExecutor

OS = platform.system()  # Darwin | Linux | Windows
HOME = os.path.expanduser("~")
# 사용자 데이터는 하네스 공용 위치(~/.ai-harness) 아래에 둔다. 테스트는 HM_DATA_DIR 로 바꾼다.
DATA_DIR = os.environ.get("HM_DATA_DIR") or os.path.join(HOME, ".ai-harness")
STATE_DIR = os.path.join(DATA_DIR, "system-cleanup")
CONFIG = os.path.join(STATE_DIR, "config.json")
STATE = os.path.join(STATE_DIR, "state.json")
LOG = os.path.join(STATE_DIR, "log.jsonl")
TASK_NAME = "system-cleanup"
CRON_MARK = "# system-cleanup-managed"
# 시작 메뉴에 등록된 앱 id 로 보내야 윈도우 10·11 에서 알림이 뜬다 — PowerShell 의 id 를 빌린다
WIN_TOAST_APP = r"{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe"
SCRIPT = os.path.abspath(__file__)
# 예약 실행은 이 사본을 부른다. 플러그인 설치 경로는 업데이트 때 바뀌고 옛 경로가 지워질 수 있어서다
SCHEDULED = os.path.join(STATE_DIR, "bin", "cleanup.py")


REFETCH = "다음 빌드·설치 때 다시 받음, 그때 느려짐"


def _cache_defaults():
    """[이름, 경로, 지우면 어떻게 되나, 쓰는 중인지 볼 프로세스 패턴들]. 휴지통은 내용만 비운다."""
    local = os.environ.get("LOCALAPPDATA", os.path.join(HOME, "AppData", "Local"))
    gradle = ["gradle", "GradleDaemon", r"\bidea\b", "studio"]
    js = [r"\bnpm\b", r"\byarn\b", r"\bpnpm\b", r"\bnpx\b"]
    common = [
        ["Gradle 캐시", "~/.gradle/caches", REFETCH + ". IDE 는 다시 sync 해야 함", gradle],
        ["Gradle 배포판", "~/.gradle/wrapper/dists", REFETCH, gradle],
        ["Maven 저장소", "~/.m2/repository", "되돌릴 수 없음 — mvn install 로 넣은 로컬·SNAPSHOT 모듈은 원격에 없을 수 있음", [r"\bmvn\b", "maven", r"\bidea\b"]],
        ["npm 캐시", "~/.npm/_cacache", REFETCH, js],
        ["Yarn berry 캐시", "~/.yarn/berry/cache", REFETCH + ". 전역 캐시를 쓰는 Yarn PnP 프로젝트는 떠 있는 서버가 깨질 수 있음", js + ["node"]],
        ["pnpm 저장소", "~/.local/share/pnpm/store", REFETCH, js],
        ["Playwright 브라우저", "~/.cache/ms-playwright" if OS != "Darwin" else "~/Library/Caches/ms-playwright", "다음 테스트 전 npx playwright install 필요", ["playwright"]],
    ]
    if OS == "Darwin":
        return common + [
            ["Yarn 캐시", "~/Library/Caches/Yarn", REFETCH, js],
            ["pip 캐시", "~/Library/Caches/pip", REFETCH, [r"\bpip"]],
            ["Homebrew 캐시", "~/Library/Caches/Homebrew", "설치 파일 보관분. 다시 받음", [r"\bbrew\b"]],
            ["Xcode DerivedData", "~/Library/Developer/Xcode/DerivedData", "다음 Xcode 빌드가 처음부터", ["Xcode", "xcodebuild"]],
            ["휴지통", "~/.Trash", "되돌릴 수 없음 — 휴지통을 비움", []],
        ]
    if OS == "Windows":
        return common + [
            ["Yarn 캐시", os.path.join(local, "Yarn", "Cache"), REFETCH, js],
            ["npm 캐시", os.path.join(local, "npm-cache"), REFETCH, js],
            ["pip 캐시", os.path.join(local, "pip", "Cache"), REFETCH, [r"\bpip"]],
        ]
    return common + [
        ["Yarn 캐시", "~/.cache/yarn", REFETCH, js],
        ["pip 캐시", "~/.cache/pip", REFETCH, [r"\bpip"]],
        ["휴지통", "~/.local/share/Trash", "되돌릴 수 없음 — 휴지통을 비움", []],
    ]


DEFAULT_CONFIG = {
    "process_mode": "auto",          # auto | dry-run
    "process_dry_run_until": None,   # epoch. 지나면 process_mode 를 auto 로 본다
    "worktree_mode": "dry-run",      # auto | dry-run
    "worktree_dry_run_until": None,  # epoch. 지나면 worktree_mode 를 auto 로 본다
    # macOS 는 스왑 전체 크기가 필요할 때마다 늘어 비율이 늘 높다 — 맥은 스왑 대신 OS 의 메모리 압박 단계를 본다
    "thresholds": {"mem_free_pct": 20, "swap_used_pct": 75, "disk_free_gb": 40},
    "alert_cooldown_min": 120,
    "interval_min": 60,         # 예약 실행 간격 — 매번은 수치만 보고 기준 넘으면 알림(1초 미만)
    "cleanup_every_hours": 24,  # 후보 찾기·정리(1~3분, 디스크 읽기 많음)는 이 간격으로만
    "worktree_idle_hours": 24,
    # 디스크 여유가 이보다 적으면 시험 기간(dry-run)이어도 자동 대상 워크트리를 지운다
    "emergency_disk_free_gb": 10,
    # 다시 만들 수 있는 무시 파일 패턴 추가(정규식, 경로 기준). 여기 맞는 파일은 "로컬 파일"로 치지 않는다
    "regen_extra": [],
    # 브랜치 커밋이 원격에 없어도 squash 머지로 내용이 이미 들어간 원격 브랜치를 찾을 때 볼 이름
    "landed_branch_patterns": [r"^(main|master|develop)$", r"^(release|hotfix)/"],
    "landed_branch_days": 90,
    "scan_cache_hours": 24,     # 저장소 목록·캐시 크기를 다시 쓰는 시간
    "scan_workers": 6,
    "process_idle_hours": 1,
    "cache_min_gb": 1,
    # 비우면 Claude 가 작업한 프로젝트 경로(.claude.json)와 임시 폴더에서 찾는다
    "roots": [],
    "extra_roots": [],
    # 부모를 잃으면 쓸모없는 개발 도구 프로세스만 대상으로 한다. 명령줄의 앞부분(실행 파일·스크립트 이름)에만 맞춘다
    "dev_process_patterns": [
        "next-router-worker", "next-server", r"\bnext dev\b", "jest-worker", r"\bvite\b", "webpack",
        "esbuild", r"\bturbo\b", "storybook", r"\buvicorn\b.*--reload", r"\bflask run\b",
        "GradleWorkerMain", "Gradle Test Executor", "surefire",
        # 에이전트 세션이 죽고 남은 MCP 서버, 테스트 도구가 남긴 헤드리스 브라우저
        "modelcontextprotocol", r"mcp-server", "ms-playwright", "puppeteer",
    ],
    # 파일이 바뀔 때까지 조용히 기다리는 게 정상인 감시 도구 — 쉬어 보여도 쓰는 중일 수 있어 확인 후 정리로만
    "watch_patterns": [r"\btsc\b.*--watch", r"--watch\b", r"\bvitest\b", r"\bnodemon\b", r"\bts-node-dev\b",
                       r"\bdotnet watch\b", r"\bcargo watch\b"],
    "watch_idle_hours": 12,
    "daemon_patterns": ["GradleDaemon", "KotlinCompileDaemon"],
    "build_client_patterns": ["GradleWrapperMain", "gradle-launcher", r"org\.gradle\.launcher\.GradleMain"],
    "caches": _cache_defaults(),
}


# ---------- 공통 ----------

# 윈도우에서 pythonw 로 돌 때 명령마다 콘솔 창이 번쩍이지 않게
NO_WINDOW = {"creationflags": 0x08000000} if OS == "Windows" else {}


def run(args, timeout=60):
    return run_ok(args, timeout)[1]


def run_ok(args, timeout=60):
    """(성공 여부, 출력). 명령이 없거나 시간 초과면 (False, "")."""
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=timeout,
                           encoding="utf-8", errors="ignore", **NO_WINDOW)
        return r.returncode == 0, r.stdout
    except Exception:
        return False, ""


def ps(script, timeout=60):
    # 콘솔 코드 페이지(cp949 등) 대신 UTF-8 로 받아야 한글 경로가 깨지지 않는다
    return run(["powershell", "-NoProfile", "-NonInteractive", "-Command",
                "[Console]::OutputEncoding=[Text.Encoding]::UTF8; " + script], timeout=timeout)


def warn(msg):
    if sys.stderr is not None:  # pythonw 에서는 None
        sys.stderr.write("경고: " + msg + "\n")
    try:
        log({"action": "warn", "msg": msg})
    except Exception:
        pass


def load_config():
    cfg = json.loads(json.dumps(DEFAULT_CONFIG))
    if os.path.exists(CONFIG):
        try:
            with open(CONFIG, encoding="utf-8") as f:
                user = json.load(f)
            for k, v in user.items():
                if isinstance(v, dict) and isinstance(cfg.get(k), dict):
                    cfg[k].update(v)
                else:
                    cfg[k] = v
        except Exception as e:
            warn("설정 파일을 읽지 못해 기본값을 씁니다 (%s): %s" % (CONFIG, e))
    # 모양이 틀린 값은 기본값으로 되돌린다 — 매시간 같은 오류로 정리가 멈추지 않게
    for k, v in DEFAULT_CONFIG.items():
        if type(cfg.get(k)) is not type(v) and v is not None and not (isinstance(v, (int, float)) and isinstance(cfg.get(k), (int, float))):
            warn("설정 %s 의 모양이 틀려 기본값을 씁니다: %r" % (k, cfg.get(k)))
            cfg[k] = json.loads(json.dumps(v))
    caches = []
    for c in cfg["caches"]:
        if isinstance(c, list) and len(c) >= 2 and all(isinstance(x, str) for x in c[:2]):
            caches.append([c[0], c[1], c[2] if len(c) > 2 and isinstance(c[2], str) else REFETCH,
                           c[3] if len(c) > 3 and isinstance(c[3], list) else []])
        else:
            warn("caches 항목 모양이 틀려 건너뜁니다: %r" % (c,))
    cfg["caches"] = caches
    for k in ("process", "worktree"):
        until = cfg.get(k + "_dry_run_until")
        if cfg.get(k + "_mode") == "dry-run" and until and time.time() > until:
            cfg[k + "_mode"] = "auto"
    global REGEN_EXTRA
    REGEN_EXTRA = pattern(cfg.get("regen_extra"))
    return cfg


REGEN_EXTRA = None


def pattern(patterns):
    """패턴 목록을 정규식 하나로. 비었거나 전부 잘못됐으면 None — 빈 정규식은 모든 프로세스와 일치하므로 쓰지 않는다."""
    ok = []
    for p in patterns or []:
        if not p:
            continue
        try:
            re.compile(p)
            ok.append(p)
        except re.error as e:
            warn("잘못된 패턴은 건너뜁니다: %r (%s)" % (p, e))
    return re.compile("|".join("(?:%s)" % p for p in ok)) if ok else None


class Lock(object):
    """예약 실행과 수동 실행이 겹쳐 같은 대상을 두 번 정리하지 않게 한다."""

    def __init__(self):
        self.path = os.path.join(STATE_DIR, "run.lock")
        self.held = False

    def __enter__(self):
        os.makedirs(STATE_DIR, exist_ok=True)
        for _ in range(2):
            try:
                fd = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
                os.write(fd, str(os.getpid()).encode())
                os.close(fd)
                self.held = True
                return self
            except FileExistsError:
                try:
                    with open(self.path) as f:
                        owner = int(f.read().strip() or 0)
                except (OSError, ValueError):
                    owner = 0
                if owner and pid_alive(owner) and time.time() - os.path.getmtime(self.path) < 3600:
                    return self
                try:
                    with open(self.path) as f:  # 그 사이 다른 실행이 새로 잡았으면 지우지 않는다
                        if int(f.read().strip() or 0) != owner:
                            return self
                    os.remove(self.path)  # 죽은 실행이 남긴 잠금
                except OSError:
                    pass
        return self

    def __exit__(self, *a):
        if self.held:
            try:
                os.remove(self.path)
            except OSError:
                pass


def pid_alive(pid):
    if OS == "Windows":
        return str(pid) in run(["tasklist", "/FI", "PID eq %d" % pid, "/NH"])
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def save_json(path, data):
    os.makedirs(STATE_DIR, exist_ok=True)
    # 임시 파일 이름을 실행마다 달리 한다 — 잠금 없이 도는 명령과 예약 실행이 겹쳐도 서로의 임시 파일을 옮기지 않게
    fd, tmp = tempfile.mkstemp(dir=STATE_DIR, prefix=os.path.basename(path) + ".")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
        os.replace(tmp, path)
    except Exception:
        try:
            os.remove(tmp)
        except OSError:
            pass
        raise


def log(entry):
    os.makedirs(STATE_DIR, exist_ok=True)
    try:
        if os.path.getsize(LOG) > 5 * 1048576:  # 5MB 넘으면 한 벌만 남기고 새로 쓴다
            os.replace(LOG, LOG + ".1")
    except OSError:
        pass
    entry["at"] = time.strftime("%Y-%m-%d %H:%M:%S")
    with open(LOG, "a", encoding="utf-8") as f:
        f.write(json.dumps(entry, ensure_ascii=False) + "\n")


def human(n):
    n = float(n)
    for unit in ["B", "KB", "MB", "GB", "TB"]:
        if abs(n) < 1024 or unit == "TB":
            return ("%.1f%s" if unit in ("GB", "TB") else "%d%s") % (n, unit)
        n /= 1024.0


def dir_size(path):
    if OS != "Windows":
        out = run(["du", "-sk", path], timeout=300)
        try:
            return int(out.split()[0]) * 1024
        except Exception:
            return 0  # du 가 시간 초과면 직접 세도 더 느리다 — 크기 모름(0)으로 둔다
    total = 0
    for dp, dn, fn in os.walk(path, onerror=lambda e: None):
        for f in fn:
            try:
                total += os.lstat(os.path.join(dp, f)).st_size
            except OSError:
                pass
    return total


# ---------- 운영체제별: 메모리 ----------

def mac_pressure():
    """macOS 메모리 압박 단계: 1 보통, 2 경고, 4 위험 (활동 모니터의 메모리 압력 색과 같은 값). 모르면 None."""
    out = run(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"]).strip()
    return int(out) if out.isdigit() else None


def memory():
    """(전체 바이트, 여유 %, 스왑 사용 MB, 스왑 전체 MB)"""
    if OS == "Darwin":
        total = int(run(["sysctl", "-n", "hw.memsize"]).strip() or 0)
        m = re.search(r"free percentage:\s*(\d+)%", run(["memory_pressure"]))
        free_pct = int(m.group(1)) if m else None
        sw = run(["sysctl", "-n", "vm.swapusage"])
        st = re.search(r"total = ([\d.]+)M", sw)
        su = re.search(r"used = ([\d.]+)M", sw)
        return total, free_pct, float(su.group(1)) if su else 0.0, float(st.group(1)) if st else 0.0
    if OS == "Linux":
        info = {}
        try:
            with open("/proc/meminfo") as f:
                for line in f:
                    k, v = line.split(":", 1)
                    info[k] = int(v.split()[0]) * 1024
        except Exception:
            pass
        total = info.get("MemTotal", 0)
        avail = info.get("MemAvailable", 0)
        st, sf = info.get("SwapTotal", 0), info.get("SwapFree", 0)
        return total, round(avail * 100 / total) if total else None, (st - sf) / 1048576.0, st / 1048576.0
    # Windows
    out = ps("$o=Get-CimInstance Win32_OperatingSystem; $u=(Get-CimInstance Win32_PageFileUsage | "
             "Measure-Object -Property CurrentUsage -Sum).Sum; $a=(Get-CimInstance Win32_PageFileUsage | "
             "Measure-Object -Property AllocatedBaseSize -Sum).Sum; "
             "@{total=$o.TotalVisibleMemorySize;free=$o.FreePhysicalMemory;swapUsed=$u;swapTotal=$a} | ConvertTo-Json")
    try:
        d = json.loads(out)
        total = int(d["total"]) * 1024
        free_pct = round(int(d["free"]) * 100 / int(d["total"]))
        return total, free_pct, float(d.get("swapUsed") or 0), float(d.get("swapTotal") or 0)
    except Exception:
        return 0, None, 0.0, 0.0


# ---------- 운영체제별: 프로세스 ----------

def _clock_seconds(s):
    s = s.strip().replace(",", ".")
    days = 0
    if "-" in s:
        d, s = s.split("-", 1)
        days = int(d)
    parts = [float(p) for p in s.split(":")]
    while len(parts) < 3:
        parts.insert(0, 0.0)
    return days * 86400 + parts[0] * 3600 + parts[1] * 60 + parts[2]


def processes():
    """[{pid, ppid, age(초), cpu_avg(%: 누적 CPU 시간/수명), mem(바이트), cmd, orphan}]"""
    rows = []
    if OS == "Windows":
        out = ps("Get-CimInstance Win32_Process | ForEach-Object { [pscustomobject]@{pid=$_.ProcessId;"
                 "ppid=$_.ParentProcessId;cmd=$(if($_.CommandLine){$_.CommandLine}else{$_.Name});"
                 "mem=$_.WorkingSetSize;cpu=(($_.UserModeTime+$_.KernelModeTime)/1e7);"
                 "age=$(if($_.CreationDate){[int]((Get-Date)-$_.CreationDate).TotalSeconds}else{0})} } "
                 "| ConvertTo-Json -Compress", timeout=120)
        try:
            data = json.loads(out)
        except Exception:
            data = []
        for d in data if isinstance(data, list) else [data]:
            age = int(d.get("age") or 0)
            rows.append({"pid": int(d["pid"]), "ppid": int(d.get("ppid") or 0), "age": age,
                         "cpu_avg": float(d.get("cpu") or 0) * 100 / age if age else 100.0,
                         "mem": int(d.get("mem") or 0), "cmd": d.get("cmd") or "", "start": time.time() - age})
    else:
        out = run(["ps", "-axo", "pid=,ppid=,etime=,time=,rss=,command="])
        for line in out.splitlines():
            parts = line.split(None, 5)
            if len(parts) < 6:
                continue
            try:
                age = _clock_seconds(parts[2])
                cpu = _clock_seconds(parts[3])
                rows.append({"pid": int(parts[0]), "ppid": int(parts[1]), "age": age,
                             "cpu_avg": cpu * 100 / age if age else 100.0,
                             "mem": int(parts[4]) * 1024, "cmd": parts[5], "start": time.time() - age})
            except ValueError:
                continue
    by_pid = dict((r["pid"], r) for r in rows)
    for r in rows:
        # 부모가 끝나 고아가 됨: 유닉스는 init/launchd(1)에 붙고, 리눅스 데스크톱은 systemd --user 가 넘겨받는다.
        # 윈도우는 부모 pid 가 사라진다
        if OS == "Windows":
            r["orphan"] = r["ppid"] not in by_pid
        else:
            parent = by_pid.get(r["ppid"])
            reaper = parent is not None and re.search(r"(^|/)(systemd|init|launchd)( |$)", parent["cmd"]) is not None
            r["orphan"] = r["ppid"] in (0, 1) or reaper
    return rows


def proc_cmd(pid):
    """지금 그 pid 의 명령줄. 정리 직전 pid 가 다른 프로세스로 재사용됐는지 확인할 때 쓴다."""
    if OS == "Windows":
        return ps("(Get-CimInstance Win32_Process -Filter 'ProcessId=%d').CommandLine" % pid).strip()
    return run(["ps", "-o", "command=", "-p", str(pid)]).strip()


def recent_cpu(pid, seconds=2):
    """잠깐 지켜본 CPU 사용률. 누적 평균만으로는 막 다시 일하기 시작한 프로세스를 놓친다."""
    def cputime():
        if OS == "Windows":
            out = ps("(Get-Process -Id %d).TotalProcessorTime.TotalSeconds" % pid).strip()
            try:
                return float(out)
            except ValueError:
                return None
        if OS == "Linux":
            # ps 의 time 은 초 단위라 2초 차이를 못 잰다 — 클럭 틱으로 읽는다
            try:
                with open("/proc/%d/stat" % pid) as f:
                    fields = f.read().rsplit(")", 1)[1].split()
                return (int(fields[11]) + int(fields[12])) / float(os.sysconf("SC_CLK_TCK"))
            except Exception:
                return None
        out = run(["ps", "-o", "time=", "-p", str(pid)]).strip()
        return _clock_seconds(out) if out else None
    a = cputime()
    time.sleep(seconds)
    b = cputime()
    if a is None or b is None:
        return 0.0
    return (b - a) * 100 / seconds


def tcp_pids(established_only=False):
    """TCP 소켓을 가진 pid 집합. established_only 면 연결이 맺어진 것만(대기 포트 제외).
    조회하지 못하면 None — 빈 집합으로 두면 모든 프로세스가 "포트 없음"으로 통과해 버린다."""
    pids = set()
    if OS == "Windows":
        flt = " -State Established" if established_only else ""
        out = ps("Get-NetTCPConnection%s | Select-Object -ExpandProperty OwningProcess" % flt)
        for l in out.split():
            if l.isdigit():
                pids.add(int(l))
    elif shutil.which("lsof"):
        args = ["lsof", "-nP", "-iTCP", "-Fp"] + (["-sTCP:ESTABLISHED"] if established_only else [])
        out = run(args, timeout=90)
        for l in out.splitlines():
            if l.startswith("p") and l[1:].isdigit():
                pids.add(int(l[1:]))
    elif shutil.which("ss"):
        out = run(["ss", "-tnp", "state", "established"] if established_only else ["ss", "-tanp"])
        for m in re.finditer(r"pid=(\d+)", out):
            pids.add(int(m.group(1)))
    else:
        return None
    # 개발 PC 에 TCP 소켓이 하나도 없을 수는 없다 — 비었으면 조회 실패로 본다
    return pids or None


def descendants(pid, procs):
    kids = {}
    for p in procs:
        kids.setdefault(p["ppid"], []).append(p["pid"])
    out, stack = [], list(kids.get(pid, []))
    while stack:
        x = stack.pop()
        if x not in out:
            out.append(x)
            stack.extend(kids.get(x, []))
    return out


def tree_busy(pid, procs, tcp, seconds=2):
    """그 프로세스나 자식 중 하나라도 포트를 쥐었거나 일하고 있으면 쓰는 중.
    nodemon·next dev 같은 감독 프로세스는 포트를 자식이 연다."""
    tree = [pid] + descendants(pid, procs)
    if any(x in tcp for x in tree):
        return True
    return any(recent_cpu(x, seconds) >= 1.0 for x in tree[:8])


def kill_proc(pid):
    if OS == "Windows":
        run(["taskkill", "/PID", str(pid), "/T", "/F"])
        time.sleep(1)
        return str(pid) not in run(["tasklist", "/FI", "PID eq %d" % pid, "/NH"])
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        return True
    except PermissionError:
        return False
    for _ in range(10):
        time.sleep(0.5)
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
    try:
        os.kill(pid, signal.SIGKILL)
        time.sleep(1)
        os.kill(pid, 0)
        return False
    except ProcessLookupError:
        return True


def cwd_paths():
    """프로세스 작업 폴더 목록. 조회하지 못하면 None — 이 프로세스도 작업 폴더가 있어 성공하면 비지 않는다.
    None 이면 워크트리를 자동으로 지우지 않는다(윈도우는 조회 수단이 없어 늘 None)."""
    paths = []
    if OS == "Darwin" or (OS == "Linux" and shutil.which("lsof")):
        out = run(["lsof", "-nP", "-d", "cwd", "-Fn"], timeout=60)
        paths = [l[1:] for l in out.splitlines() if l.startswith("n/")]
    elif OS == "Linux":
        for p in glob.glob("/proc/[0-9]*/cwd"):
            try:
                paths.append(os.readlink(p))
            except OSError:
                pass
    return [os.path.realpath(p) for p in paths] or None


# ---------- 운영체제별: 알림 ----------

def notify(title, msg):
    try:
        log({"action": "notify", "title": title, "msg": msg})  # report 가 "보낸 알림"을 보여 준다
    except Exception:
        pass
    if OS == "Darwin":
        run(["osascript", "-e", "display notification %s with title %s" % (json.dumps(msg), json.dumps(title))])
    elif OS == "Linux":
        if shutil.which("notify-send"):
            run(["notify-send", title, msg])
    else:
        t, m = title.replace("'", "''"), msg.replace("'", "''")
        ps("[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType=WindowsRuntime] | Out-Null;"
           "$x=[Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent([Windows.UI.Notifications.ToastTemplateType]::ToastText02);"
           "$t=$x.GetElementsByTagName('text'); $t.Item(0).AppendChild($x.CreateTextNode('%s')) | Out-Null;"
           "$t.Item(1).AppendChild($x.CreateTextNode('%s')) | Out-Null;"
           "[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('%s').Show("
           "[Windows.UI.Notifications.ToastNotification]::new($x))" % (t, m, WIN_TOAST_APP))


# ---------- 현황 ----------

JAVA_NAMES = [("GradleDaemon", "Gradle 데몬"), ("KotlinCompileDaemon", "Kotlin 데몬"),
              ("GradleWorkerMain", "Gradle 테스트 작업자"), ("GradleWrapperMain", "Gradle 빌드"),
              ("idea.", "IntelliJ"), ("org.jetbrains", "JetBrains 도구")]


def _short(cmd):
    first = cmd.split(" -")[0].strip().strip('"')
    name = re.split(r"[\\/]", first)[-1] or cmd[:40]
    if name.lower().startswith("java"):
        # 옵션이 길어 앞부분으로는 무엇인지 모른다 — 실행 클래스·jar 로 이름 붙인다
        for key, label in JAVA_NAMES:
            if key in cmd:
                v = re.search(r"gradle-(?:daemon-main-|launcher-)?(\d+\.\d+(?:\.\d+)?)", cmd)
                return label + (" " + v.group(1) if v and "Gradle" in label else "")
        toks = [t for t in cmd.split() if not t.startswith("-")]
        jar = re.search(r"-jar\s+(\S+)", cmd)
        main = jar.group(1) if jar else (toks[-1] if len(toks) > 1 else "")
        return ("java " + re.split(r"[\\/]", main)[-1])[:70]
    if name.lower().startswith(("node", "python")):
        return (name + " " + cmd[len(first):].strip())[:70]
    return name[:70]


def status(procs=None):
    total, free_pct, swap_used, swap_total = memory()
    du = shutil.disk_usage(HOME)
    procs = procs if procs is not None else processes()
    if OS == "Darwin":
        # macOS 는 압축·스왑된 몫이 커서 rss 로는 큰 프로세스를 못 찾는다 — top 의 MEM(실제 점유량)을 쓴다
        mult = {"B": 1, "K": 1024, "M": 1048576, "G": 1073741824}
        byname = dict((p["pid"], p) for p in procs)
        for line in run(["top", "-l", "1", "-o", "mem", "-stats", "pid,mem"]).splitlines():   # 전부(앱별 합계에 씀, 1초 안쪽)
            m = re.match(r"\s*(\d+)\s+([\d.]+)([BKMG])\+?-?\s*$", line)
            if m and int(m.group(1)) in byname:
                byname[int(m.group(1))]["mem"] = int(float(m.group(2)) * mult[m.group(3)])
    top = sorted(procs, key=lambda p: p["mem"], reverse=True)[:12]
    return {
        "os": OS,
        "mem_total_gb": round(total / 1073741824.0, 1),
        "mem_free_pct": free_pct,
        "swap_used_mb": round(swap_used),
        "swap_total_mb": round(swap_total),
        "swap_used_pct": round(swap_used * 100 / swap_total) if swap_total else 0,
        "pressure": mac_pressure() if OS == "Darwin" else None,
        "disk_free_gb": round(du.free / 1073741824.0, 1),
        "disk_total_gb": round(du.total / 1073741824.0, 1),
        "top": [{"pid": p["pid"], "name": _short(p["cmd"]), "mem": p["mem"]} for p in top],
        "apps": app_totals(procs),
    }


# ---------- 메모리 사용 현황 ----------

SYSTEM_RE = re.compile(r"^(WindowServer|kernel_task|launchd|mds|mds_stores|mdworker|coreaudiod|systemd|Xorg|dwm\.exe|"
                       r"csrss\.exe|MsMpEng\.exe|System|loginwindow|opendirectoryd|backupd|cloudd|bird|photoanalysisd|"
                       r"spotlightknowledged|corespotlightd|softwareupdated|trustd|syspolicyd|Finder|Dock|SystemUIServer)\b")
DEV_RE = re.compile(r"^(claude|codex|node|next|vite|jest|webpack|esbuild|turbo|eslint|tsc|tsserver|python|uvicorn|java|Gradle|Kotlin|"
                    r"IntelliJ|JetBrains|idea|Code|Cursor|Electron|Docker|com\.docker|qemu|git|cargo|rustc|rust-analyzer|"
                    r"Orca|Xcode|Simulator|whisper|whisper-server|tsh|teleport|ollama)\b", re.I)


def kind_of(name, cfg=None, hint=None):
    if hint:
        return hint
    if SYSTEM_RE.search(name):
        return "system"
    dev = pattern(list(cfg["dev_process_patterns"]) + list(cfg["daemon_patterns"])) if cfg else None
    if DEV_RE.search(name) or (dev and dev.search(name)):
        return "dev"
    return "app"


KIND_LABEL = {"system": "시스템", "dev": "개발 도구·에이전트", "app": "앱"}
INTERP = re.compile(r"^(node|python\d*(\.\d+)?|ruby|deno|bun)$", re.I)


SYS_DIRS = ("/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "/usr/lib/systemd/",
            "C:\\Windows\\", "c:\\windows\\")


def exe_path(cmd):
    """명령줄에서 실행 파일 경로. "/Library/Application Support/..." 처럼 공백 있는 경로는 실제로 있는 데까지 이어 붙인다."""
    cmd = cmd.strip()
    if cmd.startswith('"'):
        return cmd[1:].split('"', 1)[0]
    toks = cmd.split(" ")
    if cmd.startswith("/") or re.match(r"[A-Za-z]:\\", cmd):
        for i in range(len(toks), 0, -1):
            cand = " ".join(toks[:i])
            if os.path.isfile(cand):
                return cand
    return toks[0]


def app_key(cmd):
    """프로세스 → 앱 이름. 앱 묶음(.app)은 바깥 앱 이름으로(헬퍼·렌더러를 합침), 인터프리터는 실행한 스크립트 이름으로."""
    m = re.search(r"/([^/]+?)\.app(?=/|$| )", cmd)
    if m:
        return m.group(1)
    name = _short(cmd)
    if name.lower().startswith("java"):
        return name.split(" ")[0] if name == "java" else name
    exe = exe_path(cmd)
    base = re.split(r"[\\/]", exe)[-1] or name
    base = re.sub(r"\.exe$", "", base, flags=re.I)
    if INTERP.match(base):
        toks = [t for t in cmd.split()[1:] if not t.startswith("-")]
        if toks:
            script = re.split(r"[\\/]", toks[0])[-1]
            # node_modules/.bin/next, dist/bin/next.js 같은 경로는 패키지 이름이 더 알아보기 쉽다
            pkg = re.search(r"node_modules/(@[^/]+/[^/]+|[^/.][^/]*)/", toks[0])
            return (pkg.group(1) if pkg else re.sub(r"\.(c|m)?js$|\.py$", "", script))[:40] + " (%s)" % base.lower()
    return base[:40]


def app_totals(procs):
    """앱별 합계 [{name, mem, n}] 큰 순서. macOS 는 status() 가 채운 실제 점유량(압축·스왑 포함)을 쓴다."""
    acc = {}
    for p in procs:
        if p["cmd"].startswith("<defunct>") or not p["mem"]:
            continue
        k = app_key(p["cmd"])
        exe = exe_path(p["cmd"])
        # 구분 힌트: OS 폴더에서 뜬 것은 시스템, 인터프리터(node·python)로 뜬 것은 개발 도구
        hint = "system" if exe.startswith(SYS_DIRS) else "dev" if k.endswith(("(node)", "(python)", "(python3)", "(bun)", "(deno)")) else None
        a = acc.setdefault(k, {"name": k, "mem": 0, "n": 0, "kind": hint})
        a["mem"] += p["mem"]
        a["n"] += 1
    return sorted(acc.values(), key=lambda a: -a["mem"])


def mem_breakdown():
    """메모리 구성 [(이름, 바이트, 설명)]. macOS 는 활동 모니터와 같은 계산, Linux 는 /proc/meminfo. 모르면 []."""
    if OS == "Darwin":
        vm = run(["vm_stat"])
        ps_ = re.search(r"page size of (\d+)", vm)
        page = int(ps_.group(1)) if ps_ else 16384
        def g(label):
            m = re.search(r"%s:\s+(\d+)" % re.escape(label), vm)
            return int(m.group(1)) if m else 0
        internal = int(run(["sysctl", "-n", "vm.page_pageable_internal_count"]).strip() or 0)
        purge = g("Pages purgeable")
        app_ = max(0, internal - purge) * page
        wired = g("Pages wired down") * page
        comp = g("Pages occupied by compressor") * page
        cached = (g("File-backed pages") + purge) * page
        free = (g("Pages free") + g("Pages speculative")) * page
        return [("앱 메모리", app_, "앱이 직접 쓰는 몫"), ("고정(wired)", wired, "커널·드라이버 — 줄일 수 없음"),
                ("압축", comp, "자주 안 쓰는 앱 메모리를 눌러 담은 몫 — 크면 메모리가 모자라다는 뜻"),
                ("파일 캐시", cached, "최근 읽은 파일 — 필요하면 OS 가 바로 비움"), ("여유", free, "비어 있음")]
    if OS == "Linux":
        info = {}
        try:
            with open("/proc/meminfo") as f:
                for line in f:
                    k, v = line.split(":", 1)
                    info[k] = int(v.split()[0]) * 1024
        except Exception:
            return []
        cache = info.get("Buffers", 0) + info.get("Cached", 0) + info.get("SReclaimable", 0)
        used = info.get("MemTotal", 0) - info.get("MemFree", 0) - cache
        return [("앱 메모리", max(0, used), "앱·커널이 쓰는 몫"), ("공유(tmpfs 등)", info.get("Shmem", 0), "앱 메모리에 포함"),
                ("파일 캐시", cache, "필요하면 OS 가 바로 비움"), ("여유", info.get("MemFree", 0), "비어 있음")]
    return []


def memory_section(st, state, cfg):
    """보고서의 "메모리 사용 현황" 부분(마크다운 줄 목록)."""
    out = []
    p = out.append
    total = st["mem_total_gb"] * 1073741824
    p("## 메모리 사용 현황 (전체 %sGB)" % st["mem_total_gb"])
    parts = mem_breakdown()
    if parts:
        p("| 구성 | 크기 | 비율 | 뜻 |")
        p("|---|---|---|---|")
        for name, b, desc in parts:
            p("| %s | %s | %d%% | %s |" % (name, human(b), round(b * 100 / total) if total else 0, desc))
        if st["os"] == "Darwin":
            p("- 스왑(디스크로 내린 몫): %s / %s" % (human(st["swap_used_mb"] * 1048576), human(st["swap_total_mb"] * 1048576)))
        p("")
    apps = st.get("apps") or []
    by_kind = {}
    for a in apps:
        k = kind_of(a["name"], cfg, a.get("kind"))
        b = by_kind.setdefault(k, {"mem": 0, "n": 0})
        b["mem"] += a["mem"]
        b["n"] += a["n"]
    if by_kind:
        if st["os"] == "Darwin":
            p("앱별 메모리는 압축·스왑된 몫까지 센 값이라 합계가 전체 메모리보다 클 수 있어요.")
            p("")
        p("| 구분 | 합계 | 프로세스 |")
        p("|---|---|---|")
        for k in ("dev", "app", "system"):
            if k in by_kind:
                p("| %s | %s | %d개 |" % (KIND_LABEL[k], human(by_kind[k]["mem"]), by_kind[k]["n"]))
        p("")
    # 24시간 전(20~28시간 전 기록 중 가장 가까운 것)과 비교
    past = None
    for h in state.get("history", []):
        age = time.time() - h.get("t", 0)
        if h.get("apps") and 20 * 3600 <= age <= 28 * 3600 and (past is None or abs(age - 86400) < abs(time.time() - past["t"] - 86400)):
            past = h
    prev = dict(past["apps"]) if past else {}
    p("| 앱 (헬퍼·렌더러 합침) | 메모리 | 프로세스 | 24시간 전보다 | 구분 |")
    p("|---|---|---|---|---|")
    for a in apps[:12]:
        if a["name"] in prev:
            d = a["mem"] - prev[a["name"]]
            delta = ("+" if d >= 0 else "-") + human(abs(d))
        else:
            delta = "새로 뜸" if past else "기록 없음"
        p("| %s | %s | %d개 | %s | %s |" % (a["name"], human(a["mem"]), a["n"], delta, KIND_LABEL[kind_of(a["name"], cfg, a.get("kind"))]))
    if past:
        gone = [(k, v) for k, v in prev.items() if k not in set(a["name"] for a in apps)]
        gone.sort(key=lambda x: -x[1])
        if gone[:3]:
            p("- 24시간 전엔 컸는데 지금 없는 앱: " + ", ".join("%s(%s)" % (k, human(v)) for k, v in gone[:3]))
    p("")
    return out


# ---------- 후보: 프로세스 ----------

def process_candidates(cfg, procs):
    cands = []
    dev = pattern(cfg["dev_process_patterns"])
    watch = pattern(cfg.get("watch_patterns"))
    daemon = pattern(cfg["daemon_patterns"])
    if dev is None and daemon is None and watch is None:
        return cands
    idle_sec = cfg["process_idle_hours"] * 3600
    me = os.getpid()
    tcp = None
    connected = None
    for p in procs:
        if p["pid"] == me:
            continue
        # java 는 실행 클래스(명령줄 전체), 그 밖은 실행 파일 이름에만 맞춘다 — 인자에 데몬 이름이 든 다른 프로그램은 빼려고
        dm = daemon.search(daemon_target(p["cmd"])) if daemon is not None else None
        if dm:
            # 빌드 클라이언트는 데몬과 로컬 TCP 로 연결돼 있다. 연결이 맺어진 데몬만 빌드 중으로 본다
            if connected is None:
                connected = tcp_pids(established_only=True)
                if connected is None:
                    warn("연결 조회에 실패해 이번에는 빌드 데몬을 건드리지 않습니다")
                    connected = False
            if connected is False or p["age"] < idle_sec or p["pid"] in connected or recent_cpu(p["pid"], 2) >= 1.0:
                continue
            cands.append({"id": "proc:%d" % p["pid"], "kind": "daemon", "level": "auto",
                          "label": "쉬는 빌드 데몬 %s (pid %d)" % (dm.group(0), p["pid"]),
                          "reason": "연결된 빌드 없음, 쉬는 중, %.1f일째" % (p["age"] / 86400.0),
                          "bytes": p["mem"], "pid": p["pid"], "cmd": p["cmd"], "start": p.get("start")})
            continue
        if not p["orphan"] or p["cpu_avg"] >= 1.0:
            continue
        target = head(p["cmd"])
        wm = watch.search(target) if watch is not None else None
        m = dev.search(target) if dev is not None else None
        if not (wm or m):
            continue
        if p["age"] < (cfg["watch_idle_hours"] if wm else cfg["process_idle_hours"]) * 3600:
            continue
        if tcp is None:
            tcp = tcp_pids()
            if tcp is None:
                warn("포트 조회에 실패해 이번에는 개발 프로세스를 건드리지 않습니다")
                tcp = False
        if tcp is False:
            continue
        unit = service_unit(p["pid"])
        if unit is None:
            warn("서비스 조회에 실패해 이번에는 개발 프로세스를 건드리지 않습니다")
            tcp = False
            continue
        if unit or tree_busy(p["pid"], procs, tcp):
            continue  # 서비스로 등록돼 일부러 떨어져 도는 것은 버려진 게 아니다
        name = (wm or m).group(0)
        cands.append({"id": "proc:%d" % p["pid"], "kind": "orphan", "level": "manual" if wm else "auto",
                      "label": "주인 없는 %s %s (pid %d)" % ("감시 도구" if wm else "개발 프로세스", name, p["pid"]),
                      "reason": ("파일 변경을 기다리는 도구라 쉬어 보여도 쓰는 중일 수 있음 — " if wm else "") +
                                "부모 끝남, 자식 포함 포트 0개, 쉬는 중, %.1f일째" % (p["age"] / 86400.0),
                      "bytes": p["mem"], "pid": p["pid"], "cmd": p["cmd"], "start": p.get("start")})
    return cands


def daemon_target(cmd):
    toks = cmd.split()
    if not toks:
        return ""
    exe = re.split(r"[\\/]", toks[0])[-1]
    return java_head(toks) if exe.lower().startswith("java") else exe


# 값을 하나 더 받는 java 옵션 — 이 값(클래스패스 등)은 실행 대상이 아니다
JAVA_ARG_OPTS = {"-cp", "-classpath", "--class-path", "-p", "--module-path", "--upgrade-module-path",
                 "--add-modules", "--limit-modules", "--add-opens", "--add-exports", "--add-reads", "--patch-module",
                 "--source", "--enable-native-access", "-d", "--describe-module"}


def java_head(toks):
    """java 명령줄에서 실행 대상(메인 클래스·-jar 파일·-m 모듈)과 그 뒤 몇 토큰.
    클래스패스·옵션 값의 jar 이름(turbo-1.0.jar 등)이 개발 도구 패턴에 걸리지 않게 한다."""
    i = 1
    while i < len(toks):
        t = toks[i]
        if t in ("-jar", "-m", "--module") and i + 1 < len(toks):
            return " ".join([toks[0], toks[i + 1]] + toks[i + 2:i + 6])
        if t.startswith("--module="):
            return " ".join([toks[0], t.split("=", 1)[1]] + toks[i + 1:i + 5])
        if t in JAVA_ARG_OPTS:
            i += 2
            continue
        if t.startswith("-") or t.startswith("@"):
            i += 1
            continue
        return " ".join([toks[0]] + toks[i:i + 5])
    return toks[0]


def head(cmd):
    """명령줄의 앞부분 — 실행 파일 이름과 그 뒤 몇 토큰(스크립트 경로·하위 명령). 긴 인자 목록의 단어와 맞지 않게.
    java 는 옵션을 건너뛴 실행 대상(메인 클래스·-jar 파일)부터 본다."""
    toks = cmd.split()
    if not toks:
        return ""
    exe = re.split(r"[\\/]", toks[0])[-1]
    if exe.lower().startswith("java"):
        return java_head(toks)
    return " ".join([exe] + toks[1:5])


def unit_from_cgroup(text):
    """/proc/<pid>/cgroup 의 마지막 cgroup 이 서비스 유닛(foo.service)이면 그 이름. user@N.service 는 사용자 세션 관리자라 뺀다."""
    lines = [l for l in text.splitlines() if l.strip()]
    if not lines:
        return ""
    last = lines[-1].rsplit(":", 1)[-1].rstrip("/").rsplit("/", 1)[-1]
    if last.endswith(".service") and not re.match(r"user@\d+\.service$", last):
        return last
    return ""


_LAUNCHD = {}


def service_unit(pid):
    """그 프로세스를 서비스 관리자가 띄웠으면 서비스 이름, 아니면 "". 조회하지 못하면 None.
    macOS 는 launchd 가 띄운 작업(LaunchAgent·앱)도, nohup 으로 떨어진 프로세스도 부모가 1 이라 부모만으로는 못 가른다."""
    if OS == "Darwin":
        if "jobs" not in _LAUNCHD:
            ok, out = run_ok(["launchctl", "list"])
            jobs = {}
            for line in out.splitlines()[1:] if ok else []:
                parts = line.split(None, 2)
                if len(parts) == 3 and parts[0].isdigit():
                    jobs[int(parts[0])] = parts[2]
            _LAUNCHD["jobs"] = jobs if ok else None
        jobs = _LAUNCHD["jobs"]
        return None if jobs is None else jobs.get(pid, "")
    if OS == "Linux":
        try:
            with open("/proc/%d/cgroup" % pid) as f:
                return unit_from_cgroup(f.read())
        except (FileNotFoundError, ProcessLookupError):
            return ""  # 이미 끝난 프로세스
        except OSError:
            return None  # hidepid 등으로 못 읽음 — 서비스인지 모른다
    return ""


# ---------- 후보: 워크트리 ----------

def claude_config_dirs():
    dirs = [os.path.join(HOME, ".claude")]
    if os.environ.get("CLAUDE_CONFIG_DIR"):
        dirs.append(os.environ["CLAUDE_CONFIG_DIR"])
    # Orca 등 프로필별 설정 폴더
    for pat in [os.path.join(HOME, "Library", "Application Support", "orca", "claude-profiles", "*", "home"),
                os.path.join(os.environ.get("APPDATA", HOME), "orca", "claude-profiles", "*", "home"),
                os.path.join(HOME, ".config", "orca", "claude-profiles", "*", "home")]:
        dirs += glob.glob(pat)
    seen, out = set(), []
    for d in dirs:
        r = os.path.realpath(d)
        if os.path.isdir(r) and r not in seen:
            seen.add(r)
            out.append(d)
    return out


def search_roots(cfg):
    roots = list(cfg.get("roots") or [])
    if not roots:
        # Claude 가 작업한 프로젝트 경로
        for d in claude_config_dirs():
            for jf in (os.path.join(d, ".claude.json"), os.path.join(os.path.dirname(d), ".claude.json")):
                try:
                    with open(jf, encoding="utf-8") as f:
                        roots += list((json.load(f).get("projects") or {}).keys())
                except Exception:
                    pass
        roots.append(tempfile.gettempdir())
        if OS == "Darwin":
            roots.append("/private/tmp")
    roots += cfg.get("extra_roots") or []
    home = os.path.realpath(HOME)
    out = []
    for r in sorted(set(os.path.realpath(os.path.expanduser(x)) for x in roots)):
        if os.path.isdir(r) and r != home and not any(r == o or r.startswith(o + os.sep) for o in out):
            out.append(r)
    return out


SKIP_DIRS = {"node_modules", "build", ".gradle", "dist", ".next", "target", ".venv", "venv", "__pycache__", ".git"}


SCAN_CACHE = os.path.join(STATE_DIR, "scan-cache.json")  # state.json 과 나눠 예약 실행 기록을 덮지 않게


def _scan_cache():
    try:
        with open(SCAN_CACHE, encoding="utf-8") as f:
            return json.load(f) or {}
    except Exception:
        return {}


def _save_scan_cache(key, value):
    sc = _scan_cache()
    sc[key] = {"t": time.time(), "v": value}
    try:
        save_json(SCAN_CACHE, sc)
    except Exception:
        pass


def _cached(cfg, key):
    if cfg.get("_fresh"):
        return None
    e = _scan_cache().get(key)
    if e and time.time() - e.get("t", 0) < cfg["scan_cache_hours"] * 3600:
        return e.get("v")
    return None


def repos(cfg):
    """워크트리를 가진 저장소. 폴더를 4단계까지 훑어 6초쯤 걸려 하루 동안 다시 쓴다.
    새 워크트리는 저장소의 git worktree list 로 매번 보이므로 놓치지 않는다(새로 받은 저장소만 하루 늦게 보인다)."""
    roots = search_roots(cfg)
    hit = _cached(cfg, "repos")
    if hit and hit.get("roots") == roots:
        return [r for r in hit["repos"] if os.path.isdir(os.path.join(r, ".git"))]
    found = _walk_repos(roots)
    _save_scan_cache("repos", {"roots": roots, "repos": found})
    return found


def _walk_repos(roots):
    found = []
    for root in roots:
        base = root.rstrip(os.sep).count(os.sep)
        for dp, dn, fn in os.walk(root, onerror=lambda e: None):
            if os.path.isdir(os.path.join(dp, ".git")):
                found.append(dp)
            if dp.count(os.sep) - base >= 4:
                dn[:] = []
            dn[:] = [d for d in dn if d not in SKIP_DIRS]
    return sorted(set(found))


def live_sessions():
    """살아 있는 Claude 세션. 세션은 cwd 를 바꾸지 않고 절대 경로로 워크트리를 쓰므로,
    세션이 직접 낸 도구 호출 입력에 그 경로가 나오면 쓰는 중으로 본다(도구 결과에 찍힌 경로는 세지 않는다)."""
    sessions = []
    for cfg_dir in claude_config_dirs():
        for sf in glob.glob(os.path.join(cfg_dir, "sessions", "*.json")):
            try:
                with open(sf, encoding="utf-8") as f:
                    meta = json.load(f)
                pid = int(meta["pid"])
                if OS == "Windows":
                    if str(pid) not in run(["tasklist", "/FI", "PID eq %d" % pid, "/NH"]):
                        continue
                else:
                    os.kill(pid, 0)
            except Exception:
                continue
            sid = meta.get("sessionId", "")
            parts = []
            for path in glob.glob(os.path.join(cfg_dir, "projects", "*", sid + ".jsonl")):
                try:
                    with open(path, encoding="utf-8", errors="ignore") as fh:
                        for line in fh:
                            if '"tool_use"' not in line:
                                continue
                            try:
                                msg = json.loads(line).get("message", {})
                            except ValueError:
                                continue
                            for c in msg.get("content") or []:
                                if isinstance(c, dict) and c.get("type") == "tool_use":
                                    parts.append(json.dumps(c.get("input", {}), ensure_ascii=False))
                except Exception:
                    pass
            sessions.append({"id": sid, "text": "\n".join(parts)})
    return sessions


def git(path, *args):
    # --no-optional-locks: status 가 index 를 다시 써 "마지막 사용 시각"을 바꾸지 않게
    return run(["git", "--no-optional-locks", "-C", path] + list(args), timeout=120)


# 다시 만들 수 있는 무시 파일 — 이것만 남은 워크트리는 지워도 잃는 게 없다.
# tmp·bin·out·logs·obj 처럼 직접 만든 파일이 들어 있기도 한 흔한 이름은 넣지 않는다(필요하면 설정 regen_extra).
# 캐시는 도구가 만드는 점(.)으로 시작하는 이름만(.cache·.pytest_cache·.eslintcache 등).
# .yarn/cache 는 yarn install 로 다시 받는다(zero-install 저장소는 커밋하므로 무시 파일에 오지 않는다).
REGEN = re.compile(r"(^|/)(node_modules|build|dist|target|\.gradle|\.next|\.nuxt|\.turbo|coverage|"
                   r"\.yarn/(cache|install-state\.gz|unplugged|build-state\.yml)|\.pnp\.(c?js|loader\.mjs)|__pycache__|"
                   r"\.venv|venv|\.DS_Store|\.tsbuild|storybook-static|"
                   r"\.[^/]*cache[^/]*)(/|$)|\.(log|pyc|class|iml|tsbuildinfo)$|"
                   r"(^|/)(__ENV\.js|next-env\.d\.ts)$", re.I)  # react-env·next 가 실행 때 만드는 파일


def git_ok(path, *args):
    return run_ok(["git", "--no-optional-locks", "-C", path] + list(args), timeout=120)


def precious_ignored(path):
    """git 이 무시하지만 다시 만들 수 없는 파일(.env.local, 로컬 설정, 메모 등). git worktree remove 는 이것도 지운다.
    조회가 실패하면 None — 있는지 모르니 자동으로 지우지 않는다."""
    # --ignored=matching: 무시 파일만 든 새 폴더를 .yarn/ 처럼 접지 않고 무시 패턴에 맞는 경로(.yarn/cache/)로 보여 준다
    ok, out = git_ok(path, "status", "--porcelain", "--ignored=matching", "--untracked-files=normal")
    if not ok:
        return None
    keep = []
    for l in out.splitlines():
        if l.startswith("!! "):
            f = l[3:].strip().strip('"')
            if not REGEN.search(f) and not (REGEN_EXTRA and REGEN_EXTRA.search(f)):
                keep.append(f)
    return keep


def worktree_state(path):
    """(변경 수(-1=모름), 원격에 없는 커밋 수(-1=모름), 그대로 둔 초)"""
    # 사용자 설정(status.showUntrackedFiles=no 등)이 새 파일을 숨기면 worktree remove 가 그대로 지운다 — 옵션을 직접 준다
    ok, out = git_ok(path, "status", "--porcelain", "--untracked-files=normal", "--ignore-submodules=none")
    dirty = len([l for l in out.splitlines() if l.strip()]) if ok else -1
    ok, up = git_ok(path, "rev-list", "--count", "HEAD", "--not", "--remotes")
    unpushed = int(up.strip()) if ok and up.strip().isdigit() else -1
    gitdir = git(path, "rev-parse", "--absolute-git-dir").strip()
    stamps = []
    if not gitdir:
        return dirty, unpushed, 0  # git 폴더를 모르면 "방금 썼음"으로 보고 자동 정리하지 않는다
    for f in ("index", "HEAD", os.path.join("logs", "HEAD")):
        try:
            stamps.append(os.path.getmtime(os.path.join(gitdir, f)))
        except OSError:
            pass
    return dirty, unpushed, (time.time() - max(stamps)) if stamps else 0


def in_use(path, cwds, lives):
    real = os.path.realpath(path)
    variants = set([path, real, path.replace("\\", "/"), real.replace("\\", "/")])
    # 세션 기록은 JSON 문자열이라 윈도우 경로의 \ 가 \\ 로 들어 있다
    variants |= set(json.dumps(v)[1:-1] for v in list(variants))
    if cwds is None:
        return ""
    if any(c == real or c.startswith(real + os.sep) for c in cwds):
        return "쓰는 중 — 이 폴더를 작업 폴더로 쓰는 프로세스가 있음"
    if any(v in s["text"] for s in lives for v in variants) or any(
            (os.sep + s["id"] + os.sep) in real for s in lives if s["id"]):
        return "쓰는 중 — 살아 있는 Claude 세션이 이 경로를 다룸"
    return ""


_WRITE_TREE = None


def write_tree_supported():
    """git merge-tree --write-tree 는 2.38 부터다. 그 전 git 이면 squash 판정을 건너뛰고 한 번만 알린다."""
    global _WRITE_TREE
    if _WRITE_TREE is None:
        m = re.search(r"(\d+)\.(\d+)", run(["git", "--version"]))
        _WRITE_TREE = bool(m) and (int(m.group(1)), int(m.group(2))) >= (2, 38)
        if not _WRITE_TREE:
            warn("git 2.38 미만이라 squash 머지 판정을 건너뜁니다 — 원격에 없는 커밋이 있는 워크트리는 확인 후 정리로만 보입니다")
    return _WRITE_TREE


def landed_on(path, branch, cfg, pat=None):
    """원격에 없는 커밋이 있어도 그 내용이 이미 원격 브랜치에 들어갔는지(squash 머지).
    원격 브랜치에 이 HEAD 를 합쳐 봐서 결과가 원격 브랜치 그대로면 들어간 것이다. 들어간 원격 브랜치 이름, 없으면 ""."""
    if not write_tree_supported():
        return ""
    if pat is None:
        pat = pattern(cfg.get("landed_branch_patterns"))
    since = time.time() - cfg["landed_branch_days"] * 86400
    refs = []
    out = git(path, "for-each-ref", "--format=%(refname:short) %(committerdate:unix)", "refs/remotes")
    for line in out.splitlines():
        try:
            ref, t = line.rsplit(" ", 1)
        except ValueError:
            continue
        name = ref.split("/", 1)[1] if "/" in ref else ref
        if name == "HEAD" or not t.isdigit():
            continue
        if name == branch or (pat and pat.search(name) and int(t) >= since):
            refs.append((name != branch, -int(t), ref))  # 같은 이름 원격 브랜치 먼저, 그다음 최근 것
    for _, _, ref in sorted(refs)[:20]:
        tree = git(path, "merge-tree", "--write-tree", ref, "HEAD").split("\n", 1)[0].strip()
        if tree and tree == git(path, "rev-parse", ref + "^{tree}").strip():
            return ref
    return ""


def judge_worktree(path, repo, branch, cfg, cwds, lives, landed_pat=None):
    """워크트리 하나를 판정한다. 조건마다 통과 여부를 남겨 왜 자동 대상이 아닌지 바로 보이게 한다."""
    who = in_use(path, cwds, lives)
    if who:
        return {"id": "wt:" + path, "kind": "worktree", "level": "keep", "bytes": 0,
                "label": "워크트리 %s (%s)" % (path.replace(HOME, "~"), branch), "reason": who, "path": path}
    idle_sec = cfg["worktree_idle_hours"] * 3600
    dirty, unpushed, idle = worktree_state(path)
    landed = landed_on(path, branch, cfg, landed_pat) if unpushed > 0 and dirty == 0 else ""
    precious = precious_ignored(path) if dirty == 0 and (unpushed == 0 or landed) else []
    failed = []
    if cwds is None:
        failed.append("작업 폴더 조회 실패(쓰는 중인지 모름)")
    if dirty < 0:
        failed.append("git 상태 조회 실패")
    elif dirty:
        failed.append("변경 %d개" % dirty)
    if unpushed < 0:
        failed.append("원격 비교 실패")
    elif unpushed and not landed:
        failed.append("원격에 없는 커밋 %d개" % unpushed + (" — 브랜치 없음(detached), 지우면 커밋이 사라짐" if branch == "detached" else ""))
    if precious is None:
        failed.append("무시된 파일 조회 실패")
    elif precious:
        failed.append("무시된 로컬 파일 " + ", ".join(precious[:3]) + (" 외 %d개" % (len(precious) - 3) if len(precious) > 3 else ""))
    if idle < idle_sec:
        failed.append("손댄 지 %.0f시간(%d시간 필요)" % (idle / 3600, cfg["worktree_idle_hours"]))
    if failed:
        level, reason = "manual", "못 넘은 조건: " + " · ".join(failed)
    else:
        level = "auto"
        reason = "조건 모두 통과 — %.0f시간째 손대지 않음" % (idle / 3600)
    if landed:
        reason += " · 커밋 %d개는 squash 로 %s 에 들어감(브랜치는 남음)" % (unpushed, landed)
    head_sha = git(path, "rev-parse", "--short", "HEAD").strip()
    return {"id": "wt:" + path, "kind": "worktree", "level": level,
            "label": "워크트리 %s (%s)" % (path.replace(HOME, "~"), branch), "reason": reason,
            "bytes": dir_size(path), "path": path, "repo": repo, "branch": branch, "head": head_sha,
            "landed": landed}


def worktree_entries(cfg, only=None):
    """(저장소, 워크트리 경로, 브랜치, 잠김) 목록과 끊긴 등록이 있는 저장소. only 가 있으면 그 경로만."""
    entries, prune, seen = [], [], set()
    if only is not None:
        repo_list = []
        for p in only:
            common = git(p, "rev-parse", "--path-format=absolute", "--git-common-dir").strip() if os.path.isdir(p) else ""
            if common:
                repo_list.append(os.path.dirname(common))
        repo_list = sorted(set(repo_list))
    else:
        repo_list = repos(cfg)
    for repo in repo_list:
        blocks = [b for b in git(repo, "worktree", "list", "--porcelain").split("\n\n") if b.strip()]
        for block in blocks[1:]:  # 첫 블록은 본 저장소
            path, branch, locked = None, "detached", False
            for line in block.splitlines():
                if line.startswith("worktree "):
                    path = os.path.normpath(line[9:])
                elif line.startswith("branch "):
                    branch = line[7:].replace("refs/heads/", "")
                elif line.startswith("locked"):
                    locked = True
            if not path or path in seen:
                continue
            seen.add(path)
            if only is not None and path not in only:
                continue
            if not os.path.isdir(path):
                if repo not in prune:
                    prune.append(repo)
                continue
            entries.append((repo, path, branch, locked))
    return entries, prune


def worktree_candidates(cfg, only=None):
    cwds = cwd_paths()
    lives = live_sessions()
    entries, prune = worktree_entries(cfg, only)
    cands = [{"id": "prune:" + repo, "kind": "prune", "level": "auto",
              "label": "끊긴 워크트리 등록 (%s)" % os.path.basename(repo),
              "reason": "폴더가 없어진 등록", "bytes": 0, "repo": repo} for repo in prune]
    todo = []
    for repo, path, branch, locked in entries:
        if locked:  # 잠근 워크트리는 일부러 남긴 것
            cands.append({"id": "wt:" + path, "kind": "worktree", "level": "keep", "bytes": 0,
                          "label": "워크트리 %s (%s)" % (path.replace(HOME, "~"), branch),
                          "reason": "git worktree lock 으로 잠김", "path": path})
        else:
            todo.append((path, repo, branch))
    if todo:
        write_tree_supported()  # 스레드 밖에서 한 번 — 경고가 스레드 수만큼 찍히지 않게
    # 크기 재기(du)와 git 조회가 대부분 디스크 대기라 여러 개를 같이 돌린다
    with ThreadPoolExecutor(max_workers=max(1, int(cfg["scan_workers"]))) as ex:
        landed_pat = pattern(cfg.get("landed_branch_patterns"))  # 스레드마다 다시 만들면 잘못된 패턴 경고가 워크트리 수만큼 찍힌다
        cands += list(ex.map(lambda t: judge_worktree(t[0], t[1], t[2], cfg, cwds, lives, landed_pat), todo))
    return cands


# ---------- 후보: 캐시·앱 ----------

def unsafe_cache_path(path):
    """비우면 안 되는 곳: 루트(드라이브), 홈, 홈을 품은 상위 폴더. 설정 caches 를 잘못 적어도 홈을 비우지 않게.
    macOS·윈도우 디스크는 대소문자를 가리지 않아 문자열이 아니라 같은 폴더인지(장치·inode)로 비교한다."""
    path = os.path.realpath(path)
    home = os.path.realpath(HOME)
    if os.path.dirname(path) == path or path == home or home.startswith(path.rstrip(os.sep) + os.sep):
        return True
    try:
        st = os.stat(path)
    except OSError:
        return False
    d = home
    while True:
        try:
            h = os.stat(d)
            if (h.st_dev, h.st_ino) == (st.st_dev, st.st_ino):
                return True
        except OSError:
            pass
        up = os.path.dirname(d)
        if up == d:
            return False
        d = up


def cache_candidates(cfg, only=None):
    """캐시 크기는 천천히 바뀌어 하루 동안 잰 값을 다시 쓴다(정리한 캐시는 다음에 새로 잰다)."""
    items, seen = [], set()
    for label, p, reason, busy in cfg["caches"]:
        path = os.path.realpath(os.path.expanduser(p))
        if path in seen or not os.path.isdir(path) or (only is not None and path not in only):
            continue
        if unsafe_cache_path(path):
            warn("캐시 경로로 쓸 수 없는 곳이라 건너뜁니다(루트·홈·홈의 상위): %s" % p)
            continue
        seen.add(path)
        items.append((label, p, reason, busy, path))
    sizes = dict((_cached(cfg, "cache_sizes") or {}) if only is None else {})
    todo = [it[4] for it in items if it[4] not in sizes]
    with ThreadPoolExecutor(max_workers=max(1, int(cfg["scan_workers"]))) as ex:
        sizes.update(zip(todo, ex.map(dir_size, todo)))
    if todo and only is None:
        _save_scan_cache("cache_sizes", sizes)
    cands = []
    for label, p, reason, busy, path in items:
        size = sizes.get(path, 0)
        if size >= cfg["cache_min_gb"] * 1073741824:
            cands.append({"id": "cache:" + path, "kind": "cache", "level": "manual",
                          "label": "%s (%s)" % (label, p), "reason": reason, "bytes": size, "path": path,
                          "busy": busy})
    return cands


def app_info(st, cfg):
    dev = pattern(list(cfg["dev_process_patterns"]) + list(cfg["daemon_patterns"]) + [r"^claude\b", r"^codex\b"])
    return [{"id": "app:%s" % t["pid"], "kind": "app", "level": "info",
             "label": "%s %s" % (t["name"], human(t["mem"])),
             "reason": "개발 도구·에이전트 세션 — 쓰는 중이면 그대로" if dev and dev.search(t["name"]) else "직접 닫을지 판단",
             "bytes": 0} for t in st["top"][:6]]


# ---------- 실행 ----------

def scan(cfg, st=None, ids=None):
    """ids 가 있으면 그 항목만 다시 판정한다 — 고른 것만 지울 때 전체를 다시 훑지 않게."""
    procs = processes()
    status(procs)  # macOS 는 여기서 프로세스 메모리를 압축·스왑 포함 값으로 바꿔 둔다
    if ids is None:
        cands = process_candidates(cfg, procs) + worktree_candidates(cfg) + cache_candidates(cfg)
        if st is not None:
            cands += app_info(st, cfg)
        return cands
    cands = []
    if any(i.startswith("proc:") for i in ids):
        cands += process_candidates(cfg, procs)
    wts = set(os.path.normpath(i[3:]) for i in ids if i.startswith("wt:"))
    prunes = [i[6:] for i in ids if i.startswith("prune:")]
    if wts:
        cands += worktree_candidates(cfg, only=wts)
    for repo in prunes:
        listed = [l[9:] for l in git(repo, "worktree", "list", "--porcelain").splitlines()[1:] if l.startswith("worktree ")] \
            if os.path.isdir(repo) else []
        if not any(not os.path.isdir(os.path.normpath(x)) for x in listed):
            continue
        cands.append({"id": "prune:" + repo, "kind": "prune", "level": "auto",
                      "label": "끊긴 워크트리 등록 (%s)" % os.path.basename(repo),
                      "reason": "폴더가 없어진 등록", "bytes": 0, "repo": repo})
    caches = set(i[6:] for i in ids if i.startswith("cache:"))
    if caches:
        cands += cache_candidates(cfg, only=caches)
    return [c for c in cands if c["id"] in ids]


def _force_remove(func, path, exc):
    # 윈도우의 읽기 전용 파일(git 객체 등)은 속성을 풀어야 지워진다
    try:
        os.chmod(path, 0o700)
        func(path)
    except Exception:
        raise exc[1]


def busy_target(cmd):
    """캐시를 쓰는 중인지 볼 때 맞출 곳. java 는 명령줄 전체 — mvn 은 메인 클래스가 plexus Launcher 라
    maven 이라는 이름이 클래스패스·-Dmaven.home 에만 있다. 끄는 대상 고르기(head)와 달리 여기선 넓게 맞는 쪽이 안전하다."""
    toks = cmd.split()
    if toks and re.split(r"[\\/]", toks[0])[-1].lower().startswith("java"):
        return cmd
    return head(cmd)


def cache_busy(busy_patterns, procs):
    """그 캐시를 쓰는 도구(빌드·설치·IDE)가 떠 있는지. 하나라도 있으면 그 캐시는 미룬다."""
    pat = pattern(busy_patterns)
    if pat is None:
        return ""
    me = os.getpid()
    for p in procs:
        if p["pid"] != me and pat.search(busy_target(p["cmd"])):
            return _short(p["cmd"])[:40]
    return ""


def empty_dir(path):
    """폴더는 두고 안의 내용만 지운다(휴지통 등 폴더 자체가 시스템이 관리하는 곳)."""
    for name in os.listdir(path):
        p = os.path.join(path, name)
        if os.path.isdir(p) and not os.path.islink(p):
            shutil.rmtree(p, onerror=_force_remove)
        else:
            os.remove(p)


START_DRIFT_SEC = 5


def recheck(c, ctx):
    """스캔과 정리 사이에 상황이 바뀌었는지 정리 직전에 다시 본다. 바뀌었으면 건너뛸 이유를 돌려준다.
    ctx: 한 번의 정리 동안 같이 쓰는 조회 결과(세션 기록 읽기가 무거워서 한 번만)"""
    if c["kind"] in ("orphan", "daemon"):
        now = proc_cmd(c["pid"])
        if not now:
            return "이미 끝남"
        if c.get("cmd") and " ".join(now.split()) != " ".join(c["cmd"].split()):
            return "pid 가 다른 프로세스로 바뀜"
        if "procs" not in ctx:
            ctx["procs"] = processes()
        row = next((r for r in ctx["procs"] if r["pid"] == c["pid"]), None)
        # ps 경과 시간은 초 단위로 끊기고 스캔·재조회 시점도 달라 몇 초는 어긋난다
        if row and row.get("start") is not None and c.get("start") is not None \
                and abs(row["start"] - c["start"]) > START_DRIFT_SEC:
            return "pid 가 다른 프로세스로 바뀜"
        tcp = tcp_pids(established_only=(c["kind"] == "daemon"))
        if tcp is None:
            return "포트 조회 실패 — 안전하게 건너뜀"
        if c["kind"] == "daemon":
            if c["pid"] in tcp or recent_cpu(c["pid"], 2) >= 1.0:
                return "다시 쓰는 중"
        elif tree_busy(c["pid"], ctx["procs"], tcp):
            return "다시 쓰는 중"
    elif c["kind"] == "worktree":
        if not os.path.isdir(c["path"]):
            return "이미 없음"
        if "lives" not in ctx:
            ctx["cwds"] = cwd_paths()
            ctx["lives"] = live_sessions()
        if ctx["cwds"] is None:
            return "작업 폴더 조회 실패 — 쓰는 중인지 몰라 건너뜀"
        who = in_use(c["path"], ctx["cwds"], ctx["lives"])
        if who:
            return who
        if c["level"] == "auto":
            dirty, unpushed, _ = worktree_state(c["path"])
            if git(c["path"], "rev-parse", "--short", "HEAD").strip() != c.get("head"):
                return "그 사이 커밋이 생김"
            if dirty:
                return "그 사이 변경이 생김" if dirty > 0 else "git 상태 조회 실패"
            if unpushed < 0:
                return "원격 비교 실패"
            if unpushed and not (c.get("landed") and landed_on(c["path"], c.get("branch"), ctx["cfg"])):
                return "원격에 없는 커밋이 생김"
            p = precious_ignored(c["path"])
            if p is None:
                return "무시된 파일 조회 실패"
            if p:
                return "그 사이 git 이 무시하는 로컬 파일이 생김"
    elif c["kind"] == "cache":
        if unsafe_cache_path(c["path"]):
            return "루트·홈·홈의 상위 폴더는 비우지 않음"
        if "procs" not in ctx:
            ctx["procs"] = processes()
        who = cache_busy(c.get("busy"), ctx["procs"])
        if who:
            return "쓰는 프로그램이 떠 있음(%s) — 닫은 뒤 다시" % who
    return ""


def clean(cands, cfg, dry_run, scheduled=False, emergency=False):
    """emergency: 디스크가 긴급 기준 아래라 시험 기간이어도 자동 대상 워크트리를 지운다."""
    done, ctx = [], {"cfg": cfg}
    for c in cands:
        if c["level"] in ("info", "keep"):
            if c["level"] == "keep":
                done.append(dict(c, result="건너뜀: " + c["reason"]))
            continue
        dry = dry_run
        trial = bool(cfg.get("worktree_dry_run_until"))  # install 이 정한 시험 기간. 기한 없는 dry-run 은 사용자가 끈 것
        if scheduled and c["kind"] in ("worktree", "prune") and cfg["worktree_mode"] != "auto" and not (emergency and trial):
            dry = True
        if scheduled and c["kind"] in ("orphan", "daemon") and cfg["process_mode"] != "auto":
            dry = True
        if dry:
            log({"action": "would-clean", "id": c["id"], "label": c["label"], "bytes": c["bytes"]})
            done.append(dict(c, result="dry-run"))
            continue
        why_skip = recheck(c, ctx)
        if why_skip:
            log({"action": "skip", "id": c["id"], "label": c["label"], "reason": why_skip})
            done.append(dict(c, result="건너뜀: " + why_skip))
            continue
        ok, err = False, ""
        if c["kind"] in ("orphan", "daemon"):
            ok = kill_proc(c["pid"])
        elif c["kind"] == "worktree":
            r = subprocess.run(["git", "-C", c["repo"], "worktree", "remove", c["path"]],
                               capture_output=True, text=True, encoding="utf-8", errors="ignore")
            ok, err = r.returncode == 0, r.stderr.strip()[:200]
        elif c["kind"] == "prune":
            r = subprocess.run(["git", "-C", c["repo"], "worktree", "prune"],
                               capture_output=True, text=True, encoding="utf-8", errors="ignore")
            ok, err = r.returncode == 0, r.stderr.strip()[:200]
        elif c["kind"] == "cache":
            try:
                empty_dir(c["path"])
                ok = True
            except Exception as e:
                err = str(e)[:200]
            sizes = dict((_scan_cache().get("cache_sizes") or {}).get("v") or {})
            if sizes.pop(c["path"], None) is not None:
                _save_scan_cache("cache_sizes", sizes)
        entry = {"action": "clean", "id": c["id"], "label": c["label"], "bytes": c["bytes"], "ok": ok, "err": err}
        if c["kind"] == "worktree":  # 되살릴 때 쓰도록
            entry.update({"repo": c["repo"], "branch": c.get("branch"), "head": c.get("head"),
                          "landed": c.get("landed") or None, "emergency": emergency or None})
        log(entry)
        done.append(dict(c, result="ok" if ok else "fail: " + err))
    return done


def preview_result(c, cfg, trial):
    """clean 미리 보기 한 줄. trial: --auto 처럼 시험 기간 설정을 따르는 실행."""
    if c["level"] == "keep":
        return "건너뜀: " + c["reason"]
    mode = cfg["worktree_mode"] if c["kind"] in ("worktree", "prune") else cfg["process_mode"] if c["kind"] in ("orphan", "daemon") else "auto"
    if not trial or mode == "auto":
        return "할 일"
    until = cfg.get(("worktree" if c["kind"] in ("worktree", "prune") else "process") + "_dry_run_until")
    return "기록만 (시험 기간)" if until else "기록만 (dry-run 설정)"


def over_threshold(st, cfg):
    t, why = cfg["thresholds"], []
    if st["mem_free_pct"] is not None and st["mem_free_pct"] < t["mem_free_pct"]:
        why.append("메모리 여유 %d%%" % st["mem_free_pct"])
    if st["os"] == "Darwin":
        if (st.get("pressure") or 1) >= 2:
            why.append("메모리 압박 %s" % ("위험" if st["pressure"] >= 4 else "경고"))
    elif st["swap_total_mb"] and st["swap_used_pct"] >= t["swap_used_pct"]:
        why.append("스왑 %d%% 사용" % st["swap_used_pct"])
    if st["disk_free_gb"] < t["disk_free_gb"]:
        why.append("디스크 여유 %.0fGB" % st["disk_free_gb"])
    return why


def watch():
    with Lock() as lock:
        if not lock.held:
            return  # 이전 실행이 아직 도는 중
        try:
            _watch()
        except Exception as e:
            log({"action": "error", "where": "watch", "error": "%s: %s" % (type(e).__name__, e)})
            raise


def _watch():
    cfg = load_config()
    state = {}
    try:
        with open(STATE, encoding="utf-8") as f:
            state = json.load(f)
    except Exception:
        pass
    now = time.time()
    full = now - state.get("last_cleanup", 0) >= cfg["cleanup_every_hours"] * 3600
    if full:
        cands = scan(cfg)
        low = status()["disk_free_gb"] < cfg["emergency_disk_free_gb"]
        done = clean([c for c in cands if c["level"] == "auto"], cfg, dry_run=False, scheduled=True, emergency=low)
        ok = [d for d in done if d["result"] == "ok"]
        if ok:
            notify("정리 완료", "%d건 정리, %s 확보" % (len(ok), human(sum(d["bytes"] for d in ok))))
        state["last_cleanup"] = now
        state["last_cleanup_at"] = time.strftime("%Y-%m-%d %H:%M:%S")
        state["auto_done"] = [{"label": d["label"], "result": d["result"], "bytes": d["bytes"]} for d in done]
        state["manual_left"] = [{"label": c["label"], "bytes": c["bytes"]} for c in cands if c["level"] == "manual"]
    st = status()
    if (not full and st["disk_free_gb"] < cfg["emergency_disk_free_gb"]
            and now - state.get("last_emergency", 0) > cfg["alert_cooldown_min"] * 60):
        # 디스크가 거의 찼으면 하루를 기다리지 않고, 시험 기간이어도 잃을 게 없는 워크트리를 지운다
        cands = scan(cfg)
        wts = [c for c in cands if c["level"] == "auto" and c["kind"] in ("worktree", "prune")]
        done = clean(wts, cfg, dry_run=False, scheduled=True, emergency=True)
        ok = [d for d in done if d["result"] == "ok"]
        ok and notify("디스크 긴급 정리", "여유 %.0fGB — 워크트리 %d건 정리, %s 확보" % (
            st["disk_free_gb"], len(ok), human(sum(d["bytes"] for d in ok))))
        state["last_emergency"] = now
        state["manual_left"] = [{"label": c["label"], "bytes": c["bytes"]} for c in cands if c["level"] == "manual"]
        st = status()
    why = over_threshold(st, cfg)
    if why and not full and now - state.get("last_quick", 0) > cfg["alert_cooldown_min"] * 60:
        # 기준을 넘었으면 하루를 기다리지 않고 싼 것(프로세스)만 바로 정리한다. 디스크를 긁는 워크트리 스캔은 하지 않는다
        procs = processes()
        status(procs)
        quick = [c for c in process_candidates(cfg, procs) if c["level"] == "auto"]
        done = clean(quick, cfg, dry_run=False, scheduled=True)
        ok = [d for d in done if d["result"] == "ok"]
        if ok:
            notify("정리 완료", "%d건 정리, %s 확보" % (len(ok), human(sum(d["bytes"] for d in ok))))
            st = status()
            why = over_threshold(st, cfg)
        state["last_quick"] = now
    if why and now - state.get("last_alert", 0) > cfg["alert_cooldown_min"] * 60:
        manual = state.get("manual_left") or []
        extra = " · 정리 후보 %d건(%s)" % (len(manual), human(sum(c["bytes"] for c in manual))) if manual else ""
        notify("메모리·디스크 부족", ", ".join(why) + extra + " — system-cleanup 스킬로 정리")
        state["last_alert"] = now
    state.update({"checked_at": time.strftime("%Y-%m-%d %H:%M:%S"), "status": dict(st, apps=(st.get("apps") or [])[:15]), "over": why})
    # report 의 추이용 — 매시간 한 점, 7일치만
    hist = [h for h in state.get("history", []) if now - h.get("t", 0) < 7 * 86400]
    hist.append({"t": now, "free": st["mem_free_pct"], "pressure": st.get("pressure"),
                 "swap": st["swap_used_pct"], "disk": st["disk_free_gb"],
                 "apps": [[a["name"], a["mem"]] for a in (st.get("apps") or [])[:15]]})   # 앱별 증감 비교용
    state["history"] = hist
    state.pop("scan_cache", None)
    save_json(STATE, state)


# ---------- 예약 실행 ----------

def install(cfg):
    # 지금 이 스크립트를 실행한 파이썬을 그대로 쓴다(맥 /usr/bin/python3 껍데기는 개발 도구가 없으면 설치 창을 띄운다)
    py = sys.executable
    minutes = max(5, int(cfg["interval_min"]))
    os.makedirs(STATE_DIR, exist_ok=True)
    sync_scheduled(force=True)
    user = read_user_config()
    if user is None:
        print("실패: 설정 파일을 읽지 못해 등록하지 않았습니다(덮어쓰지 않음) — %s 를 고친 뒤 다시" % CONFIG)
        return
    before = dict(user)
    user = start_trial(user)
    if user != before:
        save_json(CONFIG, user)
    for k, what in (("process", "프로세스 끄기"), ("worktree", "워크트리 정리")):
        if user.get(k + "_mode") == "dry-run" and user.get(k + "_dry_run_until"):
            print("%s는 %s 까지 기록만 합니다(would-clean). 그 뒤 자동 정리." % (
                what, time.strftime("%Y-%m-%d %H:%M", time.localtime(user[k + "_dry_run_until"]))))
    if OS == "Darwin":
        label = "com.user." + TASK_NAME
        os.makedirs(os.path.join(HOME, "Library", "LaunchAgents"), exist_ok=True)
        plist = os.path.join(HOME, "Library", "LaunchAgents", label + ".plist")
        with open(plist, "w") as f:
            f.write("""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>%s</string>
  <key>ProgramArguments</key><array><string>%s</string><string>%s</string><string>watch</string></array>
  <key>StartInterval</key><integer>%d</integer>
  <key>RunAtLoad</key><true/>
  <key>LowPriorityIO</key><true/>
  <key>Nice</key><integer>10</integer>
  <key>EnvironmentVariables</key><dict><key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>StandardOutPath</key><string>%s</string>
  <key>StandardErrorPath</key><string>%s</string>
</dict></plist>
""" % tuple(xml_escape(v) if isinstance(v, str) else v for v in (label, py, SCHEDULED, minutes * 60, os.path.join(STATE_DIR, "watch.out"), os.path.join(STATE_DIR, "watch.err"))))
        uid = str(os.getuid())
        run(["launchctl", "bootout", "gui/%s/%s" % (uid, label)])
        # bootout 은 비동기라 바로 bootstrap 하면 "Bootstrap failed: 5" 가 날 수 있다 — 내려갈 때까지 기다렸다 재시도
        for _ in range(20):
            if not run_ok(["launchctl", "print", "gui/%s/%s" % (uid, label)])[0]:
                break
            time.sleep(0.5)
        r = None
        for _ in range(3):
            r = subprocess.run(["launchctl", "bootstrap", "gui/" + uid, plist], capture_output=True, text=True)
            if r.returncode == 0:
                break
            time.sleep(1)
        print("launchd 등록: %s (%d분마다)" % (plist, minutes) if r.returncode == 0 else "실패: " + r.stderr)
    elif OS == "Windows":
        pyw = py[:-len("python.exe")] + "pythonw.exe" if py.lower().endswith("python.exe") else py
        r = subprocess.run(["schtasks", "/Create", "/F", "/SC", "MINUTE", "/MO", str(minutes), "/TN", TASK_NAME,
                            "/TR", '"%s" "%s" watch' % (pyw, SCHEDULED)], capture_output=True, text=True)
        print("작업 스케줄러 등록: %s (%d분마다)" % (TASK_NAME, minutes) if r.returncode == 0 else "실패: " + r.stderr)
    else:
        state_out = run(["systemctl", "--user", "is-system-running"]).strip() if shutil.which("systemctl") else ""
        registered = False
        if state_out in ("running", "degraded", "starting"):
            unit_dir = os.path.join(HOME, ".config", "systemd", "user")
            os.makedirs(unit_dir, exist_ok=True)
            with open(os.path.join(unit_dir, TASK_NAME + ".service"), "w") as f:
                f.write('[Unit]\nDescription=system-cleanup\n[Service]\nType=oneshot\nNice=10\nExecStart="%s" "%s" watch\n' % (py, SCHEDULED))
            with open(os.path.join(unit_dir, TASK_NAME + ".timer"), "w") as f:
                f.write("[Unit]\nDescription=system-cleanup\n[Timer]\nOnBootSec=5min\nOnUnitActiveSec=%dmin\n"
                        "[Install]\nWantedBy=timers.target\n" % minutes)
            run(["systemctl", "--user", "daemon-reload"])
            run(["systemctl", "--user", "enable", "--now", TASK_NAME + ".timer"])
            registered = run(["systemctl", "--user", "is-active", TASK_NAME + ".timer"]).strip() == "active"
            if registered:
                print("systemd 사용자 타이머 등록: %s.timer (%d분마다)" % (TASK_NAME, minutes))
        if not registered and not shutil.which("crontab"):
            print("실패: systemd 사용자 세션도 cron 도 없어 예약 실행을 등록하지 못했습니다 — 둘 중 하나를 켠 뒤 다시 install")
            return
        if not registered:
            ok, cur = run_ok(["crontab", "-l"])
            if not ok and cur.strip():
                print("실패: 기존 crontab 을 읽지 못해 덮어쓰지 않았습니다")
                return
            lines = [l for l in cur.splitlines() if CRON_MARK not in l]
            # cron 의 분 칸은 59 까지라 한 시간 이상이면 시 칸으로 쓴다
            when = "*/%d * * * *" % minutes if minutes < 60 else "0 */%d * * *" % max(1, minutes // 60)
            lines.append('%s "%s" "%s" watch %s' % (when, py, SCHEDULED, CRON_MARK))
            r = subprocess.run(["crontab", "-"], input="\n".join(lines) + "\n", text=True)
            print("crontab 등록 (%d분마다). cron 데몬이 꺼져 있으면(WSL 등) 돌지 않습니다" % minutes
                  if r.returncode == 0 else "실패: crontab 등록")


def read_user_config():
    """사용자 설정 원본. 파일이 없으면 {}, 있는데 못 읽으면 None — 덮어써서 사용자 설정을 날리지 않게."""
    if not os.path.exists(CONFIG):
        return {}
    try:
        with open(CONFIG, encoding="utf-8") as f:
            user = json.load(f)
        return user if isinstance(user, dict) else None
    except Exception:
        return None


def record_decline():
    """자동 실행을 켜지 않기로 한 것을 남긴다 — 스킬이 다시 묻지 않게."""
    user = read_user_config()
    if user is None:
        warn("설정 파일을 읽지 못해 \"켜지 않음\"을 기록하지 않았습니다: %s" % CONFIG)
        return False
    user["schedule_declined"] = True
    save_json(CONFIG, user)
    return True


def start_trial(user):
    """처음 켜면 7일 동안 프로세스·워크트리 모두 정리하지 않고 "했을 것"만 기록한다 — 기준이 내 환경에 맞는지 보고 나서 켜지게.
    사용자가 이미 정한 모드는 덮지 않는다. 켰으니 "켜지 않기로 함" 기록은 지운다."""
    user = dict(user)
    user.pop("schedule_declined", None)
    for k in ("process", "worktree"):
        if k + "_mode" not in user:
            user[k + "_mode"] = "dry-run"
            user[k + "_dry_run_until"] = int(time.time()) + 7 * 86400
    return user


def sync_scheduled(force=False):
    """예약 실행용 사본을 지금 스크립트로 맞춘다. 설치한 적이 없으면(force 아님) 만들지 않는다 —
    플러그인을 업데이트한 뒤 스킬을 한 번 쓰면 예약 실행도 새 판으로 돈다."""
    if os.path.realpath(SCRIPT) == os.path.realpath(SCHEDULED) or not (force or os.path.exists(SCHEDULED)):
        return
    try:
        with open(SCRIPT, "rb") as f:
            new = f.read()
        old = b""
        if os.path.exists(SCHEDULED):
            with open(SCHEDULED, "rb") as f:
                old = f.read()
        newer = not old or os.path.getmtime(SCRIPT) >= os.path.getmtime(SCHEDULED)
        if new != old and (force or newer):
            os.makedirs(os.path.dirname(SCHEDULED), exist_ok=True)
            tmp = SCHEDULED + ".tmp"
            with open(tmp, "wb") as f:
                f.write(new)
            os.replace(tmp, SCHEDULED)
            os.utime(SCHEDULED, (os.path.getmtime(SCRIPT),) * 2)  # 사본 시각 = 원본 시각, 다음 비교 기준
    except OSError as e:
        warn("예약 실행 사본을 맞추지 못했습니다: %s" % e)


def uninstall():
    if OS == "Darwin":
        label = "com.user." + TASK_NAME
        run(["launchctl", "bootout", "gui/%d/%s" % (os.getuid(), label)])
        plist = os.path.join(HOME, "Library", "LaunchAgents", label + ".plist")
        if os.path.exists(plist):
            os.remove(plist)
    elif OS == "Windows":
        run(["schtasks", "/Delete", "/F", "/TN", TASK_NAME])
    else:
        run(["systemctl", "--user", "disable", "--now", TASK_NAME + ".timer"])
        for ext in (".service", ".timer"):
            p = os.path.join(HOME, ".config", "systemd", "user", TASK_NAME + ext)
            if os.path.exists(p):
                os.remove(p)
        ok, cur = run_ok(["crontab", "-l"])
        if ok and CRON_MARK in cur:
            lines = [l for l in cur.splitlines() if CRON_MARK not in l]
            subprocess.run(["crontab", "-"], input="\n".join(lines) + "\n", text=True)
    if os.path.exists(SCHEDULED):
        os.remove(SCHEDULED)
    record_decline()
    print("예약 실행 해제")


# ---------- 출력 ----------

def print_status(st, cfg):
    print("[%s] 메모리 %sGB · 여유 %s%% · 스왑 %s/%sMB (%d%%) · 디스크 여유 %.0f/%.0fGB" % (
        st["os"], st["mem_total_gb"], st["mem_free_pct"], st["swap_used_mb"], st["swap_total_mb"],
        st["swap_used_pct"], st["disk_free_gb"], st["disk_total_gb"]))
    if st.get("pressure"):
        print("메모리 압박: %s" % {1: "보통", 2: "경고", 4: "위험"}.get(st["pressure"], st["pressure"]))
    print("메모리 큰 순서%s:" % (" (압축·스왑 포함)" if st["os"] == "Darwin" else ""))
    for t in st["top"][:10]:
        print("  %8s  %s (pid %s)" % (human(t["mem"]), t["name"], t["pid"]))
    why = over_threshold(st, cfg)
    print("기준 초과: " + (", ".join(why) if why else "없음"))


PRESSURE = {1: "보통", 2: "경고", 4: "위험"}


def scheduled_state(cfg):
    """예약 실행이 등록돼 있는지 한 줄로."""
    every = "%d분마다 점검, %d시간마다 정리" % (cfg["interval_min"], cfg["cleanup_every_hours"])
    if OS == "Darwin":
        ok = ("com.user." + TASK_NAME) in run(["launchctl", "list"])
        how = "launchd"
    elif OS == "Windows":
        ok, _ = run_ok(["schtasks", "/Query", "/TN", TASK_NAME])
        how = "작업 스케줄러"
    else:
        ok = run(["systemctl", "--user", "is-enabled", TASK_NAME + ".timer"]).strip() == "enabled"
        how = "systemd"
        if not ok:
            okc, cur = run_ok(["crontab", "-l"])
            ok, how = okc and CRON_MARK in cur, "crontab"
    if ok:
        return "켜짐 (%s, %s)" % (how, every)
    if cfg.get("schedule_declined"):
        return "꺼짐 — 사용자가 끔 (다시 묻지 않음, install 로 켬)"
    return "꺼짐 — 아직 묻지 않음 (켤지 한 번 물어 install)"


def read_log(days):
    since = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(time.time() - days * 86400))
    rows = []
    for path in (LOG + ".1", LOG):
        try:
            with open(path, encoding="utf-8") as f:
                for line in f:
                    try:
                        r = json.loads(line)
                    except ValueError:
                        continue
                    if r.get("at", "") >= since:
                        rows.append(r)
        except OSError:
            pass
    return rows


def _md(s):
    return s[5:16] if s else "-"  # "MM-DD HH:MM"


def report(cfg, days=7):
    """사람이 읽는 보고: 판정 → 기준 대비 수치·추이 → 자동 실행 상태 → 한 일 → 남은 후보 → 메모리 큰 앱."""
    state = {}
    try:
        with open(STATE, encoding="utf-8") as f:
            state = json.load(f)
    except Exception:
        pass
    st = status()
    why = over_threshold(st, cfg)
    t = cfg["thresholds"]
    out = []
    p = out.append

    verdict = ("부족 — " + ", ".join(why)) if why else "정상 — 기준을 넘은 것 없음"
    p("# 시스템 정리 보고 (%s)" % time.strftime("%Y-%m-%d %H:%M"))
    p("")
    p("판정: " + verdict)
    p("")

    # 1. 지금 수치와 기준, 추이
    hist = [h for h in state.get("history", []) if time.time() - h.get("t", 0) < 86400]

    def rng(key, fmt):
        vals = [h[key] for h in hist if h.get(key) is not None]
        return (fmt % min(vals) + " ~ " + fmt % max(vals)) if vals else "기록 없음"

    p("## 지금 상태")
    p("| 항목 | 지금 | 기준 | 지난 24시간(최저~최고) |")
    p("|---|---|---|---|")
    p("| 메모리 여유 | %s%% (%sGB 중) | %d%% 미만이면 부족 | %s |" % (
        st["mem_free_pct"], st["mem_total_gb"], t["mem_free_pct"], rng("free", "%d%%")))
    if st["os"] == "Darwin":
        pv = [h for h in hist if h.get("pressure")]
        bad = sum(1 for h in pv if h["pressure"] >= 2)
        p("| 메모리 압박 | %s | 경고 이상이면 부족 | %s |" % (
            PRESSURE.get(st.get("pressure"), "모름"),
            ("%d회 점검 중 경고 이상 %d회" % (len(pv), bad)) if pv else "기록 없음"))
        p("| 스왑 | %d%% (%s/%sMB) | 참고만 (맥은 늘 높음) | %s |" % (
            st["swap_used_pct"], st["swap_used_mb"], st["swap_total_mb"], rng("swap", "%d%%")))
    else:
        p("| 스왑 | %d%% (%s/%sMB) | %d%% 이상이면 부족 | %s |" % (
            st["swap_used_pct"], st["swap_used_mb"], st["swap_total_mb"], t["swap_used_pct"], rng("swap", "%d%%")))
    p("| 디스크 여유 | %.0fGB (%.0fGB 중) | %dGB 미만이면 부족 | %s |" % (
        st["disk_free_gb"], st["disk_total_gb"], t["disk_free_gb"], rng("disk", "%.0fGB")))
    p("")

    # 2. 자동 실행
    p("## 자동 실행")
    sched = scheduled_state(cfg)
    sched_on = sched.startswith("켜짐")
    p("- 예약: " + sched)
    p("- 마지막 점검: %s · 마지막 정리: %s" % (_md(state.get("checked_at")), _md(state.get("last_cleanup_at"))))
    if state.get("last_cleanup"):
        p("- 다음 정리: %s 이후 첫 점검 때" % time.strftime(
            "%m-%d %H:%M", time.localtime(state["last_cleanup"] + cfg["cleanup_every_hours"] * 3600)))
    for k, what, verb in (("process", "프로세스", "끄지"), ("worktree", "워크트리", "지우지")):
        until = cfg.get(k + "_dry_run_until")
        if not sched_on:
            continue
        if cfg[k + "_mode"] != "auto" and not until:
            p("- %s: dry-run 설정 — %s 않고 \"했을 것\"만 기록" % (what, verb))
        elif cfg[k + "_mode"] != "auto":
            p("- %s: 시험 기간%s — %s 않고 \"했을 것\"만 기록" % (
                what, (" (%s 까지)" % time.strftime("%m-%d", time.localtime(until))) if until else "", verb))
        else:
            p("- %s: 자동 정리 켜짐" % what)
    p("")

    # 3. 한 일
    rows = read_log(days)
    p("## 지난 %d일 한 일" % days)
    cleaned = [r for r in rows if r.get("action") == "clean"]
    ok = [r for r in cleaned if r.get("ok")]
    fail = [r for r in cleaned if not r.get("ok")]
    if not rows:
        p("- 기록 없음")
    if ok:
        p("정리함: %d건, %s 확보" % (len(ok), human(sum(r.get("bytes", 0) for r in ok))))
        p("")
        p("| 언제 | 무엇 | 크기 |")
        p("|---|---|---|")
        for r in ok[-30:]:
            p("| %s | %s | %s |" % (_md(r["at"]), r["label"], human(r.get("bytes", 0))))
        if len(ok) > 30:
            p("(앞선 %d건 생략)" % (len(ok) - 30))
    elif rows:
        p("- 정리한 것 없음")
    for r in fail:
        p("- 실패 %s %s: %s" % (_md(r["at"]), r["label"], r.get("err") or "이유 모름"))
    skips = {}
    for r in rows:
        if r.get("action") == "skip":
            skips[r["id"]] = r
    if skips:
        p("")
        p("건너뜀: %d건" % len(skips))
        for r in list(skips.values())[-10:]:
            p("- %s %s — %s" % (_md(r["at"]), r["label"], r.get("reason", "")))
    would = {}
    for r in rows:
        if r.get("action") == "would-clean":
            would[r["id"]] = r  # 같은 항목이 회차마다 다시 찍히므로 마지막 것만
    if would:
        p("")
        p("시험 기간이라 지우지 않은 것(지웠을 것): %d건, %s" % (
            len(would), human(sum(r.get("bytes", 0) for r in would.values()))))
    notes = [r for r in rows if r.get("action") == "notify"]
    if notes:
        p("")
        p("보낸 알림: %d건" % len(notes))
        for r in notes[-5:]:
            p("- %s %s: %s" % (_md(r["at"]), r.get("title", ""), r.get("msg", "")))
    errs = [r for r in rows if r.get("action") in ("error", "warn")]
    if errs:
        p("")
        p("오류·경고: %d건 (마지막: %s %s)" % (len(errs), _md(errs[-1]["at"]),
                                         errs[-1].get("error") or errs[-1].get("msg", "")))
    p("")

    # 4. 남은 후보 (마지막 정리 회차 기준, 새로 재지 않음)
    left = state.get("manual_left") or []
    if left:
        p("## 확인 후 정리할 것 (%s 기준, %d건 %s)" % (
            _md(state.get("last_cleanup_at")), len(left), human(sum(c["bytes"] for c in left))))
        for c in sorted(left, key=lambda c: -c["bytes"])[:8]:
            p("- %s  %s" % (human(c["bytes"]), c["label"]))
        if len(left) > 8:
            p("- 외 %d건 — 자세히는 scan" % (len(left) - 8))
        p("")

    # 5. 메모리 사용 현황(구성·구분별·앱별 합계와 24시간 증감)
    out.extend(memory_section(st, state, cfg))
    return "\n".join(out)


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return
    cmd, cfg = args[0], load_config()
    if cmd != "watch":
        sync_scheduled()
    if cmd == "status":
        st = status()
        if "--json" in args:
            print(json.dumps(st, ensure_ascii=False))
        else:
            print_status(st, cfg)
    elif cmd == "scan":
        cfg["_fresh"] = "--fresh" in args
        st = status()
        cands = scan(cfg, st)
        if "--json" in args:
            print(json.dumps(cands, ensure_ascii=False))
            return
        for lv, title in [("auto", "자동 정리 대상"), ("manual", "확인 후 정리"), ("keep", "건드리지 않음"), ("info", "알림만")]:
            rows = sorted([c for c in cands if c["level"] == lv], key=lambda c: -c["bytes"])
            print("\n[%s] %d건 %s" % (title, len(rows), human(sum(c["bytes"] for c in rows)) if rows else ""))
            for c in rows:
                print("  %-8s %s — %s\n           id=%s" % (human(c["bytes"]) if c["bytes"] else "", c["label"],
                                                            c["reason"], c["id"]))
        print("\n예약 실행 설정: 프로세스 %s, 워크트리 %s" % (cfg["process_mode"], cfg["worktree_mode"]))
    elif cmd == "clean":
        # 지우고 끄는 것은 되돌릴 수 없다 — --yes 가 없으면 무엇을 할지만 보여 준다
        dry = "--dry-run" in args or "--yes" not in args
        ids = None
        if "--ids" in args:
            i = args.index("--ids")
            if i + 1 >= len(args) or args[i + 1].startswith("--"):
                print("--ids 뒤에 scan 이 보여 준 id 를 쉼표로 이어 적는다")
                return
            ids = set(x.strip() for x in args[i + 1].split(",") if x.strip())
        elif "--auto" not in args:
            print("clean --auto 또는 clean --ids <id>,<id> 를 쓴다")
            return
        with Lock() as lock:
            if not lock.held:
                print("다른 정리(예약 실행)가 도는 중입니다. 잠시 뒤 다시 실행하세요.")
                return
            if ids is None:
                target = [c for c in scan(cfg) if c["level"] == "auto"]
            else:
                target = scan(cfg, ids=ids)
                for m in ids - set(c["id"] for c in target):
                    print("없음(이미 정리됐거나 조건이 바뀜): " + m)
            before = status()
            if dry:
                done = [dict(c, result=preview_result(c, cfg, trial=(ids is None))) for c in target if c["level"] != "info"]
            else:
                # --auto 는 시험 기간(dry-run) 설정을 따른다. 시험 기간에 지우려면 --ids 로 골라야 한다
                done = clean(target, cfg, False, scheduled=(ids is None))
        if dry:
            print("미리 보기 — 아직 아무것도 지우거나 끄지 않았습니다. 실행하려면 같은 명령에 --yes 를 붙입니다.")
        for d in done:
            print("%s  %s  %s" % (d["result"], human(d["bytes"]) if d["bytes"] else "", d["label"]))
        if not dry and done:
            after = status()
            print("\n스왑 %sMB → %sMB · 디스크 여유 %.1fGB → %.1fGB · 메모리 여유 %s%% → %s%%" % (
                before["swap_used_mb"], after["swap_used_mb"], before["disk_free_gb"], after["disk_free_gb"],
                before["mem_free_pct"], after["mem_free_pct"]))
    elif cmd == "memory":
        state = {}
        try:
            with open(STATE, encoding="utf-8") as f:
                state = json.load(f)
        except Exception:
            pass
        print("\n".join(memory_section(status(), state, cfg)))
    elif cmd == "report":
        days = 7
        if "--days" in args:
            try:
                days = int(args[args.index("--days") + 1])
            except (IndexError, ValueError):
                pass
        print(report(cfg, days))
    elif cmd == "watch":
        watch()
    elif cmd == "install":
        install(cfg)
    elif cmd == "uninstall":
        uninstall()
    else:
        print(__doc__)


if __name__ == "__main__":
    main()
