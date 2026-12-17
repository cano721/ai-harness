"""기획 스킬 번들 스크립트 unittest 공용 도구: 스크립트 실행, 임시 폴더, fixture 복사, git 저장소 만들기(#1225).

임시 파일은 TEST_TMP(영역 셸이 넘긴다) 아래에만 만든다. 이름은 acme·example.com만 쓴다.
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
FIXTURE = os.path.join(REPO, "tests", "fixtures", "planning-skill-scripts", "product")
GIT_ENV = {
    "GIT_AUTHOR_NAME": "acme", "GIT_AUTHOR_EMAIL": "test@example.com",
    "GIT_COMMITTER_NAME": "acme", "GIT_COMMITTER_EMAIL": "test@example.com",
    "GIT_AUTHOR_DATE": "2026-01-02T03:04:05+00:00", "GIT_COMMITTER_DATE": "2026-01-02T03:04:05+00:00",
}


def tmpdir(case):
    d = tempfile.mkdtemp(dir=os.environ.get("TEST_TMP") or None)
    case.addCleanup(shutil.rmtree, d, True)
    return d


def run_script(script, *args, cwd=None, env=None):
    full_env = dict(os.environ)
    full_env.update(env or {})
    return subprocess.run([sys.executable, "-I", "-B", script, *args], capture_output=True, cwd=cwd, env=full_env, timeout=120)


def copy_reversed(src, dst):
    """파일을 사전 역순으로 만들어 복사한다 — 출력이 파일 생성 순서에 기대지 않는지 본다."""
    files = []
    for d, _, names in os.walk(src):
        for n in names:
            files.append(os.path.relpath(os.path.join(d, n), src))
    for rel in sorted(files, reverse=True):
        os.makedirs(os.path.dirname(os.path.join(dst, rel)), exist_ok=True)
        shutil.copyfile(os.path.join(src, rel), os.path.join(dst, rel))
    return dst


def git(repo, *args):
    env = dict(os.environ)
    env.update(GIT_ENV)
    r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, env=env, timeout=60)
    if r.returncode != 0:
        raise AssertionError("git %s failed: %s" % (" ".join(args), r.stderr))
    return r.stdout.strip()


def make_repo(path, files=None):
    """파일을 담은 커밋 하나를 가진 저장소. 커밋 시각은 고정이다."""
    os.makedirs(path, exist_ok=True)
    git(path, "init", "-q")
    git(path, "checkout", "-q", "-b", "main")
    for rel, text in (files or {}).items():
        write(path, rel, text)
    git(path, "add", "-A")
    git(path, "commit", "-q", "--allow-empty", "-m", "init")
    return path


def write(root, rel, text):
    p = os.path.join(root, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8") as fh:
        fh.write(text)
