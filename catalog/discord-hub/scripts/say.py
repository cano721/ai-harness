#!/usr/bin/env python3
"""Discord 허브로 에이전트의 답을 올린다.

    say.py <subject> --as dana-workbot "답"             # 그 요청의 스레드에
    say.py <subject> --as dana-workbot --file -         # 긴 답은 stdin 으로
    say.py --channel work --as dana-workbot "배포 끝"    # 설정한 채널에 바로(이름 또는 id)

--as 이름으로 올린다(채널 webhook, 권한이 없으면 봇 계정 글 앞에 이름을 붙인다).
종료 코드: 0 보냄, 1 Discord·설정 오류, 2 인자 오류.
"""
import argparse
import os
import sys

sys.dont_write_bytecode = True  # 설치 사본에 __pycache__ 가 생기면 setup.sh 가 "고친 사본"으로 보고 업데이트를 건너뛴다
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python3 -I 는 스크립트 폴더를 경로에 넣지 않는다

import hublib  # noqa: E402


def resolve_channel(cfg, ref):
    for cid, ch in cfg["channels"].items():
        if ref in (cid, ch.get("name")):
            return cid
    raise hublib.ConfigError("설정에 없는 채널: %s" % ref)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("subject", nargs="?", help="요청의 subject(스레드 id)")
    p.add_argument("text", nargs="?")
    p.add_argument("--channel", help="스레드 대신 채널에 바로 올림(설정의 채널 이름 또는 id)")
    p.add_argument("--as", dest="persona", help="표시할 에이전트 이름")
    p.add_argument("--file", help="본문 파일, - 는 stdin")
    a = p.parse_args(argv)

    if a.channel and a.subject and a.text is None and not a.file:
        a.text, a.subject = a.subject, None
    if bool(a.channel) == bool(a.subject):
        p.error("subject 와 --channel 중 하나만 준다")
    if a.file:
        try:
            text = sys.stdin.read() if a.file == "-" else open(a.file, encoding="utf-8").read()
        except OSError as e:
            p.error("본문 파일을 읽지 못함: %s" % type(e).__name__)
    else:
        text = a.text or ""
    if not text.strip():
        p.error("본문이 비어 있다")

    try:
        if a.channel:
            target = resolve_channel(hublib.load_config(), a.channel)
        else:
            if not a.subject.isdigit():
                p.error("subject 는 숫자 id 여야 한다")
            target = a.subject
        sent = hublib.post(target, text, persona=a.persona)
    except (hublib.ConfigError, hublib.DiscordError) as e:
        print(e, file=sys.stderr)
        return 1
    print("보냄: 메시지 %d개" % sent)
    return 0


if __name__ == "__main__":
    sys.exit(main())
