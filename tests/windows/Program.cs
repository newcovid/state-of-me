using StateOfMe;
static void Check(bool condition,string name){if(!condition)throw new Exception(name);}
var futureSettings = System.Text.Json.JsonSerializer.Deserialize<Settings>("{\"FuturePreference\":{\"enabled\":true}}")!;
Check(System.Text.Json.JsonSerializer.Serialize(futureSettings).Contains("\"FuturePreference\":{\"enabled\":true}"), "saving a compatible client preserves unknown settings");
var policy=new PublishPolicy();Check(policy.Due(0,"a"),"initial");policy.Success(0,"a");Check(!policy.Due(19999,"a"),"dedup");Check(policy.Due(20000,"a"),"heartbeat");Check(policy.Due(1200,"b"),"event");policy.Fail(1200);Check(!policy.Due(6199,"b",true),"forced event respects retry");Check(policy.Due(6200,"b"),"retry");for(int i=0;i<15;i++)policy.Fail(10000);Check(policy.RetryAt==310000,"retry cap");policy.Reset();Check(policy.Due(10001,"a"),"reconnect");
var cfg=new Settings{Apps=new(){"Editor"}};Check(cfg.Permitted("editor"),"case insensitive whitelist");Check(!cfg.Permitted("browser"),"unknown denied");cfg.AppMode="blacklist";Check(!cfg.Permitted("EDITOR")&&cfg.Permitted("browser"),"blacklist");cfg.AppMode="off";Check(!cfg.Permitted("editor"),"disabled");cfg.Token="test-only-not-a-real-credential";Check(cfg.Token=="test-only-not-a-real-credential","DPAPI round trip");Check(!cfg.ProtectedToken.Contains("test-only"),"encrypted storage");
var lines=LyricsIndex.Parse("[offset:-100]\n[00:00.100]start\n[00:01.20][00:02.300]repeat\n[00:01.20]replace\n[999:59.999]end");Check(lines.Count==4,"timestamps and duplicate");Check(lines[0].Time==0&&lines[1].Time==1100&&lines[1].Text=="replace","offset and fractions");Check(LyricsIndex.Parse("plain lyrics").Count==0,"plain not synchronized");Check(LyricsIndex.Parse("[00:01]"+new string('x',300))[0].Text.Length==200,"line bound");
Console.WriteLine("Windows policy, filtering, DPAPI and lyrics tests passed");

var first=WhatPulseSource.Summarize(System.Text.Json.Nodes.JsonNode.Parse("{\"keys\":100,\"download\":1000,\"uptime\":200}")!,null,20,1000);
var second=WhatPulseSource.Summarize(System.Text.Json.Nodes.JsonNode.Parse("{\"keys\":120,\"download\":3000,\"uptime\":220}")!,first,20,1020);
Check(second["keys_per_second"]!.GetValue<double>()==1&&second["download_bytes_per_second"]!.GetValue<double>()==100,"WhatPulse rates");
var reset=WhatPulseSource.Summarize(System.Text.Json.Nodes.JsonNode.Parse("{\"keys\":10,\"download\":4000,\"uptime\":10}")!,second,20,1040);
Check(reset["download_bytes_per_second"]==null,"Pulse reset invalidates all differences");
Check(WhatPulseSource.Summarize(second,first,100,1100)["sample_seconds"]==null,"stale sample ignored");
Console.WriteLine("WhatPulse delta and reset tests passed");

Check(!System.Text.Json.JsonSerializer.Serialize(cfg).Contains("test-only-not-a-real-credential"),"plaintext token excluded from serialized settings");

var empty=new Settings{AppMode="blacklist"};Check(empty.Permitted("Editor")&&empty.Permitted("UnlistedApp"),"empty blacklist shares all foreground apps");empty.AppMode="whitelist";Check(!empty.Permitted("Editor"),"empty whitelist shares none");

