"""Verify the structured subject selected by the model against platform identity."""
from __future__ import annotations

import re
from typing import Any

from .platform_adapter import AiocqhttpPlatformAdapter, PlatformAdapter

_DEFAULT_ADAPTER = AiocqhttpPlatformAdapter()
_NUMERIC_ID = re.compile(r'^\d{5,12}$')
_OFFICIAL_OPENID = re.compile(r'^[A-Fa-f0-9]{16,64}$')


def is_numeric_id(value: str) -> bool:
    return bool(isinstance(value, str) and value.isascii() and _NUMERIC_ID.fullmatch(value))


def is_official_openid(value: str) -> bool:
    return bool(isinstance(value, str) and value.isascii() and _OFFICIAL_OPENID.fullmatch(value))


def normalize_member_id(raw_id: Any) -> str:
    value = str(raw_id or '').strip()
    return value.upper() if is_official_openid(value) else value


def canonical_member_id(
    raw_id: Any,
    cfg: dict[str, Any] | None = None,
    group_cfg: dict[str, Any] | None = None,
) -> str:
    """Normalize a platform sender ID and resolve explicit QQ Official -> legacy QQ mappings."""
    member = normalize_member_id(raw_id)
    if not member:
        return ''
    for table in ((group_cfg or {}).get('official_members'), (cfg or {}).get('official_members')):
        if isinstance(table, dict):
            mapped = table.get(member) or table.get(member.lower())
            if isinstance(mapped, str) and mapped.strip():
                return normalize_member_id(mapped)
    return member


def resolve_group(
    cfg: dict[str, Any],
    event: Any,
    adapter: PlatformAdapter | None = None,
) -> tuple[str | None, dict[str, Any] | None]:
    """Return (logical_group_id, group_binding_dict) for qq_official or aiocqhttp."""
    platform = adapter or _DEFAULT_ADAPTER
    platform_name = platform.get_platform_name(event)
    raw_group = platform.get_group_id(event).strip()
    if not raw_group:
        return None, None

    if platform_name == 'qq_official':
        official = cfg.get('official_groups', {})
        if not isinstance(official, dict):
            return None, None
        binding = official.get(raw_group) or official.get(raw_group.upper())
        if not isinstance(binding, dict) or not binding.get('bot_token'):
            return None, None
        logical_group = str(binding.get('group_id') or '').strip()
        if not is_numeric_id(logical_group):
            return None, None
        return logical_group, binding

    if platform_name == 'aiocqhttp':
        groups = cfg.get('groups', {})
        if not isinstance(groups, dict):
            return None, None
        binding = groups.get(raw_group)
        if not isinstance(binding, dict) or not binding.get('bot_token'):
            return None, None
        return raw_group, binding

    return None, None


async def resolve_subject(
    event,
    subject,
    adapter: PlatformAdapter | None = None,
    group_cfg: dict[str, Any] | None = None,
    cfg: dict[str, Any] | None = None,
):
    platform = adapter or _DEFAULT_ADAPTER
    if not isinstance(subject, str):
        return None, '查询对象参数需要字符串：self、group_owner 或具体成员标识。'
    subject = subject.strip()
    platform_name = platform.get_platform_name(event)
    raw_sender = platform.get_sender_id(event).strip()
    sender_id = canonical_member_id(raw_sender, cfg, group_cfg)
    self_id = platform.get_self_id(event).strip()

    if subject == 'self':
        if not sender_id:
            return None, '无法读取当前发言者的平台身份，本次未读取状态。'
        return sender_id, None

    if subject == self_id:
        return None, '查询对象是机器人自身，请确认用户实际询问的人。'

    if platform_name == 'qq_official':
        if subject == 'group_owner':
            owner = (group_cfg or {}).get('group_owner')
            if isinstance(owner, str) and owner.strip():
                resolved_owner = canonical_member_id(owner, cfg, group_cfg)
                if is_numeric_id(resolved_owner) or is_official_openid(resolved_owner):
                    return resolved_owner, None
            return None, '本群尚未配置官方渠道的群主身份映射，暂无法查询群主状态。'

        norm_subject = normalize_member_id(subject)
        if norm_subject in (normalize_member_id(raw_sender), sender_id):
            return sender_id, None

        # Only allow querying other members if explicitly verified in config (never trust unverified LLM guesses).
        verified: set[str] = set()
        owner = (group_cfg or {}).get('group_owner')
        if isinstance(owner, str) and owner.strip():
            verified.add(normalize_member_id(owner))
            verified.add(canonical_member_id(owner, cfg, group_cfg))
        for table in ((group_cfg or {}).get('official_members'), (cfg or {}).get('official_members')):
            if isinstance(table, dict):
                for k, v in table.items():
                    verified.add(normalize_member_id(k))
                    verified.add(normalize_member_id(v))
        if norm_subject in verified:
            return canonical_member_id(norm_subject, cfg, group_cfg), None

        return None, 'QQ 官方渠道无法通过群成员列表校验未登记成员的身份；当前支持查询本人（self）或已配置的群主（group_owner）。'

    if subject != 'group_owner' and not is_numeric_id(subject):
        return None, '查询对象参数无效，请由 AI 确认对象后传入 self、group_owner 或具体 QQ。'
    if subject == raw_sender:
        return subject, None
    if subject == 'group_owner':
        owner = await platform.get_group_owner(event)
        if owner:
            return owner, None
    else:
        if await platform.verify_group_member(event, subject):
            return subject, None
    return None, '无法通过 QQ 确认查询对象在本群的身份，本次未读取状态。'
