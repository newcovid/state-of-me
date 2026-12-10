"""FlClash-inspired self-contained HTML -> PNG Bento card renderer for AstrBot."""
from __future__ import annotations

import asyncio
import html
import logging
import os
from datetime import datetime, timezone
from typing import Any
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from .generated_contracts import FLCLASH_TOKENS, LEAF_LABELS

logger = logging.getLogger(__name__)

_DEFAULT_THEME = 'dark'
_DEFAULT_SEED = 'indigo_slate'
_VALID_THEMES = tuple(FLCLASH_TOKENS['modes'].keys())
_VALID_SEEDS = tuple(FLCLASH_TOKENS['seeds'].keys())


def resolve_theme(theme: str | None) -> str:
    if isinstance(theme, str) and theme in _VALID_THEMES:
        return theme
    return _DEFAULT_THEME


def resolve_seed(seed: str | None) -> str:
    if isinstance(seed, str) and seed in _VALID_SEEDS:
        return seed
    return _DEFAULT_SEED


def _esc(value: Any) -> str:
    return (
        html.escape(str(value), quote=True)
        .replace('{', '&#123;')
        .replace('}', '&#125;')
    )


def _device_title(device: dict[str, Any], index: int) -> str:
    label = device.get('device_label')
    if isinstance(label, str) and label.strip():
        return label.strip()
    return f'设备 {index}'


def _fmt_duration_ms(ms: int | float) -> str:
    total_sec = max(0, int(round(ms / 1000)))
    hours, rem = divmod(total_sec, 3600)
    minutes, seconds = divmod(rem, 60)
    if hours > 0:
        return f'{hours}h {minutes}m'
    if minutes > 0:
        return f'{minutes}m {seconds}s'
    return f'{seconds}s'


