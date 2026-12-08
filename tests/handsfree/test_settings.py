"""상태 화면에서 오는 설정 변경 검증과 키보드 세션 따라가기."""
import io
import json
import os
import stat
import sys
import time
import unittest

# 저장소의 scripts/handsfree 를 읽는다(tests/handsfree/ → 저장소 루트 → scripts/handsfree).
CODE = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "scripts", "handsfree")
sys.path.insert(0, CODE)
import common  # noqa: E402
import speak  # noqa: E402
import ui  # noqa: E402
ORIGINAL_LOG = common.log

with open(os.path.join(CODE, "defaults.json"), encoding="utf-8") as f:
    CFG = json.load(f)


class ValidateTest(unittest.TestCase):
    def test_numbers_and_bools(self):
        self.assertEqual(ui.validate({"silence_sec": 1.234}, CFG), {"silence_sec": 1.23})
        self.assertEqual(ui.validate({"mic_threshold": 2}, CFG), {"mic_threshold": "2%"})
        self.assertEqual(ui.validate({"wake_window_sec": 9.6}, CFG), {"wake_window_sec": 10})
        self.assertEqual(ui.validate({"tts": True, "silence_sec": None}, CFG), {"tts": True, "silence_sec": None})

    def test_rejects(self):
        for changes in [{"silence_sec": 9}, {"silence_sec": "1"}, {"tts": 1}, {"vocabulary": ["아무거나"]},
                        {"commands": {}}, {}, [], {"aliases": {"승인": "결제"}}, {"aliases": {"3번": "결제"}},
                        {"aliases": {"결제": ""}}, {"aliases": {"": "결제"}}]:
            with self.assertRaises(ValueError, msg=str(changes)):
                ui.validate(changes, CFG)

    def test_aliases(self):
        self.assertEqual(ui.validate({"aliases": {" 결제 ": "결제 리팩터링", "셋": 3}}, CFG),
                         {"aliases": {"결제": "결제 리팩터링", "셋": 3}})

    def test_wake_words(self):
        self.assertEqual(ui.validate({"wake_words": [" 자비스 ", "자 비스", "", "쟈비스"]}, CFG),
                         {"wake_words": ["자비스", "자 비스", "쟈비스"]})
        self.assertEqual(ui.validate({"wake_words": None}, CFG), {"wake_words": None})
        for words in [[], [""], ["어"], ["헤이"], ["승인해"], ["1234"], "자비스", [3]]:
            with self.assertRaises(ValueError, msg=str(words)):
                ui.validate({"wake_words": words}, CFG)

    def test_wake_fill(self):
        words = ui.validate({"wake_words": ["자비스"], "wake_fill": True}, CFG)["wake_words"]
        self.assertEqual(words[:2], ["자비스", "jarvis"])
        self.assertIn("짜비스", words)
        # 적어 둔 말은 앞에 그대로 두고, 채우지 않으면 아무것도 더하지 않는다.
        self.assertEqual(ui.validate({"wake_words": ["자비스", "자비쓰 야"], "wake_fill": True}, CFG)["wake_words"][:2],
                         ["자비스", "자비쓰 야"])
        self.assertEqual(ui.validate({"wake_words": ["자비스"]}, CFG), {"wake_words": ["자비스"]})
        self.assertLessEqual(len(ui.validate({"wake_words": ["헤이 클로드"], "wake_fill": True}, CFG)["wake_words"]),
                             ui.WAKE_LIMIT)

    def test_custom_wake_word_routes(self):
        from router import route
        cfg = dict(CFG, wake_words=["자비스", "쟈비스"])
        self.assertEqual(route("자비스, 테스트 돌려 줘", cfg), {"type": "prompt", "text": "테스트 돌려 줘"})
        self.assertEqual(route("쟈비스 승인", cfg)["type"], "approve")
        self.assertEqual(route("헤이 클로드 테스트 돌려 줘", cfg)["type"], "ignore")
        self.assertEqual(route("자비스는 영화에 나와", cfg)["type"], "ignore")

    def test_every_field_has_a_default(self):
        for key in ui.FIELDS:
            self.assertIn(key, CFG, key)


