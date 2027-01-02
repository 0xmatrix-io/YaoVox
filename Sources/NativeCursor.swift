// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

/// A visual marker for a resolved AX control. Never moves the system pointer
/// or accepts clicks. No label from the target window is sent to a client.
@MainActor final class NativeCursor {
    private var panel:NSPanel?
    private var expiry:Task<Void,Never>?
    static func origin(for target:CGRect,desktopTop:CGFloat,screen:CGRect,size:CGSize) -> CGPoint {
        let x = target.midX-4, y = desktopTop-target.midY-size.height+4
        return CGPoint(x:max(screen.minX,min(screen.maxX-size.width,x)),
                       y:max(screen.minY,min(screen.maxY-size.height,y)))
    }
    func hide() {
        expiry?.cancel()
        panel?.orderOut(nil)
    }
    func point(_ frame:CGRect,step:Int,total:Int? = nil) {
        guard let top = NSScreen.screens.first?.frame.maxY, !frame.isEmpty,
              let screen = NSScreen.screens.first(where:{$0.frame.contains(CGPoint(x:frame.midX,y:top-frame.midY))})
        else {hide();return}
        let mark = HStack(alignment:.bottom,spacing:0) {
            Image(systemName:"cursorarrow").font(.system(size:21,weight:.black))
                .foregroundStyle(.white).shadow(color:.black.opacity(0.85),radius:1.5,y:1)
                .padding(.bottom,11)
            Text(total.map{"\(step)/\($0)"} ?? "第 \(step) 步")
                .font(.system(size:11,weight:.semibold).monospacedDigit()).foregroundStyle(.white)
                .padding(.horizontal,8).frame(height:21)
                .background(Color(nsColor:.systemBlue),in:Capsule())
                .shadow(color:.black.opacity(0.18),radius:2,y:1)
        }.padding(4).fixedSize()
        let p = panel ?? NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        if panel == nil {
            panel = p
            p.isReleasedWhenClosed = false
            p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = false
            p.hidesOnDeactivate = false; p.ignoresMouseEvents = true
            p.level = .floating; p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
            p.setAccessibilityElement(false)
        }
        let view = NSHostingView(rootView:mark)
        view.sizingOptions = [.intrinsicContentSize]
        p.contentView = view
        let size = view.fittingSize
        let origin = Self.origin(for:frame,desktopTop:top,screen:screen.visibleFrame,size:size)
        p.setFrame(CGRect(origin:origin,size:size),display:true)
        if !p.isVisible {p.orderFrontRegardless()}
        expiry?.cancel()
        expiry = Task { [weak self] in
            do {try await Task.sleep(for:.milliseconds(950))} catch {return}
            self?.hide()
        }
    }
}
