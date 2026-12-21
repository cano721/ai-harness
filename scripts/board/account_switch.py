#!/usr/bin/env python3
"""Claude 계정 자동 전환 실행기(#738, 표준 라이브러리만).

LaunchAgent(com.ai-harness.account-switch, 5분 주기, scripts/schedule.sh install-account-switch)가 부른다. 보드 창이 닫혀 있어도
돌아야 하므로 보드에 묻지 않는다 — 보드는 설정과 표시만 하고 전환은 이 실행기만 한다.
순서: 설정 읽기 → 호스트 감지(account_host.detect) → 계정 제공자로 계정·사용량 조회 → 규칙 적용 → 계정 선택
→ (켜져 있으면) 세션 제어기로 끊긴 세션 재개 → 이력 기록. `python3 account_switch.py detect`는 지원 여부 JSON만 낸다(setup 안내용).
`python3 account_switch.py homes`는 설정한 계정의 폴더·재로그인 필요·사용량 JSON 배열만 낸다(러너의 한도 재시도용, 읽기 전용).
`homes --pin-path <저장소>`는 그 경로가 고정 규칙에 걸리면 그 규칙의 계정만 낸다 — 단일 규칙(#913)은 그 계정 하나, 묶음 규칙(#1054)은
구성원, 쓸 수 없는 규칙은 빈 목록이다(#1236).
`python3 account_switch.py dialog on|off|status`는 '다른 계정 세션' 확인 창 끄기 키를 넣고 빼거나 상태 JSON을 낸다(account_dialog.py, #1046).
`python3 account_switch.py notice on|off|status`는 'auto mode를 기본으로?' 권유 창을 본 것으로 표시하는 .claude.json 키를 넣고 빼거나
상태 JSON을 낸다(account_notice.py, #1103).

- 호스트 CLI는 부르지 않는다. 계정·세션은 account_host의 인터페이스(AccountProvider·SessionController)로만 다룬다 — 지금 구현은
  Orca(account_host_orca.py)와 자체 계정 제공자(account_host_local.py, #780). 지원 호스트가 없으면 조용히 exit 0. 사용량을 모르는 계정은 전환
  근거로 쓰지 않고, 옮길 곳으로는 사용량을 알고 여유 있는 계정이 없을 때만 로그인된 보조 계정을 마지막 순위로 고른다(#905).
  전환이 필요한데 옮길 계정이 없으면 이력에 skip을 같은 상태마다 한 번 남긴다.
- 전환 규칙의 빈틈(#819): 기본 계정 사용량을 모르면 리셋 시각이 지났을 때 복귀, 보조 계정이 모두 차면 전환 임계값 미만인 기본 계정으로
  복귀, 사람이 직접 바꾼 계정도 최소 유지 시간 적용(state의 active_seen과 다르면 감지), 사용량 유효 시간(stale_after_minutes, 기본 30분)을
  넘긴 사용량은 모름, 보드에서 켬 → 끔으로 저장하면 보조 계정에서 기본 계정으로 되돌림(revert_on_disable).
- 판정 사용량(#1047): 세 임계값(switch_at·secondary_max·return_below)은 5시간 사용량(계정 항목의 usage_5h, 없으면 usage)으로 본다.
  주간 사용량(usage_weekly, 모델별 주간 포함 최댓값)은 안전선 weekly_max(비면 90)로만 거른다 — 주간이 안전선 이상인 계정으로는 옮기지 않고,
  지금 계정이 닿으면 5시간 여유와 상관없이 옮긴다. 주간 값을 모르면 거르지 않는다. 전환·건너뜀 이력에 판정에 쓴 두 값을 남긴다.
- 한도 도달(#1239): 사용량 조회가 거절된 계정의 마지막 5시간 값(last_5h)이 switch_at 이상이고 리셋 전이거나, 세션이 사용량 한도 오류로 끝난
  근거(state의 limit_hits)가 유효하면 "모름"이 아니라 한도 도달이다 — 지금 계정이면 떠나고, 옮길 곳·복귀할 곳으로 고르지 않는다.
- 제외(#1239): 인증 실패가 관찰됐거나(issue-auto의 auth_wait·auth_tried, harvest-auto·autofix의 auth_expired) 보조 계정으로 쓰는 동안 사용량을
  UNKNOWN_LIMIT초 못 읽은 계정은 state의 excluded에 두고 다음 후보로 옮긴다. 더 새로운 사용량을 읽거나 EXCLUDE_FOR초가 지나면 풀린다.
- `account_switch.py limit --home <계정 폴더> --at <epoch> [--evidence]`는 한도 오류 hook(scripts/account-limit-hook.sh)이 부르는 즉시 실행이다.
  잠금을 기다렸다 잡은 뒤 다시 판단하므로 여러 세션이 함께 걸려도 전환은 한 번이다. 최소 유지 시간은 지킨다.
- 설정: $HARNESS_METRICS_DIR(기본 ~/.ai-harness)/account-switch.json. 계정은 호스트의 ID가 아니라 이메일(없으면 라벨)로 저장하고
  실행마다 목록에서 현재 ID를 다시 찾는다 — 계정을 다시 등록해 ID가 바뀌어도 설정이 유효하다.
- 상태·이력: 같은 폴더의 account-switch/state.json(마지막 전환 시각·미루기 시작 시각·전환 id·재개 기록·지난 실행의 활성 계정 ID
  active_seen·직접 전환 감지 시각 manual_switch_at·기본 계정의 마지막 리셋 시각 primary_resets_at·옮길 곳 없음을 남긴 상태
  no_target·실제 선택 시각 last_select_at·한도 오류 근거 limit_hits·사용량 모름 시작 unknown_since·제외 excluded)·history.jsonl.
  history.jsonl은 여러 프로세스가 쓰므로 history.lock을 잡고 바꾼다(실행기 잠금을 쥔 채 불러도 된다).
  이력에는 이메일 대신 라벨, 라벨이 없으면 local part를 가린 이메일만 남긴다. 이력의 terminal 키는 호스트 참조(host_ref)다.
- 설정 파일이 없거나 꺼져 있거나 기본 계정이 없으면 계정을 선택하지 않는다.
- 바쁜 세션: `claude agents --json`의 status=="busy"를 센다(기본 환경과 관리 대상 계정 폴더마다, busy_agents). 호스트와 무관하다.
  모든 호출이 실패하면 보드 세션 상태(close_level)로 판단한다.
- 폴더별 계정 고정(#913, account_pin.py): 실행마다 이미 읽은 계정 목록으로 고정 캐시를 다시 쓰고, 세션 cwd(원본 저장소 기준 경로 포함)가
  켜진 단일 계정 고정 규칙에 걸리고 그 세션의 config_dir가 그 규칙의 계정 폴더면 재개하지 않는다('폴더에 고정된 계정 세션').
  묶음 규칙은 전환을 따라가므로 그 폴더 세션도 재개 대상이다(#1322).
  캐시에는 활성 계정을 넘겨 묶음 규칙(#1054)을 다시 풀고, 직접 전환으로 활성 계정이 켜진 묶음 밖이 되면 이력에 pin_outside를 남긴다.
- 재개는 이 실행기가 선택한 전환(전환 id)에만, 선택 직전에 턴이 돌던 세션 — 전환으로 끊긴 세션 — 에만 보낸다.
  원래 쉬던 세션이나 전환 뒤 새로 연 세션에는 보내지 않는다. 전환 id 하나당 세션마다 많아야 한 번, 선택한 다음 실행부터 보낸다
  (호스트가 세션을 다시 띄우는 중에 보내면 글이 사라질 수 있다). 화면에 프롬프트 줄이 없으면 보내지 않고 다음 실행에 다시 보며,
  세션 목록에 없는 대상은 '세션을 찾지 못함'으로 전환마다 한 번 남긴다(#818). 호스트가 세션을 새 참조로 다시 띄우면(Orca는 pid·핸들이
  바뀌고 sid는 같다) 전환 때 저장한 target_sids로 같은 세션을 찾아 새 참조로 보내고, 이력에 옛 참조를 from_terminal로 남긴다.
  헤드리스(`claude -p`) 러너 세션은 타이핑으로 재개할 수 없어 대상에서 뺀다(#1237).
- 전환 뒤 확인 창 감시(#934): 재개가 켜진 상태에서 이 실행기가 전환하면 account_owner_watch.py를 분리해 띄운다. 감시는 다음 전환까지
  쉬던 세션의 '다른 계정 세션' 확인 창을 찾아 같은 조직이면 복사 후 계속만 고른다(문구는 다시 보내지 않음). 재개가 아직 맡은 대상은
  이 실행기 몫이다. 창 끄기 키가 모든 대상 settings.json에 켜져 있으면(account_dialog, #1046) 창이 뜨지 않으므로 감시를 띄우지 않는다.
- 전환 뒤 위임 세션 옮기기(#1055): 자동·직접 전환이면 account_bg_move.py를 분리해 띄워 다른 계정에 남은 `--bg` 위임 세션의 러너를
  stop → 현재 계정 세션으로 resume하게 한다. 재개 토글과 무관하고, HM_ACCOUNT_SWITCH_MOVE_BG=0이면 띄우지 않는다.
- 전환 뒤 쉬는 대화형 세션 다시 띄우기(#1274): 호스트의 계정 선택(`orca account select`)은 이후 새로 띄우는 에이전트에만 적용되어
  떠 있는 claude는 옛 계정 폴더로 계속 돈다. 그래서 이 실행기가 자동 전환한 뒤 실행마다(전환한 실행 자체는 빼고, 재개 다음에)
  옛 관리 계정 폴더로 쉬는 세션 — 호스트 터미널 세션(_resumable), config_dir가 관리 계정 폴더이면서 활성 계정 폴더가 아님,
  폴더 고정 규칙 밖, busy·waiting·ask 아님, 입력창 빔 — 을 세션 제어기의 relaunch로 같은 대화(`--resume <sid>`)·원래 인자 그대로
  새 계정 폴더에서 다시 띄운다. 기대 폴더는 cwd에 묶음 규칙이 있으면 shim이 고른 계정(account_pin.group_homes의 chosen), 없으면 활성 계정.
  다시 띄운 뒤 세션 목록을 다시 읽어 새 프로세스의 계정 폴더가 기대와 다르면 relaunch_failed. 확인 창은 재개와 같은 규칙(같은 조직만
  복사 후 계속, 재개 문구는 보내지 않음)을 따른다. 상태는 state의 relaunch {switch_id, done, skipped, unsupported}로 자동 전환마다
  새로 시작하고, 이력 relaunch_skip은 같은 세션·같은 사유마다 전환당 한 번이며 건너뛴 세션은 다음 실행에서 다시 본다. 직접 전환은
  Orca가 다시 띄우므로(#947) 대상이 아니다. 호스트에 relaunch가 없으면 "호스트 미지원"을 전환당 한 번 남긴다. 재개 토글과 무관하고,
  끄려면 HM_ACCOUNT_SWITCH_RELAUNCH=0(<데이터 폴더>/config의 마지막 줄 > 환경변수 > 기본 켬). HM_ACCOUNT_SWITCH_RELAUNCH_WAIT(초, 기본 20)는
  옛 프로세스 종료와 새 세션 확인을 기다리는 상한이다.
- 권유 창 막기(#1103): 계정 목록을 읽은 직후, 전환 판단보다 먼저 ~/.claude.json과 계정 폴더마다 .claude.json에 권유 창 키를 채운다
  (account_notice.apply). 새로 생긴 계정 폴더도 다음 실행에 채워진다. HM_ACCOUNT_SWITCH_AUTO_NOTICE=0이면 하지 않고, 실패해도 전환은 이어 간다.
- 테스트: HM_ACCOUNT_SWITCH_SESSIONS_FILE(보드 항목 모양의 JSON 배열, host_ref 포함)이 있으면 work.sh 대신 그 세션 목록을 쓴다.
"""
import json, os, re, subprocess, sys, tempfile, time, uuid
from collections import deque
from datetime import datetime, timezone

DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, DIR)
import platform_compat as hplatform  # noqa: E402
import asks  # noqa: E402
import account_host  # noqa: E402
import account_dialog  # noqa: E402
import account_notice  # noqa: E402
import session_state  # noqa: E402

DEFER_LIMIT = 30 * 60      # 처음 미룬 뒤 이만큼 지나면 busy 세션이 있어도 전환한다(고정 상한)
RESUME_WINDOW = 60 * 60    # 전환 뒤 이 시간 안에만 재개를 보낸다 — 한참 뒤 쉬게 된 세션은 전환과 무관하다
RESUME_TEXT = "이어서 진행해 주세요"
WHY_OTHER_ORG = "다른 조직 계정의 대화라 복사 확인 창을 그대로 둠"
WHY_DIALOG_FAILED = "복사 확인 창을 처리하지 못함"
WHY_UNSUPPORTED = "호스트 미지원"
RELAUNCH_WAIT = 20         # 다시 띄우기에서 옛 프로세스 종료·새 세션 확인을 각각 기다리는 기본 상한(초, #1274)
NO_TARGET = ("옮길 보조 계정이 없음", "옮길 다음 보조 계정이 없음")  # 전환이 필요한데 옮길 곳이 없는 decide 사유 — 이력에 한 번 남긴다
HISTORY_KEEP = 200
PCT_KEYS = ("switch_at", "secondary_max", "return_below", "weekly_max")
REQUIRED_PCT_KEYS = ("switch_at", "secondary_max", "return_below")  # 켤 때 필수 — weekly_max는 비면 기본값
DEFAULT_WEEKLY_MAX = 90  # weekly_max가 비었을 때: 주간 사용량이 이 값 이상인 계정은 옮길 곳이 아니다(#1047)
MAX_HOLD_MINUTES = 1440
DEFAULT_STALE_MINUTES = 30  # stale_after_minutes가 비었을 때: 마지막 갱신 뒤 이만큼 지난 사용량은 모름(#819)
STALE_MINUTES = (5, 1440)
MAX_SECONDARIES = 10
AGENTS_TIMEOUT = 15        # `claude agents --json` 한 번의 상한(초)
UNKNOWN_LIMIT = 15 * 60     # 활성 보조 계정의 사용량을 이만큼 이어서 못 읽으면 제외한다(정기 실행 약 3회, #1239)
WHY_AUTH = "보조 계정의 로그인 만료가 관찰됨"
WHY_UNKNOWN = f"보조 계정 사용량을 {UNKNOWN_LIMIT // 60}분 넘게 읽지 못함"
EXCLUDE_FOR = 5 * 60 * 60  # 제외·리셋을 모르는 한도 근거의 최대 유효 시간 — 5시간 창 하나
LIMIT_LOCK_WAIT = 180      # 한도 오류 실행이 앞 실행의 잠금을 기다리는 상한(초)
LIMIT_RECENT = 60          # 한도 오류 직전 이 시간(초) 안의 선택은 그 오류보다 새 전환으로 본다
RUNS_TAIL = 500            # auth_expired를 찾을 runs.jsonl 끝 줄 수
_UNSET = object()


def data_dir():
    return os.environ.get("HARNESS_METRICS_DIR") or os.path.expanduser("~/.ai-harness")


def settings_path(d=None):
    return os.path.join(d or data_dir(), "account-switch.json")


def state_dir(d=None):
    return os.path.join(d or data_dir(), "account-switch")


