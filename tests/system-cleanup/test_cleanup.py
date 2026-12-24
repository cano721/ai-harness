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
BIN = os.path.join(TMP, "bin")
for d in (HOME, DATA, WORK, BIN):
    os.makedirs(d)
# 개발 PC 의 실제 gh·Orca 를 부르지 않게 늘 실패하는 가짜를 PATH 앞에 둔다(PR 확인 불가 → git 추정, git 으로 삭제)
for tool in ("gh", "orca", "orca-ide"):
    with open(os.path.join(BIN, tool), "w") as f:
        f.write("#!/bin/sh\nexit 1\n")
    os.chmod(os.path.join(BIN, tool), 0o755)
for key in ("ORCA_CLI_COMMAND", "ORCA_DEV_REPO_ROOT", "ATLASSIAN_USER", "BITBUCKET_API_TOKEN"):
    os.environ.pop(key, None)
# 윈도우의 expanduser 는 HOME 이 아니라 USERPROFILE 을 본다
os.environ.update({"HOME": HOME, "USERPROFILE": HOME, "HM_DATA_DIR": DATA, "GIT_CONFIG_GLOBAL": os.path.join(TMP, "gitconfig"),
                   "GIT_CONFIG_NOSYSTEM": "1", "PATH": BIN + os.pathsep + os.environ["PATH"],
                   "HARNESS_CLAUDE_SETTINGS": os.path.join(TMP, "claude-settings.json")})
os.environ.pop("CLAUDE_CONFIG_DIR", None)
with open(os.environ["GIT_CONFIG_GLOBAL"], "w") as f:
    f.write("[user]\n\tname = Test\n\temail = test@example.com\n[init]\n\tdefaultBranch = main\n")

spec = importlib.util.spec_from_file_location("cleanup", SCRIPT)
C = importlib.util.module_from_spec(spec)
spec.loader.exec_module(C)


class _NoSchedulers(object):
    """테스트가 실제 예약 실행(crontab·launchd·systemd·작업 스케줄러)을 건드리지 못하게 하는 안전망.
    모듈이 subprocess 를 직접 부르는 곳(install·uninstall)까지 막는다."""
    BLOCKED = {"crontab", "launchctl", "systemctl", "schtasks"}

    def __getattr__(self, name):
        return getattr(subprocess, name)

    def run(self, args, *a, **k):
        if args and os.path.basename(str(args[0])) in self.BLOCKED:
            raise AssertionError("test tried to run %s" % args[0])
        return subprocess.run(args, *a, **k)


