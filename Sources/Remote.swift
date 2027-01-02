import AppKit
@preconcurrency import CoreBluetooth
import IOKit.hid

@MainActor final class Remote: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    @Published var keyState = "未连接"
    @Published var audioState = "未连接"
    @Published var listening = false
    @Published var exclusive = false
    @Published var ready = false
    @Published var reportCount = 0
    @Published var rawStatus = ""
    @Published var hasInput = false
    @Published var frames = 0
    @Published var voiceDetail = ""
    @Published var emptyVoice = ""
    @Published private(set) var lastEnd:VoiceSession.End?
    private(set) var releaseAt:TimeInterval?
    private(set) var lastDuration:TimeInterval = 0
    var target:RemoteDevice = .mi
    var acceptsNativeVoice:() -> Bool = { true }
    var allowsToggle:() -> Bool = {false}
    var onLatch:() -> Void = {}
    private var toggle = VoiceToggle()
    var continuous:Bool {toggle.latched}
    private var suppressVoiceUntil:TimeInterval = 0
    private var hostSession = false
    private var hostStarted:TimeInterval?
    private var lastExtension:TimeInterval = 0
    private var hostOnlyKey:String { "voice.holdOnly.v1." + target.id }
    var holdOnly:Bool { UserDefaults.standard.bool(forKey:hostOnlyKey) }
    private(set) var lastLatchFailed = false
    private func requestContinuous() {
        guard hostSession,continuous,ready,exclusive,voice.running,
              let command = voice.resumeIfHeld(at:clock,continuous:true) else {return}
        send(command)
        audioState = "等待遥控器持续开麦"
        CodexComputer.log.notice("voice continuous open requested")
    }
    var extraButton:(RemoteUsage,Bool) -> Void = { _,_ in }
    var onLoss:() -> Void = {}
    private var genericDevices = [IOHIDDevice]()
    private var genericButtons = [ObjectIdentifier:GenericButtons]()
    var rawVoice: () -> Void = {}
    var safeToMap: Bool { !genericDevices.isEmpty || mode != 0 || mapping.valid }
    var button: (ButtonCode, Bool) -> Void = { _,_ in }
    var voiceStart: () -> Bool = { false }
    var samples: ([Int16]) -> Void = { _ in }
    var voiceEnd: (Bool) -> Void = { _ in }
    private var manager: IOHIDManager?
    private let mapping = Mapping()
    private var mode: IOOptionBits = 0
    private var asking = false
    private var retry: Task<Void,Never>?
    private var keys = Receiver()
    private var central: CBCentralManager?
    private var remote: CBPeripheral?
    private var tx: CBCharacteristic?
    private var notifications = Set<CBUUID>()
    private var voice = VoiceSession()
    private var releaseWait: Task<Void, Never>?
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var micHeld = false
    // A short HID pulse or a Bluetooth stream end is not evidence of
    // physical release. Track only the mic key, never ordinary keystrokes.
    var micKeyPhase:String {
        if releaseAt != nil {return "up"}
        return micHeld && voice.hidDown != nil ? "down" : "unknown"
    }
    private var recover: Task<Void, Never>?
    private var codec = AudioDecoder()
    private var frameSize = 120
    private var timer: Task<Void, Never>?
    private var micTimeout: Task<Void, Never>?
    private var lastClose = Date.distantPast
    private static func uuid(_ n: Int) -> CBUUID { CBUUID(string: "AB5E000\(n)-5A21-4F05-BC7D-AF01F617B664") }
    private let service = uuid(1), write = uuid(2), audio = uuid(3), control = uuid(4)
    private let names = ["mi rc","xiaomi bluetooth remote 2","xiaomi bluetooth remote control 2","小米蓝牙语音遥控器","小米蓝牙遥控器 2","rc001-ms","rc001"]

    func resetStats() {
        frames = 0; reportCount = 0; rawStatus = ""; voiceDetail = ""; emptyVoice = ""; lastEnd = nil
    }
    func enable() {
        disable()
        listening = true
        UserDefaults.standard.set(true,forKey:"reconnect")
        if target.isMi {
            audioState = "正在连接蓝牙"
            central = CBCentralManager(delegate:self, queue:.main)
        } else { audioState = "系统麦克风" }
        hasInput = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        guard hasInput else {
            keyState = "请允许输入监控，再重新连接"
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            retry = Task { [weak self] in
                for _ in 0..<70 {
                    do { try await Task.sleep(for:.seconds(1)) } catch { return }
                    guard let self, self.listening else { return }
                    if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted { self.hasInput = true; self.startManager(shared:true); return }
                }
            }
            return
        }
        startManager(shared:true)
    }
    private static let seize = IOOptionBits(kIOHIDOptionsTypeSeizeDevice)
    private func seekDevice() {
        guard listening, !target.isMi, genericDevices.isEmpty else { return }
        let devices = RemoteDevice.attached().filter { $0.0 == target }.map(\.1)
        guard !devices.isEmpty, RemoteDevice.sameRemote(devices) else {
            keyState = devices.isEmpty ? "等待蓝牙遥控器" : "同型号设备无法区分"
            retry?.cancel()
            retry = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(3)) } catch { return }
                self?.seekDevice()
            }
            return
        }
        // Some remotes expose separate keyboard and consumer control interfaces.
        // All must belong to the same physical device and open exclusively.
        for device in devices {
            guard IOHIDDeviceOpen(device,Self.seize) == kIOReturnSuccess else {
                closeGeneric()
                keyState = "无法独占，请断开占用后重连"; return
            }
            genericDevices.append(device)
            genericButtons[ObjectIdentifier(device)] = GenericButtons()
        }
        for device in devices { observeGeneric(device) }
        keyState = "按键已接管"; exclusive = true
    }
    private func observeGeneric(_ device:IOHIDDevice) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputValueCallback(device,{ ptr,result,_,value in
            guard result == kIOReturnSuccess,let ptr else { return }
            let owner = Unmanaged<Remote>.fromOpaque(ptr).takeUnretainedValue()
            let element = IOHIDValueGetElement(value)
            let page = Int(IOHIDElementGetUsagePage(element)), usage = Int(IOHIDElementGetUsage(element))
            guard IOHIDValueGetLength(value) <= 4, page > 0, usage > 0 else { return }
            let n = IOHIDValueGetIntegerValue(value), min = IOHIDElementGetLogicalMin(element), max = IOHIDElementGetLogicalMax(element)
            MainActor.assumeIsolated {
                guard owner.exclusive else { return }
                let id = ObjectIdentifier(IOHIDElementGetDevice(element))
                guard let events = owner.genericButtons[id]?.update(page:page,usage:usage,value:n,minimum:min,maximum:max) else { return }
                for (key,down) in events {
                    owner.reportCount += 1
                    owner.rawStatus = key.slot
                    if let known = key.standard { owner.button(known,down) }
                    else { owner.extraButton(key,down) }
                }
            }
        }, context)
        IOHIDDeviceRegisterRemovalCallback(device,{ ptr,_,_ in
            guard let ptr else { return }
            let owner = Unmanaged<Remote>.fromOpaque(ptr).takeUnretainedValue()
            MainActor.assumeIsolated {
                guard owner.listening, !owner.target.isMi else { return }
                owner.closeGeneric(); owner.removed()
                owner.audioState = "系统麦克风"
                owner.retry = Task { [weak owner] in
                    do { try await Task.sleep(for:.seconds(1)) } catch { return }
                    owner?.seekDevice()
                }
            }
        }, context)
        IOHIDDeviceScheduleWithRunLoop(device,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
    }
    private func closeGeneric() {
        genericButtons.removeAll()
        for device in genericDevices {
            IOHIDDeviceUnscheduleFromRunLoop(device,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceRegisterInputValueCallback(device,nil,nil)
            IOHIDDeviceRegisterRemovalCallback(device,nil,nil)
            IOHIDDeviceClose(device,Self.seize)
        }
        genericDevices.removeAll()
    }
    private func startManager(shared: Bool) {
        if !target.isMi { seekDevice(); return }
        mode = shared ? 0 : IOOptionBits(kIOHIDOptionsTypeSeizeDevice)
        let hid = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        manager = hid
        IOHIDManagerSetDeviceMatching(hid, ["VendorID":0x2717,"ProductID":0x32b8] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputReportCallback(hid, { ctx, status, _, _, reportID, bytes, count in
            guard let ctx, status == 0, count > 0, count <= 9 else { return }
            let owner = Unmanaged<Remote>.fromOpaque(ctx).takeUnretainedValue()
            let data = Array(UnsafeBufferPointer(start:bytes, count:count))
            MainActor.assumeIsolated { owner.handle(reportID, data) }
        }, context)
        IOHIDManagerRegisterDeviceMatchingCallback(hid, { ctx, result,_,_ in
            guard let ctx else { return }
            let owner = Unmanaged<Remote>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { owner.matched(result) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(hid, { ctx,_,_,_ in
            guard let ctx else { return }
            let owner = Unmanaged<Remote>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { owner.removed() }
        }, context)
        keyState = "等待系统蓝牙配对"
        IOHIDManagerScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(hid,mode)
        if result != kIOReturnSuccess {
            closeHID()
            if !shared {
                startManager(shared:true)
            } else {
                keyState = "按键访问失败 " + String(UInt32(bitPattern:result),radix:16)
                hasInput = false
            }
        }
    }
    private func closeHID() {
        if let hid = manager {
            IOHIDManagerUnscheduleFromRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(hid,mode)
            manager = nil
        }
    }
    func disable() {
        listening = false
        retry?.cancel()
        closeGeneric()
        closeHID()
        removed()
        keyState = "未连接"; audioState = "未连接"
    }

    private func matched(_ result: IOReturn) {
        guard listening, result == kIOReturnSuccess, let manager else { return }
        if let devices = IOHIDManagerCopyDevices(manager), CFSetGetCount(devices) > 1 {
            disable(); keyState = "请只保留一只小米遥控器"; return
        }
        if mode == 0 {
            do {
                try mapping.install()
                keyState = "按键已接管（兼容）"
            } catch {
                keyState = error.localizedDescription
                if !AXIsProcessTrusted(), !asking {
                    asking = true
                    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt" as CFString:true] as CFDictionary)
                }
            }
            if !mapping.valid {
                retry?.cancel()
                retry = Task { [weak self] in
                    for _ in 0..<60 {
                        do { try await Task.sleep(for:.seconds(2)) } catch { return }
                        guard let self,self.listening,!self.exclusive else { return }
                        if (try? self.mapping.install()) != nil {
                            self.acceptDevice(); return
                        }
                    }
                }
                return
            }
        } else { keyState = "按键已接管" }
        acceptDevice()
    }
    private func acceptDevice() {
        exclusive = true
        if mode == 0 { keyState = "按键已接管（兼容）" }
        if central == nil { central = CBCentralManager(delegate:self,queue:.main) }
        else if !ready, remote == nil { discover() }
    }
    private func removed() {
        recover?.cancel()
        onLoss()
        micHeld = false
        exclusive = false
        mapping.restore()
        keys = Receiver()
        disconnect()
        central?.delegate = nil; central = nil
        keyState = "等待遥控器唤醒"; audioState = "未连接"
    }
    private func handle(_ id: UInt32, _ data: [UInt8]) {
        reportCount += 1
        if data.dropFirst(data.count % 2).contains(where: { $0 != 0 }) {
            rawStatus = "HID " + String(id) + "  " + data.map { String(format:"%02X",$0) }.joined(separator:" ")
        }
        guard exclusive else { return }
        if mode == 0, !mapping.valid {
            removed(); keyState = "设备映射已变，请重连"; return
        }
        for (key, pressed) in keys.update(id:id, data:data) {
            if key == .mic && acceptsNativeVoice() {
                micHeld = pressed
                if pressed {
                    releaseWait?.cancel()
                    let action = toggle.down(at:clock,enabled:allowsToggle() && ready && !holdOnly)
                    if action == .stop {
                        suppressVoiceUntil = clock + 0.5
                        releaseAt = clock
                        closeMic(true)
                        button(key,pressed)
                        continue
                    }
                    if !ready, remote == nil { discover() }
                    armMic()
                    if voice.running {
                        releaseAt = nil
                        voice.down(at:clock)
                        if action == .latch {
                            // Negotiate on-request while the second press is still active.
                            // Wait for the physical segment to end before MIC_OPEN.
                            hostSession = true
                            hostStarted = clock
                            send([10,1,0,0,3,0])
                            CodexComputer.log.notice("voice continuous requested")
                            onLatch()
                            if voice.opening && voice.remoteStopped == nil {requestMic()}
                        }
                    } else if action == .latch {toggle = VoiceToggle()}
                } else {
                    if continuous {requestContinuous();button(key,pressed);continue}
                    // A short HID pulse is not the end of a push-to-talk stream.
                    let now = clock
                    let held = voice.up(at:now)
                    if held { releaseAt = now }
                    CodexComputer.log.notice("voice key up duration_ms=\(self.voice.hidLength ?? -1,privacy:.public) sustained=\(held,privacy:.public)")
                    if !voice.running { updateDetail() }
                    if voice.running && voice.remoteStopped != nil && toggle.remaining(at:now) <= 0 {
                        closeMic(true,notify:voice.requested,reason:.released)
                    } else if held {
                        releaseWait?.cancel()
                        releaseWait = Task { [weak self] in
                            let delay = max(0.18,self?.toggle.remaining(at:now) ?? 0)
                            do { try await Task.sleep(for:.seconds(delay)) } catch { return }
                            guard let self, !self.micHeld else { return }
                            self.closeMic(true,reason:.released)
                        }
                    }
                }
            }
            button(key, pressed)
        }
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central, listening else { return }
        switch central.state {
        case .poweredOn: discover()
        case .unauthorized: disconnect(); audioState = "请允许蓝牙访问"
        case .poweredOff: disconnect(); audioState = "蓝牙已关闭"
        default: audioState = "等待蓝牙就绪"
        }
    }
    private func discover() {
        guard let central, central.state == .poweredOn, listening, remote == nil else { return }
        let peers = central.retrieveConnectedPeripherals(withServices:[service, CBUUID(string:"1812")])
            .filter { names.contains(($0.name ?? "").trimmed.lowercased()) }
        guard peers.count < 2 else { audioState = "发现多只遥控器，已停用语音"; return }
        if let first = peers.first { link(first); return }
        audioState = "正在寻找语音服务"
        central.scanForPeripherals(withServices:nil, options:nil)
        timeout()
    }
    private func timeout() {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(12)) } catch { return }
            guard let self, !self.ready else { return }
            self.fail("未连接语音，请唤醒后重连")
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String:Any], rssi RSSI: NSNumber) {
        guard self.central === central, remote == nil, listening else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        if names.contains(name.trimmed.lowercased()) { link(peripheral) }
    }
    private func link(_ p: CBPeripheral) {
        central?.stopScan()
        remote = p; p.delegate = self
        audioState = "正在协商语音格式"
        timeout(); central?.connect(p)
    }
    private func disconnect() {
        toggle = VoiceToggle()
        timer?.cancel()
        closeMic(listening && frames > 0,notify:false,reason:.disconnected)
        if central?.isScanning == true { central?.stopScan() }
        if let remote {
            remote.delegate = nil
            central?.cancelPeripheralConnection(remote)
        }
        remote = nil; tx = nil; ready = false
        notifications.removeAll()
    }
    private func fail(_ text: String) { disconnect(); audioState = text }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        if remote === peripheral { peripheral.discoverServices([service]) }
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard remote === peripheral else { return }
        if (error as? CBError)?.code == .peerRemovedPairingInformation {
            fail("配对已失效，请重新配对")
        } else { fail("连接失败，请重连") }
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard remote === peripheral else { return }
        fail("语音连接断开，等待唤醒")
        recover?.cancel()
        recover = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(600)) } catch { return }
            guard let self, self.exclusive, self.central === central else { return }
            self.discover()
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard remote === peripheral else { return }
        guard error == nil, let s = peripheral.services?.first(where: { $0.uuid == service }) else {
            fail("未找到 ATVV 服务"); return
        }
        peripheral.discoverCharacteristics([write,audio,control], for:s)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard remote === peripheral else { return }
        guard error == nil, let chars = s.characteristics, let output = chars.first(where: { $0.uuid == write }),
              output.properties.contains(.write) || output.properties.contains(.writeWithoutResponse) else {
            fail("遥控器不支持语音控制通道"); return
        }
        tx = output
        for c in chars where c.uuid == audio || c.uuid == control { peripheral.setNotifyValue(true,for:c) }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard remote === peripheral else { return }
        guard error == nil, c.isNotifying else { fail("语音订阅失败"); return }
        if notifications.insert(c.uuid).inserted, notifications.count == 2 { send([10,1,0,0,3,3]) }
    }
    private func send(_ bytes:[UInt8]) {
        guard let tx, let remote, remote.state == .connected else { return }
        remote.writeValue(Data(bytes), for:tx, type:tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if remote === peripheral, error != nil { fail("语音命令写入失败") }
    }
    func tryVoice(_ pressed:Bool) {
        if pressed { armMic(); requestMic() } else { closeMic(true) }
    }
    private func updateDetail() {
        guard !voice.events.isEmpty else { return }
        let pulse = voice.hidLength.map { "HID \($0) ms · " } ?? ""
        voiceDetail = pulse + "\(voice.packets) 包 · \(voice.byteCount) B · " + voice.events.joined(separator:" ")
    }
    private func requestMic() {
        if let command = voice.request(at:clock) { send(command) }
    }
    private func armMic() {
        guard clock >= suppressVoiceUntil, acceptsNativeVoice(), ready, !voice.running, Date().timeIntervalSince(lastClose) > 0.2, voiceStart() else { return }
        frames = 0; emptyVoice = ""; voiceDetail = ""; lastEnd = nil; lastDuration = 0; releaseAt = nil
        voice.start(at:clock)
        lastLatchFailed = false
        lastExtension = clock
        codec = AudioDecoder(frame:frameSize)
        audioState = "等待遥控器开麦"
        micTimeout?.cancel()
        micTimeout = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(200)) } catch { return }
                guard let self, self.voice.running else { return }
                if self.toggle.remaining(at:self.clock) > 0 && self.voice.remoteStopped != nil { continue }
                if self.continuous {
                    if !self.micHeld {self.requestContinuous()}
                } else if self.exclusive,self.ready,self.micHeld,
                   let reopen = self.voice.resumeIfHeld(at:self.clock) {
                    self.send(reopen)
                    self.audioState = "等待蓝牙音频恢复"
                }
                if self.exclusive,self.ready,(self.micHeld || self.continuous || self.voice.hidLength != nil),
                   let extend = self.voice.extend(at:self.clock,last:self.lastExtension) {
                    self.lastExtension = self.clock
                    self.send(extend)
                }
                if let reason = self.voice.stopReason(at:self.clock,continuous:self.continuous) {
                    self.voice.note(reason.rawValue,at:self.clock)
                    self.closeMic(true,notify:self.voice.remoteStopped == nil || self.voice.requested,reason:reason)
                    return
                }
                if let last = self.voice.lastPacket, self.clock - last >= 1.2, self.audioState == "正在收音" {
                    self.audioState = "等待蓝牙音频恢复"
                }
            }
        }
    }
    func closeMic(_ keep: Bool, notify: Bool = true, reason:VoiceSession.End = .released) {
        guard voice.running else { return }
        let wasHost = hostSession
        lastLatchFailed = wasHost && keep && (reason == .remoteEarly || reason == .noAudio ||
            (reason == .gap && clock - (hostStarted ?? clock) < 8))
        if lastLatchFailed {
            UserDefaults.standard.set(true,forKey:hostOnlyKey)
            CodexComputer.log.notice("voice continuous unavailable; switched to hold")
        }
        hostSession = false
        hostStarted = nil
        toggle = VoiceToggle()
        lastEnd = keep ? reason : .cancelled
        lastDuration = clock - (voice.began ?? clock)
        let sendClose = notify && (voice.requested || voice.sessionID != nil)
        if sendClose { send([13,voice.sessionID ?? 0]) }
        if wasHost && ready && reason != .disconnected {send([10,1,0,0,3,3])}
        CodexComputer.log.notice("voice end host=\(wasHost,privacy:.public) packets=\(self.voice.packets,privacy:.public) ms=\(Int(self.lastDuration*1000),privacy:.public) reason=\(reason.rawValue,privacy:.public)")
        if keep && frames == 0 {
            if voice.packets > 0 { emptyVoice = "收到的数据不足一帧，请重新按住说话" }
            else if voice.opening { emptyVoice = "已收到语音键，遥控器未确认开麦" }
            else { emptyVoice = "遥控器已开麦，但没有传回音频" }
        }
        voice.note(notify ? (sendClose ? "0D" : "结束") : "00",at:clock)
        updateDetail()
        lastClose = Date()
        micTimeout?.cancel(); releaseWait?.cancel()
        voice.end()
        if ready { audioState = "语音通道已连接" }
        voiceEnd(keep)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor channel: CBCharacteristic, error: Error?) {
        guard remote === peripheral, error == nil, let data = channel.value, !data.isEmpty else { return }
        if channel.uuid == audio {
            guard ready, voice.running, voice.remoteStopped == nil else { return }
            voice.packet(data.count,at:clock)
            let chunk = codec.push(data)
            if !chunk.isEmpty {
                if audioState != "正在收音" { audioState = "正在收音" }
                frames += chunk.count / (frameSize * 2); samples(chunk)
            }
            return
        }
        guard channel.uuid == control else { return }
        let bytes = [UInt8](data)
        switch bytes[0] {
        case 11:
            guard notifications.count == 2, let frame = AudioDecoder.frameLength(bytes) else { fail("需要 ATVV 1.0 / 16 kHz"); return }
            CodexComputer.log.notice("voice capabilities mode=\(bytes[4],privacy:.public)")
            if ready {
                if hostSession && !micHeld {requestContinuous()}
                return
            }
            frameSize = frame; timer?.cancel(); ready = true; audioState = "语音通道已连接"
            if micHeld { armMic(); if voice.running { voice.down(at:clock) } }
        case 8:
            if !voice.running && exclusive && acceptsNativeVoice() { rawVoice(); armMic() }
            voice.note("08",at:clock)
            requestMic()
        case 4:
            let id: UInt8 = bytes.count > 3 ? bytes[3] : 0
            // RC001-MS opens its own stream. Do not answer an early 04 with a
            // close or send another open when its HID event catches up.
            if !voice.running && exclusive && acceptsNativeVoice() { rawVoice(); armMic() }
            guard voice.running else { send([13,id]); return }
            guard bytes.count < 3 || bytes[2] == 2 else { fail("语音格式不支持"); return }
            if voice.remoteStopped != nil { codec = AudioDecoder(frame:frameSize) }
            voice.stream(id,at:clock)
            CodexComputer.log.notice("voice start source=\(bytes.count > 1 ? bytes[1] : 255,privacy:.public)")
            if frames == 0 { audioState = "已开麦，等待声音" }
        case 10:
            if voice.running { codec.sync(bytes) }
        case 0:
            CodexComputer.log.notice("voice stopped reason=\(bytes.count > 1 ? bytes[1] : 255,privacy:.public)")
            if let end = voice.remoteEnd(at:clock,continuous:continuous || toggle.remaining(at:clock) > 0) {
                closeMic(true,notify:false,reason:end)
            } else if continuous && !micHeld { requestContinuous() }
        case 12:
            guard bytes.count >= 3 else {return}
            let code = Int(bytes[1])*256 + Int(bytes[2])
            CodexComputer.log.notice("voice open denied code=\(code,privacy:.public)")
            if hostSession && voice.remoteStopped != nil && code != 0x0f80 {
                closeMic(true,notify:false,reason:.remoteEarly)
            }
        default: break
        }
    }
}
