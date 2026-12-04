"""system-cleanup(scripts/system-cleanup/cleanup.py) 회귀 테스트 — 표준 unittest.

임시 HOME·HM_DATA_DIR 와 임시 git 저장소(원격은 bare 저장소)로 돈다. 실제 프로세스를 끄거나
사용자 폴더를 건드리지 않는다. 워크트리 판정(자동·확인 후·건드리지 않음)과 못 넘은 조건 표시,
squash 반영 판정, 고른 것만 다시 판정해 지우기, 설정 검증, 예약 실행 사본, 긴급 정리를 본다.
"""
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SCRIPT = os.path.join(ROOT, "scripts", "system-cleanup", "cleanup.py")

TMP = os.path.realpath(tempfile.mkdtemp(prefix="sc-test-"))
HOME = os.path.join(TMP, "home")
DATA = os.path.join(TMP, "data")
WORK = os.path.join(TMP, "work")
for d in (HOME, DATA, WORK):
    os.makedirs(d)
os.environ.update({"HOME": HOME, "HM_DATA_DIR": DATA, "GIT_CONFIG_GLOBAL": os.path.join(TMP, "gitconfig"),
                   "GIT_CONFIG_NOSYSTEM": "1"})
os.environ.pop("CLAUDE_CONFIG_DIR", None)
with open(os.environ["GIT_CONFIG_GLOBAL"], "w") as f:
    f.write("[user]\n\tname = Test\n\temail = test@example.com\n[init]\n\tdefaultBranch = main\n")

spec = importlib.util.spec_from_file_location("cleanup", SCRIPT)
C = importlib.util.module_from_spec(spec)
spec.loader.exec_module(C)


def sh(cwd, *args):
    r = subprocess.run(list(args), cwd=cwd, capture_output=True, text=True)
    if r.returncode != 0:
        raise AssertionError("%s: %s" % (" ".join(args), r.stderr))
    return r.stdout.strip()


def git_version():
    out = sh(TMP, "git", "--version").split()[2]
    return tuple(int(x) for x in out.split(".")[:2] if x.isdigit())


def config(**over):
    cfg = C.load_config()
    cfg.update({"roots": [WORK], "worktree_idle_hours": 0, "scan_workers": 2, "_fresh": True})
    cfg.update(over)
    return cfg


class Repo(object):
    """원격(bare) + 본 저장소. 워크트리는 본 저장소 옆 wt/<이름> 에 만든다."""

    def __init__(self, name):
        self.remote = os.path.join(TMP, name + ".git")
        self.main = os.path.join(WORK, name)
        sh(TMP, "git", "init", "-q", "--bare", self.remote)
        sh(TMP, "git", "clone", "-q", self.remote, self.main)
        with open(os.path.join(self.main, ".gitignore"), "w") as f:
            f.write("node_modules/\n.env.local\n__ENV.js\nnotes/\n")
        self.write(self.main, "a.txt", "1\n2\n3\n")
        sh(self.main, "git", "add", "-A")
        sh(self.main, "git", "commit", "-qm", "init")
        sh(self.main, "git", "push", "-q", "origin", "main")

    @staticmethod
    def write(path, name, body):
        p = os.path.join(path, name)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as f:
            f.write(body)

    def worktree(self, name, push=True):
        path = os.path.join(WORK, self.main + "-wt", name)
        sh(self.main, "git", "worktree", "add", "-q", "-b", "feat/" + name, path, "main")
        if push:
            sh(path, "git", "push", "-q", "origin", "feat/" + name)
        return os.path.realpath(path)


def by_path(cands):
    return {c.get("path"): c for c in cands if c["kind"] == "worktree"}


