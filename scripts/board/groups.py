"""작업 세션 묶음: 어떤 세션이 어떤 세션을 띄웠는지 찾아 item에 group을 붙인다.

근거는 추측이 아니라 기록된 사실만 쓴다.
1. Orca 오케스트레이션 Run: coordinator 터미널 → worker 터미널 (Orca가 있을 때만)
2. 부모 대화 기록의 띄우기 명령 결과: `orca terminal create|agent launch|worktree create`가 돌려준 터미널 ID,
   `claude --bg`가 돌려준 `backgrounded · <id>`
터미널 ID ↔ 세션은 살아 있는 claude 프로세스의 ORCA_TERMINAL_HANDLE로 짝짓고, 끝난 뒤에도 쓰도록 저장한다.
같은 터미널을 나중에 다른 세션이 재사용하므로 짝은 덮어쓰지 않고 붙은 순서대로 쌓는다. 띄운 세션의 자식은
띄운 때 가까이 시작해 그 터미널에 붙은 세션 하나로 정하고 고정한다(#634).
3. 워크플로 러너(#674): 러너가 start 때 남긴 launched_by.session_id(parent_sid). 없는 옛 run은 부모 대화 기록의
   `workflow-driver.sh start` Bash 호출(cwd 또는 명령 안 cd 경로가 run repo와 같고, 시각이 started_at -2분~+10분)로 찾는다.
   부모를 못 찾은 무인 러너는 하네스 동작(section harness)으로 보낸다. 같은 묶음 안 같은 러너 폴더의 재실행은
   가장 나중 run 하나로 접고 앞선 run은 history로 옮긴다.
"""
import glob, json, os, re, shutil, subprocess, sys, threading, time
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import platform_compat as hplatform  # noqa: E402

