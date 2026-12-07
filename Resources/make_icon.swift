import AppKit
import CoreGraphics

let arg = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let outDirURL: URL = arg.hasSuffix(".icns")
    ? URL(fileURLWithPath: arg).deletingLastPathComponent()
    : URL(fileURLWithPath: arg, isDirectory: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil, width: size, height: size,
        bitsPerComponent: 8, bytesPerRow: size * 4,
        space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

    let fullRect = NSRect(x: 0, y: 0, width: s, height: s)

    // 1. Full-bleed opaque signature emerald-jade gradient (zero transparent margin, zero pre-cut corners)
    let bgGradient = NSGradient(colorsAndLocations:
        (NSColor(srgbRed: 0.22, green: 0.82, blue: 0.46, alpha: 1.0), 0.0),
        (NSColor(srgbRed: 0.10, green: 0.68, blue: 0.39, alpha: 1.0), 0.50),
        (NSColor(srgbRed: 0.04, green: 0.46, blue: 0.31, alpha: 1.0), 1.0)
    )!
    bgGradient.draw(in: fullRect, angle: -72)

    // Soft top-left radial specular sheen for sculpted depth
    let sheenRect = NSRect(x: -s * 0.15, y: s * 0.48, width: s * 1.30, height: s * 0.65)
    let sheenPath = NSBezierPath(ovalIn: sheenRect)
    let sheenGrad = NSGradient(starting: NSColor.white.withAlphaComponent(0.20), ending: NSColor.white.withAlphaComponent(0.0))!
    sheenGrad.draw(in: sheenPath, angle: -90)

    // 2. Centered recessed 3D zipper channel (comfortable breathing room inside full-bleed canvas)
    let totalH = s * 0.62
    let baseY = (s - totalH) * 0.5
    let trackW = s * 0.155
    let trackRect = NSRect(x: (s - trackW) * 0.5, y: baseY, width: trackW, height: totalH)
    let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: trackW * 0.44, yRadius: trackW * 0.44)

    let grooveGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.01, green: 0.24, blue: 0.16, alpha: 0.90),
        NSColor(srgbRed: 0.03, green: 0.36, blue: 0.24, alpha: 0.84)
    ])!
    grooveGrad.draw(in: trackPath, angle: 0)

    NSColor(srgbRed: 0.45, green: 0.96, blue: 0.68, alpha: 0.35).setStroke()
    trackPath.lineWidth = max(0.8, s * 0.008)
    trackPath.stroke()

    // 3. 3D brushed metallic silver zipper teeth
    let toothW = trackW * 0.50
    let toothH = totalH * 0.078
    let teethBottom = baseY + totalH * 0.06
    let teethTop = baseY + totalH * 0.56
    let count = 6
    let step = (teethTop - teethBottom - toothH) / CGFloat(count - 1)

    let toothGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.98, green: 1.00, blue: 0.99, alpha: 1.0),
        NSColor(srgbRed: 0.80, green: 0.87, blue: 0.84, alpha: 1.0),
        NSColor(srgbRed: 0.62, green: 0.72, blue: 0.68, alpha: 1.0)
    ])!

    for i in 0..<count {
        let y = teethBottom + CGFloat(i) * step
        let x = (i % 2 == 0) ? (trackRect.minX + trackW * 0.09) : (trackRect.maxX - toothW - trackW * 0.09)
        let tRect = NSRect(x: x, y: y, width: toothW, height: toothH)
        let tPath = NSBezierPath(roundedRect: tRect, xRadius: toothH * 0.42, yRadius: toothH * 0.42)

        ctx.saveGState()
        let tShadow = NSShadow()
        tShadow.shadowColor = NSColor.black.withAlphaComponent(0.36)
        tShadow.shadowOffset = NSSize(width: 0, height: -max(0.5, s * 0.004))
        tShadow.shadowBlurRadius = max(0.8, s * 0.007)
        tShadow.set()
        NSColor.white.setFill()
        tPath.fill()
        ctx.restoreGState()

        toothGrad.draw(in: tPath, angle: -90)
    }

    // 4. 3D Sculpted Warm Champagne-Gold + Metallic Silver Zipper Pull
    let sliderW = s * 0.235
    let sliderH = totalH * 0.39
    let sliderY = baseY + totalH - sliderH
    let sliderRect = NSRect(x: (s - sliderW) * 0.5, y: sliderY, width: sliderW, height: sliderH)
    let sliderPath = NSBezierPath(roundedRect: sliderRect, xRadius: sliderW * 0.32, yRadius: sliderW * 0.32)

    ctx.saveGState()
    let sliderShadow = NSShadow()
    sliderShadow.shadowColor = NSColor(srgbRed: 0.0, green: 0.14, blue: 0.08, alpha: 0.48)
    sliderShadow.shadowOffset = NSSize(width: 0, height: -s * 0.016)
    sliderShadow.shadowBlurRadius = s * 0.026
    sliderShadow.set()
    NSColor(srgbRed: 0.96, green: 0.80, blue: 0.38, alpha: 1.0).setFill()
    sliderPath.fill()
    ctx.restoreGState()

    let goldGrad = NSGradient(colorsAndLocations:
        (NSColor(srgbRed: 1.00, green: 0.95, blue: 0.76, alpha: 1.0), 0.0),
        (NSColor(srgbRed: 0.97, green: 0.78, blue: 0.30, alpha: 1.0), 0.48),
        (NSColor(srgbRed: 0.82, green: 0.56, blue: 0.12, alpha: 1.0), 1.0)
    )!
    goldGrad.draw(in: sliderPath, angle: -80)

    NSColor.white.withAlphaComponent(0.65).setStroke()
    sliderPath.lineWidth = max(0.8, s * 0.009)
    sliderPath.stroke()

    let capW = sliderW * 0.74
    let capH = sliderH * 0.34
    let capRect = NSRect(x: (s - capW) * 0.5, y: sliderRect.maxY - capH * 0.82, width: capW, height: capH)
    let capPath = NSBezierPath(roundedRect: capRect, xRadius: capH * 0.42, yRadius: capH * 0.42)
    let silverCapGrad = NSGradient(colors: [
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1.0),
        NSColor(srgbRed: 0.84, green: 0.88, blue: 0.86, alpha: 1.0),
        NSColor(srgbRed: 0.65, green: 0.71, blue: 0.69, alpha: 1.0)
    ])!
    silverCapGrad.draw(in: capPath, angle: -90)
    NSColor.white.withAlphaComponent(0.75).setStroke()
    capPath.lineWidth = max(0.6, s * 0.006)
    capPath.stroke()

    let holeW = sliderW * 0.40
    let holeH = sliderH * 0.30
    let holeRect = NSRect(x: sliderRect.midX - holeW * 0.5, y: sliderRect.minY + sliderH * 0.22, width: holeW, height: holeH)
    let holePath = NSBezierPath(roundedRect: holeRect, xRadius: holeW * 0.36, yRadius: holeW * 0.36)
    let holeGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.03, green: 0.34, blue: 0.22, alpha: 1.0),
        NSColor(srgbRed: 0.09, green: 0.58, blue: 0.36, alpha: 1.0)
    ])!
    holeGrad.draw(in: holePath, angle: -90)
    NSColor(srgbRed: 1.0, green: 0.94, blue: 0.74, alpha: 0.55).setStroke()
    holePath.lineWidth = max(0.6, s * 0.006)
    holePath.stroke()

    NSGraphicsContext.restoreGraphicsState()
    let cgImg = ctx.makeImage()!
    return NSBitmapImageRep(cgImage: cgImg).representation(using: .png, properties: [:])!
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

func writeICNS(to url: URL) throws {
    let entries: [(String, Int)] = [
        ("icp4", 16), ("icp5", 32), ("ic11", 32), ("ic12", 64),
        ("ic07", 128), ("ic13", 256), ("ic08", 256), ("ic14", 512),
        ("ic09", 512), ("ic10", 1024)
    ]
    var body = Data()
    for (fourCC, px) in entries {
        let png = renderIcon(size: px)
        body.append(fourCC.data(using: .ascii)!)
        appendUInt32BE(&body, UInt32(8 + png.count))
        body.append(png)
    }
    var icns = Data()
    icns.append("icns".data(using: .ascii)!)
    appendUInt32BE(&icns, UInt32(8 + body.count))
    icns.append(body)
    try icns.write(to: url)
}

try FileManager.default.createDirectory(at: outDirURL, withIntermediateDirectories: true)
try writeICNS(to: outDirURL.appendingPathComponent("AppIcon.icns"))
print("Generated full-bleed emerald-gold 1024x1024 NeoZip AppIcon.icns in", outDirURL.path)
