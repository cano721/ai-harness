"""하네스 보드 '이슈 감시' 데이터와 동작. 판정·상태 전이·라벨은 scripts/issue-auto.sh가 하고, 여기서는 그 출력을 읽어 모으고
검증한 인자만 넘긴다.

- 보기: issue-auto.sh status와 runs --limit 50만 쓴다(gh를 다시 부르지 않는다). 저장소별 라벨 설정(sources: 제외·우선순위·상태 라벨
  매핑)과 대기열 항목의 우선순위·선행 대기 사유는 status가 낸 값을 읽기 전용으로 싣는다. 처리 이력 행은 runs.jsonl 줄 번호(seq)를 달아
  보드가 새 결과만 토스트로 알리게 한다. http(s)가 아닌 주소는 화면에 넘기지 않는다.
- 결정 답: 서버가 먼저 런 ID·알려진 런·열린 결정·옵션 key·자유 서술 제약을 검사한다. 이슈 감시 기록의 런은 issue-auto.sh answer
  (같은 lock·기록·라벨 경로)로, 사람이 start --issue로 띄운 이슈 런은 그 저장소의 driver resume --decide ... --decided-by board를
  detached로 띄운다(출력은 런 폴더 로그). 보드 요청은 resume이 도는 동안 막히지 않는다.
- 다시 실행(#1223): 결정 질문 없이 멈추거나 실패한 모니터링 소스 기록은 키를 검사한 뒤 issue-auto.sh retry <key>(tick lock 안 재큐잉의
  단일 작성자)로만 다시 큐에 넣는다. 진행 중·대상 아닌 상태와 거부(열린 결정 질문·회차 진행 중)는 409로 안내한다.
- 설정: 감시 켜기·조치 단계·상한·동시 실행 수(1~5)·예산·허용 작성자는 issue-auto.sh configure(값 검증·원자적 쓰기의 단일 작성자),
  무인 병합(HM_ISSUE_AUTO_MERGE)은 settings.write_user_config(다른 줄·권한 보존)로 쓴다.
- 외부 프로세스는 subprocess 인자 배열로만 부른다. 셸 문자열을 만들지 않는다.
"""
import glob, json, os, re, subprocess, sys
if os.path.dirname(os.path.abspath(__file__)) not in sys.path:  # 파일 경로로 따로 불러도 형제 모듈을 찾게
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import platform_compat as hplatform  # noqa: E402

DIR = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.path.normpath(os.path.join(DIR, ".."))
ISSUE_AUTO_SH = os.environ.get("BOARD_ISSUE_AUTO_SH") or os.path.join(SCRIPTS, "issue-auto.sh")
RUNNER_REL = os.path.join(".ai-harness", "workflows", "workflow-driver.sh")
RUNS_LIMIT = 50
RUN_RE = re.compile(r"^[A-Za-z0-9._-]{1,120}$")
REPO_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
RETRY_KEY_RE = re.compile(r"^[^#\s]+#monitor:[A-Za-z0-9_-]+:[A-Za-z0-9._:-]+$")  # issue-auto.sh retry와 같은 키 규칙
KEY_LIKE = re.compile(r"^[A-Za-z0-9_-]{1,8}$")  # issue-auto.sh answer와 같은 규칙: 옵션 key처럼 생긴 짧은 낱말은 오타로 본다
TEXT_MAX = 500
DECIDES_MAX = 20
ACTIONS = ("triage", "pr", "merge")
HISTORY_EVENTS = ("finished", "needs_info", "merged", "post_merge_verified", "post_merge_failed", "pr_closed")
CONFIG_KEYS = ("on", "actions", "daily_max", "concurrency", "budget", "authors", "merge")
CONCURRENCY_MAX = 5  # issue-auto.sh의 SLOT_MAX와 같다


def _child_env():
    """감시 설정(HM_ISSUE_*)은 자식이 ~/.ai-harness/config에서 다시 읽는다. 서버를 띄운 시점의 환경 값이 지운 키를 되살리지 않게 뺀다."""
    return {k: v for k, v in os.environ.items() if not k.startswith("HM_ISSUE_")}


