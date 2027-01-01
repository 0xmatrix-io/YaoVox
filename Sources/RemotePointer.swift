import AppKit

/// Direct, user-operated cursor. No screenshot, label guessing or queued clicks.
@MainActor final class RemotePointer {
    private var motion:Task<Void,Never>?
    private var expiry:Task<Void,Never>?
    private var direction:ButtonCode?
    private var enabledAt:TimeInterval?
    private var lastClick = -Double.infinity
    private(set) var moved = false
    var active:Bool { enabledAt != nil }
    var onFinish:()->Void = {}
    static func delta(_ key:ButtonCode,held:TimeInterval) -> CGPoint {
        let speed:CGFloat = held < 0.28 ? 4 : held < 0.65 ? 8 : held < 1.2 ? 14 : 22
        switch key {
        case .left: return CGPoint(x:-speed,y:0)
        case .right: return CGPoint(x:speed,y:0)
        case .up: return CGPoint(x:0,y:-speed)
        case .down: return CGPoint(x:0,y:speed)
        default: return .zero
        }
    }
    func start() {
        stop()
        enabledAt = ProcessInfo.processInfo.systemUptime
        renew()
    }
    func stop() {
        motion?.cancel(); expiry?.cancel()
        enabledAt = nil; direction = nil; moved = false
    }
    private func renew() {
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(35)) } catch { return }
            self?.stop(); self?.onFinish()
        }
    }
    func release(_ code:ButtonCode) {
        if code == direction { motion?.cancel(); direction = nil }
    }
    func move(_ code:ButtonCode) {
        guard active, Self.delta(code,held:0) != .zero else { return }
        renew(); motion?.cancel(); direction = code
        let start = ProcessInfo.processInfo.systemUptime
        step(code,held:0)
        motion = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(235)) } catch { return }
            while !Task.isCancelled {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                guard let self, self.active, self.direction == code, elapsed < 4 else { return }
                self.step(code,held:elapsed)
                do { try await Task.sleep(for:.milliseconds(17)) } catch { return }
            }
        }
    }
    private func step(_ code:ButtonCode,held:TimeInterval) {
        guard NSEvent.pressedMouseButtons == 0, let now = CGEvent(source:nil)?.location else { return }
        let d = Self.delta(code,held:held)
        let next = CGPoint(x:now.x + d.x,y:now.y + d.y)
        guard let event = CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:next,mouseButton:.left) else { return }
        event.flags = []
        event.post(tap:.cghidEventTap)
        moved = true
    }
    func click() throws {
        guard active, moved else { throw Notice("请先用方向键移动鼠标，再按中键点击") }
        guard ProcessInfo.processInfo.systemUptime - lastClick > 0.38 else { return }
        motion?.cancel(); direction = nil
        guard NSEvent.pressedMouseButtons == 0, let position = CGEvent(source:nil)?.location,
              let down = CGEvent(mouseEventSource:nil,mouseType:.leftMouseDown,mouseCursorPosition:position,mouseButton:.left),
              let up = CGEvent(mouseEventSource:nil,mouseType:.leftMouseUp,mouseCursorPosition:position,mouseButton:.left)
        else { throw Notice("鼠标忙，请稍后再试") }
        lastClick = ProcessInfo.processInfo.systemUptime
        for e in [down,up] {
            e.flags = []
            e.setIntegerValueField(.mouseEventClickState,value:1)
            e.post(tap:.cghidEventTap)
        }
        renew()
    }
}
