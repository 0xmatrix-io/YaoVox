// SPDX-License-Identifier: GPL-3.0-only
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Security.Cryptography;
using System.Text;

namespace YaoVox;

internal enum Command { Ignore, Talk, Center, Previous, Next, Up, Down, Tab, Escape, Native }
internal enum ActionKind { Other, Send, Stop, Steer }
internal enum Shortcut { Auto, Enter, ControlEnter }

internal sealed class Preferences
{
    public static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "YaoVox");
    private static readonly string FileName = Path.Combine(Root, "preferences.json");
    public string Device { get; set; } = "";
    public Dictionary<string, Command> Bindings { get; set; } = new();
    public KeyPlans Plans { get; set; } = new();
    public Dictionary<string, Shortcut> Fallback { get; set; } = new(StringComparer.OrdinalIgnoreCase);
    public bool Toggle { get; set; }
    public string Model { get; set; } = "";
    public string? Secret { get; set; }
    public bool Cloud { get; set; }
    public bool Smart { get; set; } = true;
    public int Seconds { get; set; }
    public DateTimeOffset Until { get; set; }
    public static Preferences Load()
    {
        if (!File.Exists(FileName)) return new();
        var prefs = JsonSerializer.Deserialize<Preferences>(File.ReadAllBytes(FileName)) ?? throw new InvalidDataException();
        if (prefs.Plans?.Devices == null || prefs.Bindings is null || prefs.Fallback is null || prefs.Seconds is < 0 or > 72000) throw new InvalidDataException();
        return prefs;
    }
    public void Save()
    {
        Directory.CreateDirectory(Root);
        File.WriteAllBytes(FileName + ".new", JsonSerializer.SerializeToUtf8Bytes(this));
        File.Move(FileName + ".new", FileName, true);
    }
    public void SetKey(string value)
    {
        if (value.Length is < 8 or > 1024 || value.Any(c => c < 33 || c > 126)) throw new InvalidDataException();
        Secret = Convert.ToBase64String(ProtectedData.Protect(Encoding.ASCII.GetBytes(value), null, DataProtectionScope.CurrentUser));
    }
    public string GetKey() => Encoding.ASCII.GetString(ProtectedData.Unprotect(Convert.FromBase64String(Secret!), null, DataProtectionScope.CurrentUser));

    // Reserve in whole seconds before any network write. Never refill on app start or key change.
    public bool Allowed(int seconds, DateTimeOffset now) =>
        Cloud && Secret != null && seconds > 0 && Seconds - seconds >= 600 && now.AddSeconds(seconds + 15) < Until;
    public bool Reserve(int seconds)
    {
        if (!Allowed(seconds, DateTimeOffset.UtcNow)) return false;
        Seconds -= seconds;
        Save();
        return true;
    }
}

internal static class Policy
{
    public static readonly string[] Actions = ["停用", "按住听写", "聚焦 / 确认发送", "上个窗口", "下个窗口", "向上", "向下", "Tab 联想", "Esc 返回", "交给系统"];
    public static Command Default(string code) => code switch {
        "c:207" or "k:116" => Command.Talk,
        "c:65" => Command.Center, "c:66" => Command.Up, "c:67" => Command.Down,
        "c:68" => Command.Previous, "c:69" => Command.Next, "c:70" => Command.Escape,
        "c:233" => Command.Tab,
        _ when code.StartsWith("k:") => Command.Native,
        _ => Command.Ignore
    };
    public static bool NativeSubmit(string key) => key is "k:13" or "k:32";
    public static ActionKind Classify(string? label)
    {
        if (string.IsNullOrWhiteSpace(label) || label.Length > 160) return ActionKind.Other;
        var text = Regex.Replace(label.ToLowerInvariant(), @"[\s_\-]", "");
        if (Regex.IsMatch(text, @"^(stop|interrupt|pause|abort|cancelgeneration|停止|中断|中斷|暂停|暫停|取消生成|终止|終止)")) return ActionKind.Stop;
        text = Regex.Replace(text, @"[（(](?:(?:ctrl|control)\+?)?(?:enter|return|回车|回車|↵)[)）]$", "");
        return text switch {
            "send" or "sendmessage" or "sendprompt" or "sendbutton" or "sendmessagebutton" or "chatsendbutton" or
            "composersubmitbutton" or "composersendbutton" or "sendchatmessage" or "sendpromptbutton" or
            "发送" or "傳送" or "送出" or "發送" or "发送消息" or "發送消息" or "发送信息" or "發送訊息" or "傳送訊息" or "发送提问" => ActionKind.Send,
            "steer" or "steernow" or "steerturn" or "插话" or "插話" or "立即插话" or "立即插話" => ActionKind.Steer,
            _ => ActionKind.Other
        };
    }
    public static int Pick(IReadOnlyList<ActionKind> kinds)
    {
        var wanted = kinds.Contains(ActionKind.Steer) ? ActionKind.Steer : ActionKind.Send;
        if (wanted == ActionKind.Send && kinds.Contains(ActionKind.Stop)) return -1;
        int index = -1;
        for (int i = 0; i < kinds.Count; i++)
            if (kinds[i] == wanted) { if (index != -1) return -1; index = i; }
        return index;
    }
    public static HashSet<Shortcut> Hints(string text)
    {
        var result = new HashSet<Shortcut>();
        foreach (var part in Regex.Split(text.ToLowerInvariant(), @"[，,。;；|｜/／\n]"))
        {
            if (Regex.IsMatch(part, @"shift|alt|win\+|换行|換行|new\s*line|取消|不要|don't|disable")) continue;
            string s = Regex.Replace(part, @"[\s+()（）]", "").Replace("control","ctrl");
            var m = Regex.Match(s, @"(?:(ctrl)?(?:enter|return|回车|回車|↵)(?:to|键|鍵)?(?:send|发送|傳送|發送|送出)|(?:send(?:message)?|发送|傳送|發送|送出)(?:with)?(ctrl)?(?:enter|return|回车|回車|↵))");
            if (m.Success) result.Add(m.Groups[1].Success || m.Groups[2].Success ? Shortcut.ControlEnter : Shortcut.Enter);
        }
        return result;
    }
    public static string OneLine(string text) => Regex.Replace(text, @"[\p{Cc}\p{Zl}\p{Zp}]+", " ").Trim();
    public static bool IsSearch(string text) =>
        Regex.IsMatch(text, "搜索|搜尋|查找|地址栏|網址|邮箱地址|密码|密碼|验证码|search|omnibox|address bar|password|verification code", RegexOptions.IgnoreCase);
    public static bool LooksLikeChat(string text) =>
        Regex.IsMatch(text, "消息|聊天|訊息|提问|提問|对话|协作|協作|回复|回覆|prompt|message|composer|chat|reply|ask |follow.up", RegexOptions.IgnoreCase);
}
