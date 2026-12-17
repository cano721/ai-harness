#!/usr/bin/env python3
"""계정 전환 때 다른 계정에 남은 `--bg` 위임 세션과 그 러너를 현재 계정으로 옮겨 이어 가기(#1055, 표준 라이브러리만).

`claude --bg`로 띄운 위임 세션(그 안에서 workflow-driver.sh 러너가 돎)은 띄울 때의 계정(CLAUDE_CONFIG_DIR)에 묶여, 계정을 바꿔도
옛 계정으로 돌다가 한도에 걸려 끝난다. 실행기(account_switch.py)가 자동·직접 전환을 감지하면 이 모듈을 분리된 프로세스로 띄운다
(`--switch-id <id> --home <현재 계정 폴더> --from <폴더>...`, 끄기 HM_ACCOUNT_SWITCH_MOVE_BG=0).

- 세션 모으기: --from 폴더 가운데 현재 계정 폴더를 뺀 폴더마다 `claude agents --json --all`(같은 realpath는 한 번). kind=="background"만 본다.
- 세션과 런 잇기(HM_FEATURE_RUNS_DIR, 기본 ~/.ai-harness/runs의 */*/state.json): 런을 지금 돌리는 세션은
  ① 앞서 옮기며 account-switch/state.json의 bg_moves에 남긴 그 런의 가장 최근 새 세션 id(id를 못 읽었으면 이름+cwd)
  ② bg_moves가 없으면 launched_by.session_id ③ 둘 다 아니면 세션 cwd와 런 repo의 realpath가 같고 옮길 수 있는 런이 정확히 하나일 때.
  launched_by의 원래 세션이나 앞선 이어받기 세션(계정을 여러 번 오가면 끝난 채 남는다)은 옮기지 않는다.
  ①·②로 이어진 런이 옮길 수 없으면 ③으로 넘어가지 않는다 — 잘못된 런을 멈추지 않는다.
- 옮길 대상: 런 status가 running(러너가 살았든 stale이든)이면 세션 상태와 무관하게, stopped면 세션이 failed일 때만.
- 옮기기: running이면 `<repo>/.ai-harness/workflows/workflow-driver.sh stop --run <id>`(패턴 kill 없음, stale 런은 stopped와 기준점만 남는다)
  → 옛 폴더로 `claude stop <short>`(failed 세션이면 실패해도 넘어감) → 같은 cwd에서 현재 계정 폴더로 `claude --bg --name <원래 이름> <지시>`.
  지시는 runner-control.md를 따라 resume --run으로 멈춘 노드부터 잇게 한다. 끝난 노드는 다시 돌지 않는다.
- 기록: account-switch/history.jsonl에 bg_move(name·run·node·new_session) 또는 bg_move_skip(+reason), 런 progress.log에 한 줄,
  state.json bg_moves에 {run, session, name, cwd, at}(최근 BG_MOVES_KEEP개). state.json·이력은 실행기 잠금 안에서 쓴다.
  대상이 없으면 아무것도 부르거나 쓰지 않는다. 자체 잠금 account-switch/bg-move.lock으로 겹쳐 돌지 않는다.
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
import account_switch as sw  # noqa: E402

AGENTS_TIMEOUT = 15
STOP_TIMEOUT = 300       # 러너 stop은 러너가 끝나기를 기다린다
CLAUDE_TIMEOUT = 60
LOCK_WAIT = 600          # 앞선 옮기기가 끝나기를 기다리는 상한(초)
STATE_LOCK_WAIT = 60     # 실행기 잠금(state.json·이력 쓰기)을 기다리는 상한(초)
BG_MOVES_KEEP = 50
NEW_ID = re.compile(r"backgrounded\s*·\s*([0-9a-f]{8})|\b([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\b")


def runs_dir():
    return os.environ.get("HM_FEATURE_RUNS_DIR") or os.path.expanduser("~/.ai-harness/runs")


def _real(p):
    return sw._real(p) if p else None


def _short(a):
    return a.get("id") or (a.get("sessionId") or "")[:8]


def _failed(a):
    return a.get("status") == "failed" or a.get("state") == "failed"


def collect(current_home, homes):
    """현재 계정 폴더를 뺀 폴더마다 bg 세션을 모은다. 항목에 config_dir를 단다."""
    cur = _real(current_home)
    seen, keys, out = {cur}, set(), []
    for home in homes:
        if not home or not os.path.isdir(home):
            continue
        key = _real(home)
        if key in seen:
            continue
        seen.add(key)
        env = dict(os.environ, CLAUDE_CONFIG_DIR=home)
        try:
            res = subprocess.run(["claude", "agents", "--json", "--all"], capture_output=True, text=True,
                                 timeout=AGENTS_TIMEOUT, env=env)
            data = json.loads(res.stdout or "") if res.returncode == 0 else None
        except (OSError, subprocess.SubprocessError, ValueError):
            continue
        for a in data if isinstance(data, list) else []:
            if not isinstance(a, dict) or a.get("kind") != "background" or not a.get("sessionId"):
                continue
            if a["sessionId"] in keys:
                continue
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
    """
    sid = a["sessionId"]
    moves = {}
    for m in bg_moves:
        if isinstance(m, dict) and m.get("run"):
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
    return (cands[0], True) if len(cands) == 1 else (None, False)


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


