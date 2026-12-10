using System.Text.Json.Nodes;

namespace StateOfMe;

public static class ClientPresentation
{
    public static string CollectionSummary(Settings settings)
    {
        var parts = new List<string>();
        if (settings.AppMode == "blacklist") parts.Add("前台应用（排除 " + settings.Apps.Count + " 项）");
        else if (settings.AppMode == "whitelist" && settings.Apps.Count > 0) parts.Add("前台应用（仅 " + settings.Apps.Count + " 项）");
        if (settings.Music && settings.Players.Count > 0) parts.Add("音乐与歌词");
        if (settings.Presence) parts.Add("活跃状态");
        if (settings.Device) parts.Add("电量与电源");
        if (settings.Network) parts.Add("网络");
        if (settings.Audio) parts.Add("音量");
        if (settings.Resources) parts.Add("系统资源");
        if (settings.Display) parts.Add("显示环境");
        if (settings.WhatPulse) parts.Add("WhatPulse");
        return parts.Count == 0 ? "尚未选择要采集的信息。请前往采集页选择并保存，也可以只设置临时状态。" : "已保存的采集范围：" + string.Join("、", parts) + "。";
    }

    public static string Statistics(Settings settings, JsonNode? stats)
    {
        if (!settings.WhatPulse) return "未启用 WhatPulse 统计。需要时可在采集页开启。";
        if (!settings.Enabled) return "同步已暂停；恢复同步后更新 WhatPulse 统计。";
        if (stats == null) return "正在等待 WhatPulse 数据。若持续没有结果，请查看采集页的 WhatPulse 连接状态。";
        var scope = stats["scope"]?.ToString() == "since_pulse" ? "自上次 Pulse 以来" : "当前统计周期";
        return "WhatPulse：按键 " + (stats["keys"]?.ToString() ?? "未提供") + " 次，点击 " + (stats["clicks"]?.ToString() ?? "未提供") + " 次。" + scope + "的累计量，并非今日用量。";
    }

    public static string FieldLabel(string key) =>
        GeneratedCatalog.FieldLabels.TryGetValue(key, out var label)
            ? label
            : GeneratedCatalog.LeafLabels.GetValueOrDefault(key, key);

    public static string WhatPulseDetails(JsonNode? stats, int? sectionIndex = null)
    {
        if (stats is not JsonObject data) return "尚无数据。请查看采集页的 WhatPulse 连接状态。";
        var sections = new (string Title, Func<string, bool> Includes)[]
        {
            ("本机未 Pulse 累计", k => !k.StartsWith("account_") && !k.StartsWith("realtime_") && !k.StartsWith("whatpulse_") && !k.StartsWith("profiles") && !k.EndsWith("per_second") && k != "sample_seconds"),
            ("WhatPulse 账号累计与排名（随 Pulse 更新，可能包含其他电脑）", k => k.StartsWith("account_")),
            ("实时速率（WhatPulse 原始格式）", k => k.StartsWith("realtime_")),
            ("本次采样的平均速率", k => k.EndsWith("per_second") || k == "sample_seconds"),
            ("空闲与 Profile", k => k.StartsWith("whatpulse_") || k.StartsWith("profiles"))
        };
        var lines = new List<string>();
        foreach (var section in sectionIndex.HasValue ? sections.Skip(sectionIndex.Value).Take(1) : sections)
        {
            var entries = data.Where(p => p.Value != null && section.Includes(p.Key)).ToList();
            if (entries.Count == 0) continue;
            lines.Add(section.Title);
            foreach (var pair in entries)
            {
                if (pair.Key == "profiles" && pair.Value is JsonArray profiles)
                {
                    lines.Add(profiles.Count == 0 ? "暂无 Profile" : string.Join("\n", profiles.Select(p =>
                        (p?["name"]?.ToString() ?? "未命名") + " · ID " + p?["id"] + (p?["active"]?.GetValue<bool>() == true ? " · 当前启用" : " · 未启用") + "\n  创建：" + p?["created_at"] + "；更新：" + p?["updated_at"])));
                }
                else
                {
                    var label = GeneratedCatalog.FieldLabels.TryGetValue("usage_summary." + pair.Key, out var catalogLabel)
                        ? catalogLabel
                        : GeneratedCatalog.LeafLabels.GetValueOrDefault(pair.Key, pair.Key);
                    lines.Add(label + "：" + (pair.Key == "scope" ? "自上次 Pulse 以来" : pair.Value!.ToString()));
                }
            }
            lines.Add("");
        }
        return string.Join("\n", lines);
    }
}
