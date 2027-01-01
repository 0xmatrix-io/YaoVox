// SPDX-License-Identifier: GPL-3.0-only
import AppKit

// Package a full-bleed square master for the traditional macOS .icns grid.
guard CommandLine.arguments.count == 3,
      let logo = NSImage(contentsOfFile:CommandLine.arguments[1]) else { exit(1) }
let destination = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
for pointSize in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels = pointSize * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let size = CGFloat(pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        let inset = (size * 0.09).rounded()
        let tile = NSRect(x:0,y:0,width:size,height:size).insetBy(dx:inset,dy:inset)
        let radius = tile.width * 0.225
        NSBezierPath(roundedRect:tile,xRadius:radius,yRadius:radius).addClip()
        logo.draw(in:tile)
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(pointSize)x\(pointSize)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:destination.appendingPathComponent(name))
    }
}
