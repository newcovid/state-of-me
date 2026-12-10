using System.Diagnostics;
using System.IO;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using Microsoft.Win32;
using NAudio.CoreAudioApi;
using Windows.Media.Control;

namespace StateOfMe;

public sealed class DesktopSources : IDisposable
{
    static readonly IntPtr HWND_MESSAGE = new(-3);
    const uint WM_APP_QUIT_PUMP = 0x8001;
    const int WM_POWERBROADCAST = 0x0218;
    const long PBT_POWERSETTINGCHANGE = 0x8013;
    const uint MONITOR_DEFAULTTONEAREST = 2;
    const int SM_CMONITORS = 80;
    const int SM_REMOTESESSION = 0x1000;

    static readonly Guid GuidConsoleDisplayState = Guid.Parse("6fe69556-704a-47a0-8f24-c28d936fda47");
    static readonly Guid GuidAcDcPowerSource = Guid.Parse("e00958c0-c213-4ace-ac77-fecced2eeea5");
    static readonly Guid GuidBatteryPercentageRemaining = Guid.Parse("a7ad8041-b45a-4cae-87a3-eecbb468a9e1");

    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LastInput input);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint command);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern IntPtr GetWindowLongPtr(IntPtr h, int index);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attribute, out int value, int size);
    [DllImport("user32.dll")] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr h);
    [DllImport("user32.dll")] static extern bool SwitchDesktop(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfoW(IntPtr hMonitor, ref MONITORINFO lpmi);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int nIndex);

    delegate IntPtr WndProcDelegate(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern ushort RegisterClassExW(ref WNDCLASSEXW lpwcx);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool UnregisterClassW(string lpClassName, IntPtr hInstance);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateWindowExW(
        uint dwExStyle, string lpClassName, string lpWindowName, uint dwStyle,
        int x, int y, int nWidth, int nHeight,
        IntPtr hWndParent, IntPtr hMenu, IntPtr hInstance, IntPtr lpParam);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr DefWindowProcW(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern int GetMessageW(out MSG lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax);
    [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG lpMsg);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref MSG lpMsg);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern void PostQuitMessage(int nExitCode);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandleW(string? lpModuleName);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WNDCLASSEXW
    {
        public uint cbSize;
        public uint style;
        public IntPtr lpfnWndProc;
        public int cbClsExtra;
        public int cbWndExtra;
        public IntPtr hInstance;
        public IntPtr hIcon;
        public IntPtr hCursor;
        public IntPtr hbrBackground;
        public string? lpszMenuName;
        public string lpszClassName;
        public IntPtr hIconSm;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct MSG
    {
        public IntPtr hwnd;
        public uint message;
        public IntPtr wParam;
        public IntPtr lParam;
        public uint time;
        public int ptX;
        public int ptY;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct Rect
    {
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct MONITORINFO
    {
        public uint cbSize;
        public Rect rcMonitor;
        public Rect rcWork;
        public uint dwFlags;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct LastInput
    {
        public uint size, tick;
    }

    delegate void WinEvent(IntPtr hook, uint evt, IntPtr window, int obj, int child, uint thread, uint time);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr mod, WinEvent callback, uint pid, uint tid, uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref Memory data);

    [StructLayout(LayoutKind.Sequential)]
    struct Memory
    {
        public uint size, load;
        public ulong total, available, page, availablePage, virtualTotal, virtualAvailable, extended;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PowerStatus
    {
        public byte ac, flags, percent, saver;
        public uint remaining, full;
    }

    [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out PowerStatus status);
    [DllImport("user32.dll")] static extern IntPtr RegisterPowerSettingNotification(IntPtr hwnd, ref Guid guid, uint flags);
    [DllImport("user32.dll")] static extern bool UnregisterPowerSettingNotification(IntPtr handle);

    readonly List<IntPtr> powerHandles = new();
    readonly WndProcDelegate wndProc;
    readonly WinEvent callback;
    readonly Action changed;
    readonly Thread pumpThread;
    readonly ManualResetEventSlim pumpReady = new(false);
    readonly string windowClassName = $"StateOfMeMsgWin_{Guid.NewGuid():N}";
    IntPtr messageHwnd;
    IntPtr hook;
    volatile int screenOnState = -1; // -1: unknown, 0: off, 1: on

    readonly List<GlobalSystemMediaTransportControlsSession> subscribed = new();
    readonly Dictionary<GlobalSystemMediaTransportControlsSession, GlobalSystemMediaTransportControlsSessionMediaProperties> mediaCache = new();
    long storageAt = -300000, storageFree, storageTotal;
    GlobalSystemMediaTransportControlsSessionManager? manager;
    volatile bool locked, disposed;
    long appSince;
    string current = "", currentLabel = "";
    long lastIdle, lastKernel, lastUser, contextAt = -60000;
    JsonObject context = new();

    public string MediaCapability { get; private set; } = "initializing";
    public string AppStatus { get; private set; } = "等待采集";
    public IntPtr MessageWindowHandle => messageHwnd;

    /// <summary>Retained for source compatibility; headless HWND_MESSAGE pump is always active.</summary>
    public void AttachWindow(IntPtr hwnd) { }

    static bool TryGetMonitorBounds(IntPtr hwnd, out Rect bounds)
    {
        var monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
        if (monitor == IntPtr.Zero)
        {
            bounds = default;
            return false;
        }
        var info = new MONITORINFO { cbSize = (uint)Marshal.SizeOf<MONITORINFO>() };
        if (!GetMonitorInfoW(monitor, ref info))
        {
            bounds = default;
            return false;
        }
        bounds = info.rcMonitor;
        return true;
    }

    static int? VisibleRank(IntPtr window)
    {
        int rank = 0;
        var visited = new HashSet<IntPtr>();
        for (var h = GetWindow(window, 3); h != IntPtr.Zero; h = GetWindow(h, 3))
        {
            if (!visited.Add(h) || visited.Count > 256) return null;
            if (IsWindowVisible(h) && !IsIconic(h) && DwmGetWindowAttribute(h, 14, out var cloaked, 4) == 0 && cloaked == 0) rank++;
        }
        return rank;
    }

    public DesktopSources(Action onChanged)
    {
        changed = onChanged;
        wndProc = WindowProc;
        callback = (_, _, _, _, _, _, _) => changed();
        NetworkChange.NetworkAddressChanged += NetworkChanged;
        pumpThread = new Thread(RunMessagePump)
        {
            IsBackground = true,
            Name = "StateOfMe.Win32MessagePump"
        };
        pumpThread.SetApartmentState(ApartmentState.STA);
        pumpThread.Start();
        pumpReady.Wait(TimeSpan.FromSeconds(3));
    }

    void RunMessagePump()
    {
        var hInstance = GetModuleHandleW(null);
        ushort atom = 0;
        try
        {
            var wc = new WNDCLASSEXW
            {
                cbSize = (uint)Marshal.SizeOf<WNDCLASSEXW>(),
                lpfnWndProc = Marshal.GetFunctionPointerForDelegate(wndProc),
                hInstance = hInstance,
                lpszClassName = windowClassName
            };
            atom = RegisterClassExW(ref wc);
            if (atom != 0)
            {
                messageHwnd = CreateWindowExW(
                    0, windowClassName, "StateOfMeMessageWindow", 0,
                    0, 0, 0, 0, HWND_MESSAGE, IntPtr.Zero, hInstance, IntPtr.Zero);
            }
            if (messageHwnd != IntPtr.Zero)
            {
                foreach (var guidValue in new[] { GuidConsoleDisplayState, GuidAcDcPowerSource, GuidBatteryPercentageRemaining })
                {
                    var guid = guidValue;
                    var handle = RegisterPowerSettingNotification(messageHwnd, ref guid, 0);
                    if (handle != IntPtr.Zero)
                        powerHandles.Add(handle);
                }
            }
            hook = SetWinEventHook(3, 3, IntPtr.Zero, callback, 0, 0, 0);
            SystemEvents.SessionSwitch += Session;
            SystemEvents.PowerModeChanged += Power;
        }
        finally
        {
            pumpReady.Set();
        }

        if (messageHwnd == IntPtr.Zero)
            return;

        while (GetMessageW(out var msg, IntPtr.Zero, 0, 0) > 0)
        {
            TranslateMessage(ref msg);
            DispatchMessageW(ref msg);
        }

        SystemEvents.SessionSwitch -= Session;
        SystemEvents.PowerModeChanged -= Power;
        if (hook != IntPtr.Zero)
        {
            UnhookWinEvent(hook);
            hook = IntPtr.Zero;
        }
        foreach (var h in powerHandles)
            UnregisterPowerSettingNotification(h);
        powerHandles.Clear();
        if (messageHwnd != IntPtr.Zero)
        {
            DestroyWindow(messageHwnd);
            messageHwnd = IntPtr.Zero;
        }
        if (atom != 0)
            UnregisterClassW(windowClassName, hInstance);
    }

    IntPtr WindowProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam)
    {
        if (msg == WM_APP_QUIT_PUMP)
        {
            PostQuitMessage(0);
            return IntPtr.Zero;
        }
        if (msg == WM_POWERBROADCAST && wParam.ToInt64() == PBT_POWERSETTINGCHANGE && lParam != IntPtr.Zero)
        {
            var guid = Marshal.PtrToStructure<Guid>(lParam);
            if (guid == GuidConsoleDisplayState)
                screenOnState = Marshal.ReadInt32(lParam, 20) != 0 ? 1 : 0;
            Interlocked.Exchange(ref contextAt, -60000);
            try { changed(); } catch { }
        }
        return DefWindowProcW(hwnd, msg, wParam, lParam);
    }

    void Session(object sender, SessionSwitchEventArgs e)
    {
        if (e.Reason == SessionSwitchReason.SessionLock)
            locked = true;
        if (e.Reason == SessionSwitchReason.SessionUnlock)
            locked = false;
        changed();
    }

    void Power(object sender, PowerModeChangedEventArgs e)
    {
        Interlocked.Exchange(ref contextAt, -60000);
        changed();
    }

    void NetworkChanged(object? sender, EventArgs e)
    {
        Interlocked.Exchange(ref contextAt, -60000);
        changed();
    }

    public async Task Initialize()
    {
        try
        {
            manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
            manager.SessionsChanged += Sessions;
            RefreshSessions();
            MediaCapability = "available";
        }
        catch { MediaCapability = "unavailable"; }
    }

    void Sessions(GlobalSystemMediaTransportControlsSessionManager sender, SessionsChangedEventArgs args)
    {
        RefreshSessions();
        changed();
    }

    void RefreshSessions()
    {
        lock (subscribed)
        {
            foreach (var s in subscribed)
            {
                s.PlaybackInfoChanged -= Playback;
                s.MediaPropertiesChanged -= Properties;
                s.TimelinePropertiesChanged -= Timeline;
            }
            subscribed.Clear();
            mediaCache.Clear();
            if (manager == null || disposed)
                return;
            foreach (var s in manager.GetSessions())
            {
                subscribed.Add(s);
                s.PlaybackInfoChanged += Playback;
                s.MediaPropertiesChanged += Properties;
                s.TimelinePropertiesChanged += Timeline;
            }
        }
    }

    void Playback(GlobalSystemMediaTransportControlsSession s, PlaybackInfoChangedEventArgs e) => changed();

    void Properties(GlobalSystemMediaTransportControlsSession s, MediaPropertiesChangedEventArgs e)
    {
        lock (subscribed)
            mediaCache.Remove(s);
        changed();
    }

    void Timeline(GlobalSystemMediaTransportControlsSession s, TimelinePropertiesChangedEventArgs e) => changed();

    public void Invalidate()
    {
        Interlocked.Exchange(ref contextAt, -60000);
    }

    public string[] Players()
    {
        lock (subscribed)
            return subscribed.Select(s => s.SourceAppUserModelId).Distinct().ToArray();
    }

    public static string PlayerLabel(string id)
    {
        try
        {
            var name = Windows.ApplicationModel.AppInfo.GetFromAppUserModelId(id)?.DisplayInfo?.DisplayName;
            if (!string.IsNullOrWhiteSpace(name)) return name;
        }
        catch { }
        return id;
    }

    public static List<(string Id, string Label)> Applications()
    {
        var found = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var p in Process.GetProcesses())
            using (p)
            {
                try
                {
                    if (p.MainWindowHandle == IntPtr.Zero)
                        continue;
                    var id = p.ProcessName;
                    var label = p.MainModule?.FileVersionInfo.FileDescription;
                    found[id] = string.IsNullOrWhiteSpace(label) ? id : label;
                }
                catch { }
            }
        return found.OrderBy(x => x.Value).Select(x => (x.Key, x.Value)).ToList();
    }

    public JsonObject Collect(Settings cfg)
    {
        var result = new JsonObject();
        var now = Environment.TickCount64;
        var input = new LastInput { size = (uint)Marshal.SizeOf<LastInput>() };
        long? idle = GetLastInputInfo(ref input) ? unchecked((uint)Environment.TickCount - input.tick) : null;
        var desktop = OpenInputDesktop(0, false, 0x100);
        bool? secured = desktop == IntPtr.Zero ? null : !SwitchDesktop(desktop);
        if (desktop != IntPtr.Zero)
            CloseDesktop(desktop);
        bool? screenOn = screenOnState switch { 1 => true, 0 => false, _ => null };
        bool isLocked = locked || secured == true;
        bool active = !isLocked && secured == false && screenOn != false && idle.HasValue && idle < cfg.IdleMinutes * 60000L;
        string id = "", label = "";
        var hwnd = GetForegroundWindow();
        AppStatus = cfg.AppMode == "off" ? "应用采集已关闭" : isLocked ? "已锁屏，隐藏前台应用" : secured != false ? "无法确认桌面可访问状态" : screenOn == false ? "屏幕已关闭，隐藏前台应用" : "未取得前台窗口";
        if (!isLocked && secured == false && screenOn != false && cfg.AppMode != "off")
            try
            {
                GetWindowThreadProcessId(hwnd, out var pid);
                using var p = Process.GetProcessById((int)pid);
                id = p.ProcessName;
                if (!cfg.Permitted(id))
                {
                    AppStatus = cfg.AppMode == "blacklist" ? "前台应用被黑名单隐藏" : "前台应用未加入白名单";
                    id = "";
                }
                else
                {
                    label = id;
                    try { label = id == current ? currentLabel : p.MainModule?.FileVersionInfo.FileDescription ?? id; } catch { }
                    AppStatus = "前台应用已采集";
                }
            }
            catch { id = ""; AppStatus = "前台进程暂不可读取"; }
        if (id != current)
        {
            current = id;
            currentLabel = label;
            appSince = now;
        }
        if (id != "")
        {
            result["app"] = id;
            if (cfg.AppAliases.TryGetValue(id, out var alias) && !string.IsNullOrWhiteSpace(alias))
                label = alias;
            result["app_details"] = new JsonObject { ["label"] = label.Length > 120 ? label[..120] : label, ["active_for_ms"] = Math.Min(3600000, now - appSince) };
            var details = (JsonObject)result["app_details"]!;
            details["foreground"] = true;
            details["input_idle"] = idle.HasValue ? (bool?)(idle >= cfg.IdleMinutes * 60000L) : null;
            details["z_order"] = VisibleRank(hwnd);
            details["always_on_top"] = (GetWindowLongPtr(hwnd, -20).ToInt64() & 8) != 0;
            details["maximized"] = IsZoomed(hwnd);
            if (GetWindowRect(hwnd, out var rect) && TryGetMonitorBounds(hwnd, out var bounds))
                details["fullscreen"] = rect.Left <= bounds.Left && rect.Top <= bounds.Top && rect.Right >= bounds.Right && rect.Bottom >= bounds.Bottom;
        }
        if (cfg.Presence)
            result["presence"] = new JsonObject { ["state"] = isLocked ? "locked" : idle == null || secured == null ? "unknown" : active ? "active" : "idle", ["idle_seconds"] = idle / 1000 };
        if (cfg.ManualUntil > DateTimeOffset.UtcNow.ToUnixTimeSeconds() && !string.IsNullOrWhiteSpace(cfg.ManualText))
            result["manual_status"] = new JsonObject { ["text"] = cfg.ManualText, ["expires_at"] = cfg.ManualUntil };
        if (cfg.Device)
        {
            bool hasPower = GetSystemPowerStatus(out var nativePower);
            bool? battery = !hasPower || nativePower.flags == 255 ? null : (nativePower.flags & 128) == 0;
            int? batteryPercent = battery == true && nativePower.percent <= 100 ? (int?)nativePower.percent : null;
            bool? charging = battery == true ? (bool?)((nativePower.flags & 8) != 0) : null;
            bool? acConnected = !hasPower || nativePower.ac == 255 ? null : (bool?)(nativePower.ac == 1);
            bool? powerSave = hasPower ? (bool?)(nativePower.saver == 1) : null;
            result["device_state"] = new JsonObject
            {
                ["screen_on"] = screenOn,
                ["power_save"] = powerSave,
                ["locked"] = locked ? true : secured,
                ["battery_present"] = battery,
                ["battery_percent"] = batteryPercent,
                ["charging"] = charging,
                ["ac_connected"] = acConnected
            };
        }
        var lastCtxAt = Interlocked.Read(ref contextAt);
        if (now - lastCtxAt >= 20000)
        {
            var nextContext = new JsonObject();
            Interlocked.Exchange(ref contextAt, now);
            if (cfg.Network)
                try
                {
                    var adapters = NetworkInterface.GetAllNetworkInterfaces().Where(a => a.OperationalStatus == OperationalStatus.Up && a.NetworkInterfaceType != NetworkInterfaceType.Loopback).ToArray();
                    var types = adapters.Select(a => a.NetworkInterfaceType switch { NetworkInterfaceType.Wireless80211 => "wifi", NetworkInterfaceType.Ethernet => "ethernet", NetworkInterfaceType.Ppp or NetworkInterfaceType.Tunnel => "vpn", _ => "other" }).Distinct().ToArray();
                    var profile = Windows.Networking.Connectivity.NetworkInformation.GetInternetConnectionProfile();
                    nextContext["network"] = new JsonObject { ["metered"] = profile == null ? null : (bool?)(profile.GetConnectionCost().NetworkCostType is Windows.Networking.Connectivity.NetworkCostType.Fixed or Windows.Networking.Connectivity.NetworkCostType.Variable), ["validated"] = profile == null ? null : (bool?)(profile.GetNetworkConnectivityLevel() == Windows.Networking.Connectivity.NetworkConnectivityLevel.InternetAccess), ["connected"] = NetworkInterface.GetIsNetworkAvailable(), ["transports"] = new JsonArray(types.Select(x => (JsonNode?)JsonValue.Create(x)).ToArray()) };
                }
                catch { }
            if (cfg.Audio)
                try
                {
                    using var e = new MMDeviceEnumerator();
                    using var d = e.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
                    var form = Convert.ToInt32(d.Properties[PropertyKeys.PKEY_AudioEndpoint_FormFactor].Value);
                    var activeSessions = 0;
                    var sessions = d.AudioSessionManager.Sessions;
                    for (int n = 0; n < sessions.Count; n++)
                    {
                        using var session = sessions[n];
                        if (session.State == NAudio.CoreAudioApi.Interfaces.AudioSessionState.AudioSessionStateActive) activeSessions++;
                    }
                    nextContext["audio"] = new JsonObject { ["default_output_form"] = form switch { 1 => "speaker", 3 => "headphones", 5 => "headset", 2 => "line", 8 or 9 => "digital", _ => "other" }, ["active_output_sessions"] = Math.Min(activeSessions, 4096), ["music_volume_percent"] = (int)(d.AudioEndpointVolume.MasterVolumeLevelScalar * 100), ["media_muted"] = d.AudioEndpointVolume.Mute, ["connected_output_types"] = new JsonArray(form switch { 1 => "speaker", 9 => "hdmi", _ => "other" }) };
                }
                catch { }
            if (cfg.Resources)
                try
                {
                    var m = new Memory { size = (uint)Marshal.SizeOf<Memory>() };
                    if (GlobalMemoryStatusEx(ref m))
                    {
                        var r = new JsonObject { ["available_memory_mib"] = (long)(m.available / 1048576), ["total_memory_mib"] = (long)(m.total / 1048576), ["low_memory"] = m.load >= 90 };
                        if (now - storageAt >= 300000)
                        {
                            var disk = new DriveInfo(Path.GetPathRoot(Environment.SystemDirectory)!);
                            storageFree = disk.AvailableFreeSpace / 1048576;
                            storageTotal = disk.TotalSize / 1048576;
                            storageAt = now;
                        }
                        r["available_storage_mib"] = storageFree;
                        r["total_storage_mib"] = storageTotal;
                        if (GetSystemTimes(out var i, out var k, out var u))
                        {
                            var total = k - lastKernel + u - lastUser;
                            if (lastKernel != 0 && total > 0)
                                r["cpu_percent"] = Math.Clamp(100.0 * (total - (i - lastIdle)) / total, 0, 100);
                            lastIdle = i;
                            lastKernel = k;
                            lastUser = u;
                        }
                        nextContext["resources"] = r;
                    }
                }
                catch { }
            context = nextContext;
        }
        foreach (var (key, enabled) in new[] { ("network", cfg.Network), ("audio", cfg.Audio), ("resources", cfg.Resources) })
            if (enabled && context[key] != null)
                result[key] = context[key]!.DeepClone();
        if (cfg.Display)
        {
            var display = new JsonObject { ["monitor_count"] = GetSystemMetrics(SM_CMONITORS), ["remote_session"] = GetSystemMetrics(SM_REMOTESESSION) != 0 };
            if (GetWindowRect(hwnd, out var r) && TryGetMonitorBounds(hwnd, out var b))
                display["fullscreen"] = r.Left <= b.Left && r.Top <= b.Top && r.Right >= b.Right && r.Bottom >= b.Bottom;
            result["display"] = display;
        }
        return result;
    }

    public async Task<JsonObject?> Music(Settings cfg)
    {
        if (!cfg.Music)
            return null;
        GlobalSystemMediaTransportControlsSession[] sessions;
        lock (subscribed)
            sessions = subscribed.ToArray();
        foreach (var s in sessions.OrderByDescending(s => s.SourceAppUserModelId == cfg.PreferredPlayer).ThenByDescending(s => s.SourceAppUserModelId == manager?.GetCurrentSession()?.SourceAppUserModelId))
        {
            try
            {
                if (!cfg.Players.Contains(s.SourceAppUserModelId, StringComparer.OrdinalIgnoreCase))
                    continue;
                var playback = s.GetPlaybackInfo();
                if (playback.PlaybackStatus != GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing)
                    continue;
                GlobalSystemMediaTransportControlsSessionMediaProperties? meta;
                lock (subscribed)
                    mediaCache.TryGetValue(s, out meta);
                if (meta == null)
                {
                    meta = await s.TryGetMediaPropertiesAsync().AsTask().WaitAsync(TimeSpan.FromSeconds(3));
                    lock (subscribed)
                        mediaCache[s] = meta;
                }
                if (string.IsNullOrWhiteSpace(meta.Title))
                    continue;
                var timeline = s.GetTimelineProperties();
                double rate = playback.PlaybackRate ?? 1;
                long duration = (long)timeline.EndTime.TotalMilliseconds;
                long pos = (long)timeline.Position.TotalMilliseconds;
                var delta = (DateTimeOffset.UtcNow - timeline.LastUpdatedTime).TotalMilliseconds;
                if (delta >= 0 && timeline.LastUpdatedTime.Year > 2000)
                    pos += (long)(delta * rate);
                pos = Math.Clamp(pos, 0, duration > 0 ? duration : 604800000);
                static string Trim(string x) => x.Length > 200 ? x[..200] : x;
                return new JsonObject
                {
                    ["media_kind"] = playback.PlaybackType == Windows.Media.MediaPlaybackType.Music ? "music" : playback.PlaybackType == Windows.Media.MediaPlaybackType.Video ? "video" : "unknown",
                    ["position_known"] = duration > 0 && timeline.LastUpdatedTime.Year > 2000,
                    ["title"] = Trim(meta.Title),
                    ["artist"] = Trim(meta.Artist),
                    ["album"] = Trim(meta.AlbumTitle),
                    ["player"] = Trim(s.SourceAppUserModelId),
                    ["playing"] = true,
                    ["playback_status"] = "playing",
                    ["position_ms"] = pos,
                    ["duration_ms"] = Math.Clamp(duration, 0, 604800000),
                    ["playback_rate"] = Math.Clamp(rate, 0, 8),
                    ["track_id"] = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(meta.Title + "\n" + meta.Artist + "\n" + meta.AlbumTitle)))
                };
            }
            catch { }
        }
        return null;
    }

    public void Dispose()
    {
        if (disposed)
            return;
        disposed = true;
        NetworkChange.NetworkAddressChanged -= NetworkChanged;
        if (manager != null)
            manager.SessionsChanged -= Sessions;
        RefreshSessions();
        var hwnd = messageHwnd;
        if (hwnd != IntPtr.Zero)
            PostMessageW(hwnd, WM_APP_QUIT_PUMP, IntPtr.Zero, IntPtr.Zero);
        if (pumpThread.IsAlive && Thread.CurrentThread != pumpThread)
            pumpThread.Join(2000);
        pumpReady.Dispose();
    }
}
