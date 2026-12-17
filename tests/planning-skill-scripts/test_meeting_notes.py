"""meeting-notes 번들 스크립트 raw_archive.py 회귀(#1225 AC-1·AC-4·AC-8).

    python3 -I -B test_meeting_notes.py <skills/meeting-notes/scripts>
"""
import hashlib
import json
import os
import sys
import unittest

SCRIPTS = os.path.abspath(sys.argv.pop(1))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import helpers  # noqa: E402

SCRIPT = os.path.join(SCRIPTS, "raw_archive.py")
RAW = "\ufeff회의 메모\r\n- 적립률 1%로 하기로 함\r\n- 한도 확인 필요\n마지막 줄".encode("utf-8")


def archive(*args):
    return helpers.run_script(SCRIPT, *args)


class RawArchive(unittest.TestCase):
    def setUp(self):
        self.tmp = helpers.tmpdir(self)
        self.src = os.path.join(self.tmp, "2026-01-05-raw.txt")
        with open(self.src, "wb") as fh:
            fh.write(RAW)
        self.dest = os.path.join(self.tmp, "archive")

    def read(self, path):
        with open(path, "rb") as fh:
            return fh.read()

    def test_store_keeps_bytes_and_writes_checksum(self):
        r = archive("store", "--src", self.src, "--dest", self.dest)
        self.assertEqual(0, r.returncode, r.stderr)
        stored = os.path.join(self.dest, "2026-01-05-raw.txt")
        self.assertEqual(RAW, self.read(stored))
        digest = hashlib.sha256(RAW).hexdigest()
        self.assertEqual(("%s  2026-01-05-raw.txt\n" % digest).encode(), self.read(stored + ".sha256"))
        self.assertNotIn(self.tmp.encode(), r.stdout)
        again = archive("store", "--src", self.src, "--dest", self.dest)
        self.assertEqual(0, again.returncode, again.stderr)
        self.assertIn(b"unchanged", again.stdout)

    def test_store_refuses_to_overwrite_different_content(self):
        os.makedirs(self.dest)
        stored = os.path.join(self.dest, "2026-01-05-raw.txt")
        with open(stored, "wb") as fh:
            fh.write(b"other")
        r = archive("store", "--src", self.src, "--dest", self.dest)
        self.assertEqual(1, r.returncode)
        self.assertEqual(b"other", self.read(stored))
        self.assertFalse(os.path.exists(stored + ".sha256"))

    def test_verify_match_and_first_difference(self):
        archive("store", "--src", self.src, "--dest", self.dest)
        stored = os.path.join(self.dest, "2026-01-05-raw.txt")
        ok = archive("verify", "--src", self.src, "--archived", stored)
        self.assertEqual(0, ok.returncode, ok.stdout)
        self.assertIn(b"match", ok.stdout)
        changed = os.path.join(self.tmp, "changed.txt")
        with open(changed, "wb") as fh:
            fh.write(RAW[:20] + bytes([RAW[20] ^ 1]) + RAW[21:])
        bad = archive("verify", "--src", self.src, "--archived", changed, "--format", "json")
        self.assertEqual(1, bad.returncode)
        data = json.loads(bad.stdout)
        self.assertEqual(20, data["first_difference"]["byte"])
        self.assertEqual(2, data["first_difference"]["line"])
        md = archive("verify", "--src", self.src, "--archived", changed)
        self.assertIn(b"first differs at byte 20", md.stdout)

    def test_verify_checks_the_checksum_file(self):
        archive("store", "--src", self.src, "--dest", self.dest)
        stored = os.path.join(self.dest, "2026-01-05-raw.txt")
        with open(stored + ".sha256", "w") as fh:
            fh.write("0" * 64 + "  2026-01-05-raw.txt\n")
        r = archive("verify", "--src", self.src, "--archived", stored)
        self.assertEqual(1, r.returncode)
        self.assertIn(b"checksum mismatch", r.stdout)

    def test_template_action_items_on_by_default(self):
        on, off = archive("template"), archive("template", "--no-action-items")
        self.assertEqual(0, on.returncode, on.stderr)
        self.assertEqual(0, off.returncode, off.stderr)
        self.assertIn(b"## Action items", on.stdout)
        self.assertNotIn(b"## Action items", off.stdout)
        for section in (b"## Decisions", b"## Policy sections to change", b"## Open items"):
            self.assertIn(section, off.stdout)
        self.assertEqual(on.stdout, archive("template").stdout)
        self.assertFalse(json.loads(archive("template", "--no-action-items", "--format", "json").stdout)["action_items"])

    def test_deterministic_store_output(self):
        a = archive("store", "--src", self.src, "--dest", self.dest)
        other = os.path.join(self.tmp, "other")
        b = archive("store", "--src", self.src, "--dest", other)
        self.assertEqual(a.stdout, b.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=1)