class MoreSettingsTest(unittest.TestCase):
    def test_percent_fields(self):
        self.assertEqual(ui.validate({"speech_volume": 60, "quiet_volume": 0}, CFG),
                         {"speech_volume": 0.6, "quiet_volume": 0.0})
        with self.assertRaises(ValueError):
            ui.validate({"beep_volume": 150}, CFG)

    def test_macros(self):
        self.assertEqual(ui.validate({"macros": {" 일지  써 줘 ": " 오늘 업무 일지 작성해 줘 "}}, CFG),
                         {"macros": {"일지 써 줘": "오늘 업무 일지 작성해 줘"}})
        for bad in [{"승인": "/commit"}, {"3번": "x"}, {"커밋": ""}, {"a": "x"}]:
            with self.assertRaises(ValueError, msg=str(bad)):
                ui.validate({"macros": bad}, CFG)

    def test_quiet_hours(self):
        cfg = dict(CFG, quiet_hours=True, quiet_from=22, quiet_to=7, speech_volume=1.0, quiet_volume=0.25)
        night = time.mktime((2026, 11, 21, 23, 30, 0, 0, 0, -1))
        noon = time.mktime((2026, 11, 21, 12, 0, 0, 0, 0, -1))
        dawn = time.mktime((2026, 11, 21, 6, 59, 0, 0, 0, -1))
        self.assertTrue(common.in_quiet_hours(cfg, night))
        self.assertTrue(common.in_quiet_hours(cfg, dawn))
        self.assertFalse(common.in_quiet_hours(cfg, noon))
        self.assertFalse(common.in_quiet_hours(dict(cfg, quiet_hours=False), night))
        self.assertTrue(common.in_quiet_hours(dict(cfg, quiet_from=13, quiet_to=15),
                                              time.mktime((2026, 11, 21, 14, 0, 0, 0, 0, -1))))

    def test_wake_suggestions(self):
        import tempfile
        log = tempfile.mktemp()
        with open(log, "w", encoding="utf-8") as f:
            for head in ["에이 클로트, 듣고… (14자)", "에이 클로트, 테스… (14자)", "클로드, 구이소… (9자)",
                         "감사합니다.… (6자)", "헤이 클로드… (6자)"]:
                f.write("11-21 22:00:00 ignore ← %s\n" % head)
        original = common.LOG_PATH
        common.LOG_PATH = log
        try:
            found = ui.wake_suggestions(CFG)
        finally:
            common.LOG_PATH = original
        self.assertEqual(found, [{"text": "에이 클로트", "count": 2}])

    def test_events_count_wordless_ignores(self):
        # 주변 대화는 길이만 적힌다. 건수로만 세고, 앞머리는 빗나간 호출에만 있다.
        import tempfile
        log = tempfile.mktemp()
        with open(log, "w", encoding="utf-8") as f:
            for rest in ["ignore ← (12자)", "ignore ← 에이 클로트, 듣고… (14자)", "ignore ← (5자)"]:
                f.write("11-21 22:00:00 %s\n" % rest)
        original = common.LOG_PATH
        common.LOG_PATH = log
        try:
            events = ui.recent_events()
        finally:
            common.LOG_PATH = original
        self.assertEqual([(e["kind"], e["count"], e["texts"]) for e in events],
                         [("ignored", 3, ["에이 클로트, 듣고… (14자)"])])


class HealthTest(unittest.TestCase):
    def test_mic_status(self):
        now = 1000000.0
        self.assertEqual(common.mic_status({}, now), "")
        self.assertEqual(common.mic_status({"at": now - 2, "heard_at": 0, "mic_dead_since": 0}, now),
                         "마이크: 정상 · 아직 들은 소리 없음")
        self.assertEqual(common.mic_status({"at": now - 2, "heard_at": now - 125, "mic_dead_since": 0}, now),
                         "마이크: 정상 · 마지막으로 들은 소리 2분 전")
        self.assertIn("소리가 오지 않음 (1시간 5분째)",
                      common.mic_status({"at": now - 2, "heard_at": now - 9000, "mic_dead_since": now - 3900}, now))
        # 듣기 프로그램이 멈춰 상태를 적지 못하면 정상이라고 하지 않는다.
        self.assertIn("알 수 없음", common.mic_status({"at": now - 90, "heard_at": now - 100}, now))

    def test_listener_from_another_install_is_stale(self):
        here = os.path.join(CODE, "listener.py")
        self.assertFalse(common.listener_is_stale("/usr/bin/python3 %s" % here))
        self.assertTrue(common.listener_is_stale("/usr/bin/python3 /plugins/cache/ai-harness/0.97.0/scripts/handsfree/listener.py"))
        self.assertFalse(common.listener_is_stale(""))