var managed=new Settings{Endpoint="https://status.example.com/presence",NativeEndpoint="https://status.example.com/presence",NativeAccount="alice",AccountSessionExpiresAt=DateTimeOffset.UtcNow.AddHours(1).ToUnixTimeSeconds()};
managed.Token="device-only-test-credential";managed.AccountSession="account-only-test-credential";
Check(managed.AccountSession=="account-only-test-credential"&&managed.Token=="device-only-test-credential","native account and device credentials remain distinct");
Check(!System.Text.Json.JsonSerializer.Serialize(managed).Contains("account-only-test-credential"),"native session plaintext not serialized");
managed.Endpoint="https://another.example.com/presence";Check(managed.AccountSession=="","account session not usable for another service");
managed.Endpoint=managed.NativeEndpoint;managed.NativeEndpoint="https://another.example.com/presence";Check(managed.AccountSession=="","modified endpoint cannot unlock DPAPI session");
managed.NativeEndpoint=managed.Endpoint;managed.AccountSessionExpiresAt=0;Check(managed.AccountSession=="","expired account session not exposed");
managed.ClearAccountSession();Check(managed.ProtectedAccountSession==""&&managed.Token=="device-only-test-credential","logout clears management without changing collector credential");
Check(AccountApi.NormalizeEndpoint(" https://example.com/presence/ ")=="https://example.com/presence","normalized native endpoint");
foreach(var invalid in new[]{"http://example.com","https://user:password@example.com","https://example.com/?token=secret","https://example.com/#account"}){bool rejected=false;try{AccountApi.NormalizeEndpoint(invalid);}catch(InvalidOperationException){rejected=true;}Check(rejected,"reject unsafe endpoint "+invalid);}
Console.WriteLine("Native account credential separation, expiry and service binding tests passed");

var shortPasswordError = """
{"detail":[{"type":"string_too_short","loc":["body","password"],"msg":"String should have at least 10 characters","input":"do-not-echo","ctx":{"min_length":10}}]}
""";
var passwordMessage = AccountApi.ErrorMessage(System.Net.HttpStatusCode.UnprocessableEntity, shortPasswordError);
Check(passwordMessage.Contains("10–128") && !passwordMessage.Contains("do-not-echo"), "422 password validation explains length without exposing submitted input");
Check(AccountApi.ErrorMessage(System.Net.HttpStatusCode.UnprocessableEntity, """
{"detail":[{"type":"string_pattern_mismatch","loc":["body","name"],"input":"private account"}]}
""").Contains("3–32"), "422 account validation explains accepted account format");
foreach (var malformedError in new[] { "<html>gateway error</html>", "[]", "{\"detail\":null}", "{\"detail\":[null,{},42,{\"loc\":\"password\"},{\"loc\":[\"body\",\"unknown\"],\"input\":\"private-value\",\"msg\":\"private-value\"}]}" })
    Check(AccountApi.ErrorMessage(System.Net.HttpStatusCode.UnprocessableEntity, malformedError).Contains("HTTP 422") && !AccountApi.ErrorMessage(System.Net.HttpStatusCode.UnprocessableEntity, malformedError).Contains("private-value"), "invalid or unknown validation response remains safe and actionable");
Check(AccountApi.ErrorMessage(System.Net.HttpStatusCode.Unauthorized, "{\"detail\":\"账号或密码不正确\"}") == "账号或密码不正确", "ordinary server authentication errors remain readable");
Console.WriteLine("Account validation messages and secret-redaction tests passed");

var retainedLogin = new Settings { Endpoint = "https://example.test", NativeEndpoint = "https://example.test", NativeAccount = "alice", AccountSessionExpiresAt = DateTimeOffset.UtcNow.AddHours(1).ToUnixTimeSeconds() };
retainedLogin.AccountSession = "test-session-retained-through-startup-network-failure";
retainedLogin.Token = "test-device-credential-retained";
var encryptedSessionBefore = retainedLogin.ProtectedAccountSession;
foreach (var failure in new[] { "offline", "timeout", "gateway" })
{
    var attempts = 0;
    var startupApi = new AccountApi(retainedLogin, () => new TestAccountHandler(() =>
    {
        if (attempts++ == 0)
        {
            if (failure == "offline") throw new System.Net.Http.HttpRequestException("network not ready");
            if (failure == "timeout") throw new TaskCanceledException("connection timed out");
            return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.BadGateway) { Content = new System.Net.Http.StringContent("<html>gateway unavailable</html>") };
        }
        return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK) { Content = new System.Net.Http.StringContent("{\"name\":\"alice\"}") };
    }));
    bool transientFailure = false;
    try { await startupApi.Request(retainedLogin.Endpoint, "/v1/accounts/me"); }
    catch (Exception e) when (e is System.Net.Http.HttpRequestException || e is TaskCanceledException) { transientFailure = true; }
    Check(transientFailure && retainedLogin.ProtectedAccountSession == encryptedSessionBefore && retainedLogin.Token == "test-device-credential-retained", "startup failure retains both credentials: " + failure);
    Check((await startupApi.Request(retainedLogin.Endpoint, "/v1/accounts/me")).GetProperty("name").GetString() == "alice", "saved session reconnects without password after " + failure);
}
Console.WriteLine("Startup offline, timeout and gateway recovery retain saved login tests passed");

