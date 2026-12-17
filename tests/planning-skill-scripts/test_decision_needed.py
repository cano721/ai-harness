"""decision-needed 번들 스크립트 collect_decisions.py 회귀(#1225 AC-1·AC-2·AC-8).

    python3 -I -B test_decision_needed.py <skills/decision-needed/scripts>
"""
import json
import os
import sys
import unittest

SCRIPTS = os.path.abspath(sys.argv.pop(1))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import helpers  # noqa: E402

SCRIPT = os.path.join(SCRIPTS, "collect_decisions.py")


def collect(*args, env=None):
    return helpers.run_script(SCRIPT, "--root", helpers.FIXTURE, *args, env=env)


class CollectDecisions(unittest.TestCase):
    def items(self, *args):
        r = collect("--today", "2026-01-15", "--format", "json", *args)
        self.assertEqual(0, r.returncode, r.stderr)
        return json.loads(r.stdout)

    def by_source(self, data, source):
        found = [i for i in data["items"] if i["source"] == source]
        self.assertEqual(1, len(found), "%s in %s" % (source, [i["source"] for i in data["items"]]))
        return found[0]

    def test_deterministic_and_independent_of_creation_order(self):
        first = collect("--today", "2026-01-15")
        second = collect("--today", "2026-01-15")
        self.assertEqual(0, first.returncode, first.stderr)
        self.assertEqual(first.stdout, second.stdout)
        copy = helpers.copy_reversed(helpers.FIXTURE, os.path.join(helpers.tmpdir(self), "product"))
        third = helpers.run_script(SCRIPT, "--root", copy, "--today", "2026-01-15")
        self.assertEqual(first.stdout, third.stdout)

    def test_overdue_no_owner_table_rows_and_markers(self):
        data = self.items()
        self.assertEqual("2026-01-15", data["reference_date"])
        overdue_row = self.by_source(data, "policies/acme-point.md:22")
        self.assertEqual("open-question", overdue_row["kind"])
        self.assertEqual(["overdue"], overdue_row["flags"])
        empty_owner = self.by_source(data, "policies/acme-point.md:23")
        self.assertEqual(["no-owner"], empty_owner["flags"])
        undecided = self.by_source(data, "policies/acme-point.md:11")
        self.assertEqual("marker:미정", undecided["kind"])
        self.assertEqual("acme-pm", undecided["owner"])
        self.assertIn("overdue", undecided["flags"])
        self.assertEqual("marker:?", self.by_source(data, "prd/acme-point-prd.md:13")["kind"])
        self.assertEqual("marker:TODO", self.by_source(data, "prd/acme-point-prd.md:14")["kind"])
        self.assertEqual("marker:확인 필요", self.by_source(data, "meetings/2026-01-05-point.md:4")["kind"])
        self.assertEqual(sorted(data["items"], key=lambda i: (i["source"].split(":")[0], int(i["source"].split(":")[1]))),
                         data["items"])

    def test_reference_date_and_record_place_in_markdown(self):
        r = collect("--today", "2026-01-15")
        out = r.stdout.decode("utf-8")
        self.assertIn("Reference date: 2026-01-15 (source: --today)", out)
        self.assertIn("## Where to record decisions", out)
        self.assertIn("- `policies/acme-point.md` —", out)
        logged = collect("--today", "2026-01-15", "--decision-log", "decisions/log.md").stdout.decode("utf-8")
        self.assertIn("Record each decision in `decisions/log.md`", logged)

    def test_extra_marker(self):
        sources = [i["source"] for i in self.items()["items"]]
        self.assertNotIn("meetings/2026-01-05-point.md:5", sources)
        data = self.items("--marker", "보류")
        self.assertEqual("marker:보류", self.by_source(data, "meetings/2026-01-05-point.md:5")["kind"])

    def test_reference_date_from_environment_then_today(self):
        r = collect("--format", "json", env={"HM_TODAY": "2026-03-01"})
        data = json.loads(r.stdout)
        self.assertEqual(("2026-03-01", "HM_TODAY"), (data["reference_date"], data["reference_date_source"]))
        self.assertIn("overdue", self.by_source(data, "policies/acme-point.md:23")["flags"])
        r = helpers.run_script(SCRIPT, "--root", helpers.FIXTURE, "--format", "json", env={"HM_TODAY": ""})
        self.assertEqual("today", json.loads(r.stdout)["reference_date_source"])
        bad = collect("--today", "2026-13-40")
        self.assertEqual(2, bad.returncode)

    def test_reads_a_branch_with_ref(self):
        repo = helpers.make_repo(os.path.join(helpers.tmpdir(self), "acme-product"),
                                 {"policies/a.md": "# A\n\n결제 한도 미정\n"})
        helpers.write(repo, "policies/a.md", "# A\n\n결제 한도 TBD\n결제 수단 미정\n")
        r = helpers.run_script(SCRIPT, "--root", repo, "--ref", "main", "--format", "json", "--today", "2026-01-15")
        self.assertEqual(0, r.returncode, r.stderr)
        self.assertEqual(["policies/a.md:3"], [i["source"] for i in json.loads(r.stdout)["items"]])

    def test_defaults_without_rules_or_manifest(self):
        r = collect("--today", "2026-01-15")
        self.assertEqual(0, r.returncode, r.stderr)
        self.assertIn("`미정`, `TBD`, `TODO`, `확인 필요`, `결정 필요`, `?`", r.stdout.decode("utf-8"))


if __name__ == "__main__":
    unittest.main(verbosity=1)
