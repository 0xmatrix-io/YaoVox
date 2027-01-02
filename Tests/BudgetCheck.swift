import Foundation

@main struct BudgetCheck {
    @MainActor static func main() throws {
        let file = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("quota-test.json")
        guard !FileManager.default.fileExists(atPath:file.path),file != SpeechBudget.location else { throw Notice("测试文件已经存在") }
        let now = Date()
        let cutoff = Int64(now.timeIntervalSince1970) + 2000
        func seeded(_ seconds:Int) -> SpeechBudget.Record {
            .init(remainingSeconds:seconds,stopBefore:cutoff,localOnly:false)
        }
        var test = SpeechBudget(preview:seeded(72_000))
        precondition(test.formatted == "20:00:00" && test.spendable == 71_400)
        var speech = SpeechMeter()
        for _ in 0..<694 { precondition(speech.accept(240,budget:&test)) }
        precondition(speech.admitted == 166560 && test.remaining == 71989)
        var other = SpeechMeter()
        precondition(other.accept(1,budget:&test) && test.remaining == 71988)
        precondition(!test.restrict(to:72000) && !test.restrict(to:-1))
        precondition(test.restrict(to:601))
        var last = SpeechMeter()
        precondition(last.accept(240,budget:&test) && !test.available)
        precondition(last.accept(15760,budget:&test) && last.admitted == 16000)
        precondition(!last.accept(1,budget:&test) && test.formatted == "00:10:00")
        precondition(!other.accept(16000,budget:&test))
        print("PASS: round per recording, 10 minute reserve, exact sample boundary, no replenishment")

        for amount in [0,1,599,600,601,602,630] {
            for packet in [1,240,960,2200,32000] {
                var allowance = SpeechBudget(preview:seeded(amount))
                var m = SpeechMeter()
                while m.accept(packet,budget:&allowance) {
                    precondition(m.admitted <= max(0,amount-600)*16000)
                }
                precondition(allowance.remaining >= min(600,amount))
            }
        }
        let stopped = Controller(saved:false,budget:test)
        let voice = Controller(saved:false,budget:SpeechBudget(preview:seeded(72000)))
        voice.setup.recognizer = .doubao
        voice.cloudConfigured = true
        voice.setup.cloudStyle = .smart
        voice.changeMode(1)
        voice.recording = "遥控器"
        precondition(voice.nativeMic && voice.dictationEngine == .doubao && voice.liveSpeechMode == .smart)
        voice.live.computerRecording = true
        precondition(voice.live.capture == nil && voice.dictationEngine == .doubao && voice.liveSpeechMode == .transcribe)
        voice.recording = "Mac"
        precondition(voice.dictationEngine != .doubao)
        voice.recording = "遥控器"
        voice.cloudConfigured = false
        precondition(voice.dictationEngine == .sense)
        print("PASS: remote command uses raw Doubao, smart dictation unchanged, no Mac audio upload")
        stopped.setup.recognizer = .doubao
        stopped.cloudConfigured = true
        precondition(stopped.chosen == .sense && !stopped.shouldProofread)
        stopped.changeMode(3)
        precondition(!stopped.begin("遥控器") && stopped.status.contains("预留"))
        precondition(!stopped.cloudArmed && !stopped.busy)
        var expiring = SpeechBudget(preview:seeded(72000))
        var m = SpeechMeter()
        precondition(m.accept(1,at:now,budget:&expiring))
        precondition(!m.accept(1,at:Date(timeIntervalSince1970:Double(cutoff)),budget:&expiring))
        precondition(SpeechBudget(preview:seeded(72001)).record == nil)
        print("PASS: daily/local route, comparisons guarded, packet sizes, date boundary, invalid balance")

        precondition(!SpeechBudget(location:file).available)
        var initial = SpeechBudget(location:file), otherCopy = SpeechBudget(location:file)
        let end = now.addingTimeInterval(2000)
        precondition((try? initial.initialize(minutes:1201,until:end)) == nil)
        precondition((try? initial.initialize(minutes:15,until:now)) == nil)
        try initial.initialize(minutes:11,until:end)
        precondition((try? otherCopy.initialize(minutes:1200,until:end)) == nil)
        precondition(initial.remaining == 660 && initial.restrict(to:612))
        var a = SpeechBudget(location:file), stale = SpeechBudget(location:file)
        var first = SpeechMeter()
        precondition(first.accept(16001,budget:&a))
        precondition(SpeechBudget(location:file).remaining == 610)
        precondition(!stale.debit(1) && !stale.available)
        precondition(a.debit(10) && !a.available)
        let reopened = SpeechBudget(location:file)
        precondition(!reopened.available && reopened.formatted == "00:10:00")
        try Data("damaged".utf8).write(to:file,options:.atomic)
        precondition(!SpeechBudget(location:file).available)
        print("PASS: atomic persistence, interrupted recording debited, stale writer rejected, corrupt/missing ledger uses local")
    }
}
