import copy
import json
import logging
import os
import tempfile
import time
from typing import Any

from astrbot.api.event import AstrMessageEvent, filter
from astrbot.api.star import Context, Star, register

try:
    from astrbot.api.message_components import Image as AstrImage
except ImportError:
    AstrImage = None

from .card_renderer import (
    CardRenderer,
    render_live_status_html,
    render_usage_history_html,
)
from .http_client import BotHttpClient, HttpStatusError
from .identity import (
    canonical_member_id,
    is_numeric_id,
    is_official_openid,
    resolve_group,
    resolve_subject,
)
from .platform_adapter import AiocqhttpPlatformAdapter, PlatformAdapter

logger = logging.getLogger(__name__)

_PENDING_TTL_SECONDS = 120.0
_MAX_CARDS_PER_TURN = 2
_MAX_PENDING_EVENTS = 256
_CARD_RENDER_TIMEOUT_SECONDS = 5.0

_on_decorating_result = getattr(filter, 'on_decorating_result', None) or (lambda **k: lambda f: f)
_after_message_sent = getattr(filter, 'after_message_sent', None) or (lambda **k: lambda f: f)


def validate_signals(result):
    """Preserve the authorized snapshot; validate facts without interpreting the question."""
    result = copy.deepcopy(result)
    for device in result.get('devices', []):
        music = device.get('music')
        if music and not (music.get('playing') is True and music.get('playback_status', 'unknown') in ('playing', 'unknown')):
            device.pop('music', None)
    return result


def configuration():
    with open(os.environ.get('SOM_ADAPTER_CONFIG', '/AstrBot/data/state-of-me.json'), encoding='utf-8') as f:
        return json.load(f)


def _event_key(event: Any) -> Any:
    msg_obj = getattr(event, 'message_obj', None)
    msg_id = getattr(msg_obj, 'message_id', None) if msg_obj is not None else None
    return msg_id if msg_id is not None else id(event)


def _build_status_semantics(devices: list[dict[str, Any]], card_attached: bool) -> dict[str, str]:
    sem: dict[str, str] = {
        'scope': '仅subject_qq已授权实时快照；缺失=未授权/未知(非0/否)；不同device勿混用，无label称设备1/2',
        'rule': '图卡已附，简答1-2句；不推断注视/休息/离线' if card_attached else '仅客观观测，简答1-2句；不推断注视/休息/离线',
    }
    has_music = False
    music_no_pos = False
    music_no_dur = False
    music_no_title = False
    has_app_details = False
    has_audio = False
    has_thermal = False
    has_manual = False
    has_presence = False
    has_fullscreen = False
    has_whatpulse = False

    for dev in devices:
        if not isinstance(dev, dict):
            continue
        music = dev.get('music')
        if isinstance(music, dict) and music:
            has_music = True
            if music.get('position_known') is False or 'position_ms' not in music:
                music_no_pos = True
            if not music.get('duration_ms'):
                music_no_dur = True
            if not music.get('title'):
                music_no_title = True
        if isinstance(dev.get('app_details'), dict) and dev['app_details']:
            has_app_details = True
        if isinstance(dev.get('audio'), dict) and dev['audio']:
            has_audio = True
        res = dev.get('resources')
        if isinstance(res, dict) and res.get('thermal_status') is not None:
            has_thermal = True
        if isinstance(dev.get('manual_status'), dict) and dev['manual_status']:
            has_manual = True
        if isinstance(dev.get('presence'), dict) and dev['presence']:
            has_presence = True
        disp = dev.get('display')
        if isinstance(disp, dict) and disp.get('fullscreen') is not None:
            has_fullscreen = True
        if isinstance(dev.get('usage_summary'), dict) and dev['usage_summary']:
            has_whatpulse = True

    if has_music:
        notes = ['media_kind:video=视频,unknown=媒体(不猜歌)', '仅当前播放']
        if music_no_pos:
            notes.append('缺position不报进度')
        if music_no_dur:
            notes.append('缺duration不算比例')
        if music_no_title:
            notes.append('缺title不编歌名')
        sem['music'] = '；'.join(notes)
    if has_app_details:
        sem['app'] = 'active_for_ms为当前片段非全天；input_idle仅缺输入'
    if has_audio:
        sem['audio'] = 'connected_output_types仅可用输出，不证明正在戴耳机'
    if has_thermal:
        sem['thermal'] = 'thermal_status为0-6热等级非摄氏度'
    if has_manual:
        sem['manual'] = 'manual_status为用户自述非核实'
    if has_presence:
        sem['presence'] = 'idle仅缺输入不证明休息'
    if has_fullscreen:
        sem['display'] = 'fullscreen不等于正在游戏'
    if has_whatpulse:
        sem['whatpulse'] = '无account_为本机Pulse后累计非今日；account_含他机勿相加；realtime_为原文本；last_input为本地时间'
    return sem


