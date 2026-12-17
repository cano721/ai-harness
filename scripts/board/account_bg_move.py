#!/usr/bin/env python3
"""계정 전환 때 다른 계정에 남은 `--bg` 위임 세션과 그 러너를 현재 계정으로 옮겨 이어 가기(#1055, 표준 라이브러리만).

`claude --bg`로 띄운 위임 세션(그 안에서 workflow-driver.sh 러너가 돎)은 띄울 때의 계정(CLAUDE_CONFIG_DIR)에 묶여, 계정을 바꿔도
옛 계정으로 돌다가 한도에 걸려 끝난다. 실행기(account_switch.py)가 자동·직접 전환을 감지하면 이 모듈을 분리된 프로세스로 띄운다
(`--switch-id <id> --home <현재 계정 폴더> --from <폴더>...`, 끄기 HM_ACCOUNT_SWITCH_MOVE_BG=0).

- 세션 모으기: --from 폴더 가운데 현재 계정 폴더를 뺀 폴더마다 `claude agents --json --all`(같은 realpath는 한 번). kind=="background"만 본다.
- 세션과 런 잇기(HM_FEATURE_RUNS_DIR, 기본 ~/.ai-harness/runs의 */*/state.json): 런을 지금 돌리는 세션은
  ① 앞서 옮기며 account-switch/state.json의 bg_moves에 남긴 그 런의 가장 최근 새 세션 id(id를 못 읽었으면 이름+cwd)
  ② bg_moves가 없으면 launched_by.session_id ③ 둘 다 아니면 세션 cwd와 런 repo의 realpath가 같고 옮길 수 있는 런이 정확히 하나이면서
  그 런의 살아 있는 러너 프로세스 조상에 세션 pid가 있을 때(cwd만 같은 무관한 세션에는 잇지 않는다, #1238).
  launched_by의 원래 세션이나 앞선 이어받기 세션(계정을 여러 번 오가면 끝난 채 남는다)은 옮기지 않는다.
  ①·②로 이어진 런이 옮길 수 없으면 ③으로 넘어가지 않는다 — 잘못된 런을 멈추지 않는다.
- 옮길 대상: 런 status가 running이면 세션 상태와 무관하게, stopped면 세션이 failed일 때만. 앞서 옮기다 실패한 런은 아래 재시도로 고른다.
- 멈추기 전 검사(#1238, blocked): 저장소·러너 스크립트·(running이면) 러너 프로세스가 있고, 폴더 고정 규칙이 현재 계정을 허락하고, 현재 계정
  폴더가 있고 로그인돼 있고, 현재 계정에 같은 런을 잇는 살아 있는 세션이 없어야 한다. 판단할 수 없으면 옮기지 않는다.
- 옮기기: running이면 `<repo>/.ai-harness/workflows/workflow-driver.sh stop --run <id>`(패턴 kill 없음)
  → 옛 폴더로 `claude stop <short>`(failed 세션이면 실패해도 넘어감) → 같은 cwd에서 현재 계정 폴더로 `claude --bg --name <원래 이름> <지시>`.
  지시는 runner-control.md를 따라 resume --run으로 멈춘 노드부터 잇게 한다. 끝난 노드는 다시 돌지 않는다.
- 기록: 이동마다 실행기 잠금을 두 번 짧게 잡는다. 시작 전에 bg_moves에 phase "moving" 기록을 쓰고(잠금을 못 잡으면 시작하지 않음), 끝나면
  그 기록을 완료 기록 {run, session, name, cwd, at} 또는 phase "retry"로 바꾸며 이력(history.jsonl의 bg_move·bg_move_skip)과 런 progress.log
  한 줄을 함께 쓴다. bg_moves는 최근 BG_MOVES_KEEP개. 같은 런·같은 사유의 skip은 state.json의 bg_skips로 한 번만 남긴다.
- 재시도(settle): phase가 남은 런은 먼저 새 세션이 이미 떴는지(이름+cwd) 보고, 떴으면 그 세션을 최근 세션으로 확정한다. 없고 런이 이 모듈의
  사유로 stopped면 다시 옮긴다(원래 세션이 목록에서 사라져도). 그 사이 사람이 잇거나 멈춘 런은 건드리지 않는다.
- 대상이 없으면 아무것도 쓰지 않는다. 자체 잠금 account-switch/bg-move.lock으로 겹쳐 돌지 않는다.
- 테스트 이음매: HM_ACCOUNT_BG_MOVE_DRIVER(러너 경로를 바꾼다).
"""
import argparse
import glob
import json
import os
import re
import subprocess
import sys
import time

DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, DIR)
import platform_compat as hplatform  # noqa: E402
import account_host  # noqa: E402
import account_pin  # noqa: E402
import account_switch as sw  # noqa: E402

AGENTS_TIMEOUT = 15
STOP_TIMEOUT = 300       # 러너 stop은 러너가 끝나기를 기다린다
CLAUDE_TIMEOUT = 60
PS_TIMEOUT = 5
LOCK_WAIT = 600          # 앞선 옮기기가 끝나기를, 그리고 끝난 이동을 기록할 실행기 잠금을 기다리는 상한(초)
STATE_LOCK_WAIT = 60     # 이동을 시작하기 전에 실행기 잠금(state.json·이력 쓰기)을 기다리는 상한(초)
BG_MOVES_KEEP = 50
STOP_REASON = "account switch: move bg session"  # 런의 .stopped.reason — 이 모듈이 멈춘 런인지 가린다
ENDED = ("done", "failed", "incomplete", "abandoned")
_KEEP = object()
NEW_ID = re.compile(r"backgrounded\s*·\s*([0-9a-f]{8})|\b([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\b")


def runs_dir():
    return os.environ.get("HM_FEATURE_RUNS_DIR") or os.path.expanduser("~/.ai-harness/runs")


def _real(p):
    return sw._real(p) if p else None


def _short(a):
    return a.get("id") or (a.get("sessionId") or "")[:8]


def _failed(a):
    return a.get("status") == "failed" or a.get("state") == "failed"


def _live(a):
    """끝난 세션은 pid 없이 목록에 남는다."""
    return not _failed(a) and isinstance(a.get("pid"), int) and a["pid"] > 0


def agents(home):
    """그 계정 폴더의 세션 목록. 폴더가 없으면 [], 읽지 못하면 None."""
    if not home or not os.path.isdir(home):
        return []
    try:
        res = subprocess.run(["claude", "agents", "--json", "--all"], capture_output=True, text=True,
                             timeout=AGENTS_TIMEOUT, env=dict(os.environ, CLAUDE_CONFIG_DIR=home))
        data = json.loads(res.stdout or "") if res.returncode == 0 else None
    except (OSError, subprocess.SubprocessError, ValueError):
        return None
    return [a for a in data if isinstance(a, dict) and a.get("sessionId")] if isinstance(data, list) else None


def collect(current_home, homes):
    """현재 계정 폴더를 뺀 폴더마다 bg 세션을 모은다. 항목에 config_dir를 단다."""
    seen, keys, out = {_real(current_home)}, set(), []
    for home in homes:
        key = _real(home)
        if not home or key in seen:
            continue
        seen.add(key)
        for a in agents(home) or []:
            if a.get("kind") == "background" and a["sessionId"] not in keys:
                keys.add(a["sessionId"])
                out.append(dict(a, config_dir=home))
    return out


def load_runs():
    runs = []
    for path in sorted(glob.glob(os.path.join(runs_dir(), "*", "*", "state.json"))):
        st = sw._read_json(path)
        if isinstance(st, dict) and st.get("repo"):
            runs.append({"id": st.get("run_id") or os.path.basename(os.path.dirname(path)), "dir": os.path.dirname(path), "state": st})
    return runs


def _ps(field, pid):
    """프로세스의 ps 값 하나. 없거나 읽지 못하면 ""."""
    res = _run(["ps", "-o", f"{field}=", "-p", str(pid)], None, env=dict(os.environ, LC_ALL="C", TZ="UTC"), timeout=PS_TIMEOUT)
    return res.stdout.strip() if res else ""


def runner_alive(state):
    """드라이버의 runner_alive와 같은 기준: 기록된 pid의 시작 시각이 기록과 같다(다르면 PID 재사용)."""
    proc = state.get("process") or {}
    pid, started = str(proc.get("pid") or ""), str(proc.get("lstart") or "").strip()
    return pid.isdigit() and bool(started) and _ps("lstart", pid) == started


def runner_ancestors(state):
    """살아 있는 러너 프로세스의 조상 pid 집합. 러너가 없으면 빈 집합."""
    out = set()
    if not runner_alive(state):
        return out
    pid = str(state["process"]["pid"])
    while True:
        pid = _ps("ppid", pid)
        if not pid.isdigit() or int(pid) <= 1 or int(pid) in out:
            return out
        out.add(int(pid))


