using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
namespace StateOfMe;

public sealed class AccountApiException : InvalidOperationException
{
    public int StatusCode { get; }

    public AccountApiException(int statusCode, string message) : base(message)
    {
        StatusCode = statusCode;
    }
}

/// <summary>Account capabilities never use the collector device credential.</summary>
public sealed class AccountApi
{
    readonly Settings settings;
    readonly Func<HttpMessageHandler> handlerFactory;
    public AccountApi(Settings settings, Func<HttpMessageHandler>? handlerFactory = null)
    {
        this.settings = settings;
        this.handlerFactory = handlerFactory ?? (() => new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false });
    }
    public static string NormalizeEndpoint(string value)
    {
        if (!Uri.TryCreate(value.Trim(), UriKind.Absolute, out var uri) || uri.Scheme != "https" || !string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment))
            throw new InvalidOperationException("请填写 HTTPS 服务地址，不要包含账号、查询参数或页面锚点。");
        return uri.AbsoluteUri.TrimEnd('/');
    }
    public static string ErrorMessage(HttpStatusCode status, string text)
    {
        var fallback = status == HttpStatusCode.UnprocessableEntity
            ? "请求参数格式不符合服务要求（HTTP 422），请检查输入。"
            : "服务请求失败（HTTP " + (int)status + "），请重试。";
        try
        {
            using var document = JsonDocument.Parse(text);
            if (document.RootElement.ValueKind != JsonValueKind.Object ||
                !document.RootElement.TryGetProperty("detail", out var detail)) return fallback;
            if (detail.ValueKind == JsonValueKind.String) return detail.GetString() ?? fallback;
            if (status != HttpStatusCode.UnprocessableEntity || detail.ValueKind != JsonValueKind.Array) return fallback;
            var messages = new List<string>();
            foreach (var error in detail.EnumerateArray().Take(8))
            {
                if (error.ValueKind != JsonValueKind.Object || !error.TryGetProperty("loc", out var location) ||
                    location.ValueKind != JsonValueKind.Array) continue;
                var parts = location.EnumerateArray().ToArray();
                if (parts.Length != 2 || parts[0].ValueKind != JsonValueKind.String ||
                    parts[0].GetString() != "body" || parts[1].ValueKind != JsonValueKind.String) continue;
                // Validation responses may include submitted passwords in `input`.
                // Display known field guidance only, never raw validation payloads.
                var message = parts[1].GetString() switch
                {
                    "name" => "账号名需为 3–32 个字符，只能使用英文字母、数字、下划线或短横线。",
                    "password" => "密码需为 10–128 个字符，请检查输入。",
                    "recovery" => "恢复码格式不正确，请检查是否复制完整。",
                    "label" => "设备名称需为 1–60 个字符。",
                    "enrollment_id" or "existing_token" or "client" or "platform" => "客户端连接参数不兼容，请检查客户端与服务端版本。",
                    _ => null
                };
                if (message != null && !messages.Contains(message)) messages.Add(message);
            }
            if (messages.Count > 0) return string.Join("\n", messages);
        }
        catch (JsonException) { }
        return fallback;
    }
    public async Task<JsonElement> Request(string endpoint, string path, object? body = null, bool authenticated = true)
    {
        endpoint = NormalizeEndpoint(endpoint);
        var token = settings.AccountSession;
        if (authenticated && (token.Length < 24 || settings.NativeEndpoint != endpoint))
            throw new InvalidOperationException("账号登录已过期，请重新登录；本机采集连接不受影响。");
        using var http = new HttpClient(handlerFactory()) { Timeout = TimeSpan.FromSeconds(15), MaxResponseContentBufferSize = 1048576 };
        using var request = new HttpRequestMessage(body == null ? HttpMethod.Get : HttpMethod.Post, endpoint + path);
        if (body != null) request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
        request.Headers.Add("X-SOM-CSRF", "1");
        if (authenticated)
        {
            request.Headers.Authorization = new("Bearer", token);
            request.Headers.Add("X-SOM-Account", settings.NativeAccount);
        }
        using var response = await http.SendAsync(request);
        var text = await response.Content.ReadAsStringAsync();
        if (!response.IsSuccessStatusCode)
        {
            if (response.StatusCode == HttpStatusCode.Unauthorized && authenticated && settings.AccountSession == token)
            { settings.ClearAccountSession(); settings.Save(); }
            if ((int)response.StatusCode >= 500)
                throw new HttpRequestException(ErrorMessage(response.StatusCode, text), null, response.StatusCode);
            throw new AccountApiException((int)response.StatusCode, ErrorMessage(response.StatusCode, text));
        }
        return JsonDocument.Parse(text).RootElement.Clone();
    }
}
