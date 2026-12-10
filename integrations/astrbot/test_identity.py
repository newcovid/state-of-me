import types
import unittest
from unittest.mock import AsyncMock
from .identity import resolve_subject


class IdentityTests(unittest.IsolatedAsyncioTestCase):
    def event(self, result=None):
        return types.SimpleNamespace(get_sender_id=lambda: '111111', get_self_id=lambda: '999999', get_group_id=lambda: '123456',
                                     bot=types.SimpleNamespace(api=types.SimpleNamespace(call_action=AsyncMock(return_value=result))))

    async def test_self_is_authenticated_sender(self):
        event = self.event()
        self.assertEqual(await resolve_subject(event, 'self'), ('111111', None))
        self.assertEqual(await resolve_subject(event, '111111'), ('111111', None))
        event.bot.api.call_action.assert_not_called()

    async def test_owner_is_verified_live(self):
        event = self.event({'data': [{'user_id': 222222, 'role': 'owner'}]})
        self.assertEqual(await resolve_subject(event, 'group_owner'), ('222222', None))
        event.bot.api.call_action.assert_awaited_once_with('get_group_member_list', group_id=123456, no_cache=True)
        event.bot.api.call_action.return_value = []
        self.assertIsNone((await resolve_subject(event, 'group_owner'))[0])

    async def test_explicit_member_is_verified(self):
        event = self.event({'data': {'user_id': 333333}})
        self.assertEqual(await resolve_subject(event, '333333'), ('333333', None))
        event.bot.api.call_action.assert_awaited_once_with('get_group_member_info', group_id=123456, user_id=333333, no_cache=True)
        event.bot.api.call_action.return_value = {'user_id': 444444}
        self.assertIsNone((await resolve_subject(event, '333333'))[0])

    async def test_invalid_subjects_cannot_reach_platform_or_service(self):
        event = self.event()
        for subject in ('', 'someone', '../123456', '123456?group_id=other', '１２３４５６', '999999', 123456, None):
            self.assertIsNone((await resolve_subject(event, subject))[0], subject)
        event.bot.api.call_action.assert_not_called()

    async def test_platform_failure_denies_identity(self):
        event = self.event()
        event.bot.api.call_action.side_effect = OSError('offline')
        self.assertIsNone((await resolve_subject(event, '333333'))[0])
        self.assertIsNone((await resolve_subject(event, 'group_owner'))[0])