C.subprocess = _NoSchedulers()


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
            f.write("node_modules/\n.env.local\n__ENV.js\nnotes/\ntmp/\nbin/\nout/\nlogs/\nobj/\n.pytest_cache/\n.yarn/cache/\n.yarn/install-state.gz\n")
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
        r.write(cls.regen, ".pytest_cache/v/x", "x\n")
        cls.scratch = r.worktree("scratch")
        r.write(cls.scratch, "tmp/plan.md", "memo\n")  # 이름은 흔해도 직접 만든 무시 파일일 수 있다
        r.write(cls.scratch, "bin/run-local.sh", "echo\n")
        for d in ("out", "logs", "obj"):
            w = r.worktree("scratch-" + d)
            r.write(w, d + "/mine.txt", "x\n")
            setattr(cls, "scratch_" + d, w)
        cls.hidden = r.worktree("hidden")
        sh(cls.hidden, "git", "config", "status.showUntrackedFiles", "no")  # 새 파일을 숨기는 사용자 설정
        r.write(cls.hidden, "new.txt", "not committed\n")
        cls.locked = r.worktree("locked")
        sh(r.main, "git", "worktree", "lock", cls.locked)
        cls.yarn = r.worktree("yarn")
        cls.yarn_precious = r.worktree("yarn-precious")
        for w in (cls.yarn, cls.yarn_precious):
            r.write(w, ".yarn/cache/pkg-npm-1.0.0.zip", "zip\n")
            r.write(w, ".yarn/install-state.gz", "state\n")
            r.write(w, "node_modules/x/index.js", "x\n")
        r.write(cls.yarn_precious, ".env.local", "KEY=1\n")
        cls.cands = by_path(C.worktree_candidates(config()))

    def test_clean_worktree_is_auto(self):
        c = self.cands[self.clean]
        self.assertEqual(c["level"], "auto", c["reason"])
        self.assertIn("조건 모두 통과", c["reason"])
        self.assertTrue(c["head"])

    def test_failed_conditions_are_named(self):
        self.assertEqual(self.cands[self.dirty]["level"], "manual")
        self.assertIn("못 넘은 조건: 커밋 안 한 변경 1개", self.cands[self.dirty]["reason"])
        self.assertIn("원격에 없는 커밋 1개", self.cands[self.unpushed]["reason"])
        reason = self.cands[self.precious]["reason"]
        self.assertIn("무시된 로컬 파일", reason)
        self.assertIn(".env.local", reason)

    def test_yarn_berry_cache_is_regenerable(self):
        # yarn berry 의 .yarn/cache 는 install 로 다시 생기므로 무시 파일로 막지 않는다
        c = self.cands[self.yarn]
        self.assertEqual(c["level"], "auto", c["reason"])

    def test_yarn_cache_does_not_hide_precious_files(self):
        # .yarn/cache 를 재생성 대상으로 봐도 같이 있는 .env.local 은 계속 막는다
        c = self.cands[self.yarn_precious]
        self.assertEqual(c["level"], "manual", c["reason"])
        self.assertIn(".env.local", c["reason"])
        self.assertNotIn(".yarn", c["reason"])  # git 이 .yarn/ 로 접어 보여 줄 때도 잡는다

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
        saved = C.safety.git
        C.safety.git = lambda path, *a: (None, "") if a[0] == "status" else saved(path, *a)
        try:
            c = by_path(C.worktree_candidates(config()))[self.clean]
        finally:
            C.safety.git = saved
        self.assertEqual(c["level"], "manual")
        self.assertIn("git 상태 조회 실패", c["reason"])

    def test_regenerable_ignored_files_do_not_block(self):
        self.assertEqual(self.cands[self.regen]["level"], "auto", self.cands[self.regen]["reason"])

    def test_ambiguous_ignored_dirs_block_auto_removal(self):
        c = self.cands[self.scratch]
        self.assertEqual(c["level"], "manual", c["reason"])
        self.assertIn("tmp/", c["reason"])
        self.assertIn("bin/", c["reason"])
        for d in ("out", "logs", "obj"):
            c = self.cands[getattr(self, "scratch_" + d)]
            self.assertEqual(c["level"], "manual", (d, c["reason"]))

    def test_regen_extra_config(self):
        c = by_path(C.worktree_candidates(config(regen_extra=[r"(^|/)notes/"])))[self.precious]
        self.assertIn(".env.local", c["reason"])
        self.assertNotIn("notes/", c["reason"])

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


H = 3600
JAVA = "/usr/lib/jvm/bin/java -Xmx512m -cp gradle.jar "


def proc(pid, cmd, age=2 * H, ppid=1, cpu=0.0, orphan=None):
    return {"pid": pid, "ppid": ppid, "age": age, "cpu_avg": cpu, "mem": 100 << 20, "cmd": cmd,
            "orphan": ppid in (0, 1) if orphan is None else orphan}


class Stub(object):
    """모듈 함수를 잠시 바꿨다가 되돌린다 — 실제 프로세스·포트를 보지 않게."""

    def __init__(self, **fns):
        self.fns = fns

    def __enter__(self):
        self.saved = {k: getattr(C, k) for k in self.fns}
        for k, v in self.fns.items():
            setattr(C, k, v)

    def __exit__(self, *a):
        for k, v in self.saved.items():
            setattr(C, k, v)