def _mark(state):
    """런이 그 뒤로 건드려지지 않았는지 견줄 값."""
    detail = state.get("process" if state.get("status") == "running" else "stopped") or {}
    return "|".join(str(v or "") for v in (state.get("status"), detail.get("pid"), detail.get("lstart"), detail.get("at"), detail.get("reason")))


def _stopped_by_us(state):
    return state.get("status") == "stopped" and (state.get("stopped") or {}).get("reason") == STOP_REASON


def movable(run, session):
    status = run["state"].get("status")
    return status == "running" or (status == "stopped" and _failed(session))


def _id_is(sid, a):
    return isinstance(sid, str) and bool(sid) and (sid == a["sessionId"] or a["sessionId"].startswith(sid) or sid == _short(a))


def _name_cwd_is(rec, a):
    return bool(rec.get("name")) and rec.get("name") == a.get("name") and _real(rec.get("cwd")) == _real(a.get("cwd"))


def link(a, runs, bg_moves):
    """세션에 이어진 런과 그 런을 옮길지. (run, True) | (run, False) | (None, False).

    런마다 지금 런을 돌리는 세션은 bg_moves의 가장 최근 기록(없으면 launched_by)이다. 계정을 여러 번 오가면 launched_by의
    원래 세션이나 앞선 이어받기 세션이 끝난 채 목록에 남으므로, 그런 옛 세션은 그 런에 잇되 옮기지 않는다(cwd로도 넘어가지 않음).
    phase가 남은 기록(옮기는 중·재시도)은 완료된 이동이 아니라 세지 않는다.
    """
    sid = a["sessionId"]
    moves = {}
    for m in bg_moves:
        if m.get("run") and not m.get("phase"):
            moves.setdefault(m["run"], []).append(m)
    for r in runs:
        launched = (r["state"].get("launched_by") or {}).get("session_id")
        recs = moves.get(r["id"]) or []
        if not recs:
            if launched == sid:
                return r, movable(r, a)
            continue
        former = launched == sid or any(_id_is(m.get("session"), a) for m in recs[:-1])
        last = recs[-1]
        if _id_is(last.get("session"), a) or (not last.get("session") and not former and _name_cwd_is(last, a)):
            return r, movable(r, a)
        if former:
            return r, False
    cwd = _real(a.get("cwd"))
    cands = [r for r in runs if cwd and _real(r["state"]["repo"]) == cwd and movable(r, a)
             and not any(m.get("session") for m in moves.get(r["id"]) or [])]
    if len(cands) == 1 and _live(a) and a["pid"] in runner_ancestors(cands[0]["state"]):
        return cands[0], True
    return None, False


def driver_path(repo):
    return os.environ.get("HM_ACCOUNT_BG_MOVE_DRIVER") or os.path.join(repo, ".ai-harness", "workflows", "workflow-driver.sh")


def prompt(name, run_id, node):
    return (f"계정 전환으로 다른 계정에 남아 있던 위임 세션 '{name}'을 이 계정으로 옮겼다. 원래 세션 이름과 보고 대상을 그대로 유지한다. "
            f"`.ai-harness/workflows/runner-control.md`를 Read하고 그 절차대로 "
            f"`bash .ai-harness/workflows/workflow-driver.sh resume --run {run_id}`로 멈춘 노드({node})부터 이어 간다. "
            "끝난 노드는 다시 돌리지 않고 새 런을 띄우지 않는다.")


def _run(args, cwd, env=None, timeout=CLAUDE_TIMEOUT):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=timeout, cwd=cwd, env=env)
    except (OSError, subprocess.SubprocessError):
        return None


