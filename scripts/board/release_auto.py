"""하네스 보드 '릴리스 판정'(#1327) 데이터와 설정. 판정·기록·설정 쓰기는 scripts/release-auto.sh가 하고, 여기서는 그 출력을 읽어
화면에 필요한 값만 남기고 검증한 인자만 넘긴다.

- 보기: release-auto.sh status --json(설정과 기록 파일만 읽는다)을 쓴다. gh·claude를 부르지 않는다.
- 고를 수 있는 저장소: status --available은 세션 기록 전체에서 저장소를 찾아 느리므로 뒤에서 읽어 AVAILABLE_TTL 동안 둔다.
  아직 읽지 못했으면 available은 null이고 available_loading이 true다.
- 설정: release-auto.sh configure(값 검증·원자적 쓰기의 단일 작성자)로만 쓴다.
- 외부 프로세스는 subprocess 인자 배열로만 부른다. http(s)가 아닌 주소는 화면에 넘기지 않는다.
"""
import json, os, re, subprocess, sys, threading, time
if os.path.dirname(os.path.abspath(__file__)) not in sys.path:  # 파일 경로로 따로 불러도 형제 모듈을 찾게
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import platform_compat as hplatform  # noqa: E402

DIR = os.path.dirname(os.path.abspath(__file__))
RELEASE_AUTO_SH = os.path.normpath(os.path.join(DIR, "..", "release-auto.sh"))
REPO_ID_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
STAGES = ("judge", "off")
RUNS_LIMIT = 50
AVAILABLE_TTL = 600


def _child_env():
    """판정 설정(HM_RELEASE_*)은 자식이 ~/.ai-harness/config에서 다시 읽는다. 서버를 띄운 시점의 환경 값이 지운 키를 되살리지 않게 뺀다."""
    return {k: v for k, v in os.environ.items() if not k.startswith("HM_RELEASE_")}


def _run(args, timeout):
    try:
        out = subprocess.run([hplatform.bash(), RELEASE_AUTO_SH, *args], capture_output=True, text=True, timeout=timeout,
                             env=_child_env(), stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return 1, "", f"{timeout}초 안에 끝나지 않았습니다"
    except OSError as e:
        return 1, "", str(e.strerror or e)
    return out.returncode, out.stdout, out.stderr


def _last_line(text):
    lines = [l.strip() for l in (text or "").splitlines() if l.strip()]
    return lines[-1][:300] if lines else ""


def _text(v, n=600):
    return str(v)[:n] if isinstance(v, (str, int, float)) and not isinstance(v, bool) and str(v) else None


def _num(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def _dicts(v):
    return [x for x in v if isinstance(x, dict)] if isinstance(v, list) else []


def _record(r):
    model = r.get("model") if isinstance(r.get("model"), dict) else {}
    web = r.get("web")
    return {**{k: _text(r.get(k), 200) for k in ("at", "project", "source_sha", "tag", "ci", "verdict")},
            "web": web if isinstance(web, str) and re.match(r"https?://", web) else None,
            "commits": _num(r.get("commits")), "fragments": _num(r.get("fragments")),
            "reasons": [_text(x.get("code"), 60) for x in _dicts(r.get("reasons"))],
            "model": {"status": _text(model.get("status"), 20), "reason": _text(model.get("reason"), 60), "cost_usd": _num(model.get("cost_usd"))},
            "changes": [{"id": _text(c.get("id"), 60), "title": _text(c.get("title")), "summary": _text(c.get("summary")),
                         "user_visible": c.get("user_visible") is not False,
                         "reasons": [_text(x, 60) for x in c.get("reasons") or [] if isinstance(x, str)],
                         "evidence": [{k: _text(e.get(k)) for k in ("kind", "ref", "note")} for e in _dicts(c.get("evidence"))]}
                        for c in _dicts(r.get("changes"))]}


class Store:
    def __init__(self):
        self._lock = threading.Lock()
        self._available = None
        self._available_at = 0.0
        self._loading = False

    # ── 보기 ────────────────────────────────────────────────────────────────
    def _load_available(self):
        found = None
        try:
            rc, out, _ = _run(["status", "--json", "--available"], 120)
            if rc == 0:
                rows = _dicts(json.loads(out).get("available"))
                found = [{"project": r["project"], "tag_release": r.get("tag_release") is True} for r in rows if isinstance(r.get("project"), str)]
        except (ValueError, AttributeError):
            pass
        finally:
            with self._lock:
                if found is not None:
                    self._available = found
                self._available_at = time.time()  # 실패해도 잠시 쉰다 — 보기 요청마다 다시 띄우지 않게
                self._loading = False

    def _repos(self):
        with self._lock:
            if not self._loading and time.time() - self._available_at > AVAILABLE_TTL:
                self._loading = True
                threading.Thread(target=self._load_available, daemon=True).start()
            return self._available, self._loading

    def view(self):
        rc, out, err = _run(["status", "--json"], 30)
        try:
            st = json.loads(out) if rc == 0 else None
        except ValueError:
            st = None
        if not isinstance(st, dict):
            return {"ok": False, "message": "릴리스 판정 기록을 읽지 못했습니다. " + (_last_line(err) or "잠시 뒤 다시 불러오세요.")}
        available, loading = self._repos()
        runs = [_record(r) for r in _dicts(st.get("runs"))]
        last = {r["project"]: i for i, r in enumerate(runs)}  # 기록이 많은 저장소가 다른 저장소의 마지막 판정을 밀어내지 않게
        runs = [r for i, r in enumerate(runs) if i >= len(runs) - RUNS_LIMIT or last[r["project"]] == i]
        runs.reverse()
        return {"ok": True, "on": st.get("on") is True, "repos": st.get("repos") if isinstance(st.get("repos"), dict) else {},
                "available": available, "available_loading": loading, "runs": runs}

    # ── 설정 ────────────────────────────────────────────────────────────────
    def configure(self, req):
        if any(k not in ("on", "repos") for k in req):
            return 400, {"ok": False, "message": "모르는 설정입니다. 켜기와 저장소별 판정만 바꿀 수 있습니다."}
        args = []
        if "on" in req:
            if not isinstance(req["on"], bool):
                return 400, {"ok": False, "message": "릴리스 판정은 켬·끔만 고를 수 있습니다."}
            args.append("--on" if req["on"] else "--off")
        repos = req.get("repos", {})
        if not isinstance(repos, dict) or any(not REPO_ID_RE.fullmatch(k) or v not in STAGES for k, v in repos.items()):
            return 400, {"ok": False, "message": "저장소별 판정은 켬·끔만 고를 수 있습니다."}
        for repo, stage in repos.items():
            args += ["--repo", f"{repo}={stage}"]
        if not args:
            return 400, {"ok": False, "message": "바꿀 값이 없습니다."}
        rc, _, err = _run(["configure", *args], 30)
        if rc != 0:
            return 400, {"ok": False, "message": "설정을 저장하지 못했습니다. " + (_last_line(err) or "설정 파일에 쓸 수 있는지 확인하세요.")}
        return 200, {"ok": True, "message": "내 설정에 저장했습니다. 다음 정기 실행부터 적용됩니다."}
