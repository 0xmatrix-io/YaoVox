// SPDX-License-Identifier: GPL-3.0-only
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using SherpaOnnx;
using NAudio.Wave;

namespace YaoVox;

internal static class LocalSpeech
{
    const string Base = "https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/2365baeacb507f821a0c8120fcee3d484dba7a07/";
    static readonly (string Name, string Sha)[] Files = [
        ("tokens.txt", "f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc"),
        ("model.int8.onnx", "c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51")
    ];
    public static string Folder => Path.Combine(Preferences.Root, "SenseVoice");
    public static string Find(string custom)
    {
        foreach (var file in new[] { custom, Path.Combine(Folder,"model.int8.onnx"),
                Path.Combine(AppContext.BaseDirectory,"SenseVoice","model.int8.onnx") })
            if (File.Exists(file) && File.Exists(Path.Combine(Path.GetDirectoryName(file)!, "tokens.txt"))) return file;
        return "";
    }
    public static async Task Install(IProgress<int> progress, CancellationToken token)
    {
        Directory.CreateDirectory(Folder);
        using var client = new HttpClient { Timeout = TimeSpan.FromMinutes(20) };
        foreach (var (name, sha) in Files)
        {
            string file = Path.Combine(Folder, name);
            string temp = file + ".part";
            try {
                using var response = await client.GetAsync(Base + name, HttpCompletionOption.ResponseHeadersRead, token);
                response.EnsureSuccessStatusCode();
                using var body = await response.Content.ReadAsStreamAsync(token);
                using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                await using (var output = File.Create(temp)) {
                    var buffer = new byte[128 * 1024];
                    int n;
                    while ((n = await body.ReadAsync(buffer, token)) > 0) {
                        await output.WriteAsync(buffer.AsMemory(0,n), token);
                        hash.AppendData(buffer,0,n);
                        if (output.Length > 320_000_000) throw new InvalidDataException();
                        progress.Report((int)(output.Length >> 20));
                    }
                }
                if (!Convert.ToHexString(hash.GetHashAndReset()).Equals(sha,StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException();
                File.Move(temp,file,true);
            } finally { File.Delete(temp); }
        }
    }
    public static string Decode(string file, byte[] pcm)
    {
        if (string.IsNullOrEmpty(file)) throw new InvalidOperationException("请下载 SenseVoice 或配置豆包");
        var config = new OfflineRecognizerConfig();
        config.FeatConfig.SampleRate = 16000;
        config.FeatConfig.FeatureDim = 80;
        config.ModelConfig.SenseVoice.Model = file;
        config.ModelConfig.SenseVoice.Language = "zh";
        config.ModelConfig.SenseVoice.UseInverseTextNormalization = 1;
        config.ModelConfig.Tokens = Path.Combine(Path.GetDirectoryName(file)!, "tokens.txt");
        config.ModelConfig.NumThreads = Math.Clamp(Environment.ProcessorCount / 2, 1, 4);
        config.ModelConfig.Provider = "cpu";
        using var recognizer = new OfflineRecognizer(config);
        var samples = new float[pcm.Length / 2];
        for (int i=0; i<samples.Length; i++) samples[i] = BitConverter.ToInt16(pcm,2*i) / 32768f;
        var text = new StringBuilder();
        // Bound CPU and memory on long recordings. Prefer a quiet split just before 25 s.
        for (int start=0; start<samples.Length;) {
            int end = Math.Min(start + 25 * 16000, samples.Length);
            if (end < samples.Length) {
                double best = double.MaxValue;
                for (int i=end-1600; i>=start+22*16000; i-=800) {
                    double energy = 0;
                    for (int j=i; j<i+1600; j++) energy += samples[j] * samples[j];
                    if (energy < best) { best = energy; end = i+800; }
                }
            }
            using var stream = recognizer.CreateStream();
            stream.AcceptWaveform(16000,samples[start..end]);
            recognizer.Decode(stream);
            text.Append(stream.Result.Text);
            start=end;
        }
        return text.ToString().Trim();
    }
}

internal sealed class Transcript(bool smart)
{
    readonly List<string> order = [];
    readonly Dictionary<string,string> final = new(), edits = new();
    bool incomplete;
    public string? Read(JsonElement e)
    {
        var kind = e.GetProperty("type").GetString()!;
        if (kind == "error" || kind.EndsWith(".failed")) throw new InvalidDataException();
        if (kind is "input_audio_buffer.committed" or "conversation.item.input_audio_transcription.completed") {
            var id = e.GetProperty("item_id").GetString();
            if (string.IsNullOrEmpty(id)) throw new InvalidDataException();
            if (!order.Contains(id)) order.Add(id);
            if (kind.EndsWith(".completed")) final[id] = e.GetProperty("transcript").GetString() ?? throw new InvalidDataException();
        }
        if (kind == "conversation.transcript_edit.completed" && smart) {
            if (!e.TryGetProperty("source_item_ids",out var ids) || ids.GetArrayLength() != 1 ||
                ids[0].GetString() is not string id || !e.TryGetProperty("text",out var edit) ||
                edit.GetString() is not string value || string.IsNullOrWhiteSpace(value) ||
                (edits.TryGetValue(id,out var previous) && previous != value)) incomplete = true;
            else edits[id] = value;
        }
        if (kind != "session.closed") return null;
        if (order.Count == 0 || !order.All(final.ContainsKey)) throw new InvalidDataException();
        var parts = smart && !incomplete && edits.Count == order.Count && order.All(edits.ContainsKey) ? edits : final;
        return string.Concat(order.Select(id => parts[id])).Trim();
    }
}

internal static class Doubao
{
    public static async Task<string> Run(string key, bool smart, ChannelReader<byte[]> input, CancellationToken token)
    {
        using var ws = new ClientWebSocket();
        using var http = new HttpMessageInvoker(new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false });
        ws.Options.SetRequestHeader("X-Api-Key",key);
        await ws.ConnectAsync(new Uri("wss://openspeech.bytedance.com/api/v3/speech-to-text/realtime"),http,token);
        async Task Send(object obj) => await ws.SendAsync(JsonSerializer.SerializeToUtf8Bytes(obj).AsMemory(),WebSocketMessageType.Text,true,token);
        async Task<JsonElement> Receive()
        {
            using var data = new MemoryStream();
            var buf = new byte[8192];
            while (true) {
                var chunk = await ws.ReceiveAsync(buf.AsMemory(),token);
                if (chunk.MessageType == WebSocketMessageType.Close || data.Length+chunk.Count > 1048576) throw new InvalidDataException();
                data.Write(buf,0,chunk.Count);
                if (chunk.EndOfMessage) return JsonSerializer.Deserialize<JsonElement>(data.ToArray());
            }
        }
        await Send(new { event_id=Guid.NewGuid(), type="session.create",
            session=new { type="transcription", audio=new { input=new { format=new { type="pcm",rate=16000 },
                transcription=new { model="seed-asr-realtime-2.5-261225",delay="medium" },turn_detection=(object?)null } } },
            extension=new { request=new { mode=smart ? "smart":"transcribe", recognition_scenario="ime" } } });
        if ((await Receive()).GetProperty("type").GetString() != "session.created") throw new InvalidDataException();
        async Task<string> ReadAll()
        {
            var result = new Transcript(smart);
            while (true) if (result.Read(await Receive()) is string s) return s;
        }
        var reader = ReadAll();
        try {
            await foreach (var pcm in input.ReadAllAsync(token)) {
                if (reader.IsCompleted) throw new InvalidDataException();
                await Send(new { event_id=Guid.NewGuid(), type="input_audio_buffer.append", audio=pcm });
            }
            await Send(new { event_id=Guid.NewGuid(), type="session.close" });
            return await reader;
        } finally {
            ws.Abort();
            try { await reader; } catch { }
        }
    }
}

// Producers and the quota ledger are serialized on the Windows Forms UI thread.
internal sealed class Recording(Preferences prefs, Action<Action> dispatch) : IDisposable
{
    readonly MemoryStream pcm = new();
    readonly Channel<byte[]> channel = Channel.CreateUnbounded<byte[]>();
    readonly CancellationTokenSource cancel = new(TimeSpan.FromSeconds(150));
    readonly string model = LocalSpeech.Find(prefs.Model);
    WaveInEvent? mic;
    Task<string>? cloud;
    int prepaid, queued;
    bool done;
    public const int Limit = 120;
    public bool Full => pcm.Length >= 32000 * Limit;
    public void Start(bool system)
    {
        if (prefs.Allowed(1,DateTimeOffset.UtcNow)) {
            try {
                string key = prefs.GetKey();
                bool smart = prefs.Smart;
                cloud = Task.Run(() => Doubao.Run(key,smart,channel.Reader,cancel.Token));
            } catch { cloud = null; }
        }
        if (cloud == null && model.Length == 0) throw new InvalidOperationException("请先下载本地模型或配置云端额度");
        if (!system) return;
        mic = new WaveInEvent { WaveFormat = new WaveFormat(16000,16,1), BufferMilliseconds = 60, DeviceNumber = -1 };
        mic.DataAvailable += (_,e) => {
            var packet = e.Buffer[..e.BytesRecorded];
            dispatch(() => Append(packet));
        };
        mic.StartRecording();
    }
    public void Append(byte[] data)
    {
        if (done || Full) return;
        pcm.Write(data,0,Math.Min(data.Length,32000*Limit-(int)pcm.Length));
        while (pcm.Length - queued >= 1920 && Queue(1920)) {}
    }
    bool Queue(int n)
    {
        if (cloud == null || cloud.IsCompleted || cancel.IsCancellationRequested) return false;
        int need = (queued+n+31999)/32000;
        if (need > prepaid) {
            try {
                if (!prefs.Reserve(need-prepaid)) { cancel.Cancel(); return false; }
                prepaid=need;
            } catch { cancel.Cancel(); return false; }
        }
        channel.Writer.TryWrite(pcm.GetBuffer()[queued..(queued+n)]);
        queued += n;
        return true;
    }
    public async Task<(string Text,string Engine)> Finish()
    {
        if (mic != null) {
            var stopped = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            mic.RecordingStopped += (_,_) => stopped.TrySetResult();
            mic.StopRecording();
            await stopped.Task.WaitAsync(TimeSpan.FromSeconds(2));
            await Task.Yield();
        }
        done = true;
        if (pcm.Length < 3200) throw new InvalidDataException();
        if (queued < pcm.Length) Queue((int)pcm.Length-queued);
        channel.Writer.TryComplete();
        if (cloud != null && queued == pcm.Length && !cancel.IsCancellationRequested) {
            cancel.CancelAfter(TimeSpan.FromSeconds(12));
            try {
                var text = await cloud;
                if (!string.IsNullOrWhiteSpace(text)) return (text,"豆包 2.5");
            } catch { }
        }
        var bytes = pcm.ToArray();
        return (await Task.Run(() => LocalSpeech.Decode(model,bytes)),prefs.Cloud ? "本机回退" : "SenseVoice Small");
    }
    public void Dispose()
    {
        done = true;
        cancel.Cancel();
        channel.Writer.TryComplete();
        mic?.Dispose();
        pcm.Dispose();
        if (cloud != null) _ = cloud.ContinueWith(t => { _ = t.Exception; cancel.Dispose(); },TaskScheduler.Default);
        else cancel.Dispose();
    }
}
