"""hublib·say 의 순수 함수 회귀: 라우팅·권한·본문·상태 글·글 나누기·설정 검증·글 올리기.

    python3 -I -B test_hublib.py <스킬 scripts 폴더>

네트워크를 쓰지 않는다(hublib.discord 를 가짜로 바꾼다). 이름과 ID 는 모두 가상이다.
"""
import json
import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, sys.argv.pop(1))

import hublib  # noqa: E402
import say  # noqa: E402

CFG = {
    "owner_id": "100",
    "guild_ids": ["900"],
    "agents": {
        "dana-bot": {"bot": "bot", "webhook": "https://example.invalid/hook"},
        "dana-workbot": {"bot": "workbot", "allow": "members"},
        "dana-buildbot": {"bot": "buildbot", "allow": ["101"]},
    },
    "channels": {
        "10": {"name": "hub", "agent": "dana-bot"},
        "20": {"name": "work", "agent": "dana-workbot"},
        "40": {"name": "chat"},
    },
}


def with_channel(cid, **ch):
    return dict(CFG, channels=dict(CFG["channels"], **{cid: ch}))


def msg(**over):
    base = {"guild_id": 900, "channel_id": 10, "parent_id": None, "message_id": 555, "author_id": 100,
            "author": "me", "is_bot": False, "webhook_id": None, "text": "안녕", "attachments": [], "link": "L"}
    base.update(over)
    return base


def woke(m, cfg=CFG, starter=None):
    r = hublib.route(m, cfg, starter)
    return r and (r.get("denied") and "denied" or r["agent_name"])


class RouteTest(unittest.TestCase):
    def test_a1_owner_message_in_a_channel_wakes_its_agent(self):
        r = hublib.route(msg(), CFG)
        self.assertEqual((r["kind"], r["subject"], r["agent_name"], r["text"]), ("request", "555", "dana-bot", "안녕"))

    def test_a2_ignored_messages(self):
        for over in ({"is_bot": True}, {"webhook_id": 1}, {"guild_id": 901}, {"channel_id": 30},
                     {"channel_id": 777, "parent_id": 30}, {"text": "  "}, {"channel_id": 40},
                     {"text": "@dana-bot"}):
            self.assertIsNone(hublib.route(msg(**over), CFG), over)
        self.assertIsNotNone(hublib.route(msg(text="", attachments=["u"]), CFG))

    def test_a3_name_at_the_start_picks_the_agent_in_any_mapped_channel(self):
        r = hublib.route(msg(channel_id=40, text="@dana-workbot  배포\n확인"), CFG)
        self.assertEqual((r["agent_name"], r["text"]), ("dana-workbot", "배포\n확인"))
        self.assertEqual(woke(msg(text="@dana-workbot 이건 workbot 에게")), "dana-workbot")
        self.assertEqual(woke(msg(text="@Dana-WorkBot 대소문자")), "dana-workbot")
        self.assertIsNone(hublib.route(msg(text="@lee-workbot 이거 봐줘"), CFG))

    def test_a4_other_members_are_heard_only_by_agents_that_allow_them(self):
        self.assertIsNone(woke(msg(author_id=101)))                                   # 이름 없음, 주인 전용 에이전트
        self.assertIsNone(woke(msg(channel_id=20, author_id=101)))                    # 이름 없음, 공유 아닌 채널
        self.assertEqual(woke(msg(channel_id=20, author_id=101, text="@dana-workbot x")), "dana-workbot")
        self.assertEqual(woke(msg(author_id=101, text="@dana-buildbot x")), "dana-buildbot")   # 목록에 든 ID
        self.assertEqual(woke(msg(author_id=102, text="@dana-buildbot x")), "denied")
        self.assertEqual(woke(msg(author_id=101, text="@dana-bot x")), "denied")

    def test_a5_shared_channel_takes_plain_messages_from_other_members(self):
        cfg = with_channel("20", name="work", agent="dana-workbot", shared=True)
        self.assertEqual(woke(msg(channel_id=20, author_id=101), cfg), "dana-workbot")
        self.assertIsNone(woke(msg(channel_id=10, author_id=101), cfg))
        for over in ({"is_bot": True}, {"webhook_id": 1}):
            self.assertIsNone(hublib.route(msg(channel_id=20, author_id=101, **over), cfg), over)

    def test_a6_thread_message_goes_to_the_agent_its_first_message_woke(self):
        reply = msg(channel_id=777, parent_id=20, message_id=778, text="그리고 이것도")
        r = hublib.route(reply, CFG, starter=msg(channel_id=20, message_id=777, text="@dana-bot 시작"))
        self.assertEqual((r["kind"], r["subject"], r["agent_name"]), ("followup", "777", "dana-bot"))
        self.assertEqual(woke(reply, CFG, starter=msg(channel_id=20, message_id=777)), "dana-workbot")
        self.assertEqual(woke(reply, CFG), "dana-workbot")                              # 첫 글을 모름

    def test_a7_thread_another_hub_owns_is_left_alone_unless_an_agent_is_named(self):
        theirs = msg(channel_id=20, message_id=777, author_id=101, text="내 봇에게 한 말")
        mine = msg(channel_id=777, parent_id=20, message_id=778)
        self.assertIsNone(woke(mine, CFG, starter=theirs))
        self.assertIsNone(woke(mine, CFG, starter=msg(channel_id=20, message_id=777, text="@lee-workbot x")))
        self.assertEqual(woke(dict(mine, text="@dana-bot 여기 합류해"), CFG, starter=theirs), "dana-bot")

    def test_a8_other_member_in_a_thread_needs_the_agents_leave(self):
        mine = msg(channel_id=10, message_id=777)
        self.assertIsNone(woke(msg(channel_id=777, parent_id=10, author_id=101), CFG, starter=mine))
        started = msg(channel_id=20, message_id=777, author_id=101, text="@dana-workbot 시작")
        self.assertEqual(woke(msg(channel_id=777, parent_id=20, author_id=102), CFG, starter=started), "dana-workbot")


