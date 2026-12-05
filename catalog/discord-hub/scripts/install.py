#!/usr/bin/env python3
"""Discord 허브를 이 컴퓨터에 설치·설정한다. 안내형 설정(SKILL.md)이 순서대로 부른다.

    install.py init                 # 데이터 폴더(700)와 config.json 예시(600)를 만든다. 있으면 그대로 둔다
    install.py invite <앱 ID>        # 서버 관리자에게 보낼 봇 초대 링크
    install.py token [--stdin]      # 클립보드(또는 stdin)의 봇 토큰을 키체인(macOS)·secrets.env(그 외)에 저장
    install.py guilds               # 봇이 들어간 서버: id<TAB>이름
    install.py channels <서버 ID>    # 그 서버의 글 채널: id<TAB>이름
    install.py show                 # 설정(webhook 주소 대신 설정 여부 true/false)
    install.py apply                # stdin 의 설정 JSON(webhook 없이)을 검증해 저장. 기존 webhook 은 지킨다
    install.py start | stop | status   # 상주 실행 등록·해제·상태 (macOS LaunchAgent, 그 외 OS 는 명령 안내)

에이전트는 config.json 을 직접 열지 않는다 — webhook 주소가 대화에 드러나지 않게 show·apply 만 쓴다.
어느 명령도 토큰과 webhook 주소를 출력하지 않는다. 토큰은 명령 인자(argv)에 싣지 않는다(ps 로 보인다).
셸이 아니라 Python 인 이유: CI 의 shellcheck 가 catalog/ 아래 셸을 보지 않는다.

테스트 이음매(env): HM_DISCORD_HUB_LAUNCHCTL(launchctl 명령), HM_LAUNCH_AGENTS_DIR(plist 폴더), 그 밖은 hublib 머리 참조.
종료 코드: 0 성공, 1 실패, 2 인자 오류.
"""
import copy
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True  # 설치 사본에 __pycache__ 가 생기면 setup.sh 가 "고친 사본"으로 보고 업데이트를 건너뛴다
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python3 -I 는 스크립트 폴더를 경로에 넣지 않는다

import hublib  # noqa: E402

HERE = Path(os.path.abspath(__file__)).parent
LABEL = "com.ai-harness.discord-hub"
INVITE_PERMISSIONS = "309774584912"
TOKEN_SHAPE = re.compile(r"[A-Za-z0-9._-]{8,}")
LOG_FILE = hublib.STATE_DIR / "hub.log"
PASS_ENV = ("HARNESS_METRICS_DIR", "DISCORD_HUB_CONFIG")  # 상주 실행이 같은 설정을 읽게 넘기는 경로(비밀 아님)


def fail(text, code=1):
    print(text, file=sys.stderr)
    return code


def cmd_init(_args):
    hublib.STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(str(hublib.STATE_DIR), 0o700)
    if hublib.CONFIG_FILE.exists():
        os.chmod(str(hublib.CONFIG_FILE), 0o600)
        print("설정이 이미 있음(그대로 둠): %s" % hublib.CONFIG_FILE)
        return 0
    shutil.copyfile(str(HERE.parent / "config.example.json"), str(hublib.CONFIG_FILE))
    os.chmod(str(hublib.CONFIG_FILE), 0o600)
    print("설정 예시를 만듦: %s" % hublib.CONFIG_FILE)
    return 0


def cmd_invite(args):
    if len(args) != 1 or not args[0].isdigit():
        return fail("앱 ID(숫자)를 준다: install.py invite <앱 ID>", 2)
    print("https://discord.com/oauth2/authorize?client_id=%s&scope=bot&permissions=%s" % (args[0], INVITE_PERMISSIONS))
    return 0


