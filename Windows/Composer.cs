// SPDX-License-Identifier: GPL-3.0-only
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Automation;
using System.Windows.Automation.Text;
using UI = System.Windows.Automation.AutomationElement;
using Rect = System.Windows.Rect;

namespace YaoVox;

internal static class Keyboard
{
    [StructLayout(LayoutKind.Explicit, Size=40)]
    struct Input
    {
        [FieldOffset(0)] public uint Type;
        [FieldOffset(8)] public ushort Key;
        [FieldOffset(10)] public ushort Scan;
        [FieldOffset(12)] public uint Flags;
    }
    [DllImport("user32")] static extern uint SendInput(uint n, Input[] events,int size);
    [DllImport("user32")] internal static extern nint GetForegroundWindow();
    [DllImport("user32")] internal static extern short GetAsyncKeyState(int vk);
    [DllImport("user32")] internal static extern uint GetWindowThreadProcessId(nint window,out int pid);
    public static bool Down(int k) => GetAsyncKeyState(k)<0;
    public static bool Free => !new[]{16,17,18,91,92}.Any(Down);
    public static bool External(nint window) => window!=0 && window==GetForegroundWindow() &&
        GetWindowThreadProcessId(window,out int pid)!=0 && pid!=Environment.ProcessId;
    static void Emit(nint window, Input[] events)
    {
        if (!Free || !External(window) || SendInput((uint)events.Length,events,40)!=events.Length)
            throw new InvalidOperationException();
    }
    public static void Chord(nint window,params ushort[] keys)
    {
        var events=keys.Select(k=>new Input{Type=1,Key=k}).Concat(keys.Reverse().Select(k=>new Input{Type=1,Key=k,Flags=2}));
        Emit(window,events.ToArray());
    }
    public static void Type(nint window,string text)
    {
        if (text.Length is <1 or >8192 || text!=Policy.OneLine(text)) throw new InvalidDataException();
        var events=new Input[2*text.Length];
        for (int i=0;i<text.Length;i++) {
            events[2*i]=new Input{Type=1,Scan=text[i],Flags=4};
            events[2*i+1]=new Input{Type=1,Scan=text[i],Flags=6};
        }
        Emit(window,events);
    }
}

internal sealed record Draft(nint Window,UI Field,string Text,int? Offset,string App)
{
    public bool Same(Draft? other) => other!=null && Window==other.Window && App==other.App &&
        Automation.Compare(Field,other.Field);
    public bool Unchanged(Draft? other) => Same(other) && Text==other!.Text && Offset==other.Offset;
}