def utc(ts=None):
    return datetime.fromtimestamp(ts if ts is not None else time.time(), timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _read_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def _write_text(path, text, mode=0o600):
    """임시 파일 → rename으로 원자적으로 쓴다. 권한은 mode(기본 600)."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".tmp-", dir=os.path.dirname(path))
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def _write_json(path, data, mode=0o600):
    _write_text(path, json.dumps(data, ensure_ascii=False, indent=2) + "\n", mode)


# ---- 설정 ----
def load_settings(d=None):
    data = _read_json(settings_path(d))
    return data if isinstance(data, dict) else None


def _int_in(v, lo, hi):
    if isinstance(v, bool):
        return None
    if isinstance(v, str) and re.fullmatch(r"\s*\d+\s*", v):
        v = int(v)
    if isinstance(v, float) and v.is_integer():
        v = int(v)
    return v if isinstance(v, int) and lo <= v <= hi else None


def _blank(v):
    return v is None or (isinstance(v, str) and not v.strip())


def validate(raw):
    """화면이 보낸 설정을 검사해 (저장할 값, None) 또는 (None, {field, message})를 돌려준다. 값을 바꾸지 않고 거절만 한다."""
    if not isinstance(raw, dict):
        return None, {"field": None, "message": "설정 형식이 올바르지 않습니다."}
    out = {}
    for key in ("enabled", "defer_when_busy", "resume"):
        v = raw.get(key, False)
        if not isinstance(v, bool):
            return None, {"field": key, "message": "켜기·끄기 값이 올바르지 않습니다."}
        out[key] = v
    primary = raw.get("primary") or ""
    if not isinstance(primary, str) or len(primary) > 200:
        return None, {"field": "primary", "message": "기본 계정 값이 올바르지 않습니다."}
    out["primary"] = primary.strip()
    secs = raw.get("secondaries") or []
    if not isinstance(secs, list) or len(secs) > MAX_SECONDARIES or \
            any(not isinstance(s, str) or not s.strip() or len(s) > 200 for s in secs):
        return None, {"field": "secondaries", "message": f"보조 계정은 계정 이름 목록이어야 하고 {MAX_SECONDARIES}개까지 고를 수 있습니다."}
    secs = [s.strip() for s in secs]
    low = [s.lower() for s in secs]
    if len(set(low)) != len(low):
        return None, {"field": "secondaries", "message": "같은 보조 계정을 두 번 고를 수 없습니다."}
    if out["primary"] and out["primary"].lower() in low:
        return None, {"field": "secondaries", "message": "기본 계정을 보조 계정으로 함께 고를 수 없습니다."}
    out["secondaries"] = secs
    names = {"switch_at": "전환 임계값", "secondary_max": "보조 계정 사용 임계값", "return_below": "기본 계정 복귀 임계값",
             "weekly_max": "주간 사용량 안전선"}
    for key in PCT_KEYS:
        v = raw.get(key)
        if _blank(v):
            out[key] = None
            continue
        n = _int_in(v, 0, 100)
        if n is None:
            return None, {"field": key, "message": f"{names[key]}은 0부터 100 사이의 정수여야 합니다."}
        out[key] = n
    v = raw.get("min_hold_minutes")
    if _blank(v):
        out["min_hold_minutes"] = None
    else:
        n = _int_in(v, 0, MAX_HOLD_MINUTES)
        if n is None:
            return None, {"field": "min_hold_minutes", "message": f"최소 유지 시간은 0부터 {MAX_HOLD_MINUTES} 사이의 분 단위 정수여야 합니다."}
        out["min_hold_minutes"] = n
    v = raw.get("stale_after_minutes")
    if _blank(v):
        out["stale_after_minutes"] = None
    else:
        n = _int_in(v, *STALE_MINUTES)
        if n is None:
            return None, {"field": "stale_after_minutes",
                          "message": f"사용량 유효 시간은 {STALE_MINUTES[0]}부터 {STALE_MINUTES[1]} 사이의 분 단위 정수여야 합니다."}
        out["stale_after_minutes"] = n
    if out["return_below"] is not None and out["switch_at"] is not None and out["return_below"] >= out["switch_at"]:
        return None, {"field": "return_below", "message": "기본 계정 복귀 임계값은 전환 임계값보다 작아야 합니다."}
    if out["enabled"]:
        if not out["primary"]:
            return None, {"field": "primary", "message": "자동 전환을 켜려면 기본 계정을 고르십시오."}
        if not secs:
            return None, {"field": "secondaries", "message": "자동 전환을 켜려면 보조 계정을 하나 이상 고르십시오."}
        for key in (*REQUIRED_PCT_KEYS, "min_hold_minutes"):
            if out[key] is None:
                label = names.get(key, "최소 유지 시간")
                return None, {"field": key, "message": f"자동 전환을 켜려면 {label}을 입력하십시오."}
    return out, None


def save_settings(cfg, d=None):
    _write_json(settings_path(d), cfg)


# ---- 계정 찾기·표시 ----
def find_account(accounts, name):
    """저장한 이메일·라벨로 계정을 찾는다(대소문자 무시)."""
    want = (name or "").strip().lower()
    if not want:
        return None
    for a in accounts:
        if want in ((a.get("email") or "").lower(), (a.get("label") or "").lower()):
            return a
    return None


def display(name, acct=None):
    """이력에 남길 이름: 라벨, 없으면 local part를 가린 이메일."""
    if acct and acct.get("label"):
        return acct["label"]
    name = name or ""
    if "@" in name:
        local, _, domain = name.partition("@")
        return (local[:1] + "***@" + domain) if local else "***@" + domain
    return name


# ---- 상태·이력 ----
def load_state(d=None):
    st = _read_json(os.path.join(state_dir(d), "state.json"))
    return st if isinstance(st, dict) else {}


def save_state(st, d=None):
    _write_json(os.path.join(state_dir(d), "state.json"), st)


def record(entry, d=None):
    path = os.path.join(state_dir(d), "history.jsonl")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    line = json.dumps({"at": utc(), **entry}, ensure_ascii=False)
    # 실행기·감시·옮기기가 함께 쓴다. 실행기 잠금을 쥔 채 부르는 곳이 있어 전용 잠금을 쓴다(#1239).
    with open(os.path.join(state_dir(d), "history.lock"), "w") as lock:
        hplatform.lock(lock)
        try:
            with open(path, encoding="utf-8") as f:
                lines = f.read().splitlines()
        except FileNotFoundError:
            lines = []
        _write_text(path, "\n".join((lines + [line])[-HISTORY_KEEP:]) + "\n")


def resume_summary(d=None):
    """history.jsonl 전체(HISTORY_KEEP 보존 범위)의 재개 성공 수와 건너뜀 사유별 수(#1237). 읽기만 한다."""
    out = {"sent": 0, "skipped": {}}
    try:
        with open(os.path.join(state_dir(d), "history.jsonl"), encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        return out
    for line in lines:
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if not isinstance(e, dict):
            continue
        if e.get("kind") == "resume":
            out["sent"] += 1
        elif e.get("kind") == "resume_skip":
            why = e.get("reason") if isinstance(e.get("reason"), str) else "알 수 없음"
            out["skipped"][why] = out["skipped"].get(why, 0) + 1
    return out


def history(n=10, d=None):
    try:
        with open(os.path.join(state_dir(d), "history.jsonl"), encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        return []
    out = []
    for line in reversed(lines):
        try:
            out.append(json.loads(line))
        except ValueError:
            continue
        if len(out) >= n:
            break
    return out


# ---- 규칙 ----
def _ts(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def _five(a):
    """판정에 쓰는 5시간 사용량 — usage_5h, 없으면(5시간 창을 모르는 제공자·응답) usage."""
    v = a.get("usage_5h")
    return v if v is not None else a["usage"]


def _known(a):
    return _five(a) is not None and not a.get("usage_stale")


def _weekly(a):
    return None if a.get("usage_stale") else a.get("usage_weekly")


def _weekly_max(cfg):
    v = cfg.get("weekly_max")
    return DEFAULT_WEEKLY_MAX if v is None else v


def _usage_note(a):
    """이력에 남길 판정 사용량 {five_hour, weekly} — 모르면 null."""
    if not a:
        return None
    return {"five_hour": _five(a) if _known(a) else None, "weekly": _weekly(a)}


def _candidates_note(cfg, accounts, active_id):
    """건너뜀 이력에 남길 후보 보조 계정들의 판정 사용량 — 이름은 display()로 가린다."""
    secs = [a for a in (find_account(accounts, s) for s in cfg.get("secondaries") or []) if a and a["id"] != active_id]
    return [{"name": display(a["name"], a), **_usage_note(a)} for a in secs]


def _reset_5h(a):
    """기본 계정 복귀 판단에 쓰는 리셋 시각 — 5시간 창의 것, 없으면 usage를 정한 창의 것."""
    r = _ts(a.get("usage_5h_resets_at"))
    return r if r is not None else _ts(a.get("usage_resets_at"))


def _epoch(v):
    """ISO 8601 문자열 → epoch 초, 모르면 None."""
    if not isinstance(v, str) or not v.strip():
        return None
    try:
        dt = datetime.fromisoformat(v.strip().replace("Z", "+00:00"))
    except ValueError:
        return None
    return (dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)).timestamp()


def _entries(st, key):
    """state의 {계정 id: 값} 사전. 모양이 다르면 {}."""
    v = st.get(key)
    return v if isinstance(v, dict) else {}


def _limited(cfg, a, st, now):
    """한도 도달 — 조회가 거절된 계정의 마지막 5시간 값이 전환 임계값 이상이고 리셋 전이거나, 한도 오류 근거(limit_hits)가 있다(#1239)."""
    last, reset = _ts(a.get("last_5h")), _ts(a.get("usage_5h_resets_at"))
    if last is not None and last >= cfg["switch_at"] and reset is not None and reset > now:
        return True
    return a["id"] in _entries(st, "limit_hits")


def _read_after(a, at):
    """사용량을 at보다 나중에 읽었으면 True. 갱신 시각을 모르면 False."""
    seen = _epoch(a.get("usage_at"))
    return _known(a) and seen is not None and seen > at


def _mark(st, *keys):
    """state의 시각들 중 가장 늦은 값, 없으면 None."""
    return max((t for t in (_ts(st.get(k)) for k in keys) if t is not None), default=None)


def decide(cfg, accounts, active_id, st, now):
    """(옮길 계정 또는 None, 사유). 순수 함수 — 사용량을 모르는(None·stale) 계정은 전환 근거로 쓰지 않는다. 옮길 곳은 사용량을 알고
    여유 있는 보조 계정 → (보조 계정 소진 시) 전환 임계값 미만인 기본 계정 → 로그인된 사용량 모름 보조 계정 순으로 고른다(#905).
    다시 로그인해야 하는 계정과 사용량을 알고 임계값 이상인 계정으로는 옮기지 않는다. 임계값은 5시간 사용량(_five)으로 보고, 주간 사용량이
    weekly_max 이상인 계정은 옮길 곳에서 빼며 지금 계정이 그렇으면 5시간 여유와 상관없이 옮긴다(#1047, 주간 값을 모르면 거르지 않음). 기본 계정 복귀의 예외: 보조 계정을 쓰는 동안 기본 계정 사용량을 모르면 리셋 시각(이번 응답, 없으면 state의 primary_resets_at)이
    지났을 때 돌아간다(#819 규칙 1). 한도 도달(_limited)·제외(state의 excluded) 계정은 어느 단계에서도 고르지 않고, 지금 보조 계정이 그러면
    옮긴다. 기본 계정은 한도 도달일 때만 떠난다(#1239). 최소 유지 시간은 실행기의 전환과 사람이 직접 바꾼 시각 중 늦은 쪽부터 잰다(규칙 3)."""
    primary = find_account(accounts, cfg.get("primary"))
    secs = [a for a in (find_account(accounts, s) for s in cfg.get("secondaries") or []) if a]
    if not primary:
        return None, "기본 계정을 찾지 못함"
    hold = (cfg.get("min_hold_minutes") or 0) * 60
    mark = _mark(st, "last_switch_at", "manual_switch_at")
    if mark is not None and now - mark < hold:
        return None, "최소 유지 시간 안"

    wmax = _weekly_max(cfg)

    def weekly_over(a):
        w = _weekly(a)
        return w is not None and w >= wmax

    excluded = _entries(st, "excluded")

    def blocked(a):
        return a["id"] in excluded or _limited(cfg, a, st, now)

    def usable(a):
        return not blocked(a) and _known(a) and not a["needs_sign_in"] and _five(a) < cfg["secondary_max"] and not weekly_over(a)

    def fallback(a):
        return not blocked(a) and not a["needs_sign_in"] and not _known(a)

    if active_id == primary["id"]:
        if _limited(cfg, primary, st, now):
            why = "기본 계정이 사용량 한도에 도달"
        elif weekly_over(primary):
            why = "기본 계정 주간 사용량이 주간 안전선 이상"
        elif not _known(primary) or _five(primary) < cfg["switch_at"]:
            return None, "기본 계정 사용량이 전환 임계값 미만이거나 알 수 없음"
        else:
            why = "기본 계정 사용량이 전환 임계값 이상"
        for a in secs:
            if usable(a):
                return a, why
        for a in secs:
            if fallback(a):
                return a, f"{why}, 사용량을 모르는 보조 계정으로 옮김"
        return None, NO_TARGET[0]
    idx = next((i for i, a in enumerate(secs) if a["id"] == active_id), None)
    if idx is None:
        return None, "현재 계정이 기본·보조 계정이 아님"
    if not primary["needs_sign_in"] and not blocked(primary):
        if _known(primary) and _five(primary) < cfg["return_below"] and not weekly_over(primary):
            return primary, "기본 계정 사용량이 복귀 임계값 미만"
        if not _known(primary):
            reset = _reset_5h(primary)
            reset = reset if reset is not None else _ts(st.get("primary_resets_at"))
            if reset is not None and reset <= now:
                return primary, "기본 계정 사용량을 모르지만 리셋 시각이 지남"
    cur = secs[idx]
    why = None
    if _limited(cfg, cur, st, now):
        why = "보조 계정이 사용량 한도에 도달"
    elif cur["id"] in excluded:
        why = WHY_UNKNOWN if excluded[cur["id"]].get("why") == "unknown" else WHY_AUTH
    elif weekly_over(cur):
        why = "보조 계정 주간 사용량이 주간 안전선 이상"
    elif _known(cur) and _five(cur) >= cfg["secondary_max"]:
        why = "보조 계정 사용량이 보조 사용 임계값 이상"
    if why:
        for a in secs[idx + 1:] + secs[:idx]:
            if usable(a):
                return a, why
        if not blocked(primary) and _known(primary) and not primary["needs_sign_in"] and _five(primary) < cfg["switch_at"] and not weekly_over(primary):
            return primary, "보조 계정이 모두 소진, 기본 계정 사용량이 전환 임계값 미만"
        for a in secs[idx + 1:] + secs[:idx]:
            if fallback(a):
                return a, f"{why}, 사용량을 모르는 보조 계정으로 옮김"
        return None, NO_TARGET[1]
    return None, "전환 조건 아님"


# ---- 관찰: 한도 근거·제외 (#1239) ----
def _default_homes(host):
    """CLAUDE_CONFIG_DIR 없이 뜬 claude가 쓰는 폴더의 실경로 — 지금 활성 계정으로 도는 폴더다."""
    own = getattr(host.provider, "default_home", lambda: None)()
    return {_real(h) for h in (own, os.path.expanduser("~/.claude")) if h}


def _account_of(home, accounts, active, host):
    """계정 폴더 → (계정 id 또는 None, 기본 폴더라 활성 계정으로 본 것인지)."""
    real = _real(home) if home else None
    for a in accounts:
        if real and a.get("home") and _real(a["home"]) == real:
            return a["id"], False
    return (active, True) if not home or real in _default_homes(host) else (None, False)


def _issue_auth(d):
    """issue-auto/state.json의 인증 실패 기록 [(계정 폴더, 시각 또는 None, 그 폴더 하나만 가리키는지)]. 읽기만 한다."""
    data = _read_json(os.path.join(d, "issue-auto", "state.json"))
    data = data if isinstance(data, dict) else {}
    out = []
    wait = data.get("auth_wait")
    if isinstance(wait, dict) and isinstance(wait.get("home"), str) and wait["home"]:
        out.append((wait["home"], _epoch(wait.get("since")), True))
    for rec in _entries(data, "issues").values():
        tried = rec.get("auth_tried") if isinstance(rec, dict) else None
        tried = [h for h in tried if isinstance(h, str) and h] if isinstance(tried, list) else []
        out += [(h, _epoch(rec.get("finished_at")), len(tried) == 1) for h in tried]
    return out


def _last_auth_expired(d):
    """harvest-auto·autofix 실행 기록의 마지막 auth_expired 시각, 없으면 None. 기록에 계정 폴더가 없다."""
    found = []
    for name in ("harvest-auto", "autofix"):
        try:
            with open(os.path.join(d, name, "runs.jsonl"), encoding="utf-8", errors="replace") as f:
                lines = deque(f, maxlen=RUNS_TAIL)
        except OSError:
            continue
        for line in lines:
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if isinstance(e, dict) and e.get("event") == "finished" and e.get("reason") == "auth_expired":
                found.append(_epoch(e.get("at")))
    return max((t for t in found if t is not None), default=None)


def _note_limits(accounts, st, now):
    """limit_hits에서 끝난 근거를 지운다 — 더 새로운 사용량을 읽었거나, 리셋이 지났거나(모르면 EXCLUDE_FOR초), 계정이 없어졌다."""
    by_id = {a["id"]: a for a in accounts}
    keep = {}
    for i, hit in _entries(st, "limit_hits").items():
        at = _ts(hit.get("at")) if isinstance(hit, dict) else None
        if at is None or i not in by_id or _read_after(by_id[i], at):
            continue
        reset = _ts(hit.get("resets_at"))
        if now < (reset if reset is not None else at + EXCLUDE_FOR):
            keep[i] = hit
    st["limit_hits"] = keep


def _auth_failures(accounts, active, st, host, d, unknown):
    """지금 볼 수 있는 인증 실패 {계정 id: {at, why, home?}} — 계정마다 가장 늦은 것. 폴더로 계정을 알 수 없는 기록은 마지막 전환 뒤의
    것만 활성 계정의 것으로 보고, 폴더가 아예 없는 기록(auth_expired)은 활성 계정의 사용량도 모를 때만 쓴다."""
    out = {}
    mark = _mark(st, "last_switch_at", "manual_switch_at")

    def add(i, entry):
        if i is not None and (i not in out or out[i]["at"] < entry["at"]):
            out[i] = entry

    for home, at, alone in _issue_auth(d):
        i, guessed = _account_of(home, accounts, active, host)
        if at is None or (guessed and (not alone or (mark is not None and at <= mark))):
            continue
        add(i, {"at": at, "why": "issue_auth", "home": home})
    at = _last_auth_expired(d) if unknown else None
    if at is not None and (mark is None or at > mark):
        add(active, {"at": at, "why": "auth_expired"})
    return out


def observe(cfg, accounts, active, st, host, d, now):
    """판정 전에 한도 근거·사용량 모름 시작·제외를 갱신한다. 최소 유지 시간 안에서도 돈다."""
    by_id = {a["id"]: a for a in accounts}
    _note_limits(accounts, st, now)
    cur = by_id.get(active)
    unknown = cur is not None and not _known(cur) and not _limited(cfg, cur, st, now)
    secs = {a["id"] for a in (find_account(accounts, n) for n in cfg.get("secondaries") or []) if a}

    homes_left = {h for h, _, _ in _issue_auth(d)}
    excluded = {i: e for i, e in _entries(st, "excluded").items()
                if isinstance(e, dict) and _ts(e.get("at")) is not None and (e.get("why") != "issue_auth" or e.get("home") in homes_left)}
    for i, e in _auth_failures(accounts, active, st, host, d, unknown).items():
        if i not in excluded or excluded[i]["at"] < e["at"]:
            excluded[i] = e

    since = _ts(_entries(st, "unknown_since").get(active)) if unknown and active in secs else None
    if unknown and active in secs:
        since = since if since is not None else now
        if now - since >= UNKNOWN_LIMIT:
            excluded.setdefault(active, {"at": now, "why": "unknown"})
    st["unknown_since"] = {active: since} if since is not None else {}

    def released(i, e):
        if i not in by_id or now - e["at"] >= EXCLUDE_FOR:
            return True
        a = by_id[i]
        return _read_after(a, e["at"]) or (e.get("why") == "unknown" and _known(a) and not a.get("usage_at"))

    st["excluded"] = {i: e for i, e in excluded.items() if not released(i, e)}


# ---- 세션 ----
def collect_sessions(controller=None):
    """보드와 같은 출처(work.sh)의 세션 항목에 호스트 참조(host_ref)와 본문 질문(ask)을 붙인다."""
    path = os.environ.get("HM_ACCOUNT_SWITCH_SESSIONS_FILE")
    if path:
        items = _read_json(path) or []
    else:
        try:
            out = subprocess.run([hplatform.bash(), os.path.join(DIR, "work.sh")], capture_output=True, text=True, timeout=90)
            items = json.loads(out.stdout or "[]")
        except (OSError, subprocess.SubprocessError, ValueError):
            return []
        if not isinstance(items, list):
            return []
        if controller:
            controller.annotate(items)
    items = [i for i in items if isinstance(i, dict)]
    for i in items:
        if i.get("state") == "done" and i.get("live") and "ask" not in i:
            ask = asks.pending_ask(i.get("reply_tail"))
            if ask:
                i["state"], i["ask"] = "needs_human", ask
    return items


def _real(p):
    try:
        return os.path.realpath(p)
    except (OSError, TypeError):
        return None


def _agents_once(env):
    """`claude agents --json` 한 번 → 항목 배열 또는 None(명령 없음·exit≠0·JSON 아님·배열 아님)."""
    try:
        out = subprocess.run(["claude", "agents", "--json"], capture_output=True, text=True, timeout=AGENTS_TIMEOUT, env=env)
    except (OSError, subprocess.SubprocessError):
        return None
    if out.returncode != 0:
        return None
    try:
        data = json.loads(out.stdout or "")
    except ValueError:
        return None
    return [a for a in data if isinstance(a, dict)] if isinstance(data, list) else None


def busy_agents(homes, default_home=None):
    """턴이 도는 Claude 세션(`claude agents --json`의 status=="busy") 목록. 세션 호스트와 무관하다.

    기본 환경(상속한 CLAUDE_CONFIG_DIR)으로 한 번, 관리 대상 계정 폴더마다 한 번씩 부르고 같은 폴더는 한 번만 부른다.
    default_home은 기본 환경의 claude가 실제로 쓰는 폴더(자체 계정 제공자의 PATH shim이 넣는 현재 계정 폴더)다.
    모든 호출이 실패하면 None — 부른 쪽이 보드 세션 상태(close_level)로 되돌아간다."""
    default = os.environ.get("CLAUDE_CONFIG_DIR") or default_home or os.path.expanduser("~/.claude")
    seen, ok, busy, keys = set(), False, [], set()
    for home in [None, *homes]:
        if home is not None and not os.path.isdir(home):
            continue
        key = _real(home or default)
        if key in seen:
            continue
        seen.add(key)
        env = dict(os.environ)
        if home is not None:
            env["CLAUDE_CONFIG_DIR"] = home
        got = _agents_once(env)
        if got is None:
            continue
        ok = True
        for a in got:
            if a.get("status") != "busy":
                continue
            k = (a.get("sessionId"), a.get("pid"))
            if k not in keys or k == (None, None):
                keys.add(k)
                busy.append(a)
    return busy if ok else None


def _pinned_reason(item, managed_homes, other_homes):
    cfg_dir = _real(item.get("config_dir")) if item.get("config_dir") else None
    if cfg_dir and (cfg_dir in other_homes or ("/claude-profiles/" in cfg_dir and cfg_dir not in managed_homes)):
        return "다른 계정으로 고정된 세션"
    return None


def resume_skip_reason(item, managed_homes, other_homes, controller):
    """재개를 보내지 않을 이유, 보내도 되면 None."""
    pinned = _pinned_reason(item, managed_homes, other_homes)
    if pinned:
        return pinned
    level = session_state.close_level(item)
    if level == "busy":
        return "작업 중인 세션"
    if level in ("waiting", "ask"):
        return "선택 대화상자·답을 기다리는 세션"
    draft = controller.draft(item["host_ref"])
    if draft is None:
        return "입력 줄을 읽지 못함"
    if draft:
        return "입력창에 쓰던 글이 있는 세션"
    return None


def _pins(accounts, d):
    """켜진 폴더별 계정 고정(#913) 중 계정 폴더까지 풀린 규칙. 설정이 없거나 꺼져 있으면 []."""
    import account_pin  # account_pin이 이 모듈을 가져오므로 순환을 피해 여기서 가져온다
    cfg = account_pin.load(d)
    if not cfg["enabled"]:
        return []
    return [r for r in account_pin.resolve(cfg, accounts) if r["status"] == "ok"]


def pinned_reason(item, pins):
    """세션 cwd가 단일 계정 고정 규칙에 걸리고 config_dir가 그 규칙의 계정 폴더면 재개하지 않을 이유, 아니면 None.
    묶음 규칙(#1054)의 home은 전환된 활성 계정이라 그 폴더 세션은 전환으로 끊긴 세션이므로 제외하지 않는다(#1322)."""
    if not pins or not item.get("config_dir"):
        return None
    import account_pin
    rule = account_pin.match(pins, account_pin.candidates(item.get("cwd")))
    if rule and "accounts" not in rule and _real(item["config_dir"]) == rule["home"]:
        return "폴더에 고정된 계정 세션"
    return None


def _busy(sessions):
    return [i for i in sessions if i.get("live") and session_state.close_level(i) == "busy"]


def _resumable(item, controller):
    """재개 문구를 타이핑할 수 있는 세션. 헤드리스(`claude -p`) 러너 세션은 입력창이 없어 뺀다(#1237)."""
    return (item.get("kind") == "agent" and item.get("live") and not item.get("headless")
            and controller.valid_ref(item.get("host_ref")))


def _target_items(sessions, controller, agents):
    """select 직전에 턴이 돌던 agent 세션 — 전환으로 끊길 세션이다.
    보드 세션 상태가 busy인 세션과, `claude agents`의 busy 항목과 pid 또는 session id가 맞는 세션의 합집합."""
    if not controller:
        return []
    pids = {a.get("pid") for a in agents or [] if a.get("pid")}
    sids = {a.get("sessionId") for a in agents or [] if a.get("sessionId")}
    return [i for i in sessions if _resumable(i, controller) and (
        session_state.close_level(i) == "busy" or (i.get("pid") and i.get("pid") in pids)
        or (i.get("sid") and i.get("sid") in sids))]


def resume_targets(sessions, controller, agents=None):
    """전환으로 끊길 세션의 호스트 참조."""
    return sorted({i["host_ref"] for i in _target_items(sessions, controller, agents)})


def resume_target_sids(sessions, controller, agents=None):
    """전환으로 끊길 세션의 {호스트 참조: session id}. sid가 없는 세션은 넣지 않는다 — 호스트가 세션을 새 참조로 다시 띄워도
    sid는 같으므로 resume()이 이 값으로 같은 세션을 다시 찾는다(#1237)."""
    return {i["host_ref"]: i["sid"] for i in _target_items(sessions, controller, agents)
            if isinstance(i.get("sid"), str) and i["sid"]}


def _managed(cfg, accounts):
    return [a for a in (find_account(accounts, n) for n in [cfg.get("primary"), *(cfg.get("secondaries") or [])]) if a]


def _same_org(rs):
    a, b = rs.get("from_org"), rs.get("to_org")
    return isinstance(a, str) and bool(a) and a == b


def _through_dialog(controller, ref, rs, resend=True):
    """확인 창이 뜬 세션 — 같은 조직이면 '복사 후 계속'을 고르고 재개를 다시 보낸다. 보냈으면 None, 아니면 사유(#919).
    조직이 다르거나 모르면 키를 하나도 보내지 않는다. resend=False(다시 띄우기, #1274)면 창만 넘기고 재개 문구는 보내지 않는다."""
    if not _same_org(rs):
        return WHY_OTHER_ORG
    if not controller.accept_account_copy(ref):
        return WHY_DIALOG_FAILED
    if not resend:
        return None
    if not controller.send_resume(ref, RESUME_TEXT):
        return "보내지 못함"
    if controller.dialog_after_send(ref):
        return WHY_DIALOG_FAILED
    return None


def _try_resume(item, ref, rs, managed_homes, other_homes, controller):
    """세션 하나에 재개를 보낸다. 보냈으면 None, 아니면 사유. 확인 창은 busy·입력 줄 검사보다 먼저 본다 —
    창의 메뉴 커서를 입력 줄로 읽거나 창에 Enter를 보내면 기본 항목(Exit)이 골라진다."""
    why = _pinned_reason(item, managed_homes, other_homes)
    if why:
        return why
    if controller.account_dialog(ref):
        return _through_dialog(controller, ref, rs)
    why = resume_skip_reason(item, managed_homes, other_homes, controller)
    if why:
        return why
    if not controller.send_resume(ref, RESUME_TEXT):
        return "보내지 못함"
    if controller.dialog_after_send(ref):
        return _through_dialog(controller, ref, rs)
    return None


def resume(cfg, st, controller, accounts, sessions, d, now):
    sid = st.get("switch_id")
    at = st.get("last_switch_at")
    if not sid or not isinstance(at, (int, float)) or now - at > RESUME_WINDOW:
        return
    rs = st.get("resume")
    if not isinstance(rs, dict) or rs.get("switch_id") != sid or not isinstance(rs.get("targets"), list):
        return
    rs.setdefault("sent", [])
    rs.setdefault("skipped", {})
    managed_homes = {_real(a["home"]) for a in _managed(cfg, accounts) if a.get("home")}
    other_homes = {_real(a["home"]) for a in accounts if a.get("home")} - managed_homes
    pins = _pins(accounts, d)
    target_sids = rs.get("target_sids") if isinstance(rs.get("target_sids"), dict) else {}
    by_sid = {v: k for k, v in target_sids.items() if k in rs["targets"] and isinstance(v, str) and v}
    seen = set()
    for item in sessions:
        if not _resumable(item, controller):
            continue
        new = item["host_ref"]
        # 호스트가 세션을 새 참조로 다시 띄웠으면 sid로 옛 대상을 찾는다. sent·skipped 키는 옛 대상 참조로 둬 중복 전송을 막는다(#1237).
        ref = new if new in rs["targets"] else by_sid.get(item.get("sid"), new)
        seen.add(ref)
        if ref not in rs["targets"] or ref in rs["sent"]:
            continue
        where = {"terminal": new, **({"from_terminal": ref} if ref != new else {})}
        why = pinned_reason(item, pins) or _try_resume(item, new, rs, managed_homes, other_homes, controller)
        if why is None:
            rs["sent"].append(ref)
            rs["skipped"].pop(ref, None)
            record({"kind": "resume", "switch_id": sid, **where}, d)
        elif rs["skipped"].get(ref) != why:
            rs["skipped"][ref] = why
            record({"kind": "resume_skip", "switch_id": sid, **where, "reason": why}, d)
    # 호스트가 세션을 다시 띄우며 참조가 바뀌었거나 세션이 사라진 대상 — 조용히 넘기지 않고 전환마다 한 번 남긴다(#818).
    for ref in rs["targets"]:
        if ref not in seen and ref not in rs["sent"] and ref not in rs["skipped"]:
            rs["skipped"][ref] = "세션을 찾지 못함"
            record({"kind": "resume_skip", "switch_id": sid, "terminal": ref, "reason": "세션을 찾지 못함"}, d)
    st["resume"] = rs


def _home_account(home, accounts):
    return next((a for a in accounts if a.get("home") and _real(a["home"]) == home), None)


def _relaunch_home(item, accounts, active, active_home, d):
    """다시 띄울 계정 폴더(실경로): cwd가 켜진 고정 규칙에 걸리면 shim이 고르는 계정, 없으면 활성 계정. 규칙의 계정을 쓸 수 없으면 None."""
    grp = None
    if item.get("cwd"):
        try:
            import account_pin
            grp = account_pin.group_homes([item["cwd"]], accounts, active, d)
        except Exception:  # 고정 규칙을 읽지 못하면 활성 계정으로 본다 — shim도 규칙 없이 돈다
            grp = None
    if grp is None:
        return active_home
    chosen = next((g for g in grp if g.get("chosen") and g.get("home")), None)
    return _real(chosen["home"]) if chosen else None


def _relaunch_one(item, home, ctx):
    """세션 하나를 다시 띄운다. ("relaunch", None) | ("relaunch_failed", 사유) | ("relaunch_skip", 사유)."""
    controller, accounts = ctx["controller"], ctx["accounts"]
    ref = item["host_ref"]
    why = pinned_reason(item, ctx["pins"]) or _pinned_reason(item, ctx["managed_homes"], ctx["other_homes"])
    if why:
        return "relaunch_skip", why
    expect = _relaunch_home(item, accounts, ctx["active"], ctx["active_home"], ctx["d"])
    if not expect:
        return "relaunch_skip", "폴더 고정 규칙의 계정을 쓸 수 없음"
    frm, to = _home_account(home, accounts), _home_account(expect, accounts)
    rs = {"from_org": frm.get("org") if frm else None, "to_org": to.get("org") if to else None}
    # 확인 창은 busy·입력 줄 검사보다 먼저 본다 — 창의 메뉴 커서를 입력 줄로 읽으면 안 된다(_try_resume과 같은 순서).
    if controller.account_dialog(ref):
        why = _through_dialog(controller, ref, rs, resend=False)
        if why:
            return "relaunch_skip", why
    why = resume_skip_reason(item, ctx["managed_homes"], ctx["other_homes"], controller)
    if why:
        return "relaunch_skip", why
    args = controller.launch_args(item)
    if args is None:
        return "relaunch_skip", "실행 인자를 읽지 못함"
    wait = _relaunch_wait()
    if not controller.relaunch(ref, item, expect, args, wait=wait):
        return "relaunch_failed", "이전 세션을 끝내지 못해 다시 띄우지 않음"
    if controller.dialog_after_send(ref):
        why = _through_dialog(controller, ref, rs, resend=False)
        if why:
            return "relaunch_failed", why
    deadline = time.time() + wait
    while True:
        new = next((i for i in collect_sessions(controller) if i.get("host_ref") == ref
                    and i.get("pid") and i.get("pid") != item.get("pid")), None)
        if new or time.time() >= deadline:
            break
        time.sleep(1)
    if not new:
        return "relaunch_failed", "다시 띄운 세션을 찾지 못함"
    got = _real(new["config_dir"]) if new.get("config_dir") else None
    if got != expect:
        return "relaunch_failed", "다시 띄운 세션이 다른 계정 폴더로 뜸"
    return "relaunch", None


def relaunch(cfg, st, host, controller, accounts, active, sessions, d, skip_refs=()):
    """자동 전환 뒤 옛 관리 계정 폴더로 쉬는 대화형 세션을 새 계정 폴더로 다시 띄운다(#1274). 전환을 고른 실행에서는 부르지 않는다.
    sessions가 None이면 필요할 때 읽는다. skip_refs는 이번 실행에 재개를 보낸 세션 — 막 턴을 시작했으므로 끄지 않는다."""
    rl = st.get("relaunch")
    if not isinstance(rl, dict) or not rl.get("switch_id") or rl["switch_id"] != st.get("switch_id") or not _relaunch_on(d):
        return
    sw = rl["switch_id"]
    done = rl["done"] if isinstance(rl.get("done"), list) else []
    skipped = rl["skipped"] if isinstance(rl.get("skipped"), dict) else {}
    rl.update({"done": done, "skipped": skipped})
    st["relaunch"] = rl
    if not controller or not host.can("relaunch"):
        if not rl.get("unsupported"):
            rl["unsupported"] = True
            record({"kind": "relaunch_skip", "switch_id": sw, "reason": WHY_UNSUPPORTED}, d)
        return
    managed_homes = {_real(a["home"]) for a in _managed(cfg, accounts) if a.get("home")}
    cur = next((a for a in accounts if a["id"] == active), None)
    active_home = _real(cur["home"]) if cur and cur.get("home") else None
    if not active_home:
        return
    ctx = {"controller": controller, "accounts": accounts, "active": active, "active_home": active_home, "d": d,
           "managed_homes": managed_homes, "other_homes": {_real(a["home"]) for a in accounts if a.get("home")} - managed_homes,
           "pins": _pins(accounts, d)}
    for item in collect_sessions(controller) if sessions is None else sessions:
        if not _resumable(item, controller) or item["host_ref"] in skip_refs:
            continue
        home = _real(item["config_dir"]) if item.get("config_dir") else None
        if not home or home not in managed_homes or home == active_home:
            continue  # 기본 폴더·관리 대상이 아닌 계정·이미 활성 계정 — 기록 없이 둔다
        sid = item.get("sid") if isinstance(item.get("sid"), str) and item.get("sid") else None
        key = sid or item["host_ref"]
        if key in done:
            continue
        kind, why = ("relaunch_skip", "세션 id를 모름") if not sid else _relaunch_one(item, home, ctx)
        entry = {"kind": kind, "switch_id": sw, "terminal": item["host_ref"]}
        if kind == "relaunch_skip":
            seen = skipped.get(key) if isinstance(skipped.get(key), list) else []
            if why not in seen:
                skipped[key] = seen + [why]
                record({**entry, "reason": why}, d)
            continue
        done.append(key)
        skipped.pop(key, None)
        record({**entry, **({"reason": why} if why else {})}, d)


def note_missing(cfg, accounts, st, d):
    """찾지 못한 저장 계정을 이력에 남긴다 — 같은 목록이면 실행마다 되풀이하지 않는다."""
    names = [n for n in [cfg.get("primary"), *(cfg.get("secondaries") or [])] if n and not find_account(accounts, n)]
    shown = sorted(display(n) for n in names)
    if shown != st.get("missing", []):
        for n in shown:
            if n not in st.get("missing", []):
                record({"kind": "skip", "account": n, "reason": "계정을 찾지 못함"}, d)
        st["missing"] = shown


def _active_settings(d):
    """켜져 있고 올바른 설정, 아니면 None."""
    cfg = load_settings(d)
    if not cfg or cfg.get("enabled") is not True or not cfg.get("primary"):
        return None
    cfg, err = validate(cfg)
    return None if err else cfg


def run(now=None, host=None, limit=None):
    """정기 실행 한 번. limit({home, at, evidence})이 있으면 한도 오류로 부른 즉시 실행이라 앞 실행이 끝나길 기다린 뒤 판단한다(#1239)."""
    d = data_dir()
    if not _active_settings(d):
        return 0
    host = host or account_host.detect()
    if not host or not host.provider or not host.can("usage") or not host.can("select"):
        return 0
    lock = _lock(d, wait=LIMIT_LOCK_WAIT if limit else 0.0)
    if not lock:
        return 0
    try:
        cfg = _active_settings(d)  # 잠금을 기다리는 동안 바뀌었을 수 있다
        if not cfg:
            return 0
        return _run_locked(cfg, host, d, now if now is not None else time.time(), limit)
    finally:
        lock.close()


def _lock(d, wait=0.0):
    """실행기·끄기 되돌림이 함께 쓰는 잠금. wait초 안에 못 잡으면 None."""
    os.makedirs(state_dir(d), exist_ok=True)
    lock = open(os.path.join(state_dir(d), "lock"), "w")
    deadline = time.time() + wait
    while True:
        try:
            hplatform.lock(lock, blocking=False)
            return lock
        except OSError:
            if time.time() >= deadline:
                lock.close()
                return None
            time.sleep(0.2)


def note_manual(accounts, active, st, d, now):
    """지난 실행의 활성 계정(active_seen)과 지금이 다르면 사람이 직접 바꾼 것 — 최소 유지 시간을 이 시각부터 잰다(#819 규칙 3).
    실행기의 select는 곧바로 active_seen을 옮기므로 여기에 걸리지 않는다. 첫 실행(active_seen 없음)은 기록만 한다. 재개는 보내지 않는다.
    직접 전환이면 {"prev": 이전 계정(없으면 None), "to": 새 계정(없으면 None)}을, 아니면 None을 돌려준다(#947 감시)."""
    seen = st.get("active_seen")
    manual = None
    if isinstance(active, str) and isinstance(seen, str) and active != seen:
        st["manual_switch_at"] = now
        acct = next((a for a in accounts if a["id"] == active), None)
        record({"kind": "manual", "to": display(acct["name"], acct) if acct else None}, d)
        manual = {"prev": next((a for a in accounts if a["id"] == seen), None), "to": acct}
    if isinstance(active, str):
        st["active_seen"] = active
    return manual


def note_pin_outside(pin_rows, accounts, active, manual, d):
    """직접 전환으로 활성 계정이 켜진 묶음 규칙(#1054) 밖이 되면 manual 다음 줄에 pin_outside를 남긴다. outside.json은 account_pin이 쓰고 지운다."""
    try:
        import account_pin
        to = account_pin.note_active(pin_rows, accounts, active, manual, d)
    except Exception:  # 안내 파일을 쓰지 못해도 전환은 이어 간다
        return
    if to is not None:
        record({"kind": "pin_outside", "to": to or None}, d)


def _stale_seconds(cfg):
    return (_int_in((cfg or {}).get("stale_after_minutes"), *STALE_MINUTES) or DEFAULT_STALE_MINUTES) * 60


def _take_limit(limit, accounts, active, st, host):
    """한도 오류가 지금 활성 계정의 것이면 True, 다른 계정의 것이거나 오류 뒤(직전 포함) 이미 옮겼으면 False.
    사용량 한도 문구가 있던 오류(evidence)는 limit_hits에 남겨, 캐시된 사용량이 낮아도 이 계정을 한도 도달로 보게 한다."""
    acct, guessed = _account_of(limit["home"], accounts, active, host)
    if acct is None or acct != active:
        return False
    if guessed and st.get("active_seen") not in (None, active):
        return False  # 기본 폴더 세션인데 그 사이 사람이 계정을 바꿨다 — 어느 계정의 오류인지 알 수 없다
    moved = _mark(st, "last_select_at", *(("manual_switch_at",) if guessed else ()))
    if moved is not None and moved > limit["at"] - LIMIT_RECENT:
        return False
    if limit["evidence"]:
        cur = next(a for a in accounts if a["id"] == active)
        reset = _ts(cur.get("usage_5h_resets_at"))
        st["limit_hits"] = {**_entries(st, "limit_hits"),
                            active: {"at": limit["at"], "resets_at": reset if reset is not None and reset > limit["at"] else None}}
    return True


def _begin_manual(cfg, host, st, manual, now):
    """직접 전환 후속 처리의 상태를 만든다: 새 switch_id·watch_since·재개 대상 없는 resume. 확인 창 감시를 띄울 것이면 True.
    Orca가 세션을 다시 띄우므로 재개 문구는 없다(targets 빈 목록). last_switch_at은 그대로 둔다(#947)."""
    controller = host.controller if host.can("resume") else None
    if not (manual and cfg["resume"] and controller and _watches_dialogs(controller)):
        return False
    prev, to = manual["prev"], manual["to"]
    st.update({"switch_id": uuid.uuid4().hex[:12], "watch_since": now})
    st["resume"] = {"switch_id": st["switch_id"], "targets": [], "sent": [], "skipped": {},
                    "from_org": prev.get("org") if prev else None, "to_org": to.get("org") if to else None}
    return True


def _spawn_followups(cfg, host, listing, st, d, watch, moved, to):
    """전환 뒤 분리 프로세스: 확인 창 감시(watch)와 위임 세션 옮기기(moved, 새 계정 to). save_state 뒤에 부른다."""
    if watch and not account_dialog.is_on(host, listing):
        spawn_owner_watch(st["switch_id"], d)
    if moved:
        spawn_bg_move(moved, to.get("home") if to else None, _bg_homes(cfg, listing["accounts"], host), d)


def _run_locked(cfg, host, d, now, limit=None):
    st = load_state(d)
    listing = host.provider.list(stale_after=_stale_seconds(cfg))
    if listing is None:
        return 0
    accounts, active = listing["accounts"], listing["active"]
    if limit and not _take_limit(limit, accounts, active, st, host):
        return 0
    fill_notice(host, listing, d)
    pin_rows = []
    try:
        import account_pin
        pin_rows = account_pin.refresh_cache(accounts, d, active)
    except Exception:  # 고정 캐시를 쓰지 못해도 전환은 이어 간다
        pass
    controller = host.controller if host.can("resume") else None
    note_missing(cfg, accounts, st, d)
    manual = note_manual(accounts, active, st, d, now)
    if manual:
        st.pop("relaunch", None)  # 직접 전환은 Orca가 세션을 다시 띄운다(#947) — 다시 띄우기 대상이 아니다(#1274)
    note_pin_outside(pin_rows, accounts, active, manual, d)
    primary = find_account(accounts, cfg.get("primary"))
    if primary and _known(primary) and _reset_5h(primary) is not None:
        st["primary_resets_at"] = _reset_5h(primary)
    observe(cfg, accounts, active, st, host, d, now)
    target, why = decide(cfg, accounts, active, st, now)
    switched, failed = False, None
    if target:
        sessions, agents = [], None
        # 한도 오류가 확인된 계정의 턴은 진행할 수 없으므로 끝나길 기다리지 않는다(#1239).
        defer = cfg["defer_when_busy"] and active not in st["limit_hits"]
        if defer or cfg["resume"]:
            sessions = collect_sessions(controller)
            agents = busy_agents([a["home"] for a in _managed(cfg, accounts) if a.get("home")],
                                 getattr(host.provider, "default_home", lambda: None)())
        n_busy = len(agents) if agents is not None else len(_busy(sessions))
        if defer and n_busy:
            since = st.get("defer_since")
            if not isinstance(since, (int, float)):
                st["defer_since"] = since = now
                record({"kind": "defer", "to": display(target["name"], target), "reason": f"작업 중인 세션 {n_busy}개"}, d)
            if now - since < DEFER_LIMIT:
                watch = _begin_manual(cfg, host, st, manual, now)
                save_state(st, d)
                if manual:
                    _spawn_followups(cfg, host, listing, st, d, watch, st["switch_id"] if watch else uuid.uuid4().hex[:12], manual["to"])
                return 0
        cur = next((a for a in accounts if a["id"] == active), None)
        switch_id = uuid.uuid4().hex[:12]
        rs = {"switch_id": switch_id, "targets": resume_targets(sessions, controller, agents),
              "target_sids": resume_target_sids(sessions, controller, agents), "sent": [], "skipped": {},
              "from_org": cur.get("org") if cur else None, "to_org": target.get("org")}
        if host.provider.select(target["id"]):
            switched = True
            st.update({"last_switch_at": now, "last_select_at": time.time(), "watch_since": now, "switch_id": switch_id, "defer_since": None,
                       "active_seen": target["id"], "resume": rs, "no_target": None,
                       "relaunch": {"switch_id": switch_id, "done": [], "skipped": {}, "unsupported": False}})
            if primary and target["id"] == primary["id"]:
                st["primary_resets_at"] = None
            save_state(st, d)  # 선택한 사실을 다른 기록보다 먼저 남긴다 — 뒤의 오류로 잃으면 다음 실행이 직접 전환으로 본다(#1239)
            try:  # 묶음 규칙(#1054)은 새 활성 계정 기준으로 다시 푼다
                import account_pin
                account_pin.refresh_cache(accounts, d, target["id"])
            except Exception:
                pass
            try:
                record({"kind": "switch", "switch_id": switch_id, "from": display(cur["name"], cur) if cur else None,
                        "to": display(target["name"], target), "reason": why,
                        "from_usage": _usage_note(cur), "to_usage": _usage_note(target)}, d)
            except Exception as e:  # 감시·옮기기는 띄운 뒤 다시 올린다
                failed = e
        else:
            record({"kind": "skip", "to": display(target["name"], target), "reason": "계정 선택 실패",
                    "from_usage": _usage_note(cur), "candidates": _candidates_note(cfg, accounts, active)}, d)
    else:
        st["defer_since"] = None
        if why in NO_TARGET:
            key = f"{active}|{why}"
            if st.get("no_target") != key:
                cur = next((a for a in accounts if a["id"] == active), None)
                record({"kind": "skip", "reason": why, "from_usage": _usage_note(cur),
                        "candidates": _candidates_note(cfg, accounts, active)}, d)
                st["no_target"] = key
        elif why != "최소 유지 시간 안":
            st["no_target"] = None
    if switched:
        watch = cfg["resume"] and controller and _watches_dialogs(controller)
        _spawn_followups(cfg, host, listing, st, d, watch, st["switch_id"], target)
        if failed:
            raise failed
        return 0
    watch = _begin_manual(cfg, host, st, manual, now)
    sessions, resumed = None, set()
    if cfg["resume"] and controller and st.get("switch_id"):
        sessions = collect_sessions(controller)
        before = set((st.get("resume") or {}).get("sent") or [])
        resume(cfg, st, controller, accounts, sessions, d, now)
        resumed = set((st.get("resume") or {}).get("sent") or []) - before
        # 재개는 옛 참조를 키로 남기므로(#1237) 같은 sid로 다시 뜬 세션의 새 참조도 뺀다
        sids = (st.get("resume") or {}).get("target_sids") or {}
        resumed |= {i.get("host_ref") for i in sessions if i.get("sid") and i.get("sid") in {sids.get(r) for r in resumed}}
    relaunch(cfg, st, host, host.controller, accounts, active, sessions, d, resumed)
    save_state(st, d)
    if manual:
        _spawn_followups(cfg, host, listing, st, d, watch, st["switch_id"] if watch else uuid.uuid4().hex[:12], manual["to"])
    return 0


def fill_notice(host, listing, d=None):
    """권유 창 키 채우기(#1103). 실패는 stderr(LaunchAgent 로그)에만 남기고 전환은 이어 간다."""
    if not account_notice.auto_enabled(d):
        return
    try:
        account_notice.apply(True, host, listing)
    except account_notice.NoticeError as e:
        print(f"권유 창 키를 넣지 못했습니다: {e}", file=sys.stderr)
    except Exception as e:  # 플래그 실패가 전환을 막지 않게 한다
        print(f"권유 창 키를 넣지 못했습니다({account_notice.claude_json_path()} 등): {e}", file=sys.stderr)


def _toggle_on(key, d=None):
    """<데이터 폴더>/config의 key(마지막 줄, hm_load_config와 같은 규칙) > 환경변수 > 기본 켬.
    LaunchAgent는 config를 환경에 싣지 않으므로 직접 읽는다. 0이면 끔."""
    val = None
    try:
        with open(os.path.join(d or data_dir(), "config"), encoding="utf-8") as f:
            for line in f:
                m = re.match(r"^\s*(?:export\s+)?" + re.escape(key) + r"=[\"']?([^\"'\s#]*)", line)
                if m:
                    val = m.group(1)
    except OSError:
        pass
    if val is None:
        val = os.environ.get(key)
    return val != "0"


def _move_bg_on(d=None):
    """HM_ACCOUNT_SWITCH_MOVE_BG(#1055)."""
    return _toggle_on("HM_ACCOUNT_SWITCH_MOVE_BG", d)


def _relaunch_on(d=None):
    """HM_ACCOUNT_SWITCH_RELAUNCH(#1274)."""
    return _toggle_on("HM_ACCOUNT_SWITCH_RELAUNCH", d)


def _relaunch_wait():
    v = _int_in(os.environ.get("HM_ACCOUNT_SWITCH_RELAUNCH_WAIT"), 0, 600)
    return RELAUNCH_WAIT if v is None else v


def _bg_homes(cfg, accounts, host):
    """옮길 bg 세션을 찾을 폴더: 관리 대상 계정 폴더와 기본 환경 폴더(busy_agents와 같은 범위)."""
    default = (os.environ.get("CLAUDE_CONFIG_DIR") or getattr(host.provider, "default_home", lambda: None)()
               or os.path.expanduser("~/.claude"))
    return [a["home"] for a in _managed(cfg, accounts) if a.get("home")] + [default]


def spawn_bg_move(switch_id, current_home, homes=(), d=None):
    """전환 뒤 다른 계정에 남은 `--bg` 위임 세션 옮기기(account_bg_move.py, #1055)를 분리된 프로세스로 띄운다. 러너 stop이 러너 종료를
    기다리므로 실행기 잠금을 잡고 있지 않게 한다. HM_ACCOUNT_SWITCH_MOVE_BG=0이면 띄우지 않는다. 현재 계정 폴더를 모르면 띄우지 않는다.
    HM_ACCOUNT_BG_MOVE_SPAWN_LOG(테스트)가 있으면 띄우지 않고 {switch_id, home, from} 한 줄만 기록한다."""
    if not _move_bg_on(d) or not current_home:
        return
    log = os.environ.get("HM_ACCOUNT_BG_MOVE_SPAWN_LOG")
    try:
        if log:
            with open(log, "a", encoding="utf-8") as f:
                f.write(json.dumps({"switch_id": switch_id, "home": current_home, "from": list(homes)}, ensure_ascii=False) + "\n")
            return
        args = [sys.executable, os.path.join(DIR, "account_bg_move.py"), "--switch-id", switch_id, "--home", current_home]
        for h in homes:
            args += ["--from", h]
        subprocess.Popen(args, **hplatform.detach_kwargs(), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, close_fds=True)
    except (OSError, ValueError):
        pass


def _watches_dialogs(controller):
    return type(controller).dialog_refs is not account_host.SessionController.dialog_refs


def spawn_owner_watch(switch_id, d=None):
    """전환 뒤 쉬던 세션의 확인 창 감시(account_owner_watch.py, #934)를 분리된 프로세스로 띄운다. state.json을 쓴 뒤에 부른다 —
    감시가 새 switch_id를 읽는다. 띄우지 못해도 전환은 막지 않는다. HM_ACCOUNT_OWNER_WATCH_SPAWN_LOG(테스트)가 있으면 띄우지 않고 기록만 한다."""
    log = os.environ.get("HM_ACCOUNT_OWNER_WATCH_SPAWN_LOG")
    try:
        if log:
            with open(log, "a", encoding="utf-8") as f:
                f.write(switch_id + "\n")
            return
        subprocess.Popen([sys.executable, os.path.join(DIR, "account_owner_watch.py"), "--switch-id", switch_id],
                         **hplatform.detach_kwargs(), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, close_fds=True)
    except (OSError, ValueError):
        pass


def revert_on_disable(prev_cfg, new_cfg, host, d=None):
    """보드에서 자동 전환을 켬 → 끔으로 저장한 직후(#819 규칙 6): 지금 계정이 설정된 보조 계정이면 기본 계정으로 되돌린다.
    기본 계정은 새 설정의 primary, 비면 이전 설정의 것. 재로그인이 필요하거나 찾지 못하거나 선택에 실패하면 그대로 둔다.
    전환 id·재개는 만들지 않는다. {reverted, message} — message가 None이면 알릴 것이 없다."""
    prev_cfg, new_cfg = prev_cfg if isinstance(prev_cfg, dict) else {}, new_cfg if isinstance(new_cfg, dict) else {}
    if prev_cfg.get("enabled") is not True or new_cfg.get("enabled") is not False:
        return {"reverted": False, "message": None}
    if not host or not host.provider or not host.can("usage") or not host.can("select"):
        return {"reverted": False, "message": None}
    lock = _lock(d, wait=5)
    if not lock:
        return {"reverted": False, "message": "자동 전환 실행기가 도는 중이라 기본 계정으로 되돌리지 않았습니다. 필요하면 직접 바꾸십시오."}
    try:
        listing = host.provider.list()
        if listing is None:
            return {"reverted": False, "message": "계정 목록을 읽지 못해 지금 계정을 그대로 둡니다."}
        accounts, active = listing["accounts"], listing["active"]
        names = [*(new_cfg.get("secondaries") or []), *(prev_cfg.get("secondaries") or [])]
        if not any(a and a["id"] == active for a in (find_account(accounts, n) for n in names)):
            return {"reverted": False, "message": None}
        primary = find_account(accounts, new_cfg.get("primary") or prev_cfg.get("primary"))
        if not primary or primary["id"] == active:
            return {"reverted": False, "message": None if primary else "기본 계정을 찾지 못해 지금 계정을 그대로 둡니다."}
        if primary["needs_sign_in"]:
            return {"reverted": False, "message": "기본 계정에 다시 로그인해야 해서 지금 계정을 그대로 둡니다."}
        if not host.provider.select(primary["id"]):
            return {"reverted": False, "message": "기본 계정으로 되돌리지 못해 지금 계정을 그대로 둡니다."}
        cur = next((a for a in accounts if a["id"] == active), None)
        st = load_state(d)
        st.update({"active_seen": primary["id"], "last_select_at": time.time()})
        save_state(st, d)
        record({"kind": "switch", "from": display(cur["name"], cur) if cur else None,
                "to": display(primary["name"], primary), "reason": "자동 전환을 꺼 기본 계정으로 되돌림"}, d)
        return {"reverted": True, "message": f"기본 계정({display(primary['name'], primary)})으로 되돌렸습니다."}
    finally:
        lock.close()


# ---- 보드가 쓰는 표시 ----
def view(d=None, host=_UNSET):
    """GET /settings/account-switch: 지원 여부·설정·계정(사용량·현재·재로그인 필요)·찾지 못한 계정·최근 이력 10건,
    state.resume_summary(이력 전체의 재개 성공 수·건너뜀 사유별 수, #1237),
    '다른 계정 세션' 확인 창 끄기 상태 dialog(#1046, 지원 호스트가 없으면 None). 아무 파일도 쓰지 않는다."""
    if host is _UNSET:
        host = account_host.detect()
    cfg = load_settings(d)
    out = {"ok": True, "account_switch": account_host.describe(host), "settings": cfg, "accounts": [],
           "accounts_error": None, "missing": [], "history": history(10, d), "select_unavailable": None, "dialog": None}
    st = load_state(d)
    out["state"] = {"last_switch_at": utc(st["last_switch_at"]) if isinstance(st.get("last_switch_at"), (int, float)) else None,
                    "defer_since": utc(st["defer_since"]) if isinstance(st.get("defer_since"), (int, float)) else None,
                    "resume_summary": resume_summary(d)}
    if host and host.provider and not host.can("select"):
        out["select_unavailable"] = getattr(host.provider, "select_unavailable", None)
    if not host or not host.provider or not host.can("usage"):
        if host and host.provider:
            out["dialog"] = _dialog_view(host)
        return out
    listing = host.provider.list()
    out["dialog"] = _dialog_view(host, listing)
    if listing is None:
        out["accounts_error"] = "계정 목록을 읽지 못했습니다."
        return out
    out["accounts"] = [{"name": a["name"], "email": a["email"], "label": a["label"], "usage": a["usage"],
                        "usage_estimated": a.get("usage_estimated") is True, "usage_at": a.get("usage_at"),
                        "needs_sign_in": a["needs_sign_in"], "active": a["id"] == listing["active"]}
                       for a in listing["accounts"]]
    if cfg:
        out["missing"] = [n for n in [cfg.get("primary"), *(cfg.get("secondaries") or [])]
                          if n and not find_account(listing["accounts"], n)]
    return out


def _dialog_view(host, listing=_UNSET):
    try:
        return account_dialog.view(host, listing)
    except Exception as e:  # 창 끄기 상태를 읽지 못해도 계정 화면은 그린다
        return {"state": "off", "files": [], "orgs": "unknown", "error": f"확인 창 설정을 읽지 못했습니다: {e}"}


def homes(d=None, host=_UNSET, pin_paths=None):
    """러너의 다음 계정 재시도(#781)가 읽는 계정 폴더 목록: account-switch.json의 primary → secondaries 순서로
    [{name, home, needs_sign_in, usage}]. 읽기만 한다 — 계정을 선택(select)하지 않고 상태·이력도 쓰지 않는다.
    pin_paths(저장소 경로들)가 켜진 고정 규칙에 걸리면 그 규칙의 계정만 낸다(account_pin.group_homes): 단일 규칙은 그 계정 하나,
    묶음 규칙은 구성원(묶음 순서), 쓸 수 없는 규칙은 []다(#1236). 지금 고른 계정에는 chosen: true를 붙인다.
    사용량 유효 시간(stale_after_minutes)을 넘긴 값은 usage: null이다 — 한도 휴지 판정이 낡은 값을 여유로 보지 않게 한다(#1239).
    설정이 없거나 호스트·계정 목록을 읽지 못하면 []."""
    cfg = load_settings(d)
    names = [n for n in [(cfg or {}).get("primary"), *((cfg or {}).get("secondaries") or [])] if isinstance(n, str) and n.strip()]
    if not names and not pin_paths:
        return []
    if host is _UNSET:
        host = account_host.detect()
    if not host or not host.provider or not host.can("usage"):
        return []
    listing = host.provider.list(stale_after=_stale_seconds(cfg))
    if listing is None:
        return []
    if pin_paths:
        import account_pin
        grp = account_pin.group_homes(pin_paths, listing["accounts"], listing["active"], d)
        if grp is not None:
            return grp
    out = []
    for n in names:
        a = find_account(listing["accounts"], n)
        if a:
            out.append({"name": a["name"], "home": a.get("home"), "needs_sign_in": a["needs_sign_in"], "usage": a["usage"]})
    return out


def dialog_main(args):
    """`dialog on|off|status` — 사용법 오류 2, 대상을 읽지 못하거나 깨진 파일이 있으면 1."""
    if len(args) != 1 or args[0] not in ("on", "off", "status"):
        return None
    if args[0] == "status":
        v = account_dialog.collect()
        print(json.dumps(account_dialog.public(v), ensure_ascii=False))
        return 1 if v["error"] else 0
    try:
        changed = account_dialog.apply(args[0] == "on")
    except account_dialog.DialogError as e:
        print(str(e), file=sys.stderr)
        return 1
    except OSError as e:
        print(f"settings.json을 쓰지 못했습니다: {e}", file=sys.stderr)
        return 1
    print(json.dumps({"changed": changed}, ensure_ascii=False))
    return 0


def notice_main(args):
    """`notice on|off|status` — 사용법 오류 2, 대상을 읽지 못하거나 깨진 파일·쓰기 실패가 있으면 1."""
    if len(args) != 1 or args[0] not in ("on", "off", "status"):
        return None
    if args[0] == "status":
        v = account_notice.collect()
        print(json.dumps(v, ensure_ascii=False))
        return 1 if v["error"] else 0
    try:
        changed = account_notice.apply(args[0] == "on")
    except account_notice.NoticeError as e:
        print(str(e), file=sys.stderr)
        if e.changed:
            print(json.dumps({"changed": e.changed}, ensure_ascii=False))
        return 1
    except OSError as e:
        print(f".claude.json을 쓰지 못했습니다: {e}", file=sys.stderr)
        return 1
    print(json.dumps({"changed": changed}, ensure_ascii=False))
    return 0


def limit_main(args):
    """`limit --home <계정 폴더> --at <epoch> [--evidence]` — 한도 오류 hook이 부르는 즉시 실행(#1239). home이 비면 기본 폴더의 세션이다."""
    evidence = args[4:] == ["--evidence"]
    if len(args) != (5 if evidence else 4) or args[0] != "--home" or args[2] != "--at" or not re.fullmatch(r"\d+", args[3]):
        return None
    return run(limit={"home": args[1], "at": int(args[3]), "evidence": evidence})


def main(argv):
    for name, fn in (("dialog", dialog_main), ("notice", notice_main), ("limit", limit_main)):
        if argv[:1] == [name]:
            rc = fn(argv[1:])
            if rc is not None:
                return rc
            argv = ["?"]
    if argv[:1] == ["detect"]:
        print(json.dumps(account_host.describe(), ensure_ascii=False))
        return 0
    if argv[:1] == ["homes"] and len(argv) % 2 == 1 and all(a == "--pin-path" for a in argv[1::2]):
        print(json.dumps(homes(pin_paths=argv[2::2]), ensure_ascii=False))
        return 0
    if argv:
        print("사용법: account_switch.py [detect|homes|dialog on|off|status|notice on|off|status] · homes [--pin-path <경로>]... · limit --home <계정 폴더> --at <epoch> [--evidence]", file=sys.stderr)
        return 2
    return run()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