def save_token_keychain(tok):
    """security -i 에 명령을 stdin 으로 넘긴다 — 토큰이 argv 에 실리지 않는다."""
    line = "add-generic-password -U -s %s -a %s -w %s\n" % (hublib.KEYCHAIN_SERVICE, hublib.KEYCHAIN_ACCOUNT, tok)
    try:
        subprocess.run([hublib.security_command(), "-i"], input=line, capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise hublib.ConfigError("키체인 저장 실패: %s" % type(e).__name__)


def save_token_secrets(tok):
    """secrets.env(600)에 setup.sh 와 같은 형식(export KEY='값')으로 넣는다. 다른 줄은 그대로 둔다."""
    path = hublib.SECRETS_FILE
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        lines = []
    lines = [ln for ln in lines if not ln.startswith("export %s=" % hublib.TOKEN_ENV)]
    lines.append("export %s='%s'" % (hublib.TOKEN_ENV, tok))
    tmp = path.with_name(path.name + ".tmp")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    os.chmod(str(tmp), 0o600)
    os.replace(str(tmp), str(path))


def cmd_token(args):
    if args not in ([], ["--stdin"]):
        return fail("install.py token [--stdin]", 2)
    tok = sys.stdin.read().strip() if args else hublib.clipboard()
    if not TOKEN_SHAPE.fullmatch(tok):
        return fail("봇 토큰 모양이 아님 — Developer Portal 의 Bot → Reset Token 으로 받은 값을 복사한 뒤 다시 실행한다")
    if hublib.is_macos():
        save_token_keychain(tok)
        where = "키체인(%s)" % hublib.KEYCHAIN_SERVICE
    else:
        save_token_secrets(tok)
        where = "secrets.env(600)"
    os.environ.pop(hublib.TOKEN_ENV, None)  # 저장한 곳에서 다시 읽어 확인한다
    if hublib.token() != tok:
        return fail("토큰을 저장했지만 다시 읽은 값이 다름 — 다시 실행한다")
    if not args:
        hublib.clear_clipboard()
    print("봇 토큰 저장: %s (길이 %d)" % (where, len(tok)))
    return 0


def cmd_guilds(args):
    if args:
        return fail("install.py guilds", 2)
    for g in hublib.discord("GET", "/users/@me/guilds") or []:
        print("%s\t%s" % (g.get("id"), g.get("name")))
    return 0


def cmd_channels(args):
    if len(args) != 1 or not args[0].isdigit():
        return fail("서버 ID(숫자)를 준다: install.py channels <서버 ID>", 2)
    for ch in hublib.discord("GET", "/guilds/%s/channels" % args[0]) or []:
        if ch.get("type") == 0:
            print("%s\t%s" % (ch.get("id"), ch.get("name")))
    return 0


def cmd_show(args):
    if args:
        return fail("install.py show", 2)
    cfg = copy.deepcopy(hublib.load_config())
    for ag in cfg["agents"].values():
        ag["webhook"] = bool(ag.get("webhook"))
    print(json.dumps(cfg, ensure_ascii=False, indent=2))
    return 0


def kept_webhooks():
    """지금 설정에 들어 있는 에이전트별 webhook 주소. 설정이 아직 예시 그대로여도(검증 실패) 읽는다."""
    if not hublib.CONFIG_FILE.exists():
        return {}
    hublib.require_private(hublib.CONFIG_FILE)
    try:
        agents = json.loads(hublib.CONFIG_FILE.read_text(encoding="utf-8")).get("agents")
    except (ValueError, AttributeError):
        return {}
    if not isinstance(agents, dict):
        return {}
    return {name: ag["webhook"] for name, ag in agents.items()
            if isinstance(ag, dict) and ag.get("webhook") and hublib.allowed_webhook(ag["webhook"])}


def cmd_apply(args):
    if args:
        return fail("install.py apply  (설정 JSON 을 stdin 으로)", 2)
    kept = kept_webhooks()  # 권한이 넓은 설정은 입력을 보기 전에 거부한다
    try:
        cfg = json.loads(sys.stdin.read())
    except ValueError as e:
        return fail("입력이 JSON 이 아님: %s" % e)
    agents = cfg.get("agents") if isinstance(cfg, dict) else None
    if isinstance(agents, dict) and any(isinstance(ag, dict) and "webhook" in ag for ag in agents.values()):
        return fail("입력에 webhook 을 넣지 않는다 — 주소는 set_webhook.py <에이전트> 가 클립보드에서 읽어 넣는다")
    hublib.validate_config(cfg)
    for name, ag in cfg["agents"].items():
        ag["webhook"] = kept.get(name, "")
    hublib.save_config(cfg)
    ready = sum(1 for ag in cfg["agents"].values() if ag["webhook"])
    print("설정 저장: 에이전트 %d개(webhook 설정 %d개), 채널 %d개" % (len(cfg["agents"]), ready, len(cfg["channels"])))
    return 0


def launchctl(*args):
    cmd = [os.environ.get("HM_DISCORD_HUB_LAUNCHCTL") or "launchctl"] + list(args)
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise hublib.ConfigError("launchctl 실행 실패: %s" % type(e).__name__)


def domain():
    return "gui/%d" % os.getuid()


def plist_path():
    folder = os.environ.get("HM_LAUNCH_AGENTS_DIR") or os.path.expanduser("~/Library/LaunchAgents")
    return Path(folder) / (LABEL + ".plist")


def run_command():
    return [sys.executable or "python3", "-I", str(HERE / "hub.py"), "run"]


def other_hub_running():
    """다른 이름으로 등록된 허브가 떠 있나. 둘이 같이 돌면 답이 두 번 나간다."""
    for line in launchctl("print", domain()).stdout.splitlines():
        if "discord-hub" in line and "discord-hub-notify" not in line and LABEL not in line:
            return True
    return False


def print_service_help():
    cmd = " ".join(run_command())
    print("이 OS 에서는 상주 실행을 직접 등록한다. 서비스로 돌릴 명령:")
    print("  %s" % cmd)
    print("systemd 사용자 유닛 예시 (~/.config/systemd/user/ai-harness-discord-hub.service):")
    print("  [Unit]\n  Description=ai-harness discord hub\n  After=network-online.target\n")
    print("  [Service]\n  ExecStart=%s\n  Restart=always\n  RestartSec=30\n" % cmd)
    print("  [Install]\n  WantedBy=default.target")
    print("등록: systemctl --user enable --now ai-harness-discord-hub.service")
    print("토큰은 install.py token 이 secrets.env 에 저장한 것을 허브가 직접 읽는다. 한 컴퓨터에 허브를 둘 띄우지 않는다.")


def cmd_start(args):
    if args:
        return fail("install.py start", 2)
    hublib.load_config()
    if not hublib.is_macos():
        print_service_help()
        return 0
    if other_hub_running():
        return fail("이 컴퓨터에 다른 이름으로 등록된 허브가 이미 돌고 있음. 둘이 같이 돌면 답이 두 번 나감 — 먼저 그것을 내린다.")
    import hub
    print("--- 점검")
    if hub.check() != 0:
        return fail("점검 실패. 위 내용을 고친 뒤 다시 실행한다.")
    path = plist_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    job = {
        "Label": LABEL,
        "ProgramArguments": run_command(),
        "WorkingDirectory": str(HERE),
        "RunAtLoad": True,
        "KeepAlive": True,
        "ThrottleInterval": 30,
        "StandardOutPath": str(LOG_FILE),
        "StandardErrorPath": str(LOG_FILE),
    }
    env = {k: os.environ[k] for k in PASS_ENV if os.environ.get(k)}
    if env:
        job["EnvironmentVariables"] = env
    path.write_bytes(plistlib.dumps(job))
    launchctl("bootout", "%s/%s" % (domain(), LABEL))
    out = launchctl("bootstrap", domain(), str(path))
    if out.returncode != 0:
        return fail("launchctl bootstrap 실패 (exit %d)" % out.returncode)
    print("시작함: %s (로그 %s)" % (LABEL, LOG_FILE))
    return 0


def cmd_stop(args):
    if args:
        return fail("install.py stop", 2)
    if not hublib.is_macos():
        print("이 OS 에서는 직접 등록한 서비스를 내린다 (예: systemctl --user disable --now ai-harness-discord-hub.service)")
        return 0
    launchctl("bootout", "%s/%s" % (domain(), LABEL))
    try:
        plist_path().unlink()
    except OSError:
        pass
    print("멈춤: %s" % LABEL)
    return 0


def cmd_status(args):
    if args:
        return fail("install.py status", 2)
    if not hublib.is_macos():
        print("이 OS 에서는 직접 등록한 서비스의 상태를 본다 (예: systemctl --user status ai-harness-discord-hub.service)")
        return 0
    out = launchctl("print", "%s/%s" % (domain(), LABEL))
    if out.returncode != 0:
        print("등록 안 됨: %s%s" % (LABEL, " (plist 는 남아 있음)" if plist_path().exists() else ""))
        return 1
    running = re.search(r"state = running", out.stdout) is not None
    print("등록됨: %s — %s" % (LABEL, "실행 중" if running else "멈춰 있음(로그 %s)" % LOG_FILE))
    return 0 if running else 1


COMMANDS = {"init": cmd_init, "invite": cmd_invite, "token": cmd_token, "guilds": cmd_guilds, "channels": cmd_channels,
            "show": cmd_show, "apply": cmd_apply, "start": cmd_start, "stop": cmd_stop, "status": cmd_status}


def main(argv):
    if len(argv) < 2 or argv[1] not in COMMANDS:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        return COMMANDS[argv[1]](argv[2:])
    except (hublib.ConfigError, hublib.DiscordError) as e:
        return fail(str(e))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