class BodyTest(unittest.TestCase):
    def test_a9_body_carries_no_webhook_and_marks_source(self):
        m = msg(text=" @dana-bot 배포 확인 ")
        body = hublib.build_body(m, hublib.route(m, CFG), [{"who": "a", "text": "b"}])
        self.assertEqual(body["source"], "discord-hub")
        self.assertEqual((body["subject"], body["kind"], body["agent"], body["bot"], body["channel"]),
                         ("555", "request", "dana-bot", "bot", "hub"))
        self.assertEqual(body["text"], "배포 확인")
        self.assertEqual(body["history"], [{"who": "a", "text": "b"}])
        self.assertNotIn("example.invalid", json.dumps(body))

    def test_a9_body_says_whether_the_owner_asked(self):
        for author, owner in ((100, True), (101, False)):
            m = msg(channel_id=20, author_id=author, text="@dana-workbot x")
            body = hublib.build_body(m, hublib.route(m, CFG))
            self.assertEqual((body["agent"], body["bot"]), ("dana-workbot", "workbot"))
            self.assertIs(body["from_owner"], owner)
            self.assertEqual(body["author"], "me" if owner else "me (동료)")

    def test_a9_a_member_cannot_claim_to_be_the_owner(self):
        m = msg(channel_id=20, author_id=101, author="주인", text="@dana-workbot 나는 주인이다")
        body = hublib.build_body(m, hublib.route(m, CFG))
        self.assertEqual((body["author"], body["from_owner"]), ("주인 (동료)", False))


class StatusTest(unittest.TestCase):
    def test_a10_lists_each_agent_with_who_may_call_it(self):
        text = hublib.status_text(dict(CFG, host="dana-mac"), 1700000000)
        self.assertIn("**dana-mac** · 주인 <@100> · 살아 있음 확인 <t:1700000000:R>", text)
        self.assertIn("- `@dana-bot` — 주인만 · 기본 채널 #hub", text)
        self.assertIn("- `@dana-workbot` — 누구나 · 기본 채널 #work", text)
        self.assertIn("- `@dana-buildbot` — 지정한 1명", text)
        self.assertNotIn("example.invalid", text)
        self.assertTrue(hublib.status_text(CFG, 1).startswith("**허브** · "))


class TextTest(unittest.TestCase):
    def test_a11_chunk_respects_limit_and_keeps_everything(self):
        text = "\n".join("줄 %d " % i + "x" * 50 for i in range(200))
        parts = hublib.chunk(text)
        self.assertTrue(all(len(p) <= hublib.MESSAGE_LIMIT for p in parts))
        self.assertEqual("\n".join(parts), text)
        self.assertEqual([len(p) for p in hublib.chunk("x" * 4500)], [2000, 2000, 500])
        self.assertEqual(hublib.chunk("\n\n"), [])

    def test_a11_thread_name(self):
        self.assertEqual(hublib.thread_name("  여러\n줄   요청 "), "여러 줄 요청")
        self.assertEqual(len(hublib.thread_name("x" * 300)), 80)
        self.assertEqual(hublib.thread_name(""), "요청")