def _run(args, timeout, extra_env=None):
    try:
        out = subprocess.run([hplatform.bash(), ISSUE_AUTO_SH, *args], capture_output=True, text=True, timeout=timeout,
                             env={**_child_env(), **(extra_env or {})}, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return "timeout", "", f"{timeout}초 안에 끝나지 않았습니다"
    return out.returncode, out.stdout, out.stderr


def _last_line(*texts):
    for t in texts:
        lines = [l.strip() for l in (t or "").splitlines() if l.strip()]
        if lines:
            return lines[-1][:300]
    return ""


def _json_lines(text):
    out = []
    for line in (text or "").splitlines():
        try:
            v = json.loads(line)
        except ValueError:
            continue
        if isinstance(v, dict):
            out.append(v)
    return out


def _http(url):
    return url if isinstance(url, str) and re.match(r"^https?://", url, re.I) else None


def _text(v, n=300):
    return str(v)[:n] if isinstance(v, (str, int, float)) and not isinstance(v, bool) and str(v) != "" else None


def _num(v):
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    return int(v) if float(v).is_integer() else round(float(v), 2)


def _labels(v, n=50):
    """문자열 목록(라벨·선행 참조)만 남긴다. 목록이 아니면 None."""
    if not isinstance(v, list):
        return None
    return [_text(x, 100) for x in v if isinstance(x, str) and x][:n]


def _source(e):
    """issue-auto.sh status의 sources 항목 — 저장소별 적용 중인 라벨 설정(읽기 전용) 또는 설정 오류."""
    if not isinstance(e, dict) or not isinstance(e.get("project"), str):
        return None
    if e.get("error"):
        return {"project": _text(e["project"]), "error": _text(e.get("error")), "message": _text(e.get("message"))}
    sl = e.get("state_labels") if isinstance(e.get("state_labels"), dict) else {}
    return {"project": _text(e["project"]), "from": _text(e.get("from")),
            "exclude_labels": _labels(e.get("exclude_labels")) or [], "priority_labels": _labels(e.get("priority_labels")) or [],
            "state_labels": {k: _text(v, 100) for k, v in sl.items() if isinstance(k, str) and isinstance(v, str)}}


class Store:
    def __init__(self, data, read_config, write_config):
        self.data = data
        self.read_config = read_config
        self.write_config = write_config
        self.runs_file = os.path.join(data, "issue-auto", "runs.jsonl")

    # ── 보기 ────────────────────────────────────────────────────────────────
    def _status(self):
        rc, out, err = _run(["status"], 30)
        rows = _json_lines(out)
        if rc != 0 or not rows:
            return None, "이슈 감시 상태를 읽지 못했습니다. " + (_last_line(err, out) or f"issue-auto.sh가 {rc}로 끝났습니다.")
        return rows[-1], None

    def _line_count(self):
        try:
            with open(self.runs_file, "rb") as f:
                return sum(1 for _ in f)
        except OSError:
            return 0

    def _entry(self, e):
        row = {"key": _text(e.get("key")), "title": _text(e.get("title")), "url": _http(e.get("url"))}
        for k in ("status", "reason", "queued_at", "started_at", "run_id", "action", "priority_label", "wait_reason"):
            if e.get(k) is not None:
                row[k] = _text(e.get(k))
        waiting_on = _labels(e.get("waiting_on"))
        if waiting_on:
            row["waiting_on"] = waiting_on
        if e.get("pr") is not None:
            row["pr"] = _http(e.get("pr"))
        if e.get("answer_pending"):
            row["answer_pending"] = True
        return row

    def view(self):
        st, err = self._status()
        if st is None:
            return {"ok": False, "message": err}
        rc, out, rerr = _run(["runs", "--limit", str(RUNS_LIMIT)], 30)
        events = []
        if rc == 0:
            raw = [l for l in (out or "").splitlines() if l.strip()]
            first = max(1, self._line_count() - len(raw) + 1)
            for i, line in enumerate(raw):
                try:
                    v = json.loads(line)
                except ValueError:
                    continue
                if isinstance(v, dict):
                    v["_seq"] = first + i
                    events.append(v)
        cfg = st.get("config") or {}
        lists = {k: [self._entry(e) for e in (st.get(k) or []) if isinstance(e, dict)] for k in ("queue", "running", "waiting", "merging")}
        # 제목·주소가 이벤트에 없으면(예전 기록·병합 이벤트) 같은 이슈의 다른 기록에서 채운다.
        known = {}
        for e in [*events, *[r for v in lists.values() for r in v]]:
            k = e.get("key") or e.get("issue")
            if isinstance(k, str):
                known.setdefault(k, {})
                for f in ("title", "url"):
                    if _text(e.get(f)) and not known[k].get(f):
                        known[k][f] = e.get(f)
        history = []
        for e in events:
            if e.get("event") not in HISTORY_EVENTS or not isinstance(e.get("issue"), str):
                continue
            k = e["issue"]
            result = e.get("outcome") if e.get("event") == "finished" else e.get("event")
            history.append({"seq": e["_seq"], "key": k, "at": _text(e.get("at")), "event": e.get("event"), "result": _text(result),
                            "reason": _text(e.get("reason")), "title": _text(e.get("title") or known.get(k, {}).get("title")),
                            "url": _http(e.get("url") or known.get(k, {}).get("url")), "pr": _http(e.get("pr")),
                            "duration_s": _num(e.get("duration_s")), "run_id": _text(e.get("runner_run"))})
        history.reverse()
        stalled = {}
        for e in events:
            if e.get("event") == "cursor_stalled" and isinstance(e.get("project"), str):
                stalled[e["project"]] = e.get("cursor")
        cursors = {p: {"cursor": c, "stalled": stalled.get(p) is not None and stalled.get(p) == c}
                   for p, c in (st.get("cursors") or {}).items() if isinstance(p, str)}
        # 한 이슈에 이슈 감시가 연 열린 PR이 둘 이상(#1132): 기록의 dup_prs(status duplicates)에서 시작해, 최근 이벤트 창의
        # duplicate_prs가 덮고 뒤에 온 duplicate_prs_cleared가 걷는다. 이벤트 창(RUNS_LIMIT)을 벗어나도 기록이 알림을 잇는다.
        def dup_row(k, src, prs):
            prs = [u for u in (_http(u) for u in (prs if isinstance(prs, list) else [])) if u]
            if len(prs) < 2:
                return None
            return {"key": _text(k), "title": _text(src.get("title") or known.get(k, {}).get("title")),
                    "url": _http(src.get("url") or known.get(k, {}).get("url")), "prs": prs}
        dups = {}
        for d in st.get("duplicates") or []:
            if isinstance(d, dict) and isinstance(d.get("key"), str):
                row = dup_row(d["key"], d, d.get("prs"))
                if row:
                    dups[d["key"]] = row
        for e in events:
            k = e.get("issue")
            if not isinstance(k, str):
                continue
            if e.get("event") == "duplicate_prs":
                row = dup_row(k, e, e.get("prs"))
                if row:
                    dups[k] = row
            elif e.get("event") == "duplicate_prs_cleared":
                dups.pop(k, None)
        merge = (self.read_config().get("HM_ISSUE_AUTO_MERGE") or "") == "1"
        return {"ok": True, "on": bool(cfg.get("on")), "last_tick": st.get("last_tick"), "repos": cfg.get("repos") or [],
                "actions": cfg.get("actions") or {}, "default_action": cfg.get("default_action") or "pr",
                "daily_max": cfg.get("daily_max"), "daily_unlimited": bool(cfg.get("daily_unlimited")),
                "concurrency": _num(cfg.get("concurrency")) or 1,
                "budget_usd": cfg.get("budget_usd"), "authors": cfg.get("authors") or [], "merge": merge,
                "started_today": st.get("started_today") or 0, "cost_today_usd": _num(st.get("cost_today_usd")) or 0,
                "runner_lock_busy": bool(st.get("runner_lock_busy")), "runner_slots_busy": _num(st.get("runner_slots_busy")) or 0,
                "cursors": cursors, "duplicates": list(dups.values()), **lists,
                "sources": [x for x in (_source(e) for e in (st.get("sources") or [])) if x],
                "history": history, "runs_error": None if rc == 0 else (_last_line(rerr) or "실행 기록을 읽지 못했습니다")}

    # ── 결정 답 ─────────────────────────────────────────────────────────────
    def _find_run(self, run, st):
        """(종류, 런 폴더, 기록) — 종류는 issue-auto | runner | busy(이슈 감시가 이어 가는 중) | None."""
        for e in (st or {}).get("waiting") or []:
            if isinstance(e, dict) and e.get("run_id") == run and e.get("status") == "needs-decision":
                return "issue-auto", e.get("runner_dir") or "", e
        for e in (st or {}).get("running") or []:
            if isinstance(e, dict) and e.get("run_id") == run:
                return "busy", "", e
        for path in sorted(glob.glob(os.path.join(self.data, "runs", "*", run, "state.json"))):
            d = os.path.dirname(path)
            if not os.path.islink(d):
                return "runner", d, None
        return None, "", None

    @staticmethod
    def _answers(req, decisions):
        """요청 → ([--decide 값], 오류 코드, 메시지). 오류가 없으면 코드 None."""
        by_id = {str(d.get("id")).upper(): d for d in decisions if isinstance(d, dict) and d.get("id") is not None}
        done = {str(d.get("id")) for d in decisions if isinstance(d, dict) and d.get("status") == "answered"}
        ids = {str(d.get("id")) for d in decisions if isinstance(d, dict)}
        out = []
        items = req.get("decides")
        if items is None:
            items = []
        if not isinstance(items, list) or len(items) > DECIDES_MAX:
            return None, 400, "답 목록이 올바르지 않습니다."
        for it in items:
            if not isinstance(it, dict) or not isinstance(it.get("id"), str):
                return None, 400, "답마다 결정 ID가 필요합니다."
            d = by_id.get(it["id"].strip().upper())
            if d is None:
                return None, 400, f"이 런에 없는 결정입니다: {it['id'][:40]}"
            did = str(d.get("id"))
            if d.get("status") == "answered":
                return None, 409, f"{did}은(는) 이미 답한 결정입니다. 화면을 새로 고쳐 확인하세요."
            deps = [p for p in (d.get("depends_on") or []) if p not in done and p in ids]
            if d.get("status") != "open" or deps:
                return None, 400, f"{did}은(는) 앞 결정({', '.join(deps) or '이전 결정'})에 답한 뒤 열립니다."
            keys = {str(o.get("key")).lower(): str(o.get("key")) for o in (d.get("options") or []) if isinstance(o, dict) and o.get("key") is not None}
            if "answer" in it:
                v = it.get("answer")
                if not isinstance(v, str) or v.strip().lower() not in keys:
                    return None, 400, f"{did}의 옵션이 아닙니다. 옵션: {', '.join(keys.values())}"
                out.append(f"{did}={keys[v.strip().lower()]}")
            elif "text" in it:
                v = it.get("text")
                if not isinstance(v, str) or not v.strip() or len(v.strip()) > TEXT_MAX:
                    return None, 400, f"{did}의 답은 1~{TEXT_MAX}자로 적어 주세요."
                if re.search(r"[\r\n\x00]", v):
                    return None, 400, f"{did}의 답에는 줄바꿈을 쓸 수 없습니다."
                v = v.strip()
                if v.lower() in keys:
                    out.append(f"{did}={keys[v.lower()]}")
                elif KEY_LIKE.match(v):
                    return None, 400, f"{did}의 옵션이 아닙니다: {v}. 자유 서술은 문장으로 적어 주세요."
                else:
                    out.append(f"{did}={v}")
            else:
                return None, 400, f"{did}에 고른 옵션이나 답이 없습니다."
        if req.get("all_recommended") is True:
            out.append("all=recommended")
        elif req.get("all_recommended") not in (None, False):
            return None, 400, "추천안으로 모두 답하기 값이 올바르지 않습니다."
        if not out:
            return None, 400, "보낼 답이 없습니다."
        return out, None, None

    def decide(self, req):
        run = req.get("run")
        if not isinstance(run, str) or not RUN_RE.match(run) or run in (".", ".."):
            return 400, {"ok": False, "message": "런 ID가 올바르지 않습니다."}
        st, _ = self._status()
        kind, rdir, _rec = self._find_run(run, st)
        if kind is None:
            return 404, {"ok": False, "message": "이 보드가 아는 런이 아닙니다. 화면을 새로 고쳐 확인하세요."}
        if kind == "busy":
            return 409, {"ok": False, "message": "이슈 감시가 이 런을 이어 가는 중입니다. 끝난 뒤 다시 확인하세요."}
        if kind == "issue-auto" and _rec.get("answer_pending"):
            return 409, {"ok": False, "message": "앞서 보낸 답을 넘기는 중입니다. 다음 확인 뒤 다시 보세요."}
        state = {}
        try:
            with open(os.path.join(rdir, "state.json"), encoding="utf-8") as f:
                state = json.load(f)
        except (OSError, ValueError):
            if kind == "runner":
                return 404, {"ok": False, "message": "런 상태 파일을 읽지 못했습니다."}
        if state and state.get("status") != "waiting_decision":
            return 409, {"ok": False, "message": "이 런은 지금 결정을 기다리지 않습니다. 화면을 새로 고쳐 확인하세요."}
        try:
            with open(os.path.join(rdir, "decisions.json"), encoding="utf-8") as f:
                decisions = json.load(f)
            if not isinstance(decisions, list):
                raise ValueError
        except (OSError, ValueError):
            return 409, {"ok": False, "message": "이 런의 결정 목록을 읽지 못했습니다."}
        answers, code, msg = self._answers(req, decisions)
        if code:
            return code, {"ok": False, "message": msg}
        args = [a for v in answers for a in ("--decide", v)]
        if kind == "issue-auto":
            rc, out, err = _run(["answer", "--run", run, *args, "--decided-by", "board"], 60)
            rows = _json_lines(out)
            if rc != 0 or not rows:
                return 409, {"ok": False, "message": _last_line(err, out) or "답을 넘기지 못했습니다."}
            res = rows[-1]
            launched = bool(res.get("launched"))
            return 200, {"ok": True, "launched": launched, "queued": bool(res.get("queued")),
                         "message": "답을 넘겼습니다. 이어 가는 중입니다." if launched else "답을 받았습니다. 다른 무인 실행이 끝나면 이어 갑니다."}
        repo = state.get("repo")
        driver = os.path.join(repo, RUNNER_REL) if isinstance(repo, str) and repo else ""
        if not driver or not os.path.isfile(driver):
            return 409, {"ok": False, "message": "이 런의 저장소에서 러너를 찾지 못했습니다. 터미널에서 resume --decide로 답하세요."}
        try:
            with open(os.path.join(rdir, "board-resume.log"), "ab") as logf:
                subprocess.Popen([hplatform.bash(), driver, "resume", "--run", run, "--repo", repo, *args, "--decided-by", "board"],
                                 cwd=repo, stdin=subprocess.DEVNULL, stdout=logf, stderr=subprocess.STDOUT,
                                 start_new_session=True, close_fds=True)
        except OSError as e:
            return 409, {"ok": False, "message": f"러너를 띄우지 못했습니다: {e.strerror or e}"}
        return 200, {"ok": True, "launched": True, "message": "답을 넘겼습니다. 러너가 이어 가는 중입니다."}

    # ── 다시 실행 ──────────────────────────────────────────────────────────────
    def retry(self, req):
        key = req.get("key")
        if not isinstance(key, str) or len(key) > 300 or not RETRY_KEY_RE.fullmatch(key):
            return 400, {"ok": False, "message": "다시 실행할 모니터링 기록 키가 올바르지 않습니다."}
        rc, out, err = _run(["retry", key], 60, {"HM_RETRY_BY": "board"})
        rows = _json_lines(out)
        res = rows[-1] if rows and isinstance(rows[-1], dict) else {}
        if rc == 0 and res.get("changed") is True:
            return 200, {"ok": True, "message": "다시 큐에 넣었습니다. 다음 확인 때 새로 시작합니다."}
        if rc == 0 and res.get("changed") is False:
            st = res.get("status") if isinstance(res.get("status"), str) else ""
            return 409, {"ok": False, "message": f"지금 상태({st[:40] or '알 수 없음'})에서는 다시 실행하지 않습니다. 화면을 새로 고쳐 확인하세요."}
        return 409, {"ok": False, "message": _last_line(err, out) or "다시 실행하지 못했습니다."}

    # ── 설정 ────────────────────────────────────────────────────────────────
    def configure(self, req):
        unknown = [k for k in req if k not in CONFIG_KEYS]
        if unknown:
            return 400, {"ok": False, "message": f"모르는 설정입니다: {', '.join(sorted(unknown))[:100]}"}
        args, merge = [], None
        if "on" in req:
            if not isinstance(req["on"], bool):
                return 400, {"ok": False, "message": "감시 켜기는 켬·끔만 고를 수 있습니다."}
            args.append("--on" if req["on"] else "--off")
        if "actions" in req:
            acts = req["actions"]
            if not isinstance(acts, dict):
                return 400, {"ok": False, "message": "조치 단계 값이 올바르지 않습니다."}
            for repo, level in acts.items():
                if not isinstance(repo, str) or not REPO_ID_RE.match(repo) or level not in ACTIONS:
                    return 400, {"ok": False, "message": "조치 단계는 분류만·PR까지·병합까지 가운데 하나입니다."}
                args += ["--action", f"{repo}={level}"]
        for key, flag in (("daily_max", "--daily-max"), ("budget", "--budget")):
            if key not in req:
                continue
            v = req[key]
            if isinstance(v, bool) or not isinstance(v, (str, int, float)):
                return 400, {"ok": False, "message": "하루 상한은 0 이상의 정수나 무제한입니다." if key == "daily_max" else "예산은 0보다 큰 USD나 무제한입니다."}
            args += [flag, str(v)]
        if "concurrency" in req:
            v = req["concurrency"]
            if isinstance(v, bool) or not isinstance(v, int) or not 1 <= v <= CONCURRENCY_MAX:
                return 400, {"ok": False, "message": f"동시 실행은 1~{CONCURRENCY_MAX} 정수입니다."}
            args += ["--concurrency", str(v)]
        if "authors" in req:
            v = req["authors"]
            if isinstance(v, list) and all(isinstance(a, str) for a in v):
                v = ",".join(a.strip() for a in v if a.strip())
            if not isinstance(v, str):
                return 400, {"ok": False, "message": "허용 작성자는 쉼표로 구분한 목록입니다."}
            args += ["--authors", v]
        if "merge" in req:
            if not isinstance(req["merge"], bool):
                return 400, {"ok": False, "message": "무인 병합은 켬·끔만 고를 수 있습니다."}
            merge = req["merge"]
        if not args and merge is None:
            return 400, {"ok": False, "message": "바꿀 값이 없습니다."}
        if args:
            rc, out, err = _run(["configure", *args], 30)
            if rc != 0:
                return 400, {"ok": False, "message": "설정을 저장하지 못했습니다. " + (_last_line(err, out) or f"issue-auto.sh가 {rc}로 끝났습니다.")}
        if merge is not None:
            try:
                self.write_config({"HM_ISSUE_AUTO_MERGE": "1" if merge else ""})
            except OSError as e:
                return 400, {"ok": False, "message": f"설정을 저장하지 못했습니다. 설정 파일에 쓸 수 없습니다({e.strerror or e})."}
        return 200, {"ok": True, "message": "내 설정에 저장했습니다. 다음 확인부터 적용됩니다."}
