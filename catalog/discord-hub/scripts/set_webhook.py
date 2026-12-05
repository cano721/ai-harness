#!/usr/bin/env python3
"""클립보드에 있는 에이전트 webhook 주소를 허브 설정의 에이전트에 넣는다.

    set_webhook.py dana-workbot     # 자동화 카드에서 URL 복사를 누른 뒤

주소는 출력하지 않는다(길이만) — 주소를 아는 사람은 누구나 그 에이전트를 실행시킬 수 있다.
저장하면 클립보드를 비운다. 종료 코드: 0 저장, 1 주소·설정·에이전트 오류(파일은 그대로), 2 인자 오류.
"""
import os
import sys

sys.dont_write_bytecode = True  # 설치 사본에 __pycache__ 가 생기면 setup.sh 가 "고친 사본"으로 보고 업데이트를 건너뛴다
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python3 -I 는 스크립트 폴더를 경로에 넣지 않는다

import hublib  # noqa: E402


def main(argv):
    if len(argv) != 2 or argv[1].startswith("-"):
        print(__doc__, file=sys.stderr)
        return 2
    cfg = hublib.load_config()
    name = hublib.find_agent(cfg, argv[1].lstrip("@"))
    if name is None:
        print("설정에 없는 에이전트: %s" % argv[1], file=sys.stderr)
        return 1
    url = hublib.clipboard()
    if not hublib.allowed_webhook(url) or any(c.isspace() for c in url):
        print("클립보드에 webhook 주소가 없음 (https:// 또는 로컬 주소여야 함)", file=sys.stderr)
        return 1
    cfg["agents"][name]["webhook"] = url
    hublib.save_config(cfg)
    hublib.clear_clipboard()
    print("@%s webhook 저장 (주소 길이 %d)" % (name, len(url)))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except hublib.ConfigError as e:
        print(e, file=sys.stderr)
        sys.exit(1)
