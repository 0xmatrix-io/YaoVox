// SPDX-License-Identifier: GPL-3.0-only
using System.Runtime.InteropServices;
using System.Text.Json;

namespace YaoVox;

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        if (args.SequenceEqual(["--self-test"])) {
            try { Verify();return 0; }
            catch(Exception e) {
                if (Environment.GetEnvironmentVariable("GITHUB_ACTIONS")=="true") File.WriteAllText("selftest.log",e.ToString());
                Console.Error.WriteLine(e);
                return 1;
            }
        }
        using var single=new Mutex(true,@"Local\YaoVox.Desktop",out var created);
        if (!created) {MessageBox.Show("遥声正在运行，请双击托盘图标。","YaoVox");return 0;}
        try {
            Application.Run(new Window(Preferences.Load()));
            return 0;
        } catch {
            MessageBox.Show("无法打开遥声，请检查本机设置文件和 Windows 版本。","YaoVox");
            return 1;
        }
    }
    // Only target a synthetic, local WinForms window on the CI desktop.
    static void VerifyButtons()
    {
        using var host=new Form { Text="Local composer fixture", ClientSize=new Size(460,160) };
        var input=new TextBox { Text="Local draft",AccessibleName="Chat message",Width=400,Left=16,Top=24 };
        var send=new Button { Text="Send message",Width=140,Left=16,Top=75 };
        var stop=new Button { Text="Stop generating",Width=140,Left=180,Top=75 };
        host.Controls.AddRange([input,send,stop]);
        int taps=0;
        send.Click+=(_,_)=>{taps++;input.Clear();};
        Exception? failure=null;
        async Task Run(bool blocked) {
            var handle=input.Handle;
            await Task.Run(()=>{
                var field=System.Windows.Automation.AutomationElement.FromHandle(handle);
                if (field.Current.ProcessId!=Environment.ProcessId) throw new InvalidOperationException("fixture");
                var controls=Composer.Buttons(field);
                int i=Policy.Pick(controls.Select(x=>x.Kind).ToArray());
                if (blocked) {
                    if (controls.Count!=2 || i!=-1) throw new InvalidOperationException($"stop guard: {controls.Count} / {i}");
                    return;
                }
                if (i<0 || controls[i].Button.Current.ProcessId!=Environment.ProcessId) throw new InvalidOperationException("send");
                ((System.Windows.Automation.InvokePattern)controls[i].Button.GetCurrentPattern(System.Windows.Automation.InvokePattern.Pattern)).Invoke();
            });
        }
        host.Shown+=async (_,_)=>{
            try {
                input.Focus();
                await Run(true);
                stop.Hide();
                await Run(false);
                for(int i=0;i<30 && taps==0;i++) await Task.Delay(20);
            } catch (Exception e) { failure=e; }
            finally { host.Close(); }
        };
        Application.Run(host);
        if (failure!=null) throw new InvalidOperationException("Local UI Automation",failure);
        if (taps!=1 || input.TextLength!=0) throw new InvalidOperationException("submit count");
    }
    static void Verify()
    {
        void Check(bool result,string name) { if (!result) throw new Exception(name); }
        Check(Environment.Is64BitProcess && OperatingSystem.IsWindowsVersionAtLeast(10,0,19041),"OS");
        Task.Run(KeyPlanChecks.Verify).GetAwaiter().GetResult();
        using var form=new Window(new Preferences());
        Check(form.Controls.Count>=4 && form.Icon!=null,"UI");
        if (Environment.GetEnvironmentVariable("GITHUB_ACTIONS")=="true") {
            var tabs=form.Controls.OfType<TabControl>().Single();
            form.Show();
            Application.DoEvents();
            foreach(TabPage tab in tabs.TabPages) {
                tabs.SelectedTab=tab;
                form.PerformLayout();
                Application.DoEvents();
                Check(tab.Visible && tab.Controls[0].Visible && tab.Controls[0].Controls.Count>0,"visible controls");
                using var bitmap=new Bitmap(form.Width,form.Height);
                form.DrawToBitmap(bitmap,new Rectangle(0,0,bitmap.Width,bitmap.Height));
                bitmap.Save($"preview-{tabs.SelectedIndex}.png",System.Drawing.Imaging.ImageFormat.Png);
            }
            using (var dialog=new PlanDialog(new Preferences(),new Remote.Device("fixture","RC001-MS",0,12,1,true,[]),null)) {
                dialog.Show(form);
                Application.DoEvents();
                dialog.Preview("c:65",true);dialog.Preview("c:65",false);
                dialog.Preview("c:65",true);dialog.Preview("c:65",false);
                using var bitmap=new Bitmap(dialog.Width,dialog.Height);
                dialog.DrawToBitmap(bitmap,new Rectangle(0,0,bitmap.Width,bitmap.Height));
                bitmap.Save("preview-keymap.png",System.Drawing.Imaging.ImageFormat.Png);
                dialog.ResetPreview();dialog.Close();
            }
            form.Close();
            VerifyButtons();
        }
        Check(Remote.List()!=null,"device enumeration");
        foreach(string dll in new[]{"onnxruntime.dll","sherpa-onnx-c-api.dll"}) {
            nint module=NativeLibrary.Load(Path.Combine(AppContext.BaseDirectory,dll));
            NativeLibrary.Free(module);
        }
        Check(new SherpaOnnx.OfflineRecognizerConfig().ModelConfig.NumThreads>=0,"managed");
        Check(new NAudio.Wave.WaveFormat(16000,16,1).AverageBytesPerSecond==32000,"pcm");
        var codec=new AudioDecoder();
        Check(!codec.Configure([11,1,0,1,3,0,2]) && codec.Configure([11,1,0,2,3,0,2]),"ATVV");
        Check(codec.Push([0x17]).Length==0 && codec.Push([0x80]).SequenceEqual(new byte[]{1,0,12,0,10,0,11,0}),"ADPCM");
        Check(Remote.XiaomiKeys([1,0x28,0]).SetEquals(["c:65"]) && Remote.XiaomiKeys([1,12,0]).SetEquals(["c:207"]),"Mi HID");
        Check(Policy.NativeSubmit("k:13") && Policy.Default("k:13")==Command.Native,"no duplicate Return");
        Check(Policy.Classify("傳送")==ActionKind.Send && Policy.Classify("Send message (Ctrl+Enter)")==ActionKind.Send,"localized buttons");
        Check(Policy.Classify("发送文件")==ActionKind.Other && Policy.Classify("Send (later)")==ActionKind.Other,"ignore other actions");
        Check(Policy.Pick([ActionKind.Send,ActionKind.Send])<0 && Policy.Pick([ActionKind.Stop,ActionKind.Send])<0 &&
            Policy.Pick([ActionKind.Stop,ActionKind.Steer])==1,"ambiguity");
        Check(Policy.Hints("按 Ctrl+Enter 键发送 / Shift+Enter 换行").SetEquals([Shortcut.ControlEnter]),"hint");
        Check(Policy.OneLine("一\r\n二\t三")=="一 二 三","control chars");
        Check(Composer.Inserted("甲乙","甲🙂乙","🙂",1) && !Composer.Inserted("甲乙","甲断乙","断句",1),"write verification");
        var now=DateTimeOffset.UtcNow;
        var prefs=new Preferences { Cloud=true,Seconds=602,Until=now.AddDays(1) };
        prefs.SetKey("synthetic-example");
        Check(prefs.GetKey()=="synthetic-example" && !JsonSerializer.Serialize(prefs).Contains("synthetic-example"),"DPAPI");
        Check(prefs.Allowed(2,now) && !prefs.Allowed(3,now) && !prefs.Allowed(1,now.AddDays(1)),"reserve and expiry");
        foreach(bool all in new[]{true,false}) {
            var stream=new Transcript(true);
            string? Read(object x)=>stream.Read(JsonSerializer.SerializeToElement(x));
            foreach(var id in new[]{"甲","乙"}) {
                Read(new {type="input_audio_buffer.committed",item_id=id});
                Read(new {type="conversation.item.input_audio_transcription.completed",item_id=id,transcript=id});
                if (all || id=="甲") Read(new {type="conversation.transcript_edit.completed",source_item_ids=new[]{id},text=id+"。"});
            }
            Check(Read(new {type="session.closed"})==(all?"甲。乙。":"甲乙"),"complete edits only");
        }
    }
}
