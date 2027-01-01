// SPDX-License-Identifier: GPL-3.0-only
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace YaoVox;

// Raw Input is opt-in, filtered by the selected device handle, and never treated as exclusive.
internal sealed class Remote(nint window)
{
    [StructLayout(LayoutKind.Sequential)] struct Entry { public nint Handle; public uint Type; }
    [StructLayout(LayoutKind.Sequential)] readonly record struct Registration(ushort Page,ushort Usage,uint Flags,nint Target);
    [StructLayout(LayoutKind.Sequential)] struct Usage { public ushort Id,Page; }

    [DllImport("user32")] static extern uint GetRawInputDeviceList([Out] Entry[]? devices,ref uint count,uint size);
    [DllImport("user32",CharSet=CharSet.Unicode)] static extern uint GetRawInputDeviceInfo(nint h,uint command,[Out] byte[]? buffer,ref uint size);
    [DllImport("user32")] static extern bool RegisterRawInputDevices(Registration[] items,uint count,uint size);
    [DllImport("user32")] static extern uint GetRawInputData(nint h,uint command,[Out] byte[]? buffer,ref uint size,uint header);
    [DllImport("hid.dll")] static extern int HidP_GetUsagesEx(int type,ushort link,[Out] Usage[] usages,ref uint count,byte[] data,byte[] report,uint length);