class WorktreeJudgement(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        C.cwd_paths = lambda: []  # 테스트 프로세스의 작업 폴더가 판정에 끼지 않게
        cls.r = Repo("judge")
        r = cls.r
        cls.clean = r.worktree("clean")
        cls.dirty = r.worktree("dirty")
        r.write(cls.dirty, "a.txt", "changed\n")
        cls.unpushed = r.worktree("unpushed")
        r.write(cls.unpushed, "b.txt", "x\n")
        sh(cls.unpushed, "git", "add", "-A")
        sh(cls.unpushed, "git", "commit", "-qm", "local only")
        cls.precious = r.worktree("precious")
        r.write(cls.precious, ".env.local", "KEY=1\n")
        r.write(cls.precious, "notes/todo.md", "memo\n")
        cls.regen = r.worktree("regen")
        r.write(cls.regen, "node_modules/x/index.js", "x\n")
        r.write(cls.regen, "__ENV.js", "window.__ENV={}\n")
        cls.hidden = r.worktree("hidden")
        sh(cls.hidden, "git", "config", "status.showUntrackedFiles", "no")  # 새 파일을 숨기는 사용자 설정
        r.write(cls.hidden, "new.txt", "not committed\n")
        cls.locked = r.worktree("locked")
        sh(r.main, "git", "worktree", "lock", cls.locked)
        cls.cands = by_path(C.worktree_candidates(config()))

    def test_clean_worktree_is_auto(self):
        c = self.cands[self.clean]
        self.assertEqual(c["level"], "auto", c["reason"])
        self.assertIn("조건 모두 통과", c["reason"])
        self.assertTrue(c["head"])

    def test_failed_conditions_are_named(self):
        self.assertEqual(self.cands[self.dirty]["level"], "manual")
        self.assertIn("못 넘은 조건: 변경 1개", self.cands[self.dirty]["reason"])
        self.assertIn("원격에 없는 커밋 1개", self.cands[self.unpushed]["reason"])
        reason = self.cands[self.precious]["reason"]
        self.assertIn("무시된 로컬 파일", reason)
        self.assertIn(".env.local", reason)

    def test_untracked_files_count_even_when_git_config_hides_them(self):
        c = self.cands[self.hidden]
        self.assertEqual(c["level"], "manual", c["reason"])
        self.assertIn("변경 1개", c["reason"])

    def test_failed_lookups_never_mean_clean(self):
        saved = C.cwd_paths
        C.cwd_paths = lambda: None
        try:
            c = by_path(C.worktree_candidates(config()))[self.clean]
        finally:
            C.cwd_paths = saved
        self.assertEqual(c["level"], "manual")
        self.assertIn("작업 폴더 조회 실패", c["reason"])
        saved = C.git_ok
        C.git_ok = lambda path, *a: (False, "") if a[0] == "status" else saved(path, *a)
        try:
            c = by_path(C.worktree_candidates(config()))[self.clean]
        finally:
            C.git_ok = saved
        self.assertEqual(c["level"], "manual")
        self.assertIn("git 상태 조회 실패", c["reason"])

    def test_regenerable_ignored_files_do_not_block(self):
        self.assertEqual(self.cands[self.regen]["level"], "auto", self.cands[self.regen]["reason"])

    def test_regen_extra_config(self):
        C.REGEN_EXTRA = C.pattern([r"(^|/)notes/"])
        try:
            self.assertEqual(C.precious_ignored(self.precious), [".env.local"])
        finally:
            C.REGEN_EXTRA = None

    def test_locked_worktree_is_kept(self):
        c = self.cands[self.locked]
        self.assertEqual(c["level"], "keep")
        self.assertIn("lock", c["reason"])

    def test_idle_hours_are_required(self):
        c = by_path(C.worktree_candidates(config(worktree_idle_hours=24)))[self.clean]
        self.assertEqual(c["level"], "manual")
        self.assertIn("손댄 지", c["reason"])
        self.assertIn("24시간 필요", c["reason"])

    def test_in_use_by_process_is_kept(self):
        saved = C.cwd_paths
        C.cwd_paths = lambda: [os.path.join(self.clean, "src")]
        try:
            c = by_path(C.worktree_candidates(config()))[self.clean]
        finally:
            C.cwd_paths = saved
        self.assertEqual(c["level"], "keep")
        self.assertIn("작업 폴더", c["reason"])

    def test_keep_items_are_never_cleaned(self):
        C_log, C.log = C.log, (lambda e: None)
        try:
            done = C.clean([self.cands[self.locked]], config(), dry_run=False)
        finally:
            C.log = C_log
        self.assertTrue(done[0]["result"].startswith("건너뜀"))
        self.assertTrue(os.path.isdir(self.locked))


@unittest.skipIf(git_version() < (2, 38), "git merge-tree --write-tree 는 2.38 부터")
class SquashLanded(unittest.TestCase):
    def test_squash_merged_branch_passes_and_later_edit_does_not(self):
        C.cwd_paths = lambda: []
        r = Repo("squash")
        wt = r.worktree("feature")
        for i in range(2):
            r.write(wt, "f%d.txt" % i, "v\n")
            sh(wt, "git", "add", "-A")
            sh(wt, "git", "commit", "-qm", "step %d" % i)
        sh(wt, "git", "push", "-q", "origin", "feat/feature")
        # 원격에서 squash 머지하고 브랜치를 지운 상황 — 커밋은 원격 어디에도 없지만 내용은 main 에 있다
        sh(r.main, "git", "merge", "-q", "--squash", "feat/feature")
        sh(r.main, "git", "commit", "-qm", "feature (squash)")
        sh(r.main, "git", "push", "-q", "origin", "main", ":feat/feature")
        sh(wt, "git", "fetch", "-q", "--prune")
        c = by_path(C.worktree_candidates(config()))[wt]
        self.assertEqual(c["level"], "auto", c["reason"])
        self.assertIn("squash", c["reason"])
        self.assertEqual(c["landed"], "origin/main")

        # 원격에 없는 새 내용을 더하면 다시 확인 후 정리로
        r.write(wt, "g.txt", "new\n")
        sh(wt, "git", "add", "-A")
        sh(wt, "git", "commit", "-qm", "more")
        c = by_path(C.worktree_candidates(config()))[wt]
        self.assertEqual(c["level"], "manual")
        self.assertIn("원격에 없는 커밋 3개", c["reason"])


class CleanByIds(unittest.TestCase):
    def test_only_chosen_ids_are_rejudged_and_removed(self):
        C.cwd_paths = lambda: []
        r = Repo("ids")
        gone = r.worktree("gone")
        stay = r.worktree("stay")
        cfg = config()
        cands = C.scan(cfg, ids={"wt:" + gone, "wt:/nowhere", "prune:/nowhere"})
        self.assertEqual([c["id"] for c in cands], ["wt:" + gone])
        done = C.clean(cands, cfg, dry_run=False)
        self.assertEqual(done[0]["result"], "ok")
        self.assertFalse(os.path.exists(gone))
        self.assertTrue(os.path.isdir(stay))
        with open(C.LOG, encoding="utf-8") as f:
            last = [json.loads(l) for l in f][-1]
        self.assertEqual((last["action"], last["branch"], last["head"]), ("clean", "feat/gone", cands[0]["head"]))
        # 폴더를 손으로 지운 등록은 prune 대상으로 고를 수 있다
        shutil.rmtree(stay)
        cands = C.scan(cfg, ids={"prune:" + r.main})
        self.assertEqual([c["kind"] for c in cands], ["prune"])

    def test_recheck_skips_when_a_commit_appears(self):
        C.cwd_paths = lambda: []
        r = Repo("recheck")
        wt = r.worktree("moving")
        cfg = config()
        cands = C.scan(cfg, ids={"wt:" + wt})
        r.write(wt, "late.txt", "x\n")
        sh(wt, "git", "add", "-A")
        sh(wt, "git", "commit", "-qm", "late")
        done = C.clean(cands, cfg, dry_run=False)
        self.assertIn("커밋", done[0]["result"])
        self.assertTrue(os.path.isdir(wt))

    def test_dry_run_period_only_records(self):
        C.cwd_paths = lambda: []
        r = Repo("dry")
        wt = r.worktree("trial")
        # 사용자가 기한 없이 dry-run 으로 둔 것은 긴급 정리도 넘지 않는다
        cfg = config(worktree_mode="dry-run", worktree_dry_run_until=None)
        cands = C.scan(cfg, ids={"wt:" + wt})
        for emergency in (False, True):
            done = C.clean(cands, cfg, dry_run=False, scheduled=True, emergency=emergency)
            self.assertEqual(done[0]["result"], "dry-run")
        self.assertTrue(os.path.isdir(wt))
        # install 이 정한 시험 기간이면 긴급 정리는 지운다
        cfg = config(worktree_mode="dry-run", worktree_dry_run_until=int(time.time()) + 3600)
        done = C.clean(cands, cfg, dry_run=False, scheduled=True, emergency=True)
        self.assertEqual(done[0]["result"], "ok")
        self.assertFalse(os.path.exists(wt))


class Config(unittest.TestCase):
    def test_user_keys_override_and_bad_shapes_fall_back(self):
        os.makedirs(C.STATE_DIR, exist_ok=True)
        with open(C.CONFIG, "w") as f:
            json.dump({"thresholds": {"disk_free_gb": 5}, "scan_workers": "many", "caches": [["x", "~/x"], 3]}, f)
        try:
            cfg = C.load_config()
        finally:
            os.remove(C.CONFIG)
        self.assertEqual(cfg["thresholds"]["disk_free_gb"], 5)
        self.assertEqual(cfg["thresholds"]["mem_free_pct"], 20)
        self.assertEqual(cfg["scan_workers"], 6)
        self.assertEqual(cfg["caches"], [["x", "~/x", C.REFETCH, []]])

    def test_dry_run_ends_after_until(self):
        with open(C.CONFIG, "w") as f:
            json.dump({"worktree_mode": "dry-run", "worktree_dry_run_until": int(time.time()) - 1}, f)
        try:
            self.assertEqual(C.load_config()["worktree_mode"], "auto")
        finally:
            os.remove(C.CONFIG)

    def test_data_lives_under_hm_data_dir(self):
        self.assertEqual(C.STATE_DIR, os.path.join(DATA, "system-cleanup"))


class ScheduledCopy(unittest.TestCase):
    def test_copy_is_made_on_install_and_refreshed_only_when_present(self):
        if os.path.exists(C.SCHEDULED):
            os.remove(C.SCHEDULED)
        C.sync_scheduled()
        self.assertFalse(os.path.exists(C.SCHEDULED))  # 설치 전에는 만들지 않는다
        C.sync_scheduled(force=True)
        with open(C.SCHEDULED, "rb") as a, open(SCRIPT, "rb") as b:
            self.assertEqual(a.read(), b.read())
        with open(C.SCHEDULED, "w") as f:
            f.write("old")
        os.utime(C.SCHEDULED, (0, 0))  # 사본이 더 옛 판
        C.sync_scheduled()
        with open(C.SCHEDULED, "rb") as a, open(SCRIPT, "rb") as b:
            self.assertEqual(a.read(), b.read())
        # 옛 플러그인 판으로 실행해도 더 새 사본을 되돌리지 않는다
        with open(C.SCHEDULED, "w") as f:
            f.write("newer")
        os.utime(C.SCHEDULED, (time.time() + 3600,) * 2)
        C.sync_scheduled()
        with open(C.SCHEDULED) as f:
            self.assertEqual(f.read(), "newer")


class EmergencyWatch(unittest.TestCase):
    def test_low_disk_cleans_auto_worktrees_even_in_dry_run(self):
        calls, notes = [], []
        saved = {k: getattr(C, k) for k in ("status", "scan", "clean", "notify", "processes", "process_candidates")}
        st = {"os": "Linux", "mem_free_pct": 50, "swap_total_mb": 0, "swap_used_pct": 0, "swap_used_mb": 0,
              "disk_free_gb": 5.0, "pressure": None, "apps": []}
        C.status = lambda procs=None: dict(st)
        C.processes = lambda: []
        C.process_candidates = lambda cfg, procs: []
        C.scan = lambda cfg, st=None, ids=None: [
            {"id": "wt:a", "kind": "worktree", "level": "auto", "bytes": 10, "label": "a"},
            {"id": "wt:b", "kind": "worktree", "level": "manual", "bytes": 10, "label": "b"},
            {"id": "proc:1", "kind": "daemon", "level": "auto", "bytes": 10, "label": "p"}]
        C.clean = lambda cands, cfg, dry_run, scheduled=False, emergency=False: calls.append(
            ([c["id"] for c in cands], emergency)) or [dict(c, result="ok") for c in cands]
        C.notify = lambda t, m: notes.append(t)
        with open(C.STATE, "w") as f:
            json.dump({"last_cleanup": time.time()}, f)  # 하루 정리는 이미 함
        with open(C.CONFIG, "w") as f:
            json.dump({"worktree_mode": "dry-run"}, f)
        try:
            C._watch()
        finally:
            for k, v in saved.items():
                setattr(C, k, v)
            os.remove(C.CONFIG)
        self.assertEqual(calls[0], (["wt:a"], True))
        self.assertIn("디스크 긴급 정리", notes)
        with open(C.STATE) as f:
            self.assertIn("last_emergency", json.load(f))


if __name__ == "__main__":
    try:
        unittest.main(verbosity=1)
    finally:
        shutil.rmtree(TMP, ignore_errors=True)