def move_one(a, run, work, current_home):
    """(new_session, None) 또는 (None, 실패 사유). work는 새 세션의 작업 폴더."""
    repo = run["state"]["repo"]
    if run["state"].get("status") == "running":
        res = _run([hplatform.bash(), driver_path(repo), "stop", "--run", run["id"], "--reason", STOP_REASON], repo, timeout=STOP_TIMEOUT)
        if res is None or res.returncode != 0:
            return None, "러너를 멈추지 못함"
    if not a.get("gone"):
        res = _run(["claude", "stop", _short(a)], work, env=dict(os.environ, CLAUDE_CONFIG_DIR=a["config_dir"]))
        if (res is None or res.returncode != 0) and not _failed(a) and (_live(a) or not a.get("retry")):
            return None, "옛 계정 세션을 끄지 못함"
    name = a.get("name") or ""
    args = ["claude", "--bg"] + (["--name", name[:160]] if name else []) + [prompt(name, run["id"], run["state"].get("node"))]
    res = _run(args, work, env=dict(os.environ, CLAUDE_CONFIG_DIR=current_home))
    if res is None or res.returncode != 0:
        return None, "새 계정 세션을 띄우지 못함"
    m = NEW_ID.search((res.stdout or "") + (res.stderr or ""))
    return (m.group(1) or m.group(2)) if m else None, None


def _progress(run, line):
    """러너의 활동이 아니므로 수정 시각은 되돌린다 — ps·패널이 그 시각을 마지막 활동으로 읽어 꺼진 런이 최근 런으로 보인다(#1242)."""
    path = os.path.join(run["dir"], "progress.log")
    try:
        before = os.stat(path) if os.path.exists(path) else None
        with open(path, "a", encoding="utf-8") as f:
            f.write(f"[{sw.utc()}] {line}\n")
        if before:
            os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns))
    except OSError:
        pass


def _moves(d):
    moves = sw.load_state(d).get("bg_moves")
    return [m for m in moves if isinstance(m, dict)] if isinstance(moves, list) else []


def _run_state(run_id):
    """런 폴더의 상태. 폴더가 없으면 None, 상태를 읽지 못하면 {}."""
    dirs = glob.glob(os.path.join(glob.escape(runs_dir()), "*", glob.escape(str(run_id))))
    if not dirs:
        return None
    st = sw._read_json(os.path.join(dirs[0], "state.json"))
    return st if isinstance(st, dict) else {}


def _trim(moves):
    """끝나거나 없어진 런의 phase 기록을 지우고 최근 BG_MOVES_KEEP개만 둔다. 다시 옮길 기록보다 완료 기록을 먼저 버린다."""
    def stale(m):
        st = _run_state(m.get("run"))
        return st is None or st.get("status") in ENDED

    moves = [m for m in moves if not m.get("phase") or not stale(m)]
    over = max(0, len(moves) - BG_MOVES_KEEP)
    drop = {id(m) for m in sorted(moves, key=lambda m: bool(m.get("phase")))[:over]}
    return [m for m in moves if id(m) not in drop]


def _commit(d, wait, run, rec=_KEEP, entry=None):
    """실행기 잠금 안에서 그 런의 phase 기록을 rec로 바꾸고(None이면 지움) 이력 entry를 쓴다. 잠금을 못 잡으면 아무것도 쓰지 않고 False."""
    lock = sw._lock(d, wait=wait)
    if not lock:
        return False
    try:
        st, moves = sw.load_state(d), _moves(d)
        skips = st.get("bg_skips") if isinstance(st.get("bg_skips"), dict) else {}
        if entry and entry["kind"] == "bg_move":
            skips.pop(run["id"], None)
        elif entry:
            known = skips.setdefault(run["id"], [])
            if entry["reason"] in known:
                entry = None
            else:
                known.append(entry["reason"])
        if rec is _KEEP and not entry:
            return True
        if rec is not _KEEP:
            moves = [m for m in moves if not (m.get("phase") and m.get("run") == run["id"])] + ([rec] if rec else [])
        st["bg_moves"] = _trim(moves)
        st["bg_skips"] = {r: v for r, v in skips.items() if _run_state(r) is not None}
        sw.save_state(st, d)
        if entry:
            sw.record(entry, d)
            what = f"not moved ({entry['reason']})" if entry["kind"] == "bg_move_skip" else "moved"
            tail = "" if entry["kind"] == "bg_move_skip" else f" new_session={entry['new_session']}"
            _progress(run, f"account switch: bg session '{entry['name']}' {what} run={run['id']} node={entry['node']}{tail}")
        return True
    finally:
        lock.close()


def _done(run, session, name, cwd):
    return {"run": run["id"], "session": session, "name": name, "cwd": cwd, "at": sw.utc()}


def _others(run, moves):
    """다른 런을 이어받은 세션 id들 — 이름·cwd가 같아도 이 런의 세션이 아니다."""
    return [m.get("session") for m in moves if m.get("run") != run["id"] and not m.get("phase")]