HANDLE = re.compile(r"term_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
BG = re.compile(r"backgrounded · ([0-9a-f]{8})")
SPAWN = re.compile(r"orca\s+(terminal\s+create|agent\s+launch|worktree\s+create)|claude\b[^\n|;&]*--bg")
PR = re.compile(r"https://(?:bitbucket\.org/[\w.-]+/[\w.-]+/pull-requests|github\.com/[\w.-]+/[\w.-]+/pull)/\d+")
ISSUE = re.compile(r"\b([A-Z][A-Z0-9]{1,9})-(\d{1,6})\b")
DRIVER_START = re.compile(r"workflow-driver\.sh\b[^\n|;&]*\sstart\b")
CD = re.compile(r"(?:^|[;&|(]|&&)\s*cd\s+(\"[^\"]+\"|'[^']+'|[^\s;&|)]+)")
SCAN_VERSION = 4
HANDLE_HISTORY = 10  # 터미널마다 남기는 붙은 세션 수
SPAWN_LEAD = timedelta(minutes=2)  # 띄운 기록보다 이만큼 먼저 시작한 세션까지 자식 후보(기록 시각 오차)
SPAWN_WINDOW = timedelta(minutes=10)  # 띄운 뒤 이 안에 시작한 세션만 자식 후보
START_LINES = 50  # 세션 시작 시각을 찾을 때 읽는 transcript 앞 줄 수
DRIVER_CALLS = 50  # 대화 기록마다 남기는 러너 start 호출 수
TITLES = 200  # 부모 세션 제목 캐시 크기
_lock = threading.Lock()
_orca = {"at": 0.0, "runs": {}, "workers": []}


class Store:
    def __init__(self, path):
        self.path = path
        try:
            self.data = json.load(open(path))
        except Exception:
            self.data = {}
        handles = self.data.get("handles")
        handles = handles if isinstance(handles, dict) else {}
        # handle -> [sid, …] 붙은 순서. 옛 형식(handle -> sid)은 한 개짜리 이력으로 읽는다
        self.data["handles"] = {h: ([v] if isinstance(v, str) else [s for s in v if isinstance(s, str)])
                                for h, v in handles.items() if isinstance(v, (str, list))}
        self.data.setdefault("kids", {})  # handle -> 그 터미널을 띄운 부모의 자식 sid(한번 정하면 고정)
        self.data.setdefault("starts", {})  # sid -> 세션 시작 시각(ISO)
        self.data.setdefault("verified", {})  # "sid|id" -> True | 확인한 파일 크기
        self.data.setdefault("scan", {})  # transcript -> {offset, pending, handles, created, bg, drv}
        if not isinstance(self.data.get("titles"), dict):
            self.data["titles"] = {}  # sid -> 세션 제목(부모 세션이 목록에서 빠진 뒤 러너 묶음 제목으로)

    def save(self):
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        tmp = self.path + ".tmp"
        with open(tmp, "w") as f:
            json.dump(self.data, f)
        os.replace(tmp, self.path)


def _handles_of(pids):
    """살아 있는 프로세스 환경변수에서 Orca 터미널 ID를 읽는다. Windows에는 ps eww가 없어 빈 결과(#618)."""
    if not pids or hplatform.is_windows():
        return {}
    out = subprocess.run(["ps", "eww", "-o", "pid=,command=", "-p", ",".join(map(str, pids))],
                         capture_output=True, text=True, timeout=5).stdout
    found = {}
    for line in out.splitlines():
        pid, _, rest = line.strip().partition(" ")
        m = re.search(r"ORCA_TERMINAL_HANDLE=(term_[0-9a-f-]{36})", rest)
        if m and pid.isdigit():
            found[int(pid)] = m.group(1)
    return found


def _when(ts):
    """ISO 시각 → datetime. Python 3.9 fromisoformat은 Z를 못 읽는다."""
    try:
        at = datetime.fromisoformat(ts.replace("Z", "+00:00"))
    except (AttributeError, ValueError):
        return None
    return at if at.tzinfo else at.replace(tzinfo=timezone.utc)


def _start_of(path):
    """transcript 앞부분에서 처음 나오는 최상위 timestamp."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for n, line in enumerate(f):
                if n >= START_LINES:
                    break
                try:
                    ts = json.loads(line).get("timestamp")
                except Exception:
                    continue
                if isinstance(ts, str) and _when(ts):
                    return ts
    except OSError:
        pass
    return None


def _spawned_kid(store, handle, created):
    """부모가 handle을 띄운 시각(created) 가까이 시작해 그 터미널에 붙은 세션 중 가장 먼저 시작한 것. 모르면 None."""
    at = _when(created) if created else None
    if not at:
        return None
    starts = store.data["starts"]
    found = [(_when(starts.get(sid) or ""), sid) for sid in store.data["handles"].get(handle, [])]
    found = [(t, sid) for t, sid in found if t and at - SPAWN_LEAD <= t <= at + SPAWN_WINDOW]
    return min(found)[1] if found else None


def _scan_transcript(path, st):
    """부모 대화 기록에서 '띄우기 명령의 결과'로 받은 터미널 ID·bg ID만 뽑는다(새로 붙은 부분만)."""
    size = os.path.getsize(path)
    if st.get("offset", 0) > size or st.get("v") != SCAN_VERSION:
        st.clear()
        st["v"] = SCAN_VERSION
    if st.get("offset", 0) == size:
        return
    with open(path, "rb") as f:
        f.seek(st.get("offset", 0))
        chunk = f.read(size - st.get("offset", 0))
    chunk = chunk[: chunk.rfind(b"\n") + 1]
    pending = set(st.get("pending", []))
    handles, bgs = set(st.get("handles", [])), set(st.get("bg", []))
    created = st.get("created", {})  # handle -> 띄우기 결과를 받은 레코드의 timestamp(처음 값)
    prs, keys, seq = st.get("prs", {}), st.get("keys", {}), st.get("seq", 0)
    drv = st.get("drv", [])  # [{at, cwd}] 러너 start를 부른 Bash 호출
    for line in chunk.decode("utf-8", "replace").splitlines():
        if '"type":"user"' not in line and '"type":"assistant"' not in line:
            continue
        try:
            r = json.loads(line)
        except Exception:
            continue
        if r.get("isSidechain"):
            continue
        content = (r.get("message") or {}).get("content")
        # PR·이슈 바로가기: 사람 요청·에이전트 답·도구 결과(PR 만든 출력)에서. 시스템 주입문(isMeta)은 제외
        if not r.get("isMeta"):
            texts = []
            if isinstance(content, str):
                texts.append(("user" if r.get("type") == "user" else "agent", content))
            elif isinstance(content, list):
                for c in content:
                    if not isinstance(c, dict):
                        continue
                    if c.get("type") == "text":
                        texts.append(("user" if r.get("type") == "user" else "agent", c.get("text", "")))
                    elif c.get("type") == "tool_result":
                        t = c.get("content")
                        texts.append(("tool", t if isinstance(t, str) else json.dumps(t, ensure_ascii=False)))
            for who, t in texts:
                if who == "user" and t.lstrip().startswith(("<", "Base directory", "Caveat:", "This session is being continued")):
                    continue
                for url in PR.findall(t):
                    seq += 1
                    prs[url] = seq
                if who == "tool":
                    continue
                for m in ISSUE.finditer(t):
                    k = f"{m.group(1)}-{m.group(2)}"
                    seq += 1
                    e = keys.setdefault(k, {"n": 0, "seq": 0, "user": False})
                    e["n"] += 1
                    e["seq"] = seq
                    e["user"] = e["user"] or who == "user"
        if not isinstance(content, list):
            continue
        for c in content:
            if not isinstance(c, dict):
                continue
            cmd = str((c.get("input") or {}).get("command", "")) if c.get("type") == "tool_use" and c.get("name") == "Bash" else ""
            if cmd and DRIVER_START.search(cmd) and isinstance(r.get("timestamp"), str):
                cds = CD.findall(cmd[: DRIVER_START.search(cmd).start()])
                cwd = cds[-1].strip("\"'") if cds else r.get("cwd")
                if cwd and not os.path.isabs(cwd) and isinstance(r.get("cwd"), str):
                    cwd = os.path.join(r["cwd"], cwd)
                if cwd:
                    drv.append({"at": r["timestamp"], "cwd": cwd})
            if cmd and SPAWN.search(cmd):
                pending.add(c.get("id"))
            elif c.get("type") == "tool_result" and c.get("tool_use_id") in pending:
                pending.discard(c.get("tool_use_id"))
                text = c.get("content")
                text = text if isinstance(text, str) else json.dumps(text, ensure_ascii=False)
                found = HANDLE.findall(text)
                handles.update(found)
                if isinstance(r.get("timestamp"), str):
                    for h in found:
                        created.setdefault(h, r["timestamp"])
                bgs.update(BG.findall(text))
    if len(prs) > 30:
        prs = dict(sorted(prs.items(), key=lambda x: x[1])[-30:])
    if len(keys) > 60:
        keys = dict(sorted(keys.items(), key=lambda x: x[1]["seq"])[-60:])
    st.update(offset=st.get("offset", 0) + len(chunk), pending=sorted(pending)[-50:], handles=sorted(handles), bg=sorted(bgs),
              created=created, prs=prs, keys=keys, seq=seq, drv=drv[-DRIVER_CALLS:])


def _mentions(store, item, token):
    """세션 대화에 이 task/run ID가 실제로 나오는지. 같은 터미널에서 나중에 띄운 다른 세션을 잘못 묶지 않으려고."""
    path = item.get("transcript")
    if not token or not path or not os.path.isfile(path):
        return False
    key = f"{item['sid']}|{token}"
    size = os.path.getsize(path)
    seen = store.data["verified"].get(key)
    if seen is True or seen == size:
        return seen is True
    with open(path, "rb") as f:
        ok = token.encode() in f.read()
    store.data["verified"][key] = True if ok else size
    return ok


def _orca_state():
    if not shutil.which("orca") or time.time() - _orca["at"] < 20:
        return _orca
    def call(*args):
        out = subprocess.run(["orca", "orchestration", *args, "--json"], capture_output=True, text=True, timeout=8)
        res = json.loads(out.stdout)
        return res.get("result") or {} if res.get("ok") else {}
    try:
        runs = {r["id"]: r for r in call("run-list").get("runs", [])}
        workers, cursor = [], None
        for _ in range(3):
            page = call("worker-list", "--limit", "100", *(["--cursor", cursor] if cursor else []))
            workers += page.get("workers", [])
            cursor = (page.get("page") or {}).get("nextCursor")
            if not cursor:
                break
        _orca.update(at=time.time(), runs=runs, workers=workers)
    except Exception:
        _orca["at"] = time.time()
    return _orca


def _same_path(a, b):
    if not a or not b:
        return False
    a, b = os.path.normpath(a), os.path.normpath(b)
    return a == b or os.path.realpath(a) == os.path.realpath(b)


def _fallback_parent(runner, work, store):
    """launched_by가 없는 옛 run: 같은 저장소에서 started_at -SPAWN_LEAD~+SPAWN_WINDOW 안에 러너 start를 부른 세션 중 가장 가까운 것."""
    at = _when(runner.get("started_at") or "")
    if not at:
        return None
    best = None
    for w in work:
        for call in store.data["scan"].get(w.get("transcript") or "", {}).get("drv", []):
            t = _when(call.get("at") or "")
            if t and at - SPAWN_LEAD <= t <= at + SPAWN_WINDOW and _same_path(call.get("cwd"), runner.get("cwd")):
                gap = abs((t - at).total_seconds())
                if best is None or gap < best[0]:
                    best = (gap, w["sid"])
    return best[1] if best else None


def _fold_reruns(runners, items):
    """같은 묶음·같은 러너 폴더의 run은 가장 나중 것(폴더명 사전순 마지막, #703과 같은 기준) 하나만 남기고 앞선 run은 history로."""
    by = {}
    for r in runners:
        if r.get("group") and r.get("run_dir"):
            by.setdefault((r["group"]["id"], r["run_dir"]), []).append(r)
    drop = set()
    for runs in by.values():
        if len(runs) < 2:
            continue
        runs.sort(key=lambda r: os.path.basename(os.path.dirname(r.get("log") or "")), reverse=True)
        runs[0]["history"] = [{"run_id": r.get("run_id"), "at": r.get("at"), "state": r.get("state"), "detail": r.get("detail")}
                              for r in runs[1:]]
        drop.update(id(r) for r in runs[1:])
    if drop:
        items[:] = [i for i in items if id(i) not in drop]


def prune_groups(items, hours):
    """묶음의 모든 항목이 끝났고(done, 또는 idle이면서 살아 있지 않음) 가장 최근 at이 hours보다 오래됐으면 묶음째 뺀다.
    끝나지 않은 항목이 하나라도 있으면 묶음을 그대로 둔다 — 조율자가 끝나도 자식이 돌면 남는다."""
    by = {}
    for i in items:
        if i.get("section") == "work" and i.get("group"):
            by.setdefault(i["group"]["id"], []).append(i)
    cut = datetime.now(timezone.utc) - timedelta(hours=hours)
    gone = set()
    for gid, l in by.items():
        ended = all(i.get("state") in ("done", "idle") and not i.get("live") for i in l)
        last = max((_when(i.get("at") or "") for i in l if _when(i.get("at") or "")), default=None)
        if ended and last and last < cut:
            gone.add(gid)
    return [i for i in items if not (i.get("section") == "work" and i.get("group") and i["group"]["id"] in gone)]


def annotate(items, store_path):
    """work 항목에 group={id,title,role,source}와 subagents={total,active}를 붙인다. items를 제자리에서 바꾼다.
    워크플로 러너는 띄운 세션 묶음에 넣거나(member), 사람이 띄웠으면 그대로, 부모를 못 찾으면 하네스 동작으로 보낸다."""
    work = [i for i in items if i.get("section") == "work" and i.get("sid")]
    runners = [i for i in items if i.get("section") == "work" and i.get("kind") == "runner"]
    if not work and not runners:
        return
    with _lock:
        store = Store(store_path)
        live = {i["pid"]: i["sid"] for i in work if i.get("pid")}
        fresh = _handles_of(list(live))
        for pid, h in fresh.items():
            seen = store.data["handles"].setdefault(h, [])
            if live[pid] not in seen:
                seen.append(live[pid])
                del seen[:-HANDLE_HISTORY]
        for i in work:  # 지금 이 프로세스가 붙어 있는 터미널(입력 보내기에 쓴다). 저장된 짝이 아니라 방금 읽은 값만
            if i.get("pid") in fresh:
                i["orca_handle"] = fresh[i["pid"]]
        handles = store.data["handles"]
        by_sid = {i["sid"]: i for i in work}
        attached = {sid for seen in handles.values() for sid in seen}
        starts = store.data["starts"]
        for i in work:
            if i["sid"] in attached and i["sid"] not in starts and i.get("transcript"):
                ts = _start_of(i["transcript"])
                if ts:
                    starts[i["sid"]] = ts
        store.data["starts"] = {sid: ts for sid, ts in starts.items() if sid in attached}

        def recent(handle, token):
            """그 터미널에 붙었던 세션 중 대화에 token이 나오는 가장 최근 세션."""
            for sid in reversed(handles.get(handle) or []):
                if sid in by_sid and _mentions(store, by_sid[sid], token):
                    return sid
            return None
        by_short = {i.get("short_id"): i["sid"] for i in work}

        groups, member = {}, {}  # gid -> {title, coord, source}; sid -> gid
        orca = _orca_state()
        for w in orca["workers"]:
            run = orca["runs"].get(w.get("runId"))
            sid = recent(w.get("agentTerminalHandle"), w.get("taskId")) if run else None
            if not sid:
                continue
            gid = "orca|" + run["id"]
            coord = recent(run.get("coordinator_handle"), run["id"])
            groups.setdefault(gid, {"title": run.get("objective") or run["id"], "coord": coord, "source": "orca"})
            member[sid] = gid
        for parent in work:
            path = parent.get("transcript")
            if not path or not os.path.isfile(path):
                continue
            st = store.data["scan"].setdefault(path, {})
            try:
                _scan_transcript(path, st)
            except OSError:
                continue
            fixed = store.data["kids"]
            for h in st.get("handles", []):
                if h not in fixed:
                    kid = _spawned_kid(store, h, st.get("created", {}).get(h))
                    if kid and kid != parent["sid"]:
                        fixed[h] = kid
            kids = [fixed.get(h) for h in st.get("handles", [])] + [by_short.get(b) for b in st.get("bg", [])]
            for kid in kids:
                if kid in by_sid and kid != parent["sid"] and kid not in member:
                    gid = "spawn|" + parent["sid"]
                    groups.setdefault(gid, {"title": parent.get("title"), "coord": parent["sid"], "source": "spawn"})
                    member[kid] = gid
        # 이슈 키 접두어는 사람이 직접 입력한 적 있는 것만 인정(UTF-8, SHA-256 같은 오탐 제외)
        prefixes = {p.strip() for p in os.environ.get("BOARD_JIRA_PROJECTS", "").split(",") if p.strip()}
        for st in store.data["scan"].values():
            prefixes |= {k.split("-")[0] for k, e in st.get("keys", {}).items() if e.get("user")}
        for i in work:
            st = store.data["scan"].get(i.get("transcript") or "", {})
            prs = [u for u, _ in sorted(st.get("prs", {}).items(), key=lambda x: -x[1])][:3]
            keys = [k for k, e in sorted(st.get("keys", {}).items(), key=lambda x: (-x[1]["user"], -x[1]["seq"]))
                    if k.split("-")[0] in prefixes][:3]
            if prs or keys:
                i["refs"] = {"prs": prs, "issues": keys}
        titles = store.data["titles"]
        for i in work:
            if i.get("title"):
                titles.pop(i["sid"], None)
                titles[i["sid"]] = i["title"]
        store.data["titles"] = dict(list(titles.items())[-TITLES:])
        parents = {}  # id(runner) -> 부모 sid
        for r in runners:
            lb = r.get("launched_by") if isinstance(r.get("launched_by"), dict) else None
            if r.get("parent_sid"):
                parents[id(r)] = r["parent_sid"]
            elif lb is None:
                sid = _fallback_parent(r, work, store)
                if sid:
                    parents[id(r)] = sid
        live_paths = {i.get("transcript") for i in work}
        store.data["scan"] = {p: s for p, s in store.data["scan"].items() if p in live_paths}
        store.data["verified"] = {k: v for k, v in store.data["verified"].items() if k.split("|")[0] in by_sid}
        store.save()

    runner_groups = {}
    for r in runners:
        parent = parents.get(id(r))
        if not parent:
            if not (isinstance(r.get("launched_by"), dict) and r["launched_by"].get("human") is True):
                r["section"] = "harness"  # 부모를 모르는 무인 실행: 작업이 아니라 하네스 동작
            continue
        gid = "spawn|" + parent
        if gid not in groups:
            p = by_sid.get(parent)
            groups[gid] = {"title": (p or {}).get("title") or titles.get(parent) or r.get("title"),
                           "coord": parent if p else None, "source": "spawn"}
        runner_groups.setdefault(gid, []).append(r)
    for gid, g in groups.items():
        coord = g["coord"]
        if coord in by_sid and coord not in member:
            member[coord] = gid
    for sid, gid in member.items():
        g = groups[gid]
        by_sid[sid]["group"] = {"id": gid, "title": g["title"], "source": g["source"],
                                "role": "coord" if sid == g["coord"] else "member"}
    for gid, rs in runner_groups.items():
        g = groups[gid]
        for r in rs:
            r["group"] = {"id": gid, "title": g["title"], "source": g["source"], "role": "member"}
    _fold_reruns(runners, items)
    now = time.time()
    for i in work:
        path = i.get("transcript")
        if not path:
            continue
        subs = glob.glob(os.path.join(path[: -len(".jsonl")], "subagents", "*.jsonl"))
        if subs:
            i["subagents"] = {"total": len(subs), "active": sum(1 for s in subs if now - os.path.getmtime(s) < 90)}
