// SPDX-License-Identifier: GPL-3.0-only
using System.Diagnostics;

namespace YaoVox;

internal sealed partial class Window
{
    readonly GestureQueue gestures=new();
    PlanDialog? planDialog;
    nint pendingWindow;
    int operation;
    string? voiceKey;

    void ClearGestures() { gestures.Reset(); pendingWindow=0; }
    void OpenPlans()
    {
        if (devices.SelectedItem is not Remote.Device device) { Status("请先选择遥控器接口");return; }
        if(busy || recording!=null || connecting) { Status("请先结束当前操作");return; }
        armed=null;
        ClearGestures();
        using var sheet=new PlanDialog(prefs,device,lastCode);
        planDialog=sheet;
        try {
            if (sheet.ShowDialog(this)==DialogResult.OK) {
                Status(test.Checked?"方案已保存，关闭「仅测试按键」后启用":"方案已保存，已跟随前台应用");
                if(lastCode!=null) signal.Text=lastCode+"   ·   "+PlanDialog.Describe(PlanDialog.Resolve(prefs,device.Id,"",lastCode).Tap);
            }
        }
        finally { sheet.ResetPreview();planDialog=null;ClearGestures(); }
    }

    static string ForegroundName(nint window,bool full=false)
    {
        try {
            if (Keyboard.GetWindowThreadProcessId(window,out var pid)==0 || pid==Environment.ProcessId) return "";
            using var process=Process.GetProcessById(pid);
            return full ? process.MainModule?.FileName??"" : process.ProcessName;
        } catch { return ""; }
    }
    void Signal(string code,bool pressed)
    {
        if (devices.SelectedItem is not Remote.Device device) return;
        if (planDialog!=null) { planDialog.Preview(code,pressed);return; }
        if (!pressed) {
            gestures.Release(code);
            if (down && voiceKey==code) {down=false;voiceKey=null;_=Finish();}
            if (lastCode==code) signal.Text=signal.Text.Replace("按下","松开");
            return;
        }
        var hwnd=Keyboard.GetForegroundWindow();
        var app=test.Checked ? "" : ForegroundName(hwnd);
        var map=PlanDialog.Resolve(prefs,device.Id,app,code);
        var cmd=map.Tap.Command;
        lastCode=code;
        actions.SelectedIndex=(int)cmd;
        signal.Text=$"{code}   ·   {PlanDialog.Describe(map.Tap)}   ·   按下";
        if(test.Checked || busy) return;
        if(cmd==Command.Talk) {
            if (hot || atvv!=null || connecting) return;
            if (prefs.Toggle) { if(recording==null) Start(false);else _=Finish(); }
            else if (!down && Start(false)) {down=true;voiceKey=code;}
            return;
        }
        if(recording!=null || !Keyboard.External(hwnd)) return;
        if (pendingWindow!=hwnd) ClearGestures();
        pendingWindow=hwnd;
        gestures.Start(code,map,hwnd,(trigger,action)=>{
            if (closing || test.Checked || busy || planDialog!=null || recording!=null ||
                !ReferenceEquals(devices.SelectedItem,device) || !Keyboard.External(hwnd) || app!=ForegroundName(hwnd)) return;
            if (action.Steps is {} steps) { _=RunSequence(hwnd,steps);return; }
            if (action.Command==Command.Center) { _=Center();return; }
            if (action.Command is Command.Native or Command.Ignore) return;
            armed=null;
            ushort[] keys=action.Command switch {
                Command.Previous=>[18,16,9],Command.Next=>[18,9],Command.Up=>[38],Command.Down=>[40],
                Command.Tab=>[9],Command.Escape=>[27],_=>[]
            };
            try { if(keys.Length>0) Keyboard.Chord(hwnd,keys); }
            catch { Status("请保持目标应用在前台"); }
        });
    }

    async Task RunSequence(nint window,Step[] steps)
    {
        if (!new BindingAction(Command.Ignore,steps).Valid) return;
        ClearGestures();busy=true;armed=null;
        var ticket=++operation;
        bool Active()=>ticket==operation && !closing && !test.Checked && planDialog==null;
        void CheckWindow() {
            if (!Active() || !Keyboard.External(window)) throw new OperationCanceledException();
        }
        try {
            for(int i=0;i<steps.Length;i++) {
                CheckWindow();
                var step=steps[i];
                Status($"执行第 {i+1}/{steps.Length} 步 · {PlanDialog.StepName(step)}");
                switch(step.Type) {
                case StepType.Open:
                    if (!File.Exists(step.Path)) throw new FileNotFoundException();
                    using (var launched=Process.Start(new ProcessStartInfo(step.Path){UseShellExecute=false})) {
                        for (int n=0;n<50;n++) {
                            await Task.Delay(80,lifetime.Token);
                            var next=Keyboard.GetForegroundWindow();
                            if(!Active()) throw new OperationCanceledException();
                            if(Keyboard.External(next) && string.Equals(ForegroundName(next,true),step.Path,StringComparison.OrdinalIgnoreCase)) {
                                window=next;break;
                            }
                            if(next!=0 && next!=window || n==49) throw new OperationCanceledException();
                        }
                    }
                    break;
                case StepType.Wait:
                    for(int n=0;n<5;n++) {await Task.Delay(80,lifetime.Token);CheckWindow();}
                    break;
                case StepType.Focus:
                    var draft=await Task.Run(()=>Composer.Focus(window));
                    CheckWindow();
                    if(draft==null) { Status("找不到输入框，已停止组合动作");return; }
                    if(i==steps.Length-1) { armed=draft;armedAt=Environment.TickCount64; }
                    break;
                case StepType.Shortcut:
                    Keyboard.Chord(window,step.Keys!);
                    await Task.Delay(80,lifetime.Token);
                    break;
                }
            }
            if(Active()) Status(armed==null ? "已执行按键动作" : "已聚焦输入框，可按住语音键听写");
        } catch(OperationCanceledException) {if(!closing) Status("目标窗口变化或未就绪，已停止");}
        catch { if(!closing) Status("未能执行，请检查应用路径和快捷键"); }
        finally {busy=false;}
    }
}
