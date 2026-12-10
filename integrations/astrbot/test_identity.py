import types
import unittest
from unittest.mock import AsyncMock

from .identity import resolve_subject
from .platform_adapter import AiocqhttpPlatformAdapter, PlatformAdapter


class IdentityTests(unittest.IsolatedAsyncioTestCase):
    def event(self, result=None):
        return types.SimpleNamespace(
            get_platform_name=lambda: 'aiocqhttp',
            get_sender_id=lambda: '111111',
            get_self_id=lambda: '999999',
            get_group_id=lambda: '123456',
            get_messages=lambda: [],
            bot=types.SimpleNamespace(api=types.SimpleNamespace(call_action=AsyncMock(return_value=result))),
        )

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

    async def test_custom_platform_adapter_decouples_aiocqhttp(self):
        class CustomAdapter:
            def get_platform_name(self, event): return 'custom'
            def get_sender_id(self, event): return '555555'
            def get_self_id(self, event): return '999999'
            def get_group_id(self, event): return '888888'
            def get_mentions(self, event): return ['666666']
            async def get_group_owner(self, event): return '777777'
            async def verify_group_member(self, event, user_id): return user_id == '666666'

        custom = CustomAdapter()
        self.assertIsInstance(custom, PlatformAdapter)
        self.assertIsInstance(AiocqhttpPlatformAdapter(), PlatformAdapter)
        bare_event = object()
        self.assertEqual(await resolve_subject(bare_event, 'self', adapter=custom), ('555555', None))
        self.assertEqual(await resolve_subject(bare_event, 'group_owner', adapter=custom), ('777777', None))
        self.assertEqual(await resolve_subject(bare_event, '666666', adapter=custom), ('666666', None))
        self.assertIsNone((await resolve_subject(bare_event, '123456', adapter=custom))[0])

    async def test_qq_official_openid_and_group_mapping(self):
        from .identity import canonical_member_id, resolve_group

        openid = 'a1b2c3d4e5f60718293a4b5c6d7e8f90'
        cfg = {
            'official_groups': {
                'GROUP_OPENID_1': {
                    'group_id': '123456',
                    'bot_token': 'x' * 32,
                    'group_owner': openid,
                }
            },
            'official_members': {openid.upper(): '777888'},
        }
        event = types.SimpleNamespace(
            get_platform_name=lambda: 'qq_official',
            get_sender_id=lambda: openid,
            get_self_id=lambda: 'bot_self',
            get_group_id=lambda: 'GROUP_OPENID_1',
            get_messages=lambda: [],
        )
        group_id, binding = resolve_group(cfg, event)
        self.assertEqual(group_id, '123456')
        self.assertEqual(canonical_member_id(openid, cfg, binding), '777888')
        self.assertEqual(await resolve_subject(event, 'self', group_cfg=binding, cfg=cfg), ('777888', None))
        self.assertEqual(await resolve_subject(event, 'group_owner', group_cfg=binding, cfg=cfg), ('777888', None))
        self.assertIsNone((await resolve_subject(event, '999888', group_cfg=binding, cfg=cfg))[0])
