"""영역별 외부 명령 실행(exec) 수 계측 도구(#1063).

exec마다 검사하는 엔드포인트 보안 에이전트가 깔린 macOS에서는 테스트 비용이 계산이 아니라 짧은 외부 명령 실행 횟수에서 나온다.
영역 파일을 하나씩 직렬로 띄우며 HM_TEST_EXEC_LOG를 준다 — tests/lib.sh가 자주 쓰는 외부 명령을 기록용 shim으로 감싸
실행할 때마다 명령 이름을 로그에 한 줄 남긴다. 영역마다 총 실행 수와 많이 부른 명령을 낸다.

사용: python3 -I tests/exec-count.py [--top N] <영역>...
  # exec-count: <영역> <총 수> (<초>s, exit <코드>) — <명령>:<수> ...  (영역 하나에 한 줄, 끝에 총 수 순서 요약)
shim이 감싸지 않은 명령(절대 경로 호출, 목록 밖 명령)은 세지 않는다 — 비교는 같은 도구로 잰 전후 값끼리만 한다.
shim 자체가 실행 하나를 더 띄우므로 계측 중 벽시계 시간은 평소보다 길다.
HM_TEST_EXEC_CALLER=1이면 로그 줄에 부모 명령(앞 두 낱말)이 붙어 "<명령>\t<부모>" 단위로 센다(진단용, 더 느리다).
"""
import collections
import os
import subprocess
import sys
import tempfile
import time

TESTS_DIR = os.path.dirname(os.path.abspath(__file__))


def count(area, top):
    path = os.path.join(TESTS_DIR, area + ".sh")
    if not os.path.isfile(path):
        sys.stderr.write("exec-count: 영역 파일이 없음: %s\n" % path)
        return None
    fd, log = tempfile.mkstemp(prefix="ai-harness-exec-count.", suffix=".log")
    os.close(fd)
    env = dict(os.environ, HM_TEST_EXEC_LOG=log, HM_TEST_JOBS="1")
    start = time.monotonic()
    rc = subprocess.call(["bash", path], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    seconds = time.monotonic() - start
    with open(log, encoding="utf-8", errors="replace") as f:
        names = collections.Counter(line.strip() for line in f if line.strip())
    os.unlink(log)
    total = sum(names.values())
    detail = " ".join("%s:%d" % (n, c) for n, c in names.most_common(top))
    print("# exec-count: %s %d (%.0fs, exit %d) — %s" % (area, total, seconds, rc, detail), flush=True)
    return total


def main(argv):
    top = 8
    if len(argv) >= 2 and argv[0] == "--top":
        top = int(argv[1])
        argv = argv[2:]
    if not argv:
        sys.stderr.write("usage: python3 -I tests/exec-count.py [--top N] <영역>...\n")
        return 2
    totals = {}
    for area in argv:
        total = count(area, top)
        if total is None:
            return 2
        totals[area] = total
    print("# exec-count total order: " + " ".join("%s=%d" % (a, t) for a, t in sorted(totals.items(), key=lambda x: -x[1])))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
