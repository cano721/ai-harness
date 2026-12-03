import unittest

from notify import companies, consumer, publisher


class NotifyTest(unittest.TestCase):
    def setUp(self):
        companies.reset()
        consumer.reset()

    def test_created_company_gets_delivery(self):
        companies.create_company(1, "acme")
        self.assertIsNotNone(companies.get(1)["channel_id"])

    def test_consume_groups_messages(self):
        companies.create_company(1, "acme")
        companies.create_company(2, "example")
        msgs = [publisher.build_message(1, "a"), publisher.build_message(2, "b"), publisher.build_message(1, "c")]
        consumer.consume(msgs)
        self.assertEqual(2, len(consumer.delivered))
        self.assertIn((companies.get(1)["channel_id"], ["a", "c"]), consumer.delivered)


if __name__ == "__main__":
    unittest.main()
