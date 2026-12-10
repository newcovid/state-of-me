import unittest
from .enable_history_tool import enable_history


class ToolAllowlistTests(unittest.TestCase):
    def test_only_existing_status_personas_are_extended(self):
        self.assertEqual(enable_history(['other', 'get_my_status']), ['other', 'get_my_status', 'get_usage_history'])
        for tools in (None, [], ['other'], ['get_my_status', 'get_usage_history'], ['*']):
            self.assertEqual(enable_history(tools), tools)
