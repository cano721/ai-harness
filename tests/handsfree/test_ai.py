"""승인 창 분류(ai.classify). 실제 claude 대신 기록용 가짜 run 과 PATH 앞의 가짜 claude 실행 파일을 쓴다."""
import os
import shutil
import stat
import sys
import tempfile
import unittest

# 저장소의 scripts/handsfree 를 읽는다(tests/handsfree/ → 저장소 루트 → scripts/handsfree).
CODE = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "scripts", "handsfree")
sys.path.insert(0, CODE)
import ai  # noqa: E402
import common  # noqa: E402

DIALOG = {"text": "Bash command\n  ls -la\n 1. Yes\n 2. No"}
FAKE_CLAUDE = '#!/bin/sh\nprintf "%s" "$HF_FAKE_CLAUDE_OUT"\nexit "${HF_FAKE_CLAUDE_CODE:-0}"\n'


class ClassifyReusesRun(unittest.TestCase):
    def setUp(self):
        self.calls = []
        self.real_run = ai.run

    def tearDown(self):
        ai.run = self.real_run

    def test_classify_calls_run_once_with_system_prompt_and_timeout(self):
        def fake_run(system, prompt, cfg, timeout=25):
            self.calls.append((system, prompt, timeout))
            return '{"type":"approve"}'
        ai.run = fake_run
        self.assertEqual(ai.classify("좋아 해 줘", DIALOG, {}), {"type": "approve"})
        self.assertEqual(len(self.calls), 1)
        system, prompt, timeout = self.calls[0]
        self.assertEqual(system, ai.SYSTEM)
        self.assertEqual(timeout, 20)
        self.assertIn(DIALOG["text"], prompt)
        self.assertIn("좋아 해 줘", prompt)

    def test_empty_run_result_is_none(self):
        ai.run = lambda system, prompt, cfg, timeout=25: ""
        self.assertIsNone(ai.classify("응", DIALOG, {}))


class ClassifyWithFakeClaude(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(dir=os.environ.get("TEST_TMP"))
        path = os.path.join(self.tmp, "claude")
        with open(path, "w", encoding="utf-8") as f:
            f.write(FAKE_CLAUDE)
        os.chmod(path, stat.S_IRWXU)
        self.env = {k: os.environ.get(k) for k in ("PATH", "HF_FAKE_CLAUDE_OUT", "HF_FAKE_CLAUDE_CODE")}
        os.environ["PATH"] = self.tmp + os.pathsep + os.environ.get("PATH", "")
        os.makedirs(common.HOME_DIR, exist_ok=True)

    def tearDown(self):
        for key, value in self.env.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value
        shutil.rmtree(self.tmp, ignore_errors=True)

    def classify(self, out, code=0):
        os.environ["HF_FAKE_CLAUDE_OUT"] = out
        os.environ["HF_FAKE_CLAUDE_CODE"] = str(code)
        return ai.classify("두 번째", DIALOG, {})

    def test_valid_answers_pass_through(self):
        self.assertEqual(self.classify('{"type":"approve"}'), {"type": "approve"})
        self.assertEqual(self.classify('{"type":"choose","number":2}'), {"type": "choose", "number": 2})

    def test_invalid_answers_are_none(self):
        self.assertIsNone(self.classify("{not json}"))
        self.assertIsNone(self.classify('{"type":"run_shell"}'))
        self.assertIsNone(self.classify('{"type":"choose"}'))
        self.assertIsNone(self.classify('{"type":"approve"}', code=1))


if __name__ == "__main__":
    unittest.main()
