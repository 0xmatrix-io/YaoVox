import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceView: View {
    @ObservedObject var c:Controller
    @ObservedObject var remote:Remote
    @State var showKeys = false
    @State var pin = false
    @State var removeTarget = false
    var body:some View {
        HStack(spacing:0) {
            sidebar.frame(width:207)
            Divider()
            VStack(spacing:0) {
                header.padding(.horizontal,21).frame(height:74)
                Divider()
                HStack(spacing:24) {
                    VStack(alignment:.leading, spacing:17) {
                        target
                        if remote.listening && !remote.exclusive {
                            VStack(alignment:.leading,spacing:7) {
                                Label("按键未接管，请勿在其他窗口按确认",systemImage:"exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange).font(.headline)
                                HStack {
                                    Button(remote.hasInput ? "允许辅助功能" : "打开输入监控") {
                                        settings(remote.hasInput ? "com.apple.preference.security?Privacy_Accessibility" : "com.apple.preference.security?Privacy_ListenEvent")
                                    }
                                    Button("显示本应用") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                                    Button("重试") { remote.enable() }
                                }
                                Text("打开 YaoVox 权限。如开关已开启，删除旧条目后拖入当前应用。").font(.caption).foregroundStyle(.secondary)
                            }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(.orange.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
                        }
                        if c.target.kind == .cli { terminal }
                        draft.disabled(!c.hasTarget)
                        controls
                        HStack(alignment:.top,spacing:8) {
                            Image(systemName:c.busy ? "hourglass" : (c.pending ? "exclamationmark.circle.fill" : "info.circle"))
                                .foregroundStyle(c.pending ? Color.orange : .secondary)
                            Text(c.status).font(.system(size:13)).fixedSize(horizontal:false,vertical:true).lineLimit(3)
                        }.frame(maxWidth:.infinity, minHeight:37,alignment:.topLeading)
                    }.frame(maxWidth:.infinity, maxHeight:.infinity)
                    VStack(spacing:9) {
                        Pad(c:c)
                        Button("按键说明") { showKeys = true }.buttonStyle(.link)
                            .popover(isPresented:$showKeys,arrowEdge:.bottom) { guide }
                    }.frame(width:215)
                }.padding(.leading,25).padding(.trailing,20).padding(.top,21).padding(.bottom,14)
                Divider()
                footer.frame(height:41).padding(.horizontal,20)
            }.background(.background)
        }
        .frame(minWidth:924,minHeight:694)
        .sheet(isPresented:$c.sheet) { AddTarget(c:c) }
        .task { c.systemReady = await Voice.installed() }
        .task(id:"\(c.target.id)-\(c.launched.contains(c.target.id))") { await c.poll() }
        .alert("移除此目标和本地草稿？",isPresented:$removeTarget) {
            Button("取消",role:.cancel) {}
            Button("移除",role:.destructive) {
                c.removeSelected()
            }
        }
    }
    var sidebar:some View {
        VStack(alignment:.leading,spacing:11) {
            HStack(spacing:8) {
                Image(systemName:"dot.radiowaves.left.and.right").foregroundStyle(.blue)
                Button("返回遥控器") { c.simpleStart() }.buttonStyle(.link).disabled(c.locked)
            }.padding(.horizontal,16).frame(height:52)
            HStack {
                Text("控制目标").font(.headline)
                Spacer()
                Text("\(c.destinations.count)").monospacedDigit()
            }.foregroundStyle(.secondary).padding(.horizontal,17)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing:3) {
                        ForEach(Array(c.destinations.enumerated()),id:\.element.id) { i, d in
                            Button { c.select(i) } label:{
                                HStack(spacing:9) {
                                    if d.kind == .cli {
                                        Image(systemName:"terminal.fill").font(.system(size:19)).frame(width:25,height:25)
                                    } else {
                                        Image(nsImage:NSWorkspace.shared.icon(forFile:d.path)).resizable().frame(width:25,height:25)
                                    }
                                    Text(d.name).font(.system(size:13,weight:c.selected == i ? .semibold : .regular)).lineLimit(1)
                                    Spacer(minLength:0)
                                    if !(c.drafts[d.id] ?? "").isEmpty { Circle().fill(.blue).frame(width:6,height:6) }
                                    Text("\(i+1)").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                                }.padding(.horizontal,8).frame(height:37)
                                    .background(RoundedRectangle(cornerRadius:9).fill(c.selected == i ? Color.accentColor.opacity(0.16) : .clear))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).id(d.id).help(d.detail).disabled(c.locked)
                        }
                    }.padding(.horizontal,8)
                }.onChange(of:c.target.id) { _, id in proxy.scrollTo(id) }
            }
            Divider()
            HStack {
                Button { c.changeTarget(editing:false) } label:{ Label("添加目标",systemImage:"plus") }
                Spacer()
                Button { c.changeTarget(editing:true) } label:{ Image(systemName:"pencil") }
                    .disabled(!c.hasTarget || c.launched.contains(c.target.id)).help("编辑所选目标")
                Button { removeTarget = true } label:{ Image(systemName:"minus") }
                    .disabled(!c.hasTarget || c.launched.contains(c.target.id)).help("移除所选目标")
            }.buttonStyle(.plain).padding(.horizontal,16).padding(.bottom,14).disabled(c.locked)
        }.background(Color(nsColor:.windowBackgroundColor))
    }
    var header:some View {
        HStack(spacing:12) {
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:42,height:42)
            VStack(alignment:.leading,spacing:5) {
                Text(c.setup.selected.name).font(.headline)
                HStack(spacing:6) {
                    Circle().fill(remote.exclusive ? .green : Color.secondary.opacity(0.45)).frame(width:7,height:7)
                    Text(remote.keyState)
                    if remote.listening {
                        Circle().fill(remote.ready ? .green : Color.secondary.opacity(0.45)).frame(width:7,height:7).padding(.leading,4)
                        Text(remote.audioState)
                    }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength:0)
            Button(remote.listening ? "重新连接" : "连接遥控器") { remote.enable() }.disabled(c.locked)
            Menu {
                if remote.listening { Button("断开按键和语音") { UserDefaults.standard.set(false,forKey:"reconnect"); remote.disable() } }
                Button("蓝牙设置") { settings("com.apple.BluetoothSettings") }
                Button("输入监控权限") { settings("com.apple.preference.security?Privacy_ListenEvent") }
                Button("辅助功能权限") { settings("com.apple.preference.security?Privacy_Accessibility") }
            } label:{ Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).frame(width:28)
        }
    }
    func settings(_ name:String) {
        if let url = URL(string:"x-apple.systempreferences:"+name) { NSWorkspace.shared.open(url) }
    }
    var target:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("当前目标").font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                Spacer()
                Button { c.toggleMode() } label:{
                    Label(c.testOnly ? "试按模式" : "实控模式",systemImage:c.testOnly ? "shield.checkered" : "paperplane")
                        .font(.system(size:12,weight:.semibold)).padding(.vertical,5).padding(.horizontal,10)
                        .background(Capsule().fill((c.testOnly ? Color.blue : .orange).opacity(0.10)))
                        .foregroundStyle(c.testOnly ? Color.blue : .orange)
                }.buttonStyle(.plain).help("切换试按和实控").disabled(c.locked)
            }
            if !c.hasTarget {
                Label("还没有控制目标",systemImage:"plus.app").font(.title2.bold())
                Text("添加桌面应用或交互式命令行程序，用自定义名称切换。").foregroundStyle(.secondary)
                Button("添加目标…") { c.changeTarget(editing:false) }.disabled(c.locked)
            } else {
                HStack {
                    Text(c.target.name).font(.system(size:29,weight:.bold,design:.rounded)).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer()
                    Button("打开目标") { c.showTarget() }.disabled(c.locked)
                }
                HStack {
                    Text(c.target.detail).foregroundStyle(.secondary).lineLimit(1)
                    if c.target.kind != .application {
                        Button("选择目录") { c.chooseDirectory() }.buttonStyle(.link)
                            .disabled(c.locked || c.launched.contains(c.target.id))
                    }
                }.font(.system(size:12)).help(c.target.directory)
            }
        }
    }
    var terminal:some View {
        VStack(spacing:4) {
            if c.launched.contains(c.target.id) {
                let id = c.target.id
                HStack {
                    Text("独立终端").font(.caption)
                    Spacer()
                    Button("复制接入命令") { c.run { c.writeClipboard(try await c.terminals.attach(id)) } }
                    Button("关闭会话") { c.run { await c.terminals.close(id); c.launched.remove(id); c.resetStage() } }
                }.controlSize(.small).disabled(c.locked)
                ScrollView([.horizontal,.vertical]) {
                    Text(c.screen).font(.system(size:10,design:.monospaced)).textSelection(.enabled)
                }.defaultScrollAnchor(.bottomLeading).frame(maxWidth:.infinity).frame(height:122)
                    .padding(6).background(.quaternary,in:RoundedRectangle(cornerRadius:9))
            } else { Text("选择目录后，在实控模式打开 CLI。指令只发往本程序创建的独立会话。").font(.caption).foregroundStyle(.secondary) }
        }
    }
    var draft:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(c.recording.isEmpty ? "指令草稿" : c.recording+"正在收音").font(.headline)
                Spacer()
                Button { c.speak() } label:{ Image(systemName:"speaker.wave.2") }.help("朗读草稿")
                Button { c.writeClipboard(c.draft) } label:{ Image(systemName:"doc.on.doc") }.disabled(c.draft.isEmpty).help("复制草稿")
                Button { c.clear() } label:{ Image(systemName:c.pending ? "xmark" : "trash") }.help("取消确认或清空草稿")
            }.buttonStyle(.plain).foregroundStyle(.secondary)
            ZStack(alignment:.topLeading) {
                TextEditor(text:Binding(get:{ c.draft },set:{ c.draft = $0 })).font(.system(size:18))
                    .scrollContentBackground(.hidden).padding(10).disabled(c.locked)
                if c.draft.isEmpty {
                    Text("按住实体语音键，说出任务。\n可以说「切到三号」或「下一个助手」。")
                        .lineSpacing(5).font(.system(size:15)).foregroundStyle(.secondary.opacity(0.84))
                        .padding(.horizontal,15).padding(.vertical,11).allowsHitTesting(false)
                }
            }.frame(minHeight:76,maxHeight:.infinity).background(.quaternary.opacity(0.38),in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(c.pending ? Color.orange : Color.secondary.opacity(0.22)))
            if c.recording == "遥控器" { ProgressView(value:c.peak) }
            else { Text(c.testOnly ? "试按时不会发送，点击右上角切换实控。" : "第一次确认核对指令，第二次确认提交。")
                    .foregroundStyle(.secondary).font(.caption) }
        }
    }
    var controls:some View {
        HStack {
            if !c.systemReady {
                Button(c.preparing ? "准备中…" : "准备中文语音") { c.prepare() }.disabled(c.preparing)
            } else {
                Button { c.computerVoice() } label:{
                    Label(c.recording == "Mac" ? "结束收音" : "Mac 麦克风",systemImage:c.recording == "Mac" ? "stop.fill" : "mic")
                }.disabled(c.locked && c.recording != "Mac")
            }
            Spacer(minLength:6)
            Button { c.confirm() } label:{
                Label(c.action,systemImage:c.pending ? "paperplane.fill" : "checkmark").frame(minWidth:88)
            }.buttonStyle(.borderedProminent).tint(c.pending ? .orange : .blue).disabled(!c.hasTarget || c.locked || c.draft.trimmed.isEmpty)
        }.controlSize(.large)
    }
    var footer:some View {
        HStack(spacing:8) {
            Image(systemName:"waveform").foregroundStyle(c.systemReady ? .blue : .secondary)
            Text(c.systemReady ? "中文离线识别" : "语音模型未就绪")
            Divider().frame(height:13)
            Text("实体按键 \(c.received) 次").help(remote.rawStatus)
            Text("语音 \(remote.frames) 帧")
            if !c.recentSpeech.isEmpty { Text("听到「\(c.recentSpeech)」").lineLimit(1) }
            Spacer()
            Button {
                pin.toggle()
                NSApp.windows.first(where: { $0.identifier?.rawValue == "remote.controller" })?.level = pin ? .floating : .normal
            } label:{ Image(systemName:pin ? "pin.fill" : "pin") }.buttonStyle(.plain).help("切换窗口置顶")
        }.font(.caption).foregroundStyle(.secondary)
    }
    var guide:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("遥控器按键").font(.headline)
            ForEach(["左右 / 音量键　切换目标","语音键　按住说话，松开识别","上 / 下　询问进展 / 继续任务","中键　核对草稿，再按一次提交","返回　取消录音、确认或清空草稿","主页　显示控制器","菜单　朗读目标和草稿","TV　打开目标","电源　未绑定"],id:\.self) { Text($0) }
        }.padding(20)
    }
}