var enrolling = new Settings(); var enrollment = enrolling.PrepareEnrollment("https://example.test", "alice");
Check(!enrolling.CanReuseDeviceConnection, "new device must enroll without an existing token");
enrolling.Token = "old-test-device-credential-for-reconnect";
Check(enrolling.CanReuseDeviceConnection, "healthy connection reuses its device token");
enrolling.ConnectionInvalid = true;
Check(!enrolling.CanReuseDeviceConnection && enrolling.Token.Length >= 24, "revoked connection must enroll without sending its retained old token");
Check(enrolling.PrepareEnrollment("https://example.test", "alice") == enrollment, "enrollment retries retain id");
Check(enrolling.PrepareEnrollment("https://example.test", "bob") != enrollment, "different account gets independent enrollment");
Console.WriteLine("Windows account isolation and enrollment idempotency tests passed");

var pausedCollector = new Settings { Enabled = false, Account = "alice", Endpoint = "https://example.test", ManualText = "intentional status", ManualUntil = 999, AutoStart = true };
pausedCollector.Token = "device-test-credential-for-isolation";
var choices = new CollectionOptions { AppMode = "blacklist", Apps = new() { "hidden" }, Music = true, WhatPulse = true, WhatPulsePort = 3490, IdleMinutes = 5 };
choices.ApplyTo(pausedCollector);
Check(!pausedCollector.Enabled, "saving collection does not start a paused collector");
Check(pausedCollector.AutoStart && pausedCollector.ManualText == "intentional status" && pausedCollector.ManualUntil == 999, "collection changes preserve startup and manual status");
Check(pausedCollector.Account == "alice" && pausedCollector.Token == "device-test-credential-for-isolation", "collection changes preserve account and device ownership");
Check(pausedCollector.AppMode == "blacklist" && pausedCollector.Apps.SequenceEqual(new[] { "hidden" }) && pausedCollector.Music, "collection draft is applied");
pausedCollector.Enabled = true; choices.ApplyTo(pausedCollector); Check(pausedCollector.Enabled, "saving collection preserves active sync intent");
Console.WriteLine("Collection ownership and explicit synchronization intent tests passed");

var audienceDraft = ScopeDraft.Capture(new[] { "music.title" }, new[] { "music.title", "music.lyric" }, 4);
Check(audienceDraft != null && audienceDraft.Revision == 4, "dirty audience retains original server revision");
Check(audienceDraft!.Fields.SetEquals(new[] { "music.title", "music.lyric" }), "draft preserves selected fields across other audience refresh");
Check(ScopeDraft.Capture(new[] { "music.title" }, new[] { "music.title" }, 8) == null, "clean audience may accept refreshed revision");
Console.WriteLine("Audience draft preservation and revision ownership tests passed");

var emptyPresentation = new Settings();
Check(ClientPresentation.CollectionSummary(emptyPresentation).Contains("尚未选择"), "empty collection guides user to choose data");
emptyPresentation.AppMode = "blacklist";
Check(ClientPresentation.CollectionSummary(emptyPresentation).Contains("排除 0 项"), "empty blacklist accurately means all foreground applications");
emptyPresentation.WhatPulse = true;
Check(ClientPresentation.Statistics(emptyPresentation, null).Contains("已暂停"), "paused WhatPulse does not ask user to enable again");
emptyPresentation.Enabled = true;
Check(ClientPresentation.Statistics(emptyPresentation, null).Contains("连接状态"), "enabled empty WhatPulse points to connection diagnostics");
Check(!ClientPresentation.Statistics(emptyPresentation, first).Contains("since_pulse"), "WhatPulse scope uses readable user language");
Console.WriteLine("Windows onboarding and statistics presentation tests passed");