def accounts_of_host():
    """호스트의 (계정 목록, 활성 계정 id). 읽지 못하면 (None, None)."""
    listing = account_pin._listing(account_host.detect())
    return (listing["accounts"], listing["active"]) if listing else (None, None)


def pin_reason(paths, current_home, accounts, active, d):
    """경로 중 하나가 고정 규칙에 걸리고 현재 계정이 그 규칙(묶음) 밖이면 사유, 아니면 None."""
    cfg = account_pin.load(d)
    if not cfg["enabled"]:
        return None
    for path in paths:
        if accounts is None:  # group_homes는 이때 "규칙 없음"과 같은 None을 준다
            if account_pin.match(cfg["rules"], account_pin.candidates(path)):
                return "폴더에 고정된 계정인지 확인하지 못함"
            continue
        allowed = account_pin.group_homes([path], accounts, active, d)
        if allowed is not None and _real(current_home) not in [_real(a.get("home")) for a in allowed]:
            return "폴더에 고정된 계정"
    return None


def continued(a, run, work, current, moves):
    """현재 계정의 살아 있는 세션이 이미 이 런을 잇고 있는가."""
    recs = [m for m in moves if m.get("run") == run["id"] and not m.get("phase")]
    ids = [recs[-1].get("session") if recs else None, (run["state"].get("launched_by") or {}).get("session_id")]
    others, parents = _others(run, moves), runner_ancestors(run["state"])
    for c in current:
        if not _live(c) or (a.get("retry") and c["sessionId"] == a["sessionId"]):
            continue
        if any(_id_is(i, c) for i in ids) or c["pid"] in parents:
            return True
        if _name_cwd_is({"name": a.get("name"), "cwd": work}, c) and not any(_id_is(i, c) for i in others):
            return True
    return False


def blocked(a, run, work, current_home, accounts, d):
    """러너를 멈추기 전에 거르는 사유, 옮겨도 되면 None. accounts는 (목록, 활성 id)를 주는 함수."""
    state = run["state"]
    if not os.path.isdir(state["repo"]):
        return "저장소 폴더가 없음"
    if not os.path.isfile(driver_path(state["repo"])):
        return "러너 스크립트가 없음"
    if state.get("status") == "running" and not runner_alive(state):
        return "살아 있는 러너 프로세스가 없음"
    listed, active = accounts()
    why = pin_reason([p for p in (a.get("cwd"), state["repo"]) if p], current_home, listed, active, d)
    if why:
        return why
    if not os.path.isdir(current_home):
        return "옮겨 갈 계정 폴더가 없음"
    if any(c.get("needs_sign_in") and _real(c.get("home")) == _real(current_home) for c in listed or []):
        return "옮겨 갈 계정이 다시 로그인해야 함"
    current = agents(current_home)
    if current is None:
        return "현재 계정의 세션 목록을 읽지 못함"
    if continued(a, run, work, current, _moves(d)):
        return "현재 계정에서 이미 이어 가는 런"
    return None


def settle(runs, sessions, switch_id, current_home, d):
    """phase가 남은 런을 정리한다. (다시 옮길 [(세션, 런)], 세션으로 고르지 않을 런 id 집합)."""
    retry, hold = [], set()
    by_id = {r["id"]: r for r in runs}
    for rec in [m for m in _moves(d) if m.get("phase")]:
        run = by_id.get(rec.get("run"))
        if not run or run["state"].get("status") in ENDED:
            continue
        hold.add(run["id"])
        current, target = agents(current_home), agents(rec.get("to_home"))
        if current is None or target is None:
            continue  # 새 세션이 이미 떴는지 알 수 없다
        moves = _moves(d)
        old = [rec.get("from"), (run["state"].get("launched_by") or {}).get("session_id")]
        old += [m.get("session") for m in moves if m.get("run") == run["id"] and not m.get("phase")] + _others(run, moves)
        new = next((c for c in current + target + sessions if c.get("kind") == "background" and _live(c) and _name_cwd_is(rec, c)
                    and not any(_id_is(i, c) for i in old)), None)
        if new:
            entry = {"switch_id": switch_id, "name": rec.get("name"), "run": run["id"], "node": run["state"].get("node"),
                     "kind": "bg_move", "new_session": new["sessionId"]} if rec["phase"] == "moving" else None
            if _commit(d, STATE_LOCK_WAIT, run, _done(run, new["sessionId"], rec.get("name"), rec.get("cwd")), entry):
                hold.discard(run["id"])
        elif _stopped_by_us(run["state"]):
            listed = agents(rec.get("from_home"))
            if listed is None:
                continue  # 원래 세션이 아직 살아 있는지 알 수 없다
            a = next((c for c in listed if c["sessionId"] == rec.get("from")), None)
            a = a or {"sessionId": rec.get("from") or "", "name": rec.get("name"), "cwd": rec.get("cwd"), "gone": True}
            retry.append((dict(a, config_dir=rec.get("from_home"), retry=True), run))
        elif rec.get("mark") == _mark(run["state"]):
            hold.discard(run["id"])  # 멈추기 전에 끊겼다 — 여느 세션처럼 다시 고른다
    return retry, hold