def move_one(a, run, current_home):
    """(new_session, None) 또는 (None, 실패 사유)."""
    repo = run["state"]["repo"]
    cwd = a.get("cwd") if a.get("cwd") and os.path.isdir(a["cwd"]) else repo
    if run["state"].get("status") == "running":
        res = _run([hplatform.bash(), driver_path(repo), "stop", "--run", run["id"], "--reason", "account switch: move bg session"],
                   repo, timeout=STOP_TIMEOUT)
        if res is None or res.returncode != 0:
            return None, "러너를 멈추지 못함"
    res = _run(["claude", "stop", _short(a)], cwd, env=dict(os.environ, CLAUDE_CONFIG_DIR=a["config_dir"]))
    if (res is None or res.returncode != 0) and not _failed(a):
        return None, "옛 계정 세션을 끄지 못함"
    name = a.get("name") or ""
    args = ["claude", "--bg"] + (["--name", name[:160]] if name else []) + [prompt(name, run["id"], run["state"].get("node"))]
    res = _run(args, cwd, env=dict(os.environ, CLAUDE_CONFIG_DIR=current_home))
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


def move(switch_id, current_home, homes, d=None):
    """옮긴 수를 돌려준다. 대상이 없으면 아무것도 쓰지 않는다."""
    d = d or sw.data_dir()
    sessions = collect(current_home, homes)
    if not sessions:
        return 0
    runs = load_runs()
    bg_moves = sw.load_state(d).get("bg_moves") or []
    plan, taken = [], set()
    for a in sessions:
        run, ok = link(a, runs, bg_moves if isinstance(bg_moves, list) else [])
        if ok and run["id"] not in taken:
            taken.add(run["id"])
            plan.append((a, run))
    results = []
    for a, run in plan:
        node = run["state"].get("node")
        new, why = move_one(a, run, current_home)
        entry = {"switch_id": switch_id, "name": a.get("name"), "run": run["id"], "node": node}
        if why:
            results.append(dict(entry, kind="bg_move_skip", reason=why))
            _progress(run, f"account switch: bg session '{a.get('name')}' not moved ({why}) run={run['id']} node={node}")
        else:
            results.append(dict(entry, kind="bg_move", new_session=new))
            _progress(run, f"account switch: bg session '{a.get('name')}' moved run={run['id']} node={node} new_session={new}")
    if results:
        _record(results, plan, d)
    return sum(1 for r in results if r["kind"] == "bg_move")


def _record(results, plan, d):
    lock = sw._lock(d, wait=STATE_LOCK_WAIT)
    try:
        if lock:
            st = sw.load_state(d)
            moves = [m for m in st.get("bg_moves") or [] if isinstance(m, dict)]
            for r, (a, _run_) in zip(results, plan):
                if r["kind"] == "bg_move":
                    moves.append({"run": r["run"], "session": r.get("new_session"), "name": a.get("name"),
                                  "cwd": a.get("cwd"), "at": sw.utc()})
            st["bg_moves"] = moves[-BG_MOVES_KEEP:]
            sw.save_state(st, d)
        for r in results:
            sw.record(r, d)
    finally:
        if lock:
            lock.close()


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