class LockTest(unittest.TestCase):
    def test_user_data_permissions_ignore_umask(self):
        path = os.path.join(common.HOME_DIR, "permission-check", "private.json")
        previous = os.umask(0)
        try:
            common.write_json(path, {"prompt": "private"})
            ORIGINAL_LOG("private transcript")
        finally:
            os.umask(previous)
        self.assertEqual(stat.S_IMODE(os.stat(common.HOME_DIR).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(path)).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(common.LOG_PATH).st_mode), 0o600)

    def test_shared_data_dir_is_private_only_when_created(self):
        import tempfile
        base = tempfile.mkdtemp()
        saved = common.DATA_DIR, common.HOME_DIR
        try:
            existing = os.path.join(base, "existing")
            os.mkdir(existing, 0o755)
            os.chmod(existing, 0o755)
            common.DATA_DIR, common.HOME_DIR = existing, os.path.join(existing, "handsfree")
            common.ensure_private_dir(common.HOME_DIR)
            self.assertEqual(stat.S_IMODE(os.stat(existing).st_mode), 0o755)
            self.assertEqual(stat.S_IMODE(os.stat(common.HOME_DIR).st_mode), 0o700)

            fresh = os.path.join(base, "fresh")
            common.DATA_DIR, common.HOME_DIR = fresh, os.path.join(fresh, "handsfree")
            previous = os.umask(0)
            try:
                common.ensure_private_dir(common.HOME_DIR)
            finally:
                os.umask(previous)
            self.assertEqual(stat.S_IMODE(os.stat(fresh).st_mode), 0o700)
        finally:
            common.DATA_DIR, common.HOME_DIR = saved

    def test_parallel_updates_are_not_lost(self):
        import tempfile
        from concurrent.futures import ThreadPoolExecutor
        folder = tempfile.mkdtemp()
        path = os.path.join(folder, "s.json")
        original = common.session_file
        common.session_file = lambda handle: path
        try:
            with ThreadPoolExecutor(max_workers=8) as pool:
                list(pool.map(lambda i: common.update_session("x", **{"k%d" % i: i}), range(40)))
            self.assertEqual(len(common.read_json(path, {})), 40)
        finally:
            common.session_file = original


class FollowKeyboardTest(unittest.TestCase):
    def setUp(self):
        self.state = {"current": "t1"}
        common.listener_pid = lambda: 1
        common.load_state = lambda: dict(self.state)
        common.update_state = lambda **c: self.state.update(c)
        common.log = lambda *a: None
        common.load_config = lambda: dict(CFG, follow_keyboard=True)

    def submit(self, handle, prompt):
        os.environ["ORCA_TERMINAL_HANDLE"] = handle
        os.environ.pop("HANDSFREE_INTERNAL", None)
        sys.stdin = io.StringIO(json.dumps({"hook_event_name": "UserPromptSubmit", "prompt": prompt}))
        speak.main()

    def test_typed_prompt_moves_current(self):
        self.submit("t2", "손으로 친 프롬프트")
        self.assertEqual(self.state["current"], "t2")

    def test_voice_prompt_does_not_move(self):
        self.state["last_sent"] = {"handle": "t3", "text": "음성으로 보낸 말", "at": time.time()}
        self.submit("t3", "음성으로 보낸 말")
        self.assertEqual(self.state["current"], "t1")

    def test_option_off(self):
        common.load_config = lambda: dict(CFG, follow_keyboard=False)
        self.submit("t2", "손으로 친 프롬프트")
        self.assertEqual(self.state["current"], "t1")


