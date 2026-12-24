"""워크트리 삭제 판정(scripts/lib/worktree_safety.py) 회귀 테스트 — 표준 unittest.

같은 픽스처를 보드(board-server.py)와 system-cleanup(cleanup.py)에 넣어 판정·이유가 같은지 본다. 임시 HOME·HM_DATA_DIR,
bare 원격, PATH 앞의 가짜 gh·orca 로 돈다. 실제 GitHub·Bitbucket·Orca 는 부르지 않는다.
"""
import contextlib
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import unittest.mock
import urllib.error

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TMP = os.path.realpath(tempfile.mkdtemp(prefix="wts-", dir=os.environ.get("TEST_TMP")))
HOME, DATA, WORK, BIN, PRS = (os.path.join(TMP, d) for d in ("home", "data", "work", "bin", "prs"))
for d in (HOME, DATA, WORK, BIN, PRS):
    os.makedirs(d)
ORCA_LOG = os.path.join(TMP, "orca.log")
CLAUDE_SETTINGS = os.path.join(TMP, "claude-settings.json")
for key in ("ORCA_DEV_REPO_ROOT", "ORCA_WORKSPACE_ID", "ATLASSIAN_USER", "BITBUCKET_API_TOKEN", "CLAUDE_CONFIG_DIR"):
    os.environ.pop(key, None)
os.environ.update({"HOME": HOME, "USERPROFILE": HOME, "HM_DATA_DIR": DATA, "HARNESS_METRICS_DIR": DATA, "GIT_CONFIG_NOSYSTEM": "1",
                   "GIT_CONFIG_GLOBAL": os.path.join(TMP, "gitconfig"), "HARNESS_CLAUDE_SETTINGS": CLAUDE_SETTINGS,
                   "PATH": BIN + os.pathsep + os.environ["PATH"], "FAKE_PRS": PRS, "FAKE_ORCA_LOG": ORCA_LOG,
                   "ORCA_CLI_COMMAND": os.path.join(BIN, "orca"), "FAKE_ORCA": "fail"})