class ProcessSelection(unittest.TestCase):
    """끄는 대상은 부모가 끝났고(데몬은 연결 없음) 쉬는 개발 도구뿐이다. 조회가 실패하면 아무것도 고르지 않는다."""

    def pick(self, procs, tcp=frozenset(), established=frozenset(), busy_cpu=(), unit=lambda pid: "", **over):
        def tcp_pids(established_only=False):
            return established if established_only else tcp
        with Stub(tcp_pids=tcp_pids, recent_cpu=lambda pid, s=2: 5.0 if pid in busy_cpu else 0.0, warn=lambda m: None,
                  service_unit=unit):
            cfg = C.load_config()
            cfg.update(over)
            return {c["pid"]: c for c in C.process_candidates(cfg, procs)}

    def test_orphan_idle_dev_server_is_auto(self):
        got = self.pick([proc(10, "node /app/node_modules/.bin/next-server --port 3000")])
        self.assertEqual(got[10]["level"], "auto")
        self.assertEqual(got[10]["kind"], "orphan")

    def test_live_parent_young_busy_or_unmatched_are_not_picked(self):
        got = self.pick([
            proc(11, "next-server", ppid=500),                    # 부모 살아 있음
            proc(12, "next-server", age=10 * 60),                 # 1시간 안 됨
            proc(13, "next-server", cpu=3.0),                     # 누적 CPU 일함
            proc(14, "next-server"),                              # 최근 2초 일함
            proc(15, "/Applications/Security.app/agent --watch-files"),  # 패턴 밖
            proc(16, "python3 tool.py a b c --note next-server"),  # 앞 네 토큰 뒤 인자에만 이름
        ], busy_cpu={14})
        self.assertEqual(got, {})

    def test_port_held_by_child_keeps_the_parent(self):
        got = self.pick([proc(20, "nodemon next dev"), proc(21, "node server.js", ppid=20)], tcp={21})
        self.assertNotIn(20, got)

    def test_watch_tools_are_manual_only_after_watch_idle_hours(self):
        got = self.pick([proc(30, "node /x/tsc --watch", age=13 * H), proc(31, "node /x/tsc --watch", age=2 * H)])
        self.assertEqual(got[30]["level"], "manual")
        self.assertNotIn(31, got)

    def test_java_matches_only_the_main_class_not_the_classpath(self):
        got = self.pick([
            proc(42, "/usr/bin/java -cp /opt/lib/turbo-1.0.jar:/opt/lib/webpack-x.jar com.acme.App --serve"),
            proc(43, "/usr/bin/java -Xmx1g -jar /tmp/surefire123/surefirebooter456.jar /tmp/x 1"),
            proc(44, "/usr/bin/java -cp /x/GradleDaemon-tools.jar com.acme.Other", ppid=400),
        ])
        self.assertEqual(sorted(got), [43])

    def test_service_managed_orphans_are_not_picked(self):
        procs = [proc(45, "node /srv/node_modules/.bin/vite build"), proc(46, "node /w/node_modules/.bin/vite build")]
        got = self.pick(procs, unit=lambda pid: "com.acme.vite-agent" if pid == 45 else "")
        self.assertEqual(sorted(got), [46])
        self.assertEqual(self.pick(procs, unit=lambda pid: None), {})  # 서비스 조회 실패면 이번 회차는 아무것도 안 끈다

    def test_unreadable_cgroup_is_a_failed_lookup(self):
        def opener(err):
            def f(*a, **k):
                raise err
            return f
        import builtins
        saved_os, saved_open = C.OS, builtins.open
        C.OS = "Linux"
        try:
            builtins.open = opener(PermissionError(13, "denied"))
            self.assertIsNone(C.service_unit(12345))
            builtins.open = opener(FileNotFoundError(2, "gone"))
            self.assertEqual(C.service_unit(12345), "")
        finally:
            C.OS, builtins.open = saved_os, saved_open

    def test_java_module_equals_form(self):
        self.assertEqual(C.head("/usr/bin/java --module=com.acme/com.acme.Main vite"), "/usr/bin/java com.acme/com.acme.Main vite")
        self.assertEqual(C.head("/usr/bin/java --source 21 /x/App.java"), "/usr/bin/java /x/App.java")

    def test_linux_service_unit_comes_from_cgroup(self):
        self.assertEqual(C.unit_from_cgroup("0::/user.slice/user-1000.slice/user@1000.service/app.slice/vite.service\n"),
                         "vite.service")
        self.assertEqual(C.unit_from_cgroup("0::/user.slice/user-1000.slice/user@1000.service/app.slice/"
                                            "app-org.gnome.Terminal.slice/vte-spawn-1.scope\n"), "")
        self.assertEqual(C.unit_from_cgroup("0::/user.slice/user-1000.slice/user@1000.service/init.scope\n"), "")

    def test_failed_port_lookup_picks_nothing(self):
        got = self.pick([proc(40, "next-server"), proc(41, JAVA + "org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.5")],
                        tcp=None, established=None)
        self.assertEqual(got, {})

    def test_idle_unconnected_build_daemon_is_auto(self):
        daemon = JAVA + "org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.5"
        got = self.pick([proc(50, daemon, ppid=400), proc(51, daemon, ppid=400), proc(52, daemon, ppid=400, age=10 * 60),
                         proc(53, 'claude -p "why is GradleDaemon slow"', ppid=400)], established={51})
        self.assertEqual(got[50]["kind"], "daemon")
        self.assertEqual(sorted(got), [50])  # 연결 있음·막 뜸·인자에만 이름이 있는 것은 빼고

    def test_empty_patterns_pick_nothing(self):
        got = self.pick([proc(60, "next-server")], dev_process_patterns=[], watch_patterns=[], daemon_patterns=[])
        self.assertEqual(got, {})

    def test_recheck_before_kill(self):
        c = {"kind": "orphan", "pid": 70, "cmd": "next-server", "level": "auto"}
        with Stub(proc_cmd=lambda pid: ""):
            self.assertEqual(C.recheck(c, {}), "이미 끝남")
        with Stub(proc_cmd=lambda pid: "vim notes.txt"):
            self.assertIn("다른 프로세스", C.recheck(c, {}))
        with Stub(proc_cmd=lambda pid: "next-server", processes=lambda: [], tcp_pids=lambda established_only=False: None):
            self.assertIn("포트 조회 실패", C.recheck(c, {}))
        with Stub(proc_cmd=lambda pid: "next-server", processes=lambda: [], tcp_pids=lambda established_only=False: {70}):
            self.assertEqual(C.recheck(c, {}), "다시 쓰는 중")

    def recheck_with(self, c, row, cmd="next-router-worker"):
        """같은 pid 행을 processes() 로 돌려주는 스텁 아래에서 recheck 한 결과."""
        with Stub(proc_cmd=lambda pid: cmd, processes=lambda: [row] if row else [],
                  tcp_pids=lambda established_only=False: set(), recent_cpu=lambda pid, s=2: 0.0):
            return C.recheck(c, {})

    def test_recheck_passes_when_only_trailing_space_differs(self):
        # ps 줄을 split(None, 5) 로 나눠 cmd 끝에 공백이 남아도, strip 된 proc_cmd 와 같은 프로세스로 본다
        ps_line = " 4242     1 3-00:00:00   0:00.01 204800 next-router-worker \n"
        saved_os = C.OS
        C.OS = "Darwin"
        try:
            with Stub(run=lambda args, timeout=60: ps_line if args[:2] == ["ps", "-axo"] else ""):
                rows = C.processes()
        finally:
            C.OS = saved_os
        got = self.pick(rows)
        self.assertEqual(got[4242]["kind"], "orphan")
        self.assertEqual(self.recheck_with(got[4242], rows[0]), "")  # 빈 문자열 = 건너뛸 이유 없음
        # 재사용 판정에 쓸 시작 시각이 ps 행에서 후보까지 실린다(etime 3일 전)
        self.assertAlmostEqual(rows[0]["start"], time.time() - 3 * 24 * 3600, delta=5)
        self.assertEqual(got[4242]["start"], rows[0]["start"])

    def test_recheck_skips_when_start_time_differs(self):
        # 명령이 같아도 시작 시각이 크게 다르면 pid 가 재사용된 다른 프로세스다
        t0 = time.time() - 2 * H
        c = {"kind": "orphan", "pid": 4242, "cmd": "next-router-worker", "level": "auto", "start": t0}
        row = dict(proc(4242, "next-router-worker"), start=t0 + 3600)
        self.assertIn("다른 프로세스", self.recheck_with(c, row))

    def test_recheck_tolerates_small_start_drift(self):
        # ps 경과 시간 반올림 때문에 생기는 몇 초 차이는 같은 프로세스로 본다
        t0 = time.time() - 2 * H
        c = {"kind": "orphan", "pid": 4242, "cmd": "next-router-worker", "level": "auto", "start": t0}
        row = dict(proc(4242, "next-router-worker"), start=t0 + 2)
        self.assertEqual(self.recheck_with(c, row), "")


