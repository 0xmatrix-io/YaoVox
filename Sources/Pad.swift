import SwiftUI

extension ButtonCode {
    var liveEffect:String {
        switch self {
        case .up: "上一项"
        case .down: "下一项"
        case .left: "上一个窗口"
        case .right: "下一个窗口"
        case .center: "聚焦对话框、发送或确认选项"
        case .back: "清空草稿、恢复或取消操作"
        case .home: "显示控制器"
        case .menu: "选择窗口中的选项"
        case .tv: "鼠标导航"
        case .power: "电脑操作"
        case .mic,.alternateMic: "按住听写或说口令"
        default: effect
        }
    }
    var label:String {
        switch self {
        case .mic, .alternateMic:"语音键"
        case .left:"左键"
        case .right:"右键"
        case .up:"上键"
        case .down:"下键"
        case .center:"确认键"
        case .power:"电源键"
        case .back:"返回键"
        case .tv:"电视键"
        case .plus:"音量加"
        case .minus:"音量减"
        case .home:"主页键"
        case .menu:"菜单键"
        }
    }
    var effect:String {
        switch self {
        case .mic, .alternateMic:"按住说话"
        case .left,.minus:"上一个助手"
        case .right,.plus:"下一个助手"
        case .up:"询问进展"
        case .down:"继续任务"
        case .center:"确认指令"
        case .power:"未分配"
        case .back:"取消或清空"
        case .tv:"鼠标导航"
        case .home:"显示控制器"
        case .menu:"朗读草稿"
        }
    }
}
extension RemoteSkin {
    var color:Color {
        switch self {
        case .silver: Color(white:0.68)
        case .graphite: Color(red:0.21,green:0.23,blue:0.27)
        case .ivory: Color(red:0.98,green:0.95,blue:0.87)
        case .mint: Color(red:0.36,green:0.78,blue:0.65)
        case .keypad: Color.accentColor
        }
    }
}
extension ButtonCode {
    var symbol:String {
        switch self {
        case .mic,.alternateMic: "mic.fill"
        case .left: "chevron.left"
        case .right: "chevron.right"
        case .up: "chevron.up"
        case .down: "chevron.down"
        case .center: "checkmark"
        case .back: "arrow.uturn.backward"
        case .home: "house"
        case .menu: "line.3.horizontal"
        case .power: "power"
        case .tv: "tv"
        case .plus: "plus"
        case .minus: "minus"
        }
    }
}

