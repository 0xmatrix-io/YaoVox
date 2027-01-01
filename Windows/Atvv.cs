// SPDX-License-Identifier: GPL-3.0-only
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Devices.Enumeration;
using Windows.Storage.Streams;

namespace YaoVox;

internal sealed class AudioDecoder
{
    static readonly int[] Scale = [
        7,8,9,10,11,12,13,14,16,17,19,21,23,25,28,31,34,37,41,45,50,55,60,66,73,80,88,
        97,107,118,130,143,157,173,190,209,230,253,279,307,337,371,408,449,494,544,
        598,658,724,796,876,963,1060,1166,1282,1411,1552,1707,1878,2066,2272,2499,
        2749,3024,3327,3660,4026,4428,4871,5358,5894,6484,7132,7845,8630,9493,10442,
        11487,12635,13899,15289,16818,18500,20350,22385,24623,27086,29794,32767
    ];
    int level,index,frame=120;
    readonly List<byte> pending=[];
    public void Reset() { level=index=0; pending.Clear(); }
    public bool Configure(byte[] data)
    {
        if (data.Length<7 || data[0]!=11 || data[1]!=1 || (data[data[3]==0 && data.Length>=9 ? 4 : 3]&2)==0) return false;
        frame=data[5]*256+data[6];
        if (frame==0) frame=120;
        return frame<=2048;
    }
    public void Sync(byte[] data)
    {
        if (data.Length<7) return;
        pending.Clear();
        level=(short)(data[4]*256+data[5]);
        index=Math.Min(88,(int)data[6]);
    }
    short Decode(int n)
    {
        int unit=Scale[index],size=n%8;
        int delta=unit/8 + (size&1)*(unit/4) + ((size>>1)&1)*(unit/2) + (size>>2)*unit;
        level=Math.Clamp(level+(n<8 ? delta : -delta),short.MinValue,short.MaxValue);
        index=Math.Clamp(index+(size<4 ? -1 : 2*(size-3)),0,88);
        return (short)level;
    }
    public byte[] Push(byte[] data)
    {
        pending.AddRange(data);
        int count=pending.Count-pending.Count%frame;
        var output=new byte[count*4];
        for (int i=0;i<count;i++) {
            BitConverter.TryWriteBytes(output.AsSpan(4*i),Decode(pending[i]>>4));
            BitConverter.TryWriteBytes(output.AsSpan(4*i+2),Decode(pending[i]&15));
        }
        pending.RemoveRange(0,count);
        return output;
    }
}