def _fmt_clock_ms(ms: int | float) -> str:
    total_sec = max(0, int(ms // 1000))
    hours, rem = divmod(total_sec, 3600)
    minutes, seconds = divmod(rem, 60)
    if hours > 0:
        return f'{hours}:{minutes:02d}:{seconds:02d}'
    return f'{minutes:02d}:{seconds:02d}'


def _fmt_bytes(num: int | float) -> str:
    val = float(max(0, num))
    for unit in ('B', 'KB', 'MB', 'GB', 'TB'):
        if val < 1024.0 or unit == 'TB':
            return f'{val:.0f}{unit}' if unit == 'B' else f'{val:.1f}{unit}'
        val /= 1024.0
    return f'{val:.1f}TB'


def _fmt_rate(bps: int | float) -> str:
    return f'{_fmt_bytes(bps)}/s'


def _fmt_timestamp(ts: int | float | None, tz_name: str | None = None) -> str:
    if not isinstance(ts, (int, float)) or ts <= 0:
        return ''
    try:
        zone = ZoneInfo(tz_name) if tz_name else timezone.utc
    except (ZoneInfoNotFoundError, ValueError):
        zone = timezone.utc
    dt = datetime.fromtimestamp(ts, tz=zone)
    return dt.strftime('%Y-%m-%d %H:%M')


def _fmt_bool(val: bool) -> str:
    return '是' if val else '否'


def _label_for(key: str) -> str:
    return LEAF_LABELS.get(key, key)


def _palette(theme: str | None, seed: str | None) -> dict[str, Any]:
    mode_name = resolve_theme(theme)
    seed_name = resolve_seed(seed)
    mode = dict(FLCLASH_TOKENS['modes'][mode_name])
    seed_hex = FLCLASH_TOKENS['seeds'][seed_name]
    if seed_name != _DEFAULT_SEED:
        mode['primary'] = seed_hex
    return {
        'mode_name': mode_name,
        'seed_name': seed_name,
        'colors': mode,
        'geometry': FLCLASH_TOKENS['geometry'],
        'typography': FLCLASH_TOKENS['typography'],
    }


def _base_css(pal: dict[str, Any]) -> str:
    c = pal['colors']
    g = pal['geometry']
    t = pal['typography']
    return f"""
* {{ box-sizing: border-box; margin: 0; padding: 0; }}
html, body {{
  background: {c['bg']};
  color: {c['fg']};
  font-family: {t['sans']};
  -webkit-font-smoothing: antialiased;
}}
body {{
  padding: 16px;
  width: 740px;
}}
.card-root {{
  display: flex;
  flex-direction: column;
  gap: {g['bento_gap']}px;
}}
.hero-capsule {{
  background: {c['card_surface']};
  border: {g['border_width']}px solid {c['border']};
  border-radius: {g['hero_radius']}px;
  padding: 14px 18px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}}
.hero-left {{
  display: flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
}}
.status-dot {{
  width: 10px;
  height: 10px;
  border-radius: {g['chip_radius']}px;
  background: {c['success']};
  flex-shrink: 0;
}}
.hero-title {{
  font-size: 16px;
  font-weight: 700;
  letter-spacing: -0.01em;
}}
.hero-sub {{
  font-size: 12px;
  color: {c['fg_muted']};
}}
.chip-row {{
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}}
.chip {{
  background: {c['card_surface_elevated']};
  border: {g['border_width']}px solid {c['border']};
  border-radius: {g['chip_radius']}px;
  padding: 4px 10px;
  font-size: 11px;
  font-weight: 600;
  color: {c['fg_muted']};
  white-space: nowrap;
}}
.chip-primary {{
  background: {c['primary_container']};
  color: {c['on_primary_container']};
  border-color: transparent;
}}
.device-section {{
  display: flex;
  flex-direction: column;
  gap: 10px;
}}
.device-header {{
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 2px 4px;
}}
.device-name {{
  font-size: 14px;
  font-weight: 700;
  color: {c['fg']};
}}
.bento-grid {{
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: {g['bento_gap']}px;
  grid-auto-flow: dense;
}}
.bento-card {{
  background: {c['card_surface']};
  border: {g['border_width']}px solid {c['border']};
  border-radius: {g['card_radius']}px;
  padding: 14px 16px;
  display: flex;
  flex-direction: column;
  gap: 10px;
  min-width: 0;
}}
.bento-card.span-2 {{
  grid-column: span 2;
}}
.tile-head {{
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}}
.tile-title {{
  font-size: 11px;
  font-weight: 700;
  color: {c['fg_muted']};
  letter-spacing: 0.03em;
}}
.tile-badge {{
  font-size: 11px;
  font-weight: 600;
  padding: 2px 8px;
  border-radius: {g['chip_radius']}px;
  background: {c['card_surface_elevated']};
  color: {c['primary']};
}}
.primary-value {{
  font-size: 17px;
  font-weight: 700;
  line-height: 1.3;
  word-break: break-word;
}}
.secondary-text {{
  font-size: 12px;
  color: {c['fg_muted']};
  line-height: 1.4;
  word-break: break-word;
}}
.lyric-box {{
  background: {c['card_surface_elevated']};
  border-radius: 12px;
  padding: 8px 12px;
  font-size: 12px;
  color: {c['fg']};
  border-left: 3px solid {c['primary']};
  line-height: 1.4;
  word-break: break-word;
}}
.kv-grid {{
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 6px 12px;
}}
.kv-item {{
  display: flex;
  justify-content: space-between;
  align-items: baseline;
  gap: 8px;
  font-size: 12px;
  min-width: 0;
}}
.kv-k {{
  color: {c['fg_muted']};
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}}
.kv-v {{
  font-family: {t['mono']};
  font-weight: 600;
  font-size: 12px;
  color: {c['fg']};
  white-space: nowrap;
}}
.mono {{
  font-family: {t['mono']};
}}
.bar-track {{
  width: 100%;
  height: 6px;
  border-radius: {g['chip_radius']}px;
  background: {c['card_surface_elevated']};
  overflow: hidden;
}}
.bar-fill {{
  height: 100%;
  border-radius: {g['chip_radius']}px;
  background: {c['primary']};
}}
.progress-meta {{
  display: flex;
  justify-content: space-between;
  font-family: {t['mono']};
  font-size: 11px;
  color: {c['fg_muted']};
}}
.kpi-trio {{
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: {g['bento_gap']}px;
}}
.kpi-box {{
  background: {c['card_surface']};
  border: {g['border_width']}px solid {c['border']};
  border-radius: {g['card_radius']}px;
  padding: 12px 14px;
  display: flex;
  flex-direction: column;
  gap: 4px;
}}
.kpi-label {{
  font-size: 11px;
  font-weight: 600;
  color: {c['fg_muted']};
}}
.kpi-val {{
  font-family: {t['mono']};
  font-size: 20px;
  font-weight: 700;
  color: {c['fg']};
}}
.app-row {{
  display: flex;
  flex-direction: column;
  gap: 5px;
}}
.app-meta {{
  display: flex;
  justify-content: space-between;
  align-items: baseline;
  gap: 10px;
  font-size: 12px;
}}
.app-name {{
  font-weight: 600;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}}
.app-dur {{
  font-family: {t['mono']};
  color: {c['fg_muted']};
  font-size: 11px;
  white-space: nowrap;
}}
.footnote {{
  font-size: 11px;
  color: {c['fg_muted']};
  padding: 2px 4px;
  line-height: 1.4;
}}
.sub-divider {{
  border-top: 1px solid {c['border']};
  padding-top: 8px;
  margin-top: 2px;
}}
"""


def _kv_html(pairs: list[tuple[str, str]]) -> str:
    if not pairs:
        return ''
    items = ''.join(
        f'<div class="kv-item"><span class="kv-k">{_esc(k)}</span><span class="kv-v">{_esc(v)}</span></div>'
        for k, v in pairs
    )
    return f'<div class="kv-grid">{items}</div>'


def _build_app_tile(device: dict[str, Any]) -> tuple[str, bool] | None:
    app_id = device.get('app')
    details = device.get('app_details') if isinstance(device.get('app_details'), dict) else {}
    if not app_id and not details:
        return None
    label = details.get('label')
    title = label or app_id or ''
    if not title and not details:
        return None
    sub = app_id if (label and app_id and label != app_id) else ''
    pairs: list[tuple[str, str]] = []
    if details.get('active_for_ms') is not None:
        pairs.append(('片段时长', _fmt_duration_ms(details['active_for_ms'])))
    if details.get('foreground') is not None:
        pairs.append(('前台窗口', _fmt_bool(bool(details['foreground']))))
    if details.get('input_idle') is not None:
        pairs.append(('缺少输入', _fmt_bool(bool(details['input_idle']))))
    if details.get('fullscreen') is not None:
        pairs.append(('全屏', _fmt_bool(bool(details['fullscreen']))))
    if details.get('maximized') is not None:
        pairs.append(('最大化', _fmt_bool(bool(details['maximized']))))
    if details.get('always_on_top') is not None:
        pairs.append(('置顶', _fmt_bool(bool(details['always_on_top']))))
    if details.get('z_order') is not None:
        pairs.append(('层级', str(details['z_order'])))
    body = (
        '<div class="tile-head"><span class="tile-title">前台应用</span>'
        '<span class="tile-badge">观测</span></div>'
        f'<div class="primary-value">{_esc(title)}</div>'
        + (f'<div class="secondary-text mono">{_esc(sub)}</div>' if sub else '')
        + _kv_html(pairs)
    )
    return body, False


def _build_music_tile(device: dict[str, Any]) -> tuple[str, bool] | None:
    music = device.get('music')
    if not isinstance(music, dict) or not music:
        return None
    kind_map = {'music': '音乐', 'video': '视频', 'unknown': '媒体'}
    kind_label = kind_map.get(str(music.get('media_kind') or 'unknown'), '媒体')
    title = music.get('title')
    artist = music.get('artist')
    album = music.get('album')
    player = music.get('player')
    lyric = music.get('lyric')

    meta_parts = [str(p) for p in (artist, album) if isinstance(p, str) and p.strip()]
    pos_known = music.get('position_known') is True
    pos_ms = music.get('position_ms')
    dur_ms = music.get('duration_ms')
    show_progress = pos_known and isinstance(pos_ms, (int, float)) and isinstance(dur_ms, (int, float)) and dur_ms > 0

    parts = [
        f'<div class="tile-head"><span class="tile-title">媒体播放</span>'
        f'<span class="tile-badge">{_esc(kind_label)}</span></div>'
    ]
    if isinstance(title, str) and title.strip():
        parts.append(f'<div class="primary-value">{_esc(title)}</div>')
    elif player:
        parts.append(f'<div class="primary-value">{_esc(kind_label)}播放中</div>')
    if meta_parts:
        parts.append(f'<div class="secondary-text">{_esc(" · ".join(meta_parts))}</div>')
    if isinstance(player, str) and player.strip():
        parts.append(f'<div class="secondary-text mono">播放器: {_esc(player)}</div>')
    if show_progress:
        pct = max(0.0, min(100.0, (float(pos_ms) / float(dur_ms)) * 100.0))
        parts.append(
            f'<div class="bar-track"><div class="bar-fill" style="width:{pct:.1f}%"></div></div>'
            f'<div class="progress-meta"><span>{_fmt_clock_ms(pos_ms)}</span><span>{_fmt_clock_ms(dur_ms)}</span></div>'
        )
    if isinstance(lyric, str) and lyric.strip():
        parts.append(f'<div class="lyric-box">{_esc(lyric)}</div>')

    wide = bool(lyric or (title and meta_parts))
    return ''.join(parts), wide


def _build_device_power_tile(device: dict[str, Any]) -> tuple[str, bool] | None:
    ds = device.get('device_state')
    if not isinstance(ds, dict) or not ds:
        return None
    parts = ['<div class="tile-head"><span class="tile-title">设备与电源</span>']
    badge = ''
    if ds.get('charging') is True:
        badge = '充电中'
    elif ds.get('ac_connected') is True:
        badge = '外接电源'
    elif ds.get('power_save') is True:
        badge = '省电模式'
    if badge:
        parts.append(f'<span class="tile-badge">{_esc(badge)}</span>')
    parts.append('</div>')

    batt = ds.get('battery_percent')
    if isinstance(batt, (int, float)):
        pct = max(0, min(100, int(round(batt))))
        parts.append(f'<div class="primary-value mono">{pct}%</div>')
        parts.append(f'<div class="bar-track"><div class="bar-fill" style="width:{pct}%"></div></div>')

    pairs: list[tuple[str, str]] = []
    if ds.get('screen_on') is not None:
        pairs.append(('屏幕亮起', _fmt_bool(bool(ds['screen_on']))))
    if ds.get('locked') is not None:
        pairs.append(('锁屏', _fmt_bool(bool(ds['locked']))))
    if ds.get('charging') is not None:
        pairs.append(('充电', _fmt_bool(bool(ds['charging']))))
    if ds.get('ac_connected') is not None:
        pairs.append(('外接电源', _fmt_bool(bool(ds['ac_connected']))))
    if ds.get('power_save') is not None:
        pairs.append(('省电模式', _fmt_bool(bool(ds['power_save']))))
    if ds.get('battery_temperature_c') is not None:
        pairs.append(('电池温度', f"{ds['battery_temperature_c']}°C"))
    if ds.get('battery_voltage_mv') is not None:
        pairs.append(('电池电压', f"{ds['battery_voltage_mv']}mV"))
    if ds.get('charge_source') is not None:
        pairs.append(('充电来源', str(ds['charge_source'])))
    if ds.get('battery_health') is not None:
        pairs.append(('电池健康', str(ds['battery_health'])))
    if ds.get('battery_present') is not None:
        pairs.append(('有电池', _fmt_bool(bool(ds['battery_present']))))
    parts.append(_kv_html(pairs))
    if not isinstance(batt, (int, float)) and not pairs:
        return None
    return ''.join(parts), False


def _build_network_audio_tile(device: dict[str, Any]) -> tuple[str, bool] | None:
    net = device.get('network') if isinstance(device.get('network'), dict) else {}
    aud = device.get('audio') if isinstance(device.get('audio'), dict) else {}
    if not net and not aud:
        return None
    pairs: list[tuple[str, str]] = []
    if net.get('connected') is not None:
        pairs.append(('网络连接', _fmt_bool(bool(net['connected']))))
    if net.get('validated') is not None:
        pairs.append(('联网验证', _fmt_bool(bool(net['validated']))))
    if net.get('metered') is not None:
        pairs.append(('计费网络', _fmt_bool(bool(net['metered']))))
    if net.get('transports'):
        pairs.append(('网络类型', '/'.join(str(x) for x in net['transports'])))

    if aud.get('music_volume_percent') is not None:
        pairs.append(('媒体音量', f"{aud['music_volume_percent']}%"))
    if aud.get('media_muted') is not None:
        pairs.append(('媒体静音', _fmt_bool(bool(aud['media_muted']))))
    if aud.get('default_output_form') is not None:
        pairs.append(('默认输出', str(aud['default_output_form'])))
    if aud.get('connected_output_types'):
        pairs.append(('可用输出', '/'.join(str(x) for x in aud['connected_output_types'])))
    if aud.get('active_output_sessions') is not None:
        pairs.append(('音频会话', str(aud['active_output_sessions'])))
    if aud.get('ringer_mode') is not None:
        pairs.append(('响铃模式', str(aud['ringer_mode'])))
    if aud.get('interruption_filter') is not None:
        pairs.append(('免打扰', str(aud['interruption_filter'])))
    if not pairs:
        return None
    title = '网络与声音' if (net and aud) else ('网络状态' if net else '声音输出')
    body = f'<div class="tile-head"><span class="tile-title">{title}</span></div>' + _kv_html(pairs)
    return body, False


def _build_resources_tile(device: dict[str, Any]) -> tuple[str, bool] | None:
    res = device.get('resources')
    if not isinstance(res, dict) or not res:
        return None
    pairs: list[tuple[str, str]] = []
    if res.get('cpu_percent') is not None:
        pairs.append(('CPU', f"{res['cpu_percent']}%"))
    if res.get('available_memory_mib') is not None and res.get('total_memory_mib'):
        avail_g = res['available_memory_mib'] / 1024.0
        total_g = res['total_memory_mib'] / 1024.0
        pairs.append(('可用内存', f'{avail_g:.1f}/{total_g:.1f}GB'))
    elif res.get('available_memory_mib') is not None:
        pairs.append(('可用内存', f"{res['available_memory_mib']}MiB"))
    elif res.get('total_memory_mib') is not None:
        pairs.append(('总内存', f"{res['total_memory_mib']}MiB"))
    if res.get('available_storage_mib') is not None and res.get('total_storage_mib'):
        avail_g = res['available_storage_mib'] / 1024.0
        total_g = res['total_storage_mib'] / 1024.0
        pairs.append(('可用存储', f'{avail_g:.0f}/{total_g:.0f}GB'))
    elif res.get('available_storage_mib') is not None:
        pairs.append(('可用存储', f"{res['available_storage_mib']}MiB"))
    if res.get('low_memory') is not None:
        pairs.append(('低内存', _fmt_bool(bool(res['low_memory']))))
    if res.get('thermal_status') is not None:
        pairs.append(('热等级', f"{res['thermal_status']}/6"))
    if not pairs:
        return None
    body = '<div class="tile-head"><span class="tile-title">系统资源</span></div>' + _kv_html(pairs)
    return body, False


def _build_presence_display_tile(device: dict[str, Any]) -> tuple[str, bool] | None:
    pres = device.get('presence') if isinstance(device.get('presence'), dict) else {}
    disp = device.get('display') if isinstance(device.get('display'), dict) else {}
    health = device.get('collector_health') if isinstance(device.get('collector_health'), dict) else {}
    if not pres and not disp and not health:
        return None
    pairs: list[tuple[str, str]] = []
    if pres.get('state') is not None:
        pairs.append(('活跃状态', str(pres['state'])))
    if pres.get('idle_seconds') is not None:
        pairs.append(('缺输入', f"{pres['idle_seconds']}s"))
    if disp.get('monitor_count') is not None:
        pairs.append(('显示器', str(disp['monitor_count'])))
    if disp.get('remote_session') is not None:
        pairs.append(('远程会话', _fmt_bool(bool(disp['remote_session']))))
    if disp.get('fullscreen') is not None:
        pairs.append(('全屏环境', _fmt_bool(bool(disp['fullscreen']))))
    if health.get('version'):
        pairs.append(('采集器', str(health['version'])))
    for hk in ('notification_access', 'usage_access', 'music_directory_access', 'battery_optimization_exempt'):
        if health.get(hk) is not None:
            pairs.append((_label_for(hk), _fmt_bool(bool(health[hk]))))
    if not pairs:
        return None
    body = '<div class="tile-head"><span class="tile-title">环境与状态</span></div>' + _kv_html(pairs)
    return body, False


def _build_whatpulse_tile(device: dict[str, Any]) -> tuple[str, bool] | None:
    wp = device.get('usage_summary')
    if not isinstance(wp, dict) or not wp:
        return None
    local_pairs: list[tuple[str, str]] = []
    if wp.get('keys_per_second') is not None:
        local_pairs.append(('按键/s', f"{wp['keys_per_second']:.2f}"))
    if wp.get('clicks_per_second') is not None:
        local_pairs.append(('点击/s', f"{wp['clicks_per_second']:.2f}"))
    if wp.get('download_bytes_per_second') is not None:
        local_pairs.append(('下载速率', _fmt_rate(wp['download_bytes_per_second'])))
    if wp.get('upload_bytes_per_second') is not None:
        local_pairs.append(('上传速率', _fmt_rate(wp['upload_bytes_per_second'])))
    if wp.get('realtime_keys') is not None:
        local_pairs.append(('实时按键', str(wp['realtime_keys'])))
    if wp.get('realtime_clicks') is not None:
        local_pairs.append(('实时点击', str(wp['realtime_clicks'])))
    if wp.get('realtime_download') is not None:
        local_pairs.append(('实时下载', str(wp['realtime_download'])))
    if wp.get('realtime_upload') is not None:
        local_pairs.append(('实时上传', str(wp['realtime_upload'])))

    for k, label in (
        ('keys_formatted', '未Pulse按键'),
        ('keys', '未Pulse按键'),
        ('clicks_formatted', '未Pulse点击'),
        ('clicks', '未Pulse点击'),
        ('scrolls_formatted', '未Pulse滚动'),
        ('scrolls', '未Pulse滚动'),
        ('download_formatted', '未Pulse下载'),
        ('upload_formatted', '未Pulse上传'),
    ):
        if k in wp and wp[k] is not None:
            if k.endswith('_formatted') or (f'{k}_formatted' not in wp):
                local_pairs.append((label, str(wp[k])))

    if 'download' in wp and wp['download'] is not None and 'download_formatted' not in wp:
        local_pairs.append(('未Pulse下载', _fmt_bytes(wp['download'])))
    if 'upload' in wp and wp['upload'] is not None and 'upload_formatted' not in wp:
        local_pairs.append(('未Pulse上传', _fmt_bytes(wp['upload'])))

    account_pairs: list[tuple[str, str]] = []
    for k, label in (
        ('account_keys_formatted', '账号按键'),
        ('account_keys', '账号按键'),
        ('account_clicks_formatted', '账号点击'),
        ('account_clicks', '账号点击'),
        ('account_download_formatted', '账号下载'),
        ('account_upload_formatted', '账号上传'),
        ('account_uptime_formatted', '账号运行'),
        ('account_rank_keys_formatted', '按键排名'),
        ('account_rank_keys', '按键排名'),
    ):
        if k in wp and wp[k] is not None:
            if k.endswith('_formatted') or (f'{k}_formatted' not in wp):
                account_pairs.append((label, str(wp[k])))

    if wp.get('whatpulse_idle_seconds') is not None:
        local_pairs.append(('WP缺输入', f"{wp['whatpulse_idle_seconds']}s"))

    if not local_pairs and not account_pairs:
        return None
    parts = [
        '<div class="tile-head"><span class="tile-title">WhatPulse 统计</span>'
        '<span class="tile-badge">本机自上次 Pulse</span></div>'
    ]
    if local_pairs:
        parts.append(_kv_html(local_pairs[:8]))
    if account_pairs:
        parts.append('<div class="sub-divider"><div class="tile-title" style="margin-bottom:6px">账号累计与排名</div>' + _kv_html(account_pairs[:6]) + '</div>')
    return ''.join(parts), len(local_pairs) + len(account_pairs) > 4


def render_live_status_html(
    payload: dict[str, Any],
    *,
    theme: str | None = None,
    seed: str | None = None,
) -> str:
    """Render self-contained FlClash Bento HTML for an already server-projected live snapshot."""
    pal = _palette(theme, seed)
    devices = [d for d in payload.get('devices', []) if isinstance(d, dict)]
    ages = [d['age_seconds'] for d in devices if isinstance(d.get('age_seconds'), (int, float))]
    min_age = min(ages) if ages else None

    capsule_chips = [f'<span class="chip chip-primary">{len(devices)} 台已授权设备</span>']
    if min_age is not None:
        capsule_chips.append(f'<span class="chip mono">{int(min_age)}s 前更新</span>')

    device_blocks: list[str] = []
    for idx, device in enumerate(devices, start=1):
        title = _device_title(device, idx)
        age = device.get('age_seconds')
        exp = device.get('expires_in')
        dev_chips: list[str] = []
        if isinstance(age, (int, float)):
            dev_chips.append(f'<span class="chip mono">{int(age)}s 前</span>')
        if isinstance(exp, (int, float)):
            dev_chips.append(f'<span class="chip mono">剩余 {int(exp)}s</span>')

        tiles: list[tuple[str, bool]] = []
        manual = device.get('manual_status')
        if isinstance(manual, dict) and isinstance(manual.get('text'), str) and manual['text'].strip():
            tiles.append((
                '<div class="tile-head"><span class="tile-title">手动状态</span>'
                '<span class="tile-badge">用户自述</span></div>'
                f'<div class="primary-value">{_esc(manual["text"])}</div>',
                True,
            ))

        for builder in (
            _build_music_tile,
            _build_app_tile,
            _build_device_power_tile,
            _build_network_audio_tile,
            _build_resources_tile,
            _build_presence_display_tile,
            _build_whatpulse_tile,
        ):
            tile = builder(device)
            if tile is not None:
                tiles.append(tile)

        if not tiles:
            continue

        # Ensure zero blank grid holes: if narrow (1-col) tiles count is odd, expand the last narrow tile.
        narrow_indices = [i for i, (_, wide) in enumerate(tiles) if not wide]
        if len(narrow_indices) % 2 == 1:
            last_narrow = narrow_indices[-1]
            html_content, _ = tiles[last_narrow]
            tiles[last_narrow] = (html_content, True)

        tile_html = ''.join(
            f'<div class="bento-card{" span-2" if wide else ""}">{content}</div>'
            for content, wide in tiles
        )
        device_blocks.append(
            '<section class="device-section">'
            '<div class="device-header">'
            f'<span class="device-name">{_esc(title)}</span>'
            f'<div class="chip-row">{"".join(dev_chips)}</div>'
            '</div>'
            f'<div class="bento-grid">{tile_html}</div>'
            '</section>'
        )

    return (
        '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">'
        f'<style>{_base_css(pal)}</style></head><body>'
        '<main id="som-card-root" class="card-root">'
        '<header class="hero-capsule">'
        '<div class="hero-left">'
        '<span class="status-dot"></span>'
        '<div><div class="hero-title">实时状态总览</div>'
        '<div class="hero-sub">FlClash Bento · 仅展示当前群已授权字段</div></div>'
        '</div>'
        f'<div class="chip-row">{"".join(capsule_chips)}</div>'
        '</header>'
        f'{"".join(device_blocks)}'
        '</main></body></html>'
    )


def _svg_bar_chart(
    values: list[int | float],
    labels: list[str],
    *,
    primary_color: str,
    muted_color: str,
    border_color: str,
    mono_font: str,
    height: int = 128,
) -> str:
    width = 668
    pad_l, pad_r, pad_t, pad_b = 8, 8, 12, 22
    plot_w = width - pad_l - pad_r
    plot_h = height - pad_t - pad_b
    count = max(1, len(values))
    max_val = max((float(v) for v in values), default=0.0)
    if max_val <= 0:
        max_val = 1.0
    step = plot_w / count
    bar_w = max(4.0, min(26.0, step * 0.66))

    rects: list[str] = []
    texts: list[str] = []
    for idx, val in enumerate(values):
        ratio = max(0.0, float(val)) / max_val
        bar_h = max(2.0 if val > 0 else 0.0, ratio * plot_h)
        x = pad_l + idx * step + (step - bar_w) / 2.0
        y = pad_t + plot_h - bar_h
        if bar_h > 0:
            rects.append(
                f'<rect x="{x:.1f}" y="{y:.1f}" width="{bar_w:.1f}" height="{bar_h:.1f}" '
                f'rx="4" fill="{primary_color}" />'
            )
        lbl = labels[idx] if idx < len(labels) else ''
        if lbl:
            tx = pad_l + idx * step + step / 2.0
            texts.append(
                f'<text x="{tx:.1f}" y="{height - 5}" text-anchor="middle" '
                f'font-size="10" font-family="{_esc(mono_font)}" fill="{muted_color}">{_esc(lbl)}</text>'
            )

    baseline_y = pad_t + plot_h
    return (
        f'<svg viewBox="0 0 {width} {height}" width="100%" height="{height}" xmlns="http://www.w3.org/2000/svg">'
        f'<line x1="{pad_l}" y1="{baseline_y}" x2="{width - pad_r}" y2="{baseline_y}" stroke="{border_color}" stroke-width="1" />'
        f'{"".join(rects)}{"".join(texts)}</svg>'
    )


def render_usage_history_html(
    payload: dict[str, Any],
    *,
    days: int = 1,
    theme: str | None = None,
    seed: str | None = None,
) -> str:
    """Render self-contained FlClash usage-history HTML strictly obeying authorized sub-scopes."""
    pal = _palette(theme, seed)
    c = pal['colors']
    mono_font = pal['typography']['mono']
    devices = [d for d in payload.get('devices', []) if isinstance(d, dict)]
    window_label = '今天' if days == 1 else f'近 {days} 天'

    device_blocks: list[str] = []
    for idx, device in enumerate(devices, start=1):
        title = _device_title(device, idx)
        day_rows = [r for r in device.get('days', []) if isinstance(r, dict)]
        tz_name = device.get('timezone')
        sampled_at = device.get('sampled_at')

        sections: list[str] = []

        # 1. KPI Trio: emit ONLY if usage_history.summary fields exist on at least one day.
        has_screen = any('screen_ms' in r and r['screen_ms'] is not None for r in day_rows)
        has_unlocked = any('unlocked_ms' in r and r['unlocked_ms'] is not None for r in day_rows)
        has_unlocks = any('unlocks' in r and r['unlocks'] is not None for r in day_rows)
        if has_screen or has_unlocked or has_unlocks:
            kpis: list[str] = []
            if has_screen:
                total_screen = sum(int(r['screen_ms']) for r in day_rows if r.get('screen_ms') is not None)
                kpis.append(f'<div class="kpi-box"><span class="kpi-label">屏幕使用时长</span><span class="kpi-val">{_fmt_duration_ms(total_screen)}</span></div>')
            if has_unlocked:
                total_unlocked = sum(int(r['unlocked_ms']) for r in day_rows if r.get('unlocked_ms') is not None)
                kpis.append(f'<div class="kpi-box"><span class="kpi-label">解锁亮屏时长</span><span class="kpi-val">{_fmt_duration_ms(total_unlocked)}</span></div>')
            if has_unlocks:
                total_unlocks = sum(int(r['unlocks']) for r in day_rows if r.get('unlocks') is not None)
                kpis.append(f'<div class="kpi-box"><span class="kpi-label">解锁次数</span><span class="kpi-val">{total_unlocks}</span></div>')
            cols = max(1, len(kpis))
            sections.append(f'<div class="kpi-trio" style="grid-template-columns: repeat({cols}, minmax(0, 1fr));">{"".join(kpis)}</div>')

        # 2. SVG Bar Chart(s): daily (if multi-day & summary) and/or 24h hourly (if usage_history.hourly)
        hourly_rows = [
            r['hourly_screen_ms']
            for r in day_rows
            if isinstance(r.get('hourly_screen_ms'), list) and len(r['hourly_screen_ms']) == 24
        ]
        if len(day_rows) > 1 and has_screen:
            ordered_days = sorted(day_rows, key=lambda r: str(r.get('date', '')))
            daily_vals = [int(r.get('screen_ms') or 0) for r in ordered_days]
            step = max(1, len(ordered_days) // 7)
            daily_labels = [
                str(r.get('date', ''))[-5:] if (i % step == 0 or i == len(ordered_days) - 1) else ''
                for i, r in enumerate(ordered_days)
            ]
            svg = _svg_bar_chart(
                daily_vals,
                daily_labels,
                primary_color=c['primary'],
                muted_color=c['fg_muted'],
                border_color=c['border'],
                mono_font=mono_font,
            )
            sections.append(
                '<div class="bento-card">'
                '<div class="tile-head"><span class="tile-title">每日屏幕时长分布</span>'
                f'<span class="tile-badge">{len(ordered_days)} 天记录</span></div>'
                f'{svg}</div>'
            )

        if hourly_rows:
            hourly_totals = [sum(int(row[h]) for row in hourly_rows) for h in range(24)]
            hourly_labels = [f'{h:02d}' if h % 3 == 0 else '' for h in range(24)]
            peak_h = max(range(24), key=lambda h: hourly_totals[h])
            svg = _svg_bar_chart(
                hourly_totals,
                hourly_labels,
                primary_color=c['primary'],
                muted_color=c['fg_muted'],
                border_color=c['border'],
                mono_font=mono_font,
            )
            badge = f'峰值 {peak_h:02d}:00' if hourly_totals[peak_h] > 0 else '无活跃峰值'
            sections.append(
                '<div class="bento-card">'
                '<div class="tile-head"><span class="tile-title">24 小时屏幕分布</span>'
                f'<span class="tile-badge">{badge}</span></div>'
                f'{svg}</div>'
            )

        # 3. Top Apps Progress Bars: emit ONLY if usage_history.apps authorized
        ranking = device.get('app_ranking') if isinstance(device.get('app_ranking'), list) else None
        if ranking is None:
            merged: dict[str, dict[str, Any]] = {}
            for r in day_rows:
                for item in r.get('apps', []) or ():
                    if not isinstance(item, dict):
                        continue
                    pkg = str(item.get('package') or item.get('label') or '')
                    if not pkg:
                        continue
                    entry = merged.setdefault(pkg, {
                        'package': pkg,
                        'label': item.get('label') or pkg,
                        'foreground_ms': 0,
                        'sessions': 0,
                    })
                    entry['foreground_ms'] += int(item.get('foreground_ms') or 0)
                    entry['sessions'] += int(item.get('sessions') or 0)
            if merged:
                ranking = sorted(merged.values(), key=lambda x: x['foreground_ms'], reverse=True)

        if ranking:
            top_apps = [a for a in ranking if isinstance(a, dict)][:8]
            max_fg = max((int(a.get('foreground_ms') or 0) for a in top_apps), default=0) or 1
            rows_html: list[str] = []
            for app_item in top_apps:
                app_name = app_item.get('label') or app_item.get('package') or '未知应用'
                fg_ms = int(app_item.get('foreground_ms') or 0)
                pct = max(2.0, min(100.0, (fg_ms / max_fg) * 100.0)) if fg_ms > 0 else 0.0
                sess = app_item.get('sessions')
                dur_text = _fmt_duration_ms(fg_ms) + (f' · {sess}次' if isinstance(sess, int) and sess > 0 else '')
                rows_html.append(
                    '<div class="app-row">'
                    f'<div class="app-meta"><span class="app-name">{_esc(app_name)}</span>'
                    f'<span class="app-dur">{_esc(dur_text)}</span></div>'
                    f'<div class="bar-track"><div class="bar-fill" style="width:{pct:.1f}%"></div></div>'
                    '</div>'
                )
            sections.append(
                '<div class="bento-card">'
                '<div class="tile-head"><span class="tile-title">应用使用排行</span>'
                f'<span class="tile-badge">Top {len(top_apps)}</span></div>'
                f'{"".join(rows_html)}</div>'
            )

        # 4. Timezone / coverage footnote
        note_parts: list[str] = []
        if tz_name:
            note_parts.append(f'时区: {tz_name}')
        ts_str = _fmt_timestamp(sampled_at, tz_name)
        if ts_str:
            note_parts.append(f'采样截止: {ts_str}')
        known_total = sum(int(r['known_ms']) for r in day_rows if isinstance(r.get('known_ms'), (int, float)))
        if known_total > 0:
            note_parts.append(f'已观测覆盖: {_fmt_duration_ms(known_total)} ({len(day_rows)} 天)')
        if device.get('ranking_limit'):
            note_parts.append(f"排行上限 {device['ranking_limit']} 项")
        footnote_html = f'<div class="footnote">{_esc(" · ".join(note_parts))}</div>' if note_parts else ''

        device_blocks.append(
            '<section class="device-section">'
            '<div class="device-header">'
            f'<span class="device-name">{_esc(title)}</span>'
            f'<div class="chip-row"><span class="chip mono">{len(day_rows)} 天记录</span></div>'
            '</div>'
            f'{"".join(sections)}{footnote_html}'
            '</section>'
        )

    return (
        '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">'
        f'<style>{_base_css(pal)}</style></head><body>'
        '<main id="som-card-root" class="card-root">'
        '<header class="hero-capsule">'
        '<div class="hero-left">'
        '<span class="status-dot"></span>'
        '<div><div class="hero-title">手机历史使用统计</div>'
        '<div class="hero-sub">FlClash Bento · 仅展示当前群已授权统计项</div></div>'
        '</div>'
        f'<div class="chip-row"><span class="chip chip-primary">{_esc(window_label)}</span></div>'
        '</header>'
        f'{"".join(device_blocks)}'
        '</main></body></html>'
    )


class CardRenderer:
    """Async HTML -> PNG renderer using AstrBot html_render or Playwright Chromium with safe fallback."""

    def __init__(self) -> None:
        self._pw = None
        self._browser = None
        self._lock: asyncio.Lock | None = None

    def _get_lock(self) -> asyncio.Lock:
        if self._lock is None:
            self._lock = asyncio.Lock()
        return self._lock

    async def render_png(
        self,
        html_doc: str,
        *,
        star: Any = None,
        timeout: float = 5.0,
    ) -> bytes | None:
        try:
            return await asyncio.wait_for(self._render_inner(html_doc, star=star), timeout=timeout)
        except Exception as exc:
            logger.warning('FlClash card rendering unavailable, falling back to plain text: %s', exc)
            return None

    async def _render_inner(self, html_doc: str, *, star: Any = None) -> bytes | None:
        html_render = getattr(star, 'html_render', None) if star is not None else None
        if callable(html_render):
            try:
                rendered = await html_render(html_doc, {}, return_url=False)
                if isinstance(rendered, bytes) and rendered:
                    return rendered
                if isinstance(rendered, str) and os.path.isfile(rendered):
                    with open(rendered, 'rb') as f:
                        data = f.read()
                    try:
                        os.unlink(rendered)
                    except OSError:
                        pass
                    if data:
                        return data
            except Exception as exc:
                logger.warning('AstrBot html_render failed, trying Playwright fallback: %s', exc)

        return await self._render_with_playwright(html_doc)

    async def _render_with_playwright(self, html_doc: str) -> bytes | None:
        from playwright.async_api import async_playwright

        async with self._get_lock():
            if self._browser is None or not self._browser.is_connected():
                if self._pw is None:
                    self._pw = await async_playwright().start()
                self._browser = await self._pw.chromium.launch(headless=True)
            context = await self._browser.new_context(
                viewport={'width': 780, 'height': 600},
                device_scale_factor=2,
            )
            try:
                page = await context.new_page()
                await page.set_content(html_doc, wait_until='domcontentloaded')
                locator = page.locator('#som-card-root')
                if await locator.count() > 0:
                    return await locator.screenshot(type='png')
                return await page.screenshot(type='png', full_page=True)
            finally:
                await context.close()

    async def aclose(self) -> None:
        if self._browser is not None:
            try:
                await self._browser.close()
            except Exception:
                pass
            self._browser = None
        if self._pw is not None:
            try:
                await self._pw.stop()
            except Exception:
                pass
            self._pw = None
