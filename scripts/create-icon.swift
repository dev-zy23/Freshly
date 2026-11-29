// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit

// The application icon is drawn in a 1024-point design space. Its broad
// silhouettes, generous frame, and quiet surfaces also work at Dock sizes.
let output = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: "packaging/AppIcon.iconset")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ rect: NSRect, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func shadow(_ hex: UInt32, alpha: CGFloat, blur: CGFloat, y: CGFloat) {
    let value = NSShadow()
    value.shadowColor = color(hex, alpha: alpha)
    value.shadowBlurRadius = blur
    value.shadowOffset = NSSize(width: 0, height: y)
    value.set()
}

func gradient(_ colors: [UInt32], in path: NSBezierPath, angle: CGFloat = 90) {
    NSGradient(colors: colors.map { color($0) })!.draw(in: path, angle: angle)
}

func rotated(_ degrees: CGFloat, around center: NSPoint, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let transform = NSAffineTransform()
    transform.translateX(by: center.x, yBy: center.y)
    transform.rotate(byDegrees: degrees)
    transform.translateX(by: -center.x, yBy: -center.y)
    transform.concat()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

func drawIcon(_ size: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = graphics
    graphics.imageInterpolation = .high
    graphics.cgContext.setAllowsAntialiasing(true)
    graphics.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    let tile = rounded(NSRect(x: 92, y: 92, width: 840, height: 840), radius: 190)
    shadow(0x092A74, alpha: 0.23, blur: 24, y: -13)
    gradient([0x2051D2, 0x236FF0, 0x359FFF], in: tile)
    NSShadow().set()

    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    NSGradient(starting: color(0xB4E8FF, alpha: 0.40), ending: color(0xB4E8FF, alpha: 0))!
        .draw(fromCenter: NSPoint(x: 278, y: 952), radius: 0,
              toCenter: NSPoint(x: 278, y: 952), radius: 810, options: [])
    NSGradient(starting: color(0x1032A1, alpha: 0.22), ending: color(0x1032A1, alpha: 0))!
        .draw(fromCenter: NSPoint(x: 870, y: 100), radius: 0,
              toCenter: NSPoint(x: 870, y: 100), radius: 690, options: [])
    NSGraphicsContext.restoreGraphicsState()
    color(0xFFFFFF, alpha: 0.23).setStroke()
    tile.lineWidth = 2.5
    tile.stroke()

    // Three softly fanned leaves suggest a collection rather than a single file.
    let backRect = NSRect(x: 423, y: 295, width: 315, height: 467)
    rotated(-16, around: NSPoint(x: backRect.midX, y: backRect.midY)) {
        let back = rounded(backRect, radius: 39)
        shadow(0x133388, alpha: 0.19, blur: 19, y: -12)
        gradient([0xAFA9F6, 0xD9D3FF], in: back)
        NSShadow().set()
        color(0xFFFFFF, alpha: 0.54).setStroke()
        back.lineWidth = 2
        back.stroke()
    }

    let middleRect = NSRect(x: 353, y: 277, width: 365, height: 482)
    rotated(-3, around: NSPoint(x: middleRect.midX, y: middleRect.midY)) {
        let middle = rounded(middleRect, radius: 40)
        shadow(0x153791, alpha: 0.18, blur: 18, y: -11)
        gradient([0x95C6FF, 0xD5E9FF], in: middle)
        NSShadow().set()
        color(0xF1F8FF, alpha: 0.83).setStroke()
        middle.lineWidth = 2
        middle.stroke()
    }

    let frontRect = NSRect(x: 270, y: 259, width: 414, height: 500)
    rotated(10, around: NSPoint(x: frontRect.midX, y: frontRect.midY)) {
        let front = rounded(frontRect, radius: 43)
        shadow(0x0C2F8E, alpha: 0.31, blur: 28, y: -15)
        gradient([0xEAF2FF, 0xFFFFFF, 0xFFFFFF], in: front)
        NSShadow().set()

        let photo = rounded(NSRect(x: 303, y: 350, width: 348, height: 376), radius: 21)
        gradient([0x96BFFE, 0xE2EDFF, 0xF0F7FF], in: photo)
        NSGraphicsContext.saveGraphicsState()
        photo.addClip()

        // A flowing blue ribbon is deliberately different from the familiar
        // mountain pictogram. One fresh glint gives the mark its own character.
        let ribbon = NSBezierPath()
        ribbon.move(to: NSPoint(x: 292, y: 339))
        ribbon.line(to: NSPoint(x: 292, y: 468))
        ribbon.curve(to: NSPoint(x: 509, y: 539),
                     controlPoint1: NSPoint(x: 420, y: 405),
                     controlPoint2: NSPoint(x: 410, y: 539))
        ribbon.curve(to: NSPoint(x: 665, y: 671),
                     controlPoint1: NSPoint(x: 602, y: 539),
                     controlPoint2: NSPoint(x: 601, y: 657))
        ribbon.line(to: NSPoint(x: 665, y: 339))
        ribbon.close()
        gradient([0x2256D5, 0x3A8CF5, 0x75B9FF], in: ribbon)

        let fold = NSBezierPath()
        fold.move(to: NSPoint(x: 292, y: 339))
        fold.line(to: NSPoint(x: 292, y: 403))
        fold.curve(to: NSPoint(x: 524, y: 453),
                   controlPoint1: NSPoint(x: 411, y: 352),
                   controlPoint2: NSPoint(x: 422, y: 453))
        fold.curve(to: NSPoint(x: 665, y: 509),
                   controlPoint1: NSPoint(x: 593, y: 453),
                   controlPoint2: NSPoint(x: 620, y: 495))
        fold.line(to: NSPoint(x: 665, y: 339))
        fold.close()
        gradient([0x285DDB, 0x316EE4], in: fold)

        let glint = NSBezierPath()
        glint.move(to: NSPoint(x: 416, y: 662))
        glint.curve(to: NSPoint(x: 461, y: 617),
                    controlPoint1: NSPoint(x: 423, y: 628),
                    controlPoint2: NSPoint(x: 427, y: 624))
        glint.curve(to: NSPoint(x: 416, y: 572),
                    controlPoint1: NSPoint(x: 427, y: 610),
                    controlPoint2: NSPoint(x: 423, y: 606))
        glint.curve(to: NSPoint(x: 371, y: 617),
                    controlPoint1: NSPoint(x: 409, y: 606),
                    controlPoint2: NSPoint(x: 405, y: 610))
        glint.curve(to: NSPoint(x: 416, y: 662),
                    controlPoint1: NSPoint(x: 405, y: 624),
                    controlPoint2: NSPoint(x: 409, y: 628))
        glint.close()
        color(0xFFFFFF).setFill()
        glint.fill()
        NSGraphicsContext.restoreGraphicsState()

        color(0xFFFFFF, alpha: 0.75).setStroke()
        front.lineWidth = 2
        front.stroke()
    }

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try drawIcon(size).write(to: output.appendingPathComponent("icon_\(size)x\(size).png"))
    try drawIcon(size * 2).write(to: output.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
print(output.path)