internal static class Composer
{
    static readonly TreeWalker Tree=TreeWalker.ControlViewWalker;
    static bool Editable(UI field)
    {
        var c=field.Current;
        if (c.IsPassword || !c.IsEnabled || c.IsOffscreen || !c.IsKeyboardFocusable ||
            !(c.ControlType==ControlType.Edit || c.ControlType==ControlType.Document)) return false;
        if (Policy.IsSearch(c.Name+" "+c.AutomationId+" "+c.HelpText)) return false;
        if (field.TryGetCurrentPattern(ValuePattern.Pattern,out var v)) return !((ValuePattern)v).Current.IsReadOnly;
        if (!field.TryGetCurrentPattern(TextPattern.Pattern,out var t)) return false;
        return ((TextPattern)t).DocumentRange.GetAttributeValue(TextPattern.IsReadOnlyAttribute) is false;
    }
    static string? Value(UI field)
    {
        if (field.Current.IsPassword) return null;
        if (field.TryGetCurrentPattern(ValuePattern.Pattern,out var v)) return ((ValuePattern)v).Current.Value;
        if (field.TryGetCurrentPattern(TextPattern.Pattern,out var t))
            return ((TextPattern)t).DocumentRange.GetText(32769).TrimEnd('\r');
        return null;
    }
    static bool InWindow(UI field,nint window)
    {
        for (UI? node=field;node!=null;node=Tree.GetParent(node)) {
            if (node.Current.NativeWindowHandle==window) return true;
            if (node.Current.ControlType==ControlType.Window) return false;
        }
        return false;
    }
    public static Draft? Capture(nint window)
    {
        if (!Keyboard.External(window)) return null;
        var field=UI.FocusedElement;
        if (field==null || !Editable(field) || !InWindow(field,window)) return null;
        Keyboard.GetWindowThreadProcessId(window,out int pid);
        using var proc=Process.GetProcessById(pid);
        string app=proc.ProcessName;
        if (app.ToLowerInvariant() is "cmd" or "powershell" or "pwsh" or "windowsterminal" or "conhost" or "credentialuibroker" or "keepass" or "1password") return null;
        string? value=Value(field);
        if (value==null || value.Length>32768) return null;
        int? offset=null;
        if (field.TryGetCurrentPattern(TextPattern.Pattern,out var text)) {
            var tp=(TextPattern)text;
            var selections=tp.GetSelection();
            if (selections.Length!=1 || selections[0].GetText(1).Length!=0) return null;
            var prefix=tp.DocumentRange;
            prefix.MoveEndpointByRange(TextPatternRangeEndpoint.End,selections[0],TextPatternRangeEndpoint.Start);
            offset=prefix.GetText(32769).Length;
        }
        return Keyboard.External(window) ? new(window,field,value,offset,app) : null;
    }
    public static Draft? Insert(Draft saved,string value)
    {
        if (!saved.Unchanged(Capture(saved.Window))) return null;
        Keyboard.Type(saved.Window,value);
        for (int i=0;i<6;i++) {
            Thread.Sleep(60+i*40);
            var current=Capture(saved.Window);
            if (!saved.Same(current)) return null;
            if (Inserted(saved.Text,current!.Text,value,saved.Offset)) return current;
        }
        return null;
    }
    public static bool Inserted(string before,string after,string text,int? offset)
    {
        if (text.Length==0 || after.Length!=before.Length+text.Length) return false;
        if (offset is int index) return index>=0 && index<=before.Length && after==before.Insert(index,text);
        int start=0;
        while (start<before.Length && before[start]==after[start]) start++;
        for (int i=Math.Max(0,start-text.Length);i<=start;i++)
            if (after.AsSpan(i).StartsWith(text) && after.AsSpan(i+text.Length).SequenceEqual(before.AsSpan(i))) return true;
        return false;
    }
    public static Draft? Focus(nint window)
    {
        var current=Capture(window);
        if (current!=null || !Keyboard.External(window)) return current;
        var fields=new List<UI>();
        var stack=new Stack<UI>();
        stack.Push(UI.FromHandle(window));
        var watch=Stopwatch.StartNew();
        int count=0;
        while (stack.TryPop(out var node)) {
            if (++count>640 || watch.ElapsedMilliseconds>1400) return null;
            var type=node.Current.ControlType;
            if (type==ControlType.Edit || type==ControlType.Document) {
                if (Editable(node) && Policy.LooksLikeChat(node.Current.Name+" "+node.Current.AutomationId+" "+node.Current.HelpText)) {
                    fields.Add(node);
                    if (fields.Count>1) return null;
                    continue;
                }
                if (type==ControlType.Edit) continue;
            }
            if (type==ControlType.Text || type==ControlType.List || type==ControlType.Button ||
                type==ControlType.MenuBar || type==ControlType.ToolBar || type==ControlType.Tree) continue;
            for (var item=Tree.GetFirstChild(node);item!=null;item=Tree.GetNextSibling(item)) {
                if (stack.Count>640 || watch.ElapsedMilliseconds>1400) return null;
                stack.Push(item);
            }
        }
        if (fields.Count!=1 || !Keyboard.External(window)) return null;
        fields[0].SetFocus();
        Thread.Sleep(100);
        var draft=Capture(window);
        return draft!=null && Automation.Compare(draft.Field,fields[0]) ? draft : null;
    }
    static ActionKind Kind(UI node)
    {
        var title=node.Current.Name;
        var byName=Policy.Classify(title);
        var byId=Policy.Classify(node.Current.AutomationId);
        var byHelp=Policy.Classify(node.Current.HelpText);
        if (new[]{byName,byId,byHelp}.Contains(ActionKind.Stop)) return ActionKind.Stop;
        if (!string.IsNullOrWhiteSpace(title)) return byName;
        return byHelp!=ActionKind.Other ? byHelp : byId;
    }
    internal static List<(UI Button,ActionKind Kind)> Buttons(UI field)
    {
        var bounds=field.Current.BoundingRectangle;
        if (bounds.IsEmpty) throw new InvalidOperationException();
        bounds.Inflate(200,155);
        var result=new List<(UI,ActionKind)>();
        var cache=new CacheRequest { TreeScope=TreeScope.Element };
        cache.Add(UI.ControlTypeProperty);
        cache.Add(UI.IsOffscreenProperty);
        cache.Add(UI.BoundingRectangleProperty);
        var timer=Stopwatch.StartNew();
        int visited=0;
        UI child=field;
        for (int depth=0;depth<8;depth++) {
            var container=Tree.GetParent(child);
            if (container==null || Automation.Compare(container,UI.RootElement)) break;
            var stack=new Stack<UI>();
            stack.Push(container);
            while (stack.TryPop(out var node)) {
                for (var b=Tree.GetFirstChild(node,cache);b!=null;b=Tree.GetNextSibling(b,cache)) {
                    if (++visited>175 || timer.ElapsedMilliseconds>1600)
                        throw new TimeoutException($"Composer lookup depth={depth}, controls={visited}, ms={timer.ElapsedMilliseconds}");
                    var info=b.Cached;
                    if (info.IsOffscreen) continue;
                    var type=info.ControlType;
                    if (type==ControlType.Button && bounds.IntersectsWith(info.BoundingRectangle)) {
                        var action=Kind(b);
                        if (action!=ActionKind.Other) result.Add((b,action));
                    }
                    if ((type==ControlType.Group || type==ControlType.Pane || type==ControlType.ToolBar || type==ControlType.Custom)
                        && !Automation.Compare(b,child)) stack.Push(b);
                }
            }
            if (result.Count>0 || container.Current.ControlType==ControlType.Window || container.Current.ControlType==ControlType.Document) break;
            child=container;
        }
        return result;
    }
    public static string Submit(Draft saved,Shortcut fallback)
    {
        const string changed="输入框或草稿已变化，未发送";
        if (string.IsNullOrWhiteSpace(saved.Text) || !saved.Unchanged(Capture(saved.Window))) return changed;
        var field=saved.Field;
        var buttons=Buttons(field);
        var pick=Policy.Pick(buttons.Select(x=>x.Kind).ToArray());
        if (pick>=0) {
            var (target,kind)=buttons[pick];
            if (!target.Current.IsEnabled || target.Current.IsOffscreen ||
                !target.TryGetCurrentPattern(InvokePattern.Pattern,out var invoke)) return "按钮不可用，已保留草稿";
            if (!saved.Unchanged(Capture(saved.Window)) || Kind(target)!=kind || !Keyboard.External(saved.Window)) return changed;
            ((InvokePattern)invoke).Invoke();
        } else if (buttons.Count>0) return "正在生成或按钮不明确，已保留草稿";
        else {
            var hints=Policy.Hints(field.Current.HelpText);
            if (hints.Count>1 || hints.Count==0 && fallback==Shortcut.Auto) return "未识别到发送方式，请在设置里指定应用快捷键";
            var key=hints.Count==1 ? hints.Single() : fallback;
            if (!saved.Unchanged(Capture(saved.Window)) || Buttons(field).Count>0 || !saved.Unchanged(Capture(saved.Window))) return changed;
            if (key==Shortcut.ControlEnter) Keyboard.Chord(saved.Window,17,13);
            else if (key==Shortcut.Enter) Keyboard.Chord(saved.Window,13);
            else return "请检查备用发送键";
        }
        bool empty=false;
        foreach (int wait in new[]{75,100,160,250,400,520}) {
            Thread.Sleep(wait);
            if (!Keyboard.External(saved.Window) || !InWindow(field,saved.Window)) break;
            var value=Value(field);
            if (value==null || value!="" && value!=saved.Text) break;
            if (value=="" && empty) return "输入框已清空，请以会话记录为准";
            empty=value=="";
        }
        return "未确认发送，请查看会话。没有重试";
    }
}