struct AddTarget:View {
    @ObservedObject var c:Controller
    @State var kind:Destination.Kind = .application
    @State var name = ""
    @State var path = ""
    @State var arguments = ""
    @State var sendKey = SendKey.automatic
    @State var folder = ""
    @State var error = ""
    init(c:Controller) {
        self.c = c
        if let id = c.editingID, let old = c.destinations.first(where:{ $0.id == id }) {
            _kind = State(initialValue:old.kind)
            _sendKey = State(initialValue:old.sendKey ?? .automatic)
            _name = State(initialValue:old.name)
            _path = State(initialValue:old.path)
            _arguments = State(initialValue:old.args.joined(separator:"\n"))
            _folder = State(initialValue:old.directory)
        }
    }
    func choose(_ directory:Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !directory; panel.canChooseDirectories = directory
        if !directory, kind == .application { panel.allowedContentTypes = [.applicationBundle] }
        if panel.runModal() == .OK, let url = panel.url {
            if directory { folder = url.path }
            else { path = url.path; if name.isEmpty { name = url.deletingPathExtension().lastPathComponent } }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(c.editingID == nil ? "添加控制目标" : "编辑控制目标").font(.title2.bold())
            Picker("",selection:$kind) {
                Text("桌面应用").tag(Destination.Kind.application)
                Text("命令行程序").tag(Destination.Kind.cli)
            }.labelsHidden().pickerStyle(.segmented).disabled(c.editingID != nil)
                .onChange(of:kind) { _,_ in
                    name = ""; path = ""; folder = ""; arguments = ""; error = ""
                }
            TextField("显示名称或语音别名",text:$name)
            HStack {
                TextField(kind == .cli ? "交互式 CLI 的绝对路径" : "选择 .app",text:$path)
                Button("浏览") { choose() }
            }
            if kind == .application {
                let codex = Bundle(path:path)?.bundleIdentifier == ComposerSubmission.codex
                Picker(codex ? "发送快捷键" : "未识别发送方式时",selection:$sendKey) {
                    ForEach(SendKey.allCases,id:\.self) { key in
                        Text(codex && key == .automatic ? "默认（回车 Enter）" : key.rawValue).tag(key)
                    }
                }
                Text(codex ? "确认草稿后只按一次快捷键，不点击发送按钮。" : "优先识别发送按钮和快捷键。未识别到时才用备用键，遇到停止按钮不会按回车。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if kind == .cli {
                Text("仅选择可信的交互式程序。参数保存在本机，请勿填写密钥。")
                    .foregroundStyle(.secondary).font(.caption)
                TextField("可选启动参数，每行一个",text:$arguments,axis:.vertical).lineLimit(1...4)
            }
            if kind != .application {
                HStack {
                    Text(folder.isEmpty ? "工作目录" : folder).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("选择目录") { choose(true) }
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { c.sheet = false }.keyboardShortcut(.cancelAction)
                Button(c.editingID == nil ? "添加" : "保存") {
                    let file = (path.trimmed as NSString).expandingTildeInPath
                    if kind == .cli {
                        var dir:ObjCBool = false
                        guard file.hasPrefix("/"),FileManager.default.fileExists(atPath:file,isDirectory:&dir),!dir.boolValue,FileManager.default.isExecutableFile(atPath:file) else { error = "请选择可执行的 CLI 文件"; return }
                        guard FileManager.default.fileExists(atPath:folder,isDirectory:&dir),dir.boolValue else { error = "请重新选择工作目录"; return }
                    } else if !file.hasPrefix("/") || !file.hasSuffix(".app") || Bundle(path:file)?.bundleIdentifier == nil { error = "找不到该应用"; return }
                    c.add(.init(id:c.editingID ?? UUID(),name:name.trimmed,kind:kind,path:file,directory:folder,args:arguments.split(separator:"\n").map(String.init),sendKey:kind == .application ? sendKey : nil))
                }.disabled(name.normalized.isEmpty || path.isEmpty || (kind != .application && folder.isEmpty)).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:440)
    }
}