class CacheCleaning(unittest.TestCase):
    def setUp(self):
        self.cache = os.path.join(TMP, "cache-%d" % id(self))
        self.outside = os.path.join(TMP, "outside-%d" % id(self))
        os.makedirs(os.path.join(self.cache, "deep", "er"))
        os.makedirs(self.outside)
        Repo.write(self.cache, "deep/er/blob.bin", "x" * 100)
        Repo.write(self.outside, "keep.txt", "mine\n")
        os.symlink(self.outside, os.path.join(self.cache, "link"))

    def test_empty_dir_keeps_folder_and_does_not_follow_links(self):
        C.empty_dir(self.cache)
        self.assertTrue(os.path.isdir(self.cache))
        self.assertEqual(os.listdir(self.cache), [])
        self.assertTrue(os.path.exists(os.path.join(self.outside, "keep.txt")))

    def test_cache_in_use_is_skipped(self):
        c = {"id": "cache:" + self.cache, "kind": "cache", "level": "manual", "label": "g", "bytes": 1,
             "path": self.cache, "busy": ["gradle"]}
        with Stub(processes=lambda: [proc(80, JAVA + "org.gradle.launcher.GradleMain build")], log=lambda e: None):
            done = C.clean([c], config(), dry_run=False)
        self.assertIn("쓰는 프로그램이 떠 있음", done[0]["result"])
        self.assertTrue(os.listdir(self.cache))
        with Stub(processes=lambda: [proc(81, "vim a.txt")], log=lambda e: None):
            done = C.clean([c], config(), dry_run=False)
        self.assertEqual(done[0]["result"], "ok")
        self.assertEqual(os.listdir(self.cache), [])


