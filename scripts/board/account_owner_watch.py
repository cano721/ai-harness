#!/usr/bin/env python3
"""전환 뒤 쉬던 세션의 '다른 계정 세션' 확인 창 감시(#934, 표준 라이브러리만).

자동 전환 뒤 쉬던 세션에 사람이 글을 보내면 Claude Code가 `This session belongs to another account` 창을 띄운다(기본 선택 Exit).
실행기(account_switch.py)가 자동 전환한 직후, 또는 사람이 직접 바꾼 전환을 다음 실행에서 감지한 뒤(#947) 이 모듈을 분리된 프로세스로 띄우고(`--switch-id <id>`), 감시는 다음을 반복한다.

- 주기(기본 5초, HM_ACCOUNT_OWNER_WATCH_INTERVAL)마다 controller.dialog_refs() 한 번 — Orca CLI `terminal list --json` 1회.
  후보가 있을 때만 세션 목록(work.sh, Orca CLI 아님)으로 대응시키고, 같은 조직이면 accept_account_copy로 그 터미널만 다시 읽어
  커서가 `and continue` 줄에 온 것을 확인한 뒤에만 Enter를 보낸다. 재개 문구는 다시 보내지 않는다.
- 건드리지 않는 세션: 세션 목록에 없는 터미널, 재개가 아직 맡고 있는 대상(전환 뒤 RESUME_WINDOW 안이고 st.resume.targets에 있고
  sent에 없고 skipped 사유가 '세션을 찾지 못함'이 아님 — #919 경로 몫, #1046), 관리 대상이 아닌 계정 폴더와
  폴더에 고정된 계정 세션(이력 owner_copy_skip), 조직이 다르거나 모르는 세션(owner_copy_skip, 세션당 한 번).
- 끝나는 때(#1046): 자동 전환이나 재개가 꺼짐, state.json의 switch_id가 바뀜(다음 전환의 새 감시가 잠금을 이어받음),
  '다른 계정 세션' 확인 창 끄기 키가 모든 대상 settings.json에 켜짐(account_dialog — 창이 더 뜨지 않음). 시간으로는 끝나지 않는다.
  잠금 account-switch/owner-watch.lock으로 한 번에 하나만 돈다. 앞 전환의 감시가 잠금을 쥐고 있으면(owner-watch.json의
  switch_id가 다름) 그 tick이 길어도 자기 switch_id가 유효한 동안 기다려 이어받고(#1239), 같은 전환의 감시가 돌거나 기록이 없으면
  interval+5초 뒤 아무것도 하지 않고 끝난다.
- 처리 기록은 account-switch/owner-watch.json(600)에만 쓴다. 복사 확인 창 처리에 실패하면 첫 실패와 마지막 시도(MAX_TRIES)에
  화면 끝부분(ANSI를 지운 마지막 20줄, 최대 2000자)을 failures[터미널] = {first:{at, tail}, last:{at, tail}}로 남긴다 — 대화 내용이
  섞일 수 있어 보드가 보이는 history.jsonl에는 싣지 않는다(#1046). state.json은 읽기만 하고 실행기 잠금을 잡지 않는다.
- 테스트 이음매: HM_ACCOUNT_OWNER_WATCH_MAX_TICKS(주기 수 상한), HM_ACCOUNT_OWNER_WATCH_SETTLE(수락 뒤 이어졌는지 보는 초, 기본 10).
"""
import os
import re
import sys
import time

DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, DIR)
import platform_compat as hplatform  # noqa: E402
import account_host  # noqa: E402
import account_dialog  # noqa: E402
import account_switch as sw  # noqa: E402
import session_state  # noqa: E402

MAX_TRIES = 4  # 첫 시도와 다시 시도 3번
TAIL_LINES = 20
TAIL_CHARS = 2000
NOT_FOUND = "세션을 찾지 못함"
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[@-Z\\-_]")


def _env_num(name, default):
    try:
        v = float(os.environ.get(name, ""))
    except ValueError:
        return default
    return v if v >= 0 else default


def _superseding(d, switch_id):
    """잠금을 쥔 감시가 다른 전환의 것이면 True — 그 감시는 tick을 마치면 끝나므로 이어받을 때까지 기다린다."""
    rec = sw._read_json(_record_path(d))
    return isinstance(rec, dict) and isinstance(rec.get("switch_id"), str) and rec["switch_id"] != switch_id