var completePulse = System.Text.Json.Nodes.JsonNode.Parse("""
{"unpulsed":{"keys":120,"clicks":30,"words":20,"scrolls":9,"distance_inches":25.5,"download":4096,"upload":1024,"uptime":300,"distance_formatted":"64.77cm","words_formatted":"20"},"account-totals":{"keys":"100000","words":"12000","download":"12.5","upload":"3","distance_miles":"2.25","ranks":{"rank_words":"15","rank_words_formatted":"15th"}},"realtime":{"keys":"1,25","clicks":"0,50","download":"12,34KB/s","upload":"1MB/s"},"idle":{"idle_seconds":3,"last_input":"2026-10-25T09:20:00"},"profiles":[{"id":1,"name":"Focus","active":true,"created_at":"2024-01-01","updated_at":"2026-10-25"}]}
""")!;
var fullPulse = WhatPulseSource.SummarizeAll(completePulse, null, 20, 1000);
Check(fullPulse["words"]!.GetValue<long>() == 20 && fullPulse["distance_inches"]!.GetValue<double>() == 25.5, "unpulsed words and distance retained");
Check(fullPulse["account_download_mb"]!.GetValue<double>() == 12.5 && fullPulse["download"]!.GetValue<long>() == 4096, "account MB and local bytes remain separate");
Check(fullPulse["account_rank_words"]!.GetValue<long>() == 15, "all account ranks include words");
Check(fullPulse["realtime_keys"]!.ToString() == "1,25" && fullPulse["realtime_download"]!.ToString() == "12,34KB/s", "localized realtime values preserved without ambiguous parsing");
Check(fullPulse["profiles"]![0]!["active"]!.GetValue<bool>() && fullPulse["whatpulse_idle_seconds"]!.GetValue<long>() == 3, "profiles and idle fields retained");
Check(!fullPulse.ContainsKey("sample_seconds"), "first snapshot never invents differential rates");
var withoutSections = WhatPulseSource.SummarizeAll(System.Text.Json.Nodes.JsonNode.Parse("{\"unpulsed\":{\"keys\":1}}")!, fullPulse, 20, 1020);
Check(!withoutSections.ContainsKey("account_keys") && !withoutSections.ContainsKey("realtime_keys"), "missing sections retract previous values");
var badNumbers = WhatPulseSource.SummarizeAll(System.Text.Json.Nodes.JsonNode.Parse("{\"account-totals\":{\"distance_miles\":\"NaN\",\"keys\":\"-1\"},\"profiles\":[]}")!, null, 20, 1000);
Check(!badNumbers.ContainsKey("account_keys") && !badNumbers.ContainsKey("account_distance_miles") && badNumbers["profiles"]!.AsArray().Count == 0, "invalid numbers omitted and empty profile list is meaningful");
Check(ClientPresentation.WhatPulseDetails(fullPulse).Contains("Focus") && ClientPresentation.WhatPulseDetails(fullPulse).Contains("账号累计"), "all statistics have readable sections");
Console.WriteLine("Full WhatPulse snapshot, units, optional sections and privacy-safe normalization tests passed");
var manyProfiles = new System.Text.Json.Nodes.JsonArray();
for (int i = 0; i < 129; i++) manyProfiles.Add(new System.Text.Json.Nodes.JsonObject { ["id"] = i, ["name"] = "Profile " + i, ["active"] = false });
var boundedProfiles = WhatPulseSource.SummarizeAll(new System.Text.Json.Nodes.JsonObject { ["profiles"] = manyProfiles }, null, 20, 1000);
Check(boundedProfiles["profiles"]!.AsArray().Count == 128 && boundedProfiles["profiles_truncated"]!.GetValue<bool>(), "profile payload bounded with explicit truncation marker");
if (args.Length == 2)
{
    var live = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(args[0]))!;
    var normalized = WhatPulseSource.SummarizeAll(live, null, 20, DateTimeOffset.UtcNow.ToUnixTimeSeconds());
    File.WriteAllText(args[1], normalized.ToJsonString());
    Console.WriteLine("Normalized live snapshot field count: " + normalized.Count);
}

