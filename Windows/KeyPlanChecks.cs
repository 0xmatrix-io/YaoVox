// SPDX-License-Identifier: GPL-3.0-only
using System.Text.Json;

namespace YaoVox;

// Pure checks for the desktop self-test. No input is injected and no preferences are written.
internal static class KeyPlanChecks
{
    public static async Task Verify()
    {
        static void Check(bool ok,string name) {
            if(!ok) throw new InvalidOperationException("Key plans: "+name);
        }
        var prefs=JsonSerializer.Deserialize<Preferences>("""{"Bindings":{"pad/c:233":7}}""")!;
        var old=prefs.Bindings["pad/c:233"];
        const string key="c:233";
        BindingSet Map(string app)=>prefs.Plans.Map("pad",app,key,old);
        Check(Map("editor").Immediate && Map("editor").Tap.Command==Command.Tab,"old binding");
        var common=prefs.Plans.Ensure("pad","");
        var app=prefs.Plans.Ensure("pad","Editor");
        string tap=KeyPlans.Slot(key,Gesture.Tap), twice=KeyPlans.Slot(key,Gesture.Double), hold=KeyPlans.Slot(key,Gesture.Hold);
        common[twice]=new(Command.Escape);
        app[tap]=new(Command.Up);
        app[hold]=new(Command.Ignore,[new(StepType.Wait),new(StepType.Focus)]);
        Check(Map("EDITOR").Tap.Command==Command.Up && Map("editor").Double?.Command==Command.Escape,"inheritance");
        Check(Map("else").Tap.Command==old && Map("else").Hold==null,"foreground");
        Check(prefs.Plans.Map("pad2","editor",key,Command.Down).Immediate,"device isolation");
        app[twice]=new(Command.Ignore);
        Check(Map("editor").Double==null && Map("else").Double!=null,"local disable");
        app.Remove(twice);app.Remove(tap);
        Check(Map("editor").Tap.Command==old && Map("editor").Double!=null,"restore");
        common[KeyPlans.Slot("c:207",Gesture.Double)]=new(Command.Center);
        Check(prefs.Plans.Map("pad","editor","c:207",Command.Talk).Immediate,"immediate voice");
        foreach(string reserved in new[]{"k:13","k:32"}) {
            app[KeyPlans.Slot(reserved,Gesture.Tap)]=new(Command.Center);
            var m=prefs.Plans.Map("pad","editor",reserved,Command.Talk);
            Check(m.Immediate && m.Tap.Command==Command.Native,"reserved key");
        }
        Check(!new Step(StepType.Shortcut,Keys:[17,13]).Valid && new Step(StepType.Shortcut,Keys:[17,75]).Valid,"return guard");
        Check(!new BindingAction(Command.Ignore,Enumerable.Repeat(new Step(StepType.Focus),6).ToArray()).Valid,"sequence length");
        var saved=JsonSerializer.Serialize(prefs);
        prefs=JsonSerializer.Deserialize<Preferences>(saved)!;
        var map=Map("editor");
        Check(map.Hold?.Steps is [{Type:StepType.Wait},{Type:StepType.Focus}],"round trip");
        var queue=new GestureQueue();
        var events=new List<Gesture>();
        void Start(BindingSet m,nint window=1)=>queue.Start(key,m,window,(g,a)=>{
            Check(m.For(g)==a,"dispatch");events.Add(g);
        });
        void Up()=>queue.Release(key);
        Start(new(new(Command.Tab),null,null));Check(events.SequenceEqual([Gesture.Tap]),"immediate tap");
        Up();events.Clear();
        Start(map);Start(map);Up();Start(map);Up();
        await Task.Delay(335);
        Check(events.SequenceEqual([Gesture.Double]),"double");
        Start(map);await Task.Delay(565);Up();
        Check(events.SequenceEqual([Gesture.Double,Gesture.Hold]),"hold suppresses tap");
        Start(map);Up();await Task.Delay(335);
        Check(events.SequenceEqual([Gesture.Double,Gesture.Hold,Gesture.Tap]),"delayed single");
        Start(map);Up();Start(map,2);Up();queue.Reset();await Task.Delay(330);
        Check(events.Count==3,"changed window and cancellation");
    }
}