def _lock(d, wait, switch_id):
    """감시 잠금. 기다리는 동안 자기 switch_id가 무효가 되거나, wait초가 지났는데 앞 전환의 감시가 쥔 것이 아니면 None."""
    os.makedirs(sw.state_dir(d), exist_ok=True)
    lock = open(os.path.join(sw.state_dir(d), "owner-watch.lock"), "w")
    deadline = time.time() + wait
    while True:
        try:
            hplatform.lock(lock, blocking=False)
            return lock
        except OSError:
            late = time.time() >= deadline
            if not _alive(sw.load_settings(d), sw.load_state(d), switch_id) or (late and not _superseding(d, switch_id)):
                lock.close()
                return None
            time.sleep(1 if late else 0.2)


def _record_path(d):
    return os.path.join(sw.state_dir(d), "owner-watch.json")


def _load_record(d, switch_id):
    rec = sw._read_json(_record_path(d))
    if not isinstance(rec, dict) or rec.get("switch_id") != switch_id:
        rec = {"switch_id": switch_id, "started_at": time.time(), "handled": {}, "attempts": {}}
    rec["pid"] = os.getpid()
    if not isinstance(rec.get("handled"), dict):
        rec["handled"] = {}
    if not isinstance(rec.get("attempts"), dict):
        rec["attempts"] = {}
    if not isinstance(rec.get("failures"), dict):
        rec["failures"] = {}
    return rec


def _alive(cfg, st, switch_id):
    """감시를 이어 가도 되면 True — 시간과 무관하다(#1046)."""
    if not cfg or cfg.get("enabled") is not True or cfg.get("resume") is not True:
        return False
    return st.get("switch_id") == switch_id


def resume_owns(rs, st, ref, now):
    """재개(실행기)가 아직 맡고 있는 대상이면 True — 전환 뒤 RESUME_WINDOW 안이고 targets에 있고 보내지 않았고
    '세션을 찾지 못함'으로 넘기지 않은 대상. 그 밖은 감시가 처리한다(#1046)."""
    if ref not in (rs.get("targets") or []) or ref in (rs.get("sent") or []):
        return False
    if (rs.get("skipped") or {}).get(ref) == NOT_FOUND:
        return False
    at = sw._ts(st.get("last_switch_at"))
    return at is not None and now - at <= sw.RESUME_WINDOW


def screen_tail(lines):
    """화면 줄 목록 → ANSI를 지운 마지막 TAIL_LINES줄, 끝에서 TAIL_CHARS자 이하. 읽지 못했으면 None."""
    if not isinstance(lines, list):
        return None
    rows = [r for ln in lines if isinstance(ln, str) for r in ANSI.sub("", ln).replace("\x1b", "").split("\n")]
    return "\n".join(r.rstrip() for r in rows[-TAIL_LINES:])[-TAIL_CHARS:]