def write(path, body, mode=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(body)
    if mode:
        os.chmod(path, mode)


write(os.environ["GIT_CONFIG_GLOBAL"], "[user]\n\tname = Test\n\temail = test@example.com\n[init]\n\tdefaultBranch = main\n")
# 브랜치별 응답 파일이 없으면 조회 실패로 끝난다
write(os.path.join(BIN, "gh"), """#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do [[ "$1" == --head ]] && { branch="$2"; break; }; shift; done
cat "$FAKE_PRS/${branch//\\//_}.json" 2>/dev/null || exit 1
""", 0o755)
write(os.path.join(BIN, "orca"), """#!/usr/bin/env bash
printf '%s\\n' "$*" >>"$FAKE_ORCA_LOG"
[[ "$FAKE_ORCA" == ok ]] || { printf '{"ok":false}\\n'; exit 1; }
for a in "$@"; do case "$a" in path:*) git -C "${a#path:}" worktree remove "${a#path:}" || exit 1 ;; esac; done
printf '{"ok":true}\\n'
""", 0o755)


def load(name, *parts):
    spec = importlib.util.spec_from_file_location(name, os.path.join(ROOT, "scripts", *parts))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


sys.dont_write_bytecode = True
C = load("cleanup", "system-cleanup", "cleanup.py")
bs = load("bs", "board", "board-server.py")
W = sys.modules["worktree_safety"]
C.cwd_paths = lambda: []
C.live_sessions = lambda: []
bs._orca_live_worktree_paths = lambda: ([], "")
bs._board_live_agent_cwds = lambda: ([], "")


def sh(cwd, *args):
    r = subprocess.run(list(args), cwd=cwd, capture_output=True, text=True)
    if r.returncode != 0:
        raise AssertionError("%s: %s" % (" ".join(args), r.stderr))
    return r.stdout.strip()


IGNORES = "node_modules/\n.env.local\nnotes/\n.yarn/cache/\n"


class Repo(object):
    def __init__(self, name):
        self.name, self.remote, self.main = name, os.path.join(TMP, name + ".git"), os.path.join(WORK, name)
        sh(TMP, "git", "init", "-q", "--bare", self.remote)
        sh(TMP, "git", "init", "-q", self.main)
        sh(self.main, "git", "remote", "add", "origin", self.remote)
        write(os.path.join(self.main, ".gitignore"), IGNORES)
        write(os.path.join(self.main, "a.txt"), "1\n2\n3\n")
        self.commit(self.main, "init")
        sh(self.main, "git", "push", "-q", "origin", "main")

    @staticmethod
    def commit(path, message):
        sh(path, "git", "add", "-A")
        sh(path, "git", "commit", "-qm", message)

    def worktree(self, name, merged=None, commits=0, push=True):
        """merged: True 면 지금 HEAD 가 병합된 PR head, False 면 병합된 PR 없음, None 이면 gh 조회 실패."""
        branch, path = "%s/%s" % (self.name, name), os.path.join(WORK, self.name + "-wt", name)
        sh(self.main, "git", "worktree", "add", "-q", "-b", branch, path, "main")
        for i in range(commits):
            write(os.path.join(path, "f%d.txt" % i), "v\n")
            self.commit(path, "step %d" % i)
        if push:
            sh(path, "git", "push", "-q", "origin", branch)
        if merged is not None:
            set_pr(branch, [sh(path, "git", "rev-parse", "HEAD")] if merged else [])
        return os.path.realpath(path)


def set_pr(branch, heads):
    write(os.path.join(PRS, branch.replace("/", "_") + ".json"),
          json.dumps([{"state": "MERGED", "headRefName": branch, "headRefOid": h} for h in heads]))


def config(**over):
    cfg = C.load_config()
    cfg.update(dict({"roots": [WORK], "worktree_idle_hours": 0, "scan_workers": 4, "_fresh": True}, **over))
    return cfg


def cleanup_row(path, **over):
    rows = [c for c in C.worktree_candidates(config(**over), only={path}) if c["kind"] == "worktree"]
    return rows[0]


class Both(unittest.TestCase):
    """같은 워크트리를 두 호출자에 넣고, 공통 판정이 같은지 본 뒤 그 결과를 돌려준다."""

    maxDiff = None

    def judge(self, path):
        board = bs.worktree_check_path(path)
        card = bs.worktree_check({"cwd": path, "sid": "s"})
        row = cleanup_row(path)
        self.assertEqual((board["removable"], board["reasons"]), (row["level"] == "auto", row["reasons"]))
        self.assertEqual((board["removable"], board["reasons"]), (card["removable"], card["reasons"]))
        self.assertEqual(board["reason"], " · ".join(board["reasons"]))
        return board["removable"], board["reasons"]

    def assertBlocked(self, path, *parts):
        ok, reasons = self.judge(path)
        self.assertFalse(ok, reasons)
        for part in parts:
            self.assertIn(part, " · ".join(reasons))
        return reasons

    def assertDeletable(self, path, *parts):
        ok, reasons = self.judge(path)
        self.assertTrue(ok, reasons)
        for part in parts:
            self.assertIn(part, " · ".join(reasons))
        return reasons


class Judgement(Both):
    @classmethod
    def setUpClass(cls):
        cls.r = Repo("judge")

    def test_a2_a3_merged_with_regenerable_or_precious_ignored_files(self):
        wt = self.r.worktree("merged", merged=True, commits=1)
        write(os.path.join(wt, "node_modules/x/index.js"), "x\n")
        write(os.path.join(wt, ".yarn/cache/p.zip"), "x\n")
        self.assertEqual(self.assertDeletable(wt), ["PR 병합 확인"])
        write(os.path.join(wt, ".env.local"), "KEY=1\n")
        self.assertEqual(self.assertBlocked(wt), ["무시된 로컬 파일 .env.local"])

    def test_a4_a5_unknown_host_falls_back_to_git(self):
        wt = self.r.worktree("nohost", commits=1)
        self.assertEqual(self.assertDeletable(wt), ["PR을 확인할 수 없어 git으로 추정함(gh 조회 실패)", "커밋이 모두 원격에 있음"])
        saved = W.shutil.which
        W.shutil.which = lambda name, *a, **k: None if name == "gh" else saved(name, *a, **k)
        try:
            self.assertDeletable(wt, "git으로 추정함(gh 없음)")
        finally:
            W.shutil.which = saved
        write(os.path.join(wt, "late.txt"), "x\n")
        Repo.commit(wt, "local only")
        self.assertEqual(self.assertBlocked(wt), ["원격에 없는 커밋 1개", "PR을 확인할 수 없어 git으로 추정함(gh 조회 실패)"])

    def test_broken_host_answers_are_unknown_not_unmerged(self):
        wt = self.r.worktree("broken")
        for body in ("", "{}", "[1]", "not json", '[{"state":"MERGED","headRefName":"judge/broken","headRefOid":null}]'):
            write(os.path.join(PRS, "judge_broken.json"), body)
            self.assertDeletable(wt, "응답 형식을 알 수 없음")
        # PR head 커밋이 로컬에 없으면 포함 여부를 모른다
        set_pr("judge/broken", ["1" * 40])
        self.assertDeletable(wt, "PR 커밋이 로컬에 없음")

    def test_detached_head_uses_git(self):
        wt = self.r.worktree("detached")
        sh(wt, "git", "checkout", "-q", "--detach")
        self.assertDeletable(wt, "브랜치 없음(detached)", "커밋이 모두 원격에 있음")
        write(os.path.join(wt, "x.txt"), "x\n")
        Repo.commit(wt, "detached work")
        self.assertBlocked(wt, "지우면 커밋이 사라짐")

    def test_a7_commit_after_merge_blocks(self):
        wt = self.r.worktree("ahead", merged=True, commits=1)
        write(os.path.join(wt, "more.txt"), "x\n")
        Repo.commit(wt, "after merge")
        self.assertEqual(self.assertBlocked(wt), ["병합된 PR에 없는 커밋이 있음"])
        # HEAD 가 PR 보다 뒤에 있으면 모두 담긴 것이다
        sh(wt, "git", "reset", "-q", "--hard", "HEAD~2")
        self.assertDeletable(wt, "PR 병합 확인")

    def test_a8_unmerged_blocks_even_when_everything_is_pushed(self):
        wt = self.r.worktree("open", merged=False, commits=1)
        self.assertEqual(self.assertBlocked(wt), ["PR이 병합되지 않음"])

    def test_a9_nested_clone_hidden_files_and_failed_lookups_block(self):
        nested = self.r.worktree("nested", merged=True)
        sh(nested, "git", "init", "-q", "node_modules/child")
        self.assertBlocked(nested, "중첩 clone")
        hidden = self.r.worktree("hidden", merged=True)
        sh(hidden, "git", "config", "status.showUntrackedFiles", "no")
        write(os.path.join(hidden, "new.txt"), "x\n")
        self.assertBlocked(hidden, "커밋 안 한 변경 1개")
        sh(hidden, "git", "config", "--unset", "status.showUntrackedFiles")
        ok = self.r.worktree("lookups")
        self.assertDeletable(ok)
        real = W.git
        for name in ("status", "rev-list", "symbolic-ref", "rev-parse"):
            W.git = lambda path, *a: (None, "") if a[0] == name else real(path, *a)
            try:
                res = W.judge(ok)
            finally:
                W.git = real
            self.assertFalse(res["deletable"], name)
            self.assertTrue(W.blockers(res), name)

    def test_a2_a9_large_node_modules_is_scanned_to_the_end(self):
        # 큰 프론트 워크트리도 지울 수 있어야 한다. 폴더 수만 개를 실제로 만들면 느려서 os.walk 결과 뒤에 덧붙인다
        wt = self.r.worktree("large", merged=True)
        write(os.path.join(wt, "node_modules/x/index.js"), "x\n")
        real, last = os.walk, []

        def walk(top, *args, **kwargs):
            yield from real(top, *args, **kwargs)
            if os.path.realpath(top) == wt:
                for i in range(100000):
                    yield os.path.join(top, "node_modules", "p%d" % i), [], []
                yield os.path.join(top, "node_modules", "last"), list(last), []

        with unittest.mock.patch.object(os, "walk", walk):
            self.assertEqual(self.assertDeletable(wt), ["PR 병합 확인"])
            last.append(".git")
            self.assertBlocked(wt, "중첩 clone이 있어 보존함: node_modules/last/.git")
        with unittest.mock.patch.object(W, "NESTED_SCAN_LIMIT", 1):
            self.assertBlocked(wt, "중첩 clone을 끝까지 확인하지 못해 보존함")

    def test_a10_regen_extra_is_shared(self):
        wt = self.r.worktree("notes", merged=True)
        write(os.path.join(wt, "notes/todo.md"), "memo\n")
        self.assertBlocked(wt, "notes/")
        write(C.CONFIG, json.dumps({"regen_extra": ["(^|/)notes/"]}))
        try:
            self.assertDeletable(wt)
            write(C.CONFIG, "{broken")
            with contextlib.redirect_stderr(io.StringIO()):
                self.assertBlocked(wt, "notes/")
        finally:
            os.remove(C.CONFIG)

    def test_a11_idle_hours_are_the_callers_choice(self):
        wt = self.r.worktree("idle", merged=True)
        gitdir = sh(wt, "git", "rev-parse", "--absolute-git-dir")
        for f in ("index", "HEAD", "logs/HEAD"):
            os.utime(os.path.join(gitdir, f), (time.time() - 3600,) * 2)
        board, row = bs.worktree_check_path(wt), cleanup_row(wt, worktree_idle_hours=24)
        self.assertTrue(board["removable"], board)
        self.assertEqual(row["level"], "manual")
        self.assertEqual(row["reasons"], board["reasons"] + ["손댄 지 1시간(24시간 필요)"])
        self.assertIn("못 넘은 조건: 손댄 지 1시간(24시간 필요)", row["reason"])
        self.assertIn("PR 병합 확인", row["reason"])

    def test_main_checkout_is_never_deletable(self):
        res = W.judge(self.r.main)
        self.assertEqual((res["deletable"], res["reasons"]), (False, ["worktree가 아니라 원본 저장소라 지우지 않음"]))

    def test_blocked_worktrees_never_ask_the_host_or_the_session_lookup(self):
        wt = self.r.worktree("noask", merged=True)
        write(os.path.join(wt, "a.txt"), "changed\n")
        saved, W.pr_state = W.pr_state, lambda *a: self.fail("asked the PR host")
        try:
            self.assertFalse(W.judge(wt, in_use=lambda top: self.fail("looked up sessions"))["deletable"])
        finally:
            W.pr_state = saved


class Squash(Both):
    def test_a6_a16_squash_merged_and_edited_again(self):
        r = Repo("squash")
        wt = r.worktree("feature", merged=True, commits=2)
        sh(r.main, "git", "merge", "-q", "--squash", "squash/feature")
        r.commit(r.main, "feature (squash)")
        write(os.path.join(r.main, "f0.txt"), "edited again\n")
        r.commit(r.main, "edit the same line")
        sh(r.main, "git", "push", "-q", "origin", "main", ":squash/feature")
        sh(wt, "git", "fetch", "-q", "--prune")
        self.assertEqual(self.assertDeletable(wt), ["PR 병합 확인"])
        answer = os.path.join(PRS, "squash_feature.json")
        os.rename(answer, answer + ".off")  # git 추정만으로는 막히는 경우다
        self.assertBlocked(wt, "원격에 없는 커밋 2개")
        os.rename(answer + ".off", answer)
        cands = C.scan(config(), ids={"wt:" + wt})
        done = C.clean(cands, config(), dry_run=False)
        self.assertEqual(done[0]["result"], "ok")
        self.assertFalse(os.path.exists(wt))
        self.assertIn("squash/feature", sh(r.main, "git", "branch", "--list"))
        with open(C.LOG, encoding="utf-8") as f:
            last = json.loads(f.readlines()[-1])
        self.assertEqual((last["ok"], last["branch"], last["merge"]), (True, "squash/feature", "pr"))
        self.assertTrue(last["head"])


class Bitbucket(Both):
    def test_a12_three_states_without_leaking_the_token(self):
        r = Repo("bb")
        wt = r.worktree("x", commits=1)
        head = sh(wt, "git", "rev-parse", "HEAD")
        sh(r.main, "git", "config", "remote.origin.url", "git@bitbucket.org:acme/shop.git")
        self.assertDeletable(wt, "Bitbucket 인증값 없음")
        write(CLAUDE_SETTINGS, json.dumps({"env": {"ATLASSIAN_USER": "dev@example.com", "BITBUCKET_API_TOKEN": "s3cr3t"}}))
        seen, argv, answer = [], [], {}

        def fake(request, timeout=None):
            seen.append(request)
            if answer["body"] is None:
                raise urllib.error.HTTPError(request.full_url, 401, "s3cr3t", {}, io.BytesIO())
            return io.BytesIO(json.dumps(answer["body"]).encode())

        def spy(args, *a, **k):
            argv.extend(args)
            return real_run(args, *a, **k)

        saved, real_run = W.urlopen, W.run
        W.urlopen, W.run = fake, spy
        try:
            pr = {"state": "MERGED", "source": {"branch": {"name": "bb/x"}, "commit": {"hash": head[:12]}}}  # 해시를 줄여 준다
            answer["body"] = {"values": [pr]}
            outs = [self.assertDeletable(wt, "PR 병합 확인")]
            answer["body"] = {"values": []}
            outs.append(self.assertBlocked(wt, "PR이 병합되지 않음"))
            answer["body"] = {"type": "error"}
            outs.append(self.assertDeletable(wt, "응답 형식을 알 수 없음"))
            answer["body"] = None
            outs.append(self.assertDeletable(wt, "Bitbucket 조회 실패"))
        finally:
            W.urlopen, W.run = saved, real_run
            os.remove(CLAUDE_SETTINGS)
        self.assertIn("/repositories/acme/shop/pullrequests?", seen[0].full_url)
        self.assertNotIn("s3cr3t", " ".join(argv) + json.dumps(outs) + seen[0].full_url)


class Removal(Both):
    @classmethod
    def setUpClass(cls):
        cls.r = Repo("rm")

    def setUp(self):
        write(ORCA_LOG, "")
        os.environ["FAKE_ORCA"] = "fail"

    def branches(self):
        return sh(self.r.main, "git", "branch", "--list")

    def orca_log(self):
        with open(ORCA_LOG, encoding="utf-8") as f:
            return f.read()

    def clean(self, wt):
        return C.clean(C.scan(config(), ids={"wt:" + wt}), config(), dry_run=False)[0]["result"]

    def test_a13_orca_first_then_git(self):
        os.environ["FAKE_ORCA"] = "ok"
        by_orca = self.r.worktree("orca", merged=True)
        self.assertEqual(self.clean(by_orca), "ok")
        self.assertIn("worktree rm --worktree path:" + by_orca, self.orca_log())
        os.environ["FAKE_ORCA"] = "fail"
        fallback = self.r.worktree("fallback", merged=True)
        self.assertEqual(self.clean(fallback), "ok")
        self.assertIn("path:" + fallback, self.orca_log())
        saved, W.orca_executable = W.orca_executable, lambda: None
        try:
            alone = self.r.worktree("alone", merged=True)
            self.assertEqual(self.clean(alone), "ok")
        finally:
            W.orca_executable = saved
        self.assertNotIn("path:" + alone, self.orca_log())
        for name, path in (("orca", by_orca), ("fallback", fallback), ("alone", alone)):
            self.assertFalse(os.path.exists(path), name)
            self.assertIn("rm/" + name, self.branches())
        self.assertNotIn("--delete-branch", self.orca_log())
        self.assertNotIn("--force", self.orca_log())

    def test_a14_board_keeps_a_branch_git_refuses_to_delete(self):
        wt = self.r.worktree("kept", merged=True, commits=1)
        sh(self.r.main, "git", "push", "-q", "origin", ":rm/kept")
        bs._worktree_roots = lambda items: [self.r.main]
        bs._orca_worktree_paths = lambda: ([], "")
        res = bs.bulk_cleanup({"worktree": True, "ids": ["worktree:" + wt]}, [])
        row = res["results"][0]
        self.assertTrue(row["ok"] and row["worktree_removed"], res)
        self.assertFalse(row.get("worktree_kept") or row.get("reason"), res)
        self.assertEqual((res["counts"]["worktrees"], res["counts"]["skipped"]), (1, 0))
        self.assertIn("로컬 브랜치 1개는 남김", res["message"])
        self.assertFalse(os.path.exists(wt))
        self.assertIn("rm/kept", self.branches())
        self.assertIn("--delete-branch", self.orca_log())
        card = self.r.worktree("card", merged=True, commits=1)
        sh(self.r.main, "git", "push", "-q", "origin", ":rm/card")
        item = {"section": "work", "sid": "c", "id": "claude|c", "kind": "bg", "live": False, "title": "c", "cwd": card}
        res = bs.cleanup(item, True)
        self.assertTrue(res["ok"], res)
        self.assertIn("로컬 브랜치는 남김", res["message"])

    def test_a15_changes_after_the_judgement_block_removal(self):
        def late_file(wt):
            write(os.path.join(wt, "late.txt"), "x\n")

        def late_commit(wt):
            late_file(wt)
            Repo.commit(wt, "late")

        def late_env(wt):
            write(os.path.join(wt, ".env.local"), "K=1\n")

        def late_session(wt):
            C.cwd_paths = lambda: [os.path.join(wt, "src")]

        for i, (change, part) in enumerate(((late_file, "커밋 안 한 변경 1개"), (late_commit, "커밋이 생김"),
                                            (late_env, ".env.local"), (late_session, "쓰는 중"))):
            wt = self.r.worktree("late%d" % i, merged=True)
            cands = C.scan(config(), ids={"wt:" + wt})
            self.assertEqual(cands[0]["level"], "auto", cands)
            change(wt)
            try:
                result = C.clean(cands, config(), dry_run=False)[0]["result"]
            finally:
                C.cwd_paths = lambda: []
            self.assertIn(part, result)
            self.assertTrue(os.path.isdir(wt))
        self.assertEqual(self.orca_log(), "")

    def test_orca_lookup_matches_the_board(self):
        saved, which = dict(os.environ), shutil.which
        try:
            for name in ("darwin", "linux"):
                for env in ({}, {"ORCA_CLI_COMMAND": "/x/orca"}, {"ORCA_DEV_REPO_ROOT": "/x"}):
                    for key in ("ORCA_CLI_COMMAND", "ORCA_DEV_REPO_ROOT"):
                        os.environ.pop(key, None)
                    os.environ.update(env)
                    shutil.which = lambda n, *a, **k: "/bin/" + n
                    platform, sys.platform = sys.platform, name
                    try:
                        self.assertEqual(W.orca_executable(), bs.hsession.orca_executable(), (name, env))
                    finally:
                        sys.platform = platform
        finally:
            shutil.which = which
            os.environ.clear()
            os.environ.update(saved)


class ScheduledCopy(Both):
    def setUp(self):
        self.bin = os.path.dirname(C.SCHEDULED)
        shutil.rmtree(self.bin, ignore_errors=True)
        self.lib = os.path.join(self.bin, "worktree_safety.py")
        self.src = os.path.join(ROOT, "scripts", "lib", "worktree_safety.py")

    def assertSame(self, a, b):
        with open(a, "rb") as x, open(b, "rb") as y:
            self.assertEqual(x.read(), y.read(), a)

    def test_a17_copies_travel_together(self):
        C.sync_scheduled()
        self.assertFalse(os.path.exists(self.bin))
        C.sync_scheduled(force=True)
        self.assertSame(C.SCHEDULED, C.SCRIPT)
        self.assertSame(self.lib, self.src)
        r = Repo("sched")
        wt = r.worktree("x", merged=True)
        write(C.CONFIG, json.dumps({"roots": [WORK], "worktree_idle_hours": 0, "caches": []}))
        try:
            out = subprocess.run([sys.executable, C.SCHEDULED, "scan", "--json"], capture_output=True, text=True, cwd=TMP)
            self.assertEqual(out.returncode, 0, out.stderr)
            row = [c for c in json.loads(out.stdout) if c.get("path") == wt][0]
            self.assertEqual(row["reasons"], cleanup_row(wt)["reasons"])
            self.assertEqual(row["level"], "auto", row)
        finally:
            os.remove(C.CONFIG)
        self.assertEqual(sorted(os.listdir(self.bin)), ["cleanup.py", "worktree_safety.py"])

        write(self.lib, "old")
        os.utime(self.lib, (0, 0))
        C.sync_scheduled()
        self.assertSame(self.lib, self.src)
        os.remove(self.lib)
        C.sync_scheduled()
        self.assertSame(self.lib, self.src)
        # 더 새 사본은 한 벌로 지키고, 빠진 것만 채운다
        for path in (C.SCHEDULED, self.lib):
            write(path, "newer")
            os.utime(path, (time.time() + 3600,) * 2)
        C.sync_scheduled()
        for path in (C.SCHEDULED, self.lib):
            with open(path) as f:
                self.assertEqual(f.read(), "newer")
        os.remove(self.lib)
        C.sync_scheduled()
        self.assertSame(self.lib, self.src)
        with open(C.SCHEDULED) as f:
            self.assertEqual(f.read(), "newer")

        class NoRun(object):
            def __getattr__(self, name):
                return getattr(subprocess, name)

            def run(self, *a, **k):
                raise AssertionError("uninstall ran a real command")

        saved = C.run, C.run_ok, C.subprocess
        C.run, C.run_ok, C.subprocess = (lambda *a, **k: ""), (lambda *a, **k: (False, "")), NoRun()
        try:
            sys.stdout, out = io.StringIO(), sys.stdout
            C.uninstall()
        finally:
            sys.stdout = out
            C.run, C.run_ok, C.subprocess = saved
            os.path.exists(C.CONFIG) and os.remove(C.CONFIG)
        self.assertEqual(os.listdir(self.bin), [])


class Screen(unittest.TestCase):
    def test_a18_screen_shows_the_server_reason(self):
        with open(os.path.join(ROOT, "scripts", "board", "template.html"), encoding="utf-8") as f:
            html = f.read()
        self.assertNotIn("미푸시 커밋 없음 확인함", html)
        self.assertIn("`worktree도 삭제 (${w.reason || '안전 조건 통과'})`", html)
        self.assertIn("`worktree 삭제(${x.worktree.reason || '안전 조건 통과'})`", html)
        self.assertIn("'worktree 삭제' : '삭제 조건 통과'} — ${x.reason", html)


if __name__ == "__main__":
    try:
        unittest.main(verbosity=1)
    finally:
        shutil.rmtree(TMP, ignore_errors=True)
