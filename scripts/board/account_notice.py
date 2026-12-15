"""'auto mode를 기본으로?' 권유 창 막기(#1103, 표준 라이브러리만).

계정 자동 전환으로 아직 창에 답하지 않은 계정 폴더로 넘어가면 Claude Code가 `Make auto mode your default permission mode?` 창을
띄워 무인 세션이 멈춘다. 창을 띄울지는 `.claude.json`의 hasSeenAutoDefaultNotice·autoDefaultNoticeOnAccount·hasSeenAutoDefaultNudge로
갈리는 것으로 보여(공식 문서에 없는 내부 키라 업데이트로 바뀔 수 있다) 이 세 키를 true로 넣는다. "기존 권한 모드 유지"를 고른 것과
같고 기본 권한 모드(permissions.defaultMode)는 바꾸지 않는다. 위험 확인이 필요 없어 #1046과 달리 묻지 않는다.

- 대상: 기본 `.claude.json`(HARNESS_CLAUDE_JSON, 없으면 ~/.claude.json)과 감지된 호스트 계정 목록(provider.list())의 계정 폴더마다
  `<home>/.claude.json`. 실제 파일(realpath)이 같으면 한 번만 다룬다. 폴더가 없는 계정은 뺀다. 호스트는 있는데 목록을 못 읽으면 쓰지 않는다.
- on은 세 키를 true로 넣고(셋 다 true면 다시 쓰지 않음, 없는 파일은 권한 600으로 만듦), off는 앞의 두 키 중 값이 정확히 true인 것만
  지운다. hasSeenAutoDefaultNudge는 Claude Code가 스스로 넣는 값이라 남긴다.
- 쓰기 전에 대상을 모두 읽는다. 하나라도 JSON이 깨졌거나 최상위가 객체가 아니면 아무것도 쓰지 않는다(NoticeError).
  형식 보존·임시 파일 → os.replace는 account_dialog의 헬퍼를 쓴다.
- Claude Code가 실행 중에 같은 파일을 쓸 수 있어, 읽은 시점과 replace 직전의 (mtime_ns, size)가 다르면 다시 읽어 병합한다(최대 3회 재시도).
  그래도 바뀌면 그 파일은 쓰지 않고 오류로 알린다. 그 사이의 짧은 틈(last-writer-wins)은 남는다.
- 자동으로 넣는 곳: 계정 자동 전환 실행기(account_switch._run_locked, 매 실행)와 자체 제공자 등록(account_local.register).
  HM_ACCOUNT_SWITCH_AUTO_NOTICE=0(<데이터 폴더>/config 또는 환경변수)이면 넣지 않는다.
"""
import os
import re

import account_dialog

KEYS = ("hasSeenAutoDefaultNotice", "autoDefaultNoticeOnAccount", "hasSeenAutoDefaultNudge")
OFF_KEYS = KEYS[:2]
RETRIES = 3
_UNSET = account_dialog._UNSET  # 같은 센티넬이어야 home_targets가 호스트를 감지한다


class NoticeError(Exception):
    """대상을 읽지 못했거나 쓰지 못했다. message는 사람이 읽을 문장(경로 포함). changed는 그 전에 바꾼 파일."""

    def __init__(self, message, changed=()):
        super().__init__(message)
        self.changed = list(changed)


def claude_json_path():
    return os.environ.get("HARNESS_CLAUDE_JSON") or os.path.expanduser("~/.claude.json")


def auto_enabled(d=None):
    """HM_ACCOUNT_SWITCH_AUTO_NOTICE: <데이터 폴더>/config의 그 키(마지막 줄) > 환경변수 > 기본 켬. 0이면 끔(_move_bg_on과 같은 규칙)."""
    val = None
    base = d or os.environ.get("HARNESS_METRICS_DIR") or os.path.expanduser("~/.ai-harness")
    try:
        with open(os.path.join(base, "config"), encoding="utf-8") as f:
            for line in f:
                m = re.match(r"^\s*(?:export\s+)?HM_ACCOUNT_SWITCH_AUTO_NOTICE=[\"']?([^\"'\s#]*)", line)
                if m:
                    val = m.group(1)
    except OSError:
        pass
    if val is None:
        val = os.environ.get("HM_ACCOUNT_SWITCH_AUTO_NOTICE")
    return val != "0"