class CachePathGuard(unittest.TestCase):
    def test_home_root_and_home_ancestors_are_never_emptied(self):
        for p in ("~", "/", os.path.dirname(HOME), "~/"):
            self.assertTrue(C.unsafe_cache_path(os.path.realpath(os.path.expanduser(p))), p)
        self.assertFalse(C.unsafe_cache_path(os.path.join(HOME, ".npm", "_cacache")))
        os.makedirs(os.path.join(HOME, "big"), exist_ok=True)
        with Stub(dir_size=lambda p: 10 << 30, warn=lambda m: None):
            got = C.cache_candidates(config(caches=[["home", "~", "x", []], ["big", "~/big", "x", []]], cache_min_gb=1))
        self.assertEqual([c["label"] for c in got], ["big (~/big)"])


    def test_case_variant_of_home_is_unsafe_on_case_insensitive_disks(self):
        variant = HOME[:-1] + HOME[-1].swapcase()
        if not os.path.isdir(variant):
            self.skipTest("대소문자를 가리는 파일 시스템")
        self.assertTrue(C.unsafe_cache_path(variant))
        self.assertTrue(C.unsafe_cache_path(os.path.dirname(variant).upper()))

    def test_running_maven_build_keeps_its_cache(self):
        mvn = ("/usr/bin/java -classpath /opt/maven/boot/plexus-classworlds.jar -Dmaven.home=/opt/maven "
               "org.codehaus.plexus.classworlds.launcher.Launcher install")
        self.assertTrue(C.cache_busy([r"\bmvn\b", "maven", r"\bidea\b"], [proc(90, mvn)]))


class GitTooOld(unittest.TestCase):
    def test_squash_check_is_skipped_with_one_warning(self):
        warned = []
        W = C.safety
        settings, saved = W.settings_from(config()), W.run
        W._WRITE_TREE = None
        W.run = lambda args, **k: (0, "git version 2.30.1\n" if args[:2] == ["git", "--version"] else "", "")
        try:
            self.assertEqual(W.landed_on(TMP, "feat/x", settings, warned.append), "")
            self.assertEqual(W.landed_on(TMP, "feat/y", settings, warned.append), "")
        finally:
            W.run, W._WRITE_TREE = saved, None
        self.assertEqual(len(warned), 1)
        self.assertIn("2.38", warned[0])


class CleanPreview(unittest.TestCase):
    """clean 은 기본이 미리 보기다. 실제로 지우거나 끄는 것은 --yes 를 붙였을 때만."""

    def run_main(self, *argv):
        import io
        from contextlib import redirect_stdout
        out = io.StringIO()
        saved = sys.argv
        sys.argv = ["cleanup.py"] + list(argv)
        try:
            with redirect_stdout(out):
                C.main()
        finally:
            sys.argv = saved
        return out.getvalue()

    def test_clean_without_yes_only_lists(self):
        C.cwd_paths = lambda: []
        r = Repo("preview")
        wt = r.worktree("p")
        with Stub(status=lambda procs=None: {"swap_used_mb": 0, "disk_free_gb": 1.0, "mem_free_pct": 50, "top": []}):
            out = self.run_main("clean", "--ids", "wt:" + wt)
            self.assertTrue(os.path.isdir(wt))
            self.assertIn("미리 보기", out)
            self.assertIn("--yes", out)
            out = self.run_main("clean", "--ids", "wt:" + wt, "--yes")
        self.assertFalse(os.path.exists(wt), out)


