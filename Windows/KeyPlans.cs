// SPDX-License-Identifier: GPL-3.0-only
namespace YaoVox;

internal enum Gesture { Tap, Double, Hold }
internal enum StepType { Open, Wait, Focus, Shortcut }
internal sealed record Step(StepType Type, string Path = "", ushort[]? Keys = null)
{
    [System.Text.Json.Serialization.JsonIgnore]
    public bool Valid => Type switch {
        StepType.Open => !string.IsNullOrWhiteSpace(Path) && System.IO.Path.IsPathFullyQualified(Path) &&
            !Path.StartsWith(@"\\") && !Path.StartsWith("//") && Path.EndsWith(".exe",StringComparison.OrdinalIgnoreCase),
        StepType.Shortcut => Keys is { Length:>=1 and <=4 } &&
            Keys[..^1].All(k=>k is 16 or 17 or 18) && Keys[^1] is >=8 and <=254 and not (13 or 16 or 17 or 18 or 91 or 92 or 231),
        _ => Type is StepType.Wait or StepType.Focus
    };
}
internal sealed record BindingAction(Command Command, Step[]? Steps = null)
{
    [System.Text.Json.Serialization.JsonIgnore]
    public bool Valid => Enum.IsDefined(Command) && (Steps is null ||
        Command==Command.Ignore && Steps is {Length:>=1 and <=5} && Steps.All(x=>x is {Valid:true}) && Steps.Skip(1).All(x=>x.Type!=StepType.Open));
}
internal sealed record BindingSet(BindingAction Tap,BindingAction? Double,BindingAction? Hold)
{
    public bool Immediate => Double==null && Hold==null;
    public BindingAction? For(Gesture g)=>g switch {Gesture.Tap=>Tap,Gesture.Double=>Double,_=>Hold};
}
internal sealed class KeyPlans
{
    // Device -> process name (empty for common) -> trigger. Previous single bindings remain the base.
    public Dictionary<string,Dictionary<string,Dictionary<string,BindingAction>>> Devices {get;set;}=new();
    public static string Id(string app)=>app.ToLowerInvariant();
    public Dictionary<string,BindingAction>? Get(string device,string app)=>
        Devices.GetValueOrDefault(device)?.GetValueOrDefault(Id(app));
    public Dictionary<string,BindingAction> Ensure(string device,string app)
    {
        if (!Devices.TryGetValue(device,out var plans)) Devices[device]=plans=new();
        if (!plans.TryGetValue(Id(app),out var plan)) plans[Id(app)]=plan=new();
        return plan;
    }
    public static string Slot(string code,Gesture g)=>code+"/"+g;
    public BindingAction? Own(string device,string app,string code,Gesture g)=>Get(device,app)?.GetValueOrDefault(Slot(code,g));
    public BindingSet Map(string device,string app,string code,Command legacy)
    {
        if (Policy.NativeSubmit(code)) return new(new(Command.Native),null,null);
        BindingAction? Resolve(Gesture g) {
            var action=Own(device,app,code,g)??Own(device,"",code,g);
            return action?.Valid==true ? action : null;
        }
        var common=Own(device,"",code,Gesture.Tap);
        if (common?.Valid!=true) common=new(legacy);
        if (common.Command==Command.Talk || code=="c:207") return new(common,null,null);
        var tap=Resolve(Gesture.Tap)??common;
        BindingAction? Secondary(Gesture g) {
            var next=Resolve(g);
            if (next?.Steps==null && next?.Command is Command.Ignore or Command.Native or Command.Talk) return null;
            return next;
        }
        return tap.Command==Command.Talk ? new(tap,null,null) : new(tap,Secondary(Gesture.Double),Secondary(Gesture.Hold));
    }
}

// Called on the UI thread. Test and live input use separate instances and the same timing.
internal sealed class GestureQueue
{
    sealed class Press(BindingSet bindings,nint window,Action<Gesture,BindingAction> run) {
        public readonly BindingSet Map=bindings;
        public readonly nint Window=window;
        public readonly Action<Gesture,BindingAction> Run=run;
        public bool Released,Second,Consumed;
        public CancellationTokenSource Timer=new();
        public void Cancel(){Timer.Cancel();Timer.Dispose();}
    }
    readonly Dictionary<string,Press> presses=[];
    public void Reset() { foreach(var p in presses.Values) p.Cancel(); presses.Clear(); }
    public void Start(string code,BindingSet map,nint window,Action<Gesture,BindingAction> run)
    {
        var old=presses.GetValueOrDefault(code);
        if (old is {Released:false}) return;
        old?.Cancel();
        var press=new Press(map,window,run){Second=old!=null && old.Window==window && map==old.Map && map.Double!=null};
        presses[code]=press;
        if (map.Immediate) { press.Consumed=true;run(Gesture.Tap,map.Tap); }
        else if (map.Hold!=null) _=Wait(code,press,false);
    }
    async Task Wait(string code,Press p,bool tap)
    {
        var token=p.Timer.Token;
        try { await Task.Delay(tap ? 255 : 470,token); } catch(OperationCanceledException) { return; }
        if (token.IsCancellationRequested || presses.GetValueOrDefault(code)!=p) return;
        p.Consumed=true;
        if (tap) { presses.Remove(code);p.Cancel();p.Run(Gesture.Tap,p.Map.Tap); }
        else p.Run(Gesture.Hold,p.Map.Hold!);
    }
    public void Release(string code) {
        if (!presses.TryGetValue(code,out var p) || p.Released) return;
        p.Cancel();p.Released=true;
        if (p.Consumed) { presses.Remove(code);return; }
        if (p.Second) {presses.Remove(code);p.Run(Gesture.Double,p.Map.Double!);}
        else if(p.Map.Double!=null) {p.Timer=new();_=Wait(code,p,true);}
        else {presses.Remove(code);p.Run(Gesture.Tap,p.Map.Tap);}
    }
}
