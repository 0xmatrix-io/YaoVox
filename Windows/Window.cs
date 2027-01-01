// SPDX-License-Identifier: GPL-3.0-only
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace YaoVox;

internal sealed class Window : Form
{
    [DllImport("user32")] static extern bool RegisterHotKey(nint h,int id,uint modifiers,uint vk);
    [DllImport("user32")] static extern bool UnregisterHotKey(nint h,int id);
    readonly Preferences prefs;
    readonly Color ink=Color.FromArgb(23,42,52), teal=Color.FromArgb(8,112,101);
    readonly Label status=new(), signal=new(), engine=new(), usage=new(), voice=new(), shortcuts=new();
    readonly ComboBox devices=Combo(360), actions=Combo(160), apps=Combo(230), backup=Combo(155);
    readonly TextBox result=new(){Multiline=true,ReadOnly=true,ScrollBars=ScrollBars.Vertical,BorderStyle=BorderStyle.FixedSingle,Width=606,Height=138,BackColor=Color.White};
    readonly CheckBox test=new(){Text="仅测试按键",AutoSize=true,Checked=true}, toggle=new(){Text="语音键按一次开始，再按结束",AutoSize=true};
    readonly Button link=new(){Text="连接小米话筒"}, download=new(){Text="下载 SenseVoice Small"};
    readonly NotifyIcon tray=new();
    readonly System.Windows.Forms.Timer timer=new(){Interval=100};
    readonly CancellationTokenSource lifetime=new();
    Remote? remote;
    Atvv? atvv;
    Recording? recording;
    Task<Draft?>? target;
    Draft? armed;
    long armedAt,began,lastPacket;
    bool busy,hot,refreshing,loading,closing,connecting,down,externalAudio;
    string? lastCode;
    public Window(Preferences preferences)
    {
        prefs=preferences;
        Text="YaoVox 遥声";
        Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        AutoScaleMode=AutoScaleMode.Dpi;
        AutoScaleDimensions=new SizeF(96,96);
        Font=new Font("Microsoft YaHei UI",10);
        ClientSize=new Size(692,638);
        MinimumSize=new Size(685,620);
        BackColor=Color.FromArgb(244,248,247);
        ForeColor=ink;
        StartPosition=FormStartPosition.CenterScreen;
        var headline=Label("遥声  /  YaoVox",18,true);
        headline.Location=new Point(25,18);
        var version=Label("WINDOWS     0.10.0     •     预览版",9);
        version.Location=new Point(440,31);
        var tabs=new TabControl{Location=new Point(24,78),Size=new Size(644,469),Anchor=AnchorStyles.Top|AnchorStyles.Left|AnchorStyles.Right|AnchorStyles.Bottom,Padding=new Point(20,7)};
        status.Location=new Point(24,561);
        status.Size=new Size(640,62);
        status.Anchor=AnchorStyles.Bottom|AnchorStyles.Left|AnchorStyles.Right;
        status.Font=new Font(Font,FontStyle.Bold);
        status.ForeColor=teal;
        Controls.AddRange([headline,version,tabs,status]);
        var main=Page(tabs,"听写");
        var keys=Page(tabs,"遥控器");
        var speech=Page(tabs,"语音模型");
        var send=Page(tabs,"发送设置");
        main.Controls.Add(Label("把光标放到输入框，按住说话，松开写入。",13,true));
        main.Controls.Add(Line(shortcuts));
        main.Controls.Add(Line(engine));
        main.Controls.Add(Row(Label("本次听写",11,true),Btn("复制",()=>{if (result.TextLength>0) { Clipboard.SetText(result.Text); Status("已复制听写文字"); }}),Btn("清空",()=>result.Clear())));
        main.Controls.Add(result);
        main.Controls.Add(Label("最小化后在托盘运行。关闭窗口会退出，听写结果不保存到磁盘。",9));

        keys.Controls.Add(Label("蓝牙按键",12,true));
        keys.Controls.Add(Row(devices,Btn("刷新",RefreshDevices),Btn("蓝牙设置",()=>Process.Start(new ProcessStartInfo("ms-settings:bluetooth"){UseShellExecute=true}))));
        keys.Controls.Add(Row(test,toggle));
        keys.Controls.Add(Line(signal,"选择接口后按键，在这里看信号。"));
        actions.Items.AddRange(Policy.Actions);
        actions.SelectedIndex=0;
        keys.Controls.Add(Row(actions,Btn("绑定刚才的键",Bind),Btn("还原此键",()=>SetBinding(null))));
        keys.Controls.Add(Label("测试时不执行遥声动作。Windows 仍会响应原按键，避免选择日常键盘。",9));
        keys.Controls.Add(Label("小米 RC001-MS 内置话筒",12,true));
        Style(link);
        keys.Controls.Add(Row(link,voice));
        keys.Controls.Add(Label("默认使用系统麦克风。小米话筒需单独连接，仅在本次运行启用。",9));
        voice.AutoSize=true;
        voice.Text="系统麦克风";
        toggle.Checked=prefs.Toggle;
        toggle.CheckedChanged+=(_,_)=>{prefs.Toggle=toggle.Checked; Save();};
        test.CheckedChanged+=(_,_)=>{Cancel();armed=null;Status(test.Checked?"遥控器测试模式":"已启用遥控器动作");};
        devices.SelectedIndexChanged+=(_,_)=>{if(!refreshing) SelectDevice();};
        link.Click+=async (_,_)=>await ConnectVoice();

        speech.Controls.Add(Label("本地听写",12,true));
        Style(download);
        download.Click+=async (_,_)=>await Download();
        speech.Controls.Add(Row(download,Btn("选择 .onnx 文件",Choose)));
        speech.Controls.Add(Label("约 240 MB。支持 SenseVoice ONNX，同目录需有 tokens.txt。",9));
        speech.Controls.Add(Label("豆包流式 2.5",12,true));
        var key=new TextBox{Width=228,UseSystemPasswordChar=true,MaxLength=1024,PlaceholderText=prefs.Secret==null?"豆包语音 API Key":"已加密保存，留空不改"};
        var cloud=new CheckBox{Text="用豆包",Checked=prefs.Cloud,AutoSize=true};
        var smart=new CheckBox{Text="智能整理",Checked=prefs.Smart,AutoSize=true};
        speech.Controls.Add(Row(Label("语音 API Key",9),key,cloud,smart));
        var minutes=new NumericUpDown{Minimum=0,Maximum=1200,Width=82};
        var expiry=new DateTimePicker{Format=DateTimePickerFormat.Short,Width=145,Value=DateTime.Today};
        speech.Controls.Add(Row(Label("首次分配（分钟）",9),minutes,Label("截止日零点",9),expiry));
        void BudgetLabel() {
            minutes.Enabled=expiry.Enabled=prefs.Until==default;
            usage.Text=prefs.Until==default ? "未分配云端时长，当前仅用本机" :
                $"本机估算剩余 {TimeSpan.FromSeconds(prefs.Seconds):hh\\:mm\\:ss} · 预留 10 分钟 · {prefs.Until.LocalDateTime:d} 停用";
        }
        speech.Controls.Add(Line(usage));
        BudgetLabel();
        speech.Controls.Add(Label("启用后录音发往火山引擎。额度不与 Mac 同步，请勿重复分配。",9));
        speech.Controls.Add(Label("本机计时无法保证零扣费。到期、额度不足或断网回退到已装的本地模型。",9));
        speech.Controls.Add(Row(Btn("保存语音设置",()=>{
            if (busy || recording!=null) return;
            if (cloud.Checked && (prefs.Secret==null && key.TextLength==0 ||
                prefs.Until==default && (minutes.Value<=10 || expiry.Value.Date<=DateTime.Today))) {
                Status("请填入 Key、实际可用时长（超过 10 分钟）和截止日期"); return;
            }
            if (key.TextLength>0) { prefs.SetKey(key.Text.Trim()); key.Clear(); key.PlaceholderText="已加密保存，留空不改"; }
            if (cloud.Checked && prefs.Until==default) {
                prefs.Seconds=(int)minutes.Value*60;
                prefs.Until=new DateTimeOffset(expiry.Value.Date);
            }
            prefs.Cloud=cloud.Checked; prefs.Smart=smart.Checked;
            Save(); BudgetLabel(); UpdateEngine();
        }),Btn("移除 Key",()=>{if(recording!=null||busy)return; prefs.Secret=null; prefs.Cloud=false; cloud.Checked=false;key.Clear();key.PlaceholderText="豆包语音 API Key";Save();UpdateEngine();})));
        tabs.SelectedIndexChanged+=(_,_)=>BudgetLabel();

        send.Controls.Add(Label("中键 / Ctrl + Alt + Enter",13,true));
        send.Controls.Add(Label("第一次聚焦对话框。听写写入已核对的草稿后，按一次确认发送。"));
        send.Controls.Add(Label("优先使用明确的发送或插话按钮，再看输入框的快捷键提示。"));
        send.Controls.Add(Label("无法判断时保留草稿。需要时可为指定应用设置备用键。"));
        send.Controls.Add(Label("备用发送键",12,true));
        backup.Items.AddRange(["仅自动识别","Enter","Ctrl + Enter"]);
        backup.SelectedIndex=0;
        apps.SelectedIndexChanged+=(_,_)=>backup.SelectedIndex=(int)prefs.Fallback.GetValueOrDefault(apps.Text);
        send.Controls.Add(Row(apps,backup,Btn("刷新应用",RefreshApps),Btn("保存",()=>{
            if (apps.SelectedItem is string app) { prefs.Fallback[app]=(Shortcut)backup.SelectedIndex; Save(); }
        })));
        send.Controls.Add(Label("按应用进程名生效。浏览器内所有网站共用此设置，建议仅自动识别。",9));
        send.Controls.Add(Label("若遥控器被识别为键盘，原回车由 Windows 处理。",9));
        send.Controls.Add(Label("可将独立媒体键绑定为中键。按键学习不拦截系统本身的快捷键。",9));
        tabs.SelectedIndexChanged+=(_,_)=>{if(tabs.SelectedIndex==3) RefreshApps();};
        UpdateEngine();
        Status("请在「语音模型」下载本地模型或配置豆包，在「遥控器」测试按键。");
    }
    Label Label(string text,int size=10,bool bold=false)=>new(){Text=text,AutoSize=true,MaximumSize=new Size(600,0),
        Font=new Font(Font.FontFamily,size,bold?FontStyle.Bold:FontStyle.Regular),ForeColor=bold?ink:Color.FromArgb(66,89,97),Margin=new Padding(3,6,3,5)};
    static Label Line(Label label,string text=""){label.Text=text;label.AutoSize=true;label.Margin=new Padding(3,6,3,6);return label;}
    static ComboBox Combo(int width)=>new(){Width=width,DropDownStyle=ComboBoxStyle.DropDownList};
    static FlowLayoutPanel Page(TabControl tabs,string name) {
        var tab=new TabPage(name){BackColor=Color.White};
        var panel=new FlowLayoutPanel{Dock=DockStyle.Fill,Padding=new Padding(10,12,5,8),FlowDirection=FlowDirection.TopDown,WrapContents=false,AutoScroll=true};
        tab.Controls.Add(panel);tabs.TabPages.Add(tab);return panel;
    }
    static FlowLayoutPanel Row(params Control[] children) {
        var row=new FlowLayoutPanel{AutoSize=true,WrapContents=false,Margin=new Padding(0,5,0,5)};
        row.Controls.AddRange(children);
        return row;
    }
    void Style(Button b) {
        b.FlatStyle=FlatStyle.Flat;b.FlatAppearance.BorderSize=0;b.BackColor=teal;b.ForeColor=Color.White;
        b.AutoSize=true;b.Padding=new Padding(5,2,5,2);b.MinimumSize=new Size(60,32);
    }
    Button Btn(string name,Action handler) {
        var b=new Button{Text=name};
        Style(b);
        b.Click+=(_,_)=>{try{handler();}catch{Status("未能完成操作，请检查设置");}};
        return b;
    }
    void Status(string message) => status.Text=message;
    void Save() {try {prefs.Save();Status("已保存到本机");}catch {Status("无法保存设置，请检查本机目录");}}
    void UpdateEngine() {
        string model=LocalSpeech.Find(prefs.Model)=="" ? "本地模型未安装":"SenseVoice Small 已就绪";
        engine.Text=(prefs.Allowed(1,DateTimeOffset.UtcNow) ? "豆包流式 2.5 · " : "本机听写 · ")+model;
    }
    void RefreshApps() {
        var names=new SortedSet<string>(prefs.Fallback.Keys);
        foreach(var proc in Process.GetProcesses()) {
            try { if(proc.MainWindowHandle!=0 && proc.Id!=Environment.ProcessId) names.Add(proc.ProcessName); }
            catch { } finally { proc.Dispose(); }
        }
        apps.Items.Clear();apps.Items.AddRange(names.ToArray());apps.SelectedIndex=-1;
    }
    void Choose() {
        if (busy || recording!=null || loading) return;
        using var picker=new OpenFileDialog{Title="选择可信来源的 SenseVoice 模型",Filter="SenseVoice ONNX|*.onnx"};
        if (picker.ShowDialog(this)!=DialogResult.OK) return;
        if (LocalSpeech.Find(picker.FileName)!=picker.FileName) { Status("模型同目录缺少 tokens.txt");return; }
        prefs.Model=picker.FileName;Save();UpdateEngine();
    }
    async Task Download() {
        if (busy || recording!=null || loading) return;
        loading=true;download.Enabled=false;
        try {
            Status("正在连接模型仓库…");
            await LocalSpeech.Install(new Progress<int>(n=>Status($"正在下载 · {n} MB")),lifetime.Token);
            prefs.Model="";Save();UpdateEngine();Status("模型校验通过，可以离线听写");
        } catch { Status("下载或校验失败，可手动选择模型"); }
        finally {download.Enabled=true;loading=false;}
    }
    void RefreshDevices() {
        refreshing=true;
        try {
            var all=Remote.List();
            devices.Items.Clear();devices.Items.Add("不接管设备");
            foreach (var d in all) devices.Items.Add(d);
            int chosen=all.FindIndex(d=>d.Id==prefs.Device);
            if (chosen<0 && prefs.Device=="" && all.Count(d=>d.Xiaomi)==1) chosen=all.FindIndex(d=>d.Xiaomi);
            devices.SelectedIndex=chosen+1;
        } finally {refreshing=false;}
        SelectDevice(false);
    }
    void SelectDevice(bool save=true) {
        Cancel(); lastCode=null; test.Checked=true; signal.Text="请先试按遥控器按键";
        var selected=devices.SelectedItem as Remote.Device;
        if (remote?.Select(selected)!=true) { Status("设备接口无法访问，请重新连接");return; }
        if (save){prefs.Device=selected?.Id??"";Save();}
    }
    string Binding(string code)=> (devices.SelectedItem as Remote.Device)?.Id+"/"+code;
    void Bind()=>SetBinding((Command)actions.SelectedIndex);
    void SetBinding(Command? action) {
        if (!test.Checked || lastCode==null) {Status("请先在测试模式按一次目标键");return;}
        if (Policy.NativeSubmit(lastCode)) {Status("系统回车或空格无法独占，请改用独立媒体键");return;}
        if(action!=null) prefs.Bindings[Binding(lastCode)]=action.Value;
        else prefs.Bindings.Remove(Binding(lastCode));
        Save();Signal(lastCode,true);
    }