struct Pad: View {
    @ObservedObject var c:Controller
    var pick:((ButtonCode)->Void)? = nil
    func choose(_ key:ButtonCode) {
        if let pick { pick(key) } else { c.onScreen(key) }
    }
    @Environment(\.accessibilityReduceMotion) var reduce
    private let silver = LinearGradient(colors:[Color(white:0.54),Color(white:0.88),Color(white:0.98),Color(white:0.91),Color(white:0.79),Color(white:0.58),Color(white:0.84)],startPoint:.leading,endPoint:.trailing)
    private let graphite = LinearGradient(colors:[Color(white:0.11),Color(white:0.24)],startPoint:.topLeading,endPoint:.bottomTrailing)
    func active(_ button:ButtonCode) -> Bool {
        if pick != nil { return button.slot == c.learningSlot }
        return c.lastButton == button || (button == .mic && c.recording == "遥控器") || c.systemVoiceSlot == button.slot
    }
    func key(_ key:ButtonCode, _ sf:String, _ size:CGFloat, _ x:CGFloat, _ y:CGFloat, top:Bool = false, marker:Bool = false) -> some View {
        let lit = active(key)
        let shape = Circle()
        return Button { choose(key) } label:{
            ZStack {
                if !marker {
                    shape.fill(top ? LinearGradient(colors:[Color(white:0.97),Color(white:0.77)],startPoint:.leading,endPoint:.trailing) : graphite)
                        .overlay(shape.stroke(.black.opacity(0.7),lineWidth:1.25))
                        .shadow(color:.white.opacity(0.5),radius:0.7,y:1)
                }
                if lit { shape.fill(pick == nil ? Color.blue : Color.yao).shadow(color:(pick == nil ? Color.cyan : Color.yao).opacity(0.52),radius:5) }
                if marker { Circle().fill(lit ? .white : Color(white:0.1)).frame(width:3,height:3) }
                else if key == .tv {
                    Text("TV").font(.system(size:9,weight:.semibold)).padding(.horizontal,3).padding(.vertical,1)
                        .overlay(RoundedRectangle(cornerRadius:4).stroke(lineWidth:1.2))
                } else if !sf.isEmpty {
                    Image(systemName:sf).font(.system(size:top ? 16 : 15,weight:.medium))
                }
            }.foregroundStyle(lit ? .white : (top ? Color(white:0.16) : Color(white:0.86)))
                .frame(width:size,height:size).contentShape(Circle()).scaleEffect(lit ? 0.95 : 1)
                .animation(reduce ? nil : .easeOut(duration:0.09),value:lit)
        }.buttonStyle(.plain).help(key.label + "  " + c.assignment(key).title).accessibilityLabel(key.label).position(x:x,y:y)
    }
    private var silverPad:some View {
            ZStack {
                RoundedRectangle(cornerRadius:9,style:.continuous).fill(silver)
                    .overlay(RoundedRectangle(cornerRadius:9).stroke(.white.opacity(0.58),lineWidth:0.9))
                    .shadow(color:.black.opacity(0.27),radius:12,x:2,y:10)
                key(.power,"power",32,32,36,top:true)
                key(.mic,"mic",32,98,36,top:true)
                Circle().fill(graphite).overlay(Circle().stroke(.black,lineWidth:1.6))
                    .frame(width:112,height:112).position(x:65,y:120)
                key(.up,"",29,65,76,marker:true)
                key(.down,"",29,65,164,marker:true)
                key(.left,"",29,21,120,marker:true)
                key(.right,"",29,109,120,marker:true)
                key(.center,"",59,65,120)
                Capsule().fill(Color(white:0.12)).frame(width:46,height:98).position(x:94,y:235)
                key(.back,"chevron.left",45,36,209)
                key(.plus,"plus",44,94,209)
                key(.home,"house",45,36,261)
                key(.minus,"minus",44,94,261)
                key(.menu,"line.3.horizontal",45,36,313)
                key(.tv,"",45,94,313)
                Text("N").font(.system(size:11,weight:.bold,design:.rounded)).foregroundStyle(Color.gray).padding(.horizontal,2)
                    .overlay(RoundedRectangle(cornerRadius:2).stroke(Color.gray,lineWidth:0.7)).position(x:65,y:393)
                Text("xiaomi").font(.system(size:14,weight:.medium,design:.rounded)).tracking(1.4)
                    .foregroundStyle(Color(white:0.42)).position(x:65,y:451)
            }.frame(width:130,height:487)
    }
    private var skin:RemoteSkin { c.profile.skin }
    private func otherKey(_ code:ButtonCode,width:CGFloat = 40,height:CGFloat = 40,radius:CGFloat = 22) -> some View {
        let lit = active(code)
        let dark = skin == .graphite || skin == .keypad
        let accent = code == .mic
        let fill:Color = lit ? (pick == nil ? .blue : .yao) : (accent ? (skin == .ivory ? .orange : .teal) : (dark ? Color(white:0.25) : Color.white.opacity(0.89)))
        let symbol:Color = lit || accent ? .white : (code == .power ? .red : (dark ? .white : Color(white:0.15)))
        return Button { choose(code) } label:{
            Image(systemName:code.symbol).font(.system(size:code == .mic ? 19 : 14,weight:.semibold)).foregroundStyle(symbol)
                .frame(width:width,height:height)
                .background(fill.gradient,in:RoundedRectangle(cornerRadius:radius))
                .overlay(RoundedRectangle(cornerRadius:radius).stroke(.white.opacity(lit ? 1 : 0.22),lineWidth:1))
                .shadow(color:lit ? .cyan.opacity(0.6) : .black.opacity(0.23),radius:lit ? 7 : 1,y:1)
                .scaleEffect(lit ? 0.94 : 1).animation(reduce ? nil : .easeOut(duration:0.12),value:lit)
        }.buttonStyle(.plain).help(code.label + " · " + c.assignment(code).title).accessibilityLabel(code.label)
    }
    private var customPad:some View {
        let flat = skin == .keypad
        let corner:CGFloat = flat ? 17 : skin == .ivory ? 69 : skin == .mint ? 32 : 24
        let base:Color = flat ? Color(white:0.12) : skin.color
        return VStack(spacing:flat ? 10 : 18) {
            HStack { otherKey(.power); Spacer(); otherKey(skin == .ivory ? .home : .mic) }.padding(.horizontal,flat ? 0 : 9)
            if skin == .ivory { otherKey(.mic,width:90,height:37) }
            VStack(spacing:flat ? 6 : 2) {
                otherKey(.up,width:40,height:38,radius:flat ? 8 : 20)
                HStack(spacing:flat ? 7 : 3) {
                    otherKey(.left,width:38,height:40,radius:flat ? 8 : 20)
                    otherKey(.center,width:flat ? 44 : 39,height:40,radius:flat ? 8 : 20)
                    otherKey(.right,width:38,height:40,radius:flat ? 8 : 20)
                }
                otherKey(.down,width:40,height:38,radius:flat ? 8 : 20)
            }.background { if !flat { Circle().fill(.black.opacity(0.12)).frame(width:128,height:128) } }
            HStack(spacing:7) {
                otherKey(.back,radius:flat ? 8 : 20)
                if skin != .ivory { otherKey(.home,radius:flat ? 8 : 20) }
                otherKey(.menu,radius:flat ? 8 : 20)
            }
            if skin == .mint {
                HStack { otherKey(.tv); VStack(spacing:5) { otherKey(.plus); otherKey(.minus) } }
            } else {
                HStack(spacing:7) {
                    otherKey(.minus,radius:flat ? 8 : 20)
                    otherKey(.tv,radius:flat ? 8 : 20)
                    otherKey(.plus,radius:flat ? 8 : 20)
                }
            }
            if !flat {
                Spacer(minLength:2)
                Image(systemName:"waveform").foregroundStyle(skin == .graphite ? .white.opacity(0.48) : .black.opacity(0.28))
            }
        }.padding(.horizontal,12).padding(.vertical,flat ? 20 : 34)
            .frame(width:flat ? 176 : 152,height:flat ? 352 : 466)
            .background(LinearGradient(colors:[base,base.opacity(0.85),base],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:corner))
            .overlay(RoundedRectangle(cornerRadius:corner).stroke(.white.opacity(0.25),lineWidth:1))
            .shadow(color:.black.opacity(0.2),radius:11,y:9)
            .frame(height:487)
    }
    var body:some View {
        VStack(spacing:14) {
            if skin == .silver { silverPad } else { customPad }
            if pick == nil { VStack(spacing:4) {
                Text(c.configuring ? skin.rawValue : c.feedback).font(.headline).foregroundStyle(c.latestCode == nil ? Color.secondary : Color.blue).lineLimit(1)
                Text(c.configuring ? "外观预览" : c.activity).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary).lineLimit(2)
            }.frame(width:215,height:48) }
        }
    }
}