// ATVV 1.0. Request only on 08. A remote-initiated 04 may precede the HID down.
internal sealed class Atvv(Action<Action> dispatch, Func<bool> start, Action<byte[]> samples,
    Action finish, Action failed) : IDisposable
{
    static Guid Id(int n) => new($"AB5E000{n}-5A21-4F05-BC7D-AF01F617B664");
    BluetoothLEDevice? peer;
    GattDeviceService? service;
    GattCharacteristic? tx, audio, ctrl;
    readonly AudioDecoder decoder=new();
    readonly TaskCompletionSource ready=new(TaskCreationOptions.RunContinuationsAsynchronously);
    bool disposed, requested, active;
    byte? session;
    public bool Ready => !disposed && ready.Task.IsCompletedSuccessfully;
    public async Task Connect()
    {
        var devices=await DeviceInformation.FindAllAsync(BluetoothLEDevice.GetDeviceSelectorFromPairingState(true));
        var matches=devices.Where(d=>new[]{"xiaomi bluetooth remote","mi rc","rc001","小米蓝牙遥控器","小米蓝牙语音遥控器"}
            .Any(x=>d.Name.Contains(x,StringComparison.OrdinalIgnoreCase))).ToList();
        if (matches.Count!=1 || disposed) throw new IOException("请仅配对一只 RC001-MS 并唤醒");
        var device=await BluetoothLEDevice.FromIdAsync(matches[0].Id);
        if (device==null || disposed) { device?.Dispose(); throw new IOException(); }
        peer=device;
        var services=await peer.GetGattServicesForUuidAsync(Id(1));
        if (services.Status!=GattCommunicationStatus.Success || services.Services.Count!=1 || disposed) {
            foreach(var item in services.Services) item.Dispose();
            throw new IOException();
        }
        service=services.Services[0];
        var chars=await service.GetCharacteristicsAsync();
        if (disposed || chars.Status!=GattCommunicationStatus.Success) throw new IOException();
        tx=chars.Characteristics.Single(x=>x.Uuid==Id(2));
        audio=chars.Characteristics.Single(x=>x.Uuid==Id(3));
        ctrl=chars.Characteristics.Single(x=>x.Uuid==Id(4));
        foreach(var c in new[]{audio,ctrl}) {
            c.ValueChanged+=Receive;
            if (await c.WriteClientCharacteristicConfigurationDescriptorAsync(GattClientCharacteristicConfigurationDescriptorValue.Notify)
                !=GattCommunicationStatus.Success || disposed) throw new IOException();
        }
        peer.ConnectionStatusChanged+=Connection;
        await Write([10,1,0,0,3,3]);
        await ready.Task.WaitAsync(TimeSpan.FromSeconds(6));
    }
    void Connection(BluetoothLEDevice sender, object args) => dispatch(()=>{
        if (!disposed && sender.ConnectionStatus==BluetoothConnectionStatus.Disconnected) failed();
    });
    async Task Write(byte[] bytes)
    {
        if (tx==null || disposed) return;
        using var writer=new DataWriter();
        writer.WriteBytes(bytes);
        var mode=tx.CharacteristicProperties.HasFlag(GattCharacteristicProperties.WriteWithoutResponse)
            ? GattWriteOption.WriteWithoutResponse : GattWriteOption.WriteWithResponse;
        if (await tx.WriteValueAsync(writer.DetachBuffer(),mode)!=GattCommunicationStatus.Success) throw new IOException();
    }
    void Receive(GattCharacteristic source,GattValueChangedEventArgs args)
    {
        using var reader=DataReader.FromBuffer(args.CharacteristicValue);
        var bytes=new byte[reader.UnconsumedBufferLength];
        reader.ReadBytes(bytes);
        bool sound=source.Uuid==Id(3);
        dispatch(()=>Process(sound,bytes));
    }
    async void Process(bool sound,byte[] bytes)
    {
        if (disposed || bytes.Length==0) return;
        try {
            if (sound) {
                if (active && Ready) samples(decoder.Push(bytes));
                return;
            }
            if (bytes[0]==11) {
                if (decoder.Configure(bytes)) ready.TrySetResult(); else ready.TrySetException(new IOException());
                return;
            }
            if (!Ready) return;
            if (bytes[0] is 8 or 4) {
                if (!active) {
                    if (!start()) { await Write([13,bytes.Length>3 ? bytes[3] : (byte)0]); return; }
                    active=true;
                    decoder.Reset();
                }
                if (bytes[0]==4) {
                    if (bytes.Length>=3 && bytes[2]!=2) throw new IOException();
                    session=bytes.Length>3 ? bytes[3] : (byte)0;
                } else if (!requested && session==null) {
                    requested=true;
                    await Write([12,0]);
                }
            } else if (active && bytes[0]==10) decoder.Sync(bytes);
            else if (active && bytes[0]==0) {
                active=requested=false;
                session=null;
                finish();
            }
        } catch { if (!disposed) failed(); }
    }
    public async void CloseMic()
    {
        if (!active) return;
        byte id=session??0;
        active=requested=false;
        session=null;
        try { await Write([13,id]); } catch { if (!disposed) failed(); }
    }
    public void Dispose()
    {
        if (disposed) return;
        CloseMic();
        disposed=true;
        if (audio!=null) audio.ValueChanged-=Receive;
        if (ctrl!=null) ctrl.ValueChanged-=Receive;
        if (peer!=null) peer.ConnectionStatusChanged-=Connection;
        service?.Dispose();
        peer?.Dispose();
    }
}