def targets(host=_UNSET, listing=_UNSET):
    """[(보일 경로, 실제 경로)]. 호스트는 있는데 계정 목록을 못 읽으면 None."""
    return account_dialog.home_targets(claude_json_path(), ".claude.json", host, listing)


def _read(shown, real):
    return account_dialog.read_object(shown, real)


def _is_on(f):
    data = f["data"] or {}
    return all(data.get(k) is True for k in KEYS)


def _wanted(f, on):
    """f에 적용할 새 데이터. 바꿀 것이 없으면 None."""
    if on:
        if _is_on(f):
            return None
        data = f["data"] if f["exists"] else {}
        for k in KEYS:
            data[k] = True
        return data
    if not f["exists"] or not any(f["data"].get(k) is True for k in OFF_KEYS):
        return None
    data = f["data"]
    for k in OFF_KEYS:
        if data.get(k) is True:
            del data[k]
    return data


def _sig(real):
    try:
        st = os.stat(real)
    except FileNotFoundError:
        return None
    return (st.st_mtime_ns, st.st_size)


def _apply_one(f, on):
    """한 파일에 적용한다. 바꿨으면 True. 읽은 뒤 바뀌면 다시 읽어 병합하고, RETRIES번 다시 해도 바뀌면 NoticeError."""
    for _ in range(RETRIES + 1):
        data = _wanted(f, on)
        if data is None:
            return False
        sig = f["sig"]
        if account_dialog._write(f, data, lambda: _sig(f["real"]) == sig):
            return True
        f = _read(f["path"], f["real"])
        if f["error"]:
            raise NoticeError(f["error"])
    raise NoticeError(f"{f['path']}이(가) 쓰는 동안 계속 바뀌어 쓰지 않았습니다.")


def _apply(ts, on):
    files = [_read(p, r) for p, r in ts]
    bad = [f["error"] for f in files if f["error"]]
    if bad:
        raise NoticeError(" ".join(bad) + " 아무 .claude.json도 바꾸지 않았습니다.")
    changed, errors = [], []
    for f in files:
        try:
            if _apply_one(f, on):
                changed.append(f["path"])
        except NoticeError as e:
            errors.append(str(e))
        except OSError as e:
            errors.append(f"{f['path']}을(를) 쓰지 못했습니다: {e.strerror or e}")
    if errors:
        raise NoticeError(" ".join(errors), changed)
    return changed


def apply(on, host=_UNSET, listing=_UNSET):
    """on=True면 세 키를 넣고 False면 notice 두 키를 뺀다. 바꾼 파일 경로 목록. 대상을 다 읽지 못하면 NoticeError(아무것도 쓰지 않음)."""
    ts = targets(host, listing)
    if ts is None:
        raise NoticeError("계정 목록을 읽지 못해 아무 .claude.json도 바꾸지 않았습니다.")
    return _apply(ts, on)


def fill_paths(paths):
    """주어진 .claude.json에만 on을 적용한다(등록 경로용). 바꾼 파일 경로 목록, 실패하면 NoticeError."""
    return _apply(account_dialog.dedupe(paths), True)


def collect(host=_UNSET, listing=_UNSET):
    """{state: on|partial|off, files:[{path, on, error?}], error} — 읽기만 한다. on은 모든 대상에 세 키가 true일 때만이다."""
    ts = targets(host, listing)
    if ts is None:
        ts = targets(None)
        err = "계정 목록을 읽지 못해 계정 폴더의 .claude.json을 확인하지 못했습니다."
    else:
        err = None
    out = []
    for p, r in ts:
        f = _read(p, r)
        row = {"path": p, "on": _is_on(f)}
        if f["error"]:
            row["error"] = f["error"]
            err = err or f["error"]
        out.append(row)
    n = sum(1 for r in out if r["on"])
    state = "on" if n == len(out) and err is None else ("off" if n == 0 else "partial")
    return {"state": state, "files": out, "error": err}
