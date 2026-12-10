import asyncio
import importlib
import json
import os
import sys
import types
import unittest
from unittest.mock import AsyncMock, patch

import httpx

from .card_renderer import (
    CardRenderer,
    render_live_status_html,
    render_usage_history_html,
)
from .generated_contracts import FLCLASH_TOKENS
from .http_client import BotHttpClient


class CardRendererTests(unittest.IsolatedAsyncioTestCase):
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
        msg_module.Image = types.SimpleNamespace(fromBytes=lambda b: ('IMG', b))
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
            'card_theme': 'dark',
            'groups': {'123456': {'bot_token': 'x' * 32}},
        }
        self.adapter = object.__new__(self.m.StateOfMe)

    async def asyncTearDown(self):
        await self.adapter.terminate()

    def _event(self, text='我在干什么', msg_id=None, sender='111111'):
        result_obj = types.SimpleNamespace(chain=[])
        msg_obj = types.SimpleNamespace(message_id=msg_id) if msg_id is not None else None
        return types.SimpleNamespace(
            message_str=text,
            message_obj=msg_obj,
            get_group_id=lambda: '123456',
            get_platform_name=lambda: 'aiocqhttp',
            get_sender_id=lambda: sender,
            get_self_id=lambda: '999999',
            get_messages=lambda: [],
            get_result=lambda: result_obj,
            bot=types.SimpleNamespace(api=types.SimpleNamespace(call_action=AsyncMock())),
        )

    def test_themes_and_zero_external_network_urls(self):
        payload = {
            'devices': [{
                'device': 'secret-raw-device-id-001',
                'age_seconds': 5,
                'expires_in': 40,
                'app': 'code.exe',
                'app_details': {'label': 'VS Code', 'active_for_ms': 120000},
                'device_state': {'battery_percent': 84, 'charging': True},
            }]
        }
        for theme in ('light', 'dark', 'pure_black'):
            html_doc = render_live_status_html(payload, theme=theme)
            mode = FLCLASH_TOKENS['modes'][theme]
            self.assertIn(mode['bg'], html_doc)
            self.assertIn(mode['card_surface'], html_doc)
            self.assertIn(mode['border'], html_doc)
            self.assertNotIn('http://', html_doc)
            self.assertNotIn('https://', html_doc)
            self.assertNotIn('@import', html_doc)
            self.assertNotIn('<link', html_doc)
            self.assertNotIn('{{', html_doc)
            self.assertNotIn('{%', html_doc)
        # Pure black must use #000000
        self.assertIn('#000000', render_live_status_html(payload, theme='pure_black'))

    def test_bento_privacy_omits_unauthorized_fields_and_never_leaks_device_id(self):
        payload = {
            'devices': [{
                'device': 'd_deadbeef9999secret',
                'age_seconds': 3,
                'music': {
                    'playing': True,
                    'playback_status': 'playing',
                    'media_kind': 'video',
                    'lyric': 'Only lyric shared <script>alert(1)</script>',
                    'position_known': False,
                },
                'resources': {'thermal_status': 3},
            }]
        }
        html_doc = render_live_status_html(payload)
        self.assertNotIn('d_deadbeef9999secret', html_doc)
        self.assertIn('设备 1', html_doc)
        # XSS escaped
        self.assertNotIn('<script>alert(1)</script>', html_doc)
        self.assertIn('&lt;script&gt;alert(1)&lt;/script&gt;', html_doc)
        # Omitted unauthorized Bento sections must not render placeholder titles
        self.assertNotIn('前台应用', html_doc)
        self.assertNotIn('设备与电源', html_doc)
        self.assertNotIn('网络与声音', html_doc)
        self.assertNotIn('WhatPulse 统计', html_doc)
        # Music progress omitted when position_known=False
        self.assertNotIn('<div class="progress-meta">', html_doc)
        # Thermal status rendered as level, not Celsius
        self.assertIn('3/6', html_doc)
        self.assertNotIn('3°C', html_doc)

    def test_jinja_delimiters_escaped_in_user_and_device_strings(self):
        live_payload = {
            'devices': [{
                'device': 'd1',
                'device_label': 'My {{7*7}} Laptop {% print(1) %}',
                'app': 'app_{{{{foo}}}}',
                'app_details': {'label': 'Editor {{7*7}}'},
                'manual_status': {'text': 'Busy {% print(1) %}'},
                'music': {
                    'playing': True,
                    'playback_status': 'playing',
                    'media_kind': 'music',
                    'title': 'Song {{7*7}}',
                    'artist': 'Artist {% print(1) %}',
                    'lyric': 'Line {{7*7}} and {% print(1) %}',
                },
            }]
        }
        live_html = render_live_status_html(live_payload)
        self.assertNotIn('{{', live_html)
        self.assertNotIn('{%', live_html)
        self.assertNotIn('}}', live_html)
        self.assertNotIn('%}', live_html)
        self.assertIn('&#123;&#123;7*7&#125;&#125;', live_html)
        self.assertIn('&#123;% print(1) %&#125;', live_html)

        hist_payload = {
            'status': 'available',
            'devices': [{
                'device': 'd2',
                'device_label': 'Phone {{7*7}}',
                'timezone': 'UTC',
                'sampled_at': 1761292800,
                'days': [{'date': '2026-10-24', 'known_ms': 60000, 'screen_ms': 60000}],
                'app_ranking': [
                    {'package': 'pkg.{{7*7}}', 'label': 'App {% print(1) %}', 'foreground_ms': 60000, 'sessions': 1},
                ],
            }],
        }
        hist_html = render_usage_history_html(hist_payload, days=1)
        self.assertNotIn('{{', hist_html)
        self.assertNotIn('{%', hist_html)
        self.assertNotIn('}}', hist_html)
        self.assertNotIn('%}', hist_html)
        self.assertIn('&#123;&#123;7*7&#125;&#125;', hist_html)
        self.assertIn('&#123;% print(1) %&#125;', hist_html)

    def test_usage_history_respects_independent_sub_scopes(self):
        # Only hourly authorized (no summary, no apps)
        hourly_only = {
            'status': 'available',
            'devices': [{
                'device': 'raw-phone-id',
                'timezone': 'Asia/Shanghai',
                'sampled_at': 1761292800,
                'days': [{
                    'date': '2026-10-24',
                    'known_ms': 3600000,
                    'hourly_screen_ms': [0] * 20 + [1800000, 900000, 0, 0],
                }],
            }],
        }
        html_hourly = render_usage_history_html(hourly_only, days=1)
        self.assertNotIn('raw-phone-id', html_hourly)
        self.assertIn('设备 1', html_hourly)
        self.assertIn('<svg', html_hourly)
        self.assertIn('24 小时屏幕分布', html_hourly)
        self.assertNotIn('<div class="kpi-trio"', html_hourly)
        self.assertNotIn('屏幕使用时长', html_hourly)
        self.assertNotIn('应用使用排行', html_hourly)

        # Only apps authorized (no summary, no hourly)
        apps_only = {
            'status': 'available',
            'devices': [{
                'device': 'raw-phone-id',
                'device_label': 'Pixel 9',
                'timezone': 'Asia/Shanghai',
                'sampled_at': 1761292800,
                'days': [{'date': '2026-10-24', 'known_ms': 3600000}],
                'app_ranking': [
                    {'package': 'com.example.reader', 'label': 'Reader', 'foreground_ms': 1200000, 'sessions': 5},
                ],
                'ranking_limit': 50,
            }],
        }
        html_apps = render_usage_history_html(apps_only, days=7)
        self.assertIn('Pixel 9', html_apps)
        self.assertIn('应用使用排行', html_apps)
        self.assertIn('Reader', html_apps)
        self.assertNotIn('<svg', html_apps)
        self.assertNotIn('<div class="kpi-trio"', html_apps)

        # Full summary + multi-day chart
        full_7d = {
            'status': 'available',
            'devices': [{
                'device': 'raw-phone-id',
                'device_label': 'Pixel 9',
                'timezone': 'Asia/Shanghai',
                'sampled_at': 1761292800,
                'days': [
                    {'date': '2026-10-23', 'known_ms': 86400000, 'screen_ms': 7200000, 'unlocked_ms': 5400000, 'unlocks': 20},
                    {'date': '2026-10-24', 'known_ms': 43200000, 'screen_ms': 3600000, 'unlocked_ms': 2700000, 'unlocks': 10},
                ],
            }],
        }
        html_full = render_usage_history_html(full_7d, days=7, theme='pure_black')
        self.assertIn('<div class="kpi-trio"', html_full)
        self.assertIn('3h 0m', html_full)
        self.assertIn('30', html_full)
        self.assertIn('每日屏幕时长分布', html_full)
        self.assertIn('#000000', html_full)

    async def test_multi_tool_attaches_up_to_two_cards_without_overwriting_and_works_without_message_id(self):
        live_payload = {'devices': [{'device': 'd1', 'app': 'code', 'app_details': {'label': 'VS Code'}}]}
        hist_payload = {
            'status': 'available',
            'devices': [{
                'device': 'd2',
                'timezone': 'Asia/Shanghai',
                'sampled_at': 1761292800,
                'days': [{'date': '2026-10-24', 'known_ms': 60000, 'screen_ms': 60000, 'unlocked_ms': 30000, 'unlocks': 2}],
            }],
        }
        self.adapter._http_client = BotHttpClient(
            transport=httpx.MockTransport(
                lambda r: httpx.Response(200, json=hist_payload if '/usage/' in str(r.url) else live_payload)
            )
        )
        rendered_htmls = []

        async def fake_html_render(html_doc, data, return_url=False):
            rendered_htmls.append(html_doc)
            return f'PNG_{len(rendered_htmls)}'.encode()

        self.adapter.html_render = fake_html_render
        # Event WITHOUT message_obj.message_id (falls back to id(event))
        event = self._event('今天和现在都在干嘛', msg_id=None)

        out1 = json.loads(await self.adapter.get_my_status(event, attach_card=True))
        out2 = json.loads(await self.adapter.get_usage_history(event, days=1, attach_card=True))
        # Third call in same turn hits cap of 2 cards
        out3 = json.loads(await self.adapter.get_my_status(event, attach_card=True))

        self.assertTrue(out1['card_attached'])
        self.assertTrue(out2['card_attached'])
        self.assertFalse(out3['card_attached'])
        self.assertEqual(len(rendered_htmls), 2)

        await self.adapter.attach_pending_cards(event)
        chain = event.get_result().chain
        self.assertEqual(chain, [('IMG', b'PNG_1'), ('IMG', b'PNG_2')])
        # Second drain is empty (no leftover)
        await self.adapter.attach_pending_cards(event)
        self.assertEqual(len(chain), 2)

    async def test_plain_text_fallback_when_renderer_unavailable_or_times_out(self):
        live_payload = {'devices': [{'device': 'd1', 'app': 'code'}]}
        self.adapter._http_client = BotHttpClient(
            transport=httpx.MockTransport(lambda r: httpx.Response(200, json=live_payload))
        )

        # Case 1: Playwright missing/unavailable and no html_render
        with patch.object(self.adapter._get_card_renderer(), '_render_with_playwright', side_effect=RuntimeError('no browser')):
            event1 = self._event('我在干什么', msg_id='m1')
            res1 = json.loads(await self.adapter.get_my_status(event1, attach_card=True))
        self.assertFalse(res1['card_attached'])
        self.assertEqual(res1['devices'], live_payload['devices'])
        await self.adapter.attach_pending_cards(event1)
        self.assertEqual(event1.get_result().chain, [])

        # Case 2: Timeout
        async def slow_render(html_doc, *, star=None):
            await asyncio.sleep(1.0)
            return b'late'

        renderer = CardRenderer()
        with patch.object(renderer, '_render_inner', side_effect=slow_render):
            out = await renderer.render_png('<html></html>', timeout=0.05)
        self.assertIsNone(out)

    async def test_attach_card_false_skips_rendering_and_from_filesystem_cleans_up_temp_files(self):
        live_payload = {'devices': [{'device': 'd1', 'app': 'code'}]}
        self.adapter._http_client = BotHttpClient(
            transport=httpx.MockTransport(lambda r: httpx.Response(200, json=live_payload))
        )
        render_mock = AsyncMock(return_value=b'PNG')
        self.adapter.html_render = render_mock

        event_no_card = self._event('我在玩游戏吗', msg_id='m2')
        res = json.loads(await self.adapter.get_my_status(event_no_card, attach_card=False))
        self.assertFalse(res['card_attached'])
        render_mock.assert_not_called()

        # Test Image.fromFileSystem temp file creation and deterministic cleanup
        created_paths = []
        self.adapter._image_cls = types.SimpleNamespace(
            fromFileSystem=lambda p: created_paths.append(p) or ('FS_IMG', p)
        )
        event_fs = self._event('我在干什么', msg_id='m3')
        res_fs = json.loads(await self.adapter.get_my_status(event_fs, attach_card=True))
        self.assertTrue(res_fs['card_attached'])
        await self.adapter.attach_pending_cards(event_fs)
        self.assertEqual(len(created_paths), 1)
        self.assertTrue(os.path.exists(created_paths[0]))
        await self.adapter.cleanup_card_temp_files(event_fs)
        self.assertFalse(os.path.exists(created_paths[0]))

    async def test_group_theme_override_and_ttl_cache_eviction(self):
        self.m.configuration = lambda: {
            'url': 'https://example.com',
            'card_theme': 'light',
            'groups': {'123456': {'bot_token': 'x' * 32, 'card_theme': 'pure_black'}},
        }
        live_payload = {'devices': [{'device': 'd1', 'app': 'code'}]}
        self.adapter._http_client = BotHttpClient(
            transport=httpx.MockTransport(lambda r: httpx.Response(200, json=live_payload))
        )
        seen_html = []

        async def fake_html_render(html_doc, data, return_url=False):
            seen_html.append(html_doc)
            return b'PNG'

        self.adapter.html_render = fake_html_render
        event_stale = self._event('我在干什么', msg_id='stale-turn')
        await self.adapter.get_my_status(event_stale, attach_card=True)
        self.assertIn('#000000', seen_html[0])
        self.assertEqual(self.adapter._pending_count('stale-turn'), 1)

        # Simulate >120s elapsed for aborted LLM turn cleanup
        store = self.adapter._get_pending_store()
        _, cards = store['stale-turn']
        store['stale-turn'] = (0.0, cards)
        with patch.object(self.m.time, 'monotonic', return_value=200.0):
            self.assertEqual(self.adapter._pending_count('stale-turn'), 0)
            self.assertNotIn('stale-turn', store)