def _build_history_semantics(card_attached: bool) -> dict[str, str]:
    return {
        'scope': '仅手机已授权历史；summary/apps/hourly独立授权，缺失非0；不代表当前在线；无label称设备1/2',
        'rule': (
            '图卡已附，简答1-2句；按timezone/sampled_at说明截止与known_ms覆盖；screen_ms非注视；apps前50可重叠，勿跨设备相加'
            if card_attached
            else '按timezone/sampled_at说明截止与known_ms覆盖；screen_ms非注视；apps前50可重叠，勿跨设备相加'
        ),
    }


def _resolve_card_options(cfg: dict[str, Any], binding: dict[str, Any]) -> tuple[bool, str, str]:
    enabled = binding.get('cards_enabled', cfg.get('cards_enabled', True))
    theme = binding.get('card_theme', cfg.get('card_theme', 'dark'))
    seed = binding.get('card_seed', cfg.get('card_seed', 'indigo_slate'))
    return bool(enabled), str(theme or 'dark'), str(seed or 'indigo_slate')


@register("state_of_me", "State of Me contributors", "Read identity-bound personal presence", "0.18.1")
class StateOfMe(Star):
    def __init__(self, context: Context):
        super().__init__(context)
        self._platform: PlatformAdapter = AiocqhttpPlatformAdapter()
        self._http_client: BotHttpClient = BotHttpClient()
        self._card_renderer: CardRenderer = CardRenderer()
        self._pending_cards: dict[Any, tuple[float, list[bytes]]] = {}
        self._temp_files: dict[Any, tuple[float, list[str]]] = {}

    def _get_platform(self) -> PlatformAdapter:
        platform = getattr(self, '_platform', None)
        if platform is None:
            platform = AiocqhttpPlatformAdapter()
            self._platform = platform
        return platform

    def _get_http_client(self) -> BotHttpClient:
        client = getattr(self, '_http_client', None)
        if client is None:
            client = BotHttpClient()
            self._http_client = client
        return client

    def _get_card_renderer(self) -> CardRenderer:
        renderer = getattr(self, '_card_renderer', None)
        if renderer is None:
            renderer = CardRenderer()
            self._card_renderer = renderer
        return renderer

    def _get_pending_store(self) -> dict[Any, tuple[float, list[bytes]]]:
        store = getattr(self, '_pending_cards', None)
        if store is None:
            store = {}
            self._pending_cards = store
        return store

    def _get_temp_store(self) -> dict[Any, tuple[float, list[str]]]:
        store = getattr(self, '_temp_files', None)
        if store is None:
            store = {}
            self._temp_files = store
        return store

    def _prune_caches(self, now: float | None = None) -> None:
        ts = now if now is not None else time.monotonic()
        pending = self._get_pending_store()
        expired_keys = [k for k, (created, _) in pending.items() if ts - created > _PENDING_TTL_SECONDS]
        for k in expired_keys:
            pending.pop(k, None)
        while len(pending) > _MAX_PENDING_EVENTS:
            oldest_key = min(pending.keys(), key=lambda k: pending[k][0])
            pending.pop(oldest_key, None)

        temps = self._get_temp_store()
        expired_temp_keys = [k for k, (created, _) in temps.items() if ts - created > _PENDING_TTL_SECONDS]
        for k in expired_temp_keys:
            _, paths = temps.pop(k, (0.0, []))
            self._unlink_paths(paths)

    @staticmethod
    def _unlink_paths(paths: list[str]) -> None:
        for path in paths:
            try:
                if path and os.path.exists(path):
                    os.unlink(path)
            except OSError:
                pass

    def _pending_count(self, key: Any) -> int:
        self._prune_caches()
        entry = self._get_pending_store().get(key)
        return len(entry[1]) if entry else 0

    def _append_pending_card(self, key: Any, png_bytes: bytes) -> bool:
        now = time.monotonic()
        self._prune_caches(now)
        store = self._get_pending_store()
        entry = store.get(key)
        cards = list(entry[1]) if entry else []
        if len(cards) >= _MAX_CARDS_PER_TURN:
            return False
        cards.append(png_bytes)
        store[key] = (now, cards)
        return True

    def _pop_pending_cards(self, key: Any) -> list[bytes]:
        self._prune_caches()
        entry = self._get_pending_store().pop(key, None)
        return entry[1] if entry else []

    def _make_image_component(self, key: Any, png_bytes: bytes) -> Any | None:
        img_cls = getattr(self, '_image_cls', None) or AstrImage
        if img_cls is None:
            try:
                from astrbot.api.message_components import Image as imported_img
                img_cls = imported_img
            except ImportError:
                return None
        from_bytes = getattr(img_cls, 'fromBytes', None)
        if callable(from_bytes):
            return from_bytes(png_bytes)
        from_fs = getattr(img_cls, 'fromFileSystem', None)
        if callable(from_fs):
            fd, path = tempfile.mkstemp(prefix='som-card-', suffix='.png')
            try:
                with os.fdopen(fd, 'wb') as f:
                    f.write(png_bytes)
            except Exception:
                self._unlink_paths([path])
                raise
            temps = self._get_temp_store()
            _, paths = temps.get(key, (time.monotonic(), []))
            paths.append(path)
            temps[key] = (time.monotonic(), paths)
            return from_fs(path)
        return None

    async def terminate(self) -> None:
        http_client = getattr(self, '_http_client', None)
        if http_client is not None:
            await http_client.aclose()
        renderer = getattr(self, '_card_renderer', None)
        if renderer is not None:
            await renderer.aclose()
        pending = getattr(self, '_pending_cards', None)
        if pending is not None:
            pending.clear()
        temps = getattr(self, '_temp_files', None)
        if temps is not None:
            for _, paths in list(temps.values()):
                self._unlink_paths(paths)
            temps.clear()

    @filter.event_message_type(filter.EventMessageType.ALL)
    async def bind_account(self, event: AstrMessageEvent):
        """Bind only the authenticated QQ sender, never an LLM-supplied identity."""
        parts = event.message_str.strip().split()
        if not parts or parts[0] not in ('/状态绑定', '状态绑定') or len(parts) > 2:
            return
        event.stop_event()
        platform = self._get_platform()
        code = parts[1] if len(parts) == 2 else ''
        try:
            cfg = configuration()
        except Exception:
            yield event.plain_result('状态服务配置不可用，请联系机器人维护者。')
            return
        group, binding = resolve_group(cfg, event, adapter=platform)
        if not group or not binding:
            yield event.plain_result('本群尚未开放账号绑定。')
            return
        if len(code) != 8 or any(ch not in 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz23456789' for ch in code):
            yield event.plain_result('请在 Android、Windows 客户端或网页账号的“QQ 群分享”生成验证命令，再在对应群发送 /状态绑定 八位验证码。')
            return
        if not cfg['url'].startswith('https://'):
            yield event.plain_result('状态服务配置错误。')
            return
        member_id = canonical_member_id(platform.get_sender_id(event), cfg, binding)
        if not (is_numeric_id(member_id) or is_official_openid(member_id)):
            yield event.plain_result('无法读取你的有效平台身份标识，请联系维护者。')
            return
        try:
            result = await self._get_http_client().post_json(
                cfg['url'].rstrip('/') + '/v1/bot/bind',
                json_body={
                    'code': code.upper(),
                    'group_id': group,
                    'qq': member_id,
                },
                headers={
                    'Authorization': 'Bearer ' + binding['bot_token'],
                    'Content-Type': 'application/json',
                },
                max_bytes=4096,
            )
            yield event.plain_result(result['detail'])
        except HttpStatusError as error:
            if error.status_code == 404:
                detail = '绑定码已过期、输入错误或不属于此群。请在客户端或网页为本群重新生成验证命令。'
            elif error.status_code == 409:
                detail = '此绑定码已提交过其他 QQ。请在客户端或网页重新生成，不要使用别人转发的命令。'
            elif error.status_code in (401, 403):
                detail = '本群的状态服务接入配置不可用，请联系机器人维护者。'
            elif error.status_code == 429:
                detail = '提交过于频繁，请稍后重试。'
            else:
                detail = '状态服务暂时不可用，请稍后重试。'
            yield event.plain_result(detail)
        except Exception:
            yield event.plain_result('绑定没有完成，请检查绑定码、所属群和有效期后重试。')

    @filter.on_llm_request()
    async def identity_context(self, event, req):
        platform = self._get_platform()
        try:
            cfg = configuration()
            group_id, binding = resolve_group(cfg, event, adapter=platform)
            if not group_id or not binding:
                return
            platform_name = platform.get_platform_name(event)
            sender_id = canonical_member_id(platform.get_sender_id(event), cfg, binding)
            identity_payload: dict[str, Any] = {'sender_qq': sender_id}
            if platform_name == 'aiocqhttp':
                identity_payload['mentioned_qq'] = platform.get_mentions(event)
            else:
                identity_payload['platform'] = platform_name
                identity_payload['group_id'] = group_id
            identity_json = json.dumps(
                identity_payload,
                ensure_ascii=False,
                separators=(',', ':'),
            )
            req.system_prompt = (req.system_prompt or '') + (
                '\n状态查询：按对话选工具(get_my_status实时 / get_usage_history手机历史days=1|7|30，无Win历史)'
                '及subject(self/group_owner/QQ，不明先追问)。'
                '默认attach_card=True，仅单事实简答设False。'
                '群权限独立于公开网页，绑定后需本人另选字段；严禁代用他人或编造缺失。'
                f'身份={identity_json}'
            )
        except (OSError, ValueError, KeyError):
            return

    @_on_decorating_result()
    async def attach_pending_cards(self, event: AstrMessageEvent):
        key = _event_key(event)
        cards = self._pop_pending_cards(key)
        if not cards:
            return
        get_result = getattr(event, 'get_result', None)
        result = get_result() if callable(get_result) else getattr(event, 'result', None)
        if result is None or not hasattr(result, 'chain') or result.chain is None:
            return
        for png_bytes in cards:
            try:
                comp = self._make_image_component(key, png_bytes)
                if comp is not None:
                    result.chain.append(comp)
            except Exception as exc:
                logger.warning('Failed to attach FlClash card to message chain: %s', exc)

    @_after_message_sent()
    async def cleanup_card_temp_files(self, event: AstrMessageEvent):
        key = _event_key(event)
        _, paths = self._get_temp_store().pop(key, (0.0, []))
        self._unlink_paths(paths)

    @filter.llm_tool(name="get_my_status")
    async def get_my_status(self, event: AstrMessageEvent, subject: str = 'self', attach_card: bool = True) -> str:
        '''读取选定群成员当前的实时设备快照。过去一段时间的活动使用 get_usage_history。

        Args:
            subject(str): 由 AI 根据对话选择的对象：self 为真实发言者，group_owner 为本群群主，其他成员传其 QQ。默认 self。
            attach_card(bool): 是否附带 FlClash 风格状态图卡。状态总览/近况/多维度查询传 True；仅简单是/否或单一事实问答可传 False。默认 True。
        '''
        return await self._query(event, subject=subject, attach_card=attach_card)

    @filter.llm_tool(name="get_usage_history")
    async def get_usage_history(
        self,
        event: AstrMessageEvent,
        days: int = 1,
        subject: str = 'self',
        attach_card: bool = True,
    ) -> str:
        '''读取选定群成员过去一段时间的手机活动，包括屏幕使用、解锁、应用排行和趋势，可回答今天/最近做了什么。

        Args:
            days(int): 时间范围，1 为今天，7 为近七天，30 为近三十天。
            subject(str): 由 AI 根据对话选择的对象：self 为真实发言者，group_owner 为本群群主，其他成员传其 QQ。默认 self。
            attach_card(bool): 是否附带 FlClash 风格历史统计图卡。总览/排行/趋势查询传 True；仅单一数字/是/否简答可传 False。默认 True。
        '''
        if type(days) is not int or days not in (1, 7, 30):
            return '时间范围只支持 1、7 或 30 天。'
        return await self._query(event, days, subject, attach_card=attach_card)

    async def _maybe_render_card(
        self,
        event: Any,
        payload: dict[str, Any],
        *,
        cfg: dict[str, Any],
        binding: dict[str, Any],
        history_days: int | None,
        attach_card: bool,
    ) -> bool:
        cards_enabled, card_theme, card_seed = _resolve_card_options(cfg, binding)
        if not attach_card or not cards_enabled:
            return False
        key = _event_key(event)
        if self._pending_count(key) >= _MAX_CARDS_PER_TURN:
            return False
        try:
            if history_days is not None:
                html_doc = render_usage_history_html(
                    payload,
                    days=history_days,
                    theme=card_theme,
                    seed=card_seed,
                )
            else:
                html_doc = render_live_status_html(
                    payload,
                    theme=card_theme,
                    seed=card_seed,
                )
            png_bytes = await self._get_card_renderer().render_png(
                html_doc,
                star=self,
                timeout=_CARD_RENDER_TIMEOUT_SECONDS,
            )
            if not png_bytes:
                return False
            return self._append_pending_card(key, png_bytes)
        except Exception as exc:
            logger.warning('FlClash card rendering failed, falling back to plain text: %s', exc)
            return False

    async def _query(self, event, history_days=None, subject='self', attach_card: bool = True):
        try:
            cfg = configuration()
            platform = self._get_platform()
            group, binding = resolve_group(cfg, event, adapter=platform)
            if not group or not binding:
                return '当前会话未授权查看状态。'
            subject, error = await resolve_subject(event, subject, adapter=platform, group_cfg=binding, cfg=cfg)
            if error:
                return error
            if not cfg['url'].startswith('https://'):
                return '服务配置错误。'

            path = f'/v1/bot/status/{subject}?group_id={group}'
            if history_days is not None:
                path = f'/v1/bot/usage/{subject}?group_id={group}&days={history_days}'
            url = cfg['url'].rstrip('/') + path
            headers = {'Authorization': 'Bearer ' + binding['bot_token']}

            try:
                result = await self._get_http_client().get_json(url, headers=headers, max_bytes=1048576)
            except Exception:
                return '状态服务暂时连接不上，请稍后重试；这不能说明设备主人正在做什么。'

            if result.get('status') == 'not_shared' and history_days is not None:
                return json.dumps({
                    'subject_qq': subject,
                    'status': 'not_shared',
                    'card_attached': False,
                    'detail': '此人尚未向本群分享历史统计。请本人在 Android、Windows 客户端或网页的 QQ 群分享中，为此群选择需要的历史汇总、应用排行或小时分布字段并保存。已验证 QQ 无需重新绑定；本群权限与公开卡片权限彼此独立。',
                }, ensure_ascii=False, separators=(',', ':'))

            if result.get('status') in ('unbound', 'not_shared'):
                return json.dumps({
                    'subject_qq': subject,
                    'status': result['status'],
                    'card_attached': False,
                    'detail': '此人尚未验证 QQ 或未向本群分享数据。可在 Android、Windows 客户端或 ' + cfg['url'].rstrip('/') + '/account 登录，验证自己的 QQ 后为此群勾选分享字段并保存；不能返回其他人的状态。',
                }, ensure_ascii=False, separators=(',', ':'))

            if history_days is not None:
                devices = result.get('devices') or []
                card_attached = False
                if result.get('status') == 'available' and devices:
                    card_attached = await self._maybe_render_card(
                        event,
                        result,
                        cfg=cfg,
                        binding=binding,
                        history_days=history_days,
                        attach_card=bool(attach_card),
                    )
                payload = {
                    'subject_qq': subject,
                    'card_attached': card_attached,
                    'semantics': _build_history_semantics(card_attached),
                    'devices': devices,
                }
                return json.dumps(payload, ensure_ascii=False, separators=(',', ':'))

            result = validate_signals(result)
            if not result.get('devices'):
                return json.dumps({
                    'subject_qq': subject,
                    'status': 'unavailable',
                    'card_attached': False,
                    'detail': '当前没有可读取的新鲜状态，不能据此判断本人离线或没有活动。结合用户的问题简短回答；只有在用户寻求排查帮助时解释采集与授权条件。',
                }, ensure_ascii=False, separators=(',', ':'))

            devices = result['devices']
            card_attached = await self._maybe_render_card(
                event,
                result,
                cfg=cfg,
                binding=binding,
                history_days=None,
                attach_card=bool(attach_card),
            )
            payload = {
                'subject_qq': subject,
                'card_attached': card_attached,
                'semantics': _build_status_semantics(devices, card_attached),
                'devices': devices,
            }
            return json.dumps(payload, ensure_ascii=False, separators=(',', ':'))
        except Exception:
            return '身份校验或状态服务暂不可用，不能确认任何人的当前活动。'
