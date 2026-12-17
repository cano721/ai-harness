"""/issue story-sync 번들 스크립트 story_sync.py 회귀(#1228 AC-1~AC-8).

    python3 -I -B test_story_sync.py <skills/issue/scripts>

트래커는 fake_tracker.py(어댑터 자리) 또는 실제 issue-source.sh + fake_remote.py(gh·HTTP 자리)로 바꾼다. 임시 파일은 TEST_TMP 아래에만 둔다.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile

SCRIPT = os.path.join(os.path.abspath(sys.argv.pop(1)), "story_sync.py")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
WRITES = ("set_body", "attach", "set_record")
PNG = b"\x89PNG earn v1"


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as fh:
        fh.write(data if isinstance(data, bytes) else data.encode("utf-8"))


def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def git(repo, *args):
    subprocess.run(["git", "-C", repo, "-c", "user.name=acme", "-c", "user.email=test@example.com", *args],
                   check=True, capture_output=True, timeout=60)


class Base(unittest.TestCase):
    source = "github"

    def setUp(self):
        self.tmp = tempfile.mkdtemp(dir=os.environ.get("TEST_TMP") or None)
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.root = os.path.join(self.tmp, "root")
        self.state_file = os.path.join(self.tmp, "state.json")
        self.log = os.path.join(self.tmp, "calls.log")
        write(self.log, "")
        self.set_state(source=self.source, body="", attachments=[], record=None)
        self.put("card.md", "### 적립\n\n- 요구: 적립한다\n")
        self.put("body.md", "## 요구\n\n적립 - 한다\n\n{{image:earn}}\n\n끝\n")
        self.put("policy.md", "1% 적립\n")
        self.put("policy2.md", "환불\n")
        self.put("img/earn.png", PNG)
        self.put("proto/index.html", "<p>v1</p>")
        self.put("proto/css/a.css", "a{}")
        image = {"name": "earn", "file": "img/earn.png", "alt": "적립 화면"}
        folder = {"dir": "proto"}
        if self.source == "github":
            image["url"] = "https://example.com/earn-1.png"
            folder["url"] = "https://example.com/proto-1.zip"
        self.spec = {"ref": "#42", "card": {"id": "docs/prd.md#적립", "text_file": "card.md"}, "body_file": "body.md",
                     "images": [image], "attachments": [folder],
                     "policies": [{"id": "policies/a.md#1", "text_file": "policy.md"},
                                  {"id": "policies/b.md#2", "text_file": "policy2.md"}]}

    def put(self, rel, data):
        write(os.path.join(self.root, rel), data)

    def set_state(self, **kw):
        write(self.state_file, json.dumps(kw, ensure_ascii=False))

    def state(self):
        return json.loads(read(self.state_file))

    def update_state(self, **kw):
        self.set_state(**dict(self.state(), **kw))

    def calls(self, writes_only=True):
        got = [x for x in read(self.log).splitlines() if x]
        return [x for x in got if x.split()[0] in WRITES] if writes_only else got

    def clear_log(self):
        write(self.log, "")

    def run_cli(self, *args, env=None, cwd=None):
        full = dict(os.environ, HM_STORY_SYNC_SOURCE=os.path.join(HERE, "fake_tracker.py"), FAKE_STATE=self.state_file,
                    HM_STORY_SYNC_LOG=self.log, **(env or {}))
        r = subprocess.run([sys.executable, "-I", "-B", SCRIPT, *args], capture_output=True, text=True,
                           encoding="utf-8", cwd=cwd or self.root, env=full, timeout=120)
        self.assertNotIn("Traceback", r.stderr)
        return r

    def sync(self, command, *args, rc=0, **kw):
        write(os.path.join(self.root, "spec.json"), json.dumps(self.spec, ensure_ascii=False))
        r = self.run_cli(command, "--spec", "spec.json", "--root", self.root, "--format", "json", *args, **kw)
        self.assertEqual(rc, r.returncode, r.stdout + r.stderr)
        return json.loads(r.stdout) if r.stdout.strip() else {"stderr": r.stderr}

    def first_apply(self):
        plan = self.sync("plan")
        self.assertEqual("first_sync", plan["state"])
        done = self.sync("apply", "--confirm", plan["plan_id"])
        self.clear_log()
        return done

    def changed(self, plan):
        return sorted((c["kind"], c["id"], c["change"]) for c in plan["changes"])


class Github(Base):
    # AC-1: 바뀐 것이 없으면 쓰기 0건. 본문 표현만 다르거나 카드에 이슈 줄만 생겨도 같다.
    def test_rerun_without_changes_writes_nothing(self):
        done = self.first_apply()
        self.assertEqual(["set_body"], [w["action"] for w in done["sent"]])
        body = self.state()["body"]
        self.assertTrue(body.startswith("<!-- ai-harness:story docs/prd.md#적립 -->\n"), body)
        self.assertIn("![적립 화면](https://example.com/earn-1.png)", body)
        self.assertIn("(https://example.com/proto-1.zip)", body)
        last = body.rstrip("\n").splitlines()[-1]
        self.assertRegex(last, r"^<!-- ai-harness:story-sync \{.*\} -->$")
        for leaked in ("docs/prd.md", "policies/a", "proto", "earn.png", "example.com"):
            self.assertNotIn(leaked, last)
        self.put("body.md", "## 요구\n\n같은 뜻의 다른 표현\n")
        self.put("card.md", "### 적립\n이슈: #42\n\n- 요구: 적립한다\n")
        self.assertEqual("unchanged", self.sync("plan")["state"])
        done = self.sync("apply", "--confirm", "anything")
        self.assertEqual(("unchanged", []), (done["state"], done["sent"]))
        self.update_state(body=body.replace("\n", "\r\n") + "\r\n")
        self.assertEqual("unchanged", self.sync("plan")["state"])
        self.assertEqual([], self.calls())

    # AC-3: plan은 읽기만, apply는 확인값이 맞을 때만 계획대로 쓴다.
    def test_preview_and_confirmation(self):
        plan = self.sync("plan", "--out-body", os.path.join(self.tmp, "out.md"))
        self.assertEqual(plan["body"], read(os.path.join(self.tmp, "out.md")))
        self.assertIn("+적립 - 한다", plan["diff"])
        self.assertEqual(plan["plan_id"], self.sync("plan")["plan_id"])
        self.sync("apply", rc=2)
        self.sync("apply", "--confirm", "wrong", rc=1)
        self.put("policy.md", "2% 적립\n")
        self.sync("apply", "--confirm", plan["plan_id"], rc=1)
        self.put("policy.md", "1% 적립\n")
        self.update_state(body="사람이 방금 고침")
        self.sync("apply", "--confirm", plan["plan_id"], rc=1)
        self.assertEqual([], self.calls())
        self.update_state(body="")
        done = self.sync("apply", "--confirm", plan["plan_id"])
        self.assertEqual([w["action"] for w in plan["writes"]], [w["action"] for w in done["sent"]])
        self.assertEqual(1, len(self.calls()))
        self.assertEqual(plan["body"].rstrip(), self.state()["body"].rstrip())

    def test_out_body_does_not_overwrite_an_input(self):
        before = read(os.path.join(self.root, "body.md"))
        self.sync("plan", "--out-body", os.path.join(self.root, "body.md"), rc=2)
        self.assertEqual(before, read(os.path.join(self.root, "body.md")))

    # AC-4: 바꾼 항목만 바뀐 것으로 나온다.
    def test_only_the_changed_item_is_listed(self):
        self.first_apply()
        cases = [("card.md", "### 적립\n\n- 요구: 바뀜\n", ("card", "docs/prd.md#적립")), ("img/earn.png", b"v2", ("image", "earn")),
                 ("proto/css/a.css", "b{}", ("attachment", "proto")), ("policy2.md", "환불 불가\n", ("policy", "policies/b.md#2"))]
        for rel, data, expected in cases:
            with open(os.path.join(self.root, rel), "rb") as fh:
                old = fh.read()
            self.put(rel, data)
            plan = self.sync("plan")
            self.assertEqual("changed", plan["state"])
            self.assertEqual([expected + ("changed",)], self.changed(plan))
            same_url = [w for w in plan["warnings"] if "URL" in w]
            self.assertEqual(expected[0] in ("image", "attachment"), bool(same_url), plan["warnings"])
            self.put(rel, old)
        removed = self.spec["policies"].pop()
        self.assertEqual(["removed"], [c["change"] for c in self.sync("plan")["changes"]])
        self.spec["policies"].append(removed)
        self.spec["images"][0]["url"] = "https://example.com/earn-2.png"
        self.assertEqual([("image", "earn", "changed")], self.changed(self.sync("plan")))

    def test_policy_only_change_updates_the_record(self):
        self.first_apply()
        self.put("policy.md", "2% 적립\n")
        plan = self.sync("plan")
        self.assertEqual("", plan["diff"])
        self.sync("apply", "--confirm", plan["plan_id"])
        self.assertEqual("unchanged", self.sync("plan")["state"])

    # AC-5: 사람의 수정은 덮지 않는다. 덮기로 하면 새 확인값이 필요하다.
    def test_tracker_edits_conflict(self):
        self.first_apply()
        body = self.state()["body"]
        for edited in (body.replace("끝", "끝. 사람이 덧붙임"), body + "\n기록 뒤에 덧붙임\n"):
            self.update_state(body=edited)
            self.assertEqual("conflict", self.sync("plan", rc=1)["state"])
            self.assertEqual("conflict", self.sync("apply", "--confirm", "x", rc=1)["state"])
        self.put("card.md", "### 적립\n\n- 요구: 바뀜\n")
        self.assertEqual("conflict", self.sync("plan", rc=1)["state"])
        self.sync("apply", "--confirm", "x", "--overwrite-tracker-edits", rc=1)
        self.assertEqual([], self.calls())
        plan = self.sync("plan", "--overwrite-tracker-edits")
        self.assertIn("-기록 뒤에 덧붙임", plan["diff"])
        self.sync("apply", "--confirm", plan["plan_id"], rc=1)
        self.sync("apply", "--confirm", plan["plan_id"], "--overwrite-tracker-edits")
        self.assertNotIn("덧붙임", self.state()["body"])
        self.assertEqual("unchanged", self.sync("plan")["state"])

    def test_first_sync_warns_or_stays_unchanged(self):
        plan = self.sync("plan")
        self.assertTrue(any("알 수 없" in w for w in plan["warnings"]), plan["warnings"])
        lines = plan["body"].splitlines()
        self.update_state(body="\n".join(lines[:-1]))
        self.assertEqual("unchanged", self.sync("plan")["state"])

    # 손댄 기록은 없는 것으로 보고 경고와 함께 다시 확인받는다.
    def test_damaged_record_is_ignored(self):
        self.first_apply()
        body = self.state()["body"]
        line = body.rstrip("\n").splitlines()[-1]
        record = json.loads(line[len("<!-- ai-harness:story-sync "):-len(" -->")])
        for k in record["images"]:
            record["images"][k] = {"h": "x", "f": ["y"]}
        for damaged in (json.dumps(record), '{"v":1}', "{broken}"):
            self.update_state(body=body.replace(line, "<!-- ai-harness:story-sync %s -->" % damaged) if damaged != "{broken}" else body.replace(line, ""))
            self.put("body.md", "새 본문\n")
            self.assertEqual("first_sync", self.sync("plan")["state"])

    # AC-6: GitHub는 URL이 없으면 올릴 항목을 보이고 멈춘다.
    def test_missing_url_is_blocked(self):
        del self.spec["images"][0]["url"]
        del self.spec["attachments"][0]["url"]
        for command, extra in (("plan", []), ("apply", ["--confirm", "x"])):
            got = self.sync(command, *extra, rc=1)
            self.assertEqual("blocked", got["state"])
            self.assertEqual(["earn", "proto"], sorted(b["id"] for b in got["blocked"]))
        self.assertEqual([], self.calls())

    # 만든 이슈 본문에 기록이 있어, 카드에 키를 적은 뒤의 첫 실행이 바로 unchanged다.
    def test_create_preview_then_unchanged(self):
        del self.spec["ref"]
        plan = self.sync("plan")
        self.assertEqual(("create", []), (plan["state"], plan["writes"]))
        self.assertTrue(plan["plan_id"])
        self.sync("apply", "--confirm", plan["plan_id"], rc=1)
        self.put("card.md", "### 적립\n이슈: #42\n\n- 요구: 적립한다\n")
        self.sync("plan", rc=2)
        self.spec["ref"] = "#42"
        self.update_state(body=plan["body"])
        self.assertEqual("unchanged", self.sync("plan")["state"])
        self.assertEqual([], self.calls())

    # AC-2: plan·apply도 최종 본문을 검사한다.
    def test_forbidden_body_stops_before_any_write(self):
        self.put("rules.md", "# 규칙\n\n```story-sync-forbid\n# 설명\nrepo-path docs/\ncodename 프로젝트[A-Z]\n```\n")
        good = self.sync("plan", "--rules", "rules.md")
        self.put("body.md", "요구\n\n참고 docs/secret.md\n")
        for command, extra in (("plan", []), ("apply", ["--confirm", good["plan_id"]])):
            got = self.sync(command, "--rules", "rules.md", *extra, rc=1)
            self.assertEqual([("repo-path", 4)], [(v["rule"], v["line"]) for v in got["violations"]])
        self.put("body.md", "요구\n")
        self.spec["images"][0]["alt"] = "프로젝트X"
        self.assertEqual(["codename"], [v["rule"] for v in self.sync("plan", "--rules", "rules.md", rc=1)["violations"]])
        self.spec["images"][0].update(alt="a", url="http://10.0.0.5/a.png")
        self.assertEqual(["internal-link"], [v["rule"] for v in self.sync("plan", rc=1)["violations"]])
        self.spec["images"][0]["url"] = "https://example.com/a.png"
        self.spec["card"]["id"] = "/Users/acme/prd.md#적립"
        self.assertEqual(["local-path"], [v["rule"] for v in self.sync("plan", rc=1)["violations"]])
        self.spec["card"]["id"] = "docs/prd.md#적립"
        self.put("bad.md", "```story-sync-forbid\nbroken (\n```\n")
        for rules in ("bad.md", "none.md"):
            self.sync("plan", "--rules", rules, rc=2)
            self.sync("apply", "--confirm", "x", "--rules", rules, rc=2)
        self.assertEqual([], self.calls())

    def test_spec_errors(self):
        good = json.dumps(self.spec)

        def bad(change):
            self.spec = json.loads(good)
            change(self.spec)
            self.sync("plan", rc=2)

        self.put("../outside.md", "x")
        os.symlink(os.path.join(self.tmp, "outside.md"), os.path.join(self.root, "link.md"))
        bad(lambda s: s.update(body_file=os.path.join(self.root, "body.md")))
        bad(lambda s: s.update(body_file="../outside.md"))
        bad(lambda s: s.update(body_file="link.md"))
        bad(lambda s: s.update(body_file="none.md"))
        bad(lambda s: s.update(image=[]))
        bad(lambda s: s.pop("card"))
        bad(lambda s: s.update(images=[{"name": "earn", "alt": "a"}]))
        bad(lambda s: s.update(images=s["images"] * 2))
        bad(lambda s: s.update(images=[]))
        bad(lambda s: s["images"][0].update(url="javascript:alert(1)"))
        bad(lambda s: s["card"].update(id="a --> b"))
        self.assertEqual([], self.calls())

    def test_tracker_failures_keep_their_exit_code(self):
        for rc in (3, 4, 5):
            self.update_state(fail="body", fail_rc=rc)
            self.sync("plan", rc=rc)
        self.update_state(fail="")
        plan = self.sync("plan")
        self.update_state(fail="set_body", fail_rc=3)
        self.assertEqual([], self.sync("apply", "--confirm", plan["plan_id"], rc=3)["sent"])

    def test_markdown_output(self):
        write(os.path.join(self.root, "spec.json"), json.dumps(self.spec, ensure_ascii=False))
        out = self.run_cli("plan", "--spec", "spec.json", "--root", self.root).stdout
        for word in ("first_sync", "```diff", "set_body", "plan_id"):
            self.assertIn(word, out)


class Jira(Base):
    source = "jira"

    def names(self):
        return [c.split()[0] for c in self.calls()]

    # AC-1·AC-6: 첨부 → 본문 → 다시 읽기 → 기록. Jira가 바꾼 본문을 사람의 수정으로 보지 않는다.
    def test_write_order_and_rerun(self):
        plan = self.sync("plan")
        self.clear_log()
        self.sync("apply", "--confirm", plan["plan_id"])
        order = [c.split()[0] for c in self.calls(False)]
        self.assertEqual(["body", "attach", "attach", "set_body", "body", "set_record"], order)
        state = self.state()
        image, folder = state["attachments"]
        self.assertRegex(image, r"^earn-[0-9a-f]{8}\.png$")
        self.assertRegex(folder, r"^proto-[0-9a-f]{8}\.zip$")
        self.assertIn("!%s|alt=적립 화면!" % image, state["body"])
        self.assertIn("[^%s]" % folder, state["body"])
        self.assertNotIn("story-sync {", state["body"])
        self.clear_log()
        self.assertEqual("unchanged", self.sync("apply", "--confirm", "x")["state"])
        self.assertEqual([], self.calls())

    def test_retry_after_partial_failure_does_not_attach_twice(self):
        plan = self.sync("plan")
        self.update_state(fail="set_body")
        failed = self.sync("apply", "--confirm", plan["plan_id"], rc=3)
        self.assertEqual(["attach", "attach"], [w["action"] for w in failed["sent"]])
        self.update_state(fail="")
        self.clear_log()
        self.sync("apply", "--confirm", self.sync("plan")["plan_id"])
        self.assertEqual(["set_body", "set_record"], self.names())
        self.assertEqual(2, len(self.state()["attachments"]))

    def test_only_the_changed_file_is_attached_and_old_one_stays(self):
        self.first_apply()
        self.put("img/earn.png", b"v2")
        plan = self.sync("plan")
        self.sync("apply", "--confirm", plan["plan_id"])
        self.assertEqual(["attach", "set_body", "set_record"], self.names())
        self.assertEqual(3, len(self.state()["attachments"]))

    def test_policy_only_change_sends_only_the_record(self):
        self.put("body.md", "그대로\n")
        self.spec.update(images=[], attachments=[])
        self.first_apply()
        # fake Jira는 줄바꿈만 바꾼 본문을 저장하므로 본문은 같다.
        self.put("policy.md", "2%\n")
        plan = self.sync("plan")
        self.sync("apply", "--confirm", plan["plan_id"])
        self.assertEqual(["set_record"], self.names())

    # AC-5: 올린 첨부가 사라지면 conflict, 덮으면 다시 올린다.
    def test_deleted_attachment_is_a_conflict(self):
        self.first_apply()
        self.update_state(attachments=self.state()["attachments"][1:])
        self.assertEqual("conflict", self.sync("plan", rc=1)["state"])
        self.assertEqual("conflict", self.sync("apply", "--confirm", "x", rc=1)["state"])
        self.assertEqual([], self.calls())
        plan = self.sync("plan", "--overwrite-tracker-edits")
        self.sync("apply", "--confirm", plan["plan_id"], "--overwrite-tracker-edits")
        self.assertEqual("attach", self.names()[0])
        self.assertEqual("unchanged", self.sync("plan")["state"])


class RealAdapter(Base):
    """실제 issue-source.sh를 거친 왕복. gh·HTTP만 가짜다."""

    def remote(self, source):
        git_root = self.root
        git(git_root, "init", "-q")
        git(git_root, "remote", "add", "origin", "git@github.com:acme/svc.git")
        if source == "jira":
            self.put(".ai-harness/harness.json", '{"project_id":"svc","issue_source":{"source":"jira","base_url":"https://acme.atlassian.net"}}')
        bin_dir = os.path.join(self.tmp, "bin")
        fake = os.path.join(HERE, "fake_remote.py")
        write(os.path.join(bin_dir, "gh"), '#!/bin/sh\nexec "%s" -I -B "%s" gh "$@"\n' % (sys.executable, fake))
        os.chmod(os.path.join(bin_dir, "gh"), 0o755)
        write(os.path.join(self.tmp, "settings.json"), "{}")
        self.remote_state = os.path.join(self.tmp, "remote.json")
        self.remote_log = os.path.join(self.tmp, "remote.log")
        write(self.remote_state, json.dumps({"body": "", "attachments": [], "record": None}))
        write(self.remote_log, "")
        return {"HM_STORY_SYNC_SOURCE": "", "HM_ISSUE_RE": "", "PATH": bin_dir + os.pathsep + os.environ["PATH"], "REMOTE_STATE": self.remote_state,
                "REMOTE_LOG": self.remote_log, "HM_ISSUE_HTTP": "%s -I -B %s http" % (sys.executable, fake),
                "HARNESS_METRICS_DIR": os.path.join(self.tmp, "data"), "HARNESS_CLAUDE_SETTINGS": os.path.join(self.tmp, "settings.json"),
                "ATLASSIAN_USER": "bot@example.com", "ATLASSIAN_API_TOKEN": "tok-SECRET-123"}

    def run_cli(self, *args, env=None, cwd=None):
        # 위 Base의 가짜 어댑터 경로를 빈 값으로 덮어 실제 어댑터를 쓴다.
        full = dict(os.environ, **(env or {}))
        return subprocess.run([sys.executable, "-I", "-B", SCRIPT, *args], capture_output=True, text=True, encoding="utf-8",
                              cwd=cwd or self.root, env=full, timeout=120)

    def requests(self):
        return [json.loads(x) for x in read(self.remote_log).splitlines()]

    def round_trip(self, source):
        env = self.remote(source)
        plan = self.sync("plan", env=env)
        self.sync("apply", "--confirm", plan["plan_id"], env=env)
        writes = [r for r in self.requests() if r[1] in ("PUT", "POST") or r[1:3] == ["issue", "edit"]]
        write(self.remote_log, "")
        self.assertEqual("unchanged", self.sync("apply", "--confirm", "x", env=env)["state"])
        again = [r for r in self.requests() if r[1] in ("PUT", "POST") or r[1:3] == ["issue", "edit"]]
        self.assertEqual([], again)
        self.assertNotIn("tok-SECRET", json.dumps(writes))
        return writes

    def test_github(self):
        self.assertEqual(1, len(self.round_trip("github")))

    def test_jira(self):
        self.spec["ref"] = "ABC-1"
        urls = [r[2].rsplit("/rest/api/", 1)[1] for r in self.round_trip("jira")]
        self.assertEqual(["3/issue/ABC-1/attachments", "3/issue/ABC-1/attachments", "2/issue/ABC-1",
                          "3/issue/ABC-1/properties/ai-harness.story-sync"], urls)


class CheckBody(Base):
    def check(self, text, *args):
        self.put("check.md", text)
        r = self.run_cli("check-body", "check.md", "--format", "json", *args)
        return r.returncode, [(v["line"], v["rule"]) for v in json.loads(r.stdout)["violations"]] if r.stdout else r.stderr

    # AC-2: 기본 금지
    def test_default_rules(self):
        for text, rule in (("a /Users/acme/x", "local-path"), ("경로:/home/acme/x", "local-path"), (r"C:\Users\acme\x", "local-path"),
                           ("C:/Users/acme", "local-path"), ("[a](file:///x)", "file-url"), ("http://localhost:3000", "internal-link"),
                           ("[a](localhost:3000/x)", "internal-link"), ("[a|http://app.localhost/x]", "internal-link"),
                           ("http://127.0.0.1", "internal-link"), ("http://127.1/", "internal-link"), ("https://u:p@10.1.2.3:8443/x", "internal-link"),
                           ("https://172.16.0.1/", "internal-link"), ("http://[::1]:80/", "internal-link"), ("HTTP://LOCALHOST/", "internal-link"),
                           ("<!-- ai-harness:story-sync {} -->", "record-marker")):
            self.assertEqual((1, [(2, rule)]), self.check("첫 줄\n" + text + "\n"), text)
        for text in ("https://example.com/home/x", "https://example.com/Users/1", "GET /users/1", "docs/prd/a.md", "https://172.32.0.1/",
                     "https://localhost.example.com/", "버전 10.0.0.1", "profile://x", "~/x"):
            self.assertEqual((0, []), self.check(text), text)

    def test_repository_rules_are_a_union(self):
        self.put("a.md", "```story-sync-forbid\nrepo docs/\n```\n")
        self.put("b.md", "~~~story-sync-forbid\nsecret 비공개 문서\n~~~\n```\nother x\n```\n")
        marker = "<!-- ai-harness:story docs/prd.md#적립 -->\n"
        args = ("--rules", "a.md", "--rules", "b.md")
        self.assertEqual((0, []), self.check(marker + "본문 x\n", *args))
        self.assertEqual((1, [(2, "repo"), (3, "secret"), (4, "local-path")]), self.check(marker + "docs/a\n비공개 문서\n/home/a/b\n", *args))
        # 표식은 첫 줄 하나만 예외다.
        self.assertEqual((1, [(2, "repo")]), self.check("본문\n" + marker, *args))
        self.assertEqual((1, [(1, "repo")]), self.check("<!-- ai-harness:story a --> docs/x -->\n", *args))

    def test_broken_rules(self):
        for text in ("```story-sync-forbid\na (\n```\n", "```story-sync-forbid\nonlyname\n```\n", "```story-sync-forbid\na b\n",
                     "```story-sync-forbid\na x*\n```\n"):
            self.put("bad.md", text)
            self.assertEqual(2, self.check("본문\n", "--rules", "bad.md")[0], text)
        self.assertEqual(2, self.check("본문\n", "--rules", "none.md")[0])
        self.assertEqual(2, self.run_cli("check-body", "missing.md").returncode)
        self.assertEqual([], self.calls(False))


class Bundle(Base):
    # AC-7
    def bundle(self, out="out.zip", rc=0):
        r = self.run_cli("bundle", "--dir", "proto", "--out", os.path.join(self.tmp, out), "--format", "json")
        self.assertEqual(rc, r.returncode, r.stdout + r.stderr)
        return json.loads(r.stdout) if rc == 0 else None

    def test_same_content_gives_the_same_zip(self):
        for rel in (".env", ".git/config", "node_modules/a/index.js", "css/.DS_Store"):
            self.put("proto/" + rel, "x")
        os.symlink("/etc/hosts", os.path.join(self.root, "proto", "hosts"))
        os.symlink(os.path.join(self.root, "img"), os.path.join(self.root, "proto", "img"))
        first = self.bundle("a.zip")
        self.assertEqual(["css/a.css", "index.html"], first["files"])
        self.assertEqual([".env", ".git", "css/.DS_Store", "hosts", "img", "node_modules"], sorted(x["path"] for x in first["excluded"]))
        target = os.path.join(self.root, "proto", "index.html")
        os.utime(target, (1, 1))
        os.chmod(target, 0o755)
        second = self.bundle("b.zip")
        self.assertEqual(first["fingerprint"], second["fingerprint"])
        with open(os.path.join(self.tmp, "a.zip"), "rb") as a, open(os.path.join(self.tmp, "b.zip"), "rb") as b:
            self.assertEqual(a.read(), b.read())
        with zipfile.ZipFile(os.path.join(self.tmp, "a.zip")) as z:
            self.assertEqual(["css/a.css", "index.html"], z.namelist())
            self.assertEqual(b"<p>v1</p>", z.read("index.html"))
        self.put("proto/index.html", "<p>v2</p>")
        self.assertNotEqual(first["fingerprint"], self.bundle("b.zip")["fingerprint"])
        plan = self.sync("plan")
        self.assertIn("proto/.env", [x["path"] for x in plan["excluded"]])

    def test_refusals(self):
        self.put("../note.txt", "keep")
        self.bundle("note.txt", rc=2)
        self.assertEqual("keep", read(os.path.join(self.tmp, "note.txt")))
        self.bundle("root/proto/x.zip", rc=2)
        shutil.rmtree(os.path.join(self.root, "proto"))
        self.bundle("c.zip", rc=2)
        self.put("proto/.env", "x")
        self.bundle("c.zip", rc=2)


class CardRef(Base):
    # AC-8
    PRD = "# PRD\n\n## 적립\n\n- 요구\n\n```\n## 사용\n```\n\n## 사용\n- 요구\n\n### 참고\n이슈: #7\n\n## 겹침\n\n## 겹침\n"

    def setUp(self):
        super().setUp()
        self.prd = os.path.join(self.root, "docs/prd.md")
        write(self.prd, self.PRD)
        git(self.root, "init", "-q")
        git(self.root, "checkout", "-q", "-b", "docs/work")
        git(self.root, "add", "docs")
        git(self.root, "commit", "-q", "-m", "init")

    def card(self, card, ref, *args, rc=0):
        r = self.run_cli("card-ref", "--prd", "docs/prd.md", "--card", card, "--ref", ref, "--format", "json", *args)
        self.assertEqual(rc, r.returncode, r.stdout + r.stderr)
        return json.loads(r.stdout) if r.stdout.strip() else {}

    def test_preview_confirm_and_rerun(self):
        plan = self.card("적립", "#42")
        self.assertIn("+이슈: #42", plan["diff"])
        self.assertEqual(self.PRD, read(self.prd))
        self.card("적립", "#42", "--confirm", "wrong", rc=1)
        self.assertEqual(self.PRD, read(self.prd))
        self.assertTrue(self.card("적립", "#42", "--confirm", plan["confirm_id"])["written"])
        self.assertEqual(self.PRD.replace("## 적립\n", "## 적립\n이슈: #42\n"), read(self.prd))
        self.assertEqual(("", False), tuple(self.card("적립", "#42", "--confirm", "x")[k] for k in ("diff", "written")))
        log = subprocess.run(["git", "-C", self.root, "rev-list", "--count", "HEAD"], capture_output=True, text=True, check=True)
        self.assertEqual("1", log.stdout.strip())

    def test_refusals(self):
        self.card("없음", "#42", rc=2)
        self.card("겹침", "#42", rc=2)
        self.card("적립", "a\nb", rc=2)
        self.card("사용", "#42", rc=1)
        self.assertEqual(self.PRD, read(self.prd))

    def test_crlf_and_missing_final_newline(self):
        write(self.prd, "# PRD\r\n\r\n## 적립")
        self.card("적립", "ABC-1", "--confirm", self.card("적립", "ABC-1")["confirm_id"])
        with open(self.prd, "rb") as fh:
            self.assertEqual("# PRD\r\n\r\n## 적립\r\n이슈: ABC-1".encode(), fh.read())

    def test_production_branches_and_detached_head(self):
        confirm = self.card("적립", "#42")["confirm_id"]
        for branch, extra in (("main", []), ("master", []), ("release/1", ["--protected", "release/*"]), ("trunk", [])):
            git(self.root, "checkout", "-q", "-B", branch)
            if branch == "trunk":
                git(self.root, "update-ref", "refs/remotes/origin/trunk", "HEAD")
                git(self.root, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/trunk")
            self.card("적립", "#42", "--confirm", confirm, *extra, rc=1)
        git(self.root, "checkout", "-q", "--detach")
        self.card("적립", "#42", "--confirm", confirm, rc=1)
        self.assertEqual(self.PRD, read(self.prd))


if __name__ == "__main__":
    unittest.main(verbosity=1)
