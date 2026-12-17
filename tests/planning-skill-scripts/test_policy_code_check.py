"""policy-code-check 번들 스크립트 narrow_sections.py 회귀(#1225 AC-1·AC-5·AC-8).

    python3 -I -B test_policy_code_check.py <skills/policy-code-check/scripts>
"""
import json
import os
import sys
import unittest

SCRIPTS = os.path.abspath(sys.argv.pop(1))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import helpers  # noqa: E402

SCRIPT = os.path.join(SCRIPTS, "narrow_sections.py")
POLICY = """# Acme 포인트 정책

## 적립
<!-- code-checked: {c} -->
구매 금액의 1%를 적립한다. 구현: `src/point/earn.py`

## 소멸
<!-- code-checked: {c} -->
1년 뒤 소멸한다. 구현: `src/point/expire.py`

## 표시
잔액을 마이페이지에 보인다.

## 쿠폰
<!-- code-checked: deadbeefdeadbeefdeadbeefdeadbeefdeadbeef -->
쿠폰은 포인트와 함께 쓸 수 없다.
"""


class NarrowSections(unittest.TestCase):
    def setUp(self):
        tmp = helpers.tmpdir(self)
        self.code = helpers.make_repo(os.path.join(tmp, "acme-code"),
                                      {"src/point/earn.py": "RATE = 1\n", "src/point/expire.py": "DAYS = 365\n"})
        self.checked = helpers.git(self.code, "rev-parse", "HEAD")
        helpers.write(self.code, "src/point/earn.py", "RATE = 2\n")
        helpers.write(self.code, "README.md", "acme\n")
        helpers.git(self.code, "add", "-A")
        helpers.git(self.code, "commit", "-q", "-m", "change earn")
        self.policy = os.path.join(tmp, "acme-point.md")
        with open(self.policy, "w", encoding="utf-8") as fh:
            fh.write(POLICY.format(c=self.checked))
        with open(self.policy, "rb") as fh:
            self.before = fh.read()

    def narrow(self, *args):
        return helpers.run_script(SCRIPT, "--policy", self.policy, "--code-repo", self.code, *args)

    def sections(self, *args):
        r = self.narrow("--format", "json", *args)
        self.assertEqual(0, r.returncode, r.stderr)
        return {s["heading"]: s for s in json.loads(r.stdout)["sections"]}

    def test_recheck_skip_and_reasons(self):
        s = self.sections()
        self.assertEqual(("recheck", ["src/point/earn.py"]), (s["적립"]["verdict"], s["적립"]["changed"]))
        self.assertEqual("skip", s["소멸"]["verdict"])
        self.assertEqual(("recheck", "no marker"), (s["표시"]["verdict"], s["표시"]["reason"]))
        self.assertEqual("recheck", s["쿠폰"]["verdict"])
        self.assertTrue(s["쿠폰"]["reason"].startswith("commit not found"))
        out = self.narrow().stdout.decode("utf-8")
        self.assertIn("| 적립 | L3-L6 | recheck | changed since %s | `src/point/earn.py` |" % self.checked, out)
        self.assertIn("| 표시 | L11-L13 | recheck | no marker |", out)
        with open(self.policy, "rb") as fh:
            self.assertEqual(self.before, fh.read())

    def test_document_head_marker_and_custom_regex(self):
        with open(self.policy, "w", encoding="utf-8") as fh:
            fh.write("# P\n<!-- code-checked: %s -->\n\n## 표시\n잔액을 보인다.\n\n## 적립\n`src/point/`\n" % self.checked)
        s = self.sections()
        self.assertEqual(("recheck", "document head"), (s["표시"]["verdict"], s["표시"]["marker_source"]))
        self.assertEqual(["README.md", "src/point/earn.py"], s["표시"]["changed"])
        self.assertEqual(["src/point/earn.py"], s["적립"]["changed"])
        with open(self.policy, "w", encoding="utf-8") as fh:
            fh.write("# P\n\n## 소멸\nchecked-at %s\n`src/point/expire.py`\n" % self.checked)
        s = self.sections("--marker-regex", r"checked-at (\S+)")
        self.assertEqual("skip", s["소멸"]["verdict"])

    def test_untrusted_marker_is_not_passed_as_a_git_option(self):
        with open(self.policy, "w", encoding="utf-8") as fh:
            fh.write("# P\n\n## A\n<!-- code-checked: --output=x -->\n")
        s = self.sections()
        self.assertEqual("recheck", s["A"]["verdict"])
        self.assertFalse(os.path.exists(os.path.join(self.code, "x")))

    def test_deterministic(self):
        first, second = self.narrow(), self.narrow()
        self.assertEqual(0, first.returncode, first.stderr)
        self.assertEqual(first.stdout, second.stdout)

    def test_defaults_with_the_static_fixture(self):
        policy = os.path.join(helpers.FIXTURE, "policies", "acme-point.md")
        with open(policy, "rb") as fh:
            before = fh.read()
        r = helpers.run_script(SCRIPT, "--policy", policy, "--code-repo", self.code)
        self.assertEqual(0, r.returncode, r.stderr)
        self.assertIn("| 적립 | L5-L12 | recheck | commit not found", r.stdout.decode("utf-8"))
        with open(policy, "rb") as fh:
            self.assertEqual(before, fh.read())


if __name__ == "__main__":
    unittest.main(verbosity=1)
