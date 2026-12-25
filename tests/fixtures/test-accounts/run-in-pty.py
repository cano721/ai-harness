"""명령을 가짜 터미널(pty)에서 돌리고 '비밀번호' 물음마다 $TTY_ANSWERS 를 한 줄씩 넣는다. 화면 출력을 그대로 낸다."""
import os
import pty
import sys

answers = os.environ.pop("TTY_ANSWERS").split("\n")
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
seen, asked = b"", 0
while True:
    try:
        chunk = os.read(fd, 4096)
    except OSError:  # Linux 는 자식이 끝나면 EIO 를 낸다
        break
    if not chunk:
        break
    seen += chunk
    while asked < len(answers) and seen.count(": ".encode()) > asked and "비밀번호".encode() in seen:
        os.write(fd, answers[asked].encode() + b"\n")
        asked += 1
sys.stdout.buffer.write(seen)
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