    public sealed record Device(string Id,string Name,nint Handle,ushort Page,ushort Usage,bool Xiaomi,byte[] Descriptor)
    {
        public override string ToString() => Name;
    }
    public static List<Device> List()
    {
        uint count=0, size=(uint)Marshal.SizeOf<Entry>();
        if (GetRawInputDeviceList(null,ref count,size)!=0 || count > 1024) return [];
        var entries = new Entry[count];
        if (GetRawInputDeviceList(entries,ref count,size)==uint.MaxValue) return [];
        var found=new List<Device>();
        foreach (var e in entries) {
            if (e.Type is not (1 or 2)) continue;
            uint n=0;
            GetRawInputDeviceInfo(e.Handle,0x20000007,null,ref n);
            if (n==0 || n>4096) continue;
            var name=new byte[n*2];
            if (GetRawInputDeviceInfo(e.Handle,0x20000007,name,ref n)==uint.MaxValue) continue;
            var path=Encoding.Unicode.GetString(name).TrimEnd('\0').ToUpperInvariant();
            if (path.Length==0 || path.Contains("RDP_KBD")) continue;
            string id=Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(path)));
            bool mi=path.Contains("2717") && path.Contains("32B8");
            ushort page=1,usage=6;
            string label="键盘接口";
            byte[] descriptor=[];
            if (e.Type==2) {
                byte[] info=new byte[32];
                BitConverter.GetBytes(32).CopyTo(info,0);
                n=32;
                if (GetRawInputDeviceInfo(e.Handle,0x2000000b,info,ref n)==uint.MaxValue) continue;
                uint vid=BitConverter.ToUInt32(info,8),pid=BitConverter.ToUInt32(info,12);
                page=BitConverter.ToUInt16(info,20);
                usage=BitConverter.ToUInt16(info,22);
                if (!(page==12 || page==11 || page==1 && usage is 4 or 5 or 8 || page>=0xff00)) continue;
                mi |= vid==0x2717 && pid==0x32b8;
                label=(page==12 ? "媒体键":"HID") + $" · {vid:X4}:{pid:X4}";
                n=0;
                GetRawInputDeviceInfo(e.Handle,0x20000005,null,ref n);
                if (n==0 || n>65536) continue;
                descriptor=new byte[n];
                if (GetRawInputDeviceInfo(e.Handle,0x20000005,descriptor,ref n)==uint.MaxValue) continue;
            } else {
                var vid=System.Text.RegularExpressions.Regex.Match(path,@"VID_([A-F0-9]+).*?PID_([A-F0-9]+)");
                if (vid.Success) label += $" · {vid.Groups[1]}:{vid.Groups[2]}";
            }
            found.Add(new(id, (mi ? "小米 RC001-MS · ":"") + label + " · " + id[..5],e.Handle,page,usage,mi,descriptor));
        }
        return found.OrderByDescending(d=>d.Xiaomi).ToList();
    }

    Device? active;
    readonly Dictionary<int, HashSet<string>> held=new();
    public bool Select(Device? device)
    {
        if (active is {} old) RegisterRawInputDevices([new(old.Page,old.Usage,1,0)],1,16);
        active=null;
        held.Clear();
        if (device==null) return true;
        if (!RegisterRawInputDevices([new(device.Page,device.Usage,0x2100,window)],1,16)) return false;
        active=device;
        return true;
    }
    public bool Removed(nint handle) => active?.Handle == handle;

    static readonly Dictionary<int,string> Mi = new() {
        [0x3e]="c:207",[12]="c:207",[0x50]="c:68",[0x4f]="c:69",[0x52]="c:66",[0x51]="c:67",
        [0x28]="c:65",[0xf1]="c:70",[0x4a]="c:547",[0x65]="c:64",[0x35]="c:97",[0x66]="c:48",[0x80]="c:233",[0x81]="c:234"
    };
    public static HashSet<string> XiaomiKeys(byte[] data)
    {
        var now=new HashSet<string>();
        if (data.Length is >=3 and <=9 && data.Length%2==1 && data[0]==1)
            for (int i=1;i<data.Length;i+=2)
                if (data[i+1]==0 && Mi.TryGetValue(data[i],out var key)) now.Add(key);
        return now;
    }
    public void Read(nint handle, Action<string,bool> changed)
    {
        // Windows x64 RAWINPUTHEADER is 24 bytes. Only read keys from our selected device.
        if (active is not {} device) return;
        uint n=24;
        var header=new byte[24];
        if (GetRawInputData(handle,0x10000005,header,ref n,24)!=24 ||
            BitConverter.ToInt64(header,8)!=device.Handle) return;
        n=BitConverter.ToUInt32(header,4);
        if (n<32 || n>65536) return;
        var data=new byte[n];
        if (GetRawInputData(handle,0x10000003,data,ref n,24)!=data.Length) return;
        if (BitConverter.ToUInt32(data)==1 && n>=40) {
            int vk=BitConverter.ToUInt16(data,30);
            // Do not collect letters, digits or printable text from keyboards.
            if (!(vk is 8 or 9 or 13 or 27 or 32 or >=33 and <=40 or >=112 and <=135 or >=166 and <=183)) return;
            bool down=(data[26]&1)==0;
            string key="k:"+vk;
            if (!held.TryGetValue(256,out var keys)) held[256]=keys=[];
            if (down ? keys.Add(key) : keys.Remove(key)) changed(key,down);
            return;
        }
        if (BitConverter.ToUInt32(data)!=2) return;
        int length=BitConverter.ToInt32(data,24),count=BitConverter.ToInt32(data,28);
        if (length is <1 or >4096 || count<1 || count>(data.Length-32)/length) return;
        for (int i=0;i<count;i++) {
            int offset=32+i*length;
            var report=data[offset..(offset+length)];
            int id=report[0];
            HashSet<string> now=[];
            if (device.Xiaomi && id==1 && length%2==1 && length<=9) now=XiaomiKeys(report);
            else {
                var uses=new Usage[128];
                uint total=128;
                if (HidP_GetUsagesEx(0,0,uses,ref total,device.Descriptor,report,(uint)length)!=0x110000) continue;
                foreach (var u in uses.Take((int)total))
                    now.Add(u.Page==12 ? "c:"+u.Id : $"h:{u.Page}:{u.Id}");
            }
            var previous=held.GetValueOrDefault(id) ?? [];
            held[id]=now;
            foreach (string key in previous.Except(now)) changed(key,false);
            foreach (string key in now.Except(previous))
                if (key!="c:65" || now.Count==1 && previous.Count==0) changed(key,true);
        }
    }
}
