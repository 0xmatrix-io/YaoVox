// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit

/// Bounded, process-local hints, never a saved click or AX reference.
/// A hit still has to pass the same fresh binding and verification as the model.
@MainActor final class ToolbarRecall {
    struct Key:Hashable {
        fileprivate let digest:SHA256.Digest
        @MainActor init?(words:String,bundle:String,pid:pid_t,service:CommandService) {
            guard service.shareToolbar == true, !bundle.isEmpty,pid > 0,
                  words.count <= 100,InterfacePlan.canConsult(words),
                  !["第","左上","左下","右上","右下","第几","旁边","最左","最右","刚才","上次","之前","上一个","下一个"].contains(where:words.contains)
            else {return nil}
            let parts = [bundle,String(pid),service.address,service.api.rawValue,service.model,words.trimmed]
            guard let data = try? JSONEncoder().encode(parts) else {return nil}
            digest = SHA256.hash(data:data)
        }
    }
    private struct Hint {
        let label:String
        let role:String
        let selected:Bool
        let expires:TimeInterval
    }
    private var hints:[Key:Hint] = [:]
    func clear() {hints.removeAll()}
    // Consume before use. Only a verified outcome can put the hint back.
    func take(_ key:Key?,from options:[ToolbarHint],now:TimeInterval = ProcessInfo.processInfo.systemUptime) -> CommandIntent? {
        guard let key,let hint = hints.removeValue(forKey:key),now < hint.expires else {return nil}
        let matches = options.filter {$0.label == hint.label && $0.type == hint.role}
        guard matches.count == 1,let current = matches.first,current.selected == hint.selected else {return nil}
        return CommandIntent(action:.control,app:"",name:current.id)
    }
    func verified(_ key:Key?,chosen:ToolbarHint,among options:[ToolbarHint],now:TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let key,chosen.type == "AXButton",InterfacePlan.safe(chosen.label),
              ["显示侧边栏","隐藏侧边栏","搜索","查找","播放","暂停","显示检查器","隐藏检查器","预览","放大","缩小","play","pause"]
                .contains(LocalNavigation.buttonKey(chosen.label)),
              options.filter({$0.type == chosen.type && $0.label == chosen.label}) == [chosen]
        else {return}
        hints = hints.filter {$0.value.expires > now}
        if hints.count >= 32,let oldest = hints.min(by:{$0.value.expires < $1.value.expires})?.key {
            hints[oldest] = nil
        }
        hints[key] = Hint(label:chosen.label,role:chosen.type,selected:chosen.selected,expires:now+600)
    }
}
