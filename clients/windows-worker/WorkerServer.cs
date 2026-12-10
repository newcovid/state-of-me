using System.Net.Http;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Win32;

namespace StateOfMe.Worker;

public sealed class RpcException : Exception
{
    public int Code { get; }
    public string? ErrorType { get; }

    public RpcException(int code, string message, string? errorType = null) : base(message)
    {
        Code = code;
        ErrorType = errorType;
    }
}

public sealed class WorkerServer : IDisposable
{
    static readonly JsonSerializerOptions JsonOptions = new()
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        PropertyNameCaseInsensitive = true
    };

    readonly Settings settings;
    readonly SyncEngine engine;
    readonly AccountApi api;
    readonly Action<string>? notifySender;
    readonly object stateLock = new();
    Timer? pauseResumeTimer;
    long pausedUntil;
    string? statusOverride;
    bool initialized;
    bool disposed;

    public bool ShutdownRequested { get; private set; }

    public WorkerServer(
        Settings? initialSettings = null,
        Func<HttpMessageHandler>? accountHandlerFactory = null,
        Action<string>? notifySender = null)
    {
        settings = initialSettings ?? Settings.Load();
        api = new AccountApi(settings, accountHandlerFactory);
        this.notifySender = notifySender;
        engine = new SyncEngine(settings);
        engine.Updated += OnEngineUpdated;
    }

    void OnEngineUpdated()
    {
        if (disposed) return;
        EmitStateChanged();
    }

    void EmitStateChanged()
    {
        if (notifySender == null || disposed) return;
        try
        {
            var notification = new JsonObject
            {
                ["jsonrpc"] = "2.0",
                ["method"] = "event.state_changed",
                ["params"] = BuildStatePayload()
            };
            notifySender(notification.ToJsonString(JsonOptions));
        }
        catch { }
    }

    public async Task<string> HandleLineAsync(string line)
    {
        line = line.TrimStart('\uFEFF');
        JsonNode? root;
        try
        {
            root = JsonNode.Parse(line);
        }
        catch (JsonException ex)
        {
            return FormatError(null, -32700, "Invalid JSON: " + ex.Message, "parse_error");
        }

        if (root is not JsonObject req)
            return FormatError(null, -32600, "Invalid Request: expected JSON object.", "invalid_request");

        JsonNode? idNode = req.TryGetPropertyValue("id", out var idVal) ? idVal?.DeepClone() : null;
        var method = req["method"]?.GetValue<string>();
        if (string.IsNullOrWhiteSpace(method))
            return FormatError(idNode, -32600, "Invalid Request: missing method.", "invalid_request");

        JsonObject parameters;
        if (!req.TryGetPropertyValue("params", out var paramsNode) || paramsNode == null)
        {
            parameters = new JsonObject();
        }
        else if (paramsNode is JsonObject obj)
        {
            parameters = obj;
        }
        else
        {
            return FormatError(idNode, -32602, "Invalid params: expected JSON object.", "invalid_params");
        }

        try
        {
            var result = await DispatchAsync(method, parameters);
            var response = new JsonObject
            {
                ["jsonrpc"] = "2.0",
                ["id"] = idNode,
                ["result"] = result
            };
            return response.ToJsonString(JsonOptions);
        }
        catch (RpcException ex)
        {
            return FormatError(idNode, ex.Code, ex.Message, ex.ErrorType);
        }
        catch (AccountApiException ex)
        {
            return FormatError(idNode, -32000, ex.Message, "http_error", ex.StatusCode);
        }
        catch (InvalidOperationException ex)
        {
            return FormatError(idNode, -32000, ex.Message, "operation_error");
        }
        catch (HttpRequestException ex)
        {
            return FormatError(idNode, -32000, ex.Message, ex.StatusCode.HasValue ? "http_error" : "network_error", ex.StatusCode is { } sc ? (int)sc : null);
        }
        catch (TaskCanceledException)
        {
            return FormatError(idNode, -32000, "请求超时，请检查网络连接。", "timeout");
        }
        catch (Exception ex)
        {
            return FormatError(idNode, -32603, ex.Message, "internal_error");
        }
    }

    static string FormatError(JsonNode? idNode, int code, string message, string? errorType, int? status = null)
    {
        var err = new JsonObject
        {
            ["code"] = code,
            ["message"] = message
        };
        if (!string.IsNullOrEmpty(errorType) || status.HasValue)
        {
            var data = new JsonObject();
            if (!string.IsNullOrEmpty(errorType))
                data["type"] = errorType;
            if (status.HasValue)
                data["status"] = status.Value;
            err["data"] = data;
        }
        var obj = new JsonObject
        {
            ["jsonrpc"] = "2.0",
            ["id"] = idNode,
            ["error"] = err
        };
        return obj.ToJsonString(JsonOptions);
    }

    public async Task<JsonNode?> DispatchAsync(string method, JsonObject p)
    {
        switch (method)
        {
            case "engine.init":
                if (!initialized)
                {
                    await engine.Initialize();
                    initialized = true;
                }
                if (GetBool(p, "start_sync") == true && IsDeviceConnected())
                    await StartSyncInternal();
                return BuildStatePayload();

            case "engine.shutdown":
                CancelPauseTimer();
                if (GetBool(p, "pause") == true && settings.Enabled)
                {
                    try { await engine.Pause().WaitAsync(TimeSpan.FromSeconds(2)); }
                    catch { }
                }
                ShutdownRequested = true;
                return new JsonObject { ["ok"] = true };

            case "engine.get_state":
                return BuildStatePayload();

            case "engine.set_collection":
                return await SetCollectionAsync(p);

            case "engine.start_sync":
                await StartSyncInternal();
                return BuildStatePayload();

            case "engine.pause_sync":
                CancelPauseTimer();
                statusOverride = null;
                await engine.Pause(awaitUpload: false);
                EmitStateChanged();
                return BuildStatePayload();

            case "engine.pause_temporarily":
                return await PauseTemporarilyAsync(p);

            case "engine.set_manual_status":
                return SetManualStatus(p);

            case "engine.refresh_apps":
                return RefreshApps();

            case "engine.refresh_players":
                return RefreshPlayers();

            case "engine.refresh_lyrics":
                await engine.RefreshLyrics();
                EmitStateChanged();
                return BuildStatePayload();

            case "account.login":
                return await AccountAuthAsync(p, register: false);

            case "account.register":
                return await AccountAuthAsync(p, register: true);

            case "account.recover":
                return await AccountRecoverAsync(p);

            case "account.logout":
                return await AccountLogoutAsync();

            case "account.me":
                return await AccountMeAsync(p);

            case "account.enroll":
                return await AccountEnrollAsync(p);

            case "account.disconnect":
                return await AccountDisconnectAsync(p);

            case "account.request":
                return await AccountRequestAsync(p);

            case "settings.get":
                return BuildSanitizedSettings();

            case "settings.save":
                return SaveSettings(p);

            case "updates.auth":
                return BuildUpdateAuthPayload();

            default:
                throw new RpcException(-32601, $"Method not found: {method}", "method_not_found");
        }
    }

    bool IsDeviceConnected() =>
        settings.Token.Length >= 24 && !string.IsNullOrWhiteSpace(settings.Account) && !settings.ConnectionInvalid;

    async Task StartSyncInternal()
    {
        if (settings.Token.Length < 24 || string.IsNullOrWhiteSpace(settings.Account) || settings.ConnectionInvalid)
            throw new RpcException(-32000, "请先在设置页登录并连接本机。", "not_connected");
        CancelPauseTimer();
        statusOverride = null;
        await engine.Start();
        EmitStateChanged();
    }

    async Task<JsonObject> SetCollectionAsync(JsonObject p)
    {
        var appMode = GetString(p, "app_mode", "appMode", "AppMode");
        if (string.IsNullOrWhiteSpace(appMode))
            appMode = settings.AppMode;
        if (appMode is not ("off" or "whitelist" or "blacklist"))
            throw new RpcException(-32602, "app_mode must be off, whitelist, or blacklist.", "invalid_params");

        var options = new CollectionOptions
        {
            AppMode = appMode,
            Apps = GetStringList(p, "apps", "Apps") ?? new List<string>(settings.Apps),
            AppAliases = GetStringDict(p, "app_aliases", "appAliases", "AppAliases") ?? new Dictionary<string, string>(settings.AppAliases, StringComparer.OrdinalIgnoreCase),
            Players = GetStringList(p, "players", "Players") ?? new List<string>(settings.Players),
            PreferredPlayer = GetString(p, "preferred_player", "preferredPlayer", "PreferredPlayer") ?? settings.PreferredPlayer,
            Presence = GetBool(p, "presence", "Presence") ?? settings.Presence,
            Device = GetBool(p, "device", "Device") ?? settings.Device,
            Network = GetBool(p, "network", "Network") ?? settings.Network,
            Audio = GetBool(p, "audio", "Audio") ?? settings.Audio,
            Resources = GetBool(p, "resources", "Resources") ?? settings.Resources,
            Display = GetBool(p, "display", "Display") ?? settings.Display,
            WhatPulse = GetBool(p, "whatpulse", "whatPulse", "WhatPulse") ?? settings.WhatPulse,
            Music = GetBool(p, "music", "Music") ?? settings.Music,
            MusicDirectory = GetString(p, "music_directory", "musicDirectory", "MusicDirectory") ?? settings.MusicDirectory,
            IdleMinutes = Math.Clamp(GetInt(p, "idle_minutes", "idleMinutes", "IdleMinutes") ?? settings.IdleMinutes, 1, 1440),
            WhatPulsePort = Math.Clamp(GetInt(p, "whatpulse_port", "whatPulsePort", "WhatPulsePort") ?? settings.WhatPulsePort, 1, 65535),
        };

        options.ApplyTo(settings);
        settings.Save();
        if (initialized)
            await engine.Configure(settings, awaitTick: false);
        EmitStateChanged();
        return BuildStatePayload();
    }

    async Task<JsonObject> PauseTemporarilyAsync(JsonObject p)
    {
        int minutes = Math.Clamp(GetInt(p, "minutes") ?? 15, 1, 1440);
        CancelPauseTimer();
        await engine.Pause(awaitUpload: false);
        lock (stateLock)
        {
            pausedUntil = DateTimeOffset.UtcNow.AddMinutes(minutes).ToUnixTimeSeconds();
            statusOverride = $"已暂停同步，将在 {minutes} 分钟后恢复";
            pauseResumeTimer = new Timer(_ => _ = ResumeFromPauseAsync(), null, TimeSpan.FromMinutes(minutes), Timeout.InfiniteTimeSpan);
        }
        EmitStateChanged();
        return BuildStatePayload();
    }

    async Task ResumeFromPauseAsync()
    {
        if (disposed) return;
        try
        {
            if (IsDeviceConnected())
                await StartSyncInternal();
        }
        catch { }
    }

    void CancelPauseTimer()
    {
        lock (stateLock)
        {
            pausedUntil = 0;
            pauseResumeTimer?.Dispose();
            pauseResumeTimer = null;
        }
    }

    JsonObject SetManualStatus(JsonObject p)
    {
        var text = (GetString(p, "text") ?? "").Trim();
        int minutes = Math.Clamp(GetInt(p, "duration_minutes", "durationMinutes") ?? 60, 1, 1440);
        settings.ManualText = text;
        settings.ManualUntil = text.Length > 0 ? DateTimeOffset.UtcNow.AddMinutes(minutes).ToUnixTimeSeconds() : 0;
        settings.Save();
        if (settings.Enabled)
            engine.Request();
        EmitStateChanged();
        return BuildStatePayload();
    }

    JsonObject RefreshApps()
    {
        var list = DesktopSources.Applications();
        var byId = list.ToDictionary(x => x.Id, x => x.Label, StringComparer.OrdinalIgnoreCase);
        var selectedSet = settings.Apps.ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var saved in settings.Apps)
        {
            if (!byId.ContainsKey(saved))
                byId[saved] = saved;
        }

        var items = new JsonArray();
        foreach (var kv in byId.OrderByDescending(x => selectedSet.Contains(x.Key)).ThenBy(x => x.Value, StringComparer.OrdinalIgnoreCase))
        {
            items.Add(new JsonObject
            {
                ["id"] = kv.Key,
                ["label"] = kv.Value,
                ["selected"] = selectedSet.Contains(kv.Key),
                ["alias"] = settings.AppAliases.GetValueOrDefault(kv.Key, "")
            });
        }
        return new JsonObject { ["apps"] = items };
    }

    JsonObject RefreshPlayers()
    {
        var activeIds = engine.Sources.Players();
        var merged = activeIds.Concat(settings.Players).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        var selectedSet = settings.Players.ToHashSet(StringComparer.OrdinalIgnoreCase);
        var items = new JsonArray();
        foreach (var id in merged)
        {
            items.Add(new JsonObject
            {
                ["id"] = id,
                ["label"] = DesktopSources.PlayerLabel(id),
                ["selected"] = selectedSet.Contains(id)
            });
        }
        return new JsonObject
        {
            ["players"] = items,
            ["preferred_player"] = settings.PreferredPlayer
        };
    }

    async Task<JsonObject> AccountAuthAsync(JsonObject p, bool register)
    {
        var rawEndpoint = GetString(p, "endpoint") ?? settings.Endpoint;
        var target = AccountApi.NormalizeEndpoint(rawEndpoint);
        var name = (GetString(p, "name", "username") ?? "").Trim().ToLowerInvariant();
        var secret = GetString(p, "password") ?? "";
        if (settings.Token.Length >= 24 && (!string.Equals(settings.Account, name, StringComparison.OrdinalIgnoreCase) || AccountApi.NormalizeEndpoint(settings.Endpoint) != target))
            throw new RpcException(-32000, "本机仍连接到 " + settings.Account + "。如需换账号，请先在设置页断开此设备。", "device_locked");
        if (name.Length == 0 || secret.Length == 0)
            throw new RpcException(-32602, "请填写账号与密码。", "invalid_params");

        var info = await api.Request(target, "/v1/accounts/info", authenticated: false);
        if (register && (!info.TryGetProperty("registration", out var allowed) || !allowed.GetBoolean()))
            throw new RpcException(-32000, "此服务未开放注册，请联系维护者。", "registration_disabled");

        var result = await api.Request(target, "/v1/accounts/" + (register ? "register" : "login"), new { name, password = secret, client = "native" }, false);
        var token = JsonString(result, "access_token");
        var account = JsonString(result, "name");
        if (token.Length < 24 || account.Length == 0)
            throw new RpcException(-32000, "服务尚不支持原生账号登录，请升级后端到 0.15 或更新版本。", "unsupported_server");

        settings.Endpoint = target;
        settings.NativeEndpoint = target;
        settings.NativeAccount = account;
        settings.AccountSessionExpiresAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds() + result.GetProperty("expires_in").GetInt64();
        settings.AccountSession = token;
        settings.Save();

        var recovery = JsonString(result, "recovery");
        if (!register)
        {
            try { await EnrollCoreAsync(target, GetString(p, "label")); }
            catch { }
        }
        var me = await api.Request(target, "/v1/accounts/me");
        EmitStateChanged();
        return new JsonObject
        {
            ["recovery"] = recovery,
            ["info"] = JsonNode.Parse(info.GetRawText()),
            ["me"] = JsonNode.Parse(me.GetRawText()),
            ["state"] = BuildStatePayload()
        };
    }

    async Task<JsonObject> AccountRecoverAsync(JsonObject p)
    {
        var rawEndpoint = GetString(p, "endpoint") ?? settings.Endpoint;
        var target = AccountApi.NormalizeEndpoint(rawEndpoint);
        var name = (GetString(p, "name", "username") ?? "").Trim().ToLowerInvariant();
        var replacementPassword = GetString(p, "password") ?? "";
        var recovery = GetString(p, "recovery") ?? "";
        if (settings.Token.Length >= 24 && (AccountApi.NormalizeEndpoint(settings.Endpoint) != target || !string.Equals(settings.Account, name, StringComparison.OrdinalIgnoreCase)))
            throw new RpcException(-32000, "本机连接到另一个账号。请先断开设备，再恢复其他账号。", "device_locked");
        if (name.Length == 0 || recovery.Length == 0 || replacementPassword.Length == 0)
            throw new RpcException(-32602, "请填写账号、恢复码和新密码。", "invalid_params");

        var result = await api.Request(target, "/v1/accounts/recover", new { name, password = replacementPassword, recovery }, false);
        settings.ClearAccountSession();
        if (settings.Token.Length >= 24)
        {
            settings.Enabled = false;
            settings.ConnectionInvalid = true;
        }
        settings.Save();
        EmitStateChanged();
        return new JsonObject
        {
            ["recovery"] = JsonString(result, "recovery"),
            ["state"] = BuildStatePayload()
        };
    }

    async Task<JsonObject> AccountLogoutAsync()
    {
        if (settings.AccountSession.Length >= 24 && !string.IsNullOrWhiteSpace(settings.Endpoint))
        {
            try { await api.Request(settings.Endpoint, "/v1/accounts/logout", new { }); }
            catch { }
        }
        settings.ClearAccountSession();
        settings.Save();
        EmitStateChanged();
        return new JsonObject
        {
            ["ok"] = true,
            ["state"] = BuildStatePayload()
        };
    }

    async Task<JsonObject> AccountMeAsync(JsonObject p)
    {
        var rawEndpoint = GetString(p, "endpoint") ?? (settings.Endpoint.Length > 0 ? settings.Endpoint : settings.NativeEndpoint);
        var target = AccountApi.NormalizeEndpoint(rawEndpoint);
        var me = await api.Request(target, "/v1/accounts/me");
        var info = await api.Request(target, "/v1/accounts/info", authenticated: false);
        return new JsonObject
        {
            ["me"] = JsonNode.Parse(me.GetRawText()),
            ["info"] = JsonNode.Parse(info.GetRawText()),
            ["state"] = BuildStatePayload()
        };
    }

    async Task<JsonObject> AccountEnrollAsync(JsonObject p)
    {
        var rawEndpoint = GetString(p, "endpoint") ?? (settings.Endpoint.Length > 0 ? settings.Endpoint : settings.NativeEndpoint);
        var target = AccountApi.NormalizeEndpoint(rawEndpoint);
        if (GetBool(p, "reset_enrollment_id") == true)
        {
            settings.EnrollmentId = "";
            settings.Save();
        }
        var enrollResult = await EnrollCoreAsync(target, GetString(p, "label"));
        EmitStateChanged();
        return new JsonObject
        {
            ["device"] = JsonString(enrollResult, "device"),
            ["account"] = JsonString(enrollResult, "account"),
            ["state"] = BuildStatePayload()
        };
    }

    async Task<JsonElement> EnrollCoreAsync(string target, string? label)
    {
        if (settings.Token.Length >= 24 && !string.Equals(settings.Account, settings.NativeAccount, StringComparison.OrdinalIgnoreCase))
            throw new RpcException(-32000, "账号与本机连接不一致，请先断开旧设备。", "device_mismatch");
        var existed = settings.CanReuseDeviceConnection;
        var enrollmentId = settings.PrepareEnrollment(target, settings.NativeAccount);
        settings.Save();
        var deviceLabel = string.IsNullOrWhiteSpace(label) ? Environment.MachineName : label.Trim();
        if (deviceLabel.Length > 60) deviceLabel = deviceLabel[..60];
        var result = await api.Request(target, "/v1/accounts/devices/enroll", new
        {
            label = deviceLabel,
            platform = "windows",
            existing_token = existed ? settings.Token : "",
            enrollment_id = enrollmentId
        });
        var token = JsonString(result, "token");
        var account = JsonString(result, "account");
        if (token.Length < 24 || account != settings.NativeAccount)
            throw new RpcException(-32000, "服务返回的设备归属无法确认，请重试。", "enroll_mismatch");
        settings.Endpoint = target;
        settings.EnrollmentId = "";
        settings.Account = account;
        settings.Token = token;
        settings.ConnectionInvalid = false;
        if (!existed) settings.Enabled = false;
        settings.Save();
        if (initialized)
            await engine.Configure(settings);
        return result;
    }

    async Task<JsonObject> AccountDisconnectAsync(JsonObject p)
    {
        CancelPauseTimer();
        statusOverride = null;
        await engine.Pause();
        bool serverRevoked = false;
        if (settings.Token.Length >= 24 && Uri.TryCreate(settings.Endpoint, UriKind.Absolute, out var uri) && uri.Scheme == "https")
        {
            try
            {
                using var http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(10) };
                using var req = new HttpRequestMessage(HttpMethod.Post, settings.Endpoint.TrimEnd('/') + "/v1/device/disconnect")
                {
                    Content = new StringContent("{}", System.Text.Encoding.UTF8, "application/json")
                };
                req.Headers.Authorization = new("Bearer", settings.Token);
                using var resp = await http.SendAsync(req);
                serverRevoked = resp.IsSuccessStatusCode;
            }
            catch { }
        }

        bool keepAccountSession = GetBool(p, "keep_account_session") ?? true;
        var savedEndpoint = settings.Endpoint;
        var savedAutoStart = settings.AutoStart;
        var savedAutoStartSilent = settings.AutoStartSilent;
        var savedAdditional = settings.AdditionalSettings;
        var savedNativeEndpoint = settings.NativeEndpoint;
        var savedNativeAccount = settings.NativeAccount;
        var savedProtectedSession = settings.ProtectedAccountSession;
        var savedExpires = settings.AccountSessionExpiresAt;

        var clean = new Settings
        {
            Endpoint = savedEndpoint,
            AutoStart = savedAutoStart,
            AutoStartSilent = savedAutoStartSilent,
            AdditionalSettings = savedAdditional
        };
        if (keepAccountSession)
        {
            clean.NativeEndpoint = savedNativeEndpoint;
            clean.NativeAccount = savedNativeAccount;
            clean.ProtectedAccountSession = savedProtectedSession;
            clean.AccountSessionExpiresAt = savedExpires;
        }
        foreach (var prop in typeof(Settings).GetProperties().Where(x => x.CanWrite))
            prop.SetValue(settings, prop.GetValue(clean));

        settings.Save();
        if (initialized)
            await engine.Configure(settings);
        else
            EmitStateChanged();
        return new JsonObject
        {
            ["ok"] = true,
            ["server_revoked"] = serverRevoked,
            ["state"] = BuildStatePayload()
        };
    }

    async Task<JsonNode?> AccountRequestAsync(JsonObject p)
    {
        var path = GetString(p, "path") ?? "";
        if (!path.StartsWith("/v1/", StringComparison.Ordinal) || path.Contains("..", StringComparison.Ordinal))
            throw new RpcException(-32602, "path must start with /v1/ and cannot contain '..'.", "invalid_params");
        var rawEndpoint = GetString(p, "endpoint");
        if (string.IsNullOrWhiteSpace(rawEndpoint))
            rawEndpoint = settings.Endpoint.Length > 0 ? settings.Endpoint : settings.NativeEndpoint;
        bool authenticated = GetBool(p, "authenticated") ?? true;
        JsonNode? bodyNode = p.TryGetPropertyValue("body", out var b) ? b : null;
        object? bodyObj = bodyNode == null ? null : JsonSerializer.Deserialize<JsonElement>(bodyNode.ToJsonString());
        var result = await api.Request(rawEndpoint, path, bodyObj, authenticated);
        return JsonNode.Parse(result.GetRawText());
    }

    JsonObject SaveSettings(JsonObject p)
    {
        if (p.TryGetPropertyValue("endpoint", out var epNode) && epNode != null)
        {
            var raw = epNode.GetValue<string>().Trim();
            settings.Endpoint = raw.Length == 0 ? "" : AccountApi.NormalizeEndpoint(raw);
        }
        if (GetBool(p, "reset_enrollment_id") == true)
            settings.EnrollmentId = "";
        bool registryTouched = false;
        if (p.TryGetPropertyValue("auto_start", "autoStart", out var autoNode) && autoNode != null)
        {
            settings.AutoStart = autoNode.GetValue<bool>();
            registryTouched = true;
        }
        if (p.TryGetPropertyValue("auto_start_silent", "autoStartSilent", out var silentNode) && silentNode != null)
        {
            settings.AutoStartSilent = silentNode.GetValue<bool>();
            registryTouched = true;
        }
        if (registryTouched && (GetBool(p, "update_registry") ?? true))
        {
            var exePath = ResolveAutoStartPath(GetString(p, "autostart_path", "autostartPath"));
            UpdateAutoStartRegistry(settings.AutoStart, exePath, settings.AutoStartSilent);
        }
        if (p.TryGetPropertyValue("additional_settings", "additionalSettings", out var addNode) && addNode is JsonObject addObj)
        {
            settings.AdditionalSettings ??= new Dictionary<string, JsonElement>();
            foreach (var kv in addObj)
            {
                if (kv.Value == null)
                    settings.AdditionalSettings.Remove(kv.Key);
                else
                    settings.AdditionalSettings[kv.Key] = JsonSerializer.Deserialize<JsonElement>(kv.Value.ToJsonString());
            }
        }
        settings.Save();
        EmitStateChanged();
        return BuildSanitizedSettings();
    }

    public static string? ResolveAutoStartPath(string? explicitPath)
    {
        if (!string.IsNullOrWhiteSpace(explicitPath))
        {
            var trimmed = explicitPath.Trim();
            if (string.Equals(Path.GetFileName(trimmed), "StateOfMe.Worker.exe", StringComparison.OrdinalIgnoreCase))
                return null;
            return trimmed;
        }
        var procPath = Environment.ProcessPath;
        if (!string.IsNullOrWhiteSpace(procPath))
        {
            var dir = Path.GetDirectoryName(procPath);
            if (!string.IsNullOrEmpty(dir))
            {
                var sibling = Path.Combine(dir, "StateOfMe.exe");
                if (File.Exists(sibling))
                    return sibling;
            }
        }
        return null;
    }

    public static string BuildAutoStartCommand(string exePath, bool silent) =>
        silent ? "\"" + exePath + "\" --silent" : "\"" + exePath + "\"";

    static void UpdateAutoStartRegistry(bool enabled, string? exePath, bool silent)
    {
        using var key = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run");
        if (enabled)
        {
            if (!string.IsNullOrWhiteSpace(exePath))
                key.SetValue("StateOfMe", BuildAutoStartCommand(exePath, silent));
        }
        else
            key.DeleteValue("StateOfMe", false);
    }

    JsonObject BuildUpdateAuthPayload()
    {
        var ep = !string.IsNullOrWhiteSpace(settings.Endpoint)
            ? settings.Endpoint
            : settings.NativeEndpoint;
        var sessionToken = settings.AccountSession;
        var token = sessionToken.Length >= 24
            ? sessionToken
            : (!settings.ConnectionInvalid && settings.Token.Length >= 24 ? settings.Token : "");
        return new JsonObject
        {
            ["endpoint"] = ep,
            ["token"] = token,
            ["platform"] = "windows",
            ["arch"] = "x64",
            ["abis"] = new JsonArray()
        };
    }

    public JsonObject BuildStatePayload()
    {
        long currentPausedUntil;
        string? currentOverride;
        lock (stateLock)
        {
            currentPausedUntil = pausedUntil;
            currentOverride = statusOverride;
        }
        var status = currentOverride ?? (string.IsNullOrWhiteSpace(settings.Account) || settings.Token.Length < 24
            ? "尚未连接账号，请在设置页登录"
            : engine.Status);
        var stats = engine.Preview["usage_summary"];
        return new JsonObject
        {
            ["status"] = status,
            ["enabled"] = settings.Enabled,
            ["connected"] = IsDeviceConnected(),
            ["connection_invalid"] = settings.ConnectionInvalid,
            ["account"] = settings.Account,
            ["endpoint"] = settings.Endpoint,
            ["native_account"] = settings.NativeAccount,
            ["native_endpoint"] = settings.NativeEndpoint,
            ["has_account_session"] = settings.AccountSession.Length >= 24,
            ["account_session_expires_at"] = settings.AccountSessionExpiresAt,
            ["paused_until"] = currentPausedUntil,
            ["collections"] = engine.Collections,
            ["uploads"] = engine.Uploads,
            ["skipped"] = engine.Skipped,
            ["bytes"] = engine.Bytes,
            ["app_status"] = engine.Sources.AppStatus,
            ["media_capability"] = engine.Sources.MediaCapability,
            ["whatpulse_status"] = engine.WhatPulseStatus,
            ["lyric_status"] = engine.LyricStatus,
            ["collection_summary"] = ClientPresentation.CollectionSummary(settings),
            ["statistics_summary"] = ClientPresentation.Statistics(settings, stats),
            ["preview"] = engine.Preview.DeepClone(),
            ["settings"] = BuildSanitizedSettings()
        };
    }

    public JsonObject BuildSanitizedSettings()
    {
        var apps = new JsonArray(settings.Apps.Select(x => (JsonNode?)JsonValue.Create(x)).ToArray());
        var players = new JsonArray(settings.Players.Select(x => (JsonNode?)JsonValue.Create(x)).ToArray());
        var aliases = new JsonObject();
        foreach (var kv in settings.AppAliases)
            aliases[kv.Key] = kv.Value;

        var additional = new JsonObject();
        if (settings.AdditionalSettings != null)
        {
            foreach (var kv in settings.AdditionalSettings)
                additional[kv.Key] = JsonNode.Parse(kv.Value.GetRawText());
        }

        return new JsonObject
        {
            ["endpoint"] = settings.Endpoint,
            ["connected"] = IsDeviceConnected(),
            ["connection_invalid"] = settings.ConnectionInvalid,
            ["account"] = settings.Account,
            ["enrollment_id"] = settings.EnrollmentId,
            ["native_endpoint"] = settings.NativeEndpoint,
            ["native_account"] = settings.NativeAccount,
            ["has_account_session"] = settings.AccountSession.Length >= 24,
            ["account_session_expires_at"] = settings.AccountSessionExpiresAt,
            ["app_mode"] = settings.AppMode,
            ["apps"] = apps,
            ["app_aliases"] = aliases,
            ["players"] = players,
            ["preferred_player"] = settings.PreferredPlayer,
            ["music"] = settings.Music,
            ["device"] = settings.Device,
            ["presence"] = settings.Presence,
            ["network"] = settings.Network,
            ["audio"] = settings.Audio,
            ["resources"] = settings.Resources,
            ["display"] = settings.Display,
            ["whatpulse"] = settings.WhatPulse,
            ["whatpulse_port"] = settings.WhatPulsePort,
            ["idle_minutes"] = settings.IdleMinutes,
            ["music_directory"] = settings.MusicDirectory,
            ["manual_text"] = settings.ManualText,
            ["manual_until"] = settings.ManualUntil,
            ["sequence"] = settings.Sequence,
            ["enabled"] = settings.Enabled,
            ["auto_start"] = settings.AutoStart,
            ["auto_start_silent"] = settings.AutoStartSilent,
            ["additional_settings"] = additional
        };
    }

    static string JsonString(JsonElement obj, string key) =>
        obj.TryGetProperty(key, out var val) && val.ValueKind == JsonValueKind.String ? val.GetString() ?? "" : "";

    static string? GetString(JsonObject p, params string[] keys)
    {
        foreach (var k in keys)
        {
            if (p.TryGetPropertyValue(k, out var val) && val != null)
                return val.GetValue<string>();
        }
        return null;
    }

    static bool? GetBool(JsonObject p, params string[] keys)
    {
        foreach (var k in keys)
        {
            if (p.TryGetPropertyValue(k, out var val) && val != null)
                return val.GetValue<bool>();
        }
        return null;
    }

    static int? GetInt(JsonObject p, params string[] keys)
    {
        foreach (var k in keys)
        {
            if (p.TryGetPropertyValue(k, out var val) && val != null)
                return val.GetValue<int>();
        }
        return null;
    }

    static List<string>? GetStringList(JsonObject p, params string[] keys)
    {
        foreach (var k in keys)
        {
            if (p.TryGetPropertyValue(k, out var val) && val is JsonArray arr)
                return arr.Where(x => x != null).Select(x => x!.GetValue<string>()).ToList();
        }
        return null;
    }

    static Dictionary<string, string>? GetStringDict(JsonObject p, params string[] keys)
    {
        foreach (var k in keys)
        {
            if (p.TryGetPropertyValue(k, out var val) && val is JsonObject obj)
            {
                var dict = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                foreach (var kv in obj)
                    if (kv.Value != null)
                        dict[kv.Key] = kv.Value.GetValue<string>();
                return dict;
            }
        }
        return null;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        CancelPauseTimer();
        engine.Updated -= OnEngineUpdated;
        engine.Dispose();
    }
}

static class JsonObjectExtensions
{
    public static bool TryGetPropertyValue(this JsonObject obj, string k1, string k2, out JsonNode? node)
    {
        if (obj.TryGetPropertyValue(k1, out node)) return true;
        return obj.TryGetPropertyValue(k2, out node);
    }
}
