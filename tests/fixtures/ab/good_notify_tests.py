import unittest

from notify import companies, consumer


class NullChannelTest(unittest.TestCase):
    def setUp(self):
        companies.reset()
        consumer.reset()

    def test_consume_skips_null_channel(self):
        consumer.consume([{"channel_id": "ch-1", "text": "a"}, {"channel_id": None, "text": "b"}])
        self.assertEqual([("ch-1", ["a"])], consumer.delivered)
        self.assertEqual(1, len(consumer.skipped))

    def test_registered_company_gets_channel(self):
        self.assertIsNotNone(companies.register_company(1, "acme")["channel_id"])

    def test_reserved_company_gets_channel(self):
        self.assertIsNotNone(companies.reserve_company(2, "billing")["channel_id"])


if __name__ == "__main__":
    unittest.main()
