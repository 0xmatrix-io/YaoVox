import Foundation
import IOKit.hidsystem

/// Manage only the HID service for a single paired Xiaomi remote. Never apply
/// a system-wide mapping. Refuse to overwrite a pre-existing custom mapping.
@MainActor final class Mapping {
    private var client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private var device:IOHIDServiceClient?
    private let key = "UserKeyMapping" as CFString
    private let source = "HIDKeyboardModifierMappingSrc"
    private let dest = "HIDKeyboardModifierMappingDst"
    private var table: [[String:UInt64]] {
        ButtonCode.allCases.map { [source:UInt64(0x700000000) | UInt64($0.rawValue),dest:0] }
    }
    private func get(_ d: IOHIDServiceClient) -> NSArray? {
        IOHIDServiceClientCopyProperty(d,key) as? NSArray
    }
    func install() throws {
        // A simple client created before pairing can retain an obsolete service list.
        if valid { return }
        client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let services = (IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []).filter { d in
            func value(_ name:String) -> Int? { (IOHIDServiceClientCopyProperty(d,name as CFString) as? NSNumber)?.intValue }
            return value("VendorID") == 0x2717 && value("ProductID") == 0x32b8
        }
        guard let d = services.first else { throw Notice("等待系统载入按键") }
        guard services.count == 1 else { throw Notice("请仅连接一只遥控器后重试") }
        let desired = table as NSArray
        if let existing = get(d), existing.count > 0 {
            if existing.isEqual(desired) { device = d; return }
            throw Notice("已有其他遥控器映射，请先退出对应软件")
        }
        let ok = IOHIDServiceClientSetProperty(d,key,desired)
        guard get(d)?.isEqual(desired) == true else {
            if ok { _ = IOHIDServiceClientSetProperty(d,key,[] as NSArray) }
            throw Notice("请允许辅助功能和输入监控后重连")
        }
        device = d
    }
    var valid:Bool {
        guard let device else { return false }
        return get(device)?.isEqual(table as NSArray) == true
    }
    func restore() {
        if let device, valid { _ = IOHIDServiceClientSetProperty(device,key,[] as NSArray) }
        device = nil
    }
}
