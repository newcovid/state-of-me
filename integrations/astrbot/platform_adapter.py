"""Platform adapter abstraction decoupling QQ/OneBot specifics from AstrBot logic."""
from __future__ import annotations

from typing import Any, Protocol, runtime_checkable


@runtime_checkable
class PlatformAdapter(Protocol):
    """Minimal platform boundary needed by identity verification and adapter hooks."""

    def get_platform_name(self, event: Any) -> str: ...

    def get_sender_id(self, event: Any) -> str: ...

    def get_self_id(self, event: Any) -> str: ...

    def get_group_id(self, event: Any) -> str: ...

    def get_mentions(self, event: Any) -> list[str]: ...

    async def get_group_owner(self, event: Any) -> str | None: ...

    async def verify_group_member(self, event: Any, user_id: str) -> bool: ...


class AiocqhttpPlatformAdapter:
    """PlatformAdapter implementation for AstrBot aiocqhttp / OneBot v11 events."""

    def get_platform_name(self, event: Any) -> str:
        return str(event.get_platform_name())

    def get_sender_id(self, event: Any) -> str:
        return str(event.get_sender_id())

    def get_self_id(self, event: Any) -> str:
        return str(event.get_self_id())

    def get_group_id(self, event: Any) -> str:
        return str(event.get_group_id())

    def get_mentions(self, event: Any) -> list[str]:
        self_id = self.get_self_id(event)
        mentions: list[str] = []
        seen: set[str] = set()
        messages = event.get_messages() if callable(getattr(event, 'get_messages', None)) else []
        for item in messages or ():
            if type(item).__name__ == 'At':
                qq = str(getattr(item, 'qq', ''))
                if qq and qq != self_id and qq not in seen:
                    seen.add(qq)
                    mentions.append(qq)
        return mentions

    async def get_group_owner(self, event: Any) -> str | None:
        try:
            api = event.bot.api
            members = await api.call_action(
                'get_group_member_list',
                group_id=int(self.get_group_id(event)),
                no_cache=True,
            )
            if isinstance(members, dict):
                members = members.get('data', [])
            if not isinstance(members, list):
                return None
            owners = [
                str(member['user_id'])
                for member in members
                if isinstance(member, dict) and member.get('role') == 'owner' and 'user_id' in member
            ]
            if len(owners) == 1:
                return owners[0]
        except Exception:
            return None
        return None

    async def verify_group_member(self, event: Any, user_id: str) -> bool:
        try:
            api = event.bot.api
            member = await api.call_action(
                'get_group_member_info',
                group_id=int(self.get_group_id(event)),
                user_id=int(user_id),
                no_cache=True,
            )
            if isinstance(member, dict) and isinstance(member.get('data'), dict):
                member = member['data']
            return isinstance(member, dict) and str(member.get('user_id')) == str(user_id)
        except Exception:
            return False
