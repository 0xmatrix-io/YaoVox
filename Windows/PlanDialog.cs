// SPDX-License-Identifier: GPL-3.0-only
using System.Diagnostics;
using System.Text.Json;

namespace YaoVox;

internal sealed class PlanDialog : Form
{
    static readonly Dictionary<string,string> Standard=new() {
        ["c:65"]="确认键",["c:66"]="上键",["c:67"]="下键",["c:68"]="左键",["c:69"]="右键",
        ["c:70"]="返回键",["c:547"]="主页键",["c:64"]="菜单键",["c:233"]="音量加",
        ["c:234"]="音量减",["c:97"]="电视键",["c:48"]="电源键",["c:207"]="语音键"
    };
    internal static readonly string[] Gestures=["单击","双击","长按"];
    static readonly Color Accent=Color.FromArgb(7,105,92);
    readonly Preferences original,edit;
    readonly string device;
    readonly GestureQueue trials=new();
    readonly ListBox plans=new(){Dock=DockStyle.Fill,BorderStyle=BorderStyle.None,IntegralHeight=false,ItemHeight=32};
    readonly DataGridView table=new(){
        Dock=DockStyle.Fill,BorderStyle=BorderStyle.None,BackgroundColor=Color.White,GridColor=Color.FromArgb(232,237,235),
        ReadOnly=true,AllowUserToAddRows=false,AllowUserToDeleteRows=false,AllowUserToResizeRows=false,
        RowHeadersVisible=false,MultiSelect=false,SelectionMode=DataGridViewSelectionMode.CellSelect,
        AutoSizeColumnsMode=DataGridViewAutoSizeColumnsMode.Fill,ColumnHeadersHeight=38,
        EnableHeadersVisualStyles=false,CellBorderStyle=DataGridViewCellBorderStyle.SingleHorizontal
    };
    readonly Label note=new(){Dock=DockStyle.Fill,AutoEllipsis=true,TextAlign=ContentAlignment.MiddleLeft,ForeColor=Accent};
    readonly Button remove;
    readonly HashSet<string> codes=[];
    bool editing;
    string AppId=>plans.SelectedIndex>0 ? (string)plans.SelectedItem! : "";
    internal static BindingSet Resolve(Preferences prefs,string device,string app,string code) {
        var legacy=prefs.Bindings.GetValueOrDefault(device+"/"+code,Policy.Default(code));
        return prefs.Plans.Map(device,app,code,Enum.IsDefined(legacy)?legacy:Command.Native);
    }
    internal static string KeyName(ushort key)=>key switch {
        16=>"Shift",17=>"Ctrl",18=>"Alt",9=>"Tab",27=>"Esc",187=>"=",189=>"-",
        >=48 and <=57=>((char)key).ToString(),_=>((Keys)key).ToString()
    };
    internal static string StepName(Step s)=>s.Type switch {
        StepType.Open=>"打开 "+Path.GetFileNameWithoutExtension(s.Path),
        StepType.Focus=>"聚焦输入框",StepType.Wait=>"等待窗口就绪",
        _=>string.Join(" + ",s.Keys!.Select(KeyName))
    };
    internal static string Describe(BindingAction? a)=>a==null ? "—" :
        a.Steps is {} steps ? string.Join(" → ",steps.Select(StepName)) : Policy.Actions[(int)a.Command];
    internal static Button ButtonFor(string name,Action action,bool primary=false) {
        var b=new Button{Text=name,AutoSize=true,FlatStyle=FlatStyle.Flat,Height=36,Padding=new Padding(8,4,8,4),Cursor=Cursors.Hand,
            BackColor=primary?Accent:Color.FromArgb(232,242,239),ForeColor=primary?Color.White:Accent};
        b.FlatAppearance.BorderSize=0;
        b.Click+=(_,_)=>action();
        return b;
    }
    static string NameOf(string code)=>Standard.GetValueOrDefault(code)??code;
    public PlanDialog(Preferences prefs,Remote.Device selected,string? last)
    {
        original=prefs;device=selected.Id;
        edit=new Preferences {
            Plans=JsonSerializer.Deserialize<KeyPlans>(JsonSerializer.Serialize(prefs.Plans))!,
            Bindings=new(prefs.Bindings)
        };
        Text="键位方案  ·  YaoVox";
        AutoScaleMode=AutoScaleMode.Dpi;AutoScaleDimensions=new SizeF(96,96);
        Font=new Font("Microsoft YaHei UI",10);
        BackColor=Color.White;
        ForeColor=Color.FromArgb(25,43,51);
        StartPosition=FormStartPosition.CenterParent;ShowInTaskbar=false;MinimizeBox=false;
        MinimumSize=new Size(790,555);ClientSize=new Size(955,670);
        var root=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=2,RowCount=3,Padding=new Padding(16)};
        root.ColumnStyles.Add(new(SizeType.Absolute,185));root.ColumnStyles.Add(new(SizeType.Percent,100));
        root.RowStyles.Add(new(SizeType.Absolute,56));root.RowStyles.Add(new(SizeType.Percent,100));root.RowStyles.Add(new(SizeType.Absolute,58));
        Controls.Add(root);
        root.Controls.Add(new Label{Text="应用方案",Dock=DockStyle.Fill,Font=new Font(Font,FontStyle.Bold),TextAlign=ContentAlignment.MiddleLeft},0,0);
        root.Controls.Add(new Label{Text=selected.Name+"   ·   按遥控器试按，点击单元格编辑",Dock=DockStyle.Fill,AutoEllipsis=true,TextAlign=ContentAlignment.MiddleLeft},1,0);
        var side=new TableLayoutPanel{Dock=DockStyle.Fill,RowCount=3,ColumnCount=1,Padding=new Padding(0,8,10,0)};
        side.RowStyles.Add(new(SizeType.Percent,100));side.RowStyles.Add(new(SizeType.AutoSize));side.RowStyles.Add(new(SizeType.AutoSize));
        side.Controls.Add(plans,0,0);
        var add=ButtonFor("＋ 添加应用方案",AddPlan);add.Dock=DockStyle.Fill;
        remove=ButtonFor("移除当前方案",RemovePlan);remove.Dock=DockStyle.Fill;
        side.Controls.Add(add,0,1);side.Controls.Add(remove,0,2);
        root.Controls.Add(side,0,1);
        root.Controls.Add(table,1,1);
        var bottom=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=3,RowCount=1,Padding=new Padding(0,7,0,0)};
        bottom.ColumnStyles.Add(new(SizeType.Percent,100));bottom.ColumnStyles.Add(new(SizeType.AutoSize));bottom.ColumnStyles.Add(new(SizeType.AutoSize));
        bottom.Controls.Add(note,0,0);bottom.Controls.Add(ButtonFor("取消",Close),1,0);bottom.Controls.Add(ButtonFor("保存方案",Commit,true),2,0);
        root.Controls.Add(bottom,0,2);root.SetColumnSpan(bottom,2);
        table.RowTemplate.Height=36;
        table.DefaultCellStyle.SelectionBackColor=Color.FromArgb(219,241,233);
        table.DefaultCellStyle.SelectionForeColor=Accent;
        table.ColumnHeadersDefaultCellStyle.BackColor=Color.FromArgb(243,247,246);
        table.DefaultCellStyle.Padding=new Padding(6,0,2,0);
        foreach (var name in new[]{"按键","单击","双击","长按"}) {
            var column=new DataGridViewTextBoxColumn{HeaderText=name,FillWeight=name=="按键"?65:100,SortMode=DataGridViewColumnSortMode.NotSortable};
            table.Columns.Add(column);
        }
        if(selected.Xiaomi) codes.UnionWith(Standard.Keys);
        if(last!=null) codes.Add(last);
        foreach(var key in prefs.Bindings.Keys.Where(x=>x.StartsWith(device+"/"))) codes.Add(key[(device.Length+1)..]);
        if(edit.Plans.Devices.TryGetValue(device,out var data))
            foreach(var slot in data.Values.SelectMany(x=>x.Keys)) codes.Add(slot.Split('/')[0]);
        plans.SelectedIndexChanged+=(_,_)=>Reload();
        table.CellClick+=(_,e)=>EditCell(e.RowIndex,e.ColumnIndex);
        table.KeyDown+=(_,e)=>{if(e.KeyCode==Keys.F2 && table.CurrentCell is {} cell) EditCell(cell.RowIndex,cell.ColumnIndex);};
        RefreshPlans("");
    }
    void Commit() {
        var (savedBindings,savedPlans)=(original.Bindings,original.Plans);
        (original.Bindings,original.Plans)=(edit.Bindings,edit.Plans);
        try { original.Save(); }
        catch {
            note.Text="无法写入本机设置，请检查位置后重试";
            (original.Bindings,original.Plans)=(savedBindings,savedPlans);
            return;
        }
        DialogResult=DialogResult.OK;
    }
    void RefreshPlans(string app) {
        plans.Items.Clear();plans.Items.Add("通用");
        if(edit.Plans.Devices.TryGetValue(device,out var data))
            foreach(string name in data.Keys.Where(x=>x!="").Order()) plans.Items.Add(name);
        plans.SelectedIndex=app==""?0:plans.Items.IndexOf(app);
    }
    void AddPlan() {
        var menu=new ContextMenuStrip();
        var names=new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach(var proc in Process.GetProcesses()) {
            try { if(proc.MainWindowHandle!=0 && proc.Id!=Environment.ProcessId) names.Add(proc.ProcessName); }
            catch { } finally { proc.Dispose(); }
        }
        void Pick(string app) { if(string.IsNullOrWhiteSpace(app))return;edit.Plans.Ensure(device,app);RefreshPlans(KeyPlans.Id(app)); }
        menu.Items.Add("从文件选择应用…",null,(_,_)=>{
            using var file=new OpenFileDialog{Filter="应用程序|*.exe"};
            if(file.ShowDialog(this)==DialogResult.OK) Pick(Path.GetFileNameWithoutExtension(file.FileName));
        });
        menu.Items.Add(new ToolStripSeparator());
        foreach(var name in names) menu.Items.Add(name,null,(_,_)=>Pick(name));
        menu.Closed+=(_,_)=>BeginInvoke(()=>menu.Dispose());
        menu.Show(Cursor.Position);
    }
    void RemovePlan() {
        if(AppId=="") return;
        edit.Plans.Devices[device].Remove(AppId);
        RefreshPlans("");
    }
    void Reload() {
        ResetPreview();remove.Enabled=AppId!="";
        table.Rows.Clear();
        foreach(string code in codes) AddRow(code);
        note.Text=codes.Count==0 ? "按遥控器上的键，在这里添加。Windows 仍会响应原按键。" :
            "绿色圆点标出单独设置的动作。试按仅预览，系统原按键仍可能生效。";
    }
    DataGridViewRow AddRow(string code) {
        var row=table.Rows[table.Rows.Add(NameOf(code))];row.Tag=code;
        row.Cells[0].ToolTipText=code;
        Fill(row);
        return row;
    }
    void Fill(DataGridViewRow row) {
        var code=(string)row.Tag!;
        var map=Resolve(edit,device,AppId,code);
        foreach(var g in Enum.GetValues<Gesture>()) {
            var cell=row.Cells[(int)g+1];
            var own=edit.Plans.Own(device,AppId,code,g);
            bool custom=own!=null || AppId=="" && g==Gesture.Tap && edit.Bindings.ContainsKey(device+"/"+code);
            var choice=map.For(g);
            var label=choice?.Steps is {Length:>1} list ? $"组合 · {list.Length} 步" : Describe(choice);
            if (choice==null && own?.Command==Command.Ignore) label="停用";
            cell.Value=(custom?"●  ":"")+label;
            cell.Style.ForeColor=custom?Accent:choice==null?Color.Gray:ForeColor;
            cell.ToolTipText=Describe(choice)+(AppId!="" && !custom?"  ·  沿用通用":"");
        }
    }
    void EditCell(int index,int column) {
        if(index<0 || column<1 || editing) return;
        var row=table.Rows[index];
        var code=(string)row.Tag!;var g=(Gesture)(column-1);
        var common=Resolve(edit,device,"",code);
        if(Policy.NativeSubmit(code)) {note.Text="回车和空格由系统处理，无法独占";return;}
        if((code=="c:207" || common.Tap.Command==Command.Talk) && (AppId!="" || g!=Gesture.Tap)) {
            note.Text="语音键按下立即收音，请在通用方案中设置单击";return;
        }
        ResetPreview();editing=true;
        try {
            using var editor=new ActionDialog(NameOf(code),g,AppId,Resolve(edit,device,AppId,code).For(g));
            if(editor.ShowDialog(this)!=DialogResult.OK) return;
            var overrides=edit.Plans.Ensure(device,AppId);
            var slot=KeyPlans.Slot(code,g);
            if(AppId=="" && g==Gesture.Tap) edit.Bindings.Remove(device+"/"+code);
            if(editor.Choice is {} choice) overrides[slot]=choice;
            else overrides.Remove(slot);
            Fill(row);note.Text="更改将在保存方案后生效";
        } finally { editing=false; }
    }
    public void ResetPreview()=>trials.Reset();
    public void Preview(string code,bool pressed) {
        if(editing || IsDisposed || !Visible) return;
        if(!pressed) {trials.Release(code);return;}
        var row=codes.Add(code)?AddRow(code):table.Rows.Cast<DataGridViewRow>().First(r=>r.Tag as string==code);
        table.CurrentCell=row.Cells[0];
        var map=Resolve(edit,device,AppId,code);
        // Show unassigned gestures too, without dispatching anything.
        var probe=map.Tap.Command==Command.Talk || Policy.NativeSubmit(code) || code=="c:207" ? map :
            new BindingSet(map.Tap,new(Command.Ignore),new(Command.Ignore));
        trials.Start(code,probe,Handle,(gesture,binding)=>{
            table.CurrentCell=row.Cells[(int)gesture+1];
            note.Text=$"仅预览   ·   {NameOf(code)}   ·   {Gestures[(int)gesture]}   ·   {Describe(map.For(gesture))}";
        });
    }
}