class Watch:
    def __init__(self, d, switch_id, host, settle):
        self.d, self.switch_id, self.host, self.settle = d, switch_id, host, settle
        self.controller = host.controller
        self.rec = _load_record(d, switch_id)
        self._homes = None
        sw._write_json(_record_path(d), self.rec)

    def _scope(self, cfg):
        """(관리 대상 폴더, 다른 계정 폴더, 고정 규칙, 관리 대상 폴더 목록) — 처음 필요할 때 한 번만 계정 목록을 읽는다."""
        if self._homes is None:
            listing = self.host.provider.list() if self.host.provider else None
            accounts = listing["accounts"] if listing else []
            managed = [a["home"] for a in sw._managed(cfg, accounts) if a.get("home")]
            managed_set = {sw._real(h) for h in managed}
            other = {sw._real(a["home"]) for a in accounts if a.get("home")} - managed_set
            self._homes = (managed_set, other, sw._pins(accounts, self.d), managed)
        return self._homes

    def _finish(self, ref, why, entry):
        self.rec["handled"][ref] = why
        sw.record({"switch_id": self.switch_id, "terminal": ref, **entry}, self.d)

    def _continued(self, item, homes):
        """수락 뒤 settle초 안에 그 세션이 턴을 돌리면 True — `claude agents` busy의 pid·sessionId 또는 보드 세션 상태."""
        ref = item["host_ref"]
        default_home = getattr(self.host.provider, "default_home", lambda: None)()
        deadline = time.time() + self.settle
        while True:
            for a in sw.busy_agents(homes, default_home) or []:
                if (item.get("pid") and a.get("pid") == item.get("pid")) or \
                        (item.get("sid") and a.get("sessionId") == item.get("sid")):
                    return True
            for i in sw.collect_sessions(self.controller):
                if i.get("host_ref") == ref and i.get("live") and session_state.close_level(i) == "busy":
                    return True
            if time.time() >= deadline:
                return False
            time.sleep(1)

    def _note_failure(self, ref, slot):
        tail = screen_tail(self.controller.screen_tail(ref))
        self.rec["failures"].setdefault(ref, {})[slot] = {"at": sw.utc(), "tail": tail}

    def tick(self, cfg, st):
        refs = self.controller.dialog_refs()
        if not refs:
            return
        refs = [r for r in refs if r not in self.rec["handled"]]
        if not refs:
            return
        items = {i["host_ref"]: i for i in sw.collect_sessions(self.controller) if sw._resumable(i, self.controller)}
        rs = st.get("resume") if isinstance(st.get("resume"), dict) else {}
        mine = rs.get("switch_id") == self.switch_id
        now = time.time()
        for ref in refs:
            item = items.get(ref)
            if not item or (mine and resume_owns(rs, st, ref, now)):
                continue
            managed, other, pins, homes = self._scope(cfg)
            why = sw._pinned_reason(item, managed, other) or sw.pinned_reason(item, pins)
            if why:
                self._finish(ref, why, {"kind": "owner_copy_skip", "reason": why})
            elif not sw._same_org(rs):
                self._finish(ref, sw.WHY_OTHER_ORG, {"kind": "owner_copy_skip", "reason": sw.WHY_OTHER_ORG})
            elif self.controller.account_dialog(ref) is False:
                continue  # 목록의 preview가 낡았다 — 창이 이미 닫혔으므로 기록하지 않는다
            elif self.controller.accept_account_copy(ref):
                self._finish(ref, "ok", {"kind": "owner_copy", "continued": self._continued(item, homes)})
            else:
                n = int(self.rec["attempts"].get(ref) or 0) + 1
                self.rec["attempts"][ref] = n
                if n == 1:
                    self._note_failure(ref, "first")
                    sw.record({"kind": "owner_copy_skip", "switch_id": self.switch_id, "terminal": ref,
                               "reason": sw.WHY_DIALOG_FAILED}, self.d)
                if n >= MAX_TRIES:
                    self._note_failure(ref, "last")
                    self.rec["handled"][ref] = sw.WHY_DIALOG_FAILED
            sw._write_json(_record_path(self.d), self.rec)


def run(switch_id, d=None):
    d = d or sw.data_dir()
    interval = _env_num("HM_ACCOUNT_OWNER_WATCH_INTERVAL", 5.0)
    settle = _env_num("HM_ACCOUNT_OWNER_WATCH_SETTLE", 10.0)
    max_ticks = os.environ.get("HM_ACCOUNT_OWNER_WATCH_MAX_TICKS")
    max_ticks = int(max_ticks) if max_ticks and max_ticks.isdigit() else None
    lock = _lock(d, interval + 5, switch_id)
    if not lock:
        return 0
    try:
        watch, ticks, listing = None, 0, None
        while max_ticks is None or ticks < max_ticks:
            cfg, st = sw.load_settings(d), sw.load_state(d)
            if not _alive(cfg, st, switch_id):
                break
            if watch is None:
                host = account_host.detect()
                if not host or not host.can("resume") or not host.controller:
                    break
                watch = Watch(d, switch_id, host, settle)
                listing = host.provider.list() if host.provider else None
            # 창 끄기 대상 폴더는 시작 때 한 번 읽은 계정 목록으로 정하고, 파일은 주기마다 다시 읽는다.
            if account_dialog.is_on(watch.host, listing):
                break
            watch.tick(cfg, st)
            ticks += 1
            if max_ticks is not None and ticks >= max_ticks:
                break
            time.sleep(interval)
        return 0
    finally:
        lock.close()


def main(argv):
    if len(argv) != 2 or argv[0] != "--switch-id" or not argv[1]:
        print("사용법: account_owner_watch.py --switch-id <id>", file=sys.stderr)
        return 2
    return run(argv[1])


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
