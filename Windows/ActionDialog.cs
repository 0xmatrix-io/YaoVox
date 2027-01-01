// SPDX-License-Identifier: GPL-3.0-only
using static YaoVox.PlanDialog;

namespace YaoVox;

internal sealed class ActionDialog : Form
{
    sealed record Option(string Label,BindingAction Value) {
        public override string ToString()=>Label;
    }
    sealed class Recorder : TextBox
    {
        public Step? Recorded { get; private set; }
        public Recorder() { ReadOnly=true;ShortcutsEnabled=false;Width=374;BackColor=Color.White;PlaceholderText="点击后按下快捷键，例如 Ctrl + K"; }
        public void ShowKey(Step? step) { Recorded=step;Text=step==null?"":StepName(step); }
        protected override bool ProcessCmdKey(ref Message msg,Keys keyData) {
            var key=keyData & Keys.KeyCode;
            if (key is Keys.ShiftKey or Keys.ControlKey or Keys.Menu or Keys.LWin or Keys.RWin) return true;
            List<ushort> keys=[];
            if((keyData&Keys.Control)!=0) keys.Add(17);
            if((keyData&Keys.Shift)!=0) keys.Add(16);
            if((keyData&Keys.Alt)!=0) keys.Add(18);
            keys.Add((ushort)key);
            var step=new Step(StepType.Shortcut,Keys:keys.ToArray());
            if(!step.Valid) { ShowKey(null);Text="该键不可录入，请使用其他快捷键";return true; }
            ShowKey(step);return true;
        }
        protected override void OnKeyDown(KeyEventArgs e) {
            // Some printable keys are delivered as input rather than command keys.
            var message=Message.Create(Handle,0x100,(nint)e.KeyValue,0);
            ProcessCmdKey(ref message,e.KeyData);
            e.SuppressKeyPress=true;
        }
    }
    readonly TabControl tabs=new(){Dock=DockStyle.Fill,Padding=new Point(13,6)};
    readonly ListBox common=new(){Width=432,Height=260,IntegralHeight=false,BorderStyle=BorderStyle.None};
    readonly ListBox sequence=new(){Width=430,Height=134,IntegralHeight=false};
    readonly Recorder shortcut=new(),stepKey=new();
    readonly List<Step> steps=[];
    readonly Label hint=new(){Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleLeft,AutoEllipsis=true};
    public BindingAction? Choice {get;private set;}
    static FlowLayoutPanel Line(params Control[] children) {
        var line=new FlowLayoutPanel{AutoSize=true,WrapContents=false,Margin=Padding.Empty};
        line.Controls.AddRange(children);
        return line;
    }
    FlowLayoutPanel Page(string name) {
        var page=new TabPage(name){BackColor=Color.White};
        var body=new FlowLayoutPanel{Dock=DockStyle.Fill,AutoScroll=true,FlowDirection=FlowDirection.TopDown,
            Padding=new Padding(12),WrapContents=false};
        page.Controls.Add(body);tabs.TabPages.Add(page);
        return body;
    }
    public ActionDialog(string name,Gesture gesture,string app,BindingAction? existing) {
        Text=$"{name}  ·  {Gestures[(int)gesture]}  /  {(app==""?"通用":app)}";
        AutoScaleMode=AutoScaleMode.Dpi;AutoScaleDimensions=new SizeF(96,96);
        Font=new Font("Microsoft YaHei UI",10);
        StartPosition=FormStartPosition.CenterParent;ShowInTaskbar=false;MinimizeBox=false;
        BackColor=Color.White;ClientSize=new Size(515,510);MinimumSize=new Size(510,530);
        var layout=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=1,RowCount=3,Padding=new Padding(15)};
        layout.RowStyles.Add(new(SizeType.Percent,100));layout.RowStyles.Add(new(SizeType.Absolute,41));layout.RowStyles.Add(new(SizeType.Absolute,54));
        Controls.Add(layout); layout.Controls.Add(tabs,0,0);layout.Controls.Add(hint,0,1);
        layout.Controls.Add(Line(ButtonFor(app==""?"还原此项":"沿用通用",()=>Finish(null)),
            ButtonFor("停用",()=>Finish(new(Command.Ignore))),ButtonFor("取消",Close),ButtonFor("应用动作",Apply,true)),0,2);
        var general=Page("常用动作");
        general.Controls.Add(common);
        foreach(var command in Enum.GetValues<Command>()) {
            if(command==Command.Ignore || command==Command.Native && gesture!=Gesture.Tap ||
               command==Command.Talk && (app!="" || gesture!=Gesture.Tap)) continue;
            var index=common.Items.Add(new Option(Policy.Actions[(int)command],new(command)));
            if(existing?.Steps==null && existing?.Command==command) common.SelectedIndex=index;
        }
        common.Items.Add(new Option("只聚焦输入框",new(Command.Ignore,[new(StepType.Focus)])));
        foreach(var shortcutKey in new[]{("复制",new ushort[]{17,67}),("粘贴",new ushort[]{17,86}),("撤销",new ushort[]{17,90}),("查找",new ushort[]{17,70})}) {
            var step=new Step(StepType.Shortcut,Keys:shortcutKey.Item2);
            common.Items.Add(new Option(shortcutKey.Item1+"   ·   "+StepName(step),new(Command.Ignore,[step])));
        }
        var record=Page("快捷键");
        record.Controls.Add(new Label{AutoSize=true,Text="仅在此处录入，不接受回车或系统保留组合键。"});
        record.Controls.Add(shortcut);
        record.Controls.Add(Line(ButtonFor("Tab",()=>shortcut.ShowKey(new(StepType.Shortcut,Keys:[9]))),
            ButtonFor("Esc",()=>shortcut.ShowKey(new(StepType.Shortcut,Keys:[27]))),
            ButtonFor("清除",()=>shortcut.ShowKey(null))));
        var macro=Page("组合动作");
        macro.Controls.Add(sequence);
        macro.Controls.Add(Line(ButtonFor("打开应用…",ChooseApp),ButtonFor("＋ 等待",()=>Add(new(StepType.Wait))),
            ButtonFor("＋ 聚焦",()=>Add(new(StepType.Focus))),ButtonFor("移除",Remove)));
        stepKey.Width=268;
        macro.Controls.Add(Line(stepKey,ButtonFor("＋ 快捷键",()=>{if(stepKey.Recorded is {} step) {Add(step);stepKey.ShowKey(null);}})));
        macro.Controls.Add(new Label{AutoSize=true,Text="最多 5 步，打开应用仅限第一步。发送需另按确认键。"});
        if(existing?.Steps is [Step {Type:StepType.Shortcut} s]) {shortcut.ShowKey(s);tabs.SelectedIndex=1;}
        else if(existing?.Steps is {} values) {steps.AddRange(values);RefreshSteps();tabs.SelectedIndex=2;}
        hint.Text="当前动作   ·   "+Describe(existing);
    }
    void ChooseApp() {
        using var picker=new OpenFileDialog{Title="选择要打开的本机应用",Filter="应用程序|*.exe",CheckFileExists=true};
        if(picker.ShowDialog(this)!=DialogResult.OK) return;
        var step=new Step(StepType.Open,picker.FileName);
        if(!step.Valid) {hint.Text="请选择本机的 .exe 程序";return;}
        if(steps.FirstOrDefault()?.Type==StepType.Open) steps[0]=step;
        else if(steps.Count<5) steps.Insert(0,step);
        else {hint.Text="请先移除一个步骤";return;}
        RefreshSteps();
    }
    void RefreshSteps() {
        sequence.Items.Clear();
        for(int i=0;i<steps.Count;i++) sequence.Items.Add($"{i+1}.   {StepName(steps[i])}");
        sequence.SelectedIndex=steps.Count-1;
        hint.Text=$"{steps.Count} / 5 步   ·   目标窗口变化时停止";
    }
    void Remove() {
        if(sequence.SelectedIndex<0)return;
        steps.RemoveAt(sequence.SelectedIndex);RefreshSteps();
    }
    void Add(Step step) {
        if(steps.Count==5) {hint.Text="最多 5 个步骤";return;}
        steps.Add(step);RefreshSteps();
    }
    void Apply() {
        BindingAction? selected=tabs.SelectedIndex switch {
            0=>(common.SelectedItem as Option)?.Value,
            1 when shortcut.Recorded is {} step=>new(Command.Ignore,[step]),
            2=>new(Command.Ignore,steps.ToArray()),
            _=>null
        };
        if(selected?.Valid!=true) {hint.Text="请先选择有效动作";return;}
        Finish(selected);
    }
    void Finish(BindingAction? choice) {Choice=choice;DialogResult=DialogResult.OK;}
}
