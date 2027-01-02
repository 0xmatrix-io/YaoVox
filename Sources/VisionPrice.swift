// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The model chooses the control. Independently compare visible, aligned,
/// currency-marked prices; never use a model-supplied price or a row index.
struct VisionPrice:Equatable {
    let control:String
    let product:String
    let cents:Int
    struct Line {
        let text:String
        let x:CGFloat, y:CGFloat
        var key:String {WindowCommand.name(text)}
        func near(_ other:Self) -> Bool { abs(y - other.y) < 0.022 }
        var amount:Int? {
            let value = text.replacingOccurrences(of:" ",with:"")
            guard let match = value.wholeMatch(of:/[¥￥]([0-9]{1,8})(?:\.([0-9]{1,2}))?/),
                  let whole = Int(match.1) else {return nil}
            let fraction = (match.2.map(String.init) ?? "")+"00"
            return whole*100 + (Int(fraction.prefix(2)) ?? 0)
        }
    }
    static func order(_ goal:String) -> ComparisonResult? {
        let key = WindowCommand.name(goal)
        guard let m = key.wholeMatch(of:/(?:请帮我|帮我|请)?(?:在?(?:当前窗口|这个窗口|当前页面|这个页面|当前列表|这个列表|屏幕)(?:里|上|中)?)?(?:找出|找到|找|选出|选择|帮我找|把|预览|打开)?(?:(?:这个页面|当前页面|当前列表|这个列表|当前窗口|这个窗口|屏幕)(?:上|里|中)的?)?(?:价格)?(最低|最高|最便宜|最贵|最低价|最高价)的?(?:那个|那件|一件|一个)?(?:商品|产品|样品|物品)(?:并|然后|再|并且)?(?:点击|打开|进行|查看)?(?:预览|预览一下|预览它)?/),
              key.contains("预览") else {return nil}
        return ["最高","最高价","最贵"].contains(String(m.1)) ? .orderedDescending:.orderedAscending
    }
    static func selected(_ lines:[Line],order:ComparisonResult) -> Self? {
        let prices = lines.filter { $0.text.contains("¥") || $0.text.contains("￥") }
        let buttons = lines.filter { $0.key.hasPrefix("预览") && $0.key.count > 2 }
        guard prices.count >= 2, prices.count == buttons.count,
              Set(buttons.map(\.key)).count == buttons.count,
              !lines.contains(where:{ $0.text.contains("$") || $0.text.contains("€") || $0.text.contains("£") })
        else {return nil}
        var choices = [Self]()
        for line in prices {
            let row = buttons.filter { $0.near(line) }
            guard let cents = line.amount, row.count == 1, let button = row.first,
                  abs(button.x - line.x) > 0.01 else { return nil }
            let product = String(button.key.dropFirst(2))
            let names = lines.filter { $0.near(line) && $0.key == product }
            guard names.count == 1, let name = names.first, name.x < line.x, line.x < button.x else {return nil}
            choices.append(Self(control:button.key,product:product,cents:cents))
        }
        guard Set(choices.map(\.control)).count == choices.count,
              let amount = order == .orderedAscending ? choices.map(\.cents).min() : choices.map(\.cents).max(),
              choices.filter({$0.cents == amount}).count == 1 else {return nil}
        return choices.first(where:{$0.cents == amount})
    }
    func confirmed(_ lines:[Line]) -> Bool {
        let markers = lines.filter {["正在预览","当前预览","商品预览","预览中","已预览"].contains($0.key)}
        guard markers.count == 1,let marker = markers.first else {return false}
        let row = lines.filter { $0.near(marker) }
        return row.filter { $0.key == product }.count == 1 && row.compactMap(\.amount) == [cents]
    }
}
