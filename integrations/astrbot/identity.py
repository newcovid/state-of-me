"""Verify the structured subject selected by the model against platform identity."""


async def resolve_subject(event, subject):
    if not isinstance(subject, str):
        return None, '查询对象参数需要字符串：self、group_owner 或具体 QQ。'
    subject = subject.strip()
    if subject == 'self':
        return str(event.get_sender_id()), None
    if subject != 'group_owner' and not (subject.isascii() and subject.isdecimal() and 5 <= len(subject) <= 12):
        return None, '查询对象参数无效，请由 AI 确认对象后传入 self、group_owner 或具体 QQ。'
    if subject == str(event.get_self_id()):
        return None, '查询对象是机器人自身，请确认用户实际询问的人。'
    if subject == str(event.get_sender_id()):
        return subject, None
    try:
        api = event.bot.api
        if subject == 'group_owner':
            members = await api.call_action('get_group_member_list', group_id=int(event.get_group_id()), no_cache=True)
            if isinstance(members, dict):
                members = members.get('data', [])
            owners = [str(member['user_id']) for member in members if member.get('role') == 'owner']
            if len(owners) == 1:
                return owners[0], None
        else:
            member = await api.call_action('get_group_member_info', group_id=int(event.get_group_id()), user_id=int(subject), no_cache=True)
            if isinstance(member, dict) and isinstance(member.get('data'), dict):
                member = member['data']
            if isinstance(member, dict) and str(member.get('user_id')) == subject:
                return subject, None
    except Exception:
        pass
    return None, '无法通过 QQ 确认查询对象在本群的身份，本次未读取状态。'