    void Dispatch(Action a) {if (!closing && IsHandleCreated) try { BeginInvoke(()=>{if(!closing)a();}); } catch(InvalidOperationException){}}
    async Task ConnectVoice() {
        if(connecting || busy || recording!=null) return;
        if(atvv!=null){DisconnectVoice();return;}
        connecting=true;link.Enabled=false;voice.Text="正在连接…";
        atvv=new Atvv(Dispatch,()=>!test.Checked && Start(true), data=>{
            if(externalAudio && recording!=null) {lastPacket=Environment.TickCount64;recording.Append(data);}
        },()=>{if(externalAudio) _=Finish();},DisconnectVoice);
        try {
            await atvv.Connect().WaitAsync(TimeSpan.FromSeconds(15));
            if (atvv?.Ready==true) {
                link.Text="断开小米话筒";voice.Text="RC001-MS 已连接";
                Status("请关闭「仅测试按键」，按住小米语音键说话");
            }
        } catch {DisconnectVoice();Status("未接通小米话筒，请检查蓝牙配对或用系统麦克风");}
        finally {connecting=false;link.Enabled=true;}
    }
    void DisconnectVoice() {
        if(externalAudio) Cancel();
        atvv?.Dispose();atvv=null;link.Text="连接小米话筒";voice.Text="系统麦克风";
        Status("小米话筒已断开");
    }
    protected override void OnShown(EventArgs e) {
        base.OnShown(e);
        remote=new Remote(Handle);
        RefreshDevices();
        var talk=RegisterHotKey(Handle,1,0x4003,32);
        var center=RegisterHotKey(Handle,2,0x4003,13);
        shortcuts.Text=(talk?"Ctrl + Alt + Space  听写":"听写快捷键被占用")+"       "+(center?"Ctrl + Alt + Enter  中键":"确认快捷键被占用");
        tray.Icon=Icon;tray.Text=Text;
        tray.DoubleClick+=(_,_)=>Restore();
        tray.ContextMenuStrip=new ContextMenuStrip();
        tray.ContextMenuStrip.Items.Add("打开遥声",null,(_,_)=>Restore());
        tray.ContextMenuStrip.Items.Add("退出",null,(_,_)=>Close());
        tray.Visible=true;
        timer.Tick+=(_,_)=>Tick();timer.Start();
    }
    void Restore(){Show();WindowState=FormWindowState.Normal;Activate();}
    protected override void OnResize(EventArgs e) {
        base.OnResize(e);
        if (WindowState==FormWindowState.Minimized && tray.Visible) Hide();
    }
    protected override void OnFormClosing(FormClosingEventArgs e) {
        closing=true;timer.Stop();Cancel();atvv?.Dispose();lifetime.Cancel();
        remote?.Select(null);UnregisterHotKey(Handle,1);UnregisterHotKey(Handle,2);
        tray.Visible=false;tray.Dispose();timer.Dispose();base.OnFormClosing(e);
    }
    protected override void WndProc(ref Message m) {
        if (m.Msg==0xff && !closing) remote?.Read(m.LParam,Signal);
        if (m.Msg==0xfe && m.WParam==2 && remote?.Removed(m.LParam)==true) {
            Cancel();remote.Select(null);armed=null;Dispatch(()=>Status("遥控器已断开，请刷新设备"));
        }
        if (m.Msg==0x312 && !closing) {
            if (m.WParam==1 && recording==null) hot=Start(false);
            if (m.WParam==2) _=Center();
        }
        base.WndProc(ref m);
    }
    void Signal(string code,bool pressed) {
        var cmd=prefs.Bindings.GetValueOrDefault(Binding(code),Policy.Default(code));
        if (!Enum.IsDefined(cmd) || Policy.NativeSubmit(code)) cmd=Command.Native;
        signal.Text=$"{code}   ·   {Policy.Actions[(int)cmd]}   ·   {(pressed?"按下":"松开")}";
        if(pressed){lastCode=code;actions.SelectedIndex=(int)cmd;}
        if(test.Checked || busy) return;
        if(cmd==Command.Talk) {
            if (hot || atvv!=null || connecting) return;
            if (prefs.Toggle) {
                if(pressed) {if(recording==null)Start(false);else _=Finish();}
            } else if(pressed) down=Start(false);
            else if(down) {down=false;_=Finish();}
            return;
        }
        if(!pressed || recording!=null) return;
        if(cmd==Command.Center) { _=Center();return; }
        if(cmd is Command.Native or Command.Ignore) return;
        armed=null;
        ushort[] keys=cmd switch{
            Command.Previous=>[18,16,9],Command.Next=>[18,9],Command.Up=>[38],Command.Down=>[40],
            Command.Tab=>[9],Command.Escape=>[27],_=>[]
        };
        try {if(keys.Length>0)Keyboard.Chord(Keyboard.GetForegroundWindow(),keys);}catch{Status("请保持目标应用在前台");}
    }
    void Tick() {
        if (armed!=null && (armed.Window!=Keyboard.GetForegroundWindow() || Environment.TickCount64-armedAt>90000)) armed=null;
        if (recording==null) return;
        long age=Environment.TickCount64-began;
        if ((hot && !Keyboard.Down(32)) || recording.Full || age>=Recording.Limit*1000) { _=Finish();return; }
        if (externalAudio && Environment.TickCount64-lastPacket>4000) {
            Cancel();Status("遥控器音频中断，已停止，未写入");return;
        }
        Status($"正在听 · {(externalAudio?"小米话筒":"系统麦克风")} · {age/1000.0:F1} 秒");
    }
    void Cancel() {
        if(externalAudio) atvv?.CloseMic();
        externalAudio=hot=down=false;
        recording?.Dispose();recording=null;target=null;
    }
    bool Start(bool native) {
        if(recording!=null || busy || loading || closing) return false;
        armed=null;
        var window=Keyboard.GetForegroundWindow();
        target=Task.Run(()=>CaptureDraft(window));
        try {
            externalAudio=native;
            recording=new Recording(prefs,Dispatch);
            recording.Start(!native);
            began=lastPacket=Environment.TickCount64;
            Status("正在听…");
            return true;
        } catch {Cancel();Status("无法开始，请检查麦克风、模型和额度");return false;}
    }
    static Draft? CaptureDraft(nint window) {try{return Composer.Capture(window);}catch{return null;}}
    async Task Finish() {
        if (busy || recording is not {} job) return;
        busy=true;recording=null;hot=down=false;
        if (externalAudio) atvv?.CloseMic();
        externalAudio=false;
        var before=target;target=null;
        try {
            Status("正在识别…");
            var (text,engineName)=await job.Finish();
            if (closing) return;
            if (string.IsNullOrWhiteSpace(text)) { Status("没有识别到文字，未写入");return; }
            result.Text=text;
            string input=Policy.OneLine(text);
            Draft? draft=before!=null ? await before.WaitAsync(TimeSpan.FromSeconds(2)) : null;
            if(draft==null || closing || !await ReleaseModifiers()) {Status("文字留在听写页，请检查焦点或选区");return;}
            armed=await Task.Run(()=>Composer.Insert(draft,input));
            armedAt=Environment.TickCount64;
            Status(armed!=null?$"{engineName} · 已核对写入，可按中键确认发送":"未能核对完整写入，请检查输入框。不会重写");
        } catch {Status("听写或写入未完成，请检查结果、模型及麦克风");}
        finally {job.Dispose();busy=false;UpdateEngine();}
    }
    static async Task<bool> ReleaseModifiers() {
        for(int n=0;n<30;n++) {
            if(Keyboard.Free && !Keyboard.Down(13)) return true;
            await Task.Delay(40);
        }
        return false;
    }
    async Task Center() {
        if(busy || recording!=null) return;
        var hwnd=Keyboard.GetForegroundWindow();
        if(!Keyboard.External(hwnd)) return;
        busy=true;
        var saved=armed;armed=null;
        try {
            if(!await ReleaseModifiers() || closing) return;
            var draft=await Task.Run(()=>Composer.Focus(hwnd));
            if(draft==null) {Status("请手动定位聊天输入框");return;}
            if(saved==null || Environment.TickCount64-armedAt>90000 || !saved.Same(draft) ||
                string.IsNullOrWhiteSpace(draft.Text) || saved.Text.Length!=0 && !saved.Unchanged(draft)) {
                armed=draft;armedAt=Environment.TickCount64;
                Status(draft.Text.Length==0 ? "输入框已聚焦，请听写" : "请核对草稿，再按一次确认发送");
                return;
            }
            if (closing) return;
            var fallback=prefs.Fallback.GetValueOrDefault(draft.App);
            Status(await Task.Run(()=>Composer.Submit(draft,fallback)));
        } catch {Status("无法核实操作，请检查当前会话。未重试");}
        finally {busy=false;}
    }
}