def move(switch_id, current_home, homes, d=None):
    """옮긴 수를 돌려준다. 대상이 없으면 아무것도 쓰지 않는다."""
    d = d or sw.data_dir()
    sessions = collect(current_home, homes)
    if not sessions and not any(m.get("phase") for m in _moves(d)):
        return 0
    runs = load_runs()
    plan, taken = settle(runs, sessions, switch_id, current_home, d)
    taken |= {run["id"] for _, run in plan}
    bg_moves = _moves(d)
    for a in sessions:
        run, ok = link(a, runs, bg_moves)
        if ok and run["id"] not in taken:
            taken.add(run["id"])
            plan.append((a, run))
    listing = []

    def accounts():
        if not listing:
            listing.append(accounts_of_host())
        return listing[0]

    return sum(_move_planned(a, run, switch_id, current_home, accounts, d) for a, run in plan)


def _read_run(run):
    """상태를 다시 읽은 런. 앞선 이동이 길어지는 사이 바뀌었을 수 있다. 읽지 못하면 None."""
    st = sw._read_json(os.path.join(run["dir"], "state.json"))
    return dict(run, state=st) if isinstance(st, dict) and st.get("repo") else None


def _move_planned(a, run, switch_id, current_home, accounts, d):
    """계획한 이동 하나를 검사·기록·실행한다. 옮겼으면 True."""
    run = _read_run(run)
    if not run or not (_stopped_by_us(run["state"]) if a.get("retry") else movable(run, a)):
        return False
    entry = {"switch_id": switch_id, "name": a.get("name"), "run": run["id"], "node": run["state"].get("node")}
    work = a["cwd"] if a.get("cwd") and os.path.isdir(a["cwd"]) else run["state"]["repo"]
    why = blocked(a, run, work, current_home, accounts, d)
    if why:
        _commit(d, STATE_LOCK_WAIT, run, entry=dict(entry, kind="bg_move_skip", reason=why))
        return False
    rec = dict(_done(run, None, (a.get("name") or "")[:160], work), phase="moving", mark=_mark(run["state"]), to_home=current_home,
               from_home=a["config_dir"], **{"from": a["sessionId"]})
    if not _commit(d, STATE_LOCK_WAIT, run, rec):
        return False
    new, why = move_one(a, run, work, current_home)
    if why:
        after = _read_run(run)
        again = dict(rec, phase="retry", at=sw.utc()) if after and _stopped_by_us(after["state"]) else None
        _commit(d, LOCK_WAIT, run, again, dict(entry, kind="bg_move_skip", reason=why))
        return False
    _commit(d, LOCK_WAIT, run, _done(run, new, rec["name"], work), dict(entry, kind="bg_move", new_session=new))
    return True


def _own_lock(d):
    os.makedirs(sw.state_dir(d), exist_ok=True)
    lock = open(os.path.join(sw.state_dir(d), "bg-move.lock"), "w")
    deadline = time.time() + LOCK_WAIT
    while True:
        try:
            hplatform.lock(lock, blocking=False)
            return lock
        except OSError:
            if time.time() >= deadline:
                lock.close()
                return None
            time.sleep(1)


def main(argv):
    p = argparse.ArgumentParser(prog="account_bg_move.py")
    p.add_argument("--switch-id", required=True)
    p.add_argument("--home", required=True)
    p.add_argument("--from", dest="homes", action="append", default=[])
    args = p.parse_args(argv)
    d = sw.data_dir()
    lock = _own_lock(d)
    if not lock:
        return 0
    try:
        move(args.switch_id, args.home, args.homes, d)
    finally:
        lock.close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