class ServerGuardTest(unittest.TestCase):
    """다른 웹 페이지(DNS rebinding 포함)가 상태 화면 서버의 기록을 읽거나 설정을 바꾸지 못한다."""

    @classmethod
    def setUpClass(cls):
        import socket
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            cls.port = sock.getsockname()[1]
        ui.serve({"ui_port": cls.port}, {"level": 0.0, "phase": "idle"})
        for _ in range(50):
            try:
                socket.create_connection(("127.0.0.1", cls.port), timeout=0.2).close()
                break
            except OSError:
                time.sleep(0.05)

    def request(self, method, path, host=None, headers=None, body=None):
        import http.client
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=3)
        conn.putrequest(method, path, skip_host=True)
        conn.putheader("Host", host or "127.0.0.1:%d" % self.port)
        for key, value in (headers or {}).items():
            conn.putheader(key, value)
        data = body.encode("utf-8") if body is not None else None
        if data is not None:
            conn.putheader("Content-Length", str(len(data)))
        conn.endheaders(data)
        status = conn.getresponse().status
        conn.close()
        return status

    def test_get_from_own_host_is_served(self):
        self.assertEqual(self.request("GET", "/level"), 200)
        self.assertEqual(self.request("GET", "/level", host="localhost:%d" % self.port), 200)

    def test_get_from_other_host_is_refused(self):
        for path in ("/state", "/config", "/", "/level"):
            self.assertEqual(self.request("GET", path, host="evil.example:%d" % self.port), 403, path)
        self.assertEqual(self.request("GET", "/state", host="127.0.0.1:1"), 403)

    def test_post_guards(self):
        ok = {"Origin": "http://127.0.0.1:%d" % self.port, "X-Handsfree": "1", "Content-Type": "application/json"}
        body = json.dumps({"tts": True})
        cases = {
            "other origin": dict(ok, Origin="http://evil.example"),
            "no X-Handsfree": {k: v for k, v in ok.items() if k != "X-Handsfree"},
            "not json": dict(ok, **{"Content-Type": "text/plain"}),
        }
        for name, headers in cases.items():
            self.assertEqual(self.request("POST", "/config", headers=headers, body=body), 403, name)
        self.assertEqual(self.request("POST", "/config", host="evil.example:%d" % self.port, headers=ok, body=body), 403,
                         "other host")


class TtsCommandTest(unittest.TestCase):
    """tts_command: say 와 같은 인자(-v 목소리 -r 속도 글)를 받는 다른 읽기 명령. 읽는 중 판단과 멈춤도 그 명령에 닿아야 한다."""

    def setUp(self):
        import tempfile
        self.dir = tempfile.mkdtemp(dir=os.environ.get("TEST_TMP"))
        self.args = os.path.join(self.dir, "args")
        self.cmd = os.path.join(self.dir, "fake-say")
        with open(self.cmd, "w") as f:
            f.write('#!/bin/sh\nprintf "%%s\\n" "$@" > "%s"\nsleep 5\n' % self.args)
        os.chmod(self.cmd, 0o755)
        common.stop_speaking()
        self.cfg = dict(CFG, tts_command=self.cmd, tts_voice="M1", tts_rate=230, quiet_hours=False)

    def tearDown(self):
        common.stop_speaking()

    def wait(self, check, sec=3.0):
        end = time.time() + sec
        while time.time() < end:
            if check():
                return True
            time.sleep(0.05)
        return False

    def test_runs_command_with_say_arguments(self):
        common.say("스캔 완료", self.cfg)
        self.assertTrue(self.wait(lambda: os.path.exists(self.args)), "tts_command 가 실행되지 않음")
        with open(self.args, encoding="utf-8") as f:
            args = f.read().splitlines()
        self.assertEqual(args[:4], ["-v", "M1", "-r", "230"])
        self.assertIn("스캔 완료", args[4])

    def test_speaking_while_command_runs_and_stop_ends_it(self):
        common.say("길게 읽는 말", self.cfg)
        self.assertTrue(self.wait(common.is_speaking), "명령이 도는 동안 is_speaking 이 거짓")
        common.stop_speaking()
        self.assertTrue(self.wait(lambda: not common.is_speaking()), "stop_speaking 뒤에도 읽는 중")
        self.assertFalse(os.path.exists(common.SAY_LOCK))

    def test_default_is_empty(self):
        self.assertEqual(CFG.get("tts_command"), "")


if __name__ == "__main__":
    unittest.main()
