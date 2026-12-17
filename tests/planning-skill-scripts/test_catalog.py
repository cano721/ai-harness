"""catalog 번들 스크립트 build_index.py 회귀(#1225 AC-1·AC-3·AC-8).

    python3 -I -B test_catalog.py <skills/catalog/scripts>
"""
import json
import os
import re
import sys
import unittest

SCRIPTS = os.path.abspath(sys.argv.pop(1))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import helpers  # noqa: E402

SCRIPT = os.path.join(SCRIPTS, "build_index.py")


def build(root, *args):
    return helpers.run_script(SCRIPT, "--root", root, *args)


class BuildIndex(unittest.TestCase):
    def test_deterministic_and_independent_of_creation_order(self):
        first, second = build(helpers.FIXTURE), build(helpers.FIXTURE)
        self.assertEqual(0, first.returncode, first.stderr)
        self.assertEqual(first.stdout, second.stdout)
        copy = helpers.copy_reversed(helpers.FIXTURE, os.path.join(helpers.tmpdir(self), "product"))
        self.assertEqual(first.stdout, build(copy).stdout)

    def test_rows_sorted_by_path_with_title_kind_status_owner(self):
        r = build(helpers.FIXTURE, "--format", "json")
        data = json.loads(r.stdout)
        paths = [d["path"] for d in data["documents"]]
        self.assertEqual(sorted(paths), paths)
        self.assertNotIn("INDEX.md", paths)
        prd = [d for d in data["documents"] if d["path"] == "prd/acme-point-prd.md"][0]
        self.assertEqual(("Acme 포인트 PRD", "PRD", "draft", "acme-pm", ""),
                         (prd["title"], prd["kind"], prd["status"], prd["owner"], prd["updated"]))
        policy = [d for d in data["documents"] if d["path"] == "policies/acme-point.md"][0]
        self.assertEqual("policy", policy["kind"])

    def test_broken_link_missing_and_unindexed(self):
        data = json.loads(build(helpers.FIXTURE, "--format", "json").stdout)
        self.assertIn({"type": "broken-link", "source": "prd/acme-point-prd.md:8", "target": "../policies/acme-point-v0.md"},
                      data["findings"])
        self.assertIn({"type": "missing", "source": "INDEX.md", "target": "policies/acme-coupon.md"}, data["findings"])
        self.assertIn({"type": "unindexed", "source": "INDEX.md", "target": "meetings/2026-01-05-point.md"}, data["findings"])
        self.assertEqual(3, len(data["findings"]))
        out = build(helpers.FIXTURE).stdout.decode("utf-8")
        self.assertIn("- broken-link `prd/acme-point-prd.md:8` -> `../policies/acme-point-v0.md`", out)
        self.assertIn("- missing `policies/acme-coupon.md`", out)
        self.assertIn("- unindexed `meetings/2026-01-05-point.md`", out)

    def test_exclude_and_explicit_policy_glob(self):
        data = json.loads(build(helpers.FIXTURE, "--format", "json", "--exclude", "meetings/**",
                                "--policy-glob", "prd/*.md").stdout)
        self.assertNotIn("meetings/2026-01-05-point.md", [d["path"] for d in data["documents"]])
        self.assertEqual("policy", [d for d in data["documents"] if d["path"] == "prd/acme-point-prd.md"][0]["kind"])

    def test_manifest_policy_glob(self):
        repo = helpers.copy_reversed(helpers.FIXTURE, os.path.join(helpers.tmpdir(self), "product"))
        helpers.write(repo, ".ai-harness/harness.json",
                      '{"kind": "product", "product": {"policy_glob": "testcases/*.md"}}\n')
        data = json.loads(build(repo, "--format", "json").stdout)
        self.assertEqual("manifest product.policy_glob", data["policy_glob_source"])
        self.assertEqual("policy", [d for d in data["documents"] if d["path"] == "testcases/acme-point-tc.md"][0]["kind"])

    def test_ref_fills_last_commit_date_and_reads_the_branch(self):
        repo = os.path.join(helpers.tmpdir(self), "acme-product")
        helpers.make_repo(repo, {"policies/a.md": "# A\n[b](b.md)\n", "policies/b.md": "# B\n"})
        helpers.write(repo, "policies/c.md", "# C (not committed)\n")
        r = build(repo, "--ref", "main", "--format", "json")
        self.assertEqual(0, r.returncode, r.stderr)
        docs = json.loads(r.stdout)["documents"]
        self.assertEqual(["policies/a.md", "policies/b.md"], [d["path"] for d in docs])
        for d in docs:
            self.assertRegex(d["updated"], re.compile(r"\A\d{4}-\d{2}-\d{2}\Z"))
        self.assertEqual(build(repo, "--ref", "main").stdout, build(repo, "--ref", "main").stdout)
        self.assertEqual("", json.loads(build(repo, "--format", "json").stdout)["documents"][0]["updated"])

    def test_defaults_without_rules_or_manifest_or_index(self):
        root = os.path.join(helpers.tmpdir(self), "plain")
        helpers.write(root, "notes/a.md", "# A\n")
        r = build(root)
        self.assertEqual(0, r.returncode, r.stderr)
        out = r.stdout.decode("utf-8")
        self.assertIn("Compared index: none", out)
        self.assertIn("| A |  |  |  | `notes/a.md` |  |", out)


if __name__ == "__main__":
    unittest.main(verbosity=1)