// 11. Headless DesktopSources (HWND_MESSAGE) lifecycle & collection test
using (var headlessSources = new DesktopSources(() => { }))
{
    Check(headlessSources.MessageWindowHandle != IntPtr.Zero, "headless HWND_MESSAGE window created without WPF");
    var collected = headlessSources.Collect(new Settings { AppMode = "off", Presence = true, Device = true, Display = true });
    Check(collected["presence"] != null && collected["device_state"] != null && collected["display"] != null, "headless Win32 sources collect presence, device_state and display");
}
Console.WriteLine("Headless HWND_MESSAGE window and Win32 collection tests passed");

// 12. JSON-RPC Worker subprocess round-trip test
var tempStateDir = Path.Combine(Path.GetTempPath(), "som-worker-test-" + Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(tempStateDir);
var prevStateDir = Environment.GetEnvironmentVariable("SOM_STATE_DIR");
try
{
    var workerExe = Path.Combine(AppContext.BaseDirectory, "StateOfMe.Worker.exe");
    Check(File.Exists(workerExe), "StateOfMe.Worker.exe must exist beside test runner");

    var psi = new System.Diagnostics.ProcessStartInfo(workerExe, $"--settings-dir \"{tempStateDir}\"")
    {
        RedirectStandardInput = true,
        RedirectStandardOutput = true,
        RedirectStandardError = true,
        UseShellExecute = false,
        CreateNoWindow = true,
        StandardInputEncoding = new System.Text.UTF8Encoding(false),
        StandardOutputEncoding = new System.Text.UTF8Encoding(false)
    };
    using var proc = System.Diagnostics.Process.Start(psi)!;
    async Task<System.Text.Json.Nodes.JsonObject> RpcCall(int id, string method, object? paramObj = null)
    {
        var req = new System.Text.Json.Nodes.JsonObject
        {
            ["jsonrpc"] = "2.0",
            ["id"] = id,
            ["method"] = method,
            ["params"] = paramObj == null ? new System.Text.Json.Nodes.JsonObject() : System.Text.Json.Nodes.JsonNode.Parse(System.Text.Json.JsonSerializer.Serialize(paramObj))
        };
        await proc.StandardInput.WriteLineAsync(req.ToJsonString());
        await proc.StandardInput.FlushAsync();
        while (true)
        {
            var line = await proc.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(10));
            Check(line != null, $"worker closed stdout before responding to {method}");
            var node = System.Text.Json.Nodes.JsonNode.Parse(line!)!.AsObject();
            if (node["method"]?.ToString() == "event.state_changed")
                continue; // skip async state notifications while awaiting response id
            Check(node["id"]?.GetValue<int>() == id, $"response id matches {id}");
            return node;
        }
    }

    var initResp = await RpcCall(1, "engine.init");
    Check(initResp["error"] == null && initResp["result"]?["settings"]?["app_mode"]?.ToString() == "whitelist", "worker engine.init succeeds");

    var stateResp = await RpcCall(2, "engine.get_state");
    Check(stateResp["result"]?["enabled"]?.GetValue<bool>() == false, "worker engine.get_state reports disabled by default");

    var collResp = await RpcCall(3, "engine.set_collection", new { app_mode = "blacklist", apps = new[] { "secret" }, music = true, whatpulse = true, whatpulse_port = 3490, idle_minutes = 5 });
    Check(collResp["result"]?["settings"]?["app_mode"]?.ToString() == "blacklist", "worker engine.set_collection applies app_mode");
    Check(collResp["result"]?["settings"]?["enabled"]?.GetValue<bool>() == false, "worker engine.set_collection preserves paused intent");

    var manualResp = await RpcCall(4, "engine.set_manual_status", new { text = "coding", duration_minutes = 30 });
    Check(manualResp["result"]?["settings"]?["manual_text"]?.ToString() == "coding", "worker engine.set_manual_status updates manual status");

    var saveResp = await RpcCall(5, "settings.save", new { auto_start = false, update_registry = false, additional_settings = new { theme = "pure_black" } });
    Check(saveResp["result"]?["additional_settings"]?["theme"]?.ToString() == "pure_black", "worker settings.save persists additional_settings");

    var getResp = await RpcCall(6, "settings.get");
    Check(getResp["result"]?["ProtectedToken"] == null && getResp["result"]?["ProtectedAccountSession"] == null, "worker settings.get never leaks DPAPI blobs");

    var errResp = await RpcCall(7, "engine.start_sync");
    Check(errResp["error"]?["code"]?.GetValue<int>() == -32000, "worker engine.start_sync rejects unauthenticated device cleanly");

    var shutdownResp = await RpcCall(8, "engine.shutdown");
    Check(shutdownResp["result"]?["ok"]?.GetValue<bool>() == true, "worker engine.shutdown acknowledges");

    await proc.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(5));
    Check(proc.ExitCode == 0, "worker exits cleanly with code 0");
    Console.WriteLine("Windows JSON-RPC Worker subprocess round-trip tests passed");

    // 13. Worker DPAPI + AccountApi bridge round-trip test
    Environment.SetEnvironmentVariable("SOM_STATE_DIR", tempStateDir);
    var accountSettings = Settings.Load();
    string? seenAuthHeader = null;
    string? seenAccountHeader = null;
    using var workerBridge = new StateOfMe.Worker.WorkerServer(accountSettings, () => new TestAccountHandlerWithRequest(req =>
    {
        var path = req.RequestUri!.AbsolutePath;
        if (path == "/v1/accounts/info")
            return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK) { Content = new System.Net.Http.StringContent("{\"registration\":true,\"scopes\":[],\"groups\":[]}") };
        if (path == "/v1/accounts/login")
            return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK) { Content = new System.Net.Http.StringContent("{\"name\":\"alice\",\"access_token\":\"session-token-at-least-24-chars\",\"expires_in\":3600}") };
        if (path == "/v1/accounts/devices/enroll")
            return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK) { Content = new System.Net.Http.StringContent("{\"account\":\"alice\",\"device\":\"dev-1\",\"token\":\"device-token-at-least-24-chars\"}") };
        if (path == "/v1/accounts/me")
            return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK) { Content = new System.Net.Http.StringContent("{\"name\":\"alice\",\"scope_revision\":3,\"public_fields\":[],\"groups\":[],\"devices\":[]}") };
        if (path == "/v1/accounts/public")
        {
            seenAuthHeader = req.Headers.Authorization?.ToString();
            seenAccountHeader = req.Headers.TryGetValues("X-SOM-Account", out var vals) ? vals.FirstOrDefault() : null;
            return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK) { Content = new System.Net.Http.StringContent("{\"ok\":true,\"scope_revision\":4}") };
        }
        if (path == "/v1/accounts/logout")
            return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK) { Content = new System.Net.Http.StringContent("{\"ok\":true}") };
        return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.NotFound);
    }));

    var loginLine = await workerBridge.HandleLineAsync("""{"jsonrpc":"2.0","id":10,"method":"account.login","params":{"endpoint":"https://status.example.test","name":"alice","password":"strong-password-123"}}""");
    var loginJson = System.Text.Json.Nodes.JsonNode.Parse(loginLine)!.AsObject();
    Check(loginJson["error"] == null && loginJson["result"]?["state"]?["connected"]?.GetValue<bool>() == true, "worker account.login enrolls device via DPAPI");
    Check(loginJson["result"]?["state"]?["has_account_session"]?.GetValue<bool>() == true, "worker account.login saves account session");

    var diskJson = File.ReadAllText(Path.Combine(tempStateDir, "settings.json"));
    Check(!diskJson.Contains("session-token-at-least-24-chars") && !diskJson.Contains("device-token-at-least-24-chars"), "settings.json encrypts both tokens via DPAPI");

    var reqLine = await workerBridge.HandleLineAsync("""{"jsonrpc":"2.0","id":11,"method":"account.request","params":{"path":"/v1/accounts/public","body":{"fields":["music.title"],"expected_revision":3}}}""");
    var reqJson = System.Text.Json.Nodes.JsonNode.Parse(reqLine)!.AsObject();
    Check(reqJson["result"]?["ok"]?.GetValue<bool>() == true && seenAuthHeader == "Bearer session-token-at-least-24-chars" && seenAccountHeader == "alice", "worker account.request uses DPAPI-decrypted AccountSession");

    var logoutLine = await workerBridge.HandleLineAsync("""{"jsonrpc":"2.0","id":12,"method":"account.logout","params":{}}""");
    var logoutJson = System.Text.Json.Nodes.JsonNode.Parse(logoutLine)!.AsObject();
    Check(logoutJson["result"]?["state"]?["has_account_session"]?.GetValue<bool>() == false && logoutJson["result"]?["state"]?["connected"]?.GetValue<bool>() == true, "worker account.logout clears management session without disconnecting device");

    // 14. HTTP 409 & 401 status propagation + autostart Worker path guard
    Check(StateOfMe.Worker.WorkerServer.ResolveAutoStartPath(@"C:\Program Files\StateOfMe\StateOfMe.Worker.exe") == null, "autostart guard rejects StateOfMe.Worker.exe");
    Check(StateOfMe.Worker.WorkerServer.ResolveAutoStartPath(@"C:\Program Files\StateOfMe\StateOfMe.exe") == @"C:\Program Files\StateOfMe\StateOfMe.exe", "autostart preserves StateOfMe.exe");

    var statusTestSettings = new Settings
    {
        Endpoint = "https://status.example.test",
        NativeEndpoint = "https://status.example.test",
        NativeAccount = "alice",
        AccountSessionExpiresAt = DateTimeOffset.UtcNow.AddHours(1).ToUnixTimeSeconds()
    };
    statusTestSettings.AccountSession = "session-token-at-least-24-chars";
    var nextMockStatus = System.Net.HttpStatusCode.Conflict;
    var nextMockBody = "{\"detail\":\"scope revision mismatch\"}";
    using var statusBridge = new StateOfMe.Worker.WorkerServer(statusTestSettings, () => new TestAccountHandlerWithRequest(_ =>
        new System.Net.Http.HttpResponseMessage(nextMockStatus) { Content = new System.Net.Http.StringContent(nextMockBody) }));

    var conflictLine = await statusBridge.HandleLineAsync("""{"jsonrpc":"2.0","id":13,"method":"account.request","params":{"path":"/v1/accounts/public","body":{"fields":[],"expected_revision":1}}}""");
    var conflictJson = System.Text.Json.Nodes.JsonNode.Parse(conflictLine)!.AsObject();
    Check(conflictJson["error"]?["code"]?.GetValue<int>() == -32000 &&
          conflictJson["error"]?["data"]?["type"]?.ToString() == "http_error" &&
          conflictJson["error"]?["data"]?["status"]?.GetValue<int>() == 409,
        "worker propagates HTTP 409 status in error.data.status");

    nextMockStatus = System.Net.HttpStatusCode.Unauthorized;
    nextMockBody = "{\"detail\":\"session expired\"}";
    var unauthLine = await statusBridge.HandleLineAsync("""{"jsonrpc":"2.0","id":14,"method":"account.me","params":{}}""");
    var unauthJson = System.Text.Json.Nodes.JsonNode.Parse(unauthLine)!.AsObject();
    Check(unauthJson["error"]?["code"]?.GetValue<int>() == -32000 &&
          unauthJson["error"]?["data"]?["type"]?.ToString() == "http_error" &&
          unauthJson["error"]?["data"]?["status"]?.GetValue<int>() == 401 &&
          statusTestSettings.AccountSession == "",
        "worker propagates HTTP 401 status and clears expired AccountSession");

    Console.WriteLine("Worker DPAPI + AccountApi bridge round-trip tests passed");
}
finally
{
    Environment.SetEnvironmentVariable("SOM_STATE_DIR", prevStateDir);
    try { Directory.Delete(tempStateDir, true); } catch { }
}

sealed class TestAccountHandler(Func<System.Net.Http.HttpResponseMessage> response) : System.Net.Http.HttpMessageHandler
{
    protected override Task<System.Net.Http.HttpResponseMessage> SendAsync(System.Net.Http.HttpRequestMessage request, CancellationToken cancellationToken) => Task.FromResult(response());
}

sealed class TestAccountHandlerWithRequest(Func<System.Net.Http.HttpRequestMessage, System.Net.Http.HttpResponseMessage> response) : System.Net.Http.HttpMessageHandler
{
    protected override Task<System.Net.Http.HttpResponseMessage> SendAsync(System.Net.Http.HttpRequestMessage request, CancellationToken cancellationToken) => Task.FromResult(response(request));
}
