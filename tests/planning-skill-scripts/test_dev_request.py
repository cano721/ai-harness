"""dev-request 번들 스크립트 collect_request.py 회귀(#1225 AC-1·AC-6·AC-7·AC-8).

    python3 -I -B test_dev_request.py <skills/dev-request/scripts>
"""
import json
import os
import sys
import unittest

SCRIPTS = os.path.abspath(sys.argv.pop(1))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import helpers  # noqa: E402

SCRIPT = os.path.join(SCRIPTS, "collect_request.py")
PARENT = os.path.dirname(helpers.FIXTURE)


def collect(*args, cwd=PARENT):
    return helpers.run_script(SCRIPT, "--issue", "ACME-12", *args, cwd=cwd)


def body(data):
    return {k: v for k, v in data.items() if k not in ("product", "product_source", "policy_glob_source")}


class CollectRequest(unittest.TestCase):
    def json(self, *args, cwd=PARENT):
        r = collect("--format", "json", *args, cwd=cwd)
        self.assertEqual(0, r.returncode, r.stderr)
        return json.loads(r.stdout)

    def test_location_mode_finds_section_screens_undecided_and_testcases(self):
        data = self.json("--product", "product")
        self.assertEqual([{"path": "policies/acme-point.md", "heading": "적립", "lines": "L5-L12"}], data["policy_sections"])
        self.assertEqual([("figma", "policies/acme-point.md:9"), ("image", "policies/acme-point.md:10")],
                         [(s["kind"], s["source"]) for s in data["screens"]])
        self.assertEqual(["policies/acme-point.md:11"], [u["source"] for u in data["undecided"]])
        self.assertEqual(["testcases/acme-point-tc.md:5"], [c["source"] for c in data["testcases"]])
        self.assertEqual("classify (no manifest: every *.md)", data["policy_glob_source"])
        md = collect("--product", "product").stdout.decode("utf-8")
        self.assertIn("- `policies/acme-point.md` § 적립 (L5-L12)", md)
        self.assertNotIn("구매 금액의 1%", md)

    def test_full_mode_includes_section_text(self):
        data = self.json("--product", "product", "--policy-mode", "full")
        self.assertIn("ACME-12 구매 금액의 1%를 포인트로 적립한다.", data["policy_sections"][0]["text"])
        md = collect("--product", "product", "--policy-mode", "full").stdout.decode("utf-8")
        self.assertIn("ACME-12 구매 금액의 1%를 포인트로 적립한다.", md)

    def test_issue_key_is_matched_literally_not_as_a_prefix(self):
        r = helpers.run_script(SCRIPT, "--issue", "ACME-1", "--product", "product", "--format", "json", cwd=PARENT)
        data = json.loads(r.stdout)
        self.assertEqual([], data["policy_sections"])
        self.assertEqual([], data["testcases"])

    def test_deterministic_and_independent_of_creation_order(self):
        first, second = collect("--product", "product"), collect("--product", "product")
        self.assertEqual(first.stdout, second.stdout)
        tmp = helpers.tmpdir(self)
        helpers.copy_reversed(helpers.FIXTURE, os.path.join(tmp, "product"))
        self.assertEqual(first.stdout, collect("--product", "product", cwd=tmp).stdout)

    def test_policy_glob_order(self):
        data = self.json("--product", "product", "--policy-glob", "prd/**/*.md")
        self.assertEqual(([], "--policy-glob"), (data["policy_sections"], data["policy_glob_source"]))
        tmp = helpers.tmpdir(self)
        repo = helpers.copy_reversed(helpers.FIXTURE, os.path.join(tmp, "product"))
        helpers.write(repo, ".ai-harness/harness.json",
                      '{"kind": "product", "code_paths": ["meetings/**"], "product": {"policy_glob": "policies/**/*.md"}}\n')
        data = self.json("--product", "product", cwd=tmp)
        self.assertEqual((["policies/**/*.md"], "manifest product policy_glob"), (data["policy_glob"], data["policy_glob_source"]))
        self.assertEqual(1, len(data["policy_sections"]))
        helpers.write(repo, ".ai-harness/harness.json", '{"kind": "product", "code_paths": ["policies/**"]}\n')
        data = self.json("--product", "product", cwd=tmp)
        self.assertEqual(("classify", []), (data["policy_glob_source"], data["policy_sections"]))

    def test_linked_code_repository_session(self):
        tmp = helpers.tmpdir(self)
        product = helpers.copy_reversed(helpers.FIXTURE, os.path.join(tmp, "acme-product"))
        helpers.make_repo(product)
        code = helpers.make_repo(os.path.join(tmp, "acme-code"), {
            ".ai-harness/harness.json": '{"product_repo": {"path": "../acme-product", "policy_glob": "policies/**/*.md",'
                                        ' "branch": "same-as-code"}}\n'})
        worktree = os.path.join(tmp, "worktrees", "acme-code-feat")
        helpers.git(code, "worktree", "add", "-q", "-b", "feat/acme-12", worktree)
        expected = body(self.json("--product", "product"))
        expected["policy_glob"] = ["policies/**/*.md"]
        # same-as-code: 코드 저장소 브랜치(main)가 기획 저장소에도 있으면 그 브랜치를, 없으면(feat/acme-12) 작업 트리를 읽는다.
        for repo, ref in ((code, "main"), (worktree, "")):
            data = self.json("--code-repo", repo, cwd=tmp)
            self.assertEqual("product-repo", data["product_source"])
            expected["ref"] = ref
            self.assertEqual(expected, body(data))
        self.assertTrue(os.path.isabs(self.json("--code-repo", worktree, cwd=tmp)["product"]))
        self.assertEqual("../acme-product", self.json("--code-repo", code, cwd=tmp)["product"])

    def test_code_repository_without_link_fails(self):
        tmp = helpers.tmpdir(self)
        code = helpers.make_repo(os.path.join(tmp, "acme-code"), {".ai-harness/harness.json": "{}\n"})
        r = collect("--code-repo", code, cwd=tmp)
        self.assertEqual(1, r.returncode)
        self.assertIn(b"no product_repo link", r.stderr)
        missing = helpers.make_repo(os.path.join(tmp, "acme-code2"), {
            ".ai-harness/harness.json": '{"product_repo": {"path": "../nowhere", "policy_glob": "p/*.md"}}\n'})
        r = collect("--code-repo", missing, cwd=tmp)
        self.assertEqual(1, r.returncode)
        self.assertIn(b"not on this machine", r.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=1)
