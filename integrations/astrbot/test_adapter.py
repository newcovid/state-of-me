import ast
import importlib
import json
import pathlib
import sys
import types
import unittest
from unittest.mock import AsyncMock, Mock, patch

import httpx

from .http_client import BotHttpClient


class AdapterTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        event_module = types.ModuleType('astrbot.api.event')
        event_module.filter = types.SimpleNamespace(
            event_message_type=lambda *a, **k: lambda f: f,
            EventMessageType=types.SimpleNamespace(ALL='all'),
            on_llm_request=lambda **k: lambda f: f,
            on_decorating_result=lambda **k: lambda f: f,
            after_message_sent=lambda **k: lambda f: f,
            llm_tool=lambda **k: lambda f: f,
        )
        event_module.AstrMessageEvent = object
        star_module = types.ModuleType('astrbot.api.star')
        star_module.Context = object
        star_module.Star = object
        star_module.register = lambda *a: lambda c: c
        msg_module = types.ModuleType('astrbot.api.message_components')
        msg_module.Image = types.SimpleNamespace(fromBytes=lambda b: ('image_bytes', len(b)))
        with patch.dict(sys.modules, {
            'astrbot.api.event': event_module,
            'astrbot.api.star': star_module,
            'astrbot.api.message_components': msg_module,
        }):
            if 'integrations.astrbot.main' in sys.modules:
                self.m = importlib.reload(sys.modules['integrations.astrbot.main'])
            else:
                self.m = importlib.import_module('integrations.astrbot.main')
        self.m.configuration = lambda: {
            'url': 'https://example.com',
            'cards_enabled': False,
            'groups': {'123456': {'bot_token': 'x' * 32}},
        }
        self.adapter = object.__new__(self.m.StateOfMe)

    async def asyncTearDown(self):
        await self.adapter.terminate()

    def _install_transport(self, handler):
        client = BotHttpClient(transport=httpx.MockTransport(handler))
        self.adapter._http_client = client
        return client

    def event(self, text, sender='111111', members=None, mentions=()):
        api = types.SimpleNamespace(call_action=AsyncMock(return_value=members))
        return types.SimpleNamespace(
            message_str=text,
            get_group_id=lambda: '123456',
            get_platform_name=lambda: 'aiocqhttp',
            get_sender_id=lambda: sender,
            get_self_id=lambda: '999999',
            get_messages=lambda: list(mentions),
            bot=types.SimpleNamespace(api=api),
        )

    def test_no_new_slash_commands_added(self):
        src = pathlib.Path(__file__).with_name('main.py').read_text(encoding='utf-8')
        tree = ast.parse(src)
        cls = next(n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == 'StateOfMe')
        msg_handlers = []
        for fn in cls.body:
            if not isinstance(fn, ast.AsyncFunctionDef):
                continue
            for dec in fn.decorator_list:
                dec_src = ast.unparse(dec)
                if 'event_message_type' in dec_src or 'command' in dec_src:
                    msg_handlers.append(fn.name)
        self.assertEqual(msg_handlers, ['bind_account'])
        slash_cmds = set()
        for node in ast.walk(tree):
            if isinstance(node, ast.Constant) and isinstance(node.value, str):
                if node.value.startswith(('/状态', '/统计')):
                    slash_cmds.add(node.value)
        self.assertEqual(slash_cmds, {'/状态绑定'})

    async def test_binding_command_is_exact_and_independent_of_slash_prefix(self):
        requests = []

        def handler(request: httpx.Request):
            requests.append(request)
            return httpx.Response(200, json={'detail': 'confirm'})

        self._install_transport(handler)
        for text in ('/状态绑定 ABCD2345', '状态绑定 ABCD2345', '状态绑定', '/状态绑定\tABCD2345'):
            event = self.event(text)
            event.stop_event = lambda: None
            event.plain_result = lambda value: value
            self.assertEqual(len([value async for value in self.adapter.bind_account(event)]), 1)
        self.assertEqual(len(requests), 3)

        requests.clear()
        for text in ('解释状态绑定是什么意思', '搜索 /状态绑定 ABCD2345', '/状态绑定 ABCD2345 extra', '状态绑定其他命令'):
            event = self.event(text)
            self.assertEqual([value async for value in self.adapter.bind_account(event)], [])
        self.assertEqual(requests, [])

    async def test_binding_error_explains_expired_code_and_never_retries_post(self):
        calls = 0

        def handler(request: httpx.Request):
            nonlocal calls
            calls += 1
            return httpx.Response(404, json={'detail': 'expired'})

        self._install_transport(handler)
        event = self.event('/状态绑定 ABCD2345')
        event.stop_event = lambda: None
        event.plain_result = lambda text: text
        output = [r async for r in self.adapter.bind_account(event)]
        self.assertIn('重新生成', output[0])
        self.assertEqual(calls, 1)

        # Transport timeout on POST /v1/bot/bind must also have zero retry.
        calls = 0

        def timeout_handler(request: httpx.Request):
            nonlocal calls
            calls += 1
            raise httpx.ReadTimeout('timed out', request=request)

        await self.adapter.terminate()
        self._install_transport(timeout_handler)
        output = [r async for r in self.adapter.bind_account(event)]
        self.assertEqual(calls, 1)
        self.assertIn('绑定没有完成', output[0])

    async def test_httpx_pooling_get_single_retry_and_terminate_close(self):
        attempts = 0
        seen_urls = []

        def handler(request: httpx.Request):
            nonlocal attempts
            attempts += 1
            seen_urls.append(str(request.url))
            if attempts == 1:
                raise httpx.ConnectError('transient connect failure', request=request)
            return httpx.Response(200, json={'devices': [{'device': 'phone', 'app': 'reader'}]})

        client = self._install_transport(handler)
        raw_client = client.client
        self.assertEqual(raw_client.timeout.read, 8.0)
        self.assertEqual(raw_client.timeout.connect, 4.0)

        res = json.loads(await self.adapter.get_my_status(self.event('我在干什么'), attach_card=False))
        self.assertEqual(attempts, 2)
        self.assertEqual(res['subject_qq'], '111111')
        self.assertEqual(len(seen_urls), 2)

        # Pooled client stays open across requests and closes cleanly on terminate().
        self.assertFalse(raw_client.is_closed)
        await self.adapter.terminate()
        self.assertTrue(raw_client.is_closed)

    async def test_history_uses_same_identity_and_separate_tool(self):
        seen = []
        data = {'status': 'available', 'devices': [{'device': 'phone', 'days': []}]}

        def handler(request: httpx.Request):
            seen.append(str(request.url))
            return httpx.Response(200, json=data)

        self._install_transport(handler)
        result = json.loads(await self.adapter.get_usage_history(self.event('我今天用了多久手机'), 1, attach_card=False))
        self.assertEqual(result['subject_qq'], '111111')
        self.assertIn('semantics', result)
        self.assertIn('历史', result['semantics']['scope'])
        self.assertFalse(result['card_attached'])
        self.assertEqual(seen[0], 'https://example.com/v1/bot/usage/111111?group_id=123456&days=1')

        seen.clear()
        self.assertIn('只支持', await self.adapter.get_usage_history(self.event('我用了多久'), 999))
        self.assertEqual(seen, [])

    async def test_multiuser_reads_actual_sender_and_preserves_denial(self):
        self.m.configuration = lambda: {
            'url': 'https://example.com',
            'cards_enabled': False,
            'groups': {'123456': {'bot_token': 'b' * 32}},
        }
        seen = []

        def handler(request: httpx.Request):
            seen.append(request)
            return httpx.Response(200, json={'status': 'not_shared', 'devices': []})

        self._install_transport(handler)
        result = json.loads(await self.adapter.get_my_status(self.event('我在干什么')))
        self.assertEqual(result['subject_qq'], '111111')
        self.assertEqual(result['status'], 'not_shared')
        self.assertFalse(result['card_attached'])
        self.assertEqual(str(seen[0].url), 'https://example.com/v1/bot/status/111111?group_id=123456')
        self.assertEqual(seen[0].headers.get('Authorization'), 'Bearer ' + 'b' * 32)

    async def test_binding_uses_real_sender_and_stops_llm(self):
        self.m.configuration = lambda: {
            'url': 'https://example.com',
            'groups': {'123456': {'bot_token': 'b' * 32}},
        }
        seen_body = None

        def handler(request: httpx.Request):
            nonlocal seen_body
            seen_body = json.loads(request.content.decode())
            return httpx.Response(200, json={'detail': 'confirm in browser'})

        self._install_transport(handler)
        event = self.event('/状态绑定 ABCD2345')
        event.stop_event = Mock()
        event.plain_result = lambda text: text
        output = [r async for r in self.adapter.bind_account(event)]
        self.assertEqual(seen_body, {'code': 'ABCD2345', 'group_id': '123456', 'qq': '111111'})
        event.stop_event.assert_called_once()
        self.assertEqual(output, ['confirm in browser'])

    async def test_authorized_desktop_context_is_preserved(self):
        data = {
            'devices': [{
                'device': 'desktop',
                'app': 'Editor',
                'presence': {'state': 'active'},
                'usage_summary': {'keys': 40},
                'manual_status': {'text': 'Focus'},
            }]
        }
        general = self.m.validate_signals(data)['devices'][0]
        self.assertEqual(general['usage_summary'], {'keys': 40})
        self.assertEqual(general['presence'], {'state': 'active'})
        self.assertIn('manual_status', general)
        detailed = self.m.validate_signals(data)['devices'][0]
        self.assertEqual(detailed['usage_summary']['keys'], 40)

    async def test_other_self_never_fetches_owner(self):
        seen = []

        def handler(request: httpx.Request):
            seen.append(str(request.url))
            return httpx.Response(200, json={'status': 'unbound', 'devices': []})

        self._install_transport(handler)
        r = await self.adapter.get_my_status(self.event('我在干什么'))
        self.assertEqual(json.loads(r)['status'], 'unbound')
        self.assertIn('/status/111111?', seen[0])

    async def test_live_owner_and_subject(self):
        event = self.event('群主在干什么', members=[{'user_id': 222222, 'role': 'owner'}])
        self._install_transport(lambda req: httpx.Response(200, json={'devices': []}))
        r = json.loads(await self.adapter.get_my_status(event, subject='group_owner'))
        self.assertEqual(r['subject_qq'], '222222')
        event.bot.api.call_action.assert_awaited_once_with('get_group_member_list', group_id=123456, no_cache=True)

    async def test_transferred_owner_and_api_failure(self):
        e = self.event('群主在干什么', members=[{'user_id': 333333, 'role': 'owner'}])
        seen = []

        def handler(request: httpx.Request):
            seen.append(str(request.url))
            return httpx.Response(200, json={'status': 'unbound', 'devices': []})

        self._install_transport(handler)
        r = await self.adapter.get_my_status(e, subject='group_owner')
        self.assertEqual(json.loads(r)['subject_qq'], '333333')
        self.assertIn('/status/333333?', seen[0])

        seen.clear()
        e.bot.api.call_action.side_effect = RuntimeError('offline')
        r = await self.adapter.get_my_status(e, subject='group_owner')
        self.assertIn('未读取', r)
        self.assertEqual(seen, [])

    async def test_context_payload_and_interpretation(self):
        payload = {
            'devices': [{
                'device': 'phone',
                'network': {'validated': True},
                'audio': {'connected_output_types': ['bluetooth']},
                'resources': {'thermal_status': 2},
                'collector_health': {'usage_access': False},
            }]
        }
        self._install_transport(lambda req: httpx.Response(200, json=payload))
        result = json.loads(await self.adapter.get_my_status(self.event('我的网络怎么样', sender='222222'), attach_card=False))
        self.assertEqual(result['subject_qq'], '222222')
        self.assertFalse(result['card_attached'])
        self.assertEqual(result['devices'], payload['devices'])
        self.assertIn('不证明正在戴耳机', result['semantics']['audio'])
        self.assertIn('0-6热等级', result['semantics']['thermal'])

    async def test_empty_snapshot_has_actionable_guidance(self):
        self._install_transport(lambda req: httpx.Response(200, json={'devices': []}))
        result = await self.adapter.get_my_status(self.event('我的网络怎么样', sender='222222'))
        data = json.loads(result)
        self.assertEqual(data['subject_qq'], '222222')
        self.assertFalse(data['card_attached'])
        self.assertIn('没有可读取的新鲜状态', data['detail'])
        self.assertIn('不能据此判断本人离线', data['detail'])

    async def test_transport_failure_is_not_identity_failure(self):
        def handler(request: httpx.Request):
            raise httpx.ConnectError('offline', request=request)

        self._install_transport(handler)
        result = await self.adapter.get_my_status(self.event('我的网络怎么样', sender='222222'))
        self.assertIn('状态服务暂时连接不上', result)

    def test_validation_only_removes_nonplaying_music(self):
        payload = {
            'devices': [{
                'device': 'phone',
                'app': 'editor',
                'app_details': {'label': 'Editor'},
                'music': {'title': 'Old song', 'playing': False},
                'device_state': {'charging': True},
                'network': {'validated': True},
                'audio': {'media_muted': False},
            }]
        }
        result = self.m.validate_signals(payload)
        self.assertEqual(set(result['devices'][0]), {'device', 'app', 'app_details', 'device_state', 'network', 'audio'})
        self.assertIn('music', payload['devices'][0])

    def test_false_and_numeric_facts_are_preserved(self):
        payload = {'devices': [{'device': 'phone', 'device_state': {'locked': True, 'charging': False, 'battery_percent': 80}}]}
        result = self.m.validate_signals(payload)
        self.assertEqual(result['devices'][0]['device_state'], payload['devices'][0]['device_state'])
        payload['devices'][0]['device_state'] = {'locked': False, 'charging': False}
        self.assertEqual(self.m.validate_signals(payload)['devices'], payload['devices'])

    async def test_general_empty_reply_does_not_offer_technical_checklist(self):
        self._install_transport(lambda req: httpx.Response(200, json={'devices': []}))
        result = await self.adapter.get_my_status(self.event('我在干什么', sender='222222'))
        self.assertIn('没有可读取的新鲜状态', json.loads(result)['detail'])
        self.assertNotIn('检查 App', result)

    async def test_partial_scopes_do_not_require_titles_labels_or_progress(self):
        payload = {
            'devices': [
                {'device': 'opaque-one', 'music': {'playing': True, 'playback_status': 'playing', 'lyric': 'only shared lyric', 'position_known': False}},
                {'device': 'opaque-two', 'resources': {'cpu_percent': 0}, 'future_category': {'future_field': False}},
            ]
        }
        self._install_transport(lambda req: httpx.Response(200, json=payload))
        result = await self.adapter.get_my_status(self.event('我在干什么'), attach_card=False)
        data = json.loads(result)
        self.assertEqual(data['devices'], payload['devices'])
        self.assertNotIn('title', data['devices'][0]['music'])
        self.assertNotIn('device_label', data['devices'][0])
        self.assertIn('缺position不报进度', data['semantics']['music'])
        self.assertIn('缺title不编歌名', data['semantics']['music'])
        self.assertIn('无label称设备1/2', data['semantics']['scope'])
        self.assertNotIn('whatpulse', data['semantics'])

    async def test_history_independent_scope_preserves_hourly_without_inventing_summary(self):
        payload = {
            'status': 'available',
            'devices': [{
                'device': 'opaque',
                'sampled_at': 1000,
                'days': [{'date': '2026-10-24', 'known_ms': 60000, 'hourly_screen_ms': [60000] + [0] * 23}],
            }],
        }
        self._install_transport(lambda req: httpx.Response(200, json=payload))
        result = await self.adapter.get_usage_history(self.event('我的手机今天每小时使用情况'), 1, attach_card=False)
        data = json.loads(result)
        self.assertEqual(data['devices'], payload['devices'])
        self.assertNotIn('screen_ms', data['devices'][0]['days'][0])
        self.assertNotIn('app_ranking', data['devices'][0])
        self.assertIn('summary/apps/hourly独立授权', data['semantics']['scope'])
        self.assertIn('不代表当前在线', data['semantics']['scope'])

    async def test_denied_history_guides_native_field_grants_without_rebinding(self):
        self._install_transport(lambda req: httpx.Response(200, json={'status': 'not_shared', 'devices': []}))
        result = json.loads(await self.adapter.get_usage_history(self.event('我今天用了多久手机'), 1))
        self.assertIn('Windows', result['detail'])
        self.assertIn('已验证 QQ 无需重新绑定', result['detail'])
        self.assertIn('公开卡片权限彼此独立', result['detail'])

    async def test_agent_context_distinguishes_group_and_public_authorization(self):
        At = type('At', (), {})
        mention = At()
        mention.qq = '333333'
        request = types.SimpleNamespace(system_prompt='existing persona')
        await self.adapter.identity_context(self.event('我在干什么', mentions=[mention]), request)
        self.assertTrue(request.system_prompt.startswith('existing persona'))
        self.assertIn('群权限独立于公开网页', request.system_prompt)
        self.assertIn('绑定后需本人另选字段', request.system_prompt)
        self.assertIn('"sender_qq":"111111"', request.system_prompt)
        self.assertIn('"mentioned_qq":["333333"]', request.system_prompt)
        self.assertIn('attach_card=True', request.system_prompt)

    async def test_prompt_slimming_exceeds_50_percent_reduction(self):
        # Pre-upgrade baseline char counts measured on main.py (0.17.1/0.18.0-pre):
        # identity_context=704 chars, live status prose=1085 chars, usage history prose=399 chars -> 2188 chars.
        baseline_static_chars = 704 + 1085 + 399
        req = types.SimpleNamespace(system_prompt='')
        await self.adapter.identity_context(self.event('我在干什么'), req)

        live_payload = {
            'devices': [{
                'device': 'd1',
                'app': 'code',
                'music': {'playing': True, 'playback_status': 'playing', 'title': 'Song', 'position_known': False},
                'audio': {'connected_output_types': ['bluetooth']},
                'resources': {'thermal_status': 2},
            }]
        }
        hist_payload = {
            'status': 'available',
            'devices': [{
                'device': 'd1',
                'timezone': 'Asia/Shanghai',
                'sampled_at': 1000,
                'days': [{'date': '2026-10-24', 'known_ms': 60000, 'hourly_screen_ms': [60000] + [0] * 23}],
            }],
        }
        self._install_transport(
            lambda r: httpx.Response(200, json=hist_payload if '/usage/' in str(r.url) else live_payload)
        )
        live_out = json.loads(await self.adapter.get_my_status(self.event('我在干什么'), attach_card=False))
        hist_out = json.loads(await self.adapter.get_usage_history(self.event('今天用了多久'), 1, attach_card=False))

        live_sem_len = len(json.dumps(live_out['semantics'], ensure_ascii=False, separators=(',', ':')))
        hist_sem_len = len(json.dumps(hist_out['semantics'], ensure_ascii=False, separators=(',', ':')))
        slimmed_static_chars = len(req.system_prompt) + live_sem_len + hist_sem_len

        reduction_ratio = 1.0 - (slimmed_static_chars / baseline_static_chars)
        self.assertGreaterEqual(reduction_ratio, 0.50, f'Expected >=50% reduction, got {reduction_ratio:.1%}')

        baseline_total = baseline_static_chars + len(json.dumps(live_payload, ensure_ascii=False)) + len(json.dumps(hist_payload, ensure_ascii=False))
        slimmed_total = len(req.system_prompt) + len(json.dumps(live_out, ensure_ascii=False, separators=(',', ':'))) + len(json.dumps(hist_out, ensure_ascii=False, separators=(',', ':')))
        total_reduction = 1.0 - (slimmed_total / baseline_total)
        self.assertGreaterEqual(total_reduction, 0.50, f'Expected >=50% total reduction, got {total_reduction:.1%}')

    async def test_history_subject_is_independent_of_message_wording(self):
        seen = []

        def handler(request: httpx.Request):
            seen.append(str(request.url))
            return httpx.Response(200, json={'status': 'available', 'devices': []})

        self._install_transport(handler)
        for text in ('我今天干了点啥', '我最近干了点啥', '我最近都干了什么', '他呢', 'what have I been doing lately?'):
            result = json.loads(await self.adapter.get_usage_history(self.event(text), days=7, subject='self', attach_card=False))
            self.assertEqual(result['subject_qq'], '111111')
        self.assertEqual(seen[-1], 'https://example.com/v1/bot/usage/111111?group_id=123456&days=7')

    async def test_member_selected_by_model_keeps_service_authorization(self):
        event = self.event('继续看看他的情况', members={'user_id': 333333})
        seen = []

        def handler(request: httpx.Request):
            seen.append(str(request.url))
            return httpx.Response(200, json={'status': 'not_shared', 'devices': []})

        self._install_transport(handler)
        result = json.loads(await self.adapter.get_usage_history(event, days=7, subject='333333'))
        self.assertEqual(result['subject_qq'], '333333')
        self.assertEqual(result['status'], 'not_shared')
        self.assertIn('/usage/333333?', seen[0])
        event.bot.api.call_action.assert_awaited_once_with('get_group_member_info', group_id=123456, user_id=333333, no_cache=True)

    async def test_unverified_member_never_reaches_service(self):
        event = self.event('查查这个人', members={'user_id': 444444})
        seen = []
        self._install_transport(lambda req: seen.append(req) or httpx.Response(200, json={}))
        result = await self.adapter.get_my_status(event, subject='333333')
        self.assertIn('未读取', result)
        self.assertEqual(seen, [])

    async def test_binding_code_does_not_accept_unexpected_characters(self):
        seen = []
        self._install_transport(lambda req: seen.append(req) or httpx.Response(200, json={}))
        for code in ('ABCD1234', 'ＡＢＣＤ２３４５', 'ABC<2345'):
            event = self.event('/状态绑定 ' + code)
            event.stop_event = lambda: None
            event.plain_result = lambda value: value
            result = [value async for value in self.adapter.bind_account(event)]
            self.assertIn('八位验证码', result[0])
        self.assertEqual(seen, [])
