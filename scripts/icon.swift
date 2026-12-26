// Comfuzio's Mac Updater. Copyright (C) 2026 comfuzio
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
// Draws the app icon: a level horizon line with a check mark above it.
let out = URL(fileURLWithPath: CommandLine.arguments[1])
for (px, name) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"), (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")] {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let box = NSBezierPath(roundedRect: NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8), xRadius: s * 0.18, yRadius: s * 0.18)
    NSColor(red: 0.07, green: 0.36, blue: 0.38, alpha: 1).setFill(); box.fill()
    func stroke(_ pts: [(CGFloat, CGFloat)], _ c: NSColor) {
        let p = NSBezierPath(); p.lineWidth = s * 0.075; p.lineCapStyle = .round; p.lineJoinStyle = .round
        p.move(to: NSPoint(x: pts[0].0 * s, y: pts[0].1 * s)); pts.dropFirst().forEach { p.line(to: NSPoint(x: $0.0 * s, y: $0.1 * s)) }
        c.setStroke(); p.stroke()
    }
    stroke([(0.31, 0.56), (0.45, 0.43), (0.69, 0.70)], .white)
    stroke([(0.28, 0.26), (0.72, 0.26)], NSColor(red: 0.98, green: 0.76, blue: 0.35, alpha: 1))
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(name).png"))
}
