// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

/// Keep the same small footprint from arming the remote through recognition.
/// Let longer results grow horizontally, without covering the whole menu bar.
struct VoiceStatus:View {
    let text:String
    let icon:String
    let limit:CGFloat
    var body:some View {
        HStack(spacing:12) {
            Text(text).lineLimit(1).truncationMode(.middle)
                .font(.system(size:13,weight:.semibold))
                .frame(minWidth:max(0,min(limit,240)-56),alignment:.leading)
            Image(systemName:icon).font(.system(size:14,weight:.medium))
                .frame(width:16).accessibilityHidden(true)
        }
        .foregroundStyle(.white.opacity(0.84))
        .padding(.horizontal,14)
        .frame(maxWidth:limit,minHeight:36,maxHeight:36)
        .fixedSize()
        .voiceGlass(in:Capsule())
    }
}

struct VoiceApproval:View {
    let text:String
    let keys:String
    let answer:@MainActor (Bool) -> Void

    var body:some View {
        VStack(spacing:12) {
            Text(text).font(.system(size:14,weight:.semibold))
                .fixedSize(horizontal:false,vertical:true)
            HStack(spacing:10) {
                Button("取消") { answer(false) }.buttonStyle(.glass)
                Button("允许一次") { answer(true) }.buttonStyle(.glassProminent)
            }.controlSize(.large)
            if !keys.isEmpty {
                Text(keys).font(.callout).foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal:false,vertical:true)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth:400)
        .padding(.horizontal,20).padding(.vertical,16)
        .voiceGlass(in:RoundedRectangle(cornerRadius:24,style:.continuous))
    }
}

extension View {
    func voiceGlass<S:InsettableShape>(in shape:S) -> some View {
        background(LinearGradient(colors:[.black.opacity(0.28),.black.opacity(0.16)],
                                  startPoint:.top,endPoint:.bottom),in:shape)
            .glassEffect(.regular,in:shape)
            .overlay {
                shape.strokeBorder(LinearGradient(colors:[.white.opacity(0.22),.white.opacity(0.04),.white.opacity(0.12)],
                                                   startPoint:.top,endPoint:.bottom),lineWidth:0.5)
                    .allowsHitTesting(false)
            }
            .environment(\.colorScheme,.dark)
            // This panel deliberately never takes focus from the user's editor.
            .environment(\.appearsActive,true)
    }
}

@MainActor final class VoiceHUD {
    private var panel:NSPanel?
    private var timeout:Task<Void,Never>?
    private var review:CaptionRevision?
    private var reviewUntil = ContinuousClock.now
    func hide() { timeout?.cancel(); review = nil; panel?.orderOut(nil) }
    func show(_ text:String, icon:String, seconds:Int = 3) {
        // Write verification often updates the status just after the final ASR
        // event. Keep the review visible through that update, never delay typing.
        if let review, .now < reviewUntil, seconds <= 4 {
            showStream(text,text:review.final,latched:false,seconds:4,revision:review,icon:icon)
            return
        }
        review = nil
        let limit = min(560,(NSScreen.main?.visibleFrame.width ?? 592) - 32)
        present(VoiceStatus(text:text,icon:icon,limit:limit),seconds:seconds)
    }
    func showRevision(original:String,final:String) {
        review = CaptionRevision(original:original,final:final)
        reviewUntil = .now + .seconds(3)
        show("豆包已整理",icon:"text.badge.checkmark",seconds:4)
    }
    func showStream(_ caption:String,text:String,latched:Bool,seconds:Int = VoiceSession.maxSeconds+1,
                    revision:CaptionRevision? = nil,icon:String? = nil) {
        if revision == nil { review = nil }
        let available = (NSScreen.main?.visibleFrame.width ?? 720)-48
        let limit = min(428,max(150,available*0.59))
        let preview = HStack(alignment:.top,spacing:8) {
            HStack(spacing:8) {
                Image(systemName:icon ?? (latched ? "stop.circle.fill" : "waveform"))
                    .foregroundStyle(latched ? Color.orange : Color.white)
                Text(caption).font(.system(size:13,weight:.semibold)).lineLimit(2)
            }.foregroundStyle(.white).padding(.horizontal,14).frame(height:36)
                .frame(maxWidth:min(340,available-limit)).fixedSize(horizontal:true,vertical:false)
                .voiceGlass(in:Capsule())
            VoiceCaption(text:text,revision:revision,width:limit)
        }
        present(preview,seconds:seconds)
    }
    func showApproval(_ text:String,keys:String,answer:@escaping @MainActor (Bool) -> Void) {
        review = nil
        present(VoiceApproval(text:text,keys:keys,answer:answer),seconds:20,interactive:true)
    }
    func present<V:View>(_ content:V,seconds:Int,interactive:Bool = false) {
        guard let screen = NSScreen.main else { hide(); return }
        timeout?.cancel()
        let panel = self.panel ?? NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],
                                         backing:.buffered,defer:false)
        self.panel = panel
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
        panel.hidesOnDeactivate = false; panel.ignoresMouseEvents = !interactive
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        panel.appearance = NSAppearance(named:.darkAqua)
        let view:NSHostingView<V>
        if let current = panel.contentView as? NSHostingView<V> {
            current.rootView = content
            view = current
        } else {
            view = NSHostingView(rootView:content)
            view.sizingOptions = [.intrinsicContentSize]
            panel.contentView = view
        }
        let f = screen.visibleFrame
        let size = view.fittingSize
        let w = min(f.width - 32,ceil(size.width))
        let h = min(f.height - 32,ceil(size.height))
        panel.setFrame(NSRect(x:(f.midX-w/2).rounded(),y:f.maxY-h-10,width:w,height:h),display:true)
        if !panel.isVisible { panel.orderFrontRegardless() }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
            self?.hide()
        }
    }
}