class Trial(unittest.TestCase):
    def test_install_starts_a_trial_for_processes_and_worktrees(self):
        user = C.start_trial({})
        week = int(time.time()) + 7 * 86400
        for k in ("process", "worktree"):
            self.assertEqual(user[k + "_mode"], "dry-run")
            self.assertAlmostEqual(user[k + "_dry_run_until"], week, delta=5)
        self.assertNotIn("schedule_declined", C.start_trial({"schedule_declined": True}))
        # 사용자가 이미 정한 값은 덮지 않는다
        self.assertEqual(C.start_trial({"process_mode": "auto"})["process_mode"], "auto")

    def test_process_trial_only_records_scheduled_kills(self):
        c = {"id": "proc:9", "kind": "orphan", "level": "auto", "label": "p", "bytes": 1, "pid": 9, "cmd": "x"}
        cfg = config(process_mode="dry-run", process_dry_run_until=int(time.time()) + 3600)
        with Stub(log=lambda e: None, kill_proc=lambda pid: self.fail("killed during trial")):
            done = C.clean([c], cfg, dry_run=False, scheduled=True, emergency=True)
        self.assertEqual(done[0]["result"], "dry-run")

    def test_process_trial_ends_after_until(self):
        with open(C.CONFIG, "w") as f:
            json.dump({"process_mode": "dry-run", "process_dry_run_until": int(time.time()) - 1}, f)
        try:
            self.assertEqual(C.load_config()["process_mode"], "auto")
        finally:
            os.remove(C.CONFIG)

    def test_linux_install_without_systemd_or_cron_fails_cleanly(self):
        import io
        from contextlib import redirect_stdout
        saved_os, saved_which = C.OS, shutil.which
        C.OS = "Linux"
        shutil.which = lambda name, *a, **k: None
        out = io.StringIO()
        try:
            with Stub(run=lambda args, timeout=60: "", run_ok=lambda args, timeout=60: (False, ""),
                      sync_scheduled=lambda force=False: None), redirect_stdout(out):
                C.install(config())
        finally:
            C.OS, shutil.which = saved_os, saved_which
            if os.path.exists(C.CONFIG):
                os.remove(C.CONFIG)
        self.assertIn("실패", out.getvalue())
        self.assertIn("cron", out.getvalue())

    def test_decline_never_overwrites_a_broken_config(self):
        with open(C.CONFIG, "w") as f:
            f.write("{broken")
        try:
            with Stub(warn=lambda m: None):
                self.assertFalse(C.record_decline())
            with open(C.CONFIG) as f:
                self.assertEqual(f.read(), "{broken")
        finally:
            os.remove(C.CONFIG)
        with open(C.CONFIG, "w") as f:
            json.dump({"interval_min": 30}, f)
        try:
            self.assertTrue(C.record_decline())
            with open(C.CONFIG) as f:
                self.assertEqual(json.load(f), {"interval_min": 30, "schedule_declined": True})
        finally:
            os.remove(C.CONFIG)

    def test_preview_tells_trial_from_user_dry_run(self):
        c = {"kind": "worktree", "level": "auto"}
        self.assertIn("시험 기간", C.preview_result(c, config(worktree_mode="dry-run", worktree_dry_run_until=time.time() + 60), True))
        self.assertIn("dry-run 설정", C.preview_result(c, config(worktree_mode="dry-run", worktree_dry_run_until=None), True))
        self.assertEqual(C.preview_result(c, config(worktree_mode="dry-run"), False), "할 일")

    def test_report_says_whether_the_user_was_asked(self):
        off = lambda args, timeout=60: ""
        with Stub(run=off, run_ok=lambda args, timeout=60: (False, "")):
            self.assertIn("아직 묻지 않음", C.scheduled_state(config()))
            self.assertIn("사용자가 끔", C.scheduled_state(config(schedule_declined=True)))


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
