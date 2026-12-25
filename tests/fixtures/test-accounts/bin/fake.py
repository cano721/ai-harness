"""test-accounts 영역 테스트의 가짜 도구 공용 부품. 실제 키체인·암호화·클립보드에 닿지 않는다.

$FAKE_TA_DIR 아래: calls.log(인자 기록, JSON 한 줄씩), key(가짜 키체인), clip(가짜 클립보드).
모든 가짜 도구는 $FAKE_TA_LEAK 를 stderr 로 일부러 흘린다 — 스크립트가 하위 출력을 전달하면 테스트가 잡는다.
"""
import hashlib
import json
import os
import sys
from pathlib import Path

HOME = Path(os.environ["FAKE_TA_DIR"])
CHARS = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"


def start(tool):
    with open(HOME / "calls.log", "a", encoding="utf-8") as f:
        f.write(json.dumps([tool] + sys.argv[1:], ensure_ascii=False) + "\n")
    print("leak: %s" % os.environ.get("FAKE_TA_LEAK", ""), file=sys.stderr)
    return sys.argv[1:]


def public(private):
    digest = hashlib.sha512(private.encode()).digest()
    return "age1" + "".join(CHARS[b % 32] for b in digest[:58])
