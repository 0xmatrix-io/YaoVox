// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// In-process bindings to the pinned MacWork helper. Only the host app's
/// main actor owns AXStore. No transport or global hotkeys are started.
@MainActor public enum MacWork {
    public static func snapshot(window:AXUIElement) throws -> [[String:Any]] {
        let result = try axSnapshot(["ref":store.addTransient(window),"max_nodes":1800,
            "max_text":100,"max_children":200,"budget_ms":1500,"actions":false,
            "skip_roles":["AXMenuBar","AXApplication","AXSecureTextField"]])
        guard let data = result as? Params, data["truncated"] as? Bool == false,
              let nodes = data["nodes"] as? [Params], !nodes.isEmpty,
              !nodes.contains(where:{ $0["more_children"] != nil }) else {
            throw RPCError("partial","Window was not fully read")
        }
        return nodes
    }
    public static func element(_ ref:String) throws -> AXUIElement { try store.get(ref) }
    public static func focused(pid:pid_t) throws -> [String:Any]? {
        guard let data = try axFocused(["max_text":90]) as? Params, data["secure_input"] as? Bool == false,
              data["pid"] as? Int == Int(pid) else { return nil }
        return data["focused"] as? Params
    }
    public static func actions(_ ref:String) throws -> [String] { axActions(try store.get(ref)) }
    public static func focus(_ ref:String) throws {
        _ = try axSet(["ref":ref,"attribute":"AXFocused","value":true])
    }
    public static func select(_ ref:String) throws {
        _ = try axSet(["ref":ref,"attribute":"AXSelected","value":true])
    }
    public static func setSearch(_ ref:String,query:String) throws {
        _ = try axSet(["ref":ref,"attribute":"AXValue","value":query])
    }
    public static func press(_ ref:String) throws { _ = try axPerform(["ref":ref,"action":"AXPress"]) }
    public static func click(_ point:CGPoint) throws {
        _ = try inputClick(["x":Double(point.x),"y":Double(point.y)])
    }
}