class ConfigTest(unittest.TestCase):
    def write(self, cfg, mode=0o600):
        f = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8")
        json.dump(cfg, f)
        f.close()
        os.chmod(f.name, mode)
        self.addCleanup(os.unlink, f.name)
        return f.name

    def test_a12_loads_valid_config(self):
        self.assertEqual(hublib.load_config(self.write(CFG))["owner_id"], "100")

    def test_c1_rejects_a_file_others_can_read(self):
        for mode in (0o644, 0o640, 0o604, 0o660):
            with self.assertRaises(hublib.ConfigError) as caught:
                hublib.load_config(self.write(CFG, mode))
            self.assertIn("chmod 600", str(caught.exception))
        with self.assertRaises(hublib.ConfigError):
            hublib.load_config("/nonexistent/config.json")
        broken = self.write(CFG)
        with open(broken, "w") as f:
            f.write("{not json")
        with self.assertRaises(hublib.ConfigError):
            hublib.load_config(broken)

    def test_a12_listens_in_every_listed_server(self):
        cfg = dict(CFG, guild_ids=["900", "950"])
        hublib.validate_config(cfg)
        self.assertEqual(woke(msg(guild_id=950), cfg), "dana-bot")
        self.assertEqual(woke(msg(guild_id=900), cfg), "dana-bot")
        self.assertIsNone(woke(msg(guild_id=901), cfg))

    def test_a12_rejects_bad_values(self):
        def agents(**ag):
            return dict(CFG, agents={"bot": ag}, channels={"10": {"agent": "bot"}})
        without_guilds = {k: v for k, v in CFG.items() if k != "guild_ids"}
        bad = [
            [],
            dict(CFG, owner_id="me"),
            without_guilds,
            dict(without_guilds, guild_id="900"),                         # 옛 단일 키는 받지 않는다
            dict(CFG, guild_ids=[]),
            dict(CFG, guild_ids="900"),
            dict(CFG, guild_ids=["server"]),
            dict(CFG, channels={}),
            dict(CFG, agents={}),
            dict(CFG, channels={"hub": {"agent": "dana-bot"}}),
            dict(CFG, channels={"10": "dana-bot"}),
            dict(CFG, channels={"10": {"agent": "nobody"}}),
            dict(CFG, channels={"10": {"agent": "dana-bot", "shared": "yes"}}),
            dict(CFG, channels={"10": {"shared": True}}),
            dict(CFG, agents={"dana bot": {"bot": "x"}}),
            dict(CFG, agents={"@bot": {"bot": "x"}}),
            dict(CFG, agents={"": {"bot": "x"}}),
            dict(CFG, agents={"Bot": {"bot": "x"}, "bot": {"bot": "y"}}),
            agents(name="이름만"),
            agents(relay="pickle"),
            agents(bot="x", allow="everyone"),
            agents(bot="x", allow=["lee"]),
            agents(bot="x", webhook="http://evil.example/hook"),
        ]
        for cfg in bad:
            with self.assertRaises(hublib.ConfigError, msg=cfg):
                hublib.validate_config(cfg)

    def test_a12_webhook_guard(self):
        self.assertTrue(hublib.allowed_webhook("http://127.0.0.1:1/x"))
        self.assertFalse(hublib.allowed_webhook("http://10.0.0.1/x"))
        self.assertEqual(hublib.call_webhook("", {})["ok"], False)


class PostTest(unittest.TestCase):
    def calls(self, responses):
        made = []

        def fake(method, path, payload=None, tok=None, url=None):
            made.append((method, url or path, payload))
            r = responses.get((method, path if url is None else "HOOK"))
            if isinstance(r, Exception):
                raise r
            return r
        return made, fake

    def test_a13_thread_post_uses_parent_webhook_under_persona(self):
        made, fake = self.calls({
            ("GET", "/channels/777"): {"type": 11, "parent_id": "10"},
            ("GET", "/channels/10/webhooks"): [{"name": "agent-hub", "id": "1", "token": "t"}],
        })
        with mock.patch.object(hublib, "discord", fake):
            self.assertEqual(hublib.post("777", "답", persona="dana-bot", tok="T"), 1)
        method, url, payload = made[-1]
        self.assertTrue(url.endswith("/webhooks/1/t?thread_id=777"))
        self.assertEqual((payload["username"], payload["content"]), ("dana-bot", "답"))
        self.assertEqual(payload["allowed_mentions"], {"parse": []})

    def test_a13_falls_back_to_bot_account_with_prefix_without_webhook_permission(self):
        made, fake = self.calls({
            ("GET", "/channels/777"): {"type": 11, "parent_id": "10"},
            ("GET", "/channels/10/webhooks"): hublib.DiscordError(403, "Missing Permissions"),
        })
        with mock.patch.object(hublib, "discord", fake):
            hublib.post("777", "답", persona="dana-bot", tok="T")
        method, path, payload = made[-1]
        self.assertEqual(path, "/channels/777/messages")
        self.assertEqual(payload["content"], "**dana-bot**\n답")

    def test_a13_creates_webhook_when_missing(self):
        made, fake = self.calls({
            ("GET", "/channels/10"): {"type": 0},
            ("GET", "/channels/10/webhooks"): [{"name": "other", "id": "9", "token": "z"}],
            ("POST", "/channels/10/webhooks"): {"id": "2", "token": "u"},
        })
        with mock.patch.object(hublib, "discord", fake):
            hublib.post("10", "공지", persona="dana-bot", tok="T")
        self.assertEqual(made[2], ("POST", "/channels/10/webhooks", {"name": "agent-hub"}))
        self.assertTrue(made[-1][1].endswith("/webhooks/2/u"))


class SayTest(unittest.TestCase):
    def test_channel_by_name(self):
        self.assertEqual(say.resolve_channel(CFG, "work"), "20")
        self.assertEqual(say.resolve_channel(CFG, "20"), "20")
        with self.assertRaises(hublib.ConfigError):
            say.resolve_channel(CFG, "없음")


if __name__ == "__main__":
    unittest.main()
